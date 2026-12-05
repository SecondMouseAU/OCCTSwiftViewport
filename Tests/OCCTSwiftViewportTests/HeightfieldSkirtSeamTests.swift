// HeightfieldSkirtSeamTests.swift
// OCCTSwiftViewport Tests
//
// The two promises that make a skirt cheap (#277): its walls take their top from the sheet's own
// edge vertices at every level of detail, so there is no gap between a wall and the sheet however
// coarse the tile, and they read the sheet's height texture, so an edit moves them with no rebuild.
//
// The seam test is `HeightfieldRenderingTests.noCracks` turned on the wall. The field is seen from
// outside and above with the skirt open underneath, so a gap between a wall and the sheet lets the
// ray through the block and out of its open base to the background. Two measures: the render
// against the same view with every tile at level 0 (a seam that depends on the level of detail),
// and the render alone, in which no background pixel may lie between the sheet and the ground
// below the wall (a gap of any kind, whatever the reference would have drawn).

import CoreGraphics
import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite("Heightfield skirt: seams and edits (#277)")
struct HeightfieldSkirtSeamTests {

    typealias Scene = SkirtScene

    // MARK: Seams

    /// The camera for a seam test: outside the -Y wall, looking along it from above at `elevation`,
    /// turned `yaw` about the field so the wall recedes and its tiles span several levels.
    private static func seamCamera(
        distance: Float, yaw: Float = 0.7, elevation: Float = 0.7
    ) -> CameraState {
        CameraState(
            rotation: simd_quatf(angle: yaw, axis: SIMD3(0, 0, 1))
                * simd_quatf(angle: Float.pi / 2 - elevation, axis: SIMD3(1, 0, 0)),
            distance: distance, pivot: SIMD3(1000, 0, -30))
    }

    /// The levels the planned walls use, from every edge.
    private static func wallLevels(_ renderer: OffscreenRenderer) -> Set<Int> {
        var levels: Set<Int> = []
        for edge in renderer.heightfieldState(forBodyID: "field")?.lastPlan?.skirt?.wallRanges ?? []
        {
            for (level, range) in edge.enumerated() where range.count > 0 { levels.insert(level) }
        }
        return levels
    }

    /// What a seam view measures.
    struct Seam {
        /// Background pixels where the level-0 render has the block, well clear of its silhouette.
        var holes: Int
        /// Background pixels with something drawn above and below them, near the wall.
        var enclosed: Int
        /// How many pixels the holes were counted over.
        var interior: Int
        /// The levels of detail the planned walls use.
        var levels: Set<Int>
    }

    /// Renders the skirted field at every level of detail the camera needs and at level 0, and
    /// measures the seam between the sheet and the wall.
    private static func seamHoles(
        field: Heightfield, camera: CameraState, size: Int = 512
    ) throws -> Seam {
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            throw Scene.Unavailable()
        }
        let body = Scene.body(field)
        let options = HeightfieldScene.options(width: size, height: size, camera: camera)
        renderer.heightfieldForcedLevel = 0
        let reference = HeightfieldScene.pixels(
            try #require(renderer.render(bodies: [body], options: options)))
        renderer.heightfieldForcedLevel = nil
        let image = try #require(renderer.render(bodies: [body], options: options))
        let lod = HeightfieldScene.pixels(image)
        if let dir = ProcessInfo.processInfo.environment["VIEWPORT_HEIGHTFIELD_PNG_DIR"] {
            HeightfieldScene.writePNG(
                lod.pixels, width: size, height: size,
                to: "\(dir)/hf-skirt-seam-\(Int(camera.distance)).png")
            HeightfieldScene.writePNG(
                reference.pixels, width: size, height: size,
                to: "\(dir)/hf-skirt-seam-ref-\(Int(camera.distance)).png")
        }
        // A pixel the reference covers, with everything within `margin` pixels covered too (clear
        // of the silhouette, which the coarse levels' min heights shift by a few pixels), must not
        // be background in the level-of-detail render. Only pixels within `reach` of the wall count:
        // the sheet's own silhouette, far away at the top of the view, is what `noCracks` is for.
        let margin = 8
        let reach = 6
        let background = (0..<(size * size)).map {
            Scene.isBackground(Scene.rgb(reference.pixels, $0 % size, $0 / size, width: size))
        }
        let wall = (0..<(size * size)).map {
            Scene.isRed(Scene.rgb(reference.pixels, $0 % size, $0 / size, width: size))
        }
        let near = HeightfieldScene.dilate(background, width: size, height: size, radius: margin)
        let nearWall = HeightfieldScene.dilate(wall, width: size, height: size, radius: reach)
        var interior = 0
        var holes = 0
        for y in 0..<size {
            for x in 0..<size where !near[y * size + x] && nearWall[y * size + x] {
                interior += 1
                if Scene.isBackground(Scene.rgb(lod.pixels, x, y, width: size)) { holes += 1 }
            }
        }
        return Seam(
            holes: holes, enclosed: enclosedBackground(lod.pixels, size: size),
            interior: interior, levels: wallLevels(renderer))
    }

