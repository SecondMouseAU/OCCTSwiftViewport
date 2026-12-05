// HeightfieldSkirtPickTests.swift
// OCCTSwiftViewport Tests
//
// Picking a heightfield's skirt (#277). The GPU pick stamps the cell index of the sheet, a wall or
// the base, with the part in the two bits above the cell index; the pick decoder reads the part
// into `HeightfieldHit.part`. Each test drives the live renderer's real frame encoder through its
// headless entry point and reads the pick texture back with `performPick`, and the offscreen
// renderer's pick map for the same scene.

import CoreGraphics
import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite("Heightfield skirt: picking (#277)")
struct HeightfieldSkirtPickTests {

    typealias Scene = SkirtScene

    private static let size = 512

    /// The pixel of a point of the block under `camera`, at the pick tests' 512 x 512.
    private static func pixel(_ p: SIMD3<Float>, _ camera: CameraState) -> SIMD2<Int> {
        Scene.project(p, camera: camera, size: size)
    }

    private static func ndc(_ pixel: SIMD2<Int>) -> SIMD2<Float> {
        let s = Float(size)
        return SIMD2((Float(pixel.x) + 0.5) / s * 2 - 1, 1 - (Float(pixel.y) + 0.5) / s * 2)
    }

    private static func rig(
        _ bodies: [ViewportBody], camera: CameraState, followsDisplayMode: Bool = true
    ) throws -> HeightfieldPickRig {
        try HeightfieldPickRig(
            bodies: bodies, camera: camera, width: size, height: size,
            followsDisplayMode: followsDisplayMode)
    }

    private static func offscreenOptions(
        camera: CameraState, mode: DisplayMode = .shaded, followsDisplayMode: Bool = true
    ) -> OffscreenRenderOptions {
        var options = HeightfieldScene.options(
            width: size, height: size, camera: camera, displayMode: mode)
        options.pickFollowsDisplayMode = followsDisplayMode
        options.pickRadius = 0
        return options
    }

    /// A point on each wall, the camera square on to it, and the cell the pick should name.
    private static let walls:
        [(name: String, point: SIMD3<Float>, camera: CameraState, cell: SIMD2<Int>)] =
            [
                ("-Y", SIMD3(20.5, 0.5, -50), Scene.front, SIMD2(20, 0)),
                ("+X", SIMD3(99.5, 30.5, -50), Scene.right, SIMD2(99, 30)),
                (
                    "+Y", SIMD3(70.5, 99.5, -50), Scene.camera(yaw: .pi, tilt: .pi / 2),
                    SIMD2(70, 99)
                ),
                (
                    "-X", SIMD3(0.5, 45.5, -50), Scene.camera(yaw: -.pi / 2, tilt: .pi / 2),
                    SIMD2(0, 45)
                ),
            ]

    // MARK: The GPU pick

    @Test("A pick on a wall names the wall and the edge cell beside it")
    func wallPick() async throws {
        // Terrain whose edge cells stay between about -35 and 45, over a base at -60: the wall at
        // every pick point, 50 below the origin, is wall whatever the terrain does.
        let field = try HeightfieldScene.terrainField(width: 100, height: 100)
        field.skirt = HeightfieldSkirt(baseHeight: -60)
        for wall in Self.walls {
            let rig = try Self.rig([HeightfieldScene.body(field)], camera: wall.camera)
            let at = Self.pixel(wall.point, wall.camera)
            let result = try #require(await rig.pick(at), "\(wall.name): no hit at \(at)")
            let hit = try #require(result.heightfield, "\(wall.name): no heightfield payload")
            #expect(result.bodyID == "field", "\(wall.name)")
            #expect(result.kind == .face, "\(wall.name)")
            #expect(hit.part == .wall, "\(wall.name): \(hit.part)")
            #expect(hit.cell == wall.cell, "\(wall.name): cell \(hit.cell), expected \(wall.cell)")
            #expect(result.triangleIndex == wall.cell.y * 100 + wall.cell.x, "\(wall.name)")
            #expect(hit.cellIndex == result.triangleIndex, "\(wall.name)")
            let truth = try #require(field.sample(x: wall.cell.x, y: wall.cell.y))
            #expect(hit.height == truth.height, "\(wall.name)")
            #expect(hit.attribute == truth.attribute, "\(wall.name)")
        }
    }

