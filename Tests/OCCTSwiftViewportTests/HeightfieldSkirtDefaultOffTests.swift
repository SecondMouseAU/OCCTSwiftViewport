// HeightfieldSkirtDefaultOffTests.swift
// OCCTSwiftViewport Tests
//
// A heightfield with no skirt costs and draws nothing for the skirt (#277): no wall in its plan, no
// skirt pipeline compiled, and the frame and pick map it had. That a skirt-less field draws exactly
// what it drew before the skirt existed, byte for byte, is checked across builds by
// `HeightfieldSkirtDefaultOffHashTests`; here the same field is compared with itself after a skirt
// has come and gone.

import Foundation
@preconcurrency import Metal
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite("Heightfield skirt: off by default (#277)")
struct HeightfieldSkirtDefaultOffTests {

    typealias Scene = SkirtScene

    private static let camera = CameraState(
        rotation: simd_quatf(angle: 0.4, axis: SIMD3(0, 0, 1))
            * simd_quatf(angle: 0.9, axis: SIMD3(1, 0, 0)),
        distance: 500, pivot: SIMD3(100, 100, 0))

    private static var shadowSetup: SkirtScene.Setup {
        var setup = SkirtScene.Setup(size: 256)
        setup.lighting.shadowsEnabled = true
        setup.lighting.shadowMapSize = 1024
        return setup
    }

    @Test("A skirt that comes and goes leaves the frame the field had, in both renderers")
    func frameIsTheSameAfterASkirtGoes() throws {
        let field = try HeightfieldScene.terrainField(width: 200, height: 200)
        let body = HeightfieldScene.body(field)
        for session in try Scene.sessions([body], camera: Self.camera, setup: Self.shadowSetup) {
            let before = try session.render()
            field.skirt = HeightfieldSkirt(baseHeight: -90, color: Scene.red)
            let skirted = try session.render()
            field.skirt = nil
            let after = try session.render()
            #expect(before == after, "\(session.name): the frame changed")
            #expect(
                Scene.difference(before, skirted).differing > 2000,
                "\(session.name): the skirt drew almost nothing")
        }
    }

    @Test("A field with no skirt plans no wall and compiles no skirt pipeline")
    func noSkirtBuildsNothing() throws {
        let field = try HeightfieldScene.terrainField(width: 200, height: 200)
        let body = HeightfieldScene.body(field)
        let rig = try Scene.liveRig([body], camera: Self.camera, setup: Self.shadowSetup)
        let cache = rig.renderer.heightfieldCache
        func render() throws {
            _ = try #require(
                rig.renderer.renderHeadlessBGRA(
                    width: 256, height: 256, backgroundColor: HeightfieldScene.background))
        }
        func skirtBuilt() throws -> (shaded: Bool, shadow: Bool) {
            let shaded = try #require(
                cache.pipelines(sampleCount: 1, depthFormat: .depth32Float_stencil8))
            let shadow = try #require(cache.shadowPipelineState())
            return (shaded.shaded.skirt.isBuilt, shadow.skirt.isBuilt)
        }
        try render()
        #expect(cache.states["field"]?.lastPlan != nil)
        #expect(cache.states["field"]?.lastPlan?.skirt == nil)
        var built = try skirtBuilt()
        #expect(!built.shaded && !built.shadow, "skirt pipelines compiled for a field with none")

        field.skirt = HeightfieldSkirt(baseHeight: -90)
        try render()
        let plan = try #require(cache.states["field"]?.lastPlan?.skirt)
        #expect(plan.skirt.baseHeight == -90)
        #expect(plan.drawsBase)
        #expect(plan.wallRanges.count == 4)
        built = try skirtBuilt()
        #expect(built.shaded && built.shadow, "the skirt pipelines were not used")

        // And gone again: nothing planned.
        field.skirt = nil
        try render()
        #expect(cache.states["field"]?.lastPlan?.skirt == nil)
    }

    @Test("The plan holds a wall instance for every tile on a field edge and none inside")
    func wallInstancesAreTheBoundaryTiles() throws {
        let field = try HeightfieldScene.terrainField(width: 300, height: 200)
        field.skirt = HeightfieldSkirt(baseHeight: -90)
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let options = HeightfieldScene.options(
            width: 256, height: 256,
            camera: CameraState(
                rotation: simd_quatf(angle: 0.6, axis: SIMD3(1, 0, 0)), distance: 450,
                pivot: SIMD3(150, 100, 0)))
        renderer.heightfieldForcedLevel = 0
        _ = renderer.render(bodies: [HeightfieldScene.body(field)], options: options)
        let plan = try #require(renderer.heightfieldState(forBodyID: "field")?.lastPlan)
        let skirt = try #require(plan.skirt)
        // 300 x 200 cells at level 0: 5 x 4 tiles (64 cells each, the last column and row short).
        // Edges: -X and +X one tile per tile row (4), -Y and +Y one per tile column (5).
        let counts = skirt.wallRanges.map { $0.reduce(0) { $0 + $1.count } }
        #expect(counts == [4, 4, 5, 5], "\(counts)")
        for edge in skirt.wallRanges {
            #expect(edge.dropFirst().allSatisfy { $0.count == 0 }, "forced level 0")
        }
    }
}
