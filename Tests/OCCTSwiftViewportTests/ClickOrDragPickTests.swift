// ClickOrDragPickTests.swift
// OCCTSwiftViewport Tests
//
// A macOS press picks only when it turns out to be a click (#313): the decision, what the
// controller publishes, and the mouse events that drive it. None of it needs a window.

import Testing
import simd

@testable import OCCTSwiftViewport

#if os(macOS)
    import AppKit
    import SwiftUI
#endif

/// A face hit on the first primitive of a body, on the given pick layer.
private func faceHit(_ bodyID: String = "quad", layer: PickLayer = .userGeometry) -> PickResult {
    let value = PickEncoding.encode(objectIndex: 0, primitiveIndex: 0, kind: .face)
    return PickResult(pickValue: value, indexMap: [0: bodyID], layerMap: [bodyID: layer])!
}

/// A 4 x 4 quad in the z = 0 plane.
private func quad() -> ViewportBody {
    let corners: [SIMD2<Float>] = [[-2, -2], [2, -2], [2, 2], [-2, 2]]
    let vertexData: [Float] = corners.flatMap { [$0.x, $0.y, 0, 0, 0, 1] }
    return ViewportBody(
        id: "quad", vertexData: vertexData, indices: [0, 1, 2, 0, 2, 3], edges: [], color: .one)
}

/// What a controller's two pick callbacks were given.
@MainActor
private final class Delivered {
    var user: [PickResult?] = []
    var widget: [PickResult?] = []

    init(_ controller: ViewportController) {
        controller.onPick = { [unowned self] in user.append($0) }
        controller.onWidgetPick = { [unowned self] in widget.append($0) }
    }
}

// MARK: - The decision

@Suite("Click-or-drag decision for one press (#313)")
@MainActor
struct PointerPressTests {

    /// One thing that happens to a press.
    enum Step: CaseIterable, Sendable {
        case read, drag, release
    }

    /// The publications after each step.
    private func counts(_ steps: [Step], publishesAtPress: Bool = false) -> [Int] {
        let press = PointerPress()
        var published = 0
        return steps.map { step in
            switch step {
            case .read:
                press.pickRead(publishesAtPress: publishesAtPress) { published += 1 }
            case .drag: press.dragBegan()
            case .release: press.released()
            }
            return published
        }
    }

    @Test("A click's pick is published on release, once")
    func clickPublishesOnRelease() {
        #expect(counts([.read, .release]) == [0, 1])
        #expect(counts([.read, .release, .release]) == [0, 1, 1])
    }

    @Test("A click released before the pick is read back publishes when it is")
    func lateReadbackStillPublishes() {
        #expect(counts([.release, .read]) == [0, 1])
    }

    @Test("A drag never publishes, whichever order the readback comes in")
    func dragPublishesNothing() {
        #expect(counts([.read, .drag, .release]) == [0, 0, 0])
        #expect(counts([.drag, .read, .release]) == [0, 0, 0])
        #expect(counts([.drag, .release, .read]) == [0, 0, 0])
    }

    @Test("A press that is never released publishes nothing")
    func unreleasedPressPublishesNothing() {
        #expect(counts([.read]) == [0])
    }

    @Test("A drag after the release changes nothing")
    func dragAfterReleaseIsIgnored() {
        #expect(counts([.release, .drag, .read]) == [0, 0, 1])
    }

    @Test("A pick that publishes at the press does so whatever the press becomes")
    func publishesAtPress() {
        #expect(counts([.read], publishesAtPress: true) == [1])
        #expect(counts([.drag, .read], publishesAtPress: true) == [0, 1])
        #expect(counts([.read, .drag, .release], publishesAtPress: true) == [1, 1, 1])
        #expect(counts([.release, .read], publishesAtPress: true) == [0, 1])
    }
}

// MARK: - What the controller publishes

@Suite("Pick of a press through the controller (#313)")
@MainActor
struct PressPickRoutingTests {

