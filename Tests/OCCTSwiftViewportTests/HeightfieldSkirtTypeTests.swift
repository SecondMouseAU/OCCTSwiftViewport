// HeightfieldSkirtTypeTests.swift
// OCCTSwiftViewport Tests
//
// The CPU side of a heightfield's skirt (#277): the configuration, the bounds that include it and
// the caches that key on them, and the ray test the pivot, tap refinement and tap-to-measure share
// with the GPU pick.

import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite("Heightfield skirt: configuration, bounds and the CPU ray (#277)")
struct HeightfieldSkirtTypeTests {

    // MARK: Configuration

    @Test("A heightfield has no skirt unless one is given, at creation or after")
    func noSkirtByDefault() throws {
        let plain = try Heightfield(width: 8, height: 8)
        #expect(plain.skirt == nil)
        let created = try Heightfield(
            width: 8, height: 8, skirt: HeightfieldSkirt(baseHeight: -3))
        #expect(created.skirt == HeightfieldSkirt(baseHeight: -3))
        let withData = try Heightfield(
            width: 2, height: 2, heights: [0, 1, 2, 3], skirt: HeightfieldSkirt(baseHeight: -3))
        #expect(withData.skirt?.baseHeight == -3)
        plain.skirt = HeightfieldSkirt(baseHeight: -1, drawsBase: false, color: SIMD4(1, 0, 0, 1))
        #expect(plain.skirt?.drawsBase == false)
        #expect(plain.skirt?.color == SIMD4(1, 0, 0, 1))
        plain.skirt = nil
        #expect(plain.skirt == nil)
    }

    @Test(
        "A skirt is a value: equal when its fields are, with the base drawn and the body's colour")
    func skirtIsAValue() {
        let a = HeightfieldSkirt(baseHeight: 2)
        #expect(a.drawsBase)
        #expect(a.color == nil)
        #expect(a == HeightfieldSkirt(baseHeight: 2, drawsBase: true, color: nil))
        #expect(a != HeightfieldSkirt(baseHeight: 3))
        #expect(a != HeightfieldSkirt(baseHeight: 2, drawsBase: false))
        #expect(a != HeightfieldSkirt(baseHeight: 2, color: SIMD4(1, 1, 1, 1)))
        #expect(Set([a, HeightfieldSkirt(baseHeight: 2)]).count == 1)
    }

    // MARK: Bounds

    @Test("The box includes the base, and the versions move when it does")
    func boundsIncludeTheBase() throws {
        let field = try Heightfield(width: 10, height: 10, initialHeight: 5)
        #expect(field.localBounds.min.z == 5 && field.localBounds.max.z == 5)
        let version = field.version
        let bounds = field.boundsVersion

        field.skirt = HeightfieldSkirt(baseHeight: -20)
        #expect(field.localBounds.min.z == -20)
        #expect(field.localBounds.max.z == 5)
        #expect(field.version != version, "a new skirt is an edit")
        #expect(field.boundsVersion != bounds, "and it moves the box")

        // A base above the surface raises the top of the box instead.
        field.skirt = HeightfieldSkirt(baseHeight: 9)
        #expect(field.localBounds.min.z == 5)
        #expect(field.localBounds.max.z == 9)

        // Only what does not move the box leaves the bounds version alone.
        field.skirt = HeightfieldSkirt(baseHeight: -20)
        let boundsVersion = field.boundsVersion
        let drawn = field.version
        field.skirt = HeightfieldSkirt(baseHeight: -20, drawsBase: false)
        field.skirt = HeightfieldSkirt(baseHeight: -20, drawsBase: false, color: SIMD4(0, 1, 0, 1))
        #expect(field.boundsVersion == boundsVersion)
        #expect(field.version != drawn, "but it is a change of the picture")
        let same = field.version
        field.skirt = field.skirt
        #expect(field.version == same, "setting the same skirt changes nothing")

        field.skirt = nil
        #expect(field.localBounds.min.z == 5 && field.localBounds.max.z == 5)
    }

    @Test(
        "A body's bounds key, bounding box and the scene bounds follow the skirt; generation does not"
    )
    func bodyBoundsFollowTheSkirt() throws {
        let field = try Heightfield(width: 10, height: 10, initialHeight: 5)
        let body = HeightfieldScene.body(field)
        let controller = ViewportController()
        let key = body.boundsKey
        let generation = body.generation
        #expect(body.boundingBox?.min.z == 5)

        field.skirt = HeightfieldSkirt(baseHeight: -20)
        #expect(body.boundsKey != key)
        #expect(body.generation == generation)
        #expect(body.boundingBox?.min.z == -20)
        #expect(controller.sceneBounds(of: [body])?.min.z == -20)
        #expect(RendererSharedSetup.sceneBounds(of: [body])?.min.z == -20)

        field.skirt = nil
        #expect(body.boundingBox?.min.z == 5)
        #expect(controller.sceneBounds(of: [body])?.min.z == 5)
    }

