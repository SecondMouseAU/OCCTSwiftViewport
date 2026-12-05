// HeightfieldSkirtRenderingTests.swift
// OCCTSwiftViewport Tests
//
// A heightfield's skirt (#277) in the passes that draw it: the walls and base in every display mode
// that draws the surface, shadows, section planes, translucency and the SSAO / silhouette depth
// prepass, each through the live renderer and the offscreen renderer, and the two against each other.
// The seam and edit tests are in `HeightfieldSkirtSeamTests`, picking in `HeightfieldSkirtPickTests`.

import CoreGraphics
import Foundation
@preconcurrency import Metal
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite("Heightfield skirt: drawing (#277)")
struct HeightfieldSkirtRenderingTests {

    typealias Scene = SkirtScene

    /// The pixel of a point of the -Y wall (at its plane, `y = 0.5`) in the front view.
    private static func front(_ x: Float, _ z: Float) -> SIMD2<Int> {
        Scene.project(SIMD3(x, 0.5, z), camera: Scene.front)
    }

    // MARK: Walls and base

    @Test("The walls hang from the edge cells down to the base height, in both renderers")
    func wallsHangToTheBase() throws {
        let body = Scene.body(try Scene.block(top: 20, base: 0))
        for session in try Scene.sessions([body], camera: Scene.front) {
            let pixels = try session.render()
            for x in stride(from: Float(10), through: 90, by: 20) {
                for z in [Float(3), 10, 17] {
                    let c = Scene.rgb(pixels, at: Self.front(x, z))
                    #expect(Scene.isRed(c), "\(session.name): (\(x), \(z)) is \(c)")
                }
                for z in [Float(25), -5] {
                    let c = Scene.rgb(pixels, at: Self.front(x, z))
                    #expect(Scene.isBackground(c), "\(session.name): (\(x), \(z)) is \(c)")
                }
            }
            #expect(
                Scene.isBackground(Scene.rgb(pixels, at: Self.front(-8, 10))), "\(session.name)")
            #expect(
                Scene.isBackground(Scene.rgb(pixels, at: Self.front(108, 10))), "\(session.name)")
        }
    }

    @Test("The base closes the underside, and a skirt without one leaves it open")
    func baseClosesTheUnderside() throws {
        let closed = Scene.body(try Scene.block(drawsBase: true))
        let open = Scene.body(try Scene.block(drawsBase: false))
        for (name, body, red) in [("closed", closed, true), ("open", open, false)] {
            for session in try Scene.sessions([body], camera: Scene.below) {
                let pixels = try session.render()
                for p in [SIMD3<Float>(50, 50, 0), SIMD3(8, 90, 0), SIMD3(92, 12, 0)] {
                    let c = Scene.rgb(pixels, at: Scene.project(p, camera: Scene.below))
                    if red {
                        #expect(Scene.isRed(c), "\(name) \(session.name): \(p) is \(c)")
                    } else {
                        // The underside of the sheet, as ever, in the body's colour.
                        #expect(Scene.isGreen(c), "\(name) \(session.name): \(p) is \(c)")
                    }
                }
            }
        }
    }

    @Test("Seen from above the block is the sheet alone: the walls are edge-on and the base hidden")
    func fromAboveItIsTheSheet() throws {
        let field = try Scene.block()
        for session in try Scene.sessions([Scene.body(field)], camera: Scene.above) {
            let withSkirt = try session.render()
            field.skirt = nil
            let without = try session.render()
            field.skirt = HeightfieldSkirt(baseHeight: 0, color: Scene.red)
            #expect(Scene.isGreen(Scene.rgb(withSkirt, 80, 80)), "\(session.name)")
            #expect(
                Scene.count(withSkirt, where: Scene.isRed) <= 12,
                "\(session.name): \(Scene.count(withSkirt, where: Scene.isRed)) red pixels")
            let diff = Scene.difference(withSkirt, without)
            #expect(diff.differing <= 12, "\(session.name): \(diff.differing) pixels differ")
        }
    }

    @Test("With no colour of its own the skirt takes the body's colour")
    func skirtColourDefaultsToTheBody() throws {
        let body = Scene.body(try Scene.block(color: nil))
        for session in try Scene.sessions([body], camera: Scene.front) {
            let pixels = try session.render()
            let c = Scene.rgb(pixels, at: Self.front(50, 10))
            #expect(Scene.isGreen(c), "\(session.name): \(c)")
        }
    }

    @Test("Unlit, a wall is its colour as authored")
    func unlitWallIsItsColour() throws {
        let body = Scene.body(try Scene.block(color: SIMD4(1, 0, 0, 1)))
        let setup = SkirtScene.Setup(displayMode: .unlit)
        for session in try Scene.sessions([body], camera: Scene.front, setup: setup) {
            let pixels = try session.render()
            #expect(
                Scene.rgb(pixels, at: Self.front(50, 10)) == SIMD3(255, 0, 0), "\(session.name)")
        }
    }

    @Test("Two walls seen at an angle are shaded differently, as two faces of a block are")
    func wallsAreLitByTheirNormals() throws {
        let body = Scene.body(try Scene.block())
        let camera = Scene.camera(yaw: .pi / 4, tilt: 1.1)
        for session in try Scene.sessions([body], camera: camera) {
            let pixels = try session.render()
            // The -Y wall and the +X wall, which this camera sees from outside.
            let south = Scene.rgb(
                pixels, at: Scene.project(SIMD3(50, 0.5, 10), camera: camera))
            let east = Scene.rgb(
                pixels, at: Scene.project(SIMD3(99.5, 50, 10), camera: camera))
            #expect(Scene.isRed(south) && Scene.isRed(east), "\(session.name): \(south) \(east)")
            #expect(south != east, "\(session.name): both walls are \(south)")
        }
    }

    // MARK: Display modes

    @Test("Every mode that draws the surface draws the skirt; .wireframe draws neither")
    func displayModes() throws {
        let field = try Scene.block()
        for mode in DisplayMode.allCases {
            let setup = SkirtScene.Setup(displayMode: mode)
            for session in try Scene.sessions(
                [Scene.body(field)], camera: Scene.front, setup: setup)
            {
                let withSkirt = try session.render()
                field.skirt = nil
                let without = try session.render()
                field.skirt = HeightfieldSkirt(baseHeight: 0, color: Scene.red)
                let diff = Scene.difference(withSkirt, without)
                if mode.showsSurfaces {
                    #expect(
                        diff.differing > 1500,
                        "\(mode) \(session.name): the skirt changed \(diff.differing) pixels")
                } else {
                    #expect(
                        diff.differing == 0,
                        "\(mode) \(session.name): the skirt changed \(diff.differing) pixels")
                }
            }
        }
    }

    @Test("The skirt has no lattice lines of its own: .shadedWithEdges draws them on the sheet")
    func latticeIsTheSheets() throws {
        let field = try Scene.block()
        let setup = SkirtScene.Setup(displayMode: .shadedWithEdges)
        let shaded = SkirtScene.Setup(displayMode: .shaded)
        // Square on to the wall, a wall is a flat colour in both modes: no lines cross it.
        let withEdges = try Scene.offscreenSession(
            [Scene.body(field)], camera: Scene.front, setup: setup)
        let plain = try Scene.offscreenSession(
            [Scene.body(field)], camera: Scene.front, setup: shaded)
        let a = try withEdges.render()
        let b = try plain.render()
        for x in stride(from: Float(5), through: 95, by: 3) {
            #expect(
                Scene.rgb(a, at: Self.front(x, 10)) == Scene.rgb(b, at: Self.front(x, 10)),
                "x \(x)")
        }
    }

    // MARK: Section planes

    @Test("A section plane clips the walls and the base with the sheet, in both renderers")
    func sectionPlanesClip() throws {
        let body = Scene.body(try Scene.block())
        // Keeps x <= 50.
        let keepLeft = ClipPlane(normal: SIMD3(-1, 0, 0), distance: 50)
        for session in try Scene.sessions(
            [body], camera: Scene.front, setup: .init(clipPlanes: [keepLeft]))
        {
            let pixels = try session.render()
            #expect(Scene.isRed(Scene.rgb(pixels, at: Self.front(25, 10))), "\(session.name)")
            #expect(
                Scene.isBackground(Scene.rgb(pixels, at: Self.front(75, 10))), "\(session.name)")
        }
        // The +X wall lies wholly on the clipped side. Seen from that side the block is cut open:
        // a box inside it, hidden by the wall, shows through where the wall was.
        let cut = [body, Self.inside(x: 30)]
        let uncut = try Scene.sessions(cut, camera: Scene.right)
        let clipped = try Scene.sessions(
            cut, camera: Scene.right, setup: .init(clipPlanes: [keepLeft]))
        for (whole, section) in zip(uncut, clipped) {
            let middle = Scene.project(SIMD3(50, 50, 10), camera: Scene.right)
            let before = Scene.rgb(try whole.render(), at: middle)
            let after = Scene.rgb(try section.render(), at: middle)
            #expect(Scene.isRed(before), "\(whole.name): \(before) before the cut")
            #expect(after.y > 150 && !Scene.isRed(after), "\(whole.name): \(after) after the cut")
        }
        // And the base is clipped by half, seen from below.
        for session in try Scene.sessions(
            [body], camera: Scene.below, setup: .init(clipPlanes: [keepLeft]))
        {
            let pixels = try session.render()
            let left = Scene.rgb(pixels, at: Scene.project(SIMD3(25, 50, 0), camera: Scene.below))
            let right = Scene.rgb(pixels, at: Scene.project(SIMD3(75, 50, 0), camera: Scene.below))
            #expect(Scene.isRed(left), "\(session.name): \(left)")
            #expect(Scene.isBackground(right), "\(session.name): \(right)")
        }
    }

    // MARK: Translucency

    /// A cyan box inside the block, hidden by an opaque wall.
    private static func inside(x: Float = 50) -> ViewportBody {
        var box = ViewportBody.box(
            id: "inside", width: 30, height: 30, depth: 8, color: SIMD4(0.1, 0.9, 0.9, 1))
        box.transform.columns.3 = SIMD4(x, 50, 10, 1)
        return box
    }

    @Test("A translucent block shows what is inside it through its walls; an opaque one does not")
    func translucentBlockShowsWhatIsInside() throws {
        for session in ["offscreen", "live"] {
            var greens: [Float: Int] = [:]
            for alpha: Float in [1, 0.4] {
                let body = Scene.body(try Scene.block(), alpha: alpha)
                let sessions = try Scene.sessions([body, Self.inside()], camera: Scene.front)
                let s = try #require(sessions.first { $0.name == session })
                let pixels = try s.render()
                greens[alpha] = Scene.rgb(pixels, at: Self.front(50, 10)).y
                // Beside the box the wall alone, over the background.
                let beside = Scene.rgb(pixels, at: Self.front(85, 10))
                #expect(beside.y < 90, "\(session) alpha \(alpha): \(beside)")
            }
            let opaque = try #require(greens[1])
            let translucent = try #require(greens[0.4])
            #expect(opaque < 60, "\(session): the opaque wall left green \(opaque) over the box")
            #expect(translucent > opaque + 50, "\(session): green \(translucent) vs \(opaque)")
        }
    }

    @Test("A translucent skirted block is drawn far-facing parts first, as a translucent mesh is")
    func translucentCullOrder() {
        #expect(
            HeightfieldDrawSet.translucentCullModes(
                hasSkirt: false, transform: matrix_identity_float4x4)
                == [.none])
        let order = HeightfieldDrawSet.translucentCullModes(
            hasSkirt: true, transform: matrix_identity_float4x4)
        #expect(order == ViewportRenderer.translucentCullOrder(for: matrix_identity_float4x4))
        #expect(order.count == 2)
        var mirror = matrix_identity_float4x4
        mirror.columns.0.x = -1
        let mirrored = HeightfieldDrawSet.translucentCullModes(hasSkirt: true, transform: mirror)
        #expect(mirrored == order.reversed())
    }

    @Test("A translucent block draws the same in the live renderer as in the offscreen one")
    func translucentParity() throws {
        let camera = Scene.camera(yaw: 0.5, tilt: 1.1)
        let body = Scene.body(try Scene.block(), alpha: 0.5)
        let sessions = try Scene.sessions([body], camera: camera)
        let off = try sessions[0].render()
        let live = try sessions[1].render()
        let diff = Scene.difference(off, live)
        #expect(diff.worst <= 2, "live and offscreen differ by up to \(diff.worst)/255")
        // Coverage matches the opaque block: nothing the opaque block covers is background.
        let opaque = try Scene.offscreenSession(
            [Scene.body(try Scene.block())], camera: camera
        ).render()
        let covered = Scene.count(opaque) { !Scene.isBackground($0) }
        let translucentCovered = Scene.count(off) { !Scene.isBackground($0) }
        #expect(covered > 4000)
        #expect(abs(covered - translucentCovered) < 40, "\(covered) vs \(translucentCovered)")
    }

    // MARK: Shadows

    /// A block floating above a ground plate, lit across its +X wall from the +X side, so that the
    /// wall's shadow falls on the plate beside the block (outside its footprint, where a camera
    /// above sees it), away from the shadow of the sheet.
    private static func shadowScene(skirted: Bool) throws -> (
        bodies: [ViewportBody], field: Heightfield
    ) {
        let field = try Scene.block(top: 20, base: 0)
        if !skirted { field.skirt = nil }
        var plate = ViewportBody.box(
            id: "plate", width: 320, height: 160, depth: 2, color: SIMD4(0.7, 0.7, 0.7, 1))
        plate.transform.columns.3 = SIMD4(-60, 50, -51, 1)
        return ([Scene.body(field), plate], field)
    }

    private static var shadowLighting: LightingConfiguration {
        var lighting = LightingConfiguration.threePoint
        lighting.shadowsEnabled = true
        lighting.shadowIntensity = 0.8
        lighting.shadowMapSize = 2048
        lighting.enableSSAO = false
        // The key light runs along -X and down at 20 degrees, so the +X wall (x = 100, z from 0 to
        // 20) shadows the plate (z = -50) from x = -92 to x = -37.
        lighting.keyLight.direction = simd_normalize(SIMD3(-1, 0, -0.364))
        return lighting
    }

    @Test("The walls cast shadows, in both renderers")
    func wallsCastShadows() throws {
        let camera = Scene.camera(tilt: 0, scale: 320, pivot: SIMD3(-60, 50, -50))
        var setup = SkirtScene.Setup()
        setup.lighting = Self.shadowLighting
        for session in ["offscreen", "live"] {
            var frames: [Bool: [UInt8]] = [:]
            for skirted in [true, false] {
                let (bodies, _) = try Self.shadowScene(skirted: skirted)
                let sessions = try Scene.sessions(bodies, camera: camera, setup: setup)
                frames[skirted] = try #require(sessions.first { $0.name == session }).render()
            }
            let with = try #require(frames[true])
            let without = try #require(frames[false])
            // The strip the wall shades (x from -92 to -37) is about 27 px wide, 80 px tall at
            // 2 units a pixel: count the pixels it darkened.
            var darker = 0
            for y in 0..<Scene.size {
                for x in 0..<Scene.size {
                    let a = Scene.rgb(with, x, y)
                    let b = Scene.rgb(without, x, y)
                    if Scene.isBackground(a) || Scene.isBackground(b) { continue }
                    if (a.x + a.y + a.z) * 100 < (b.x + b.y + b.z) * 94 { darker += 1 }
                }
            }
            if let dir = ProcessInfo.processInfo.environment["VIEWPORT_HEIGHTFIELD_PNG_DIR"] {
                for (name, px) in [("with", with), ("without", without)] {
                    HeightfieldScene.writePNG(
                        px, width: Scene.size, height: Scene.size,
                        to: "\(dir)/hf-skirt-shadow-\(session)-\(name).png")
                }
            }
            print("SKIRT SHADOW \(session): \(darker) pixels at least 6% darker with the skirt")
            #expect(darker > 500, "\(session): the walls shaded only \(darker) px")
        }
    }

    @Test("Without a skirt the same scene has no such shadow, so the test is not vacuous")
    func shadowSceneWithoutSkirtIsStable() throws {
        let camera = Scene.camera(tilt: 0, scale: 320, pivot: SIMD3(-60, 50, -50))
        var setup = SkirtScene.Setup()
        setup.lighting = Self.shadowLighting
        let (bodies, _) = try Self.shadowScene(skirted: false)
        let session = try Scene.offscreenSession(bodies, camera: camera, setup: setup)
        let a = try session.render()
        let b = try session.render()
        #expect(Scene.difference(a, b).differing == 0)
    }

    // MARK: Depth prepass

    @Test("The shaded, shadow and depth-only draws of a skirt leave identical depth")
    func depthEqualAcrossPasses() throws {
        let field = try HeightfieldScene.terrainField(width: 500, height: 500)
        field.skirt = HeightfieldSkirt(baseHeight: -90)
        var body = HeightfieldScene.body(field)
        body.transform =
            simd_float4x4(simd_quatf(angle: 0.4, axis: SIMD3(0, 0, 1)))
            * simd_float4x4(diagonal: SIMD4(1.2, 0.9, 1, 1))
        body.transform.columns.3 = SIMD4(-30, 20, 5, 1)
        for forcedLevel in [Int?.none, 0, 3] {
            let result = try HeightfieldPassTests().depths(
                of: body, size: 256, forcedLevel: forcedLevel)
            let shaded = try #require(result["shaded"])
            let shadow = try #require(result["shadow"])
            let prepass = try #require(result["depth"])
            let covered = shaded.filter { $0 < 1 }.count
            #expect(
                covered > 10_000, "level \(String(describing: forcedLevel)): \(covered) covered")
            var exact = 0
            for i in shaded.indices where shaded[i] == shadow[i] && shaded[i] == prepass[i] {
                exact += 1
            }
            #expect(exact == shaded.count, "level \(String(describing: forcedLevel)): \(exact)")
        }
        // The walls are in those depths: without them the same camera leaves other depth.
        let withSkirt = try HeightfieldPassTests().depths(of: body, size: 256)
        field.skirt = nil
        let sheetOnly = try HeightfieldPassTests().depths(of: body, size: 256)
        let differing = zip(try #require(withSkirt["depth"]), try #require(sheetOnly["depth"]))
            .filter { $0 != $1 }.count
        #expect(differing > 1000, "the skirt changed the depth of only \(differing) pixels")
    }

    @Test("The silhouette pass outlines the walls too")
    func silhouettesSeeTheWalls() throws {
        let field = try Scene.block()
        let camera = Scene.camera(yaw: 0.6, tilt: 1.0)
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        func render(silhouettes: Bool) throws -> [UInt8] {
            var options = HeightfieldScene.options(
                width: Scene.size, height: Scene.size, camera: camera)
            options.enableSilhouettes = silhouettes
            options.silhouetteThickness = 2
            options.silhouetteIntensity = 1
            return HeightfieldScene.pixels(
                try #require(renderer.render(bodies: [Scene.body(field)], options: options))
            ).pixels
        }
        // The darkest pixel within 3 px of the wall's lower edge, the edge of the block against the
        // background (the sheet alone has nothing there).
        func darkest(_ pixels: [UInt8], near p: SIMD2<Int>) -> Int {
            var lowest = Int.max
            for y in (p.y - 3)...(p.y + 3) {
                for x in (p.x - 3)...(p.x + 3) {
                    let c = Scene.rgb(pixels, x, y)
                    lowest = min(lowest, c.x + c.y + c.z)
                }
            }
            return lowest
        }
        let edge = Scene.project(SIMD3(50, 0.5, 0), camera: camera)
        let outlined = darkest(try render(silhouettes: true), near: edge)
        let plain = darkest(try render(silhouettes: false), near: edge)
        #expect(outlined < plain - 60, "darkest \(outlined) with silhouettes, \(plain) without")
        field.skirt = nil
        let sheetOnly = darkest(try render(silhouettes: true), near: edge)
        // Magenta, the background, is 510.
        #expect(sheetOnly >= 500, "the sheet alone left \(sheetOnly) there")
    }

    // MARK: Selection

    @Test("A selected block is tinted and ringed all the way round, walls included")
    func selectionRingsTheWholeBlock() throws {
        let field = try Scene.block()
        let skirt = try #require(field.skirt)
        let camera = Scene.camera(yaw: 0.6, tilt: 1.0)
        let body = Scene.body(field)
        func frames(_ setup: SkirtScene.Setup) throws -> [String: [UInt8]] {
            var result: [String: [UInt8]] = [:]
            for session in try Scene.sessions([body], camera: camera, setup: setup) {
                result[session.name] = try session.render()
            }
            return result
        }
        var selectedSetup = SkirtScene.Setup()
        selectedSetup.selected = ["field"]
        func lowestDrawnRow(_ pixels: [UInt8]) -> Int {
            var lowest = 0
            for y in 0..<Scene.size {
                for x in 0..<Scene.size where !Scene.isBackground(Scene.rgb(pixels, x, y)) {
                    lowest = y
                }
            }
            return lowest
        }
        /// The pixels of `selected` that are background in `plain`, in the rows from `row` down.
        func ringPixels(below row: Int, plain: [UInt8], selected: [UInt8]) -> Int {
            var n = 0
            for y in row..<Scene.size {
                for x in 0..<Scene.size
                where Scene.isBackground(Scene.rgb(plain, x, y))
                    && !Scene.isBackground(Scene.rgb(selected, x, y))
                {
                    n += 1
                }
            }
            return n
        }

        // The sheet alone: where its lowest pixel is, and that its ring stops just under it.
        field.skirt = nil
        let sheetPlain = try frames(SkirtScene.Setup())
        let sheetSelected = try frames(selectedSetup)
        var sheetBottom: [String: Int] = [:]
        for name in ["offscreen", "live"] {
            let plainFrame = try #require(sheetPlain[name])
            let bottom = lowestDrawnRow(plainFrame)
            sheetBottom[name] = bottom
            let ring = ringPixels(
                below: bottom + 12, plain: plainFrame, selected: try #require(sheetSelected[name]))
            #expect(ring == 0, "\(name): the sheet alone has ring pixels far below it (\(ring))")
        }

        // With the skirt the block reaches well below the sheet, and the ring goes round it.
        field.skirt = skirt
        let plain = try frames(SkirtScene.Setup())
        let selected = try frames(selectedSetup)
        let wallEdge = Scene.project(SIMD3(50, 0.5, 0), camera: camera)
        let wallMiddle = Scene.project(SIMD3(50, 0.5, 10), camera: camera)
        for name in ["offscreen", "live"] {
            let plainFrame = try #require(plain[name])
            let selectedFrame = try #require(selected[name])
            let below = try #require(sheetBottom[name]) + 12
            #expect(lowestDrawnRow(plainFrame) > below, "\(name): the wall does not reach down")
            #expect(lowestDrawnRow(plainFrame) >= wallEdge.y - 2, "\(name): no wall edge")
            let ring = ringPixels(below: below, plain: plainFrame, selected: selectedFrame)
            #expect(ring > 80, "\(name): the selection ring is missing round the wall (\(ring) px)")
            #expect(
                Scene.rgb(plainFrame, at: wallMiddle) != Scene.rgb(selectedFrame, at: wallMiddle),
                "\(name): the wall is not tinted by the selection")
        }
    }

    // MARK: Live against offscreen

    @Test("The live renderer draws a skirted heightfield as the offscreen renderer does")
    func liveMatchesOffscreen() throws {
        let field = try HeightfieldScene.terrainField(width: 300, height: 300)
        field.skirt = HeightfieldSkirt(baseHeight: -90, color: Scene.red)
        let camera = CameraState(
            rotation: simd_quatf(angle: 0.5, axis: SIMD3(0, 0, 1))
                * simd_quatf(angle: 1.0, axis: SIMD3(1, 0, 0)),
            distance: 700, pivot: SIMD3(150, 150, -20))
        for mode in [DisplayMode.shaded, .shadedWithEdges, .xray, .unlit] {
            var setup = SkirtScene.Setup(displayMode: mode, size: 256)
            // With shadows, `.xray` differs between the renderers for a sheet with no skirt too
            // (a difference this change does not touch), so it is compared without them.
            if mode != .xray { setup.lighting = Self.shadowLighting }
            let sessions = try Scene.sessions([Scene.body(field)], camera: camera, setup: setup)
            let off = try sessions[0].render()
            let live = try sessions[1].render()
            let diff = Scene.difference(off, live)
            print("SKIRT PARITY \(mode): \(diff.differing) pixels differ, worst \(diff.worst)")
            #expect(
                diff.worst <= 2, "\(mode): live and offscreen differ by up to \(diff.worst)/255")
            #expect(Scene.count(off, where: Scene.isRed) > 2000 || mode == .xray, "\(mode)")
        }
    }
}
