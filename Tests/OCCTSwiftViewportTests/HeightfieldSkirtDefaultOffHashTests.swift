// HeightfieldSkirtDefaultOffHashTests.swift
// OCCTSwiftViewport Tests
//
// A heightfield with no skirt must draw as it did before the skirt (#277): the same frame bytes and
// the same pick map. This opt-in test writes a hash of each frame and pick map of a set of existing
// heightfield scenes to the file named by VIEWPORT_HEIGHTFIELD_HASHES, so that two builds can be
// compared with `diff`: run it on the commit before the skirt and on the one with it.
//
//   VIEWPORT_HEIGHTFIELD_HASHES=/tmp/skirt-off.txt swift test --filter HeightfieldSkirtDefaultOffHashTests
//
// It uses only what a heightfield had before the skirt, so it compiles and runs on either commit.
// The hashes are of this machine's GPU output and say nothing across machines.

import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite(
    "Heightfield with no skirt, hashed (VIEWPORT_HEIGHTFIELD_HASHES)",
    .enabled(if: ProcessInfo.processInfo.environment["VIEWPORT_HEIGHTFIELD_HASHES"] != nil),
    .serialized)
struct HeightfieldSkirtDefaultOffHashTests {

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

    @Test("Write the hashes")
    func writeHashes() throws {
        let path = try #require(ProcessInfo.processInfo.environment["VIEWPORT_HEIGHTFIELD_HASHES"])
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        var lines: [String] = []

        // A mid-size field with attributes and a ramp, and a big one that needs several levels.
        let small = try HeightfieldScene.terrainField(width: 300, height: 300)
        var attributes = [UInt8](repeating: 0, count: 16)
        attributes = attributes.map { _ in 3 }
        small.replace(
            region: HeightfieldRegion(x: 100, y: 100, width: 4, height: 4),
            heights: [Float](repeating: 30, count: 16), attributes: attributes)
        let big = try HeightfieldScene.terrainField(width: 2000, height: 2000)
        let scenes: [(String, Heightfield, CameraState)] = [
            (
                "small", small,
                CameraState(
                    rotation: simd_quatf(angle: 0.3, axis: SIMD3(0, 0, 1))
                        * simd_quatf(angle: 0.8, axis: SIMD3(1, 0, 0)),
                    distance: 600, pivot: SIMD3(150, 150, 0))
            ),
            (
                "big", big,
                CameraState(
                    rotation: simd_quatf(angle: 0.7, axis: SIMD3(0, 0, 1))
                        * simd_quatf(angle: 1.0, axis: SIMD3(1, 0, 0)),
                    distance: 1700, pivot: SIMD3(700, 700, 0))
            ),
        ]
        for (name, field, camera) in scenes {
            for mode in DisplayMode.allCases {
                var options = HeightfieldScene.options(
                    width: 256, height: 256, camera: camera, displayMode: mode)
                options.lightingConfiguration.shadowsEnabled = true
                options.lightingConfiguration.shadowMapSize = 1024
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
            // Translucent, selected, hovered and clipped.
            var options = HeightfieldScene.options(width: 256, height: 256, camera: camera)
            var translucent = HeightfieldScene.body(field)
            translucent.color.w = 0.5
            lines.append(
                Self.line(
                    "frame \(name) translucent",
                    Self.fnv(
                        HeightfieldScene.pixels(
                            try #require(
                                renderer.render(bodies: [translucent], options: options))
                        ).pixels)))
            options.selectedBodyIDs = ["field"]
            lines.append(
                Self.line(
                    "frame \(name) selected",
                    Self.fnv(
                        HeightfieldScene.pixels(
                            try #require(
                                renderer.render(
                                    bodies: [HeightfieldScene.body(field)], options: options))
                        ).pixels)))
            options.selectedBodyIDs = []
            options.clipPlanes = [ClipPlane(normal: SIMD3(-1, 0, 0), distance: 150)]
            lines.append(
                Self.line(
                    "frame \(name) clipped",
                    Self.fnv(
                        HeightfieldScene.pixels(
                            try #require(
                                renderer.render(
                                    bodies: [HeightfieldScene.body(field)], options: options))
                        ).pixels)))
        }

        // The live renderer.
        let camera = CameraState(
            rotation: simd_quatf(angle: 0.3, axis: SIMD3(0, 0, 1))
                * simd_quatf(angle: 0.8, axis: SIMD3(1, 0, 0)),
            distance: 600, pivot: SIMD3(150, 150, 0))
        for (label, mode, shadows) in [
            ("shaded", DisplayMode.shaded, false), ("shadows", .shaded, true),
            ("xray", .xray, false), ("edges", .shadedWithEdges, false),
        ] {
            var config = ViewportConfiguration()
            config.initialCameraState = camera
            config.backgroundColor = HeightfieldScene.background
            config.showViewCube = false
            config.msaaSampleCount = 4
            var lighting = LightingConfiguration.threePoint
            lighting.shadowsEnabled = shadows
            lighting.enableSSAO = false
            let controller = ViewportController(configuration: config)
            controller.displayMode = mode
            controller.lightingConfiguration = lighting
            controller.showGrid = false
            controller.showAxes = false
            controller.enableTAA = false
            let bodies = [HeightfieldScene.body(small)]
            let live = try #require(
                ViewportRenderer(controller: controller, bodies: .constant(bodies)))
            let pixels = try #require(
                live.renderHeadlessBGRA(
                    width: 256, height: 256, backgroundColor: HeightfieldScene.background))
            lines.append(Self.line("live \(label)", Self.fnv(pixels)))
        }

        try (lines.joined(separator: "\n") + "\n").write(
            toFile: path, atomically: true, encoding: .utf8)
        print("HASHES wrote \(lines.count) lines to \(path)")
    }
}
