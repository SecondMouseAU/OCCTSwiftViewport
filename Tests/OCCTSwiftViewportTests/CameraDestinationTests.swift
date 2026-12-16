// CameraDestinationTests.swift
// OCCTSwiftViewport Tests
//
// Issue #325: a camera call that changes only part of the view (a standard view, a ViewCube
// region, focusOn, the projection toggle, the release snap) built its target from the camera as
// it was, so one made while an animation ran threw that animation's destination away. The tests
// make two calls back to back, or partway through the first, and compare the camera they end at
// with the one reached by waiting for the first call to finish.

import CoreGraphics
import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

/// A programmatic camera call, as a host makes it.
enum CameraCall: String, CaseIterable, Sendable, CustomTestStringConvertible {
    case focus, focusKeepingDistance, frontView, isometricView, cubeRegion, toggleProjection,
        state, reset

    var testDescription: String { rawValue }

    @MainActor
    func run(on vc: ViewportController) {
        switch self {
        case .focus: vc.focusOn(point: SIMD3(10, 20, 5), distance: 40)
        case .focusKeepingDistance: vc.focusOn(point: SIMD3(-3, 4, 1))
        case .frontView: vc.goToStandardView(.front)
        case .isometricView: vc.goToStandardView(.isometricBackLeft)
        case .cubeRegion: vc.goToRegion(.topFrontRight)
        case .toggleProjection: vc.toggleProjection()
        case .state:
            vc.animateTo(CameraState(distance: 25, pivot: SIMD3(1, 2, 3), orthographicScale: 9))
        case .reset: vc.reset()
        }
    }
}

@MainActor
@Suite("Camera calls made during an animation keep its destination (#325)")
struct CameraDestinationTests {

    // MARK: - Helpers

    private static let focusPoint = SIMD3<Float>(10, 20, 5)

    /// Ticks the camera at 60 Hz until nothing moves, or two simulated seconds have passed.
    private func settle(_ vc: ViewportController) {
        for _ in 0..<120 where vc.cameraController.advance(by: 1.0 / 60) {}
    }

    private func tick(_ vc: ViewportController, frames: Int) {
        for _ in 0..<frames { _ = vc.cameraController.advance(by: 1.0 / 60) }
    }

