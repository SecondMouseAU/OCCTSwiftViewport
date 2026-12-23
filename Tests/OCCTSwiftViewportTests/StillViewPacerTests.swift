// StillViewPacerTests.swift
// OCCTSwiftViewport Tests
//
// Issue #343: a still view stops its timer, so nothing asks it for a frame at each refresh. The
// failure to design against is the one of #303, a stale picture that raises no error, so every
// kind of change is tried here against a paused view: each must draw a frame, and one that
// changes no value must draw none (#337). A view is paused through the pacer a
// `MetalViewportView` attaches, on a clock the test moves by hand. A refresh is a call of the
// delegate's `draw(in:)`, as the view's timer makes; `draw()` is no use for it, since a view
// that is not paused and has no window ignores it. The fixture's view is created paused and
// most tests leave it so until the pacer wakes it: a view that has run can still deliver a
// refresh of its own a moment after it is paused, which the pacer allows for and which would
// make the counts here depend on timing.

import Foundation
import MetalKit
import SwiftUI
import Testing
import os
import simd

@testable import OCCTSwiftViewport

#if os(macOS)
    import AppKit
#endif

/// Seconds a test moves by hand.
@MainActor
final class HandClock {
    var seconds: TimeInterval = 1000
}

/// What the main queue holds is run before this returns.
@MainActor
func mainQueueTurn() async {
    await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
    }
}

extension DrawingViewport {
    var pacer: StillViewPacer { renderer.stillness }

    /// One refresh of a running view's timer: whether it encoded a frame.
    @discardableResult
    func refresh(_ target: MTKView? = nil) -> Bool {
        let before = renderer.liveFramesDrawn
        renderer.draw(in: target ?? view)
        return renderer.liveFramesDrawn > before
    }

    /// Lets the renderer pause the view, as `MetalViewportView` does, on a clock of the test's.
    @discardableResult
    func pausingWhenStill(checksOnTimer: Bool = false) -> HandClock {
        let clock = HandClock()
        renderer.pausesWhenStill(view)
        pacer.now = { clock.seconds }
        pacer.checksOnTimer = checksOnTimer
        // The fixture's view is in no window, where the pacer would leave it alone.
        pacer.canShow = { _ in true }
        return clock
    }

    /// A settled viewport whose view has been still long enough to be paused, and has made
    /// the check a view makes as it is paused, which sets its wakers.
    static func asleep(
        _ configuration: ViewportConfiguration = DrawingViewport.configuration(),
        checksOnTimer: Bool = false
    ) async throws -> DrawingViewport {
        let viewport = try DrawingViewport.settled(configuration)
        let clock = viewport.pausingWhenStill(checksOnTimer: checksOnTimer)
        clock.seconds += StillViewPacer.stillPeriod
        try await viewport.fallAsleep()
        return viewport
    }

    /// One refresh of a view that has been still for the still period, and its first check.
    func fallAsleep(_ target: MTKView? = nil) async throws {
        try #require(!refresh(target), "a settled view drew")
        try #require(pacer.isAsleep, "a still view was not paused")
        await mainQueueTurn()
        try #require(pacer.isAsleep, "the first check of a paused view woke it")
    }

    /// Lets a view that has woken draw what it has to, then be still long enough to be paused.
    func fallAsleepAgain() async throws {
        for _ in 0..<700 where refresh() {}
        let clock = HandClock()
        clock.seconds = pacer.now()
        pacer.now = { clock.seconds }
        clock.seconds += StillViewPacer.stillPeriod
        try await fallAsleep()
    }

    /// Runs what a change put on the main queue: whether the paused view drew a frame for it.
    func drewAfterWake(_ change: () async throws -> Void) async rethrows -> Bool {
        let before = renderer.liveFramesDrawn
        try await change()
        // Twice: a raise from another thread first hops to the main queue.
        await mainQueueTurn()
        await mainQueueTurn()
        return renderer.liveFramesDrawn > before
    }
}

@MainActor
@Suite("A still view stops its timer (#343)")
struct StillViewPacerTests {

    // MARK: Falling asleep

