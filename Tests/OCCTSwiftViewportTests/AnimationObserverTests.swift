// AnimationObserverTests.swift
// OCCTSwiftViewport Tests
//
// Issue #327: a camera call made from an `isAnimating` observer as an animation ended was
// dropped. `@Published` calls its observers before the value is stored, and the code then went on
// to clear the animation the observer had started and to store `false` over its `true`. A
// `cameraState` observer on an animation's last tick had its animation cleared the same way.

import Combine
import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite("Camera calls from an isAnimating observer (#327)")
struct AnimationObserverTests {

    /// The two controllers a host can observe.
    enum Source: CaseIterable, Sendable {
        case camera, viewport
    }

    /// A camera call that ends an animation at once, or has none to end.
    enum ImmediateCall: CaseIterable, Sendable {
        case snap, cancel
    }

    private let viewport: ViewportController
    private var camera: CameraController { viewport.cameraController }

    private let first: CameraState
    private let second: CameraState
    private let third: CameraState

    init() {
        var config = ViewportConfiguration()
        config.initialCameraState = StandardView.isometricFrontRight.cameraState(distance: 12)
        viewport = ViewportController(configuration: config)
        first = StandardView.isometricFrontRight.cameraState(pivot: SIMD3(1, 0, 0), distance: 15)
        second = StandardView.isometricBackLeft.cameraState(pivot: SIMD3(0, 2, 0), distance: 20)
        third = StandardView.isometricFrontLeft.cameraState(pivot: SIMD3(0, 0, 3), distance: 8)
    }

    private func isAnimating(_ source: Source) -> Published<Bool>.Publisher {
        switch source {
        case .camera: return camera.$isAnimating
        case .viewport: return viewport.$isAnimating
        }
    }

    private func cameraState(_ source: Source) -> Published<CameraState>.Publisher {
        switch source {
        case .camera: return camera.$cameraState
        case .viewport: return viewport.$cameraState
        }
    }

    /// Runs `action` from inside the first publish of `false`.
    ///
    /// Subscribe while animating.
    private func whenFinished(
        _ source: Source, _ action: @escaping @MainActor () -> Void
    ) -> AnyCancellable {
        isAnimating(source).first { !$0 }.sink { _ in action() }
    }

    /// Ticks until `advance(by:)` reports nothing left to animate.
    private func runToRest() {
        var ticks = 0
        while camera.advance(by: 0.1), ticks < 100 { ticks += 1 }
    }

    /// Takes a very short step, which a running animation makes from where it started.
    private func expectStartsFrom(_ state: CameraState?) {
        _ = camera.advance(by: 1e-6)
        guard let state else {
            Issue.record("the observer was not called")
            return
        }
        #expect(simd_length(camera.cameraState.pivot - state.pivot) < 1e-3)
        #expect(abs(camera.cameraState.distance - state.distance) < 1e-3)
        #expect(abs(simd_dot(camera.cameraState.rotation.vector, state.rotation.vector)) > 0.99999)
    }

    private func expectAnimating(_ expected: Bool) {
        #expect(camera.isAnimating == expected)
        #expect(viewport.isAnimating == expected)
    }

    @Test("An animation started as one ends runs to its target", arguments: Source.allCases)
    func startedAsOneEnds(source: Source) {
        viewport.animateTo(first, duration: 0.2)
        let next = whenFinished(source) { viewport.animateTo(second, duration: 0.2) }
        // Subscribed after the observer, so it is told what the observer's call published
        // before it is told that the first animation ended.
        var told: [Bool] = []
        let later = isAnimating(source).sink { told.append($0) }

        // `false` here would stop the timer the new animation needs.
        #expect(camera.advance(by: 0.3))
        expectAnimating(true)
        #expect(told.last == true)

        runToRest()
        expectAnimating(false)
        #expect(told.last == false)
        #expect(viewport.cameraState == second)
        withExtendedLifetime((next, later)) {}
    }

    @Test("Each animation of a chain started by its observer runs", arguments: Source.allCases)
    func chain(source: Source) {
        var waiting = [second, third]
        viewport.animateTo(first, duration: 0.2)
        let tour = isAnimating(source).dropFirst().filter { !$0 }.sink { _ in
            guard !waiting.isEmpty else { return }
            viewport.animateTo(waiting.removeFirst(), duration: 0.2)
        }

        runToRest()
        #expect(waiting.isEmpty)
        expectAnimating(false)
        #expect(viewport.cameraState == third)
        withExtendedLifetime(tour) {}
    }

