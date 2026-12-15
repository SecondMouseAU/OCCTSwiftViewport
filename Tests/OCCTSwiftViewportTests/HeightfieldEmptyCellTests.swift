// HeightfieldEmptyCellTests.swift
// OCCTSwiftViewport Tests
//
// Cells with no surface (#298), the CPU side: the height range and bounds, the sheet and skirt rays
// against a brute-force test of the drawn triangles, the triangles and walls of a holed tile, and
// that the holed tiles a renderer keeps after a run of edits are the ones it would build from scratch.

import Metal
import Testing
import simd

@testable import OCCTSwiftViewport

/// Fields with empty cells, and the drawn surface they stand for.
@MainActor
enum HoleScene {

    /// Row-major heights: `value(x, y)` where `present(x, y)`, else empty.
    static func heights(
        _ width: Int, _ height: Int, present: (Int, Int) -> Bool,
        value: (Int, Int) -> Float
    ) -> [Float] {
        var heights = [Float](repeating: Heightfield.emptyHeight, count: width * height)
        for y in 0..<height {
            for x in 0..<width where present(x, y) { heights[y * width + x] = value(x, y) }
        }
        return heights
    }

    static func hills(_ x: Int, _ y: Int) -> Float {
        30 + 8 * sin(Float(x) * 0.13) * cos(Float(y) * 0.11) + 3 * sin(Float(x + 2 * y) * 0.05)
    }

    /// Scattered empty blocks of one to six cells, from a fixed seed, over about a tenth of it.
    static func scattered(_ width: Int, _ height: Int, seed: UInt32 = 7) -> [Bool] {
        var present = [Bool](repeating: true, count: width * height)
        var state = seed
        func next(_ n: Int) -> Int {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Int(state >> 8) % n
        }
        for _ in 0..<(width * height / 120) {
            let x = next(width)
            let y = next(height)
            let w = 1 + next(6)
            let h = 1 + next(6)
            for yy in y..<min(y + h, height) {
                for xx in x..<min(x + w, width) { present[yy * width + xx] = false }
            }
        }
        return present
    }

    static func quadIsDrawn(_ field: Heightfield, _ x: Int, _ y: Int) -> Bool {
        guard x >= 0, y >= 0, x < field.width - 1, y < field.height - 1 else { return false }
        for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
            guard let cell = field.sample(x: x + dx, y: y + dy), cell.height.isFinite else {
                return false
            }
        }
        return true
    }

    /// The nearest hit of a ray on the drawn surface as triangles: the sheet's quads, and with a
    /// skirt the walls on every edge with one drawn quad beside it and the base under each quad.
    static func bruteForce(_ field: Heightfield, ray: Ray, skirt: HeightfieldSkirt?) -> Float? {
        func corner(_ x: Int, _ y: Int, _ z: Float? = nil) -> SIMD3<Float> {
            SIMD3(
                field.origin.x + (Float(x) + 0.5) * field.cellSize.x,
                field.origin.y + (Float(y) + 0.5) * field.cellSize.y,
                z ?? field.sample(x: x, y: y)!.height)
        }
        var best: Float?
        func test(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) {
            if let t = ray.intersectsTriangle(v0: a, v1: b, v2: c), t >= 0, t < (best ?? .infinity)
            {
                best = t
            }
        }
        for y in 0..<field.height - 1 {
            for x in 0..<field.width - 1 where quadIsDrawn(field, x, y) {
                test(corner(x, y), corner(x + 1, y), corner(x + 1, y + 1))
                test(corner(x, y), corner(x + 1, y + 1), corner(x, y + 1))
                if let skirt, skirt.drawsBase {
                    let z = skirt.baseHeight
                    test(corner(x, y, z), corner(x + 1, y + 1, z), corner(x + 1, y, z))
                    test(corner(x, y, z), corner(x, y + 1, z), corner(x + 1, y + 1, z))
                }
            }
        }
        guard let skirt else { return best }
        func wall(_ a: (Int, Int), _ b: (Int, Int)) {
            let top0 = corner(a.0, a.1)
            let top1 = corner(b.0, b.1)
            let bottom0 = corner(a.0, a.1, min(skirt.baseHeight, top0.z))
            let bottom1 = corner(b.0, b.1, min(skirt.baseHeight, top1.z))
            test(top0, bottom0, bottom1)
            test(top0, bottom1, top1)
        }
        for y in 0..<field.height {
            for x in 0..<field.width - 1
            where quadIsDrawn(field, x, y - 1) != quadIsDrawn(field, x, y) {
                wall((x, y), (x + 1, y))
            }
        }
        for x in 0..<field.width {
            for y in 0..<field.height - 1
            where quadIsDrawn(field, x - 1, y) != quadIsDrawn(field, x, y) {
                wall((x, y), (x, y + 1))
            }
        }
        return best
    }
}