    @Test("A view is paused once it has been still for the still period, and not before")
    func pausesAfterTheStillPeriod() throws {
        let viewport = try DrawingViewport.settled()
        viewport.view.isPaused = false
        let clock = viewport.pausingWhenStill()
        clock.seconds += StillViewPacer.stillPeriod - 0.01
        #expect(!viewport.refresh())
        #expect(!viewport.pacer.isAsleep)
        #expect(!viewport.view.isPaused)
        clock.seconds += 0.01
        #expect(!viewport.refresh())
        #expect(viewport.pacer.isAsleep)
        #expect(viewport.view.isPaused)
    }

    @Test("A frame drawn starts the still period again")
    func aFrameRestartsThePeriod() throws {
        let viewport = try DrawingViewport.settled()
        let clock = viewport.pausingWhenStill()
        clock.seconds += StillViewPacer.stillPeriod - 0.01
        viewport.controller.showGrid.toggle()
        #expect(viewport.refresh())
        clock.seconds += 0.02
        #expect(!viewport.refresh())
        #expect(!viewport.pacer.isAsleep)
    }

    @Test("A view the host made itself is never paused")
    func aHostsViewIsLeftAlone() throws {
        let viewport = try DrawingViewport.settled()
        let clock = HandClock()
        viewport.pacer.now = { clock.seconds }
        viewport.view.isPaused = false
        clock.seconds += 10
        #expect(!viewport.refresh())
        #expect(!viewport.pacer.isAsleep)
        #expect(!viewport.view.isPaused)
        // Nor is a second view of a renderer that pauses its own.
        viewport.renderer.pausesWhenStill(DrawingViewport.makeView(for: viewport.renderer))
        clock.seconds += 10
        #expect(!viewport.refresh())
        #expect(!viewport.view.isPaused)
    }

    @Test("A view in no window is not paused, and a paused one that leaves it runs undrawn")
    func offScreen() async throws {
        let unseen = try DrawingViewport.settled()
        let clock = unseen.pausingWhenStill()
        unseen.pacer.canShow = StillViewPacer.isOnScreen
        clock.seconds += 10
        #expect(!unseen.refresh())
        #expect(!unseen.pacer.isAsleep, "a view in no window was paused")

        // Paused, then gone from its window: a change wakes it, and it draws nothing there.
        let viewport = try await DrawingViewport.asleep(checksOnTimer: true)
        viewport.pacer.canShow = { _ in false }
        let checks = viewport.pacer.checksWhileAsleep
        let drew = await viewport.drewAfterWake { viewport.controller.showGrid.toggle() }
        #expect(!drew)
        #expect(!viewport.pacer.isAsleep)
        #expect(!viewport.view.isPaused)
        #expect(viewport.pacer.checksWhileAsleep == checks)
        // Its own refresh, when it has one again, draws the change.
        viewport.pacer.canShow = { _ in true }
        #expect(viewport.refresh())
    }

