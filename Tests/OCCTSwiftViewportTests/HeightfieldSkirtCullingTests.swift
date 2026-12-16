// HeightfieldSkirtCullingTests.swift
// OCCTSwiftViewport Tests
//
// The skirt's far-facing triangles are left undrawn where nothing can show through them (#284). Two
// things have to hold, and both are tested here against the same frame drawn with every triangle:
//
// - where the rule leaves them out, the frame is the same, in either renderer, whatever the camera,
//   display mode, sample count and passes. "The same" is every pixel but a few at the silhouette of
//   the block: the base's edge and the bottom edge of the walls coincide, but the rasteriser snaps
//   the base's two long edges and the walls' many short ones to a sub-pixel grid separately, so the
//   base covers a pixel centre or a sample just outside the walls about once in a thousand silhouette
//   pixels. The test allows that, and only that: a pixel away from the silhouette must not change;
// - where something could show through them (a section plane, a camera inside the block, a block
//   with no base, a translucent or overlay block), they are drawn, and the frame is the same byte
//   for byte. A control draws the frame with them left out regardless (`SkirtCullingPolicy.always`)
//   to show that the pixels there do change, so the equality tests are not vacuous.
//
// The scenes are a flat block, smooth hills and hills with cell-scale noise, at 4 samples and at 1.
// Opaque frames repeat (#297), so a difference between the two policies is the policy's.

import Foundation
import Metal
import Testing
import simd

@testable import OCCTSwiftViewport

private typealias Scene = SkirtScene

@MainActor
@Suite("Culling a skirt's far-facing triangles (#284)", .serialized)
struct HeightfieldSkirtCullingTests {

    // MARK: The decision

    /// The view of a field the planner uses, for `camera` and `model`, 1:1 in aspect.
    private static func view(
        _ camera: CameraState, model: simd_float4x4 = matrix_identity_float4x4,
        clipPlanes: [SIMD4<Float>] = [], near: Float = 1, far: Float = 2000,
        skirt: HeightfieldSkirt?
    ) -> HeightfieldView {
        HeightfieldView(
            model: model, view: camera.viewMatrix,
            projection: camera.projectionMatrix(aspectRatio: 1, near: near, far: far),
            viewportHeight: 160, clipPlanes: clipPlanes, skirt: skirt)
    }

    /// A 100 x 100 block 20 high with its base at 0, as `SkirtScene.block` makes it.
    private static func block(
        base: Float = 0, precision: HeightfieldPrecision = .float32, top: Float = 20
    ) throws -> Heightfield {
        let field = try Heightfield(
            width: 100, height: 100, initialHeight: top, precision: precision)
        field.skirt = HeightfieldSkirt(baseHeight: base)
        return field
    }

    private static func cull(
        _ field: Heightfield, _ camera: CameraState,
        model: simd_float4x4 = matrix_identity_float4x4,
        clipPlanes: [SIMD4<Float>] = [], near: Float = 1
    ) -> MTLCullMode? {
        HeightfieldSkirtCulling.farFaceCull(
            for: field,
            view: view(
                camera, model: model, clipPlanes: clipPlanes, near: near, skirt: field.skirt))
    }

    private static func perspective(
        yaw: Float = 0, tilt: Float, distance: Float = 250,
        pivot: SIMD3<Float> = SIMD3(50, 50, 10)
    ) -> CameraState {
        CameraState(
            rotation: simd_quatf(angle: yaw, axis: SIMD3(0, 0, 1))
                * simd_quatf(angle: tilt, axis: SIMD3(1, 0, 0)),
            distance: distance, pivot: pivot)
    }

    @Test(
        "A camera outside the block, above or below it, perspective or orthographic, leaves them out"
    )
    func outsideCameraCulls() throws {
        let field = try Self.block()
        let cameras: [(String, CameraState)] = [
            ("above", Self.perspective(tilt: 0.6)),
            ("low", Self.perspective(yaw: 0.8, tilt: 1.45)),
            ("below", Self.perspective(tilt: .pi - 0.5)),
            ("ortho above", Scene.above),
            ("ortho front", Scene.front),
            ("ortho below", Scene.below),
        ]
        for (name, camera) in cameras {
            // The skirt winds counter-clockwise seen from outside, Metal's back face by default, so the
            // far-facing triangles are the front faces.
            #expect(Self.cull(field, camera) == .front, "\(name)")
        }
    }

