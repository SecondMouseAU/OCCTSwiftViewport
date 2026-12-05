// HeightfieldSkirtScene.swift
// OCCTSwiftViewport Tests
//
// What the heightfield skirt tests (#277) share: a small block, the orthographic cameras that look
// at its wall, base and top face-on, the colour classes that tell a wall from the sheet, and a
// `Session` that renders one scene again and again through the offscreen renderer or the live one.

import CoreGraphics
import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
enum SkirtScene {

    struct Unavailable: Error {}

    /// Width and height of the renders, in pixels.
    nonisolated static let size = 160

    /// The skirt's colour in these tests, so a wall is red against the green sheet and the
    /// magenta background.
    nonisolated static let red = SIMD4<Float>(0.9, 0.1, 0.1, 1)
    nonisolated static let green = SIMD4<Float>(0.1, 0.7, 0.1, 1)

    // MARK: Fields and bodies

    /// A flat 100 x 100 field `top` high, with a skirt down to `base`.
    static func block(
        top: Float = 20, base: Float = 0, drawsBase: Bool = true,
        color: SIMD4<Float>? = SkirtScene.red
    ) throws -> Heightfield {
        let field = try Heightfield(width: 100, height: 100, initialHeight: top)
        field.skirt = HeightfieldSkirt(baseHeight: base, drawsBase: drawsBase, color: color)
        return field
    }

    static func body(_ field: Heightfield, id: String = "field", alpha: Float = 1) -> ViewportBody {
        var body = HeightfieldScene.body(field, id: id, color: green)
        body.color.w = alpha
        return body
    }

    // MARK: Cameras

    /// An orthographic camera 160 units across, `yaw` about +Z after `tilt` about +X from the
    /// top-down view, looking at the middle of the block.
    static func camera(
        yaw: Float = 0, tilt: Float, scale: Float = 160, pivot: SIMD3<Float> = SIMD3(50, 50, 10)
    ) -> CameraState {
        CameraState(
            rotation: simd_quatf(angle: yaw, axis: SIMD3(0, 0, 1))
                * simd_quatf(angle: tilt, axis: SIMD3(1, 0, 0)),
            distance: 600, pivot: pivot, orthographicScale: scale, isOrthographic: true)
    }

    /// Looking at the -Y wall from outside, square on.
    static let front = camera(tilt: .pi / 2)
    /// Looking at the +X wall from outside, square on.
    static let right = camera(yaw: .pi / 2, tilt: .pi / 2)
    /// Looking up at the base.
    static let below = camera(tilt: .pi)
    /// Looking down at the sheet.
    static let above = camera(tilt: 0)

    /// The pixel of a world point under an orthographic `camera` of `size` pixels.
    static func project(
        _ p: SIMD3<Float>, camera: CameraState, size: Int = SkirtScene.size
    ) -> SIMD2<Int> {
        let v = camera.viewMatrix * SIMD4(p, 1)
        let perPixel = camera.orthographicScale / Float(size)
        return SIMD2(
            Int((Float(size) / 2 + v.x / perPixel).rounded(.down)),
            Int((Float(size) / 2 - v.y / perPixel).rounded(.down)))
    }

    // MARK: Pixels

    static func rgb(_ pixels: [UInt8], _ x: Int, _ y: Int, width: Int = size) -> SIMD3<Int> {
        let i = (y * width + x) * 4
        return SIMD3(Int(pixels[i + 2]), Int(pixels[i + 1]), Int(pixels[i]))
    }

    static func rgb(_ pixels: [UInt8], at p: SIMD2<Int>, width: Int = size) -> SIMD3<Int> {
        rgb(pixels, p.x, p.y, width: width)
    }

    /// A pixel of the skirt's colour: red clearly above green and blue, which neither the sheet
    /// nor the magenta background is.
    static func isRed(_ c: SIMD3<Int>) -> Bool { c.x > c.y + 60 && c.x > c.z + 60 }

    static func isGreen(_ c: SIMD3<Int>) -> Bool { c.y > c.x + 40 && c.y > c.z + 40 }

    static func isBackground(_ c: SIMD3<Int>) -> Bool { HeightfieldScene.isBackground(c) }

    static func count(_ pixels: [UInt8], width: Int = size, where test: (SIMD3<Int>) -> Bool) -> Int
    {
        var n = 0
        for i in stride(from: 0, to: pixels.count, by: 4)
        where test(SIMD3(Int(pixels[i + 2]), Int(pixels[i + 1]), Int(pixels[i]))) {
            n += 1
        }
        return n
    }

