// TAAHistoryRestartTests.swift
// OCCTSwiftViewport Tests
//
// Issue #305: the TAA history was restarted only by a camera move, an animation, an edited
// heightfield, the quality settings (#290) and a resize. Any other change under a still camera was
// blended into the history of the old picture, which progressive accumulation (weight N/(N+1), no
// clamp) keeps for hundreds of frames. After a change, the frames of a converged viewport must now
// be the frames a new viewport of the new scene draws.

import Metal
import SwiftUI
import Testing
import simd

@testable import OCCTSwiftViewport

/// Bodies a test changes behind a `Binding`, as a host's model does: nothing is announced.
@MainActor
final class BodiesBox {
    var bodies: [ViewportBody]

    init(_ bodies: [ViewportBody]) {
        self.bodies = bodies
    }

    var binding: Binding<[ViewportBody]> {
        Binding(get: { self.bodies }, set: { self.bodies = $0 })
    }
}

/// One change to what a viewport shows, made under a still camera.
enum PictureChange: String, CaseIterable, Sendable {
    case bodyColor, bodyTransform, bodyHidden, bodyAdded, bodyRemoved, bodyGeometry
    case displayMode, lighting, clipPlane, selection, hover, background, grid, edgeLines
    case camera

    @MainActor
    func apply(_ controller: ViewportController, _ box: BodiesBox) {
        switch self {
        case .bodyColor: box.bodies[0].color = SIMD4(0.1, 0.9, 0.2, 1)
        case .bodyTransform:
            box.bodies[0].transform = ViewportRenderBattery.translation(-0.7, 0.5, 0)
        case .bodyHidden: box.bodies[0].isVisible = false
        case .bodyAdded:
            box.bodies.append(
                .box(id: "added", width: 0.5, height: 1.6, depth: 0.5, color: SIMD4(1, 0, 1, 1)))
        case .bodyRemoved: box.bodies.removeFirst()
        case .bodyGeometry:
            // Moves the box's vertices, as an edit that rebuilds the body does.
            var vertexData = box.bodies[0].vertexData
            for i in stride(from: 1, to: vertexData.count, by: 6) { vertexData[i] *= 1.8 }
            box.bodies[0].vertexData = vertexData
        case .displayMode: controller.displayMode = .wireframe
        case .lighting: controller.lightingConfiguration.keyLight.intensity *= 0.3
        case .clipPlane:
            controller.clipPlanes = [ClipPlane(normal: SIMD3(-1, 0, 0), distance: -0.7)]
        case .selection: controller.selectedBodyIDs = ["box"]
        case .hover: controller.hoveredBodyID = "sphere"
        case .background: controller.backgroundColor = SIMD4(0.2, 0.3, 0.5, 1)
        case .grid: controller.showGrid = true
        case .edgeLines:
            controller.displayMode = .shadedWithEdges
            controller.edgeIntensity = 0.3
        case .camera: controller.cameraController.zoom(factor: 1.4)
        }
    }
}

@MainActor
@Suite("TAA history restarts when the picture changes (#305)")
struct TAAHistoryRestartTests {

    static let width = 160
    static let height = 120
    /// Frames to accumulate before the change, and to draw after it.
    static let converging = 40
    static let after = 8

    struct Viewport {
        let controller: ViewportController
        let box: BodiesBox
        let renderer: ViewportRenderer

        @MainActor
        func frames(_ count: Int) -> [UInt8]? {
            renderer.renderHeadlessBGRA(
                width: TAAHistoryRestartTests.width, height: TAAHistoryRestartTests.height,
                backgroundColor: controller.backgroundColor, frameCount: count)
        }
    }

    /// A viewport with `progressive` or standard TAA on, over the battery's box and sphere.
    static func viewport(progressive: Bool, change: PictureChange? = nil) throws -> Viewport {
        var lighting = LightingConfiguration.threePoint
        lighting.shadowsEnabled = false
        lighting.enableSSAO = false
        let bodies = ViewportRenderBattery.standardBodies()
        let controller = ViewportController(
            configuration: ViewportConfiguration(
                initialCameraState: ViewportRenderBattery.fittedCamera(for: bodies),
                lightingConfiguration: lighting, showAxes: false, showGrid: false,
                enableTAA: true))
        controller.enableProgressiveAccumulation = progressive
        let box = BodiesBox(bodies)
        change?.apply(controller, box)
        let renderer = try #require(ViewportRenderer(controller: controller, bodies: box.binding))
        return Viewport(controller: controller, box: box, renderer: renderer)
    }

    @Test(
        "After a change, a converged viewport draws what a new viewport of the new scene draws",
        arguments: [true, false], PictureChange.allCases)
    func restarts(progressive: Bool, change: PictureChange) throws {
        let converged = try Self.viewport(progressive: progressive)
        let before = try #require(converged.frames(Self.converging))
        change.apply(converged.controller, converged.box)
        let changed = try #require(converged.frames(Self.after))

        let fresh = try Self.viewport(progressive: progressive, change: change)
        let expected = try #require(fresh.frames(Self.after))

        // The premise: the change shows at all.
        #expect(
            ViewportRenderBattery.compare(expected, before).differingPixels > 0,
            "\(change) does not change the picture")
        let stale = ViewportRenderBattery.compare(changed, expected)
        #expect(
            stale.differingPixels == 0,
            """
            \(change), progressive \(progressive): \(stale.differingPixels) pixels differ, by up to \
            \(stale.maxChannelDelta) levels
            """)
    }

    @Test("A still picture keeps accumulating")
    func stillPictureAccumulates() throws {
        let viewport = try Self.viewport(progressive: true)
        _ = try #require(viewport.frames(5))
        #expect(viewport.renderer.taaFrameIndex == 5)
        _ = try #require(viewport.frames(1))
        #expect(viewport.renderer.taaFrameIndex == 6)
        // A body rebuilt with the same values is a new body, so the history restarts.
        viewport.box.bodies = ViewportRenderBattery.standardBodies()
        _ = try #require(viewport.frames(1))
        #expect(viewport.renderer.taaFrameIndex == 1)
        // The same array assigned back is not a change.
        let same = viewport.box.bodies
        viewport.box.bodies = same
        _ = try #require(viewport.frames(1))
        #expect(viewport.renderer.taaFrameIndex == 2)
    }
}
