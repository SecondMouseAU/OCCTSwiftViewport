// HeightfieldSkirtLiveInteractionTests.swift
// OCCTSwiftViewport Tests
//
// The skirt (#277) with two settings that arrived beside it: the nearest-first region pick (#275,
// `ViewportController.performRegionPick(pixelRect:around:completion:)`) and the live pick settings
// of a controller (#274, `ViewportController.pickableKinds`). A wall or the base is a `.face`
// primitive like any other, so a region pick returns it with `PickResult.heightfield.part` set and
// orders it by distance, and taking `.face` out of `pickableKinds` makes it a blank occluder, as it
// does the sheet.

import CoreGraphics
import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite("Heightfield skirt: region picks and live pick settings (#277, #275, #274)")
struct HeightfieldSkirtLiveInteractionTests {

    typealias Scene = SkirtScene

    private static let size = 512

    /// From in front of the -Y wall and below the block, so that one view has the wall and the
    /// base.
    private static let camera = Scene.camera(tilt: .pi / 2 + 0.6)
    private static let wallPoint = SIMD3<Float>(20.5, 0.5, 8)
    private static let basePoint = SIMD3<Float>(20.5, 60.5, 0)

    private static func pixel(_ p: SIMD3<Float>, _ camera: CameraState) -> SIMD2<Int> {
        Scene.project(p, camera: camera, size: size)
    }

    private static func rig(_ bodies: [ViewportBody], camera: CameraState) throws
        -> HeightfieldPickRig
    {
        try HeightfieldPickRig(bodies: bodies, camera: camera, width: size, height: size)
    }

