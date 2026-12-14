// HeightfieldEmptyCellRenderingTests.swift
// OCCTSwiftViewport Tests
//
// Cells with no surface (#298), on the GPU. The oracle is the CPU ray through each pixel: what the
// renderer draws and picks must be what `raycastWithSkirt` hits. A field with a rectangle of present
// cells must also draw and pick as a field of that size does.

import CoreGraphics
import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
enum HoleRender {

    nonisolated static let size = 384
    /// Pixels two renders of one scene may differ in: at one sample, a few pixels between two cells
    /// shade from either from one run to the next, with empty cells or without.
    static let noise = 10

    static func holedField(
        width: Int = 150, height: Int = 140, skirt: HeightfieldSkirt? = nil,
        precision: HeightfieldPrecision = .float32
    ) throws -> Heightfield {
        let present = HoleScene.scattered(width, height)
        let field = try Heightfield(
            width: width, height: height,
            heights: HoleScene.heights(
                width, height, present: { present[$1 * width + $0] }, value: HoleScene.hills),
            precision: precision)
        field.skirt = skirt
        return field
    }

    /// Cells in blocks of three colours, so that an unlit frame shows which cell each pixel is.
    static func colour(_ field: Heightfield) {
        field.ramp = [
            SIMD4(1, 1, 1, 1), SIMD4(0.9, 0.2, 0.1, 1), SIMD4(0.1, 0.8, 0.2, 1),
            SIMD4(0.2, 0.2, 0.9, 1),
        ]
        let all = HeightfieldRegion(x: 0, y: 0, width: field.width, height: field.height)
        var heights: [Float] = []
        var attributes: [UInt8] = []
        field.withMirrors { mirror, _ in heights = Array(mirror) }
        for y in 0..<field.height {
            for x in 0..<field.width { attributes.append(UInt8((x / 3 + y / 3 * 2) % 3 + 1)) }
        }
        field.replace(region: all, heights: heights, attributes: attributes)
    }

    static func camera(
        _ field: Heightfield, tilt: Float, yaw: Float = 0, perspective: Bool = false,
        scale: Float = 190
    ) -> CameraState {
        CameraState(
            rotation: simd_quatf(angle: yaw, axis: SIMD3(0, 0, 1))
                * simd_quatf(angle: tilt, axis: SIMD3(1, 0, 0)),
            distance: perspective ? 330 : 600,
            pivot: SIMD3(Float(field.width) / 2, Float(field.height) / 2, 25),
            orthographicScale: scale, isOrthographic: !perspective)
    }

    nonisolated static func ray(
        pixel x: Int, _ y: Int, camera: CameraState, size: Int = size
    ) -> Ray {
        let s = Float(size)
        return Ray.fromCamera(
            ndc: SIMD2((Float(x) + 0.5) / s * 2 - 1, 1 - (Float(y) + 0.5) / s * 2),
            cameraState: camera, aspectRatio: 1)
    }

    typealias Hit = (distance: Float, cell: SIMD2<Int>, part: HeightfieldPart)

    /// The ray through every pixel, cast on all cores: a ray holds its field's lock, so each
    /// worker has a copy of the field.
    static func cpu(_ field: Heightfield, camera: CameraState, size: Int = size) -> [Hit?] {
        let heights = field.withMirrors { heights, _ in Array(heights) }
        let copies = (0..<ProcessInfo.processInfo.activeProcessorCount).compactMap { _ in
            try? Heightfield(
                width: field.width, height: field.height, origin: field.origin,
                cellSize: field.cellSize, heights: heights, skirt: field.skirt)
        }
        nonisolated(unsafe) let hits = UnsafeMutableBufferPointer<Hit?>.allocate(
            capacity: size * size)
        hits.initialize(repeating: nil)
        defer { hits.deallocate() }
        DispatchQueue.concurrentPerform(iterations: copies.count) { worker in
            for y in stride(from: worker, to: size, by: copies.count) {
                for x in 0..<size {
                    let ray = ray(pixel: x, y, camera: camera, size: size)
                    hits[y * size + x] = copies[worker].raycastWithSkirt(
                        origin: ray.origin, direction: ray.direction)
                }
            }
        }
        return Array(hits)
    }

    /// Whether `same` holds between pixel `(x, y)` and each of its eight neighbours.
    static func settled(_ x: Int, _ y: Int, size: Int = size, same: (Int) -> Bool) -> Bool {
        guard x > 0, y > 0, x < size - 1, y < size - 1 else { return false }
        for dy in -1...1 {
            for dx in -1...1 where !same((y + dy) * size + x + dx) { return false }
        }
        return true
    }

    struct Mismatches {
        var drawn = 0
        var picked = 0
        var cell = 0
        var part = 0
        var compared = 0
        var holes = 0
    }

