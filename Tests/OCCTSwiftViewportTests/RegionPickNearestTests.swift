// RegionPickNearestTests.swift
// OCCTSwiftViewport Tests
//
// Nearest-first region picks (issue #275): `performRegionPick(pixelRect:around:completion:)` and
// `OffscreenPickMap.pickRegion(_:around:)` return each primitive of a rectangle once, ordered by
// the distance from a point to its nearest visible pixel, so the candidates under a fingertip
// come nearest first from one readback.
//
// Three layers. Synthetic texel fields, where every pixel is known by hand, pin the order, the
// tie-break, the nearest pixel of a partly hidden primitive and the absolute coordinates of a
// clamped rectangle. A brute-force model (every pixel of the rectangle, one `pick(at:)` each)
// checks the order on rendered scenes. And the four-readback procedure the issue describes (the
// exact pixel, then three growing squares, first sighting kept) is run against the one-readback
// result, live, to pin what it gives and where it differs. `PickParityRig.compare` carries the
// live-versus-headless comparison for every body kind and pick setting.

import CoreGraphics
import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

// MARK: - Synthetic fields

private let names: [Int: String] = [0: "a", 1: "b", 2: "c", 3: "d"]

private func face(_ body: UInt32, _ primitive: UInt32) -> UInt64 {
    PickEncoding.encode(objectIndex: body, primitiveIndex: primitive, kindBits: 0)
}

private func edge(_ body: UInt32, _ primitive: UInt32) -> UInt64 {
    PickEncoding.encode(objectIndex: body, primitiveIndex: primitive, kindBits: 1)
}

/// A texel field painted by hand: background until a primitive is drawn over it.
private struct Field {
    let width: Int
    let height: Int
    var texels: [UInt64]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        texels = Array(repeating: PickEncoding.noHit, count: width * height)
    }

    mutating func paint(_ value: UInt64, x: ClosedRange<Int>, y: ClosedRange<Int>) {
        for row in y { for column in x { texels[row * width + column] = value } }
    }

    mutating func paint(_ value: UInt64, at points: [(Int, Int)]) {
        for (column, row) in points { texels[row * width + column] = value }
    }

    func nearestFirst(
        origin: SIMD2<Int> = .zero, around: SIMD2<Int>
    ) -> [RegionPickHit] {
        RegionPickHit.nearestFirst(
            texels, width: width, origin: origin, around: around, indexMap: names, layerMap: [:])
    }
}

/// What a nearest-first pick must say, worked out independently: every pixel of the field, the
/// least `(distance squared, y, x)` per distinct texel value, the values sorted by it.
private func referenceOrder(
    _ field: Field, origin: SIMD2<Int> = .zero, around: SIMD2<Int>
) -> [(value: UInt64, pixel: SIMD2<Int>, distanceSquared: Int)] {
    var best: [UInt64: (distanceSquared: Int, y: Int, x: Int)] = [:]
    for row in 0..<field.height {
        for column in 0..<field.width {
            let value = field.texels[row * field.width + column]
            guard PickEncoding.isHit(value) else { continue }
            let x = origin.x + column
            let y = origin.y + row
            let candidate = (
                (x - around.x) * (x - around.x) + (y - around.y) * (y - around.y), y, x
            )
            if let current = best[value],
                !(candidate < (current.distanceSquared, current.y, current.x))
            {
                continue
            }
            best[value] = (candidate.0, candidate.1, candidate.2)
        }
    }
    return best.sorted {
        ($0.value.distanceSquared, $0.value.y, $0.value.x)
            < ($1.value.distanceSquared, $1.value.y, $1.value.x)
    }.map {
        (
            value: $0.key, pixel: SIMD2($0.value.x, $0.value.y),
            distanceSquared: $0.value.distanceSquared
        )
    }
}

private func bodies(_ hits: [RegionPickHit]) -> [String] { hits.map(\.result.bodyID) }

/// A deterministic pseudo-random sequence, so a failing field can be reproduced.
private struct Sequence64 {
    var state: UInt64
    mutating func next(_ bound: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(bound))
    }
}

// MARK: - The decode, on fields known by hand

@Suite("Nearest-first region decode (#275)")
struct RegionPickNearestDecodeTests {

    /// A 12 x 6 field: face A fills the left four columns, face B the right four, and one edge
    /// pixel C sits in the top row between them. The plain scan sees A, C, B whatever the point.
    private static func field() -> Field {
        var field = Field(width: 12, height: 6)
        field.paint(face(0, 1), x: 0...3, y: 0...5)
        field.paint(face(1, 2), x: 8...11, y: 0...5)
        field.paint(edge(2, 3), at: [(6, 0)])
        return field
    }