@MainActor
@Suite("Heightfield empty cells: range, bounds and rays (#298)")
struct HeightfieldEmptyCellTests {

    @Test(
        "Empty cells stay out of the height range and bounds, whatever non-finite value they hold",
        arguments: [Heightfield.emptyHeight, .infinity, -.infinity, .signalingNaN])
    func rangeIgnoresEmptyCells(empty: Float) throws {
        var heights = [Float](repeating: 10, count: 100)
        heights[3] = empty
        heights[44] = 25
        let field = try Heightfield(width: 10, height: 10, heights: heights)
        #expect(field.heightRange == 10...25)
        #expect(field.localBounds.min.z == 10 && field.localBounds.max.z == 25)

        let bounds = field.boundsVersion
        field.replace(
            region: HeightfieldRegion(x: 4, y: 4, width: 1, height: 1), heights: [empty])
        // A running range: it keeps the emptied cell's height until recomputed.
        #expect(field.heightRange == 10...25)
        #expect(field.boundsVersion == bounds)
        field.recomputeHeightRange()
        #expect(field.heightRange == 10...10)
        #expect(field.boundsVersion != bounds)
        #expect(field.sample(x: 4, y: 4)?.height.isFinite == false)

        // Filling a cell with a height below the range widens it as usual.
        field.replace(region: HeightfieldRegion(x: 4, y: 4, width: 1, height: 1), heights: [-5])
        #expect(field.heightRange == -5...10)
    }

    @Test("A field with no surface has no body bounds, and takes them back with its first cell")
    func allEmpty() throws {
        let field = try Heightfield(width: 8, height: 8, initialHeight: Heightfield.emptyHeight)
        let body = HeightfieldScene.body(field)
        #expect(field.heightRange == 0...0)
        #expect(body.boundingBox == nil)
        #expect(field.raycast(origin: SIMD3(4, 4, 10), direction: SIMD3(0, 0, -1)) == nil)
        let key = body.boundsKey

        field.replace(region: HeightfieldRegion(x: 0, y: 0, width: 1, height: 1), heights: [0])
        #expect(body.boundsKey != key, "a first cell at 0 changes the bounds")
        #expect(field.heightRange == 0...0)
        #expect(body.boundingBox != nil)

        let again = body.boundsKey
        field.replace(
            region: HeightfieldRegion(x: 0, y: 0, width: 1, height: 1),
            heights: [Heightfield.emptyHeight])
        #expect(body.boundsKey != again, "the last cell going changes the bounds")
        #expect(body.boundingBox == nil)
    }