    /// The number of background pixels that are gaps in what is drawn.
    ///
    /// Those are the background pixels within `reach` of the wall with something drawn above them
    /// and below them in their column, as the sky above the horizon and the ground below the block
    /// are not. (A sheet of 4 million cells has the odd empty pixel of its own, far from any wall.)
    private static func enclosedBackground(_ pixels: [UInt8], size: Int, reach: Int = 40) -> Int {
        let wall = (0..<(size * size)).map {
            Scene.isRed(Scene.rgb(pixels, $0 % size, $0 / size, width: size))
        }
        let near = HeightfieldScene.dilate(wall, width: size, height: size, radius: reach)
        var enclosed = 0
        for x in 0..<size {
            var seen = false
            var gap: [Int] = []
            for y in 0..<size {
                if Scene.isBackground(Scene.rgb(pixels, x, y, width: size)) {
                    if seen { gap.append(y) }
                } else {
                    if seen { enclosed += gap.filter { near[$0 * size + x] }.count }
                    seen = true
                    gap = []
                }
            }
        }
        return enclosed
    }

    /// The skirted 2000 x 2000 terrain, open underneath, 100 below its lowest point.
    private static func openBlock() throws -> Heightfield {
        let field = try HeightfieldScene.terrainField(width: 2000, height: 2000)
        field.skirt = HeightfieldSkirt(baseHeight: -100, drawsBase: false, color: Scene.red)
        return field
    }

    @Test(
        "2000 x 2000 cells, a wall at three or more levels of detail: no gap against the sheet",
        arguments: [Float(900), 1600, 2600])
    func noGapBetweenSheetAndWall(distance: Float) throws {
        let field = try Self.openBlock()
        let result = try Self.seamHoles(field: field, camera: Self.seamCamera(distance: distance))
        print(
            "SKIRT SEAM distance \(distance): \(result.interior) interior pixels, \(result.holes) "
                + "holes, \(result.enclosed) enclosed, wall levels \(result.levels.sorted())")
        #expect(result.levels.count >= 2, "the wall uses only levels \(result.levels.sorted())")
        #expect(result.interior > 4_000, "the reference covers \(result.interior) interior pixels")
        #expect(result.holes == 0, "\(result.holes) background pixels inside the block")
        #expect(result.enclosed == 0, "\(result.enclosed) background pixels between sheet and wall")
    }