    @Test("The timer keeps running for an animation started as one ends")
    func timerKeepsRunning() {
        viewport.animateTo(first, duration: 0.001)
        let next = whenFinished(.camera) { viewport.animateTo(second, duration: 100) }
        Thread.sleep(forTimeInterval: 0.01)

        // What the timer runs on each tick.
        camera.updateAnimation()

        expectAnimating(true)
        #expect(camera.animationTimerInterval != nil)
        camera.cancelAnimation()
        #expect(camera.animationTimerInterval == nil)
        withExtendedLifetime(next) {}
    }

    @Test("An animation started as one is cancelled runs to its target", arguments: Source.allCases)
    func startedAsOneIsCancelled(source: Source) {
        viewport.animateTo(first, duration: 1)
        let next = whenFinished(source) { viewport.animateTo(second, duration: 0.2) }

        camera.cancelAnimation()

        expectAnimating(true)
        #expect(camera.animationTimerInterval != nil)
        runToRest()
        expectAnimating(false)
        #expect(viewport.cameraState == second)
        withExtendedLifetime(next) {}
    }

    @Test(
        "An animation started as a snap ends one runs from the snapped camera",
        arguments: Source.allCases)
    func startedAsASnapEndsOne(source: Source) {
        viewport.animateTo(first, duration: 1)
        var start: CameraState?
        let next = whenFinished(source) {
            start = viewport.cameraState
            viewport.animateTo(second, duration: 0.2)
        }

        viewport.animateTo(third, duration: 0)

        #expect(start == third)
        expectAnimating(true)
        runToRest()
        expectAnimating(false)
        #expect(viewport.cameraState == second)
        withExtendedLifetime(next) {}
    }

    @Test(
        "A snap or cancel from the observer does not call it again",
        arguments: Source.allCases, ImmediateCall.allCases)
    func immediateCallDoesNotRecurse(source: Source, call: ImmediateCall) {
        viewport.animateTo(first, duration: 0.2)
        var calls = 0
        let observer = isAnimating(source).dropFirst().filter { !$0 }.sink { _ in
            calls += 1
            // Without the fix each call publishes `false` again; stop before the stack runs out.
            guard calls < 5 else { return }
            switch call {
            case .snap: viewport.animateTo(second, duration: 0)
            case .cancel: camera.cancelAnimation()
            }
        }

        runToRest()

        #expect(calls == 1)
        expectAnimating(false)
        #expect(viewport.cameraState == (call == .snap ? second : first))
        withExtendedLifetime(observer) {}
    }

    @Test("A pivot move started as an animation ends is not refused", arguments: Source.allCases)
    func pivotMoveAsOneEnds(source: Source) {
        viewport.animateTo(first, duration: 0.2)
        let next = whenFinished(source) { camera.adjustPivot(to: SIMD3(0, 0, 3), duration: 0.2) }

        runToRest()

        #expect(simd_length(camera.cameraState.pivot - SIMD3(0, 0, 3)) < 1e-4)
        withExtendedLifetime(next) {}
    }

    @Test("A pivot slide started as an animation ends is not refused", arguments: Source.allCases)
    func pivotSlideAsOneEnds(source: Source) {
        viewport.animateTo(first, duration: 0.2)
        let next = whenFinished(source) {
            let state = camera.cameraState
            camera.slidePivotAlongLineOfSight(
                toDepthOf: state.position + state.viewDirection * 5, duration: 0.2)
        }

        runToRest()

        #expect(abs(camera.cameraState.distance - 5) < 1e-4)
        withExtendedLifetime(next) {}
    }

    @Test("A gesture taking the camera as an animation starts stops it", arguments: Source.allCases)
    func gestureAsItStarts(source: Source) {
        let observer = isAnimating(source).filter { $0 }.sink { _ in
            viewport.dispatch(.dragChanged(delta: SIMD2(1, 0), modifiers: []))
        }

        viewport.animateTo(first, duration: 0.2)

        expectAnimating(false)
        withExtendedLifetime(observer) {}
    }