    @Test("A ray passes through a hole and stops on the surface beside it")
    func rayThroughAHole() throws {
        let field = try Heightfield(
            width: 20, height: 20,
            heights: HoleScene.heights(
                20, 20, present: { x, y in !(8..<12).contains(x) || !(8..<12).contains(y) },
                value: { _, _ in 5 }))
        let down = SIMD3<Float>(0, 0, -1)
        #expect(field.raycast(origin: SIMD3(10, 10, 20), direction: down) == nil)
        // The quads round the hole go: cell 7 is the last with a surface, cell 12 the next.
        #expect(field.raycast(origin: SIMD3(7.6, 10, 20), direction: down) == nil)
        #expect(field.raycast(origin: SIMD3(7.4, 10, 20), direction: down)?.cell == SIMD2(7, 10))
        #expect(field.raycast(origin: SIMD3(12.6, 10, 20), direction: down)?.cell == SIMD2(12, 10))

        // With a skirt the hole has walls, and the base is under the surface only.
        field.skirt = HeightfieldSkirt(baseHeight: 0)
        #expect(field.raycastWithSkirt(origin: SIMD3(10, 10, 20), direction: down) == nil)
        #expect(
            field.raycastWithSkirt(origin: SIMD3(10, 10, -20), direction: SIMD3(0, 0, 1)) == nil)
        let under = field.raycastWithSkirt(origin: SIMD3(3, 3, -20), direction: SIMD3(0, 0, 1))
        #expect(under?.part == .base)
        // Down into the hole at a slant: the far wall, facing back into the hole.
        let wall = try #require(
            field.raycastWithSkirt(
                origin: SIMD3(10, 10, 6), direction: simd_normalize(SIMD3(1, 0, -1))))
        #expect(wall.part == .wall)
        #expect(wall.cell == SIMD2(12, 10))
    }

    @Test("The sheet and skirt rays agree with a test of every drawn triangle")
    func raysAgreeWithBruteForce() throws {
        let present = HoleScene.scattered(48, 40)
        let field = try Heightfield(
            width: 48, height: 40, origin: SIMD2(-3, 5), cellSize: SIMD2(1.5, 0.75),
            heights: HoleScene.heights(
                48, 40, present: { present[$1 * 48 + $0] }, value: HoleScene.hills))
        var state: UInt32 = 99
        func unit() -> Float {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Float(state >> 8) / Float(1 << 24)
        }
        for skirt in [nil, HeightfieldSkirt(baseHeight: 10), HeightfieldSkirt(baseHeight: 33)] {
            field.skirt = skirt
            var hits = 0
            for n in 0..<600 {
                let origin = SIMD3<Float>(
                    -40 + 150 * unit(), -30 + 110 * unit(), -20 + 100 * unit())
                let target = SIMD3<Float>(-3 + 72 * unit(), 5 + 30 * unit(), 8 + 34 * unit())
                let ray = Ray(origin: origin, direction: simd_normalize(target - origin))
                let expected = HoleScene.bruteForce(field, ray: ray, skirt: skirt)
                let found = field.raycastWithSkirt(origin: ray.origin, direction: ray.direction)
                if let expected {
                    hits += 1
                    let distance = try #require(
                        found?.distance, "ray \(n) missed a hit at \(expected)")
                    #expect(abs(distance - expected) < 1e-2, "ray \(n)")
                    let cell = try #require(found?.cell)
                    #expect(field.sample(x: cell.x, y: cell.y)?.height.isFinite == true, "ray \(n)")
                } else {
                    #expect(found == nil, "ray \(n) hit \(String(describing: found))")
                }
            }
            #expect(hits > 100 && hits < 600, "\(hits) hits: the rays test both outcomes")
        }
    }

    @Test("A pick of a cell emptied since the frame was drawn is a miss")
    func emptiedCellIsNotPicked() throws {
        let field = try Heightfield(width: 10, height: 10, initialHeight: 1)
        let value = PickEncoding.encode(objectIndex: 0, primitiveIndex: 33, kind: .face)
        func decode() -> PickResult? {
            PickResult(
                pickValue: value, indexMap: [0: "field"], layerMap: [:],
                heightfields: ["field": field])
        }
        #expect(decode()?.heightfield?.cell == SIMD2(3, 3))
        field.replace(
            region: HeightfieldRegion(x: 3, y: 3, width: 1, height: 1),
            heights: [Heightfield.emptyHeight])
        #expect(decode() == nil)
    }
}

@MainActor
@Suite("Heightfield empty cells: tile geometry (#298)")
struct HeightfieldHoleGeometryTests {

    private func geometry(_ heights: [Float], width: Int, height: Int)
        -> HeightfieldHoleGeometry
    {
        heights.withUnsafeBufferPointer {
            HeightfieldLayout.holeGeometry(
                px: 0, py: 0, width: width, height: height, rightIsHoley: false,
                topIsHoley: false, heights: $0)
        }
    }

    @Test("One empty cell takes out its four quads and walls the opening")
    func oneEmptyCell() {
        // A field of one patch.
        let n = HeightfieldLayout.patchCells
        var heights = [Float](repeating: 0, count: (n + 1) * (n + 1))
        heights[5 * (n + 1) + 4] = Heightfield.emptyHeight
        let result = geometry(heights, width: n + 1, height: n + 1)
        #expect(result.indices.count == (n * n - 4) * 6)
        #expect(result.quads[4] == UInt16((1 << n) - 1) & ~(0b11 << 3))
        // Two one-cell edges on each side of the 2 x 2 opening, and the patch's along each edge of
        // the field.
        #expect(result.walls.map(\.count) == [Int](repeating: n + 2, count: 4))
        // The opening's -X side faces +X, into the hole.
        #expect(result.walls[1].contains(UInt32(3 | 4 << 8)))
        #expect(result.walls[0].contains(UInt32(5 | 4 << 8)))
        #expect(result.walls[3].contains(UInt32(3 | 4 << 8)))
        #expect(result.walls[2].contains(UInt32(4 | 6 << 8)))
    }