    @Test("Results come nearest first for a point at several places of the rectangle")
    func ordersByDistance() {
        let field = Self.field()
        // (point, bodies in order, the squared distance of each)
        let cases: [(SIMD2<Int>, [String], [Int])] = [
            (SIMD2(2, 3), ["a", "c", "b"], [0, 25, 36]),  // on A: A, then C at (6,0), then B at (8,3)
            (SIMD2(10, 3), ["b", "c", "a"], [0, 25, 49]),  // on B: scan order is A, C, B
            (SIMD2(6, 5), ["b", "a", "c"], [4, 9, 25]),  // below the edge: B at (8,5), A at (3,5)
            (SIMD2(6, 0), ["c", "b", "a"], [0, 4, 9]),  // on C
        ]
        for (around, expectedBodies, expectedDistances) in cases {
            let hits = field.nearestFirst(around: around)
            #expect(bodies(hits) == expectedBodies, "around \(around)")
            #expect(hits.map(\.distanceSquared) == expectedDistances, "around \(around)")
        }
    }

    @Test("A point on a primitive puts it first, at distance 0, at that pixel")
    func pointOnPrimitive() throws {
        let field = Self.field()
        let around = SIMD2(6, 0)
        let first = try #require(field.nearestFirst(around: around).first)
        #expect(first.result.kind == .edge)
        #expect(first.pixel == around)
        #expect(first.distanceSquared == 0)
        #expect(first.distance == 0)
    }

    @Test("A primitive whose nearest pixel is the rectangle's corner reports the corner")
    func nearestPixelAtCorner() throws {
        let field = Self.field()
        // Above and left of the rectangle: A's nearest pixel is its top-left corner (0, 0).
        let toTopLeft = field.nearestFirst(around: SIMD2(-5, -5))
        #expect(bodies(toTopLeft) == ["a", "c", "b"])
        #expect(toTopLeft.first?.pixel == SIMD2(0, 0))
        #expect(toTopLeft.first?.distanceSquared == 50)
        // Below and right: B's nearest pixel is its bottom-right corner (11, 5).
        let toBottomRight = field.nearestFirst(around: SIMD2(30, 20))
        #expect(bodies(toBottomRight) == ["b", "a", "c"])
        #expect(toBottomRight.first?.pixel == SIMD2(11, 5))
        #expect(toBottomRight.first?.distanceSquared == 19 * 19 + 15 * 15)
        #expect(toBottomRight.first?.distance == Float(586).squareRoot())
    }

    @Test("Equally near primitives: the one nearer the top first, then the one nearer the left")
    func tieBreak() {
        // X shows at (0, 0) and (5, 4), Y at (5, 0): around (5, 2) both are 2 away. X is the
        // first the scan meets, but Y's pixel is higher.
        var vertical = Field(width: 8, height: 6)
        vertical.paint(face(0, 1), at: [(0, 0), (5, 4)])
        vertical.paint(face(1, 2), at: [(5, 0)])
        let above = vertical.nearestFirst(around: SIMD2(5, 2))
        #expect(bodies(above) == ["b", "a"])
        #expect(above.map(\.distanceSquared) == [4, 4])
        #expect(above.map(\.pixel) == [SIMD2(5, 0), SIMD2(5, 4)])

        // Same row: the left one first.
        var horizontal = Field(width: 8, height: 6)
        horizontal.paint(face(1, 1), at: [(6, 2)])
        horizontal.paint(face(0, 2), at: [(2, 2)])
        #expect(bodies(horizontal.nearestFirst(around: SIMD2(4, 2))) == ["a", "b"])
    }

    @Test("A primitive equally near at several pixels reports the topmost, then the leftmost")
    func tieWithinOnePrimitive() throws {
        var field = Field(width: 9, height: 7)
        field.paint(face(0, 1), at: [(2, 2), (6, 2), (4, 0), (4, 4)])
        let hit = try #require(field.nearestFirst(around: SIMD2(4, 2)).first)
        #expect(hit.distanceSquared == 4)
        #expect(hit.pixel == SIMD2(4, 0))

        var row = Field(width: 9, height: 3)
        row.paint(face(0, 1), at: [(2, 1), (6, 1)])
        #expect(row.nearestFirst(around: SIMD2(4, 1)).first?.pixel == SIMD2(2, 1))
    }

    @Test("A partly hidden primitive reports the nearest pixel where it shows")
    func occlusion() throws {
        // F fills columns 0...5, then G is drawn over its right half, as a nearer surface is.
        var field = Field(width: 8, height: 6)
        field.paint(face(0, 10), x: 0...5, y: 0...5)
        field.paint(face(1, 11), x: 3...5, y: 0...5)
        let hits = field.nearestFirst(around: SIMD2(5, 2))
        #expect(bodies(hits) == ["b", "a"])
        #expect(hits[0].distanceSquared == 0)
        #expect(hits[1].pixel == SIMD2(2, 2), "F is nearest where G does not cover it")
        #expect(hits[1].distanceSquared == 9)
    }