    @Test("A pivot move that replaces a slide as it starts is not turned into one")
    func pivotMoveReplacesSlide() {
        var replaced = false
        let observer = camera.$isAnimating.filter { $0 }.sink { _ in
            guard !replaced else { return }
            replaced = true
            camera.cancelAnimation()
            camera.adjustPivot(to: SIMD3(0, 0, 3), duration: 0.2)
        }
        let state = camera.cameraState

        camera.slidePivotAlongLineOfSight(
            toDepthOf: state.position + state.viewDirection * 5, duration: 0.2)
        runToRest()

        #expect(simd_length(camera.cameraState.pivot - SIMD3(0, 0, 3)) < 1e-4)
        withExtendedLifetime(observer) {}
    }

    @Test("A call made as an animation starts keeps its destination", arguments: Source.allCases)
    func partialCallAsItStarts(source: Source) {
        var called = false
        let observer = isAnimating(source).filter { $0 }.sink { _ in
            guard !called else { return }
            called = true
            viewport.goToStandardView(.front)
        }

        viewport.focusOn(point: SIMD3(1, 2, 3), distance: 40)
        runToRest()

        #expect(viewport.cameraState.pivot == SIMD3(1, 2, 3))
        #expect(viewport.cameraState.rotation == StandardView.front.rotation)
        withExtendedLifetime(observer) {}
    }

    @Test("A call made as a pivot slide starts keeps the depth it is going to")
    func partialCallAsASlideStarts() {
        var called = false
        let observer = camera.$isAnimating.filter { $0 }.sink { _ in
            guard !called else { return }
            called = true
            viewport.goToStandardView(.isometricFrontRight)
        }
        let state = camera.cameraState
        let point = state.position + state.viewDirection * 5

        camera.slidePivotAlongLineOfSight(toDepthOf: point, duration: 0.2)
        runToRest()

        #expect(simd_length(viewport.cameraState.pivot - point) < 1e-4)
        withExtendedLifetime(observer) {}
    }

    @Test(
        "An animation started as the camera arrives runs to its target",
        arguments: Source.allCases)
    func startedAsTheCameraArrives(source: Source) {
        viewport.animateTo(first, duration: 0.2)
        var arrived: CameraState?
        let next = cameraState(source).first { $0 == first }.sink { state in
            arrived = state
            viewport.animateTo(second, duration: 0.2)
        }

        #expect(camera.advance(by: 0.3))
        expectAnimating(true)
        expectStartsFrom(arrived)

        runToRest()
        expectAnimating(false)
        #expect(viewport.cameraState == second)
        withExtendedLifetime(next) {}
    }

    @Test(
        "An animation started as the pivot arrives runs to its target",
        arguments: Source.allCases)
    func startedAsThePivotArrives(source: Source) {
        let pivot = SIMD3<Float>(0, 0, 3)
        camera.adjustPivot(to: pivot, duration: 0.2)
        var arrived: CameraState?
        let next = cameraState(source).first { simd_length($0.pivot - pivot) < 1e-4 }.sink {
            arrived = $0
            viewport.animateTo(second, duration: 0.2)
        }

        // One tick, which is the whole pivot move.
        #expect(camera.advance(by: 0.3))
        expectStartsFrom(arrived)

        runToRest()

        expectAnimating(false)
        #expect(viewport.cameraState == second)
        withExtendedLifetime(next) {}
    }

    @Test("A cancel made as the camera arrives ends the animation once")
    func cancelledAsTheCameraArrives() {
        viewport.animateTo(first, duration: 0.2)
        var ended = 0
        let observer = camera.$isAnimating.sink { if !$0 { ended += 1 } }
        let canceller = camera.$cameraState.first { $0 == first }.sink { _ in
            camera.cancelAnimation()
        }

        runToRest()

        #expect(ended == 1)
        expectAnimating(false)
        #expect(viewport.cameraState == first)
        withExtendedLifetime((observer, canceller)) {}
    }

    @Test("A cancel made as an animation starts leaves none running", arguments: Source.allCases)
    func cancelledAsItStarts(source: Source) {
        let observer = isAnimating(source).filter { $0 }.sink { _ in camera.cancelAnimation() }
        let before = viewport.cameraState

        viewport.animateTo(first, duration: 0.2)

        expectAnimating(false)
        #expect(camera.animationTimerInterval == nil)
        #expect(!camera.advance(by: 0.1))
        #expect(viewport.cameraState == before)
        withExtendedLifetime(observer) {}
    }
}
