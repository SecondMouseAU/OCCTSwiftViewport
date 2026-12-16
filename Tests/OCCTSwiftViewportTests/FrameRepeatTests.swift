// FrameRepeatTests.swift
// OCCTSwiftViewport Tests
//
// The same scene must render to the same bytes every time (#297, #323). Lit surfaces drawn with
// blending on did not: where one surface covered part of another's 2 x 2 pixel quads, the
// screen-space derivatives behind the curvature term and the `.flat` normals varied from render to
// render, moving a few pixels by a level or so of 255. A single comparison misses it, so each
// scene is rendered many times. The issue reported orthographic frames with a `.dots` grid, so the
// scenes draw one, although the grid was not the cause.
//
// The `.flat` normals were also wrong at some pixels in every render, so one test compares a `.flat`
// frame with the same triangles carrying their face normals as vertex data. It also fails if
// `shadedFragmentBody` loses its discard.
//
// A translucent surface has to be blended, and at one sample per pixel takes fragment functions of
// its own to get the same derivatives (#323), so one test compares a surface drawn at an alpha just
// under 1 with the same surface drawn opaque.

import CoreGraphics
import Foundation
import Metal
import SwiftUI
import Testing
import simd

@testable import OCCTSwiftViewport

/// The scenes: one for each surface path where a small scene caught the fault.
///
/// The tessellated, skirt and overlay paths have none: with blending restored on one of them, no
/// small scene tried here varied often enough to fail.
enum FrameRepeatScene: String, CaseIterable, CustomTestStringConvertible {
    case shaded, flat, sectioned, directMesh, heightfield, holedHeightfield, meshShader, xray

    var testDescription: String { rawValue }

    /// Whether a blended surface can take fragment functions of its own (#323).
    static let hasBarycentrics =
        MTLCreateSystemDefaultDevice()?.supportsShaderBarycentricCoordinates ?? false

    /// Every scene, less the translucent one where the device keeps the old functions for it.
    static let repeatable = allCases.filter { $0 != .xray || hasBarycentrics }

    var displayMode: DisplayMode {
        switch self {
        case .flat: .flat
        case .xray: .xray
        default: .shaded
        }
    }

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

/// One body for each lit surface path, to draw translucent and compare with itself drawn opaque.
enum TranslucentSurface: String, CaseIterable, CustomTestStringConvertible {
    case mesh, directMesh, refinedMesh, heightfield, holedHeightfield

    var testDescription: String { rawValue }

    var quality: RenderingQuality { self == .refinedMesh ? .maximum : .standard }

    /// The sphere of a mesh scene, or the terrain.
    func body() throws -> ViewportBody {
        let scene: FrameRepeatScene =
            switch self {
            case .mesh, .refinedMesh: .shaded
            case .directMesh: .directMesh
            case .heightfield: .heightfield
            case .holedHeightfield: .holedHeightfield
            }
        return try #require(try scene.bodies().last)
    }

    /// Straight down, so that no part of the terrain hides another (a translucent surface does not
    /// hide itself), and off the lines between its cells, where two of them tie.
    static var camera: CameraState {
        var camera = CameraState(distance: 20)
        camera.rotation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1))
        camera.pivot = SIMD3(0.0137, 0.0071, 0)
        camera.isOrthographic = true
        camera.orthographicScale = 14
        return camera
    }
}

@MainActor
@Suite("Lit frames that repeat (#297, #323)")
struct FrameRepeatTests {

    private static let renders = 20

    @Test("Offscreen", arguments: FrameRepeatScene.repeatable)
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

    @Test(
        "A translucent surface matches the opaque one",
        .enabled(if: FrameRepeatScene.hasBarycentrics), arguments: TranslucentSurface.allCases,
        [DisplayMode.shaded, .flat])
    func translucent(surface: TranslucentSurface, mode: DisplayMode) throws {
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        var options = ParityRender.options(displayMode: mode)
        options.width = 160
        options.height = 120
        options.cameraState = TranslucentSurface.camera
        options.msaaSampleCount = 1
        options.renderingQuality = surface.quality
        let opaque = try surface.body()
        var translucent = opaque
        translucent.color.w = 0.999

        let empty = try ParityRender.render([], options, renderer: renderer).pixels
        let offscreen = try ParityRender.render([opaque], options, renderer: renderer).pixels
        Self.expectClose(
            try ParityRender.render([translucent], options, renderer: renderer).pixels,
            to: offscreen, "offscreen")
        Self.expectSurfaces(in: offscreen, over: empty)

        let live = try Self.liveFrame(opaque, mode: mode, quality: surface.quality)
        Self.expectClose(
            try Self.liveFrame(translucent, mode: mode, quality: surface.quality), to: live, "live")
    }

    /// The live renderer's frame of one body, with one sample per pixel and nothing else drawn.
    private static func liveFrame(
        _ body: ViewportBody, mode: DisplayMode, quality: RenderingQuality
    ) throws -> [UInt8] {
        var configuration = liveConfiguration(mode: mode, quality: quality)
        configuration.initialCameraState = TranslucentSurface.camera
        configuration.showGrid = false
        configuration.showAxes = false
        let controller = ViewportController(configuration: configuration)
        let renderer = try #require(
            ViewportRenderer(controller: controller, bodies: .constant([body])))
        // The renderer holds its controller weakly.
        return try withExtendedLifetime(controller) {
            try #require(
                renderer.renderHeadlessBGRA(
                    width: 160, height: 120, backgroundColor: SIMD4(0, 0, 0, 1)))
        }
    }

    private static func liveConfiguration(
        mode: DisplayMode, quality: RenderingQuality
    ) -> ViewportConfiguration {
        var configuration = ViewportConfiguration()
        configuration.initialCameraState = FrameRepeatScene.camera
        configuration.displayMode = mode
        configuration.lightingConfiguration = ParityRender.plainLighting
        configuration.renderingQuality = quality
        configuration.enableSilhouettes = false
        configuration.enableTAA = false
        configuration.msaaSampleCount = 1
        return configuration
    }

    private static func expectClose(_ frame: [UInt8], to other: [UInt8], _ label: String) {
        let wrong = zip(frame, other).filter { abs(Int($0) - Int($1)) > 1 }.count
        #expect(wrong == 0, "\(label): \(wrong) channel values differ from the opaque frame")
    }

    @Test("Live", arguments: FrameRepeatScene.repeatable)
    func live(scene: FrameRepeatScene) throws {
        var configuration = Self.liveConfiguration(mode: scene.displayMode, quality: scene.quality)
        configuration.gridStyle = .dots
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