    @Test("A primitive hidden at every pixel of the rectangle is not returned")
    func hiddenEverywhere() {
        // H sits behind G over the whole rectangle: the pick texture holds only G.
        var field = Field(width: 6, height: 4)
        field.paint(face(1, 11), x: 0...5, y: 0...3)
        let hits = field.nearestFirst(around: SIMD2(2, 2))
        #expect(bodies(hits) == ["b"])
    }

    @Test("Pixels are in the pick texture's coordinates, whatever the rectangle's origin")
    func absoluteCoordinates() throws {
        // The same field as `field()`, as a rectangle clamped to start at (100, 200).
        let field = Self.field()
        let origin = SIMD2(100, 200)
        let hits = field.nearestFirst(origin: origin, around: SIMD2(110, 203))
        #expect(bodies(hits) == ["b", "c", "a"])
        #expect(hits.map(\.pixel) == [SIMD2(110, 203), SIMD2(106, 200), SIMD2(103, 203)])
        #expect(hits.map(\.distanceSquared) == [0, 25, 49])
        // The same point in the field's own coordinates gives the same hits at shifted pixels.
        let local = field.nearestFirst(around: SIMD2(10, 3))
        #expect(local.map(\.distanceSquared) == hits.map(\.distanceSquared))
        #expect(local.map { $0.pixel &+ origin } == hits.map(\.pixel))
    }

    @Test("A point far outside the rectangle and the texture still orders by distance")
    func pointOutside() {
        let field = Self.field()
        for around in [SIMD2(-400, 3), SIMD2(5000, 3), SIMD2(6, -90), SIMD2(6, 9000)] {
            let hits = field.nearestFirst(around: around)
            let expected = referenceOrder(field, around: around)
            #expect(hits.map(\.distanceSquared) == expected.map(\.distanceSquared), "\(around)")
            #expect(hits.map(\.pixel) == expected.map(\.pixel), "\(around)")
        }
        // Far to the left, A is nearest, then C, then B; far to the right, B, C, A.
        #expect(bodies(field.nearestFirst(around: SIMD2(-400, 3))) == ["a", "c", "b"])
        #expect(bodies(field.nearestFirst(around: SIMD2(5000, 3))) == ["b", "c", "a"])
    }

    @Test("A point at the extremes of Int still orders, without overflowing")
    func extremePoint() {
        let field = Self.field()
        for around in [
            SIMD2(Int.max, 3), SIMD2(Int.min, 3), SIMD2(6, Int.max), SIMD2(Int.min, Int.min),
        ] {
            let hits = field.nearestFirst(around: around)
            #expect(hits.count == 3, "\(around)")
            #expect(hits.map(\.distanceSquared) == hits.map(\.distanceSquared).sorted())
        }
        #expect(bodies(field.nearestFirst(around: SIMD2(Int.max, 3))) == ["b", "c", "a"])
        #expect(bodies(field.nearestFirst(around: SIMD2(Int.min, 3))) == ["a", "c", "b"])
        // Past 2^30 a coordinate counts as exactly 2^30, as documented, and a point a real
        // drawable can show has the same order from 2^30 as from 2^20.
        let limit = 1 << 30
        #expect(
            field.nearestFirst(around: SIMD2(Int.max, 3))
                == field.nearestFirst(around: SIMD2(limit, 3)))
        #expect(
            field.nearestFirst(around: SIMD2(-(1 << 40), 3))
                == field.nearestFirst(around: SIMD2(-limit, 3)))
        #expect(
            bodies(field.nearestFirst(around: SIMD2(limit, 3)))
                == bodies(field.nearestFirst(around: SIMD2(1 << 20, 3))))
    }

    @Test("Background, an empty field and an unknown body give nothing, or just the known")
    func degenerateInput() {
        #expect(Field(width: 5, height: 5).nearestFirst(around: SIMD2(2, 2)).isEmpty)
        #expect(
            RegionPickHit.nearestFirst(
                [], width: 4, origin: .zero, around: .zero, indexMap: names, layerMap: [:]
            ).isEmpty)
        var field = Field(width: 5, height: 1)
        field.paint(face(7, 1), at: [(0, 0)])  // no body 7
        field.paint(face(0, 1), at: [(4, 0)])
        #expect(bodies(field.nearestFirst(around: SIMD2(0, 0))) == ["a"])
    }

    @Test("The same primitives as the plain region decode, once each, in any order")
    func sameSetAsPlainDecode() {
        let field = Self.field()
        let plain = ViewportRenderer.decodeRegionPickResults(
            field.texels, indexMap: names, layerMap: [:])
        for around in [SIMD2(2, 3), SIMD2(10, 3), SIMD2(-9, -9), SIMD2(6, 5)] {
            let hits = field.nearestFirst(around: around)
            #expect(Set(hits.map(\.result.pickValue)) == Set(plain.map(\.pickValue)))
            #expect(hits.count == plain.count)
        }
    }

    @Test("A widget-layer primitive keeps its layer and takes its place by distance")
    func layerMapRoutes() {
        let field = Self.field()
        let hits = RegionPickHit.nearestFirst(
            field.texels, width: field.width, origin: .zero, around: SIMD2(10, 3),
            indexMap: names, layerMap: ["c": .widget])
        #expect(bodies(hits) == ["b", "c", "a"])
        #expect(hits.map(\.result.pickLayer) == [.userGeometry, .widget, .userGeometry])
    }

    @Test("Random fields match the independent model: members, order, nearest pixels")
    func randomFields() {
        var random = Sequence64(state: 0x275)
        for field_ in 0..<40 {
            var field = Field(width: 5 + random.next(40), height: 3 + random.next(30))
            // Overlapping blobs, so a primitive is often split by a nearer one, and stray pixels.
            for blob in 0..<(2 + random.next(8)) {
                let x0 = random.next(field.width)
                let y0 = random.next(field.height)
                let value = face(UInt32(random.next(3)), UInt32(blob % 5))
                field.paint(
                    value, x: x0...min(field.width - 1, x0 + random.next(12)),
                    y: y0...min(field.height - 1, y0 + random.next(8)))
            }
            for _ in 0..<random.next(15) {
                field.texels[random.next(field.texels.count)] = edge(
                    UInt32(random.next(3)), UInt32(random.next(6)))
            }
            let origin = SIMD2(random.next(300), random.next(300))
            for _ in 0..<8 {
                let around = SIMD2(random.next(400) - 50, random.next(400) - 50)
                let hits = field.nearestFirst(origin: origin, around: around)
                let expected = referenceOrder(field, origin: origin, around: around)
                #expect(hits.map(\.result.pickValue) == expected.map(\.value), "field \(field_)")
                #expect(hits.map(\.pixel) == expected.map(\.pixel), "field \(field_)")
                #expect(
                    hits.map(\.distanceSquared) == expected.map(\.distanceSquared),
                    "field \(field_)")
            }
        }
    }
}