    #if os(macOS)
        @Test("On screen means in a window")
        func onScreen() throws {
            let viewport = try DrawingViewport.settled()
            #expect(!StillViewPacer.isOnScreen(viewport.view))
            let window = NSWindow(
                contentRect: viewport.view.frame, styleMask: [.borderless], backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            window.contentView?.addSubview(viewport.view)
            #expect(StillViewPacer.isOnScreen(viewport.view))
            viewport.view.removeFromSuperview()
        }
    #endif

    @Test("A view that draws at every refresh is never paused")
    func optedOutNeverSleeps() throws {
        let viewport = try DrawingViewport.settled()
        let clock = viewport.pausingWhenStill()
        viewport.controller.drawsOnlyOnChanges = false
        for _ in 0..<5 {
            clock.seconds += 1
            #expect(viewport.refresh())
        }
        #expect(!viewport.pacer.isAsleep)
    }

    @Test("A picture still converging under TAA is not paused until it has")
    func convergenceKeepsTheViewAwake() throws {
        var configuration = DrawingViewport.configuration()
        configuration.enableTAA = true
        let viewport = try DrawingViewport(configuration)
        let clock = viewport.pausingWhenStill()
        var frames = 0
        while viewport.refresh() {
            frames += 1
            clock.seconds += 1
            #expect(!viewport.pacer.isAsleep, "paused after \(frames) frames of accumulation")
            try #require(frames < 700)
        }
        #expect(frames >= 16)
        clock.seconds += 1
        #expect(!viewport.refresh())
        #expect(viewport.pacer.isAsleep)
    }

    // MARK: Asleep

    @Test("A paused view is asked once as it is paused, then only when told to")
    func asleepAsksNothing() async throws {
        let viewport = try await DrawingViewport.asleep()
        let calls = viewport.renderer.liveDrawCalls
        #expect(viewport.pacer.checksWhileAsleep == 1)
        await mainQueueTurn()
        #expect(viewport.pacer.checksWhileAsleep == 1)
        viewport.pacer.check()
        #expect(viewport.pacer.checksWhileAsleep == 2)
        #expect(viewport.pacer.isAsleep)
        #expect(viewport.renderer.liveDrawCalls == calls)
    }

    @Test("A paused view checks at most once in each check interval, against 120 refreshes")
    func slowChecks() async throws {
        let viewport = try await DrawingViewport.asleep(checksOnTimer: true)
        let start = ProcessInfo.processInfo.systemUptime
        try await Task.sleep(for: .milliseconds(1000))
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        let checks = viewport.pacer.checksWhileAsleep
        let shortest = StillViewPacer.checkInterval - StillViewPacer.checkLeeway
        // One check as the view was paused, then the timer's: five a second at most.
        #expect(checks >= 2, "the timer never checked")
        #expect(Double(checks) <= elapsed / shortest + 2, "\(checks) checks in \(elapsed) s")
        #expect(viewport.pacer.isAsleep)
        #expect(StillViewPacer.checkInterval <= 0.25)
        #expect(shortest >= 0.2)
    }

    @Test("A check reads the settings only once the controller has published a change")
    func settingsAreReadWhenPublished() async throws {
        let viewport = try await DrawingViewport.asleep()
        for _ in 0..<2 { viewport.pacer.check() }
        #expect(viewport.pacer.checksWhileAsleep == 3)
        #expect(viewport.pacer.checksWithoutSettings == 3)
        // A write of the current value is published: the next check reads the settings, finds
        // them the same, and the ones after it leave them unread again.
        let drew = await viewport.drewAfterWake {
            viewport.controller.showGrid = viewport.controller.showGrid
        }
        #expect(!drew)
        #expect(viewport.pacer.checksWhileAsleep == 4)
        #expect(viewport.pacer.checksWithoutSettings == 3)
        viewport.pacer.check()
        #expect(viewport.pacer.checksWithoutSettings == 4)
        #expect(viewport.pacer.isAsleep)
    }

    @Test(
        "A setting changed is seen by whichever check comes first, the timer's included",
        arguments: ControllerChange.allCases.filter(\.asksForAFrame))
    func settingSeenByTheTimer(change: ControllerChange) async throws {
        let viewport = try DrawingViewport.settled()
        change.prepare(viewport)
        viewport.settle()
        let clock = viewport.pausingWhenStill()
        clock.seconds += 1
        try await viewport.fallAsleep()
        try #require(viewport.pacer.checksWithoutSettings == 1)

        let drawn = viewport.renderer.liveFramesDrawn
        await change.apply(viewport)
        // The timer's check, made before or after the one the change asked for.
        viewport.pacer.check()
        viewport.controller.cameraController.cancelAnimation()
        #expect(viewport.renderer.liveFramesDrawn > drawn, "\(change)")
        #expect(!viewport.pacer.isAsleep, "\(change)")
    }

    // MARK: Announced changes

    @Test(
        "Each published property that is drawn wakes a paused view with a frame",
        arguments: ControllerChange.allCases)
    func controllerChange(change: ControllerChange) async throws {
        let viewport = try DrawingViewport.settled()
        change.prepare(viewport)
        viewport.settle()
        let clock = viewport.pausingWhenStill()
        clock.seconds += 1
        try await viewport.fallAsleep()

        let drew = await viewport.drewAfterWake { await change.apply(viewport) }
        viewport.controller.cameraController.cancelAnimation()
        #expect(drew == change.asksForAFrame, "\(change)")
        // A pick result is published and not drawn: the view is asked, and stays paused.
        #expect(viewport.pacer.isAsleep == !change.asksForAFrame, "\(change)")
        #expect(viewport.view.isPaused == !change.asksForAFrame, "\(change)")
        #expect(viewport.pacer.checksWhileAsleep == 2, "\(change)")
    }

    @Test(
        "A setting written its current value draws nothing and leaves the view paused (#337)",
        arguments: ControllerChange.allCases)
    func sameValue(change: ControllerChange) async throws {
        let viewport = try await DrawingViewport.asleep()
        let index = viewport.renderer.taaFrameIndex
        let drew = await viewport.drewAfterWake {
            for _ in 0..<5 { await change.rewrite(viewport) }
        }
        #expect(!drew, "\(change)")
        #expect(viewport.pacer.isAsleep, "\(change)")
        #expect(viewport.renderer.taaFrameIndex == index, "\(change)")
    }

    @Test("Many writes before the view is asked cost one check")
    func writesAreCoalesced() async throws {
        let viewport = try await DrawingViewport.asleep()
        let drew = await viewport.drewAfterWake {
            for _ in 0..<50 {
                viewport.controller.hoveredBodyID = viewport.controller.hoveredBodyID
            }
        }
        #expect(!drew)
        #expect(viewport.pacer.checksWhileAsleep == 2)
    }

    @Test("A camera animation started on a paused view is drawn, and inertia after it")
    func cameraMotion() async throws {
        let viewport = try await DrawingViewport.asleep()
        let camera = viewport.controller.cameraController
        var target = viewport.controller.cameraState
        target.distance += 3
        let drew = await viewport.drewAfterWake {
            viewport.controller.animateTo(target, duration: 0.5)
        }
        #expect(drew)
        #expect(!viewport.pacer.isAsleep)
        for _ in 0..<5 where camera.advance(by: 1.0 / 60) {
            #expect(viewport.refresh(), "a moved camera was not drawn")
        }
        camera.cancelAnimation()
    }

    @Test("setNeedsRedraw, a present and a failed frame wake a paused view, from any thread")
    func signal() async throws {
        let raises: [(String, @Sendable (RedrawSignal) -> Void)] = [
            ("raise", { $0.raise() }),
            ("present", { $0.present() }),
            ("failed frame", { $0.frameEnded(.error) }),
        ]
        for (name, raise) in raises {
            for offMain in [false, true] {
                let viewport = try await DrawingViewport.asleep()
                let signal = viewport.controller.redrawSignal
                let drew = await viewport.drewAfterWake {
                    if offMain {
                        await Task.detached { raise(signal) }.value
                    } else {
                        raise(signal)
                    }
                }
                #expect(drew, "\(name), off the main thread: \(offMain)")
                #expect(!viewport.pacer.isAsleep, "\(name)")
                #expect(!viewport.view.isPaused, "\(name)")
            }
        }
        let viewport = try await DrawingViewport.asleep()
        #expect(await viewport.drewAfterWake { viewport.controller.setNeedsRedraw() })
        // A frame the GPU drew changes nothing.
        let other = try await DrawingViewport.asleep()
        let signal = other.controller.redrawSignal
        #expect(await !other.drewAfterWake { signal.frameEnded(.completed) })
        #expect(other.pacer.isAsleep)
    }

    @Test("A notification that the screen may have lost the picture wakes a paused view")
    func notification() async throws {
        let viewport = try await DrawingViewport.asleep()
        let center = viewport.power.center
        let drew = await viewport.drewAfterWake {
            await Task.detached {
                center.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
            }.value
        }
        #expect(drew)
        #expect(!viewport.pacer.isAsleep)
    }

    @Test("A frame drawn off screen on the renderer wakes its paused view")
    func offscreenFrame() async throws {
        let viewport = try await DrawingViewport.asleep()
        let drew = await viewport.drewAfterWake {
            _ = viewport.renderer.renderHeadlessBGRA(
                width: 64, height: 48, backgroundColor: SIMD4(0.9, 0.9, 0.9, 1))
        }
        #expect(drew)
        #expect(!viewport.pacer.isAsleep)
    }

    // MARK: The view

    @Test("A SwiftUI update of the view asks a paused view, which draws a new clear colour")
    func representableUpdate() async throws {
        let viewport = try await DrawingViewport.asleep()
        let same = MetalViewRepresentable(
            renderer: viewport.renderer, backgroundColor: SIMD4(0.9, 0.9, 0.9, 1),
            preferredFramesPerSecond: viewport.view.preferredFramesPerSecond)
        // The view's colour as the representable sets it, which is not the fixture's own.
        same.apply(to: viewport.view)
        await mainQueueTurn()
        try await viewport.fallAsleepAgain()
        let checks = viewport.pacer.checksWhileAsleep
        #expect(await !viewport.drewAfterWake { same.apply(to: viewport.view) })
        #expect(viewport.pacer.isAsleep)
        #expect(viewport.pacer.checksWhileAsleep == checks + 1)

        let dark = MetalViewRepresentable(
            renderer: viewport.renderer, backgroundColor: SIMD4(0.1, 0.1, 0.1, 1),
            preferredFramesPerSecond: viewport.view.preferredFramesPerSecond)
        #expect(await viewport.drewAfterWake { dark.apply(to: viewport.view) })
        #expect(!viewport.pacer.isAsleep)
    }

    @Test("Bodies changed with a SwiftUI update are drawn at once")
    func bodiesWithAnUpdate() async throws {
        let viewport = try await DrawingViewport.asleep()
        let update = MetalViewRepresentable(
            renderer: viewport.renderer, backgroundColor: SIMD4(0.9, 0.9, 0.9, 1),
            preferredFramesPerSecond: viewport.view.preferredFramesPerSecond)
        // The view's colour as the representable sets it, so that only the body changes below.
        update.apply(to: viewport.view)
        await mainQueueTurn()
        try await viewport.fallAsleepAgain()
        #expect(await !viewport.drewAfterWake { update.apply(to: viewport.view) })
        let drew = await viewport.drewAfterWake {
            viewport.box.bodies[0].color = SIMD4(0.1, 0.9, 0.2, 1)
            update.apply(to: viewport.view)
        }
        #expect(drew)
        #expect(!viewport.pacer.isAsleep)
    }

    #if os(macOS)
        @Test("The library's view asks when its size changes, and when it enters a window")
        func libraryView() async throws {
            let viewport = try DrawingViewport.settled()
            let renderer = viewport.renderer
            let view = ScrollCaptureMTKView(
                frame: CGRect(x: 0, y: 0, width: 160, height: 120), device: renderer.metalDevice)
            DrawingViewport.configure(view, for: renderer)
            let clock = HandClock()
            renderer.pausesWhenStill(view)
            viewport.pacer.now = { clock.seconds }
            viewport.pacer.checksOnTimer = false
            viewport.pacer.canShow = { _ in true }
            func fallAsleep() async throws {
                for _ in 0..<700 where viewport.refresh(view) {}
                clock.seconds += 1
                try await viewport.fallAsleep(view)
            }

            try await fallAsleep()
            #expect(
                await viewport.drewAfterWake { view.setFrameSize(CGSize(width: 200, height: 100)) },
                "resize")
            #expect(!view.isPaused)

            try await fallAsleep()
            let window = NSWindow(
                contentRect: view.frame, styleMask: [.borderless], backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            #expect(
                await viewport.drewAfterWake { window.contentView?.addSubview(view) },
                "entered a window")
            view.isPaused = true
            view.removeFromSuperview()
        }
    #endif