    private func read(
        _ result: PickResult?, into controller: ViewportController, for press: PointerPress,
        ndc: SIMD2<Float> = SIMD2(0.25, -0.5), modifiers: ViewportModifierKeys = [],
        camera: CameraState? = nil
    ) {
        controller.handlePressPick(
            result: result, press: press, ndc: ndc, bodies: [quad()], aspectRatio: 1,
            cameraState: camera ?? controller.cameraState, modifiers: modifiers)
    }

    @Test("A user-geometry pick is published on release, not at the press")
    func userPickWaitsForRelease() {
        let controller = ViewportController()
        let delivered = Delivered(controller)
        let press = PointerPress()

        read(faceHit(), into: controller, for: press)
        #expect(delivered.user.isEmpty)
        #expect(controller.pickResult == nil)
        #expect(controller.lastPickNDC == .zero)

        press.released()
        #expect(delivered.user.map { $0?.bodyID } == ["quad"])
        #expect(controller.pickResult?.bodyID == "quad")
        #expect(controller.lastPickNDC == SIMD2(0.25, -0.5))
    }

    @Test("A widget pick is published at the press, drag or not, and never as a user pick")
    func widgetPickDoesNotWait() {
        let controller = ViewportController()
        let delivered = Delivered(controller)
        let press = PointerPress()

        read(faceHit(layer: .widget), into: controller, for: press)
        #expect(delivered.widget.map { $0?.bodyID } == ["quad"])
        press.dragBegan()
        press.released()
        #expect(delivered.widget.count == 1)
        #expect(delivered.user.isEmpty)
    }

    @Test("A drag keeps the selection, from a face or from empty space")
    func dragKeepsSelection() {
        let controller = ViewportController()
        controller.handlePick(result: faceHit("kept"))
        let delivered = Delivered(controller)

        for result in [faceHit(), nil] {
            let press = PointerPress()
            read(result, into: controller, for: press)
            press.dragBegan()
            press.released()
        }
        #expect(delivered.user.isEmpty)
        #expect(controller.pickResult?.bodyID == "kept")
    }

    @Test("A click on empty space clears the selection on release")
    func missClearsOnRelease() {
        let controller = ViewportController()
        controller.handlePick(result: faceHit())
        let delivered = Delivered(controller)
        let press = PointerPress()

        read(nil, into: controller, for: press)
        #expect(controller.pickResult != nil)
        press.released()
        #expect(controller.pickResult == nil)
        #expect(delivered.user.count == 1)
    }

    @Test("The press's modifier keys can be read where the pick is published")
    func modifiersAreThoseOfThePress() {
        let controller = ViewportController()
        var seen: [ViewportModifierKeys] = []
        controller.onPick = { [unowned controller] _ in seen.append(controller.lastPickModifiers) }
        let press = PointerPress()

        read(faceHit(), into: controller, for: press, modifiers: [.shift, .command])
        #expect(controller.lastPickModifiers == [])
        press.released()
        #expect(seen == [[.shift, .command]])

        // A publication no press made leaves none of the last click's behind.
        for publish in [
            { controller.handlePick(result: nil, ndc: .zero) },
            { controller.handlePick(result: faceHit()) },
        ] {
            let clicked = PointerPress()
            read(faceHit(), into: controller, for: clicked, modifiers: .shift)
            clicked.released()
            publish()
            #expect(controller.lastPickModifiers == [])
        }
        #expect(seen.last == [])
    }

    @Test("A measurement point is added by a click and not by a drag, widget hits included")
    func measurementWaitsForAClick() {
        for layer in [PickLayer.userGeometry, .widget] {
            let controller = ViewportController()
            let delivered = Delivered(controller)
            controller.measurementMode = .distance

            let dragged = PointerPress()
            read(faceHit(layer: layer), into: controller, for: dragged, ndc: .zero)
            dragged.dragBegan()
            dragged.released()
            #expect(controller.pendingMeasurementPoints.isEmpty)

            let clicked = PointerPress()
            read(faceHit(layer: layer), into: controller, for: clicked, ndc: .zero)
            #expect(controller.pendingMeasurementPoints.isEmpty)
            clicked.released()
            #expect(controller.pendingMeasurementPoints.count == 1)
            #expect(delivered.user.isEmpty && delivered.widget.isEmpty)
        }
    }

