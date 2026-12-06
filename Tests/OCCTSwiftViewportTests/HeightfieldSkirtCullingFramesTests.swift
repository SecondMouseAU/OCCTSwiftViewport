// HeightfieldSkirtCullingFramesTests.swift
// OCCTSwiftViewport Tests
//
// Frames of skirted heightfields, written as raw BGRA files, so that two builds can be compared
// (#284): run this on `main` before the skirt's far faces were left out and on the branch that does,
// and compare the two directories. Where a section plane cuts the block, a camera is inside it, or
// the block is translucent or in the overlay layer, the frames must be byte for byte the same; from
// outside, the same but for a few pixels at the block's silhouette.
//
//   VIEWPORT_HEIGHTFIELD_FRAMES=/tmp/frames-new swift test --filter HeightfieldSkirtCullingFramesTests
//
// It uses only what a skirted field had before #284, so it compiles and runs on either commit.
// Frames are of this machine's GPU and say nothing across machines.

import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite(
    "Skirted heightfield frames (VIEWPORT_HEIGHTFIELD_FRAMES)",
    .enabled(if: ProcessInfo.processInfo.environment["VIEWPORT_HEIGHTFIELD_FRAMES"] != nil),
    .serialized)
struct HeightfieldSkirtCullingFramesTests {

    private static func hills() throws -> Heightfield {
        let width = 300
        var heights = [Float](repeating: 0, count: width * width)
        for y in 0..<width {
            for x in 0..<width {
                heights[y * width + x] =
                    25 * sin(Float(x) * 0.035) * cos(Float(y) * 0.03)
                    + 10 * sin(0.12 * Float(x) + 0.08 * Float(y))
            }
        }
        let field = try Heightfield(width: width, height: width, heights: heights)
        field.skirt = HeightfieldSkirt(baseHeight: -100, color: SkirtScene.red)
        return field
    }

    private static func flat() throws -> Heightfield {
        let field = try Heightfield(width: 300, height: 300, initialHeight: 20)
        field.skirt = HeightfieldSkirt(baseHeight: -100, color: SkirtScene.red)
        return field
    }

    private static func camera(
        yaw: Float = 0, tilt: Float, distance: Float = 520, orthographic: Bool = false
    ) -> CameraState {
        CameraState(
            rotation: simd_quatf(angle: yaw, axis: SIMD3(0, 0, 1))
                * simd_quatf(angle: tilt, axis: SIMD3(1, 0, 0)),
            distance: distance, pivot: SIMD3(150, 150, 0), orthographicScale: 420,
            isOrthographic: orthographic)
    }

    @Test("Write the frames")
    func writeFrames() throws {
        let directory = try #require(
            ProcessInfo.processInfo.environment["VIEWPORT_HEIGHTFIELD_FRAMES"])
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true)
        guard let offscreen = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        func write(_ name: String, _ pixels: [UInt8]) {
            FileManager.default.createFile(
                atPath: "\(directory)/\(name).bgra", contents: Data(pixels))
        }
        /// Both renderers, one scene.
        func frames(
            _ name: String, _ bodies: [ViewportBody], camera: CameraState,
            setup: SkirtScene.Setup
        ) throws {
            let options = SkirtScene.offscreenOptions(camera: camera, setup: setup)
            write(
                "\(name)-offscreen",
                HeightfieldScene.pixels(
                    try #require(offscreen.render(bodies: bodies, options: options))
                )
                .pixels)
            let rig = try SkirtScene.liveRig(bodies, camera: camera, setup: setup)
            write(
                "\(name)-live",
                try #require(
                    rig.renderer.renderHeadlessBGRA(
                        width: setup.size, height: setup.size,
                        backgroundColor: HeightfieldScene.background)))
        }

        // From outside: every side, perspective and orthographic.
        let cameras: [(String, CameraState)] = [
            ("above", Self.camera(tilt: 0.3)),
            ("oblique", Self.camera(yaw: 0.7, tilt: 0.95)),
            ("oblique-other", Self.camera(yaw: 3.9, tilt: 1.2)),
            ("grazing", Self.camera(yaw: 2.2, tilt: 1.5)),
            ("below", Self.camera(yaw: 0.5, tilt: .pi - 0.6)),
            ("straight-below", Self.camera(tilt: .pi)),
            ("ortho-above", Self.camera(yaw: 0.4, tilt: 0.5, orthographic: true)),
            ("ortho-oblique", Self.camera(yaw: 2.0, tilt: 1.1, orthographic: true)),
            ("ortho-below", Self.camera(yaw: 1.0, tilt: 2.4, orthographic: true)),
        ]
        let hills = try Self.hills()
        let flat = try Self.flat()
        for (name, camera) in cameras {
            try frames(
                "outside-hills-msaa4-\(name)", [SkirtScene.body(hills)], camera: camera,
                setup: .init(msaa: 4))
            try frames(
                "outside-flat-msaa4-\(name)", [SkirtScene.body(flat)], camera: camera,
                setup: .init(msaa: 4))
            try frames(
                "outside-flat-msaa1-\(name)", [SkirtScene.body(flat)], camera: camera,
                setup: .init(msaa: 1))
        }

        // A section plane through the block: byte for byte.
        var cut = SkirtScene.Setup(msaa: 4)
        cut.clipPlanes = [ClipPlane(normal: SIMD3(-1, 0, 0), distance: 150)]
        for (name, camera) in [
            ("a", Self.camera(yaw: 1.2, tilt: 1.0)), ("b", Self.camera(yaw: 0.6, tilt: 0.7)),
            ("c", Self.camera(tilt: 0.3)), ("d", Self.camera(yaw: 3.0, tilt: 1.3)),
        ] {
            try frames(
                "section-hills-\(name)", [SkirtScene.body(hills)], camera: camera, setup: cut)
            try frames("section-flat-\(name)", [SkirtScene.body(flat)], camera: camera, setup: cut)
        }

        // A camera inside the block: byte for byte.
        let block = try SkirtScene.block()
        for (name, tilt) in [("down", Float(0)), ("along", Float.pi / 2), ("oblique", 0.8)] {
            let camera = CameraState(
                rotation: simd_quatf(angle: tilt, axis: SIMD3(1, 0, 0)), distance: 5,
                pivot: SIMD3(50, 50, 10))
            for msaa in [1, 4] {
                try frames(
                    "inside-msaa\(msaa)-\(name)", [SkirtScene.body(block)], camera: camera,
                    setup: .init(msaa: msaa))
            }
        }

        // Translucent, overlay and x-ray: byte for byte.
        let oblique = Self.camera(yaw: 0.7, tilt: 0.95)
        var overlay = SkirtScene.body(hills)
        overlay.renderLayer = .overlay
        try frames(
            "translucent", [SkirtScene.body(hills, alpha: 0.5)], camera: oblique,
            setup: .init(msaa: 4))
        try frames("overlay", [overlay], camera: oblique, setup: .init(msaa: 4))
        var xray = SkirtScene.Setup(msaa: 4)
        xray.displayMode = .xray
        try frames("xray", [SkirtScene.body(hills)], camera: oblique, setup: xray)

        // Pick maps from outside and from below: every texel.
        for (name, camera) in [("oblique", oblique), ("below", Self.camera(tilt: .pi))] {
            let options = SkirtScene.offscreenOptions(camera: camera, setup: .init(msaa: 1))
            let map = try #require(
                offscreen.renderPickMap(bodies: [SkirtScene.body(hills)], options: options))
            var bytes: [UInt8] = []
            for word in map.texels { withUnsafeBytes(of: word) { bytes += $0 } }
            write("pick-\(name)", bytes)
        }
    }
}