    // MARK: Changes that announce nothing

    @Test("A body changed behind a hand-made binding is drawn at the next check")
    func unannouncedBody() async throws {
        let viewport = try await DrawingViewport.asleep()
        let drawn = viewport.renderer.liveFramesDrawn
        viewport.box.bodies[0].color = SIMD4(0.1, 0.9, 0.2, 1)
        viewport.pacer.check()
        #expect(viewport.renderer.liveFramesDrawn == drawn + 1)
        #expect(!viewport.pacer.isAsleep)
        #expect(!viewport.view.isPaused)
    }

    @Test(
        "A heightfield edited in place wakes a paused view, from any thread",
        arguments: HeightfieldEdit.allCases)
    func heightfieldEdit(edit: HeightfieldEdit) async throws {
        let viewport = try DrawingViewport.settled()
        if edit == .recomputeHeightRange {
            let region = HeightfieldRegion(x: 0, y: 0, width: 1, height: 1)
            viewport.field.replace(region: region, heights: [5])
            viewport.field.replace(region: region, heights: [0])
            viewport.settle()
        }
        let clock = viewport.pausingWhenStill()
        clock.seconds += 1
        try await viewport.fallAsleep()

        let drew = await viewport.drewAfterWake { await edit.apply(viewport.field) }
        #expect(drew, "\(edit)")
        #expect(!viewport.pacer.isAsleep, "\(edit)")
    }

