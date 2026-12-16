// FrameRepeatTests.swift
// OCCTSwiftViewport Tests
//
// The same opaque scene must render to the same bytes every time (#297). Lit surfaces drawn with
// blending on did not: where one surface covered part of another's 2 x 2 pixel quads, the
// screen-space derivatives behind the curvature term and the `.flat` normals varied from render to
// render, moving a few pixels by a level or so of 255. A single comparison misses it, so each
// scene is rendered many times. The issue reported orthographic frames with a `.dots` grid, so the
// scenes draw one, although the grid was not the cause.
//
// The `.flat` normals were also wrong at some pixels in every render, so one test compares a `.flat`
// frame with the same triangles carrying their face normals as vertex data. It also fails if
// `shadedFragmentBody` loses its discard (#323).

import CoreGraphics
import Foundation
import SwiftUI
import Testing
import simd

@testable import OCCTSwiftViewport

/// The scenes: one for each surface path where a small scene caught the fault.
///
/// The tessellated, skirt and overlay paths have none: with blending restored on one of them, no
/// small scene tried here varied often enough to fail.
enum FrameRepeatScene: String, CaseIterable, CustomTestStringConvertible {
    case shaded, flat, sectioned, directMesh, heightfield, holedHeightfield, meshShader

    var testDescription: String { rawValue }

    var displayMode: DisplayMode { self == .flat ? .flat : .shaded }

    var quality: RenderingQuality { self == .meshShader ? .maximum : .standard }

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

    /// A slab with a sphere through it, or a ridged terrain whose near ridges hide far ones, whole
    /// or with cells that hold no surface (#298).
    func bodies() throws -> [ViewportBody] {
        if self == .heightfield { return [try Self.ridges()] }
        if self == .holedHeightfield { return [try Self.holedRidges()] }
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

    private static func ridgeHeights(side: Int) -> [Float] {
        var heights = [Float](repeating: 0, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                heights[y * side + x] =
                    1.6 * sin(Float(x) * 0.23) * cos(Float(y) * 0.17)
                    + 0.4 * sin(Float(x + y) * 0.7)
            }
        }
        return heights
    }

    private static func ridges(side: Int = 129) throws -> ViewportBody {
        let field = try Heightfield(
            width: side, height: side, origin: SIMD2(-6, -6),
            cellSize: SIMD2(repeating: 12 / Float(side - 1)), heights: ridgeHeights(side: side))
        return ViewportBody(
            id: "ridges", vertexData: [], indices: [], edges: [],
            color: SIMD4(0.3, 0.6, 0.3, 1), heightfield: field)
    }

    /// `ridges` with a grid of small holes, so it is drawn through the pipelines of a field with
    /// empty cells.
    private static func holedRidges() throws -> ViewportBody {
        let body = try ridges()
        let field = try #require(body.heightfield)
        for y in stride(from: 6, to: 128, by: 12) {
            for x in stride(from: 6, to: 128, by: 12) {
                field.replace(
                    region: HeightfieldRegion(x: x, y: y, width: 2, height: 2),
                    heights: [Float](repeating: Heightfield.emptyHeight, count: 4))
            }
        }
        return body
    }

    /// A terrain coarse enough to draw at full resolution, and the same triangles as a mesh with one
    /// normal per face.
    static func facetedRidges() throws -> (heightfield: ViewportBody, mesh: ViewportBody) {
        let side = 33
        let heightfield = try ridges(side: side)
        let field = try #require(heightfield.heightfield)
        let heights = ridgeHeights(side: side)
        var vertices: [Float] = []
        var indices: [UInt32] = []
        func point(_ x: Int, _ y: Int) -> SIMD3<Float> {
            let xy = field.origin + (SIMD2(Float(x), Float(y)) + 0.5) * field.cellSize
            return SIMD3(xy.x, xy.y, heights[y * side + x])
        }
        for y in 0..<(side - 1) {
            for x in 0..<(side - 1) {
                let corners = [
                    point(x, y), point(x + 1, y), point(x + 1, y + 1), point(x, y + 1),
                ]
                for triangle in [[0, 1, 2], [0, 2, 3]] {
                    let p = triangle.map { corners[$0] }
                    let normal = simd_normalize(simd_cross(p[1] - p[0], p[2] - p[0]))
                    for vertex in p {
                        indices.append(UInt32(indices.count))
                        vertices += [vertex.x, vertex.y, vertex.z, normal.x, normal.y, normal.z]
                    }
                }
            }
        }
        let mesh = ViewportBody(
            id: "facets", vertexData: vertices, indices: indices, edges: [],
            color: heightfield.color)
        return (heightfield, mesh)
    }
}