    // MARK: Rendering

    /// What varies between the renders of the skirt tests.
    struct Setup {
        var displayMode: DisplayMode = .shaded
        var clipPlanes: [ClipPlane] = []
        var lighting: LightingConfiguration = SkirtScene.plainLighting
        var size = SkirtScene.size
        var msaa = 1
        var selected: Set<String> = []
    }

    /// Lighting with no shadow map and no SSAO, so a pixel depends on the surface alone.
    nonisolated static var plainLighting: LightingConfiguration {
        var lighting = LightingConfiguration.threePoint
        lighting.shadowsEnabled = false
        lighting.enableSSAO = false
        return lighting
    }

    /// One scene, rendered as often as asked through one renderer.
    struct Session {
        let name: String
        let render: () throws -> [UInt8]
    }

    /// A session through the offscreen renderer and one through the live renderer.
    static func sessions(
        _ bodies: [ViewportBody], camera: CameraState, setup: Setup = Setup()
    ) throws -> [Session] {
        [
            try offscreenSession(bodies, camera: camera, setup: setup),
            try liveSession(bodies, camera: camera, setup: setup),
        ]
    }

    static func offscreenOptions(camera: CameraState, setup: Setup) -> OffscreenRenderOptions {
        var options = HeightfieldScene.options(
            width: setup.size, height: setup.size, camera: camera, displayMode: setup.displayMode)
        options.lightingConfiguration = setup.lighting
        options.clipPlanes = setup.clipPlanes
        options.msaaSampleCount = setup.msaa
        options.selectedBodyIDs = setup.selected
        return options
    }

    static func offscreenSession(
        _ bodies: [ViewportBody], camera: CameraState, setup: Setup = Setup()
    ) throws -> Session {
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            throw Unavailable()
        }
        let options = offscreenOptions(camera: camera, setup: setup)
        return Session(name: "offscreen") {
            HeightfieldScene.pixels(try #require(renderer.render(bodies: bodies, options: options)))
                .pixels
        }
    }

    /// A live renderer for `bodies` and the controller behind it.
    static func liveRig(
        _ bodies: [ViewportBody], camera: CameraState, setup: Setup = Setup()
    ) throws -> (controller: ViewportController, renderer: ViewportRenderer) {
        var config = ViewportConfiguration()
        config.initialCameraState = camera
        config.backgroundColor = HeightfieldScene.background
        config.showViewCube = false
        config.msaaSampleCount = setup.msaa
        config.enableSilhouettes = false
        config.lightingConfiguration = setup.lighting
        config.pickingConfiguration = PickingConfiguration(isEnabled: true, pickRadius: 0)
        let controller = ViewportController(configuration: config)
        controller.displayMode = setup.displayMode
        controller.lightingConfiguration = setup.lighting
        controller.clipPlanes = setup.clipPlanes
        controller.selectedBodyIDs = setup.selected
        controller.showGrid = false
        controller.showAxes = false
        controller.enableTAA = false
        guard let renderer = ViewportRenderer(controller: controller, bodies: .constant(bodies))
        else {
            Issue.record("Metal device unavailable; skipping")
            throw Unavailable()
        }
        return (controller, renderer)
    }

    static func liveSession(
        _ bodies: [ViewportBody], camera: CameraState, setup: Setup = Setup()
    ) throws -> Session {
        let rig = try liveRig(bodies, camera: camera, setup: setup)
        return Session(name: "live") {
            try #require(
                rig.renderer.renderHeadlessBGRA(
                    width: setup.size, height: setup.size,
                    backgroundColor: HeightfieldScene.background))
        }
    }

    /// The largest per-channel difference between two frames, and how many pixels differ.
    static func difference(_ a: [UInt8], _ b: [UInt8]) -> (worst: Int, differing: Int) {
        var worst = 0
        var differing = 0
        for i in stride(from: 0, to: min(a.count, b.count), by: 4) {
            let d = max(
                abs(Int(a[i]) - Int(b[i])), abs(Int(a[i + 1]) - Int(b[i + 1])),
                abs(Int(a[i + 2]) - Int(b[i + 2])))
            worst = max(worst, d)
            if d > 0 { differing += 1 }
        }
        return (worst, differing)
    }
}