    @Test("A holed patch's far border is left to a holed neighbour")
    func borderOwnership() {
        let n = HeightfieldLayout.patchCells
        let width = 2 * n + 2
        var heights = [Float](repeating: 0, count: width * (n + 1))
        heights[2 * width + 3] = Heightfield.emptyHeight
        // Empty from column n + 1 on: the surface ends on the border of the first patch.
        for y in 0...n {
            for x in (n + 1)..<width { heights[y * width + x] = Heightfield.emptyHeight }
        }
        heights.withUnsafeBufferPointer { h in
            func facingPlusX(_ rightIsHoley: Bool) -> Int {
                HeightfieldLayout.holeGeometry(
                    px: 0, py: 0, width: width, height: n + 1, rightIsHoley: rightIsHoley,
                    topIsHoley: false, heights: h
                ).walls[1].filter { $0 & 0xFF == UInt32(n) }.count
            }
            #expect(facingPlusX(false) == n, "the first patch's own")
            #expect(facingPlusX(true) == 0, "left to the patch to the right")
            let right = HeightfieldLayout.holeGeometry(
                px: 1, py: 0, width: width, height: n + 1, rightIsHoley: false, topIsHoley: false,
                heights: h)
            #expect(right.indices.isEmpty)
            #expect(right.walls[1].filter { $0 & 0xFF == 0 }.count == n)
        }
    }

    @Test("Patches and whole tiles agree on the level of every edge and corner they share")
    func sharedSeamLevels() {
        var state: UInt32 = 11
        func next(_ n: Int) -> Int {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Int(state >> 8) % n
        }
        let width = 6 * HeightfieldLayout.tileCells + 1
        let perTile = HeightfieldLayout.patchesPerTile
        for trial in 0..<40 {
            // A few empty cells, so tiles are holed and whole, and tiles of mixed levels.
            var heights = [Float](repeating: 0, count: width * width)
            for _ in 0..<(4 + trial % 30) {
                heights[next(width) * width + next(width)] = Heightfield.emptyHeight
            }
            var holes = HeightfieldHoles(width: width, height: width)
            heights.withUnsafeBufferPointer {
                holes.update(regions: nil, width: width, height: width, heights: $0)
            }
            var levels = (0..<holes.cols * holes.rows).map { _ in
                UInt8(trial % 2 == 0 ? next(7) : min(6, next(2) + trial % 6))
            }
            holes.limit(&levels)
            let patches = HeightfieldPatchLevels(holes: holes, tileLevels: levels)
            func tile(_ px: Int, _ py: Int) -> Int { py / perTile * holes.cols + px / perTile }
            // What a whole tile gives the grid point or edge it shares with these tiles.
            func wholeLevel(_ tiles: [Int]) -> Int? {
                tiles.allSatisfy { holes.isHoleyTile[$0] }
                    ? nil : tiles.map { Int(levels[$0]) }.max()
            }
            var wrong = 0
            for py in 0..<holes.patchRows {
                for px in 0..<holes.patchCols where holes.isHoleyTile[tile(px, py)] {
                    let own = tile(px, py)
                    let packed = patches.packed(px, py)
                    let short = patches.packed(
                        px, py,
                        tileIsCoarsest: patches.isCoarsest(tx: px / perTile, ty: py / perTile))
                    if short != packed { wrong += 1 }
                    // Edges: with the patch beside, or the whole tile beside.
                    for (dx, dy) in [(1, 0), (0, 1)]
                    where px + dx < holes.patchCols && py + dy < holes.patchRows {
                        let there = tile(px + dx, py + dy)
                        let mine = patches.edge(px, py, dx, dy)
                        if holes.isHoleyTile[there] {
                            if mine != patches.edge(px + dx, py + dy, -dx, -dy) { wrong += 1 }
                        } else if mine != wholeLevel([own, there]) {
                            wrong += 1
                        }
                    }
                    // Corners: the point at this patch's high corner, from every patch there.
                    guard px + 1 < holes.patchCols, py + 1 < holes.patchRows else { continue }
                    let around = [(px, py), (px + 1, py), (px, py + 1), (px + 1, py + 1)]
                    let mine = patches.corner(px, py, 1, 1)
                    for (x, y) in around where holes.isHoleyTile[tile(x, y)] {
                        let dx = x == px ? 1 : -1
                        let dy = y == py ? 1 : -1
                        if patches.corner(x, y, dx, dy) != mine { wrong += 1 }
                    }
                    let tiles = Set(around.map { tile($0.0, $0.1) })
                    if tiles.count > 1, let whole = wholeLevel(Array(tiles)), mine != whole {
                        wrong += 1
                    }
                }
            }
            #expect(wrong == 0, "trial \(trial)")
        }
    }