    @Test("A second edit of a heightfield, after the view has been paused again, wakes it too")
    func heightfieldEditedTwice() async throws {
        let viewport = try await DrawingViewport.asleep()
        let region = HeightfieldRegion(x: 1, y: 1, width: 2, height: 2)
        for height in [Float(1), 2] {
            let field = viewport.field
            let drew = await viewport.drewAfterWake {
                await Task.detached {
                    field.replace(region: region, heights: [Float](repeating: height, count: 4))
                }.value
            }
            #expect(drew, "height \(height)")
            try await viewport.fallAsleepAgain()
        }
    }

    @Test("The timer of a paused view finds a change that announces nothing")
    func timerFindsAnUnannouncedChange() async throws {
        let viewport = try await DrawingViewport.asleep(checksOnTimer: true)
        let drawn = viewport.renderer.liveFramesDrawn
        viewport.box.bodies[0].color = SIMD4(0.1, 0.9, 0.2, 1)
        // One check interval on an idle machine; a loaded one is given longer.
        for _ in 0..<100 where viewport.renderer.liveFramesDrawn == drawn {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(viewport.renderer.liveFramesDrawn == drawn + 1)
        #expect(!viewport.pacer.isAsleep)
        // Awake, the timer is gone: nothing checks a running view but its own refreshes.
        let checks = viewport.pacer.checksWhileAsleep
        try await Task.sleep(for: .milliseconds(600))
        #expect(viewport.pacer.checksWhileAsleep == checks)
    }

    // MARK: The signal

    @Test("A waker is called once, and at once when a count has already moved")
    func wakeOnChange() {
        final class Count: @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            var value: Int { lock.withLock { count } }
            func add() { lock.withLock { count += 1 } }
        }
        let signal = RedrawSignal()
        let owner = NSObject()
        let woken = Count()
        signal.wakeOnChange(of: owner, revision: 0, presentation: 0) { woken.add() }
        #expect(woken.value == 0)
        signal.raise()
        signal.raise()
        signal.present()
        #expect(woken.value == 1)

        signal.wakeOnChange(of: owner, revision: 1, presentation: 1) { woken.add() }
        #expect(woken.value == 2, "revision 2 was raised before the waker was set")
        signal.wakeOnChange(of: owner, revision: 2, presentation: 0) { woken.add() }
        #expect(woken.value == 3, "a present was missed")

        signal.wakeOnChange(of: owner, revision: 2, presentation: 1) { woken.add() }
        signal.cancelWake(of: owner)
        signal.raise()
        #expect(woken.value == 3)

        let other = NSObject()
        signal.wakeOnChange(of: owner, revision: 3, presentation: 1) { woken.add() }
        signal.wakeOnChange(of: other, revision: 3, presentation: 1) { woken.add() }
        signal.frameEnded(.completed)
        #expect(woken.value == 3)
        signal.frameEnded(.error)
        #expect(woken.value == 5)
    }