// MARK: - Rendered scenes

private struct RigUnavailable: Error {}

/// What nearest-first must give for `rect` of `map`, by the slow way: `pick(at:)` on every pixel,
/// the least `(distance squared, y, x)` per primitive. The map needs `pickRadius` 0 and no filter.
private func bruteForce(
    _ map: OffscreenPickMap, rect: CGRect, around: SIMD2<Int>
) -> [(pickValue: UInt64, pixel: SIMD2<Int>, distanceSquared: Int)] {
    guard
        let region = ViewportRenderer.clampRegionPickRect(
            rect, textureWidth: map.width, textureHeight: map.height)
    else { return [] }
    var best: [UInt64: (distanceSquared: Int, y: Int, x: Int)] = [:]
    for y in region.y..<(region.y + region.height) {
        for x in region.x..<(region.x + region.width) {
            guard let result = map.pick(at: SIMD2(x, y)) else { continue }
            let candidate = (
                (x - around.x) * (x - around.x) + (y - around.y) * (y - around.y), y, x
            )
            if let current = best[result.pickValue],
                !(candidate < (current.distanceSquared, current.y, current.x))
            {
                continue
            }
            best[result.pickValue] = (candidate.0, candidate.1, candidate.2)
        }
    }
    return best.sorted {
        ($0.value.distanceSquared, $0.value.y, $0.value.x)
            < ($1.value.distanceSquared, $1.value.y, $1.value.x)
    }.map {
        (
            pickValue: $0.key, pixel: SIMD2($0.value.x, $0.value.y),
            distanceSquared: $0.value.distanceSquared
        )
    }
}

private func square(around tap: SIMD2<Int>, halfWidth: Int) -> CGRect {
    CGRect(
        x: tap.x - halfWidth, y: tap.y - halfWidth, width: 2 * halfWidth + 1,
        height: 2 * halfWidth + 1)
}

@MainActor
@Suite("Nearest-first region pick on rendered scenes (#275)")
struct RegionPickNearestSceneTests {

    private static let scene = [
        pickableBox("a", at: SIMD3(-1, 0, 0)), pickableBox("b", at: SIMD3(1, 0.1, 0.3)),
    ]
    private static let full = CGRect(x: 0, y: 0, width: 96, height: 96)

    private static func rig(
        _ bodies: [ViewportBody] = scene, displayMode: DisplayMode = .shadedWithEdges
    ) throws -> PickParityRig {
        try PickParityRig(bodies: bodies, displayMode: displayMode)
    }

