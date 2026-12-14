// FrameRepeatTests.swift
// OCCTSwiftViewport Tests
//
// The same opaque scene must render to the same bytes every time (#297). Lit surfaces drawn with
// blending on did not: where one surface covered part of another's 2 x 2 pixel quads, the
// screen-space derivatives behind the curvature term and the `.flat` normals varied from render to
// render, moving a few pixels by a level or so of 255. A single comparison misses it, so each
// scene is rendered many times.

import CoreGraphics
import Foundation
import SwiftUI
import Testing
import simd

@testable import OCCTSwiftViewport

/// The scenes: the mesh and heightfield surfaces, and the two shader paths that vary most.
///
/// Each gave several different frames in 20 renders before the fix, on an M4. The overlay layer is
/// not here: it varied only in a 30-body scene, and too rarely for a test to catch.
enum FrameRepeatScene: String, CaseIterable, CustomTestStringConvertible {
    case shaded, flat, sectioned, directMesh, heightfield

    var testDescription: String { rawValue }

    var displayMode: DisplayMode { self == .flat ? .flat : .shaded }

    var clipPlanes: [ClipPlane] {
        self == .sectioned ? [ClipPlane(normal: SIMD3(1, 0, 0), distance: 2)] : []
    }

    /// Orthographic and tilted, as in the frames that varied.
    static var camera: CameraState {
        var camera = CameraState(distance: 20)
        camera.rotation = simd_quatf(angle: 0.5, axis: simd_normalize(SIMD3<Float>(1, 0.3, 0)))
        camera.isOrthographic = true
        camera.orthographicScale = 9
        return camera
    }

    /// A slab with a sphere through it, or a ridged terrain whose near ridges hide far ones.
    func bodies() throws -> [ViewportBody] {
        if self == .heightfield { return [try Self.ridges()] }
        var slab = ViewportBody.box(
            id: "slab", width: 10, height: 10, depth: 1, color: SIMD4(0.2, 0.2, 0.8, 1))
        var sphere = ViewportBody.sphere(id: "sphere", radius: 4, color: SIMD4(0.8, 0.3, 0.2, 1))
        if self == .directMesh {
            slab = Self.directMesh(slab)
            sphere = Self.directMesh(sphere)
        }
        return [slab, sphere]
    }

    /// The same mesh with positions and normals de-interleaved.
    private static func directMesh(_ body: ViewportBody) -> ViewportBody {
        var positions: [Float] = []
        var normals: [Float] = []
        for start in stride(from: 0, to: body.vertexData.count, by: 6) {
            positions += body.vertexData[start..<start + 3]
            normals += body.vertexData[start + 3..<start + 6]
        }
        return ViewportBody.directMesh(
            id: body.id, positions: positions, normals: normals, indices: body.indices,
            color: body.color)
    }

    private static func ridges() throws -> ViewportBody {
        let side = 129
        var heights = [Float](repeating: 0, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                heights[y * side + x] =
                    1.6 * sin(Float(x) * 0.23) * cos(Float(y) * 0.17)
                    + 0.4 * sin(Float(x + y) * 0.7)
            }
        }
        let field = try Heightfield(
            width: side, height: side, origin: SIMD2(-6, -6),
            cellSize: SIMD2(repeating: 12 / Float(side - 1)), heights: heights)
        return ViewportBody(
            id: "ridges", vertexData: [], indices: [], edges: [],
            color: SIMD4(0.3, 0.6, 0.3, 1), heightfield: field)
    }
}

@MainActor
@Suite("Opaque frames repeat byte for byte (#297)")
struct FrameRepeatTests {

    private static let renders = 20

    @Test("Offscreen", arguments: FrameRepeatScene.allCases)
    func offscreen(scene: FrameRepeatScene) throws {
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        var options = ParityRender.options(displayMode: scene.displayMode)
        options.width = 160
        options.height = 120
        options.cameraState = FrameRepeatScene.camera
        options.msaaSampleCount = 1
        options.clipPlanes = scene.clipPlanes
        let bodies = try scene.bodies()

        var frames: Set<[UInt8]> = []
        for _ in 0..<Self.renders {
            frames.insert(
                try ParityRender.render(bodies, options, renderer: renderer).pixels)
        }
        #expect(frames.count == 1, "\(frames.count) different frames")
    }

    @Test("Live", arguments: FrameRepeatScene.allCases)
    func live(scene: FrameRepeatScene) throws {
        var configuration = ViewportConfiguration()
        configuration.initialCameraState = FrameRepeatScene.camera
        configuration.displayMode = scene.displayMode
        configuration.lightingConfiguration = ParityRender.plainLighting
        configuration.showGrid = false
        configuration.showAxes = false
        configuration.enableSilhouettes = false
        configuration.enableTAA = false
        configuration.msaaSampleCount = 1
        let controller = ViewportController(configuration: configuration)
        controller.clipPlanes = scene.clipPlanes
        let bodies = try scene.bodies()
        guard
            let renderer = ViewportRenderer(controller: controller, bodies: .constant(bodies))
        else {
            Issue.record("Metal device unavailable; skipping")
            return
        }

        var frames: Set<[UInt8]> = []
        for _ in 0..<Self.renders {
            let frame = renderer.renderHeadlessBGRA(
                width: 160, height: 120, backgroundColor: SIMD4(0, 0, 0, 1))
            frames.insert(try #require(frame))
        }
        #expect(frames.count == 1, "\(frames.count) different frames")
    }
}