    @Test("One view of the wall spans three levels of detail, with no gap")
    func threeLevelsInOneView() throws {
        let field = try Self.openBlock()
        var best: Seam?
        for distance in [Float(500), 700, 1000, 1400] {
            let camera = Self.seamCamera(distance: distance)
            let result = try Self.seamHoles(field: field, camera: camera)
            print(
                "SKIRT SEAM 3-level \(distance): \(result.levels.sorted()), \(result.holes) holes, "
                    + "\(result.enclosed) enclosed")
            #expect(result.holes == 0, "distance \(distance): \(result.holes) holes")
            #expect(result.enclosed == 0, "distance \(distance): \(result.enclosed) enclosed")
            if best == nil || result.levels.count > best!.levels.count { best = result }
        }
        #expect(
            (best?.levels.count ?? 0) >= 3,
            "the most levels in one view: \(best?.levels.sorted() ?? [])")
    }

    @Test("The seam view looks at the wall: without the skirt those pixels are background")
    func theSeamViewLooksAtTheWall() throws {
        let field = try Self.openBlock()
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let options = HeightfieldScene.options(
            width: 512, height: 512, camera: Self.seamCamera(distance: 1600))
        let body = Scene.body(field)
        let walled = HeightfieldScene.pixels(
            try #require(renderer.render(bodies: [body], options: options)))
        field.skirt = nil
        let bare = HeightfieldScene.pixels(
            try #require(renderer.render(bodies: [body], options: options)))
        var wallOnly = 0
        for i in 0..<(512 * 512)
        where !Scene.isBackground(Scene.rgb(walled.pixels, i % 512, i / 512, width: 512))
            && Scene.isBackground(Scene.rgb(bare.pixels, i % 512, i / 512, width: 512))
        {
            wallOnly += 1
        }
        // A gap between the wall and the sheet shows this background through the block.
        #expect(
            wallOnly > 5_000, "the wall covers only \(wallOnly) pixels the bare sheet leaves empty")
    }

    @Test("At a coarse level the wall's top is the sheet's own edge: a spike is gone, a pit kept")
    func wallTakesTheSheetsEdgeAtACoarseLevel() throws {
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let field = try Scene.block(top: 20, base: 0)
        let body = Scene.body(field)
        let camera = Scene.front
        let options = Scene.offscreenOptions(camera: camera, setup: Scene.Setup())
        // The top row of the wall over cell 48 as drawn at a forced `level`; at level 3 the
        // vertices are 8 cells apart and cell 48 is one of them.
        func wallTop(level: Int) throws -> Int {
            renderer.heightfieldForcedLevel = level
            let pixels = HeightfieldScene.pixels(
                try #require(renderer.render(bodies: [body], options: options))
            ).pixels
            let column = Scene.project(SIMD3(48.5, 0.5, 20), camera: camera).x
            return try #require(Self.redRows(pixels, column: column)).lowerBound
        }
        func row(_ z: Float) -> Int { Scene.project(SIMD3(48.5, 0.5, z), camera: camera).y }
        let band = HeightfieldRegion(x: 47, y: 0, width: 3, height: 1)

        // Three cells raised to 40: the wall shows them at level 0. At level 3 the sheet's edge
        // vertex over cell 48 is the minimum over its window, 20, and so is the wall's top.
        field.replace(region: band, heights: [40, 40, 40])
        #expect(abs(try wallTop(level: 0) - row(40)) <= 2, "level 0 should show the spike")
        let coarseSpike = try wallTop(level: 3)
        #expect(abs(coarseSpike - row(20)) <= 2, "level 3: wall top row \(coarseSpike)")

        // The same three cells lowered to 5: a pit keeps its depth at every level, and so does the
        // wall (a wall that read the base level, or a stale height, would not).
        field.replace(region: band, heights: [5, 5, 5])
        #expect(abs(try wallTop(level: 0) - row(5)) <= 2, "level 0 should show the pit")
        let coarsePit = try wallTop(level: 3)
        #expect(abs(coarsePit - row(5)) <= 2, "level 3: wall top row \(coarsePit)")
        renderer.heightfieldForcedLevel = nil
    }

    // MARK: Edits

    /// The rows of the front view's centre column that are red, from the top down.
    private static func redRows(_ pixels: [UInt8], column: Int = Scene.size / 2) -> ClosedRange<
        Int
    >? {
        let rows = (0..<Scene.size).filter { Scene.isRed(Scene.rgb(pixels, column, $0)) }
        guard let first = rows.first, let last = rows.last else { return nil }
        // One unbroken run, or the wall is not one.
        return rows.count == last - first + 1 ? first...last : nil
    }

    @Test("Lowering and raising the edge cells with replace moves the wall; generation stays")
    func replaceMovesTheWall() throws {
        // Each wall seen square on, with the 16 rows or columns at its edge replaced: a coarse level
        // of detail draws the minimum over its window, as the sheet does, so a single raised edge
        // row would show only at level 0.
        let cases: [(name: String, camera: CameraState, region: HeightfieldRegion)] = [
            ("-Y", Scene.front, HeightfieldRegion(x: 0, y: 0, width: 100, height: 16)),
            ("+X", Scene.right, HeightfieldRegion(x: 84, y: 0, width: 16, height: 100)),
            (
                "+Y", Scene.camera(yaw: .pi, tilt: .pi / 2),
                HeightfieldRegion(x: 0, y: 84, width: 100, height: 16)
            ),
            (
                "-X", Scene.camera(yaw: -.pi / 2, tilt: .pi / 2),
                HeightfieldRegion(x: 0, y: 0, width: 16, height: 100)
            ),
        ]
        for (name, camera, region) in cases {
            let field = try Scene.block(top: 20, base: 0)
            let body = Scene.body(field)
            let generation = body.generation
            for session in try Scene.sessions([body], camera: camera) {
                func rows(at height: Float) throws -> ClosedRange<Int> {
                    field.replace(
                        region: region,
                        heights: [Float](repeating: height, count: region.width * region.height))
                    #expect(body.generation == generation, "\(name) \(session.name): generation")
                    return try #require(
                        Self.redRows(try session.render()), "\(name) \(session.name): no wall")
                }
                // The wall runs from the base (z = 0) to the edge cells' height; one pixel a unit,
                // z = 10 on row 80.
                func row(_ z: Int) -> Int { 80 - (z - 10) }
                let start = try rows(at: 20)
                #expect(abs(start.lowerBound - row(20)) <= 2, "\(name) \(session.name): \(start)")
                #expect(abs(start.upperBound - row(0)) <= 2, "\(name) \(session.name): \(start)")
                let lowered = try rows(at: 8)
                #expect(
                    abs(lowered.lowerBound - row(8)) <= 2, "\(name) \(session.name): \(lowered)")
                #expect(
                    abs(lowered.upperBound - row(0)) <= 2, "\(name) \(session.name): \(lowered)")
                let raised = try rows(at: 35)
                #expect(abs(raised.lowerBound - row(35)) <= 2, "\(name) \(session.name): \(raised)")
                #expect(abs(raised.upperBound - row(0)) <= 2, "\(name) \(session.name): \(raised)")
            }
        }
    }

    @Test("An edit to a cell that is not on an edge leaves the wall where it was")
    func interiorEditLeavesTheWall() throws {
        let field = try Scene.block(top: 20, base: 0)
        let body = Scene.body(field)
        for session in try Scene.sessions([body], camera: Scene.front) {
            let before = try #require(Self.redRows(try session.render()))
            field.replace(
                region: HeightfieldRegion(x: 40, y: 40, width: 20, height: 20),
                heights: [Float](repeating: 30, count: 400))
            let after = try #require(Self.redRows(try session.render()))
            #expect(before == after, "\(session.name): \(before) then \(after)")
            field.replace(
                region: HeightfieldRegion(x: 40, y: 40, width: 20, height: 20),
                heights: [Float](repeating: 20, count: 400))
        }
    }

    @Test("Changing the base height moves the walls and the base, and the bounds with it")
    func baseHeightMovesTheWalls() throws {
        let field = try Scene.block(top: 20, base: 0)
        let body = Scene.body(field)
        let generation = body.generation
        for session in try Scene.sessions([body], camera: Scene.front) {
            field.skirt = HeightfieldSkirt(baseHeight: 0, color: Scene.red)
            let start = try #require(Self.redRows(try session.render()))
            field.skirt = HeightfieldSkirt(baseHeight: -30, color: Scene.red)
            let deeper = try #require(Self.redRows(try session.render()))
            #expect(
                deeper.upperBound - start.upperBound >= 25,
                "\(session.name): \(start) then \(deeper)")
            #expect(deeper.lowerBound == start.lowerBound, "\(session.name)")
            #expect(body.generation == generation)
            #expect(body.boundingBox?.min.z == -30)
        }
        field.skirt = HeightfieldSkirt(baseHeight: 0, color: Scene.red)
    }
}