    @Test("The order and the nearest pixels match a pixel-by-pixel model, around several points")
    func matchesBruteForce() async throws {
        let rig = try Self.rig()
        let map = try #require(rig.pickMap())
        let points = [
            SIMD2(48, 48), SIMD2(20, 50), SIMD2(75, 40), SIMD2(0, 0), SIMD2(95, 95),
            SIMD2(-12, 70), SIMD2(130, 20),
        ]
        var kinds: Set<PrimitiveKind> = []
        for around in points {
            for rect in [Self.full, square(around: around, halfWidth: 22)] {
                let hits = map.pickRegion(rect, around: around)
                let expected = bruteForce(map, rect: rect, around: around)
                #expect(
                    hits.map(\.result.pickValue) == expected.map(\.pickValue), "\(around) \(rect)")
                #expect(hits.map(\.pixel) == expected.map(\.pixel), "\(around) \(rect)")
                #expect(
                    hits.map(\.distanceSquared) == expected.map(\.distanceSquared),
                    "\(around) \(rect)")
                for hit in hits {
                    #expect(map.pick(at: hit.pixel) == hit.result, "\(hit.pixel) shows the hit")
                    kinds.insert(hit.result.kind)
                }
            }
        }
        #expect(kinds == [.face, .edge, .vertex], "the scene is not vacuous: \(kinds)")
    }

    @Test("A point on a primitive puts that primitive first, at distance 0")
    func pointOnPrimitive() throws {
        let rig = try Self.rig()
        let map = try #require(rig.pickMap())
        var checked: Set<PrimitiveKind> = []
        for pixel in [SIMD2(20, 50), SIMD2(75, 40), SIMD2(48, 48), SIMD2(30, 30), SIMD2(60, 70)] {
            guard let under = map.pick(at: pixel) else { continue }
            let hits = map.pickRegion(square(around: pixel, halfWidth: 22), around: pixel)
            let first = try #require(hits.first)
            #expect(first.result == under)
            #expect(first.pixel == pixel)
            #expect(first.distanceSquared == 0)
            checked.insert(under.kind)
        }
        #expect(!checked.isEmpty)
    }

    @Test("It is the plain region pick, reordered: same primitives, once each")
    func sameSetAsPlainRegionPick() throws {
        let rig = try Self.rig()
        let map = try #require(rig.pickMap())
        let plain = map.pickRegion(Self.full)
        var reordered = false
        for around in [SIMD2(48, 48), SIMD2(95, 0), SIMD2(0, 95), SIMD2(70, 70)] {
            let hits = map.pickRegion(Self.full, around: around)
            #expect(hits.count == plain.count)
            #expect(Set(hits.map(\.result.pickValue)) == Set(plain.map(\.pickValue)))
            reordered = reordered || hits.map(\.result.pickValue) != plain.map(\.pickValue)
        }
        #expect(plain.count >= 8)
        #expect(reordered, "the order is not the scan order")
    }

    @Test("A rectangle clamped at the drawable's edge keeps the point and the pixels in place")
    func clampedRectangle() throws {
        let rig = try Self.rig()
        let map = try #require(rig.pickMap())
        // A tap 6 pixels from the left edge with a 45 pixel square: 16 columns hang off the
        // render. The same square already clamped must give the same hits at the same pixels.
        let tap = SIMD2(6, 50)
        let overhanging = square(around: tap, halfWidth: 22)
        let clippedToLeft = CGRect(x: 0, y: 28, width: 29, height: 45)
        let hits = map.pickRegion(overhanging, around: tap)
        #expect(hits.count >= 3, "the clamped square is not empty")
        #expect(hits == map.pickRegion(clippedToLeft, around: tap))
        // The distances are from the tap, not from the clamped square's centre or corner, and the
        // pixels are the render's own.
        #expect(hits.allSatisfy { (0..<29).contains($0.pixel.x) && (28..<73).contains($0.pixel.y) })
        let expected = bruteForce(map, rect: overhanging, around: tap)
        #expect(hits.map(\.distanceSquared) == expected.map(\.distanceSquared))
        #expect(hits.map(\.pixel) == expected.map(\.pixel))

        // Past the far edge, likewise.
        let farTap = SIMD2(92, 40)
        let farHits = map.pickRegion(square(around: farTap, halfWidth: 22), around: farTap)
        #expect(farHits.count >= 3)
        #expect(
            farHits == map.pickRegion(CGRect(x: 70, y: 18, width: 26, height: 45), around: farTap))
        #expect(farHits.allSatisfy { $0.pixel.x < 96 })

        // A rectangle off the render is empty, whatever the point.
        #expect(
            map.pickRegion(CGRect(x: 300, y: 300, width: 20, height: 20), around: farTap).isEmpty)
    }

    @Test("The headless entry point and the map agree, and the filter drops the rejected kinds")
    func offscreenEntryPoint() throws {
        let rig = try Self.rig()
        let rect = CGRect(x: 10, y: 10, width: 60, height: 60)
        let around = SIMD2(40, 40)
        let map = try #require(rig.pickMap())
        let viaRenderer = rig.offscreen.performRegionPick(
            bodies: rig.bodies, rect: rect, around: around, options: rig.options)
        #expect(viaRenderer == map.pickRegion(rect, around: around))
        #expect(!viaRenderer.isEmpty)

        // With `.faces` the same hits, in the same order, minus the edges and vertices.
        var filtered = rig.options
        filtered.selectionFilter = .faces
        let facesOnly = rig.offscreen.performRegionPick(
            bodies: rig.bodies, rect: rect, around: around, options: filtered)
        #expect(facesOnly == viaRenderer.filter { $0.result.kind == .face })
        #expect(facesOnly.count < viaRenderer.count)
    }

    @Test("pickableKinds and the display mode narrow what the order is over")
    func pickSettings() async throws {
        let faceOnly = try PickParityRig(
            bodies: Self.scene, displayMode: .shadedWithEdges, followsDisplayMode: false,
            pickableKinds: [.face])
        let faces = try #require(faceOnly.pickMap()).pickRegion(Self.full, around: SIMD2(48, 48))
        #expect(!faces.isEmpty && faces.allSatisfy { $0.result.kind == .face })
        let liveFaces = await faceOnly.liveRegionHits(Self.full, around: SIMD2(48, 48))
        #expect(liveFaces == faces)

        // `.wireframe` draws no surface, so no face is picked, and edges still come in order.
        let wire = try PickParityRig(bodies: Self.scene, displayMode: .wireframe)
        let wireHits = try #require(wire.pickMap()).pickRegion(Self.full, around: SIMD2(48, 48))
        #expect(wireHits.contains { $0.result.kind == .edge })
        #expect(!wireHits.contains { $0.result.kind == .face })
        #expect(wireHits.map(\.distanceSquared) == wireHits.map(\.distanceSquared).sorted())
    }

    @Test("A body hidden or not pickable never appears, and a widget keeps its layer")
    func bodiesAndLayers() throws {
        var hidden = pickableBox("hidden", at: SIMD3(0, 2, 0))
        hidden.isVisible = false
        var ghost = pickableBox("ghost", at: SIMD3(0, -2, 0))
        ghost.isPickable = false
        var widget = pickableBox("widget", at: SIMD3(0, 0, 1.6), size: 0.7)
        widget.pickLayer = .widget
        let rig = try PickParityRig(bodies: Self.scene + [hidden, ghost, widget])
        let hits = try #require(rig.pickMap()).pickRegion(Self.full, around: SIMD2(48, 48))
        let ids = Set(hits.map(\.result.bodyID))
        #expect(ids == ["a", "b", "widget"], "\(ids)")
        #expect(
            hits.filter { $0.result.bodyID == "widget" }.allSatisfy {
                $0.result.pickLayer == .widget
            })
    }

    @Test("A live change of pickableKinds is followed from the next drawn frame, and undone")
    func liveKindChange() async throws {
        let rig = try Self.rig()
        let around = SIMD2(48, 48)
        let rect = Self.full

        func live() async -> [RegionPickHit] { await rig.liveRegionHits(rect, around: around) }
        func headless() throws -> [RegionPickHit] {
            try #require(rig.pickMap(rig.currentOptions())).pickRegion(rect, around: around)
        }

        let all = await live()
        let allKinds = Set(all.map(\.result.kind))
        #expect(allKinds == [.face, .edge, .vertex], "the scene is not vacuous: \(allKinds)")
        #expect(try headless() == all)

        // No frame since the change: the region pick still reads the previous frame's texture.
        rig.controller.pickableKinds = [.face]
        #expect(await live() == all)

        // The next frame writes only faces, so the region pick drops the other kinds, in order.
        #expect(rig.redraw())
        let facesOnly = await live()
        #expect(!facesOnly.isEmpty && facesOnly.allSatisfy { $0.result.kind == .face })
        #expect(facesOnly.count < all.count)
        #expect(facesOnly.map(\.distanceSquared) == facesOnly.map(\.distanceSquared).sorted())
        #expect(try headless() == facesOnly, "the headless pick follows through currentOptions()")
        let created = try PickParityRig(
            bodies: Self.scene, displayMode: .shadedWithEdges, pickableKinds: [.face])
        #expect(await created.liveRegionHits(rect, around: around) == facesOnly)
        let comparison = await rig.compare(step: 3, options: rig.currentOptions())
        rig.expectParity(comparison)
        #expect(comparison.kinds == [.face], "\(comparison.kinds)")

        // Putting the set back restores the original result exactly.
        rig.controller.pickableKinds = Set(PrimitiveKind.allCases)
        #expect(rig.redraw())
        #expect(await live() == all)
        #expect(try headless() == all)
    }
}