    /// Renders and picks `field` and compares every settled pixel with the CPU ray.
    static func compare(
        _ field: Heightfield, camera: CameraState, renderer: OffscreenRenderer,
        forcedLevel: Int? = nil, displayMode: DisplayMode = .shaded, rays: [Hit?]? = nil
    ) throws -> Mismatches {
        renderer.heightfieldForcedLevel = forcedLevel
        let body = HeightfieldScene.body(field)
        var options = HeightfieldScene.options(
            width: size, height: size, camera: camera, displayMode: displayMode)
        options.pickRadius = 0
        let frame = HeightfieldScene.pixels(
            try #require(renderer.render(bodies: [body], options: options))
        ).pixels
        let map = try #require(renderer.renderPickMap(bodies: [body], options: options))
        let hits = rays ?? cpu(field, camera: camera)
        var result = Mismatches()
        for y in 0..<size {
            for x in 0..<size {
                let i = y * size + x
                let hit = hits[i]
                guard settled(x, y, same: { (hits[$0] == nil) == (hit == nil) }) else { continue }
                result.compared += 1
                if hit == nil { result.holes += 1 }
                let drawn = !SkirtScene.isBackground(SkirtScene.rgb(frame, x, y, width: size))
                if drawn != (hit != nil) { result.drawn += 1 }
                let pick = map.pick(at: SIMD2(x, y))
                if (pick != nil) != (hit != nil) { result.picked += 1 }
                guard let hit, let picked = pick?.heightfield else { continue }
                guard
                    settled(
                        x, y,
                        same: { hits[$0].map { $0.part == hit.part && $0.cell == hit.cell } == true }
                    )
                else { continue }
                if picked.part != hit.part { result.part += 1 }
                if picked.cell != hit.cell { result.cell += 1 }
            }
        }
        return result
    }
}

@MainActor
@Suite("Heightfield empty cells: rendering and picking (#298)")
struct HeightfieldEmptyCellRenderingTests {

    struct View: CustomTestStringConvertible, Sendable {
        var name: String
        var tilt: Float
        var yaw: Float = 0
        var perspective = false
        var testDescription: String { name }
    }

    nonisolated static let views = [
        View(name: "top", tilt: 0),
        View(name: "tilted", tilt: 0.9, yaw: 0.4),
        View(name: "perspective", tilt: 0.8, yaw: -0.7, perspective: true),
        View(name: "grazing", tilt: 1.35, yaw: 2.3, perspective: true),
        View(name: "from below", tilt: 2.5, yaw: 0.2),
    ]

    @Test("What is drawn and picked is what a ray hits", arguments: views, [false, true])
    func matchesTheRay(view: View, skirted: Bool) throws {
        let renderer = try #require(OffscreenRenderer())
        let field = try HoleRender.holedField(
            skirt: skirted ? HeightfieldSkirt(baseHeight: 5) : nil)
        let camera = HoleRender.camera(
            field, tilt: view.tilt, yaw: view.yaw, perspective: view.perspective)
        let rays = HoleRender.cpu(field, camera: camera)
        // At level 0 the drawn surface is the ray's. A coarser level lowers it, which moves an
        // outline by a pixel here and there and can leave one open on a seam.
        for (level, allowed) in [(0, 2), (nil, 8)] as [(Int?, Int)] {
            let result = try HoleRender.compare(
                field, camera: camera, renderer: renderer, forcedLevel: level, rays: rays)
            #expect(result.compared > 50_000 && result.holes > 1_000, "\(result)")
            // A crack or a stray pixel on an edge would show here.
            #expect(result.drawn <= allowed, "level \(level as Int?): \(result)")
            #expect(result.picked <= allowed, "level \(level as Int?): \(result)")
            #expect(result.part <= 4, "level \(level as Int?): \(result)")
            #expect(result.cell <= 4, "level \(level as Int?): \(result)")
        }
    }

    @Test("Half-float heights have the same holes")
    func float16() throws {
        #if arch(arm64)
            let renderer = try #require(OffscreenRenderer())
            let field = try HoleRender.holedField(
                skirt: HeightfieldSkirt(baseHeight: 5), precision: .float16)
            let camera = HoleRender.camera(field, tilt: 0.9, yaw: 0.4)
            let result = try HoleRender.compare(field, camera: camera, renderer: renderer)
            #expect(result.drawn <= 2 && result.picked <= 2, "\(result)")
        #endif
    }

    /// Rectangles of present cells in a 200 x 200 field: across tiles, on tile borders, one whole
    /// tile, along the field's own edge, and at its origin.
    nonisolated static let rectangles: [HeightfieldRegion] = [
        HeightfieldRegion(x: 0, y: 0, width: 150, height: 130),
        HeightfieldRegion(x: 0, y: 0, width: 65, height: 65),
        HeightfieldRegion(x: 30, y: 40, width: 120, height: 130),
        HeightfieldRegion(x: 64, y: 64, width: 65, height: 65),
        HeightfieldRegion(x: 0, y: 10, width: 65, height: 140),
        HeightfieldRegion(x: 63, y: 65, width: 2, height: 100),
    ]

