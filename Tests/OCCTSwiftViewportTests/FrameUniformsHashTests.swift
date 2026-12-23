// FrameUniformsHashTests.swift
// OCCTSwiftViewport Tests
//
// Building a frame's uniforms once instead of once per body per pass (#336) must not change a
// picture or a pick. This opt-in test writes a hash of a scene of mixed bodies in every display
// mode, as a frame and as a pick map, through both renderers, to the file named by
// VIEWPORT_FRAME_UNIFORMS_HASHES, so that two builds can be compared with `diff`: run it on the
// commit before a change to how uniforms are built and on the one with it.
//
//   VIEWPORT_FRAME_UNIFORMS_HASHES=/tmp/uniforms-before.txt \
//       swift test --filter FrameUniformsHashTests
//
// It uses only what both renderers had before #336, so it compiles and runs on either commit. The
// frames are multisampled, and repeated exactly from one run to the next where this was written;
// run it twice on one commit to confirm that on a new machine.
// The hashes are of this machine's GPU output and say nothing across machines.

import Foundation
import SwiftUI
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite(
    "Frames and pick maps of mixed bodies, hashed (VIEWPORT_FRAME_UNIFORMS_HASHES)",
    .enabled(if: ProcessInfo.processInfo.environment["VIEWPORT_FRAME_UNIFORMS_HASHES"] != nil),
    .serialized)
struct FrameUniformsHashTests {

    private static let size = 192