// MARK: - The four-readback procedure

@MainActor
@Suite("Nearest-first against the four-readback procedure (#275)")
struct RegionPickFourReadbackTests {

    /// Half-widths of the squares of the procedure: the exact pixel, then three growing squares.
    private static let halfWidths = [3, 9, 22]

    private static let scene = [
        pickableBox("a", at: SIMD3(-1, 0, 0)), pickableBox("b", at: SIMD3(1, 0.1, 0.3)),
    ]

    /// The procedure from the issue, on the live renderer: the exact pixel, then three growing
    /// squares around the tap, keeping the first sighting of each primitive.
    private static func fourReadbacks(
        _ rig: PickParityRig, around tap: SIMD2<Int>
    ) async -> [PickResult] {
        var seen = Set<UInt64>()
        var ordered: [PickResult] = []
        if let exact = await rig.livePick(tap), seen.insert(exact.pickValue).inserted {
            ordered.append(exact)
        }
        for halfWidth in halfWidths {
            for result in await rig.liveRegion(square(around: tap, halfWidth: halfWidth))
            where seen.insert(result.pickValue).inserted {
                ordered.append(result)
            }
        }
        return ordered
    }

    /// The procedure's area a primitive is first seen in, given the square distance
    /// (`max(|dx|, |dy|)`) of the primitive's nearest pixel by that measure: 0 for the exact
    /// pixel, 1 to 3 for the squares, 4 for none.
    private static func area(squareDistance: Int) -> Int {
        squareDistance == 0 ? 0 : 1 + (halfWidths.firstIndex { squareDistance <= $0 } ?? 3)
    }