    @Test(
        "The base fan covers a tile or patch, is wound as the sheet and meets every border cell",
        arguments: [HeightfieldLayout.tileCells, HeightfieldLayout.patchCells])
    func baseFan(cells: Int) {
        let indices = HeightfieldLayout.baseFanIndices(cells: cells)
        #expect(indices.count == 4 * cells * 3)
        func point(_ i: UInt16) -> SIMD2<Int> {
            SIMD2(Int(i) % (cells + 1), Int(i) / (cells + 1))
        }
        var area = 0
        var border = Set<UInt16>()
        for t in stride(from: 0, to: indices.count, by: 3) {
            let (a, b, c) = (point(indices[t]), point(indices[t + 1]), point(indices[t + 2]))
            let cross = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
            #expect(cross > 0, "counter-clockwise seen from above, as the sheet")
            area += cross
            border.insert(indices[t + 1])
        }
        #expect(area == 2 * cells * cells)
        #expect(border.count == 4 * cells)
        #expect(border.allSatisfy { point($0).x % cells == 0 || point($0).y % cells == 0 })
    }

    @Test("Only patches with both surface and empty cells count towards the cap")
    func emptyRegionsDoNotCount() {
        // 40 x 40 patches: the left half with surface, the right half empty.
        let width = 321
        var heights = [Float](repeating: 0, count: width * width)
        for y in 0..<width {
            for x in 164..<width { heights[y * width + x] = Heightfield.emptyHeight }
        }
        var holes = HeightfieldHoles(width: width, height: width, maxPatches: 100)
        heights.withUnsafeBufferPointer {
            holes.update(regions: nil, width: width, height: width, heights: $0)
        }
        #expect(holes.isHoleyPatch.count { $0 } == 40 * 20, "the right half")
        #expect(holes.mixedPatches == 40, "the column the edge of the surface runs through")
        #expect(!holes.drawsTiles)
    }

    @Test(
        "After any run of edits the holed patches, or past the cap tiles, are those built from scratch",
        arguments: [HeightfieldLayout.maxHolePatches, 60])
    func incrementalMatchesFull(maxPatches: Int) throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let width = 200
        let height = 150
        let field = try Heightfield(width: width, height: height)
        var kept = HeightfieldHoles(width: width, height: height, maxPatches: maxPatches)
        var modes: Set<Bool> = []
        var seen = field.version
        var state: UInt32 = 5
        func next(_ n: Int) -> Int {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Int(state >> 8) % n
        }
        var holed = false
        for step in 0..<150 {
            // Edits of a cell to a tile and a half, opening or closing, often on tile borders.
            let w = 1 + next(step % 3 == 0 ? 90 : 4)
            let h = 1 + next(step % 3 == 0 ? 90 : 4)
            let x = step % 2 == 0 ? 63 + next(3) - w / 2 : next(width)
            let y = step % 5 == 0 ? 63 + next(3) - h / 2 : next(height)
            let region = HeightfieldRegion(x: max(x, 0), y: max(y, 0), width: w, height: h)
            let value: Float = next(2) == 0 ? Heightfield.emptyHeight : Float(next(10))
            field.replace(
                region: region, heights: [Float](repeating: value, count: region.cellCount))
            // Some renderers see every edit, some several at once.
            if step % 4 == 3 { continue }
            let pending = field.changes(since: seen)
            seen = pending.version
            guard pending.emptyCount > 0 else {
                kept = HeightfieldHoles(width: width, height: height, maxPatches: maxPatches)
                continue
            }
            var full = HeightfieldHoles(width: width, height: height, maxPatches: maxPatches)
            field.withMirrors { heights, _ in
                kept.update(
                    regions: pending.presenceRegions, width: width, height: height, heights: heights)
                full.update(regions: nil, width: width, height: height, heights: heights)
            }
            kept.makeBuffers(device: device)
            full.makeBuffers(device: device)
            holed = holed || full.isHoleyPatch.contains(true)
            #expect(kept.isHoleyPatch == full.isHoleyPatch, "step \(step)")
            #expect(kept.isHoleyTile == full.isHoleyTile, "step \(step)")
            #expect(kept.mixedPatches == full.mixedPatches, "step \(step)")
            modes.insert(kept.drawsTiles)
            // Between the cap and three quarters of it, a state keeps the way it last drew.
            if kept.drawsTiles != full.drawsTiles {
                #expect(
                    kept.drawsTiles && full.mixedPatches > maxPatches / 4 * 3, "step \(step)")
                continue
            }
            #expect(
                kept.pieces.mapValues(\.geometry) == full.pieces.mapValues(\.geometry),
                "step \(step)")
        }
        #expect(holed, "the edits made holes")
        #expect(
            modes == (maxPatches == HeightfieldLayout.maxHolePatches ? [false] : [false, true]))
    }
}