    @Test("A held click's measurement point is the one under the pointer at the press")
    func measurementUsesTheCameraOfThePress() throws {
        // Looking straight down at the quad; the ndc below is inside its first triangle.
        var configuration = ViewportConfiguration()
        configuration.initialCameraState = CameraState(
            rotation: simd_quatf(angle: 0, axis: SIMD3(0, 0, 1)), distance: 10, pivot: .zero)
        let controller = ViewportController(configuration: configuration)
        controller.measurementMode = .distance
        let ndc = SIMD2<Float>(0.1, -0.05)
        let atPress = controller.cameraState
        let press = PointerPress()

        // The camera moves before the readback completes, and again before the release.
        controller.cameraController.zoom(factor: 3)
        try #require(controller.cameraState != atPress, "the camera did not move")
        read(faceHit(), into: controller, for: press, ndc: ndc, camera: atPress)
        controller.cameraController.zoom(factor: 3)
        press.released()

        let ray = Ray.fromCamera(ndc: ndc, cameraState: atPress, aspectRatio: 1)
        let expected = try #require(quad().worldHitPoint(ray: ray, triangleIndex: 0))
        let point = try #require(controller.pendingMeasurementPoints.first)
        #expect(simd_distance(point, expected) < 1e-5)
    }

    @Test("A held click on a heightfield is refined through the camera of the press")
    func heightfieldUsesTheCameraOfThePress() throws {
        let n = 10
        let field = try Heightfield(
            width: n, height: n, heights: [Float](repeating: 0, count: n * n),
            attributes: [UInt8](repeating: 0, count: n * n),
            ids: [UInt32](repeating: 0, count: n * n))
        func topDown(over x: Float, _ y: Float) -> CameraState {
            CameraState(
                distance: 50, pivot: SIMD3(x, y, 0), orthographicScale: 10, isOrthographic: true)
        }
        var configuration = ViewportConfiguration()
        configuration.initialCameraState = topDown(over: 7.5, 7.5)
        let controller = ViewportController(configuration: configuration)
        // The GPU hit cell 0; the ray through the centre of the press's view enters cell (2, 2).
        let value = PickEncoding.encode(objectIndex: 0, primitiveIndex: 0, kind: .face)
        let raw = try #require(
            PickResult(
                pickValue: value, indexMap: [0: "field"], layerMap: [:],
                heightfields: ["field": field]))
        let press = PointerPress()

        controller.handlePressPick(
            result: raw, press: press, ndc: .zero,
            bodies: [HeightfieldScene.body(field)], aspectRatio: 1,
            cameraState: topDown(over: 2.5, 2.5), modifiers: [])
        press.released()

        #expect(controller.pickResult?.heightfield?.cell == SIMD2(2, 2))
    }
}

// MARK: - The mouse