    /// One more live frame, so the pick pass takes up what changed on the controller or the field.
    private static func redraw(_ rig: HeightfieldPickRig) throws {
        _ = try #require(
            rig.renderer.renderHeadlessBGRA(
                width: size, height: size, backgroundColor: HeightfieldScene.background))
    }

    private static func regionHits(
        _ rig: HeightfieldPickRig, _ rect: CGRect, around: SIMD2<Int>
    ) async -> [RegionPickHit] {
        await withCheckedContinuation { continuation in
            rig.controller.performRegionPick(pixelRect: rect, around: around) {
                continuation.resume(returning: $0)
            }
        }
    }

    // MARK: Nearest-first region pick

    @Test("A nearest-first region pick returns the walls and the base as faces, nearest first")
    func regionPickOrdersTheSkirt() async throws {
        let field = try Scene.block(top: 20, base: 0)
        let bodies = [Scene.body(field)]
        let rig = try Self.rig(bodies, camera: Self.camera)
        let whole = CGRect(x: 0, y: 0, width: Self.size, height: Self.size)
        let wallPixel = Self.pixel(Self.wallPoint, Self.camera)
        let basePixel = Self.pixel(Self.basePoint, Self.camera)

        let aroundWall = await Self.regionHits(rig, whole, around: wallPixel)
        let aroundBase = await Self.regionHits(rig, whole, around: basePixel)

        for (name, hits) in [("wall", aroundWall), ("base", aroundBase)] {
            #expect(hits.count > 100, "\(name): only \(hits.count) primitives in the frame")
            for hit in hits {
                #expect(hit.result.kind == .face, "\(name): \(hit.result.kind)")
                #expect(hit.result.bodyID == "field")
                #expect(hit.result.heightfield != nil)
                #expect(hit.result.triangleIndex == hit.result.heightfield?.cellIndex)
            }
            let parts = Set(hits.compactMap { $0.result.heightfield?.part })
            #expect(parts.isSuperset(of: [.wall, .base]), "\(name): \(parts)")
            let ordered = zip(hits, hits.dropFirst()).allSatisfy { a, b in
                (a.distanceSquared, a.pixel.y, a.pixel.x) < (
                    b.distanceSquared, b.pixel.y, b.pixel.x
                )
            }
            #expect(ordered, "\(name): not in distance order")
        }

        // The nearest primitive to a point on a wall is that wall's cell, at the point itself.
        let wall = try #require(aroundWall.first)
        #expect(wall.result.heightfield?.part == .wall)
        #expect(wall.result.heightfield?.cell == SIMD2(20, 0))
        #expect(wall.pixel == wallPixel)
        #expect(wall.distanceSquared == 0)
        // And to a point on the base, the cell above it.
        let base = try #require(aroundBase.first)
        #expect(base.result.heightfield?.part == .base)
        #expect(base.result.heightfield?.cell == SIMD2(20, 60))
        #expect(base.pixel == basePixel)

        // The same primitives as the plain region pick, which only orders them differently.
        let plain = await rig.region(whole)
        #expect(Set(plain.map(\.pickValue)) == Set(aroundWall.map(\.result.pickValue)))
        #expect(plain.count == aroundWall.count)
    }

    @Test("The headless nearest-first region pick equals the live one, skirt included")
    func regionPickHeadlessEqualsLive() async throws {
        let field = try Scene.block(top: 20, base: 0)
        let bodies = [Scene.body(field)]
        let rig = try Self.rig(bodies, camera: Self.camera)
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        var options = HeightfieldScene.options(
            width: Self.size, height: Self.size, camera: Self.camera)
        options.pickRadius = 0
        let map = try #require(renderer.renderPickMap(bodies: bodies, options: options))
        let whole = CGRect(x: 0, y: 0, width: Self.size, height: Self.size)
        let part = CGRect(x: 100, y: 150, width: 200, height: 160)
        for rect in [whole, part] {
            for around in [
                Self.pixel(Self.wallPoint, Self.camera), Self.pixel(Self.basePoint, Self.camera),
                SIMD2(-30, 600),
            ] {
                let live = await Self.regionHits(rig, rect, around: around)
                let headless = map.pickRegion(rect, around: around)
                #expect(!live.isEmpty)
                #expect(live == headless, "\(rect) around \(around)")
            }
        }
    }

    // MARK: Live pickableKinds

    @Test("Taking .face out of pickableKinds, live, makes the walls and the base blank occluders")
    func pickableKindsOnTheSkirt() async throws {
        let field = try Scene.block(top: 20, base: 0)
        // A box inside the block, behind its walls and base from this view: its corner is a
        // vertex pick, which only shows when nothing is drawn in front of it.
        let inner = pickableBox("inner", at: SIMD3(50, 50, 10), size: 6)
        let bodies = [Scene.body(field), inner]
        let rig = try Self.rig(bodies, camera: Self.camera)
        rig.controller.displayMode = .shadedWithEdges
        let wallPixel = Self.pixel(Self.wallPoint, Self.camera)
        let basePixel = Self.pixel(Self.basePoint, Self.camera)
        let cornerPixel = Self.pixel(SIMD3(47, 47, 7), Self.camera)

        // Every kind: the walls and the base are picked, and hide the box.
        try Self.redraw(rig)
        let wall = try #require(await rig.pick(wallPixel))
        #expect(wall.heightfield?.part == .wall)
        let base = try #require(await rig.pick(basePixel))
        #expect(base.heightfield?.part == .base)
        let hidden = try #require(await rig.pick(cornerPixel))
        #expect(hidden.bodyID == "field", "the box's corner is behind the skirt: \(hidden)")

        // No faces, set on the live controller: the skirt picks as a miss at the next drawn
        // frame, and still hides the box's corner, as the sheet hides what is behind it.
        rig.controller.pickableKinds = [.edge, .vertex]
        try Self.redraw(rig)
        #expect(await rig.pick(wallPixel) == nil, "a wall is a miss")
        #expect(await rig.pick(basePixel) == nil, "the base is a miss")
        #expect(await rig.pick(cornerPixel) == nil, "the skirt still hides the box")
        // The control: with no skirt nothing is in front of the corner, so it is picked.
        field.skirt = nil
        try Self.redraw(rig)
        let corner = try #require(await rig.pick(cornerPixel), "the corner, with no skirt")
        #expect(corner.bodyID == "inner")
        // The corner is where three edges and a vertex meet; whichever stamps last shows.
        #expect(corner.kind == .vertex || corner.kind == .edge, "\(corner.kind)")
        field.skirt = HeightfieldSkirt(baseHeight: 0, color: Scene.red)
        try Self.redraw(rig)
        #expect(await rig.pick(cornerPixel) == nil, "the skirt is back in front of the box")

        // And back: every kind again, the walls and the base are picked again.
        rig.controller.pickableKinds = Set(PrimitiveKind.allCases)
        try Self.redraw(rig)
        #expect(await rig.pick(wallPixel)?.heightfield?.part == .wall)
        #expect(await rig.pick(basePixel)?.heightfield?.part == .base)
    }

    @Test("With no faces pickable the sheet still hides what is under it, with or without a skirt")
    func pickableKindsLeavesTheSheetOccluding() async throws {
        let field = try Scene.block(top: 20, base: 0)
        let above = Scene.above
        // One box under the sheet, one above it, seen from the top.
        let under = pickableBox("under", at: SIMD3(50, 50, 10), size: 6)
        let over = pickableBox("over", at: SIMD3(20, 20, 30), size: 6)
        let rig = try Self.rig([Scene.body(field), under, over], camera: above)
        rig.controller.displayMode = .shadedWithEdges
        rig.controller.pickableKinds = [.vertex]
        let underPixel = Self.pixel(SIMD3(47, 47, 13), above)
        let overPixel = Self.pixel(SIMD3(17, 17, 33), above)
        for skirt in [HeightfieldSkirt(baseHeight: 0, color: Scene.red), nil] {
            field.skirt = skirt
            try Self.redraw(rig)
            let label = skirt == nil ? "no skirt" : "a skirt"
            #expect(await rig.pick(underPixel) == nil, "the sheet hides the box under it: \(label)")
            let found = try #require(await rig.pick(overPixel), "the box above it: \(label)")
            #expect(found.bodyID == "over")
            #expect(found.kind == .vertex)
        }
    }
}