    @Test("A mirroring transform reverses the winding, so it reverses the cull mode")
    func mirroredTransformFlipsTheMode() throws {
        let field = try Self.block()
        var mirror = matrix_identity_float4x4
        mirror.columns.0.x = -1
        // The block now lies at x from -100 to 0.
        let camera = Self.perspective(tilt: 0.6, pivot: SIMD3(-50, 50, 10))
        #expect(Self.cull(field, camera, model: mirror) == .back)
        #expect(Self.cull(field, camera) == .front)
    }

    @Test("Nothing is left out where a section plane is active")
    func sectionPlaneDraws() throws {
        let field = try Self.block()
        let camera = Self.perspective(tilt: 0.6)
        #expect(Self.cull(field, camera) == .front)
        #expect(Self.cull(field, camera, clipPlanes: [SIMD4(-1, 0, 0, 50)]) == nil)
        // A plane that clips nothing of the block still counts: the rule does not measure it.
        #expect(Self.cull(field, camera, clipPlanes: [SIMD4(-1, 0, 0, 5000)]) == nil)
    }

    @Test("Nothing is left out where the near plane meets the block")
    func cameraInsideDraws() throws {
        let field = try Self.block()
        // The eye is inside the block, 5 units from its middle.
        #expect(Self.cull(field, Self.perspective(tilt: 0, distance: 5)) == nil)
        #expect(Self.cull(field, Self.perspective(tilt: .pi / 2, distance: 5)) == nil)
        // Over the terrain with the near plane cutting the block's box: the eye is above the sheet,
        // so a ray could still begin inside the block's box, and the rule does not look closer.
        #expect(Self.cull(field, Self.perspective(tilt: 0, distance: 8), near: 5) == nil)
        // An orthographic camera whose near plane is inside the block.
        let ortho = Scene.camera(tilt: 0)
        #expect(Self.cull(field, ortho, near: 600 - 10) == nil)
        #expect(Self.cull(field, ortho, near: 600 - 30) == .front)
        // Just clear of it: the near plane is above the top of the block.
        #expect(Self.cull(field, Self.perspective(tilt: 0, distance: 30), near: 5) == .front)
    }

    @Test("Nothing is left out where the base is not clearly below the sheet")
    func baseNearTheSheetDraws() throws {
        // The block is 100 wide, so the margin is 0.1 below its lowest height, 20.
        #expect(Self.cull(try Self.block(base: 19.8), Self.perspective(tilt: 0.6)) == .front)
        #expect(Self.cull(try Self.block(base: 19.95), Self.perspective(tilt: 0.6)) == nil)
        #expect(Self.cull(try Self.block(base: 20), Self.perspective(tilt: 0.6)) == nil)
        // A base above the sheet is a lid that shows from outside.
        #expect(Self.cull(try Self.block(base: 30), Self.perspective(tilt: 0.6)) == nil)
        // The field's lowest height decides, not the first or the typical one.
        let field = try Self.block(base: 5)
        #expect(Self.cull(field, Self.perspective(tilt: 0.6)) == .front)
        field.replace(
            region: HeightfieldRegion(x: 10, y: 10, width: 2, height: 2), heights: [3, 3, 3, 3])
        #expect(Self.cull(field, Self.perspective(tilt: 0.6)) == nil)
    }

    @Test("A half-precision field keeps a margin for what its heights lose when stored")
    func halfPrecisionKeepsAMargin() throws {
        // Half precision stores 1000 to within 0.5, so the stored sheet may be 0.5 below the height.
        let camera = Self.perspective(tilt: 0.6, pivot: SIMD3(50, 50, 1000))
        let wide = try Self.block(base: 998, precision: .float16, top: 1000)
        #expect(Self.cull(wide, camera) == .front)
        let near = try Self.block(base: 999.5, precision: .float16, top: 1000)
        #expect(Self.cull(near, camera) == nil)
        // The same base under a 32-bit field is clear of its sheet.
        let exact = try Self.block(base: 999.5, precision: .float32, top: 1000)
        #expect(Self.cull(exact, camera) == .front)
        // Beyond half precision's range a height is stored as infinity.
        let huge = try Self.block(base: 0, precision: .float16, top: 70_000)
        #expect(Self.cull(huge, camera) == nil)
    }