    @Test("A cached bounding box does not go stale when a skirt is added")
    func pivotCacheFollowsTheSkirt() throws {
        let field = try Heightfield(width: 100, height: 100, initialHeight: 0)
        let body = HeightfieldScene.body(field)
        let strategy = PivotStrategy()
        // A horizontal ray 30 below the flat surface: it misses the sheet, and hits the wall of a
        // skirt that reaches down to -60.
        let ray = Ray(origin: SIMD3(-20, 50, -30), direction: SIMD3(1, 0, 0))
        #expect(strategy.raycast(ray: ray, bodies: [body], clipPlanes: []) == nil)
        field.skirt = HeightfieldSkirt(baseHeight: -60)
        let hit = strategy.raycast(ray: ray, bodies: [body], clipPlanes: [])
        #expect(hit?.bodyID == "field", "the cached box still ended at the sheet")
    }

    // MARK: The CPU ray

    /// The nearest hit of a ray against every triangle of the skirt's walls and base, with no
    /// acceleration: the geometry the GPU draws, from the same heights.
    private static func bruteForceSkirt(
        _ field: Heightfield, _ skirt: HeightfieldSkirt, _ ray: Ray
    ) -> (distance: Float, part: HeightfieldPart)? {
        let cs = field.cellSize
        func x(_ i: Int) -> Float { field.origin.x + (Float(i) + 0.5) * cs.x }
        func y(_ j: Int) -> Float { field.origin.y + (Float(j) + 0.5) * cs.y }
        func h(_ i: Int, _ j: Int) -> Float { field.sample(x: i, y: j)!.height }
        var best: (distance: Float, part: HeightfieldPart)?
        func test(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ part: HeightfieldPart)
        {
            if let t = ray.intersectsTriangle(v0: a, v1: b, v2: c), t >= 0,
                best == nil || t < best!.distance
            {
                best = (t, part)
            }
        }
        /// One wall quad between two top points.
        func quad(_ t0: SIMD3<Float>, _ t1: SIMD3<Float>) {
            let b0 = SIMD3(t0.x, t0.y, min(skirt.baseHeight, t0.z))
            let b1 = SIMD3(t1.x, t1.y, min(skirt.baseHeight, t1.z))
            test(t0, b0, b1, .wall)
            test(t0, b1, t1, .wall)
        }
        for j in 0..<(field.height - 1) {
            quad(SIMD3(x(0), y(j), h(0, j)), SIMD3(x(0), y(j + 1), h(0, j + 1)))
            let last = field.width - 1
            quad(SIMD3(x(last), y(j), h(last, j)), SIMD3(x(last), y(j + 1), h(last, j + 1)))
        }
        for i in 0..<(field.width - 1) {
            quad(SIMD3(x(i), y(0), h(i, 0)), SIMD3(x(i + 1), y(0), h(i + 1, 0)))
            let last = field.height - 1
            quad(SIMD3(x(i), y(last), h(i, last)), SIMD3(x(i + 1), y(last), h(i + 1, last)))
        }
        if skirt.drawsBase {
            let z = skirt.baseHeight
            let corners = [
                SIMD3(x(0), y(0), z), SIMD3(x(field.width - 1), y(0), z),
                SIMD3(x(field.width - 1), y(field.height - 1), z),
                SIMD3(x(0), y(field.height - 1), z),
            ]
            test(corners[0], corners[1], corners[2], .base)
            test(corners[0], corners[2], corners[3], .base)
        }
        return best
    }

    private static func irregularField(base: Float) throws -> Heightfield {
        let width = 23
        let height = 17
        // Terrain that dips below the base along parts of the edges, where a wall has no height.
        let heights = (0..<(width * height)).map {
            9 * HeightfieldScene.noise($0 % width, $0 / width) + Float($0 % width) * 0.25
        }
        return try Heightfield(
            width: width, height: height, origin: SIMD2(5, -3), cellSize: SIMD2(1.5, 0.75),
            heights: heights, skirt: HeightfieldSkirt(baseHeight: base))
    }