    @Test(
        "A pick on the base names the base and the cell above it; one on the sheet names the sheet")
    func baseAndSheetPicks() async throws {
        let field = try Scene.block(top: 20, base: 0)
        let bodies = [Scene.body(field)]
        let point = SIMD3<Float>(30.5, 60.5, 0)
        let below = try Self.rig(bodies, camera: Scene.below)
        let base = try #require(await below.pick(Self.pixel(point, Scene.below)))
        let baseHit = try #require(base.heightfield)
        #expect(baseHit.part == .base)
        #expect(baseHit.cell == SIMD2(30, 60))
        #expect(base.triangleIndex == 60 * 100 + 30)
        #expect(base.kind == .face && base.bodyID == "field")

        let above = try Self.rig(bodies, camera: Scene.above)
        let top = try #require(await above.pick(Self.pixel(SIMD3(30.5, 60.5, 20), Scene.above)))
        let topHit = try #require(top.heightfield)
        #expect(topHit.part == .top)
        #expect(topHit.cell == SIMD2(30, 60))
        #expect(topHit.height == 20)

        // With no base the same pixel looks up at the sheet's underside.
        field.skirt = HeightfieldSkirt(baseHeight: 0, drawsBase: false)
        let open = try Self.rig(bodies, camera: Scene.below)
        let underside = try #require(await open.pick(Self.pixel(point, Scene.below)))
        #expect(underside.heightfield?.part == .top)
        #expect(underside.heightfield?.cell == SIMD2(30, 60))
    }

    @Test("A field with no skirt always reports the sheet")
    func noSkirtIsAlwaysTop() async throws {
        let field = try Scene.block(top: 20, base: 0)
        field.skirt = nil
        let rig = try Self.rig([Scene.body(field)], camera: Scene.above)
        let result = try #require(await rig.pick(Self.pixel(SIMD3(30.5, 60.5, 20), Scene.above)))
        #expect(result.heightfield?.part == .top)
        #expect(result.heightfield?.cell == SIMD2(30, 60))
    }

    @Test("The part is the bits above the cell index: the object index and the kind are untouched")
    func partBitsDoNotDisturbTheRest() async throws {
        let first = Scene.body(try Scene.block(), id: "first")
        var second = Scene.body(try Scene.block(), id: "second")
        second.transform.columns.3 = SIMD4(200, 0, 0, 1)
        let camera = Scene.camera(tilt: .pi / 2, scale: 400, pivot: SIMD3(150, 50, 10))
        let rig = try Self.rig([first, second], camera: camera)
        // The second block's -Y wall, 200 units to the right of the first.
        let hit = try #require(await rig.pick(Self.pixel(SIMD3(250.5, 0.5, 10), camera)))
        #expect(hit.bodyID == "second")
        #expect(hit.bodyIndex == 1)
        #expect(hit.kind == .face)
        #expect(hit.heightfield?.part == .wall)
        #expect(hit.heightfield?.cell == SIMD2(50, 0))
        let other = try #require(await rig.pick(Self.pixel(SIMD3(50.5, 0.5, 10), camera)))
        #expect(other.bodyID == "first")
        #expect(other.bodyIndex == 0)
        #expect(other.heightfield?.part == .wall)
    }

    @Test("The encoding round-trips every cell of the largest field on every part")
    func encodingRoundTrips() {
        let last = Heightfield.maximumDimension * Heightfield.maximumDimension - 1
        #expect(UInt32(last) <= PickEncoding.heightfieldCellMask)
        for cell in [0, 1, 99, 16_320, 16_321, 1_000_000, last] {
            for part in [HeightfieldPart.top, .wall, .base] {
                let primitive = PickEncoding.heightfieldPrimitive(cellIndex: cell, part: part)
                #expect(primitive <= PickEncoding.primitiveMask, "\(cell) \(part) overflows")
                let split = PickEncoding.splitHeightfieldPrimitive(Int(primitive))
                #expect(split.cellIndex == cell, "\(cell) \(part)")
                #expect(split.part == part, "\(cell) \(part)")
            }
        }
        // A sheet pick is the cell index as it always was.
        #expect(PickEncoding.heightfieldPrimitive(cellIndex: 12_345, part: .top) == 12_345)
    }

    // MARK: Refinement and the CPU ray