@MainActor
@Suite("Opaque lit frames (#297)")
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
        options.renderingQuality = scene.quality
        options.showGrid = true
        options.gridStyle = .dots
        options.showAxes = true
        let bodies = try scene.bodies()
        let empty = try ParityRender.render([], options, renderer: renderer).pixels

        var frames: Set<[UInt8]> = []
        for _ in 0..<Self.renders {
            frames.insert(
                try ParityRender.render(bodies, options, renderer: renderer).pixels)
        }
        #expect(frames.count == 1, "\(frames.count) different frames")
        Self.expectSurfaces(in: frames.first, over: empty)
    }

    @Test("A .flat frame matches the same triangles with face normals")
    func flatNormals() throws {
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        var options = ParityRender.options(displayMode: .flat)
        options.width = 160
        options.height = 120
        options.cameraState = FrameRepeatScene.camera
        options.msaaSampleCount = 1
        let scene = try FrameRepeatScene.facetedRidges()

        let flat = try ParityRender.render([scene.heightfield], options, renderer: renderer)
        options.displayMode = .shaded
        let reference = try ParityRender.render([scene.mesh], options, renderer: renderer)

        let wrong = zip(flat.pixels, reference.pixels).filter { abs(Int($0) - Int($1)) > 1 }.count
        #expect(wrong == 0, "\(wrong) channel values differ from the face-normal frame")
        let empty = try ParityRender.render([], options, renderer: renderer)
        Self.expectSurfaces(in: reference.pixels, over: empty.pixels)
    }

    @Test("Live", arguments: FrameRepeatScene.allCases)
    func live(scene: FrameRepeatScene) throws {
        var configuration = ViewportConfiguration()
        configuration.initialCameraState = FrameRepeatScene.camera
        configuration.displayMode = scene.displayMode
        configuration.lightingConfiguration = ParityRender.plainLighting
        configuration.gridStyle = .dots
        configuration.renderingQuality = scene.quality
        configuration.enableSilhouettes = false
        configuration.enableTAA = false
        configuration.msaaSampleCount = 1
        let controller = ViewportController(configuration: configuration)
        controller.clipPlanes = scene.clipPlanes
        let bodies = try scene.bodies()
        guard
            let renderer = ViewportRenderer(controller: controller, bodies: .constant(bodies)),
            let blank = ViewportRenderer(controller: controller, bodies: .constant([]))
        else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let empty = try #require(
            blank.renderHeadlessBGRA(
                width: 160, height: 120, backgroundColor: SIMD4(0, 0, 0, 1)))

        var frames: Set<[UInt8]> = []
        for _ in 0..<Self.renders {
            let frame = renderer.renderHeadlessBGRA(
                width: 160, height: 120, backgroundColor: SIMD4(0, 0, 0, 1))
            frames.insert(try #require(frame))
        }
        #expect(frames.count == 1, "\(frames.count) different frames")
        Self.expectSurfaces(in: frames.first, over: empty)
    }

    /// Guards against frames that agree because no surface was drawn.
    private static func expectSurfaces(in frame: [UInt8]?, over empty: [UInt8]) {
        let drawn = zip(frame ?? empty, empty).filter { $0 != $1 }.count
        #expect(drawn > 4000, "only \(drawn) channel values differ from the empty frame")
    }
}