    @Test("A heightfield calls a waker once at its next edit, or at once for an edit missed")
    func heightfieldWakers() throws {
        let field = try Heightfield(width: 4, height: 4, initialHeight: 0)
        let owner = NSObject()
        let woken = OSAllocatedUnfairLock(initialState: 0)
        let waker: @Sendable () -> Void = { woken.withLock { $0 += 1 } }
        let region = HeightfieldRegion(x: 0, y: 0, width: 1, height: 1)

        field.wakeOnChange(
            of: owner, version: field.version, boundsVersion: field.boundsVersion, waker)
        #expect(woken.withLock { $0 } == 0)
        field.replace(region: region, heights: [1])
        field.replace(region: region, heights: [2])
        #expect(woken.withLock { $0 } == 1)

        let seen = field.version
        field.replace(region: region, heights: [3])
        field.wakeOnChange(of: owner, version: seen, boundsVersion: field.boundsVersion, waker)
        #expect(woken.withLock { $0 } == 2, "an edit made before the waker was set")

        field.wakeOnChange(
            of: owner, version: field.version, boundsVersion: field.boundsVersion, waker)
        field.changeWakers?.remove(for: owner)
        field.replace(region: region, heights: [4])
        #expect(woken.withLock { $0 } == 2)
    }
}