    @Test("refinePick makes the cell of a wall pick exact and keeps the part")
    func refinePickKeepsThePart() async throws {
        let field = try HeightfieldScene.terrainField(width: 300, height: 200)
        field.skirt = HeightfieldSkirt(baseHeight: -90)
        let camera = Scene.camera(
            tilt: .pi / 2, scale: 320, pivot: SIMD3(150, 100, 0))
        let bodies = [HeightfieldScene.body(field)]
        let rig = try Self.rig(bodies, camera: camera)
        // The wall is the field's -Y edge, from the terrain down to -90: its middle, 45 units
        // below the surface, is on it whatever the terrain does there.
        let point = SIMD3<Float>(150.5, 0.5, -60)
        let at = Self.pixel(point, camera)
        let live = try #require(await rig.pick(at))
        #expect(live.heightfield?.part == .wall)
        let refined = try #require(
            rig.controller.refinePick(live, ndc: Self.ndc(at), bodies: bodies))
        let hit = try #require(refined.heightfield)
        #expect(hit.part == .wall)
        #expect(hit.cell == SIMD2(150, 0), "\(hit.cell)")
        #expect(refined.triangleIndex == 150)
    }

    @Test("A pick that landed on the sheet is refined and measured on the sheet, not on the skirt")
    func sheetPickStaysOnTheSheet() async throws {
        // `.wireframe` draws and picks no skirt, and a camera below the block would otherwise have
        // the invisible base in front of the lattice line it tapped.
        let field = try Scene.block(top: 20, base: 0)
        let bodies = [Scene.body(field)]
        let rig = try HeightfieldPickRig(
            bodies: bodies, camera: Scene.below, width: Self.size, height: Self.size,
            sampleCount: 1)
        rig.controller.displayMode = .wireframe
        _ = try #require(
            rig.renderer.renderHeadlessBGRA(
                width: Self.size, height: Self.size, backgroundColor: HeightfieldScene.background))
        // The lattice lines are 16 px apart, so one is within a few pixels of any start.
        var line: (pixel: SIMD2<Int>, result: PickResult)?
        for x in 250..<270 where line == nil {
            let pixel = SIMD2(x, Self.size / 2)
            if let result = await rig.pick(pixel) { line = (pixel, result) }
        }
        let tapped = try #require(line, "no lattice line within 20 px")
        #expect(tapped.result.heightfield?.part == .top)

        let ndc = Self.ndc(tapped.pixel)
        let refined = try #require(
            rig.controller.refinePick(tapped.result, ndc: ndc, bodies: bodies))
        #expect(refined.heightfield?.part == .top, "\(String(describing: refined.heightfield))")

        rig.controller.measurementMode = .distance
        rig.controller.handleTapPick(
            result: tapped.result, ndc: ndc, bodies: bodies, aspectRatio: 1)
        let point = try #require(rig.controller.pendingMeasurementPoints.first)
        #expect(
            abs(point.z - 20) < 0.01, "the point is on the sheet, z = 20, not the base: \(point)")
    }

    @Test("Tap-to-measure puts points on the wall and on the base, and measures between them")
    func measuringTheBlock() async throws {
        let field = try Scene.block(top: 20, base: 0)
        let bodies = [Scene.body(field)]
        // From in front of the -Y wall and below the block, so that one view has the wall and the
        // base: a tap on the wall, then one on the base.
        let camera = Scene.camera(tilt: .pi / 2 + 0.6)
        let wallPoint = SIMD3<Float>(20.5, 0.5, 8)
        let basePoint = SIMD3<Float>(20.5, 60.5, 0)
        let rig = try Self.rig(bodies, camera: camera)
        rig.controller.measurementMode = .distance

        func tap(_ point: SIMD3<Float>) async throws {
            let at = Self.pixel(point, camera)
            let raw = try #require(await rig.pick(at), "the GPU pick missed \(point)")
            let hit = try #require(raw.heightfield)
            #expect(hit.part != .top, "\(point): \(hit.part)")
            rig.controller.handleTapPick(
                result: raw, ndc: Self.ndc(at), bodies: bodies, aspectRatio: 1)
        }
        // One pixel is 160 / 512 units; the ray goes through the pixel's centre.
        let pixel: Float = 160 / 512
        try await tap(wallPoint)
        let first = try #require(rig.controller.pendingMeasurementPoints.first)
        #expect(abs(first.y - 0.5) < 0.01, "the wall's plane: \(first)")
        #expect(abs(first.x - wallPoint.x) < 2 * pixel, "\(first)")
        #expect(abs(first.z - wallPoint.z) < 2 * pixel, "\(first)")

        try await tap(basePoint)
        let measurement = try #require(rig.controller.measurements.first)
        guard case .distance(let distance) = measurement else {
            Issue.record("expected a distance measurement")
            return
        }
        #expect(abs(distance.end.z) < 0.01, "the base is at z = 0: \(distance.end)")
        #expect(abs(distance.end.x - basePoint.x) < 2 * pixel, "\(distance.end)")
        #expect(abs(distance.end.y - basePoint.y) < 2 * pixel, "\(distance.end)")
        let expected = simd_length(basePoint - wallPoint)
        #expect(
            abs(distance.distance - expected) < 4 * pixel, "\(distance.distance) vs \(expected)")
    }

    // MARK: Headless and live

    @Test("A headless pick equals the live pick, on the sheet, a wall and the base")
    func headlessPickEqualsLivePick() async throws {
        let field = try Scene.block(top: 20, base: 0)
        let bodies = [Scene.body(field)]
        let cases: [(CameraState, SIMD3<Float>, HeightfieldPart)] = [
            (Scene.front, SIMD3(20.5, 0.5, 10), .wall),
            (Scene.below, SIMD3(30.5, 60.5, 0), .base),
            (Scene.above, SIMD3(30.5, 60.5, 20), .top),
        ]
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        for (camera, point, part) in cases {
            let rig = try Self.rig(bodies, camera: camera)
            let map = try #require(
                renderer.renderPickMap(
                    bodies: bodies, options: Self.offscreenOptions(camera: camera)))
            let at = Self.pixel(point, camera)
            let live = try #require(await rig.pick(at), "\(part): no live hit")
            let headless = try #require(map.pick(at: at), "\(part): no headless hit")
            #expect(live.heightfield?.part == part)
            #expect(live.heightfield == headless.heightfield, "\(part)")
            #expect(live.triangleIndex == headless.triangleIndex, "\(part)")
            #expect(live.kind == headless.kind, "\(part)")
        }
    }

    // MARK: Section planes and display modes

    @Test("A section plane makes the clipped wall unpickable, in both renderers")
    func clippedWallIsNotPickable() async throws {
        let field = try Scene.block(top: 20, base: 0)
        let bodies = [Scene.body(field)]
        let at = Self.pixel(SIMD3(99.5, 50.5, 10), Scene.right)
        // Keeps x <= 50: the +X wall is gone, and the pick goes through to the -X wall's far side.
        let keepLeft = ClipPlane(normal: SIMD3(-1, 0, 0), distance: 50)

        let rig = try Self.rig(bodies, camera: Scene.right)
        let whole = try #require(await rig.pick(at))
        #expect(whole.heightfield?.cell.x == 99)
        rig.controller.clipPlanes = [keepLeft]
        _ = rig.renderer.renderHeadlessBGRA(
            width: Self.size, height: Self.size, backgroundColor: HeightfieldScene.background)
        let clipped = try #require(await rig.pick(at))
        #expect(
            clipped.heightfield?.cell.x == 0, "live: \(String(describing: clipped.heightfield))")

        guard let renderer = OffscreenRenderer() else { return }
        var options = Self.offscreenOptions(camera: Scene.right)
        let before = try #require(renderer.performPick(bodies: bodies, at: at, options: options))
        #expect(before.heightfield?.cell.x == 99)
        options.clipPlanes = [keepLeft]
        let after = try #require(renderer.performPick(bodies: bodies, at: at, options: options))
        #expect(after.heightfield?.cell.x == 0, "offscreen")
    }

    @Test(
        "The skirt is picked wherever the surface is: not in .wireframe, in every mode when asked")
    func pickFollowsTheDisplayMode() throws {
        let field = try Scene.block(top: 20, base: 0)
        let bodies = [Scene.body(field)]
        let at = Self.pixel(SIMD3(20.5, 0.5, 10), Scene.front)
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        for mode in DisplayMode.allCases {
            let follows = renderer.performPick(
                bodies: bodies, at: at,
                options: Self.offscreenOptions(camera: Scene.front, mode: mode))
            if mode.showsSurfaces {
                #expect(follows?.heightfield?.part == .wall, "\(mode)")
            } else {
                #expect(follows == nil, "\(mode): \(String(describing: follows?.heightfield))")
            }
            let all = renderer.performPick(
                bodies: bodies, at: at,
                options: Self.offscreenOptions(
                    camera: Scene.front, mode: mode, followsDisplayMode: false))
            #expect(all?.heightfield?.part == .wall, "\(mode) with the setting off")
        }
    }

    @Test("A field with no skirt has the pick map it had, with a skirt added and removed")
    func pickMapIsStable() throws {
        let field = try HeightfieldScene.terrainField(width: 200, height: 200)
        let bodies = [HeightfieldScene.body(field)]
        let camera = CameraState(
            rotation: simd_quatf(angle: 0.7, axis: SIMD3(1, 0, 0)), distance: 400,
            pivot: SIMD3(100, 100, 0))
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let options = Self.offscreenOptions(camera: camera)
        let first = try #require(renderer.renderPickMap(bodies: bodies, options: options))
        field.skirt = HeightfieldSkirt(baseHeight: -90)
        let skirted = try #require(renderer.renderPickMap(bodies: bodies, options: options))
        field.skirt = nil
        let last = try #require(renderer.renderPickMap(bodies: bodies, options: options))
        #expect(first.texels == last.texels)
        #expect(first.texels != skirted.texels, "the skirt left the pick map as it was")
    }
}