    @Test("Nothing is left out of a block with no base, wherever the camera is (#322)")
    func openBlockDecision() throws {
        let field = try Self.block()
        field.skirt = HeightfieldSkirt(baseHeight: 0, drawsBase: false)
        for camera in [Self.perspective(tilt: 0.6), Self.perspective(tilt: .pi - 0.5)] {
            #expect(Self.cull(field, camera) == nil)
        }
        // With the base back, the same field is a closed block again.
        field.skirt = HeightfieldSkirt(baseHeight: 0)
        #expect(Self.cull(field, Self.perspective(tilt: .pi - 0.5)) == .front)
    }

    @Test("A field with no skirt leaves nothing out")
    func noSkirt() throws {
        let field = try Self.block()
        field.skirt = nil
        #expect(Self.cull(field, Self.perspective(tilt: 0.6)) == nil)
    }

    // MARK: Frames

    /// One renderer drawing one scene under either policy.
    private struct Rig {
        let name: String
        let render: (SkirtCullingPolicy) throws -> [UInt8]
        let culled: () -> MTLCullMode?
    }

    private static func offscreenRig(
        _ bodies: [ViewportBody], camera: CameraState, setup: Scene.Setup,
        allPasses: Bool = false
    ) throws -> Rig {
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            throw Scene.Unavailable()
        }
        var options = Scene.offscreenOptions(camera: camera, setup: setup)
        if allPasses {
            options.lightingConfiguration.shadowsEnabled = true
            options.lightingConfiguration.enableSSAO = true
            options.enableSilhouettes = true
        }
        let ids = bodies.map(\.id)
        return Rig(
            name: "offscreen",
            render: { policy in
                renderer.heightfieldSkirtCulling = policy
                return HeightfieldScene.pixels(
                    try #require(renderer.render(bodies: bodies, options: options))
                ).pixels
            },
            culled: {
                ids.compactMap { renderer.heightfieldState(forBodyID: $0)?.lastSkirtFarFaceCull }
                    .first
            })
    }

    private static func liveRig(
        _ bodies: [ViewportBody], camera: CameraState, setup: Scene.Setup
    ) throws -> Rig {
        // The closures hold `rig`: the renderer does not keep its controller alive.
        let rig = try Scene.liveRig(bodies, camera: camera, setup: setup)
        let ids = bodies.map(\.id)
        return Rig(
            name: "live",
            render: { policy in
                rig.renderer.heightfieldCache.skirtCulling = policy
                return try #require(
                    rig.renderer.renderHeadlessBGRA(
                        width: setup.size, height: setup.size,
                        backgroundColor: HeightfieldScene.background))
            },
            culled: {
                ids.compactMap {
                    rig.renderer.heightfieldCache.states[$0]?.lastSkirtFarFaceCull
                }.first
            })
    }

    private static func rigs(
        _ bodies: [ViewportBody], camera: CameraState, setup: Scene.Setup = Scene.Setup(),
        allPasses: Bool = false
    ) throws -> [Rig] {
        [
            try offscreenRig(bodies, camera: camera, setup: setup, allPasses: allPasses),
            try liveRig(bodies, camera: camera, setup: setup),
        ]
    }

    /// Hills 300 x 300 cells, about -35 to 35 high, with a skirt well below them; `noise` adds up
    /// to that much either way, cell by cell, the same in every run.
    private static func hills(base: Float = -100, noise: Float = 0) throws -> Heightfield {
        let width = 300
        var heights = [Float](repeating: 0, count: width * width)
        var random: UInt32 = 12_345
        for y in 0..<width {
            for x in 0..<width {
                random = random &* 1_664_525 &+ 1_013_904_223
                heights[y * width + x] =
                    25 * sin(Float(x) * 0.035) * cos(Float(y) * 0.03)
                    + 10 * sin(0.12 * Float(x) + 0.08 * Float(y))
                    + noise * (Float(random >> 16) / 32_767.5 - 1)
            }
        }
        let field = try Heightfield(width: width, height: width, heights: heights)
        field.skirt = HeightfieldSkirt(baseHeight: base, color: Scene.red)
        return field
    }

    /// A flat block 300 x 300 cells and 20 high, as large as the hills.
    private static func flat() throws -> Heightfield {
        let field = try Heightfield(width: 300, height: 300, initialHeight: 20)
        field.skirt = HeightfieldSkirt(baseHeight: -100, color: Scene.red)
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

    /// How frame `left` differs from frame `whole`: the pixels that differ, and how many of them are
    /// more than two pixels from any background pixel of either frame.
    private static func compare(
        _ whole: [UInt8], _ left: [UInt8], size: Int = Scene.size
    ) -> (differing: Int, inside: Int) {
        func isBackground(_ x: Int, _ y: Int) -> Bool {
            Scene.isBackground(Scene.rgb(whole, x, y, width: size))
                || Scene.isBackground(Scene.rgb(left, x, y, width: size))
        }
        var differing = 0
        var inside = 0
        for y in 0..<size {
            for x in 0..<size
            where Scene.rgb(whole, x, y, width: size) != Scene.rgb(left, x, y, width: size) {
                differing += 1
                var atSilhouette = false
                for yy in max(0, y - 2)...min(size - 1, y + 2) {
                    for xx in max(0, x - 2)...min(size - 1, x + 2) where isBackground(xx, yy) {
                        atSilhouette = true
                    }
                }
                if !atSilhouette { inside += 1 }
            }
        }
        return (differing, inside)
    }

    /// The most pixels of a 160 x 160 frame that may differ: the measured worst is 4.
    private static let silhouetteAllowance = 16

    // MARK: The same where it is left out

    @Test("Leaving the far faces out changes no pixel but a few at the silhouette, from every side")
    func noPixelChanges() throws {
        let cameras: [(String, CameraState)] = [
            ("above", Self.camera(tilt: 0.3)),
            ("oblique", Self.camera(yaw: 0.7, tilt: 0.95)),
            ("oblique, other side", Self.camera(yaw: 3.9, tilt: 1.2)),
            ("grazing", Self.camera(yaw: 2.2, tilt: 1.5)),
            ("below", Self.camera(yaw: 0.5, tilt: .pi - 0.6)),
            ("straight below", Self.camera(tilt: .pi)),
            ("ortho above", Self.camera(yaw: 0.4, tilt: 0.5, orthographic: true)),
            ("ortho oblique", Self.camera(yaw: 2.0, tilt: 1.1, orthographic: true)),
            ("ortho below", Self.camera(yaw: 1.0, tilt: 2.4, orthographic: true)),
        ]
        let scenes: [(String, Heightfield, Int)] = [
            ("hills", try Self.hills(), 4), ("hills", try Self.hills(), 1),
            ("noisy hills", try Self.hills(noise: 10), 4),
            ("noisy hills", try Self.hills(noise: 10), 1), ("flat", try Self.flat(), 4),
            ("flat", try Self.flat(), 1),
        ]
        var drawn = 0
        for (sceneName, field, msaa) in scenes {
            for (name, camera) in cameras {
                var setup = Scene.Setup(msaa: msaa)
                setup.displayMode = msaa == 1 ? .shaded : .shadedWithEdges
                for rig in try Self.rigs([Scene.body(field)], camera: camera, setup: setup) {
                    let label = "\(sceneName) \(name) \(rig.name) msaa \(msaa)"
                    let whole = try rig.render(.never)
                    #expect(rig.culled() == nil, "\(label): drawn whole")
                    let left = try rig.render(.automatic)
                    // Outside the block, so the frame is drawn with the far faces left out.
                    #expect(rig.culled() == .front, "\(label)")
                    drawn += 1
                    let difference = Self.compare(whole, left)
                    #expect(difference.inside == 0, "\(label): \(difference)")
                    #expect(difference.differing <= Self.silhouetteAllowance, "\(label)")
                    // The frame has the block in it.
                    #expect(Scene.count(whole) { !Scene.isBackground($0) } > 2_000, "\(label)")
                }
            }
        }
        #expect(drawn == 2 * scenes.count * cameras.count)
    }

    @Test("It changes nothing but the silhouette in any display mode, in both renderers")
    func everyDisplayMode() throws {
        let field = try Self.hills()
        let bodies = [Scene.body(field)]
        let camera = Self.camera(yaw: 0.7, tilt: 0.95)
        for mode in DisplayMode.allCases {
            var setup = Scene.Setup(msaa: 4)
            setup.displayMode = mode
            for rig in try Self.rigs(bodies, camera: camera, setup: setup) {
                let whole = try rig.render(.never)
                let left = try rig.render(.automatic)
                let difference = Self.compare(whole, left)
                #expect(difference.inside == 0, "\(mode.rawValue) \(rig.name): \(difference)")
                #expect(difference.differing <= Self.silhouetteAllowance, "\(mode.rawValue)")
                // The decision does not depend on the mode; the draws that ask for it do: `.xray`
                // draws the block translucent, `.wireframe` draws no skirt.
                #expect(rig.culled() == .front, "\(mode.rawValue) \(rig.name)")
                if mode == .xray || mode == .wireframe {
                    #expect(left == whole, "\(mode.rawValue) \(rig.name): nothing is left out")
                }
            }
        }
    }

    @Test(
        "It changes nothing but the silhouette with shadows, SSAO and silhouettes, selected or not")
    func everyPass() throws {
        let field = try Self.hills()
        var lighting = LightingConfiguration.threePoint
        lighting.shadowsEnabled = true
        lighting.enableSSAO = true
        let camera = Self.camera(yaw: 0.7, tilt: 0.95)
        // With a plate under the block there is no background at the block's silhouette to measure
        // from, so that scene is held to the few pixels the silhouette allows, which is far fewer than
        // a shadow pass that left the far faces out would change.
        for ground in [false, true] {
            for selected in [false, true] {
                var setup = Scene.Setup(msaa: 4)
                setup.lighting = lighting
                setup.selected = selected ? ["field"] : []
                let bodies = ground ? [Scene.body(field), Self.ground()] : [Scene.body(field)]
                for rig in try Self.rigs(bodies, camera: camera, setup: setup, allPasses: true) {
                    let whole = try rig.render(.never)
                    let left = try rig.render(.automatic)
                    let label = "\(rig.name) selected \(selected) ground \(ground)"
                    #expect(rig.culled() == .front, "\(label)")
                    let difference = Self.compare(whole, left)
                    if !ground { #expect(difference.inside == 0, "\(label): \(difference)") }
                    #expect(difference.differing <= Self.silhouetteAllowance, "\(label)")
                }
            }
        }
    }

    /// A plate under the block, which the block's shadow falls on.
    private static func ground() -> ViewportBody {
        var plate = ViewportBody.box(
            id: "ground", width: 900, height: 900, depth: 4, color: SIMD4(0.8, 0.8, 0.8, 1))
        plate.transform.columns.3 = SIMD4(150, 150, -140, 1)
        return plate
    }

    @Test("A mirrored block, which winds the other way, is left out the other way")
    func mirroredBlock() throws {
        let field = try Self.hills()
        var body = Scene.body(field)
        var mirror = matrix_identity_float4x4
        mirror.columns.0.x = -1
        mirror.columns.3 = SIMD4(300, 0, 0, 1)
        body.transform = mirror
        let camera = Self.camera(yaw: 0.7, tilt: 0.95)
        for rig in try Self.rigs([body], camera: camera, setup: Scene.Setup(msaa: 4)) {
            let whole = try rig.render(.never)
            let left = try rig.render(.automatic)
            #expect(rig.culled() == .back, "\(rig.name)")
            let difference = Self.compare(whole, left)
            #expect(difference.inside == 0, "\(rig.name): \(difference)")
            #expect(difference.differing <= Self.silhouetteAllowance, "\(rig.name)")
        }
    }

    @Test("A block with no base draws every triangle, so its inner faces show from below (#322)")
    func openBlock() throws {
        let field = try Self.hills()
        field.skirt = HeightfieldSkirt(baseHeight: -100, drawsBase: false, color: Scene.red)
        let body = Scene.body(field)
        let cameras: [(String, CameraState)] = [
            ("below", Self.camera(yaw: 0.5, tilt: .pi - 0.6)),
            ("straight below", Self.camera(tilt: .pi)),
            ("ortho below", Self.camera(yaw: 1.0, tilt: 2.4, orthographic: true)),
        ]
        var lighting = LightingConfiguration.threePoint
        lighting.shadowsEnabled = true
        lighting.enableSSAO = true
        for (name, camera) in cameras {
            var passes = Scene.Setup(msaa: 4)
            passes.lighting = lighting
            let rigs =
                try Self.rigs([body], camera: camera, setup: Scene.Setup(msaa: 4))
                // The depth prepass of SSAO and silhouettes is the other pass that leaves them out.
                + Self.rigs([body], camera: camera, setup: passes, allPasses: true)
            for rig in rigs {
                let whole = try rig.render(.never)
                #expect(try rig.render(.automatic) == whole, "\(name) \(rig.name)")
                #expect(rig.culled() == nil, "\(name) \(rig.name)")
                // Left out regardless, the inner faces seen through the opening are gone.
                let difference = Self.compare(whole, try rig.render(.always))
                #expect(
                    difference.differing > 1_000,
                    "\(name) \(rig.name): only \(difference.differing) px differ")
            }
        }
    }

    // MARK: Drawn where it could show

    @Test("A section plane through the block draws every triangle, and leaving them out would show")
    func sectionPlane() throws {
        let field = try Self.hills()
        let cut = ClipPlane(normal: SIMD3(-1, 0, 0), distance: 150)
        for camera in [
            Self.camera(yaw: 1.2, tilt: 1.0),  // looking into the cut from the +X side
            Self.camera(yaw: 0.6, tilt: 0.7),
        ] {
            var setup = Scene.Setup(msaa: 4)
            setup.clipPlanes = [cut]
            for rig in try Self.rigs([Scene.body(field)], camera: camera, setup: setup) {
                let whole = try rig.render(.never)
                // The rule declines, so the frame is the one drawn whole, byte for byte.
                #expect(try rig.render(.automatic) == whole, "\(rig.name)")
                #expect(rig.culled() == nil, "\(rig.name)")
                // Left out regardless, the inner faces the cut shows are gone.
                let regardless = try rig.render(.always)
                #expect(rig.culled() != nil, "\(rig.name)")
                let difference = Self.compare(whole, regardless)
                #expect(
                    difference.differing > 100,
                    "\(rig.name): only \(difference.differing) px differ"
                )
            }
        }
    }

    @Test("A camera inside the block draws every triangle, and leaving them out would show")
    func cameraInside() throws {
        let field = try Scene.block()
        let body = Scene.body(field)
        // The eye is 5 units from the middle of the block, inside it, looking down and along +Y.
        for tilt: Float in [0, .pi / 2] {
            let camera = CameraState(
                rotation: simd_quatf(angle: tilt, axis: SIMD3(1, 0, 0)), distance: 5,
                pivot: SIMD3(50, 50, 10))
            for rig in try Self.rigs([body], camera: camera, setup: Scene.Setup(msaa: 4)) {
                let whole = try rig.render(.never)
                #expect(try rig.render(.automatic) == whole, "\(rig.name) tilt \(tilt)")
                #expect(rig.culled() == nil, "\(rig.name) tilt \(tilt)")
                let regardless = try rig.render(.always)
                let difference = Self.compare(whole, regardless)
                #expect(
                    difference.differing > 1_000,
                    "\(rig.name) tilt \(tilt): only \(difference.differing) px differ")
            }
        }
    }

    @Test("A translucent block and an overlay block are never drawn with the far faces left out")
    func translucentAndOverlay() throws {
        let field = try Self.hills()
        let camera = Self.camera(yaw: 0.7, tilt: 0.95)
        let translucent = Scene.body(field, alpha: 0.5)
        var overlay = Scene.body(field)
        overlay.renderLayer = .overlay
        for (name, body) in [("translucent", translucent), ("overlay", overlay)] {
            for rig in try Self.rigs([body], camera: camera, setup: Scene.Setup(msaa: 4)) {
                let whole = try rig.render(.never)
                // Even where the rule would leave them out: the draw does not ask for it.
                #expect(try rig.render(.always) == whole, "\(name) \(rig.name)")
                #expect(try rig.render(.automatic) == whole, "\(name) \(rig.name)")
            }
        }
        // `.xray` draws the same block translucent.
        var setup = Scene.Setup(msaa: 4)
        setup.displayMode = .xray
        for rig in try Self.rigs([Scene.body(field)], camera: camera, setup: setup) {
            let whole = try rig.render(.never)
            #expect(try rig.render(.always) == whole, "xray \(rig.name)")
        }
    }

    @Test("The pick pass is not culled")
    func pickDoesNotCull() throws {
        let field = try Self.hills()
        let bodies = [Scene.body(field)]
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        // From above, where the rule leaves the far faces out of a frame, and from below.
        for camera in [Self.camera(yaw: 0.7, tilt: 0.95), Self.camera(tilt: .pi)] {
            let options = Scene.offscreenOptions(camera: camera, setup: Scene.Setup(msaa: 1))
            renderer.heightfieldSkirtCulling = .never
            let whole = try #require(renderer.renderPickMap(bodies: bodies, options: options))
            renderer.heightfieldSkirtCulling = .always
            let regardless = try #require(renderer.renderPickMap(bodies: bodies, options: options))
            #expect(whole.texels == regardless.texels)
        }
    }
}