    private func expectSame(
        _ a: CameraState, _ b: CameraState, _ label: String = "",
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let message: Comment = "\(label): \(a) vs \(b)"
        #expect(
            abs(simd_dot(a.rotation.vector, b.rotation.vector)) > 0.99999, message,
            sourceLocation: sourceLocation)
        #expect(simd_distance(a.pivot, b.pivot) < 1e-3, message, sourceLocation: sourceLocation)
        #expect(abs(a.distance - b.distance) < 1e-3, message, sourceLocation: sourceLocation)
        #expect(a.isOrthographic == b.isOrthographic, message, sourceLocation: sourceLocation)
        #expect(
            abs(a.orthographicScale - b.orthographicScale) < 1e-3, message,
            sourceLocation: sourceLocation)
        #expect(abs(a.fieldOfView - b.fieldOfView) < 1e-4, message, sourceLocation: sourceLocation)
    }

    /// The camera reached by `first`, left to finish, then `second`.
    private func stateAfterWaiting(_ first: CameraCall, _ second: CameraCall) -> CameraState {
        let vc = ViewportController()
        first.run(on: vc)
        settle(vc)
        second.run(on: vc)
        settle(vc)
        return vc.cameraState
    }

    // MARK: - The reported case

    @Test("focusOn then goToStandardView at once ends at the focus")
    func focusThenStandardView() {
        let vc = ViewportController()
        vc.focusOn(point: Self.focusPoint, distance: 40)
        vc.goToStandardView(.front)
        settle(vc)
        #expect(simd_distance(vc.cameraState.pivot, Self.focusPoint) < 1e-4)
        #expect(abs(vc.cameraState.distance - 40) < 1e-4)
        #expect(vc.cameraState.isOrthographic)
        let front = StandardView.front.rotation.vector
        #expect(abs(simd_dot(vc.cameraState.rotation.vector, front)) > 0.99999)
    }

    // MARK: - Every pair of calls

    @Test(
        "Two calls at once end where waiting between them does",
        arguments: CameraCall.allCases, CameraCall.allCases)
    func backToBack(first: CameraCall, second: CameraCall) {
        let vc = ViewportController()
        first.run(on: vc)
        second.run(on: vc)
        settle(vc)
        expectSame(vc.cameraState, stateAfterWaiting(first, second), "\(first), \(second)")
    }

    @Test(
        "A call made partway through an animation ends where waiting does",
        arguments: CameraCall.allCases, CameraCall.allCases)
    func midFlight(first: CameraCall, second: CameraCall) {
        let vc = ViewportController()
        first.run(on: vc)
        // 9 frames of a 0.3 s animation: past the projection switch, which is at half way.
        tick(vc, frames: 9)
        second.run(on: vc)
        settle(vc)
        expectSame(vc.cameraState, stateAfterWaiting(first, second), "\(first), \(second)")
    }

    @Test("Three calls at once compose")
    func threeCalls() {
        let vc = ViewportController()
        vc.goToStandardView(.front)
        vc.focusOn(point: Self.focusPoint, distance: 40)
        vc.goToRegion(.topFrontRight)
        settle(vc)
        #expect(simd_distance(vc.cameraState.pivot, Self.focusPoint) < 1e-4)
        #expect(vc.cameraState.isOrthographic)
        let height = 40 * 2 * tan(vc.cameraState.fieldOfView * .pi / 360)
        #expect(abs(vc.cameraState.orthographicScale - height) < 1e-3)
    }

    @Test("An instant call during an animation jumps to the composed view and stops it")
    func instantCall() {
        let vc = ViewportController()
        vc.focusOn(point: Self.focusPoint, distance: 40)
        vc.goToStandardView(.front, duration: 0)
        #expect(!vc.cameraController.isAnimating)
        #expect(simd_distance(vc.cameraState.pivot, Self.focusPoint) < 1e-4)
        #expect(abs(vc.cameraState.distance - 40) < 1e-4)

        let other = ViewportController()
        other.goToStandardView(.front)
        other.focusOn(point: Self.focusPoint, animated: false)
        #expect(!other.cameraController.isAnimating)
        #expect(other.cameraState.isOrthographic)
        #expect(simd_distance(other.cameraState.pivot, Self.focusPoint) < 1e-4)
    }

    @Test(
        "Framing bounds then turning to a standard view shows all of them from that view",
        arguments: [StandardView.top, .isometricFrontRight], [StandardView.top, .isometricBackLeft])
    func fitThenStandardView(from start: StandardView, to view: StandardView) {
        let bounds = BoundingBox(min: SIMD3(8, 18, 3), max: SIMD3(12, 22, 7))
        var config = ViewportConfiguration()
        config.initialCameraState = start.cameraState(distance: 12)
        let vc = ViewportController(configuration: config)
        vc.animateTo(vc.cameraState.fit(to: bounds, aspectRatio: 1))
        vc.goToStandardView(view)
        settle(vc)
        let state = vc.cameraState
        #expect(simd_distance(state.pivot, bounds.center) < 1e-4)
        #expect(state.isOrthographic == view.isOrthographic)
        // The bounding sphere is inside the view.
        let radius = bounds.diagonalLength / 2
        if state.isOrthographic {
            #expect(state.orthographicScale >= 2 * radius)
        } else {
            #expect(state.distance >= radius / sin(state.fieldOfView * .pi / 360))
        }
    }

    // MARK: - No stale destination

    @Test("A finished animation leaves no destination behind")
    func finishedAnimation() {
        let vc = ViewportController()
        vc.focusOn(point: Self.focusPoint, distance: 40)
        settle(vc)
        vc.handlePan(translation: CGSize(width: 50, height: 20))
        let panned = vc.cameraState
        vc.goToStandardView(.front)
        settle(vc)
        #expect(simd_distance(vc.cameraState.pivot, panned.pivot) < 1e-4)
    }

    @Test("A cancelled animation leaves no destination behind")
    func cancelledAnimation() {
        let vc = ViewportController()
        vc.focusOn(point: Self.focusPoint, distance: 40)
        tick(vc, frames: 3)
        vc.cameraController.cancelAnimation()
        let stopped = vc.cameraState
        vc.goToStandardView(.front)
        settle(vc)
        #expect(simd_distance(vc.cameraState.pivot, stopped.pivot) < 1e-4)
        #expect(abs(vc.cameraState.distance - stopped.distance) < 1e-3)
    }

    @Test(
        "A gesture that interrupts an animation leaves no destination behind",
        arguments: [
            ViewportInputEvent.dragChanged(delta: SIMD2(8, 3), modifiers: []),
            .twoFingerPanChanged(translation: SIMD2(9, 14)),
            .pinchChanged(scale: 1.3),
            .scroll(delta: 1, cursorNDC: .zero, aspectRatio: 4 / 3),
            .rotateChanged(radians: 0.2),
        ])
    func gestureInterrupts(event: ViewportInputEvent) {
        let vc = ViewportController()
        vc.focusOn(point: Self.focusPoint, distance: 40)
        tick(vc, frames: 3)
        vc.dispatch(event)
        #expect(!vc.cameraController.isAnimating)
        let taken = vc.cameraState
        vc.goToStandardView(.front)
        settle(vc)
        #expect(simd_distance(vc.cameraState.pivot, taken.pivot) < 1e-4)
        #expect(abs(vc.cameraState.distance - taken.distance) < 1e-3)
    }

    // MARK: - The dynamic pivot's animation

    @Test("A standard view during a pivot move ends at the pivot it was moving to")
    func pivotMove() {
        func run(waiting: Bool) -> CameraState {
            let vc = ViewportController()
            vc.cameraController.adjustPivot(to: SIMD3(2, 1, -3), duration: 0.15)
            tick(vc, frames: 3)
            if waiting { settle(vc) }
            vc.goToStandardView(.front)
            settle(vc)
            return vc.cameraState
        }
        let composed = run(waiting: false)
        #expect(simd_distance(composed.pivot, SIMD3(2, 1, -3)) < 1e-3)
        expectSame(composed, run(waiting: true))
    }

    @Test("A standard view during a pivot slide ends at the depth it was sliding to")
    func pivotSlide() {
        func run(waiting: Bool) -> CameraState {
            let vc = ViewportController()
            let start = vc.cameraState
            vc.cameraController.slidePivotAlongLineOfSight(
                toDepthOf: start.position + start.viewDirection * 16, duration: 0.15)
            tick(vc, frames: 3)
            if waiting { settle(vc) }
            vc.goToStandardView(.front)
            settle(vc)
            return vc.cameraState
        }
        let composed = run(waiting: false)
        #expect(abs(composed.distance - 16) < 1e-3)
        expectSame(composed, run(waiting: true))
    }

    // MARK: - The release snap

    @Test("The snap on a slow release keeps where a running animation was going")
    func releaseSnap() {
        var config = ViewportConfiguration()
        config.initialCameraState = StandardView.front.cameraState(distance: 12)
        let vc = ViewportController(configuration: config)
        vc.focusOn(point: Self.focusPoint)
        vc.endOrbit(velocity: .zero)
        settle(vc)
        #expect(simd_distance(vc.cameraState.pivot, Self.focusPoint) < 1e-4)
    }

    // MARK: - Orthographic eye

    @Test("With scene bounds, a composed orthographic view ends like a waited one")
    func orthographicEyePlacement() {
        func run(waiting: Bool) -> CameraState {
            var config = ViewportConfiguration()
            config.initialCameraState = StandardView.top.cameraState(distance: 2)
            let vc = ViewportController(configuration: config)
            vc.cameraController.sceneBoundsProvider = {
                BoundingBox(min: SIMD3(-30, -30, -30), max: SIMD3(30, 30, 30))
            }
            // Far below the bounds' centre: the top view then places its eye much further
            // back than the front view needs, so the distance shows whether the composed
            // call started from the placed eye, as the waited one does.
            vc.focusOn(point: SIMD3(1, 2, -20))
            if waiting { settle(vc) }
            vc.goToStandardView(.front)
            settle(vc)
            return vc.cameraState
        }
        expectSame(run(waiting: false), run(waiting: true))
    }
}
