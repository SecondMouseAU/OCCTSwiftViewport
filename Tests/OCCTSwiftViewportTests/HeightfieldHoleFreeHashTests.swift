// HeightfieldHoleFreeHashTests.swift
// OCCTSwiftViewport Tests
//
// A heightfield with no empty cells must draw and pick as it did before empty cells (#298): the same
// frame bytes, the same pick map and the same CPU ray. This opt-in test writes a hash of each, over
// skirted and plain fields, to the file named by VIEWPORT_HEIGHTFIELD_HOLE_FREE_HASHES, so that two
// builds can be compared with `diff`: run it on the commit before empty cells and on the one with
// them. `HeightfieldSkirtDefaultOffHashTests` covers the fields with no skirt on rougher terrain; run
// both.
//
//   VIEWPORT_HEIGHTFIELD_HOLE_FREE_HASHES=/tmp/holes-off.txt \
//       swift test --filter HeightfieldHoleFreeHashTests
//
// It uses only what a heightfield had before empty cells, so it compiles and runs on either commit.
// Its terrain is smooth and its frames are multisampled, which repeat exactly from one render to the
// next; orthographic `.dots` grid frames (#297) are not among them. The hashes are of this machine's
// GPU output and say nothing across machines.

import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite(
    "Heightfield with no empty cell, hashed (VIEWPORT_HEIGHTFIELD_HOLE_FREE_HASHES)",
    .enabled(
        if: ProcessInfo.processInfo.environment["VIEWPORT_HEIGHTFIELD_HOLE_FREE_HASHES"] != nil),
    .serialized)
struct HeightfieldHoleFreeHashTests {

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