    /// The least `max(|dx|, |dy|)` from `tap` over the pixels each primitive shows at in `rect`,
    /// which is what decides the square a primitive is first sighted in.
    private static func squareDistances(
        _ map: OffscreenPickMap, rect: CGRect, around tap: SIMD2<Int>
    ) -> [UInt64: Int] {
        guard
            let region = ViewportRenderer.clampRegionPickRect(
                rect, textureWidth: map.width, textureHeight: map.height)
        else { return [:] }
        var nearest: [UInt64: Int] = [:]
        for y in region.y..<(region.y + region.height) {
            for x in region.x..<(region.x + region.width) {
                let value = map.texels[y * map.width + x]
                guard PickEncoding.isHit(value) else { continue }
                let distance = max(abs(x - tap.x), abs(y - tap.y))
                nearest[value] = min(nearest[value] ?? .max, distance)
            }
        }
        return nearest
    }

    @Test("One readback holds what the four hold, and puts the exact-pixel hit first")
    func sameMembersExactPixelFirst() async throws {
        let rig = try PickParityRig(bodies: Self.scene)
        var compared = 0
        for tap in [SIMD2(48, 48), SIMD2(20, 50), SIMD2(75, 40), SIMD2(33, 61), SIMD2(60, 22)] {
            let four = await Self.fourReadbacks(rig, around: tap)
            let one = await rig.liveRegionHits(
                square(around: tap, halfWidth: Self.halfWidths.last!), around: tap)
            #expect(Set(one.map(\.result.pickValue)) == Set(four.map(\.pickValue)), "\(tap)")
            #expect(one.count == four.count, "\(tap)")
            if let exact = await rig.livePick(tap) {
                #expect(one.first?.result == exact, "\(tap): the pixel itself is first in both")
                #expect(four.first == exact)
            }
            compared += four.count
        }
        #expect(compared >= 20, "only \(compared) primitives compared")
    }