    /// FNV-1a over the bytes.
    private static func fnv<S: Sequence>(_ bytes: S) -> UInt64 where S.Element == UInt8 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in bytes {
            h ^= UInt64(b)
            h = h &* 0x100_0000_01b3
        }
        return h
    }

    private static func fnv(_ words: [UInt64]) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for w in words {
            h ^= w
            h = h &* 0x100_0000_01b3
        }
        return h
    }

    private static func line(_ name: String, _ hash: UInt64) -> String {
        "\(name) \(String(hash, radix: 16))"
    }

    private static func placed(
        _ body: ViewportBody, at offset: SIMD3<Float>, scale: SIMD3<Float> = SIMD3(repeating: 1)
    ) -> ViewportBody {
        var body = body
        var m = matrix_identity_float4x4
        m.columns.0.x = scale.x
        m.columns.1.y = scale.y
        m.columns.2.z = scale.z
        m.columns.3 = SIMD4<Float>(offset, 1)
        body.transform = m
        return body
    }

    /// A sphere as a direct mesh: positions and normals in arrays of their own.
    private static func directSphere() -> ViewportBody {
        let interleaved = ViewportBody.sphere(id: "direct-source", radius: 0.6, up: .z)
        var positions: [Float] = []
        var normals: [Float] = []
        let data = interleaved.vertexData
        var i = 0
        while i + 5 < data.count {
            positions.append(contentsOf: [data[i], data[i + 1], data[i + 2]])
            normals.append(contentsOf: [data[i + 3], data[i + 4], data[i + 5]])
            i += 6
        }
        return ViewportBody.directMesh(
            id: "direct", positions: positions, normals: normals, indices: interleaved.indices,
            color: SIMD4<Float>(0.4, 0.7, 0.95, 1))
    }

    private static func pointCloud() -> ViewportBody {
        var points: [SIMD3<Float>] = []
        for i in 0..<120 {
            let t = Float(i) / 120
            points.append(SIMD3<Float>(cos(t * 12) * 0.5, sin(t * 12) * 0.5, t * 1.5))
        }
        return ViewportBody(
            id: "cloud", vertexData: [], indices: [], edges: [], vertices: points,
            color: SIMD4<Float>(0.9, 0.9, 0.2, 1), pointRadius: 0.05, primitiveKind: .point)
    }

    /// Smooth hills with side walls and a base.
    private static func terrain() throws -> ViewportBody {
        let side = 96
        var heights = [Float](repeating: 0, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                heights[y * side + x] =
                    0.5 + 0.3 * sin(Float(x) * 0.09) * cos(Float(y) * 0.07)
            }
        }
        let field = try Heightfield(width: side, height: side, heights: heights)
        field.skirt = HeightfieldSkirt(baseHeight: 0, color: SIMD4(0.5, 0.35, 0.2, 1))
        var body = ViewportBody(
            id: "terrain", vertexData: [], indices: [], edges: [],
            color: SIMD4(0.25, 0.65, 0.3, 1), heightfield: field)
        var m = matrix_identity_float4x4
        m.columns.0.x = 0.04
        m.columns.1.y = 0.04
        m.columns.3 = SIMD4<Float>(-2, -5, -1.5, 1)
        body.transform = m
        return body
    }

    /// A ring of analytic arcs with no mesh.
    private static func arcRing() -> ViewportBody {
        var body = ViewportBody(
            id: "arcs", vertexData: [], indices: [], edges: [], color: SIMD4(0.9, 0.2, 0.6, 1))
        body.arcs = [
            ViewportArc(center: .zero, radius: 0.7, xAxis: SIMD3(1, 0, 0), yAxis: SIMD3(0, 1, 0)),
            ViewportArc(
                center: SIMD3(0, 0, 0.4), radius: 0.5, xAxis: SIMD3(1, 0, 0),
                yAxis: SIMD3(0, 0, 1), startAngle: 0.3, endAngle: 2.4),
        ]
        return body
    }

    /// A mesh and a heightfield on the overlay layer, drawn last and on top.
    private static func overlays() throws -> [ViewportBody] {
        var marker = placed(
            .box(id: "marker", width: 0.4, height: 0.4, depth: 0.4, color: SIMD4(1, 0.9, 0.1, 1)),
            at: SIMD3(0.4, -0.6, 0.9))
        marker.renderLayer = .overlay
        marker.arcs = [
            ViewportArc(center: .zero, radius: 0.45, xAxis: SIMD3(1, 0, 0), yAxis: SIMD3(0, 0, 1))
        ]
        let side = 24
        let heights = (0..<side * side).map { 0.2 + 0.1 * sin(Float($0 % side) * 0.4) }
        var patch = ViewportBody(
            id: "patch", vertexData: [], indices: [], edges: [],
            color: SIMD4(0.8, 0.3, 0.8, 1),
            heightfield: try Heightfield(width: side, height: side, heights: heights))
        var m = matrix_identity_float4x4
        m.columns.0.x = 0.04
        m.columns.1.y = 0.04
        m.columns.3 = SIMD4<Float>(-2.6, 0.8, 0.2, 1)
        patch.transform = m
        patch.renderLayer = .overlay
        return [marker, patch]
    }

    /// Opaque, translucent, scaled, direct-mesh, point, arc, heightfield and overlay bodies.
    private static func bodies() throws -> [ViewportBody] {
        var scaled = placed(
            .cylinder(id: "scaled", radius: 0.4, height: 1.2, up: .z),
            at: SIMD3(1.6, 0, 0), scale: SIMD3(1.5, 0.6, 1))
        scaled.arcs = [
            ViewportArc(
                center: SIMD3(0, 0, 0.6), radius: 0.4, xAxis: SIMD3(1, 0, 0), yAxis: SIMD3(0, 1, 0))
        ]
        return [
            placed(
                .box(
                    id: "box", width: 1.2, height: 0.8, depth: 1, color: SIMD4(0.85, 0.45, 0.2, 1)),
                at: SIMD3(-1.6, 0, 0)),
            placed(
                .sphere(id: "sphere", radius: 0.6, color: SIMD4(0.25, 0.55, 0.9, 1), up: .z),
                at: SIMD3(0, 0.2, 0.3)),
            scaled,
            placed(
                .box(id: "glass", width: 1, height: 1, depth: 1, color: SIMD4(0.2, 0.8, 0.4, 0.5)),
                at: SIMD3(-0.6, -1.6, 0.2)),
            placed(directSphere(), at: SIMD3(1.2, -1.6, 0)),
            placed(pointCloud(), at: SIMD3(0, 1.8, -0.5)),
            placed(arcRing(), at: SIMD3(-1.8, 1.6, 0.3)),
            try terrain(),
        ] + (try overlays())
    }

    private static var camera: CameraState {
        CameraState(
            rotation: simd_quatf(angle: 0.6, axis: SIMD3(0, 0, 1))
                * simd_quatf(angle: 1.0, axis: SIMD3(1, 0, 0)),
            distance: 9, pivot: SIMD3(0, -0.8, 0))
    }

    private static var lighting: LightingConfiguration {
        var lighting = LightingConfiguration.threePoint
        lighting.shadowsEnabled = true
        lighting.shadowMapSize = 1024
        lighting.enableSSAO = true
        return lighting
    }

    private static let clip = ClipPlane(normal: SIMD3(1, 0, 0), distance: 0.1)

    private static func offscreenLines(_ bodies: [ViewportBody], clipped: Bool) throws
        -> [String]
    {
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return []
        }
        var lines: [String] = []
        let suffix = clipped ? " clipped" : ""
        for mode in DisplayMode.allCases {
            var options = HeightfieldScene.options(
                width: size, height: size, camera: camera, displayMode: mode)
            options.lightingConfiguration = lighting
            options.enableSilhouettes = true
            options.msaaSampleCount = 4
            options.showGrid = true
            options.showAxes = true
            options.selectedBodyIDs = ["sphere"]
            options.hoveredBodyID = "box"
            options.clipPlanes = clipped ? [clip] : []
            let frame = try #require(renderer.render(bodies: bodies, options: options))
            lines.append(
                line(
                    "offscreen frame \(mode.rawValue)\(suffix)",
                    fnv(HeightfieldScene.pixels(frame).pixels)))
            let map = try #require(renderer.renderPickMap(bodies: bodies, options: options))
            lines.append(line("offscreen pick \(mode.rawValue)\(suffix)", fnv(map.texels)))
        }
        return lines
    }

    private static func liveLines(_ bodies: [ViewportBody], clipped: Bool) async throws
        -> [String]
    {
        var lines: [String] = []
        let suffix = clipped ? " clipped" : ""
        for mode in DisplayMode.allCases {
            var config = ViewportConfiguration()
            config.initialCameraState = camera
            config.backgroundColor = HeightfieldScene.background
            config.showViewCube = false
            config.msaaSampleCount = 4
            config.enableSilhouettes = true
            config.lightingConfiguration = lighting
            config.pickingConfiguration = PickingConfiguration(isEnabled: true, pickRadius: 0)
            let controller = ViewportController(configuration: config)
            controller.displayMode = mode
            controller.lightingConfiguration = lighting
            controller.clipPlanes = clipped ? [clip] : []
            controller.selectedBodyIDs = ["sphere"]
            controller.hoveredBodyID = "box"
            controller.showGrid = true
            controller.showAxes = true
            controller.enableTAA = false
            guard let renderer = ViewportRenderer(controller: controller, bodies: .constant(bodies))
            else {
                Issue.record("Metal device unavailable; skipping")
                return []
            }
            let frame = try #require(
                renderer.renderHeadlessBGRA(
                    width: size, height: size, backgroundColor: HeightfieldScene.background))
            lines.append(line("live frame \(mode.rawValue)\(suffix)", fnv(frame)))
            let picks: [PickResult] = await withCheckedContinuation { continuation in
                renderer.performRegionPick(
                    rect: CGRect(x: 0, y: 0, width: size, height: size)
                ) { continuation.resume(returning: $0) }
            }
            let described = picks.map { "\($0)" }.joined(separator: "\n")
            lines.append(line("live pick \(mode.rawValue)\(suffix)", fnv(described.utf8)))
            lines.append("live pick count \(mode.rawValue)\(suffix) \(picks.count)")
        }
        return lines
    }

    @Test("Write the hashes")
    func writeHashes() async throws {
        let path = try #require(
            ProcessInfo.processInfo.environment["VIEWPORT_FRAME_UNIFORMS_HASHES"])
        let bodies = try Self.bodies()
        var lines: [String] = []
        for clipped in [false, true] {
            lines += try Self.offscreenLines(bodies, clipped: clipped)
            lines += try await Self.liveLines(bodies, clipped: clipped)
        }
        try (lines.joined(separator: "\n") + "\n").write(
            toFile: path, atomically: true, encoding: .utf8)
    }
}