    /// Smooth hills `side` cells square, with a patch of attributes.
    private static func hills(_ side: Int, precision: HeightfieldPrecision = .float32) throws
        -> Heightfield
    {
        var heights = [Float](repeating: 0, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                heights[y * side + x] =
                    40 + 18 * sin(Float(x) * 0.031) * cos(Float(y) * 0.027)
                    + 6 * sin(Float(x + y) * 0.011)
            }
        }
        var attributes = [UInt8](repeating: 0, count: side * side)
        for y in side / 3..<side / 2 {
            for x in side / 4..<side / 2 { attributes[y * side + x] = 7 }
        }
        return try Heightfield(
            width: side, height: side, heights: heights, attributes: attributes,
            precision: precision)
    }

    @Test("Write the hashes")
    func writeHashes() throws {
        let path = try #require(
            ProcessInfo.processInfo.environment["VIEWPORT_HEIGHTFIELD_HOLE_FREE_HASHES"])
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        var lines: [String] = []

        let plain = try Self.hills(300)
        let skirted = try Self.hills(300)
        skirted.skirt = HeightfieldSkirt(baseHeight: 0, color: SIMD4(0.5, 0.35, 0.2, 1))
        let large = try Self.hills(1000)
        large.skirt = HeightfieldSkirt(baseHeight: 0)
        let half = try Self.hills(300, precision: .float16)
        half.skirt = HeightfieldSkirt(baseHeight: 0)

        func camera(_ tilt: Float, _ yaw: Float, _ distance: Float, _ pivot: Float, ortho: Bool)
            -> CameraState
        {
            CameraState(
                rotation: simd_quatf(angle: yaw, axis: SIMD3(0, 0, 1))
                    * simd_quatf(angle: tilt, axis: SIMD3(1, 0, 0)),
                distance: distance, pivot: SIMD3(pivot, pivot, 20),
                orthographicScale: distance * 0.7, isOrthographic: ortho)
        }
        let scenes: [(String, Heightfield, CameraState)] = [
            ("plain", plain, camera(0.8, 0.3, 600, 150, ortho: false)),
            ("plain-ortho", plain, camera(1.0, 0.7, 600, 150, ortho: true)),
            ("skirt", skirted, camera(1.0, 0.7, 600, 150, ortho: false)),
            ("skirt-below", skirted, camera(2.4, 0.4, 600, 150, ortho: false)),
            ("large", large, camera(1.1, 0.7, 2400, 500, ortho: false)),
            ("half", half, camera(1.2, 2.3, 600, 150, ortho: true)),
        ]
        for (name, field, camera) in scenes {
            for mode in DisplayMode.allCases {
                var options = HeightfieldScene.options(
                    width: 256, height: 256, camera: camera, displayMode: mode)
                options.lightingConfiguration.shadowsEnabled = true
                options.lightingConfiguration.shadowMapSize = 1024
                options.lightingConfiguration.enableSSAO = true
                options.enableSilhouettes = true
                options.msaaSampleCount = 4
                let body = HeightfieldScene.body(field)
                let frame = try #require(renderer.render(bodies: [body], options: options))
                lines.append(
                    Self.line(
                        "frame \(name) \(mode.rawValue)",
                        Self.fnv(HeightfieldScene.pixels(frame).pixels)))
                if let map = renderer.renderPickMap(bodies: [body], options: options) {
                    lines.append(Self.line("pick \(name) \(mode.rawValue)", Self.fnv(map.texels)))
                }
            }
            var options = HeightfieldScene.options(width: 256, height: 256, camera: camera)
            options.msaaSampleCount = 4
            func hashed(_ label: String, _ body: ViewportBody) throws {
                lines.append(
                    Self.line(
                        "frame \(name) \(label)",
                        Self.fnv(
                            HeightfieldScene.pixels(
                                try #require(renderer.render(bodies: [body], options: options))
                            ).pixels)))
            }
            var translucent = HeightfieldScene.body(field)
            translucent.color.w = 0.5
            try hashed("translucent", translucent)
            var overlay = HeightfieldScene.body(field)
            overlay.renderLayer = .overlay
            try hashed("overlay", overlay)
            options.selectedBodyIDs = ["field"]
            try hashed("selected", HeightfieldScene.body(field))
            options.selectedBodyIDs = []
            options.clipPlanes = [ClipPlane(normal: SIMD3(-1, 0, 0), distance: 150)]
            try hashed("clipped", HeightfieldScene.body(field))
        }

        // The live renderer, with the draw on change and the pick pass it encodes on demand.
        for (label, mode, shadows, field) in [
            ("shaded", DisplayMode.shaded, false, plain), ("shadows", .shaded, true, skirted),
            ("xray", .xray, false, skirted), ("edges", .shadedWithEdges, false, skirted),
            ("wireframe", .wireframe, false, plain),
        ] {
            var setup = SkirtScene.Setup()
            setup.displayMode = mode
            setup.size = 256
            setup.msaa = 4
            var lighting = SkirtScene.plainLighting
            lighting.shadowsEnabled = shadows
            setup.lighting = lighting
            let rig = try SkirtScene.liveRig(
                [HeightfieldScene.body(field)],
                camera: camera(1.0, 0.7, 600, 150, ortho: false), setup: setup)
            let pixels = try #require(
                rig.renderer.renderHeadlessBGRA(
                    width: 256, height: 256, backgroundColor: HeightfieldScene.background))
            lines.append(Self.line("live \(label)", Self.fnv(pixels)))
        }

        // The CPU ray over the sheet and the skirt: what it hits, to the bit.
        for (name, field) in [("plain", plain), ("skirt", skirted), ("half", half)] {
            var words: [UInt64] = []
            for i in 0..<400 {
                let a = Float(i) * 0.37
                let origin = SIMD3<Float>(150 + 400 * cos(a), 150 + 400 * sin(a), Float(i % 90))
                let target = SIMD3<Float>(
                    Float((i * 53) % 320) - 10, Float((i * 29) % 320) - 10, Float(i % 7) * 9)
                let hit = SceneRaycast.cast(
                    ray: Ray(origin: origin, direction: simd_normalize(target - origin)),
                    bodies: [HeightfieldScene.body(field)])
                words.append(UInt64(hit?.distance.bitPattern ?? 0xFFFF_FFFF))
            }
            lines.append(Self.line("ray \(name)", Self.fnv(words)))
        }

        try (lines.joined(separator: "\n") + "\n").write(
            toFile: path, atomically: true, encoding: .utf8)
        print("HASHES wrote \(lines.count) lines to \(path)")
    }
}