#if os(macOS)

    @Suite("macOS mouse events and the pick of a press (#313)")
    @MainActor
    struct MacPressPickTests {

        /// A view wired as `MetalViewportView` wires it, with the pick readback run by hand.
        @MainActor
        private final class Rig {
            let view = ScrollCaptureMTKView()
            let controller = ViewportController()
            /// One per press, in order: runs that press's readback.
            var readbacks: [() -> Void] = []

            init(hit: PickResult? = faceHit()) {
                view.onMouseDown = { [unowned self] _, _, _, modifiers in
                    let press = PointerPress()
                    readbacks.append {
                        self.controller.handlePressPick(
                            result: hit, press: press, ndc: .zero, bodies: [quad()], aspectRatio: 1,
                            cameraState: self.controller.cameraState, modifiers: modifiers)
                    }
                    return press
                }
                view.onDrag = { [unowned self] delta, modifiers in
                    controller.dispatch(.dragChanged(delta: delta, modifiers: modifiers))
                }
            }

            func send(
                _ type: NSEvent.EventType, at x: CGFloat = 50, _ y: CGFloat = 50,
                modifiers: NSEvent.ModifierFlags = []
            ) throws {
                let event = try #require(
                    NSEvent.mouseEvent(
                        with: type, location: CGPoint(x: x, y: y), modifierFlags: modifiers,
                        timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1,
                        pressure: 1))
                switch type {
                case .leftMouseDown: view.mouseDown(with: event)
                case .leftMouseDragged: view.mouseDragged(with: event)
                case .leftMouseUp: view.mouseUp(with: event)
                case .rightMouseDown: view.rightMouseDown(with: event)
                case .otherMouseDown: view.otherMouseDown(with: event)
                default: Issue.record("unhandled event type \(type.rawValue)")
                }
            }
        }

        @Test("A click picks on mouse-up")
        func click() throws {
            let rig = Rig()
            let delivered = Delivered(rig.controller)

            try rig.send(.leftMouseDown)
            rig.readbacks[0]()
            #expect(delivered.user.isEmpty)
            try rig.send(.leftMouseUp)
            #expect(delivered.user.count == 1)
        }

        @Test("A click quicker than the readback still picks")
        func quickClick() throws {
            let rig = Rig()
            let delivered = Delivered(rig.controller)

            try rig.send(.leftMouseDown)
            try rig.send(.leftMouseUp)
            #expect(delivered.user.isEmpty)
            rig.readbacks[0]()
            #expect(delivered.user.count == 1)
        }

        @Test(
            "A drag picks nothing, plain or with a modifier",
            arguments: [
                NSEvent.ModifierFlags(), .shift, .option, .command, .control,
            ])
        func drag(modifiers: NSEvent.ModifierFlags) throws {
            let rig = Rig()
            let delivered = Delivered(rig.controller)

            try rig.send(.leftMouseDown, modifiers: modifiers)
            rig.readbacks[0]()
            try rig.send(.leftMouseDragged, at: 80, 60, modifiers: modifiers)
            // Back where it started: it was still a drag.
            try rig.send(.leftMouseDragged, at: 50, 50, modifiers: modifiers)
            try rig.send(.leftMouseUp, modifiers: modifiers)
            #expect(delivered.user.isEmpty)
        }

        @Test("Movement too small to start a drag leaves a click")
        func jitterIsAClick() throws {
            let rig = Rig()
            let delivered = Delivered(rig.controller)

            var deltas: [SIMD2<Float>] = []
            rig.view.onDrag = { delta, _ in deltas.append(delta) }

            try rig.send(.leftMouseDown)
            rig.readbacks[0]()
            try rig.send(.leftMouseDragged, at: 52, 52)  // 2.8 pt
            try rig.send(.leftMouseUp, at: 52, 52)
            #expect(delivered.user.count == 1)
            #expect(deltas.isEmpty)
        }

        @Test("A drag starts at 3 pt and carries the whole movement since the press")
        func dragThreshold() throws {
            let rig = Rig()
            let delivered = Delivered(rig.controller)
            var deltas: [SIMD2<Float>] = []
            rig.view.onDrag = { delta, _ in deltas.append(delta) }

            try rig.send(.leftMouseDown)
            rig.readbacks[0]()
            try rig.send(.leftMouseDragged, at: 52, 50)
            try rig.send(.leftMouseDragged, at: 53, 50)
            try rig.send(.leftMouseUp, at: 53, 50)
            #expect(deltas == [SIMD2(3, 0)])
            #expect(delivered.user.isEmpty)
        }

        @Test("A click with modifiers keeps those of the mouse-down")
        func modifiersOfThePress() throws {
            let rig = Rig()
            try rig.send(.leftMouseDown, modifiers: .shift)
            rig.readbacks[0]()
            try rig.send(.leftMouseUp)  // shift already up
            #expect(rig.controller.lastPickModifiers == [.shift])
        }

        @Test("A press whose mouse-up never arrives picks nothing, and the next one picks")
        func lostMouseUp() throws {
            let rig = Rig()
            let delivered = Delivered(rig.controller)

            try rig.send(.leftMouseDown)
            rig.readbacks[0]()
            try rig.send(.leftMouseDown)
            rig.readbacks[1]()
            try rig.send(.leftMouseUp)
            #expect(delivered.user.count == 1)
        }

        @Test("The right and middle buttons start no press")
        func otherButtons() throws {
            let rig = Rig()
            try rig.send(.rightMouseDown)
            try rig.send(.otherMouseDown)
            #expect(rig.readbacks.isEmpty)
        }

        /// A host that worked round #313 by holding picks while the button is down.
        ///
        /// It applies what it held on release, and its release handler runs before the view's
        /// `mouseUp` (an `NSEvent` local monitor) or after it.
        @Test(
            "A host that holds picks while the button is down still gets the click's pick",
            arguments: [true, false], [true, false])
        func hostThatHolds(releaseHandlerFirst: Bool, readBeforeRelease: Bool) throws {
            let rig = Rig()
            var buttonDown = false
            var held: PickResult?
            var applied = 0
            rig.controller.onPick = { result in
                if buttonDown { held = result } else { applied += 1 }
            }
            func hostRelease() {
                buttonDown = false
                if held != nil { applied += 1 }
                held = nil
            }

            buttonDown = true
            try rig.send(.leftMouseDown)
            if readBeforeRelease { rig.readbacks[0]() }
            if releaseHandlerFirst { hostRelease() }
            try rig.send(.leftMouseUp)
            if !releaseHandlerFirst { hostRelease() }
            if !readBeforeRelease { rig.readbacks[0]() }

            #expect(applied == 1)
            #expect(held == nil)
        }
    }

    @Suite("MetalViewportView joins each press to its pick (#313)")
    @MainActor
    struct MetalViewportViewPressTests {

        private func find(in view: NSView) -> ScrollCaptureMTKView? {
            if let found = view as? ScrollCaptureMTKView { return found }
            return view.subviews.lazy.compactMap { find(in: $0) }.first
        }

        /// Polls for up to ten seconds: the whole suite shares the main actor and the GPU.
        private func wait(until condition: () -> Bool) async throws -> Bool {
            for _ in 0..<1_000 {
                if condition() { return true }
                try await Task.sleep(for: .milliseconds(10))
            }
            return false
        }

        @Test("On the real view a click publishes on mouse-up and a drag publishes nothing")
        func realView() async throws {
            var configuration = ViewportConfiguration()
            configuration.pickingConfiguration = PickingConfiguration(isEnabled: true)
            let controller = ViewportController(configuration: configuration)
            let delivered = Delivered(controller)
            let host = NSHostingView(
                rootView: MetalViewportView(controller: controller, bodies: .constant([quad()])))
            // Far off every screen and never ordered in, so nothing shows.
            let window = NSWindow(
                contentRect: CGRect(x: -20_000, y: -20_000, width: 200, height: 200),
                styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            var found: ScrollCaptureMTKView?
            _ = try await wait {
                host.layoutSubtreeIfNeeded()
                found = find(in: host)
                return (found?.bounds.width ?? 0) > 0
            }
            let view = try #require(found, "the hosted viewport made no MTKView")

            func event(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
                try #require(
                    NSEvent.mouseEvent(
                        with: type, location: CGPoint(x: x, y: 100), modifierFlags: [],
                        timestamp: 0, windowNumber: window.windowNumber, context: nil,
                        eventNumber: 0, clickCount: 1, pressure: 1))
            }
            // Long enough for the pick to be read back while the button is held. A pick
            // published then, not on release, is what #313 was.
            let held = Duration.milliseconds(300)

            view.mouseDown(with: try event(.leftMouseDown, 100))
            try await Task.sleep(for: held)
            #expect(delivered.user.isEmpty)
            view.mouseUp(with: try event(.leftMouseUp, 100))
            #expect(try await wait { delivered.user.count == 1 })

            view.mouseDown(with: try event(.leftMouseDown, 100))
            try await Task.sleep(for: held)
            view.mouseDragged(with: try event(.leftMouseDragged, 140))
            view.mouseUp(with: try event(.leftMouseUp, 140))
            try await Task.sleep(for: held)
            #expect(delivered.user.count == 1)
        }
    }
#endif