    @Test("Where each square adds one primitive the two lists are the same")
    func equalWhereSquaresAddOnePrimitive() throws {
        // Vertical stripes the full height of the field. Each spans the tap's row, so a stripe's
        // nearest pixel is on that row and its distance is horizontal: Euclidean and square
        // distance agree. The stripes are spread so each of the procedure's squares adds one.
        var field = Field(width: 160, height: 60)
        let bounds = [0, 41, 54, 70, 79, 92, 130, 160]
        for (index, (lower, upper)) in zip(bounds, bounds.dropFirst()).enumerated() {
            field.paint(face(UInt32(index % 3), UInt32(index)), x: lower...(upper - 1), y: 0...59)
        }
        let map = OffscreenPickMap(
            width: field.width, height: field.height, pickRadius: 0,
            pickableKinds: Set(PrimitiveKind.allCases), selectionFilter: nil, texels: field.texels,
            indexMap: names, layerMap: [:], heightfields: [:])

        // The tap is on the stripe [70, 79). Its right neighbour starts 1 pixel away (inside the
        // first square), the left one ends 9 away (inside the second), the next stripe to the
        // right starts 14 away (inside the third); the stripe [41, 54) is 25 away, in none.
        let tap = SIMD2(78, 30)
        var seen = Set<UInt64>()
        var four: [PickResult] = []
        let procedure =
            [map.pick(at: tap)].compactMap { $0 }
            + Self.halfWidths.flatMap { map.pickRegion(square(around: tap, halfWidth: $0)) }
        for result in procedure where seen.insert(result.pickValue).inserted {
            four.append(result)
        }
        let rect = square(around: tap, halfWidth: Self.halfWidths.last!)
        let one = map.pickRegion(rect, around: tap)

        #expect(four.map(\.triangleIndex) == [3, 4, 2, 5])
        #expect(one.map(\.result.triangleIndex) == [3, 4, 2, 5])
        #expect(one.map(\.distanceSquared) == [0, 1, 81, 196])
        #expect(one.map(\.result) == four)
        let distances = Self.squareDistances(map, rect: rect, around: tap)
        let areas = one.map { Self.area(squareDistance: distances[$0.result.pickValue]!) }
        #expect(areas == [0, 1, 2, 3], "each square adds one primitive")
        // The model agrees with the order the stripes were built to give.
        #expect(
            one.map(\.result.pickValue) == bruteForce(map, rect: rect, around: tap).map(\.pickValue)
        )
    }

    @Test("Where a square adds several, the four give scan order and the one gives distance order")
    func differsWithinASquare() async throws {
        let rig = try PickParityRig(bodies: Self.scene)
        let map = try #require(rig.pickMap())
        var discordantWithinSquare = 0
        var discordantAcrossSquares = 0
        var taps = 0
        for y in stride(from: 24, through: 72, by: 12) {
            for x in stride(from: 24, through: 72, by: 12) {
                let tap = SIMD2(x, y)
                let rect = square(around: tap, halfWidth: Self.halfWidths.last!)
                let four = await Self.fourReadbacks(rig, around: tap)
                let one = await rig.liveRegionHits(rect, around: tap)
                taps += 1
                #expect(Set(one.map(\.result.pickValue)) == Set(four.map(\.pickValue)))
                let oneRank = Dictionary(
                    uniqueKeysWithValues: one.enumerated().map { ($1.result.pickValue, $0) })
                let distances = Self.squareDistances(map, rect: rect, around: tap)
                // The four list a square's primitives in the order the square is first drawn in:
                // the squares are the primitive's area, in order.
                let areas = four.map { Self.area(squareDistance: distances[$0.pickValue]!) }
                #expect(areas == areas.sorted(), "the four list the squares in order")
                // Every pair the two orders reverse is one of two kinds, both documented.
                for (i, p) in four.enumerated() {
                    for (offset, q) in four[(i + 1)...].enumerated() {
                        guard oneRank[p.pickValue]! > oneRank[q.pickValue]! else { continue }
                        if areas[i] == areas[i + 1 + offset] {
                            discordantWithinSquare += 1  // scan order against distance order
                        } else {
                            #expect(areas[i] < areas[i + 1 + offset])
                            discordantAcrossSquares += 1  // the square's corner is farther
                        }
                    }
                }
            }
        }
        #expect(taps == 25)
        // The one-readback order is by distance; the four are coarser, so they differ somewhere.
        #expect(discordantWithinSquare + discordantAcrossSquares > 0)
    }
}

// MARK: - Heightfield bodies

@MainActor
@Suite("Nearest-first region pick over a heightfield (#275)")
struct RegionPickNearestHeightfieldTests {

    @Test("Cells come nearest first, each with its cell data, the same cells as the plain region")
    func cellsNearestFirst() async throws {
        let width = 120
        let heights = [Float](repeating: 0, count: width * width)
        let ids = (0..<(width * width)).map { UInt32($0) }
        let field = try Heightfield(width: width, height: width, heights: heights, ids: ids)
        let camera = CameraState(
            distance: 400, pivot: SIMD3(60, 60, 0), orthographicScale: 130, isOrthographic: true)
        let rig = try HeightfieldPickRig(
            bodies: [HeightfieldScene.body(field)], camera: camera, width: 256, height: 256)

        let around = SIMD2(121, 130)
        let rect = CGRect(x: 100, y: 100, width: 40, height: 40)
        let plain = await rig.region(rect)
        let hits: [RegionPickHit] = await withCheckedContinuation { continuation in
            rig.controller.performRegionPick(pixelRect: rect, around: around) {
                continuation.resume(returning: $0)
            }
        }

        #expect(plain.count > 300, "\(plain.count) distinct cells")
        #expect(hits.count == plain.count)
        #expect(Set(hits.map(\.result.pickValue)) == Set(plain.map(\.pickValue)))
        // Each hit carries its cell, and the cell's id is its index, as in a plain pick.
        #expect(hits.allSatisfy { $0.result.heightfield?.id == UInt32($0.result.triangleIndex) })
        let order = hits.map { [$0.distanceSquared, $0.pixel.y, $0.pixel.x] }
        #expect(order == order.sorted { $0.lexicographicallyPrecedes($1) })
        // The tap's own pixel is the first cell, at distance 0.
        let under = try #require(await rig.pick(around))
        #expect(hits.first?.result == under)
        #expect(hits.first?.pixel == around)
        #expect(hits.first?.distanceSquared == 0)
        // A cell is about 2 pixels across, so the farthest cell is near a corner of the square.
        let farthest = try #require(hits.last)
        #expect(farthest.distanceSquared > 15 * 15)
    }
}