    @Test("The CPU ray finds exactly the nearest of the sheet, the walls and the base")
    func rayMatchesBruteForce() throws {
        for base in [Float(-12), 1.5] {
            let field = try Self.irregularField(base: base)
            let skirt = try #require(field.skirt)
            var parts: [HeightfieldPart: Int] = [:]
            var compared = 0
            for n in 0..<3000 {
                // The same rays every run: a hash of the ray's number, so the coverage counts
                // below are facts about these rays, not a chance.
                func unit(_ k: Int) -> Float { (HeightfieldScene.noise(n, k) + 1) / 2 }
                func value(_ k: Int, _ range: ClosedRange<Float>) -> Float {
                    range.lowerBound + unit(k) * (range.upperBound - range.lowerBound)
                }
                let target = SIMD3<Float>(
                    value(1, 3...42), value(2, -4...10), value(3, -16...12))
                let source = SIMD3<Float>(
                    value(4, -60...100), value(5, -60...70), value(6, -50...60))
                let direction = simd_normalize(target - source)
                let ray = Ray(origin: source, direction: direction)
                // The nearest of the sheet (as the sheet's own ray test finds it) and the skirt.
                let sheet = field.raycast(origin: source, direction: direction)
                let skirtHit = Self.bruteForceSkirt(field, skirt, ray)
                var expected: (distance: Float, part: HeightfieldPart)?
                if let sheet { expected = (sheet.distance, .top) }
                if let skirtHit, expected == nil || skirtHit.distance < expected!.distance {
                    expected = skirtHit
                }
                let got = field.raycastWithSkirt(origin: source, direction: direction)
                compared += 1
                switch (expected, got) {
                case (nil, nil):
                    break
                case (let e?, let g?):
                    parts[e.part, default: 0] += 1
                    #expect(
                        abs(e.distance - g.distance) < 2e-3 * max(1, e.distance),
                        "base \(base): expected \(e), got \(g)")
                    #expect(e.part == g.part, "base \(base): expected \(e), got \(g)")
                case (let e?, nil):
                    Issue.record("base \(base): the ray missed a hit at \(e)")
                case (nil, let g?):
                    Issue.record("base \(base): the ray found \(g) where there is nothing")
                }
            }
            #expect(parts[.top, default: 0] > 100, "base \(base): \(parts) of \(compared)")
            #expect(parts[.wall, default: 0] > 100, "base \(base): \(parts) of \(compared)")
            #expect(parts[.base, default: 0] > 25, "base \(base): \(parts) of \(compared)")
        }
    }

    @Test("A field with no skirt, or with no base, has no hit the skirt would add")
    func rayWithoutSkirtIsTheSheet() throws {
        let field = try Self.irregularField(base: -12)
        let below = SIMD3<Float>(20, 5, -40)
        let up = SIMD3<Float>(0, 0, 1)
        #expect(field.raycastWithSkirt(origin: below, direction: up)?.part == .base)
        field.skirt = HeightfieldSkirt(baseHeight: -12, drawsBase: false)
        // From below with no base the sheet's underside is what is hit.
        #expect(field.raycastWithSkirt(origin: below, direction: up)?.part == .top)
        field.skirt = nil
        let walk = field.raycastWithSkirt(origin: below, direction: up)
        let sheet = field.raycast(origin: below, direction: up)
        #expect(walk?.part == .top)
        #expect(walk?.distance == sheet?.distance)
        #expect(walk?.cell == sheet?.cell)
        // A ray beside the block misses everything.
        #expect(
            field.raycastWithSkirt(origin: SIMD3(-50, 5, -40), direction: SIMD3(0, 0, 1)) == nil)
    }

    @Test("The ray stops at a wall's own height: above a wall of a low edge it passes")
    func rayPassesAboveTheWall() throws {
        let field = try Heightfield(width: 20, height: 20, initialHeight: 4)
        field.skirt = HeightfieldSkirt(baseHeight: -10)
        // Along the -Y wall's face at z = 6, above its top, then at z = 0, within it.
        let above = field.raycastWithSkirt(origin: SIMD3(10.5, -30, 6), direction: SIMD3(0, 1, 0))
        #expect(above == nil, "\(String(describing: above))")
        let within = try #require(
            field.raycastWithSkirt(origin: SIMD3(10.5, -30, 0), direction: SIMD3(0, 1, 0)))
        #expect(within.part == .wall)
        #expect(within.cell == SIMD2(10, 0))
        #expect(abs(within.distance - 30.5) < 1e-4)
        // maxDistance cuts it short.
        #expect(
            field.raycastWithSkirt(
                origin: SIMD3(10.5, -30, 0), direction: SIMD3(0, 1, 0), maxDistance: 20) == nil)
    }

    @Test("The slack at a wall's top scales with the model: a tiny wall is not a tenth taller")
    func raySlackScalesWithTheModel() throws {
        // A field in millimetres' worth of metres: a wall 1e-3 high.
        let small = try Heightfield(width: 8, height: 8, cellSize: SIMD2(0.001, 0.001))
        small.replace(
            region: HeightfieldRegion(x: 0, y: 0, width: 8, height: 8),
            heights: [Float](repeating: 0.001, count: 64))
        small.skirt = HeightfieldSkirt(baseHeight: 0)
        let along = SIMD3<Float>(0, 1, 0)
        // 5e-5 above the wall's top is 5% of the wall; a fixed slack of 1e-4 would have hit it.
        #expect(
            small.raycastWithSkirt(origin: SIMD3(0.0035, -1, 0.00105), direction: along) == nil)
        let within = try #require(
            small.raycastWithSkirt(origin: SIMD3(0.0035, -1, 0.0009), direction: along))
        #expect(within.part == .wall)
        #expect(within.cell == SIMD2(3, 0))

        // A tall one: heights near 5000, where a float step is 5e-4 and a fixed 1e-4 is a fifth of
        // one. The slack there is a few float steps: a ray 5e-3 (ten steps) above the wall's top
        // hits the wall, and one 0.5 above it does not.
        let tall = try Heightfield(width: 8, height: 8, initialHeight: 5000)
        tall.skirt = HeightfieldSkirt(baseHeight: 4000)
        let grazing = try #require(
            tall.raycastWithSkirt(origin: SIMD3(3.5, -10, 5000.005), direction: along))
        #expect(grazing.part == .wall, "\(grazing)")
        #expect(
            tall.raycastWithSkirt(origin: SIMD3(3.5, -10, 5000.5), direction: along) == nil)
    }

    @Test("SceneRaycast hits a skirted body's wall and base through its transform")
    func sceneRaycastHitsTheSkirt() throws {
        let field = try Heightfield(width: 100, height: 100, initialHeight: 10)
        field.skirt = HeightfieldSkirt(baseHeight: 0)
        var body = HeightfieldScene.body(field)
        // Scaled by 2 in XY and moved, as the sheet's own SceneRaycast test does.
        body.transform = simd_float4x4(
            columns: (
                SIMD4(2, 0, 0, 0), SIMD4(0, 2, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(1000, 500, 0, 1)
            ))
        // Local (50, 0.5, 5) is the -Y wall's middle; world (1100, 501, 5).
        let wall = try #require(
            SceneRaycast.cast(
                ray: Ray(origin: SIMD3(1100, 300, 5), direction: SIMD3(0, 1, 0)), bodies: [body]))
        #expect(wall.bodyID == "field")
        #expect(abs(wall.point.y - 501) < 1e-3, "\(wall.point)")
        // From below the base.
        let base = try #require(
            SceneRaycast.cast(
                ray: Ray(origin: SIMD3(1100, 600, -50), direction: SIMD3(0, 0, 1)), bodies: [body]))
        #expect(abs(base.point.z) < 1e-3, "\(base.point)")
        // The same ray with no skirt goes up to the sheet's underside.
        field.skirt = nil
        let sheet = try #require(
            SceneRaycast.cast(
                ray: Ray(origin: SIMD3(1100, 600, -50), direction: SIMD3(0, 0, 1)), bodies: [body]))
        #expect(abs(sheet.point.z - 10) < 1e-3, "\(sheet.point)")
        // A section plane that removes the wall drops that hit.
        field.skirt = HeightfieldSkirt(baseHeight: 0)
        let clip = ClipPlane(normal: SIMD3(0, 1, 0), distance: -600)
        let clipped = SceneRaycast.cast(
            ray: Ray(origin: SIMD3(1100, 300, 5), direction: SIMD3(0, 1, 0)), bodies: [body],
            clipPlanes: [clip])
        #expect(clipped == nil || clipped!.point.y > 600, "\(String(describing: clipped))")
    }

    // MARK: Layout

    @Test("The part and the base height sit where the shader reads them, in the same 48 bytes")
    func drawParamsLayout() {
        #expect(MemoryLayout<HeightfieldDrawParams>.stride == 48)
        #expect(MemoryLayout<HeightfieldDrawParams>.size == 48)
        #expect(MemoryLayout<HeightfieldDrawParams>.offset(of: \.rampMode) == 32)
        #expect(MemoryLayout<HeightfieldDrawParams>.offset(of: \.part) == 36)
        #expect(MemoryLayout<HeightfieldDrawParams>.offset(of: \.baseHeight) == 40)
    }

    @Test(
        "A wall tile is 2 (n + 1) vertices and n quads of two triangles, wound alike at every level"
    )
    func wallIndices() {
        for level in 0..<HeightfieldLayout.levelCount {
            let n = HeightfieldLayout.tileCells >> level
            let indices = HeightfieldLayout.skirtWallIndices(level: level)
            #expect(indices.count == n * 6)
            #expect(indices.allSatisfy { Int($0) < 2 * (n + 1) })
            #expect(Set(indices).count == 2 * (n + 1), "level \(level) leaves a vertex unused")
        }
        // The first quad: top 0, bottom 1, top 2, bottom 3.
        #expect(
            HeightfieldLayout.skirtWallIndices(level: 6) == [0, 1, 3, 0, 3, 2])
    }
}