    /// Lit frames are compared where they can match: at the field's origin, where the two number
    /// their cells alike, and in perspective, where the eye does not move with the body's bounds (an
    /// orthographic one does, and the vertices then round differently in the last bits). A rectangle
    /// elsewhere is compared unlit, which leaves what is covered and whether it is sheet or wall.
    @Test(
        "A rectangle of surface draws, picks and rays like a field of that size",
        arguments: rectangles)
    func rectangleMatchesSmallerField(rectangle: HeightfieldRegion) throws {
        let atOrigin = rectangle.x == 0 && rectangle.y == 0
        let full = 200
        let whole = try Heightfield(
            width: full, height: full,
            heights: HoleScene.heights(
                full, full,
                present: {
                    (rectangle.x..<rectangle.maxX).contains($0)
                        && (rectangle.y..<rectangle.maxY).contains($1)
                }, value: HoleScene.hills))
        let small = try Heightfield(
            width: rectangle.width, height: rectangle.height,
            origin: SIMD2(Float(rectangle.x), Float(rectangle.y)),
            heights: HoleScene.heights(
                rectangle.width, rectangle.height, present: { _, _ in true },
                value: { HoleScene.hills($0 + rectangle.x, $1 + rectangle.y) }))
        let renderer = try #require(OffscreenRenderer())
        renderer.heightfieldForcedLevel = 0
        for (tilt, yaw, cut) in [
            (Float(0), Float(0), false), (1.0, 0.6, false), (1.0, 0.6, true), (1.45, 3.6, false),
            (2.4, 1.1, false),
        ] {
            for skirt in [nil, HeightfieldSkirt(baseHeight: 5, color: SkirtScene.red)] {
                whole.skirt = skirt
                small.skirt = skirt
                let camera = HoleRender.camera(
                    whole, tilt: tilt, yaw: yaw, perspective: atOrigin, scale: 250)
                var options = HeightfieldScene.options(
                    width: HoleRender.size, height: HoleRender.size, camera: camera,
                    displayMode: atOrigin ? .shaded : .unlit)
                options.pickRadius = 0
                if cut {
                    // A section through the middle of the surface.
                    let middle = Float(rectangle.x) + Float(rectangle.width) / 2
                    options.clipPlanes = [ClipPlane(normal: SIMD3(-1, -0.3, 0), distance: middle)]
                }
                let what = "tilt \(tilt), skirt \(skirt != nil), cut \(cut)"
                var frames: [[UInt8]] = []
                var picks: [[String]] = []
                for field in [whole, small] {
                    let bodies = [HeightfieldScene.body(field)]
                    frames.append(
                        HeightfieldScene.pixels(
                            try #require(renderer.render(bodies: bodies, options: options))
                        ).pixels)
                    let map = try #require(
                        renderer.renderPickMap(bodies: bodies, options: options))
                    var found: [String] = []
                    for y in stride(from: 0, to: HoleRender.size, by: 3) {
                        for x in stride(from: 0, to: HoleRender.size, by: 3) {
                            guard let hit = map.pick(at: SIMD2(x, y))?.heightfield else {
                                found.append("-")
                                continue
                            }
                            // The smaller field's cells, in the whole field's numbering.
                            let shift = field === small ? SIMD2(rectangle.x, rectangle.y) : .zero
                            let cell = hit.cell &+ shift
                            found.append("\(cell.x),\(cell.y),\(hit.part)")
                        }
                    }
                    picks.append(found)
                }
                let difference = SkirtScene.difference(frames[0], frames[1])
                #expect(difference.differing <= HoleRender.noise, "\(what): \(difference)")
                let differingPicks = zip(picks[0], picks[1]).filter { $0 != $1 }.count
                #expect(differingPicks <= HoleRender.noise, "\(what): \(differingPicks) picks differ")

                for y in stride(from: 0, to: HoleRender.size, by: 5) {
                    for x in stride(from: 0, to: HoleRender.size, by: 5) {
                        let ray = HoleRender.ray(pixel: x, y, camera: camera)
                        let a = whole.raycastWithSkirt(
                            origin: ray.origin, direction: ray.direction)
                        let b = small.raycastWithSkirt(
                            origin: ray.origin, direction: ray.direction)
                        #expect((a == nil) == (b == nil), "\(what) ray \(x),\(y)")
                        if let a, let b {
                            #expect(abs(a.distance - b.distance) < 1e-2, "\(what) ray \(x),\(y)")
                            #expect(a.part == b.part, "\(what) ray \(x),\(y)")
                        }
                    }
                }
            }
        }
    }

    @Test("No level of detail bridges a hole or loses a narrow one, forced or chosen")
    func levelsOfDetail() throws {
        // A flat sheet, so every level covers the same pixels and any difference is a hole.
        var present = HoleScene.scattered(300, 260, seed: 3)
        for y in 0..<100 { for x in 0..<100 { present[y * 300 + x] = true } }
        let field = try Heightfield(
            width: 300, height: 260,
            heights: HoleScene.heights(
                300, 260, present: { present[$1 * 300 + $0] }, value: { _, _ in 10 }))
        field.skirt = HeightfieldSkirt(baseHeight: 0)
        let renderer = try #require(OffscreenRenderer())
        let body = HeightfieldScene.body(field)
        let camera = HoleRender.camera(field, tilt: 0.7, yaw: 0.3, scale: 360)
        let options = HeightfieldScene.options(
            width: HoleRender.size, height: HoleRender.size, camera: camera)
        func frame(_ level: Int?) throws -> [UInt8] {
            renderer.heightfieldForcedLevel = level
            return HeightfieldScene.pixels(
                try #require(renderer.render(bodies: [body], options: options))
            ).pixels
        }
        let fine = try frame(0)
        for level in [2, 6] {
            let coarse = try frame(level)
            let plan = try #require(
                renderer.heightfieldState(forBodyID: "field")?.lastPlan?.holes)
            // Held to a patch's coarsest level beside the holes.
            let patchLevel = min(level, HeightfieldLayout.maxPatchLevel)
            #expect(plan.patchRanges[patchLevel].count > 0, "patches with no empty cell coarsen")
            #expect(!plan.pieces.isEmpty, "those with one stay at level 0")
            let difference = SkirtScene.difference(fine, coarse)
            #expect(difference.differing <= HoleRender.noise, "level \(level): \(difference)")
        }
        // From far off, where the chosen level is coarse, against the ray.
        let far = CameraState(
            rotation: simd_quatf(angle: 0.5, axis: SIMD3(1, 0, 0)), distance: 2400,
            pivot: SIMD3(150, 130, 10))
        renderer.heightfieldForcedLevel = nil
        let result = try HoleRender.compare(field, camera: far, renderer: renderer)
        #expect(result.drawn <= 4 && result.picked <= 4, "\(result)")
    }

    /// Rough terrain with one empty cell in the middle of every other block of `n` cells, as a
    /// checkerboard. With patches for blocks, a level-0 patch meets a coarse one on every edge,
    /// inside tiles and across them; with tiles for blocks, a level-0 tile meets a coarse one.
    private static func checkerboard(_ n: Int) throws -> Heightfield {
        return try Heightfield(
            width: 193, height: 193,
            heights: HoleScene.heights(
                193, 193,
                present: { x, y in
                    !(x % n == n / 2 && y % n == n / 2 && (x / n + y / n) % 2 == 0)
                },
                // Rough at the scale of a cell, so a coarse level's heights differ from the fine
                // ones along a seam, and no rougher: lowering must not move the outline far.
                value: { 2.5 * HeightfieldScene.noise($0, $1) + 4 * sin(Float($0 + 2 * $1) * 0.04) }
            ))
    }

    @Test(
        "Patches and tiles at different levels meet without a crack", arguments: [1, 2, 3, 4, 6],
        [false, true])
    func noCracksBetweenPatches(level: Int, wholeTiles: Bool) throws {
        let renderer = try #require(OffscreenRenderer())
        if wholeTiles { renderer.heightfieldMaxHolePatches = 0 }
        let body = HeightfieldScene.body(
            try Self.checkerboard(
                wholeTiles ? HeightfieldLayout.tileCells : HeightfieldLayout.patchCells))
        let size = 768
        for yaw in [Float(0.5), 2.2, 3.9, 5.4] {
            // From below and obliquely, so that a gap between two heights lets the background
            // through; close enough that the field fills the frame, whose outline a coarse level
            // would otherwise move.
            let camera = CameraState(
                rotation: simd_quatf(angle: yaw, axis: SIMD3(0, 0, 1))
                    * simd_quatf(angle: Float.pi - 0.65, axis: SIMD3(1, 0, 0)),
                distance: 600, pivot: SIMD3(96, 96, 0), orthographicScale: 100,
                isOrthographic: true)
            let options = HeightfieldScene.options(width: size, height: size, camera: camera)
            func frame(_ forced: Int) throws -> [UInt8] {
                renderer.heightfieldForcedLevel = forced
                return HeightfieldScene.pixels(
                    try #require(renderer.render(bodies: [body], options: options))
                ).pixels
            }
            let reference = try frame(0)
            let coarse = try frame(level)
            let background = (0..<(size * size)).map {
                SkirtScene.isBackground(SkirtScene.rgb(reference, $0 % size, $0 / size, width: size))
            }
            // Clear of the holes, whose far side a lower level shifts a few pixels.
            let near = HeightfieldScene.dilate(background, width: size, height: size, radius: 8)
            var interior = 0
            var cracks = 0
            for y in 0..<size {
                for x in 0..<size where !near[y * size + x] {
                    interior += 1
                    if SkirtScene.isBackground(SkirtScene.rgb(coarse, x, y, width: size)) {
                        cracks += 1
                    }
                }
            }
            #expect(interior > 100_000, "yaw \(yaw): \(interior) interior pixels")
            // A seam is a T-junction, as between tiles, and the rasteriser can leave a single pixel
            // open on one. Seams that did not match would leave tens of thousands.
            #expect(cracks <= 12, "yaw \(yaw): \(cracks) pixels of background inside the surface")
        }
    }

    /// The two ways give the same triangles in a different order, and submission order is visible
    /// in the lattice, which is blended, and in the shaded pass's curvature term, which takes
    /// screen-space derivatives. So colours are compared unlit, shaded frames only by how far a
    /// pixel may be off, and the lattice by the pixels it covers.
    @Test("Past the cap holed tiles are drawn whole, to the same pixels and picks", arguments: views)
    func wholeTilesMatchPatches(view: View) throws {
        let field = try HoleRender.holedField(skirt: HeightfieldSkirt(baseHeight: 5))
        HoleRender.colour(field)
        let renderers = [try #require(OffscreenRenderer()), try #require(OffscreenRenderer())]
        renderers[1].heightfieldMaxHolePatches = 0
        let body = HeightfieldScene.body(field)
        let camera = HoleRender.camera(
            field, tilt: view.tilt, yaw: view.yaw, perspective: view.perspective)
        let size = HoleRender.size
        for displayMode in [DisplayMode.unlit, .shaded, .wireframe] {
            var options = HeightfieldScene.options(
                width: size, height: size, camera: camera, displayMode: displayMode)
            options.pickRadius = 0
            var frames: [[UInt8]] = []
            var picks: [[String]] = []
            for renderer in renderers {
                renderer.heightfieldForcedLevel = 0
                frames.append(
                    HeightfieldScene.pixels(
                        try #require(renderer.render(bodies: [body], options: options))
                    ).pixels)
                let map = try #require(renderer.renderPickMap(bodies: [body], options: options))
                var found: [String] = []
                for y in stride(from: 0, to: size, by: 3) {
                    for x in stride(from: 0, to: size, by: 3) {
                        let hit = map.pick(at: SIMD2(x, y))?.heightfield
                        found.append(hit.map { "\($0.cell.x),\($0.cell.y),\($0.part)" } ?? "-")
                    }
                }
                picks.append(found)
            }
            let drawn = renderers.map {
                $0.heightfieldState(forBodyID: "field")?.holes?.drawsTiles
            }
            #expect(drawn == [false, true])
            let difference = SkirtScene.difference(frames[0], frames[1])
            switch displayMode {
            case .unlit:
                #expect(difference.differing <= HoleRender.noise, "unlit: \(difference)")
            case .shaded:
                #expect(difference.worst <= 32, "shaded: \(difference)")
            default:
                let covered = frames.map { frame in
                    (0..<(size * size)).map {
                        !SkirtScene.isBackground(
                            SkirtScene.rgb(frame, $0 % size, $0 / size, width: size))
                    }
                }
                let differing = zip(covered[0], covered[1]).filter { $0 != $1 }.count
                // The faint edges of blended lines can fall either side of the threshold.
                #expect(differing <= 100, "lattice: \(differing) pixels")
            }
            let differingPicks = zip(picks[0], picks[1]).filter { $0 != $1 }.count
            #expect(differingPicks <= HoleRender.noise, "\(displayMode): \(differingPicks) picks")
        }
    }

    @Test(
        "A replace opens and closes holes, and leaves what a fresh upload would",
        arguments: [HeightfieldLayout.maxHolePatches, 12])
    func replaceOpensAndCloses(maxPatches: Int) throws {
        // With the small cap the edits take the field from patches to whole tiles and back; level 0
        // there, as the two ways coarsen differently.
        let forced: Int? = maxPatches == HeightfieldLayout.maxHolePatches ? nil : 0
        func makeRenderer() throws -> OffscreenRenderer {
            let renderer = try #require(OffscreenRenderer())
            renderer.heightfieldMaxHolePatches = maxPatches
            renderer.heightfieldForcedLevel = forced
            return renderer
        }
        let renderer = try makeRenderer()
        var tiles: Set<Bool> = []
        var heights = HoleScene.heights(
            200, 200, present: { _, _ in true }, value: HoleScene.hills)
        let field = try Heightfield(width: 200, height: 200, heights: heights)
        field.skirt = HeightfieldSkirt(baseHeight: 5)
        HoleRender.colour(field)
        let body = HeightfieldScene.body(field)
        let camera = HoleRender.camera(field, tilt: 0.8, yaw: 0.5, scale: 250)
        // Unlit with the small cap, where the two renderers may draw different ways
        // (`wholeTilesMatchPatches`).
        var options = HeightfieldScene.options(
            width: HoleRender.size, height: HoleRender.size, camera: camera,
            displayMode: forced == nil ? .shaded : .unlit)
        options.pickRadius = 0
        func frame(_ renderer: OffscreenRenderer) throws -> [UInt8] {
            HeightfieldScene.pixels(
                try #require(renderer.render(bodies: [body], options: options))
            ).pixels
        }
        let closed = try frame(renderer)

        // Holes inside a tile, across tile borders, and out to the field's edge.
        let holes = [
            HeightfieldRegion(x: 20, y: 30, width: 15, height: 10),
            HeightfieldRegion(x: 60, y: 60, width: 9, height: 9),
            HeightfieldRegion(x: 128, y: 0, width: 30, height: 64),
            HeightfieldRegion(x: 100, y: 127, width: 1, height: 1),
        ]
        func write(_ region: HeightfieldRegion, _ value: (Int, Int) -> Float) {
            var block: [Float] = []
            for y in region.y..<region.maxY {
                for x in region.x..<region.maxX { block.append(value(x, y)) }
            }
            field.replace(region: region, heights: block)
        }
        for (n, hole) in holes.enumerated() {
            write(hole) { _, _ in Heightfield.emptyHeight }
            for y in hole.y..<hole.maxY {
                for x in hole.x..<hole.maxX { heights[y * 200 + x] = Heightfield.emptyHeight }
            }
            let open = try frame(renderer)
            tiles.insert(renderer.heightfieldState(forBodyID: "field")?.holes?.drawsTiles == true)
            let against = SkirtScene.difference(open, try frame(try makeRenderer()))
            #expect(against.differing <= HoleRender.noise, "hole \(n): \(against)")
            #expect(SkirtScene.difference(open, closed).differing > HoleRender.noise, "hole \(n)")
        }
        for (n, hole) in holes.enumerated() {
            write(hole, HoleScene.hills)
            let filled = try frame(renderer)
            tiles.insert(renderer.heightfieldState(forBodyID: "field")?.holes?.drawsTiles == true)
            let against = SkirtScene.difference(filled, try frame(try makeRenderer()))
            #expect(against.differing <= HoleRender.noise, "filled \(n): \(against)")
        }
        #expect(tiles == (forced == nil ? [false] : [false, true]))
        let restored = SkirtScene.difference(try frame(renderer), closed)
        #expect(restored.differing <= HoleRender.noise, "\(restored)")
        let state = try #require(renderer.heightfieldState(forBodyID: "field"))
        #expect(state.holes == nil, "back on the whole-field path")
    }

    @Test(
        "A hole shows what is behind it in every display mode and pass",
        arguments: DisplayMode.allCases)
    func everyDisplayMode(mode: DisplayMode) throws {
        let field = try Heightfield(
            width: 140, height: 140,
            heights: HoleScene.heights(
                140, 140, present: { x, y in !((40..<100).contains(x) && (40..<100).contains(y)) },
                value: { _, _ in 10 }))
        let body = HeightfieldScene.body(field)
        let renderer = try #require(OffscreenRenderer())
        let camera = HoleRender.camera(field, tilt: 0, scale: 160)
        var lighting = LightingConfiguration.threePoint
        lighting.shadowsEnabled = true
        lighting.enableSSAO = true
        // Silhouettes, SSAO and shadows on, with the body selected: every pass runs.
        var options = OffscreenRenderOptions(
            width: HoleRender.size, height: HoleRender.size, cameraState: camera,
            displayMode: mode, lightingConfiguration: lighting,
            backgroundColor: HeightfieldScene.background, appearance: .light, showGrid: false,
            showAxes: false, msaaSampleCount: 4, enableSilhouettes: true)
        options.selectedBodyIDs = ["field"]
        options.selectionOutline = SelectionOutlineStyle(color: SIMD3(0.1, 0.5, 1), width: 2)
        options.pickRadius = 0
        for skirt in [nil, HeightfieldSkirt(baseHeight: 0, drawsBase: true)] {
            field.skirt = skirt
            let frame = HeightfieldScene.pixels(
                try #require(renderer.render(bodies: [body], options: options))
            ).pixels
            // Well inside the hole as seen from above, clear of the walls' outline.
            var stray = 0
            var picked = 0
            let map = try #require(renderer.renderPickMap(bodies: [body], options: options))
            for y in 40...(HoleRender.size - 40) {
                for x in 40...(HoleRender.size - 40) {
                    let p = SIMD3<Float>(
                        70 + (Float(x) + 0.5 - 192) * 160 / 384,
                        70 - (Float(y) + 0.5 - 192) * 160 / 384, 10)
                    guard p.x > 48, p.x < 92, p.y > 48, p.y < 92 else { continue }
                    if !SkirtScene.isBackground(
                        SkirtScene.rgb(frame, x, y, width: HoleRender.size))
                    {
                        stray += 1
                    }
                    if map.pick(at: SIMD2(x, y)) != nil { picked += 1 }
                }
            }
            #expect(stray == 0, "\(mode) skirt \(skirt != nil): \(stray) pixels drawn in the hole")
            #expect(picked == 0, "\(mode) skirt \(skirt != nil)")
            #expect(renderer.heightfieldFailureCount == 0)
        }
    }

    @Test(
        "Leaving the skirt's far faces undrawn changes no pixel of a holed block",
        arguments: [true, false])
    func farFaceCulling(drawsBase: Bool) throws {
        let renderer = try #require(OffscreenRenderer())
        let field = try HoleRender.holedField(
            skirt: HeightfieldSkirt(baseHeight: 0, drawsBase: drawsBase))
        var mirrored = HeightfieldScene.body(field)
        mirrored.transform.columns.0.x = -1
        mirrored.transform.columns.3 = SIMD4(150, 0, 0, 1)
        for body in [HeightfieldScene.body(field), mirrored] {
            for (tilt, yaw, perspective) in [
                (Float(0.6), Float(0.4), false), (1.3, 2.2, true), (1.5, 4.0, false),
                (2.6, 1.0, false),
            ] {
                let camera = HoleRender.camera(
                    field, tilt: tilt, yaw: yaw, perspective: perspective)
                let options = HeightfieldScene.options(
                    width: HoleRender.size, height: HoleRender.size, camera: camera)
                var frames: [[UInt8]] = []
                for policy in [SkirtCullingPolicy.automatic, .never] {
                    renderer.heightfieldSkirtCulling = policy
                    frames.append(
                        HeightfieldScene.pixels(
                            try #require(renderer.render(bodies: [body], options: options))
                        ).pixels)
                }
                let difference = SkirtScene.difference(frames[0], frames[1])
                #expect(
                    difference.differing <= HoleRender.noise,
                    "tilt \(tilt) yaw \(yaw): \(difference)")
            }
        }
    }

    @Test("A field with nothing in it, or nothing two cells wide, draws and picks nothing")
    func nothingToDraw() throws {
        let renderer = try #require(OffscreenRenderer())
        var lighting = LightingConfiguration.threePoint
        lighting.shadowsEnabled = true
        lighting.enableSSAO = true
        let empty = try Heightfield(width: 80, height: 70, initialHeight: Heightfield.emptyHeight)
        // Surface in one column only: a strip a cell wide holds no quad.
        let strip = try Heightfield(
            width: 80, height: 70,
            heights: HoleScene.heights(80, 70, present: { x, _ in x == 40 }, value: { _, _ in 3 }))
        // Two cells across with every other row empty: no four cells meet.
        let ladder = try Heightfield(
            width: 2, height: 70,
            heights: HoleScene.heights(2, 70, present: { _, y in y % 2 == 0 }, value: { _, _ in 3 }))
        for (n, field) in [empty, strip, ladder].enumerated() {
            field.skirt = HeightfieldSkirt(baseHeight: -5)
            let body = HeightfieldScene.body(field, id: "field\(n)")
            var options = HeightfieldScene.options(
                width: 128, height: 128,
                camera: HeightfieldScene.camera(pivot: SIMD3(40, 35, 0), distance: 300, tilt: 0.7))
            options.lightingConfiguration = lighting
            options.enableSilhouettes = true
            options.pickRadius = 0
            let frame = HeightfieldScene.pixels(
                try #require(renderer.render(bodies: [body], options: options))
            ).pixels
            let drawn = SkirtScene.count(frame, width: 128) { !SkirtScene.isBackground($0) }
            #expect(drawn == 0, "field \(n): \(drawn) pixels")
            let map = try #require(renderer.renderPickMap(bodies: [body], options: options))
            #expect(map.pickRegion(CGRect(x: 0, y: 0, width: 128, height: 128)).isEmpty)
        }
        // The empty field takes its first surface from a `replace`.
        empty.replace(
            region: HeightfieldRegion(x: 10, y: 10, width: 40, height: 40),
            heights: [Float](repeating: 2, count: 1600))
        let options = HeightfieldScene.options(
            width: 128, height: 128,
            camera: HeightfieldScene.camera(
                pivot: SIMD3(30, 30, 0), distance: 300, tilt: 0, orthographicScale: 60))
        let frame = HeightfieldScene.pixels(
            try #require(
                renderer.render(
                    bodies: [HeightfieldScene.body(empty, id: "field0")], options: options))
        ).pixels
        let drawn = SkirtScene.count(frame, width: 128) { !SkirtScene.isBackground($0) }
        #expect(drawn > 4_000, "\(drawn) pixels")
        #expect(renderer.heightfieldFailureCount == 0)
    }

    @Test("A translucent block of surface blends as a field of that size does")
    func translucent() throws {
        // One tile each, and convex, so neither pass of the two has faces over one another and the
        // order of the draws cannot show.
        let whole = try Heightfield(
            width: 60, height: 60,
            heights: HoleScene.heights(
                60, 60, present: { x, y in (10..<50).contains(x) && (10..<50).contains(y) },
                value: { _, _ in 20 }))
        let small = try Heightfield(
            width: 40, height: 40, origin: SIMD2(10, 10), initialHeight: 20)
        let renderer = try #require(OffscreenRenderer())
        for (tilt, yaw) in [(Float(0.7), Float(0.5)), (2.4, 0.9)] {
            var frames: [[UInt8]] = []
            for field in [whole, small] {
                field.skirt = HeightfieldSkirt(baseHeight: 0, color: SkirtScene.red)
                var body = HeightfieldScene.body(field)
                body.color.w = 0.5
                let camera = SkirtScene.camera(
                    yaw: yaw, tilt: tilt, scale: 80, pivot: SIMD3(30, 30, 10))
                let options = HeightfieldScene.options(
                    width: 256, height: 256, camera: camera, displayMode: .unlit)
                frames.append(
                    HeightfieldScene.pixels(
                        try #require(renderer.render(bodies: [body], options: options))
                    ).pixels)
            }
            let difference = SkirtScene.difference(frames[0], frames[1])
            #expect(difference.differing <= HoleRender.noise, "tilt \(tilt): \(difference)")
        }
    }

    @Test("Light falls through a hole")
    func shadowThroughAHole() throws {
        // A sheet at 40 with a hole in the middle, over a flat ground at 0, lit from straight
        // above and seen from the side.
        let sheet = try Heightfield(
            width: 100, height: 100,
            heights: HoleScene.heights(
                100, 100, present: { x, y in !((35..<65).contains(x) && (35..<65).contains(y)) },
                value: { _, _ in 40 }))
        let ground = try Heightfield(
            width: 200, height: 200, origin: SIMD2(-50, -50), initialHeight: 0)
        var lighting = LightingConfiguration.threePoint
        lighting.shadowsEnabled = true
        lighting.shadowIntensity = 0.8
        lighting.enableSSAO = false
        lighting.keyLight.direction = simd_normalize(SIMD3(0.001, 0.001, -1))
        let camera = CameraState(
            rotation: simd_quatf(angle: 1.1, axis: SIMD3(1, 0, 0)), distance: 600,
            pivot: SIMD3(50, 50, 10), orthographicScale: 180, isOrthographic: true)
        var options = HeightfieldScene.options(
            width: HoleRender.size, height: HoleRender.size, camera: camera)
        options.lightingConfiguration = lighting
        let renderer = try #require(OffscreenRenderer())
        let frame = HeightfieldScene.pixels(
            try #require(
                renderer.render(
                    bodies: [
                        HeightfieldScene.body(sheet, id: "sheet"),
                        HeightfieldScene.body(ground, id: "ground"),
                    ], options: options))
        ).pixels
        func brightness(_ point: SIMD3<Float>) -> Int {
            let c = SkirtScene.rgb(
                frame, at: SkirtScene.project(point, camera: camera, size: HoleRender.size),
                width: HoleRender.size)
            return c.x + c.y + c.z
        }
        // The ground seen beneath the sheet: lit under the hole, shadowed under the sheet.
        let underHole = brightness(SIMD3(50, 45, 0))
        let lit = brightness(SIMD3(-30, -30, 0))
        #expect(abs(underHole - lit) < 15, "\(underHole) against \(lit) in the open")
        let shadowed = brightness(SIMD3(20, 20, 0))
        #expect(shadowed < lit - 40, "\(shadowed) under the sheet against \(lit) in the open")
    }

    @Test("The live renderer draws and picks holes, walls and the cell beside them")
    func live() async throws {
        let field = try Heightfield(
            width: 100, height: 100,
            heights: HoleScene.heights(
                100, 100, present: { x, y in !((30..<60).contains(x) && (30..<60).contains(y)) },
                value: { _, _ in 20 }))
        field.skirt = HeightfieldSkirt(baseHeight: 0, color: SkirtScene.red)
        let size = 512
        let camera = SkirtScene.camera(tilt: 0.9)
        let rig = try HeightfieldPickRig(
            bodies: [SkirtScene.body(field)], camera: camera, width: size, height: size)
        func pixel(_ p: SIMD3<Float>) -> SIMD2<Int> {
            SkirtScene.project(p, camera: camera, size: size)
        }
        let frame = try #require(
            rig.renderer.renderHeadlessBGRA(
                width: size, height: size, backgroundColor: HeightfieldScene.background))
        // Down into the hole: its far wall, then through the missing base to nothing.
        let wall = pixel(SIMD3(45, 60.5, 15))
        #expect(SkirtScene.isRed(SkirtScene.rgb(frame, at: wall, width: size)))
        let wallPick = try #require(await rig.pick(wall))
        #expect(wallPick.heightfield?.part == .wall)
        #expect(wallPick.heightfield?.cell == SIMD2(45, 60))
        let through = pixel(SIMD3(45, 32, 20))
        #expect(SkirtScene.isBackground(SkirtScene.rgb(frame, at: through, width: size)))
        #expect(await rig.pick(through) == nil)
        let beside = try #require(await rig.pick(pixel(SIMD3(20.5, 45.5, 20))))
        #expect(beside.heightfield?.cell == SIMD2(20, 45))
        #expect(beside.heightfield?.part == .top)
    }
}
