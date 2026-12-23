// HeightfieldStagingTests.swift
// OCCTSwiftViewport Tests
//
// A heightfield's first upload stages the whole field, about 5 bytes a cell. The buffer it was
// staged in must be given back once the upload has run, and a later edit of any size must still
// reach the GPU (#340).

import CoreGraphics
import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite("Heightfield staging buffers (#340)")
struct HeightfieldStagingTests {

    private static let side = 1000
    /// What one state may hold between frames: the pool's cap.
    private static let allowance = 2 * HeightfieldStaging.pooledByteLimit

    private static let view = HeightfieldUpdates.TopDown(
        pivot: SIMD3(500, 500, 0), scale: 1100, width: 256, height: 256)

    private static var options: OffscreenRenderOptions {
        HeightfieldScene.options(width: view.width, height: view.height, camera: view.camera)
    }

    /// Terrain `side` cells square; with `holes`, a block of empty cells in it.
    private static func terrain(holes: Bool) throws -> Heightfield {
        let field = try HeightfieldScene.terrainField(width: side, height: side)
        if holes {
            let region = HeightfieldRegion(x: 300, y: 420, width: 90, height: 70)
            field.replace(
                region: region,
                heights: [Float](repeating: Heightfield.emptyHeight, count: region.cellCount))
        }
        return field
    }

    /// Replaces every cell of `field`; with `holes`, some of the new cells are empty.
    private static func replaceAll(_ field: Heightfield, seed: Int, holes: Bool) {
        let region = HeightfieldRegion(x: 0, y: 0, width: field.width, height: field.height)
        var heights = HeightfieldUpdates.patch(region, seed: seed, amplitude: 60)
        if holes {
            for y in 600..<680 {
                for x in 100..<260 { heights[y * field.width + x] = Heightfield.emptyHeight }
            }
        }
        field.replace(
            region: region, heights: heights,
            attributes: HeightfieldUpdates.attributes(region, seed: seed))
        // The range only grows with edits, and the tile plan reads it: make it the one a fresh
        // field of these heights has.
        field.recomputeHeightRange()
    }

    /// Whether `a` and `b` hold the same height and attribute textures.
    private static func sameTextures(
        _ a: (renderer: OffscreenRenderer, state: HeightfieldGPU),
        _ b: (renderer: OffscreenRenderer, state: HeightfieldGPU)
    ) throws -> Bool {
        for level in 0...HeightfieldLayout.maxLevel {
            let mine = try #require(
                a.state.readLevel(level, commandQueue: a.renderer.testCommandQueue))
            let theirs = try #require(
                b.state.readLevel(level, commandQueue: b.renderer.testCommandQueue))
            guard mine.values == theirs.values else { return false }
        }
        let mine = try #require(a.state.readAttributes(commandQueue: a.renderer.testCommandQueue))
        let theirs = try #require(
            b.state.readAttributes(commandQueue: b.renderer.testCommandQueue))
        return mine == theirs
    }

    @Test(
        "The first upload's staging buffer is given back, and a later whole-field edit still uploads",
        arguments: [false, true])
    func firstUploadIsGivenBack(holes: Bool) throws {
        guard let renderer = OffscreenRenderer(), let fresh = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let field = try Self.terrain(holes: holes)
        let body = HeightfieldScene.body(field)
        _ = try #require(renderer.render(bodies: [body], options: Self.options))
        let state = try #require(renderer.heightfieldState(forBodyID: "field"))
        #expect(state.fullUploads == 1)
        #expect(state.uploadedBytes > 4 * Self.side * Self.side)
        #expect(
            state.retainedStagingBytes <= Self.allowance,
            "\(state.retainedStagingBytes) bytes of staging held after the first upload")

        // An edit of nine tiles comes from the pool and stays within its cap.
        let small = HeightfieldRegion(x: 500, y: 500, width: 130, height: 120)
        field.replace(region: small, heights: HeightfieldUpdates.patch(small, seed: 3))
        _ = try #require(renderer.render(bodies: [body], options: Self.options))
        #expect(state.retainedStagingBytes <= Self.allowance)
        #expect(state.retainedStagingBytes > 0, "the edit's buffer should be pooled")

        // Every cell again, long after the first buffer went.
        Self.replaceAll(field, seed: 11, holes: holes)
        let updated = HeightfieldScene.pixels(
            try #require(renderer.render(bodies: [body], options: Self.options)))
        #expect(state.fullUploads == 1, "the edit is in the log, so it is not a full upload")

        // The reference: a new field and a new renderer that see only the final contents.
        let copy = try HeightfieldUpdates.copy(of: field)
        let reference = HeightfieldScene.pixels(
            try #require(
                fresh.render(bodies: [HeightfieldScene.body(copy)], options: Self.options)))
        #expect(updated.pixels == reference.pixels, "the edited field does not match a fresh one")
        let freshState = try #require(fresh.heightfieldState(forBodyID: "field"))
        #expect(try Self.sameTextures((renderer, state), (fresh, freshState)))

        // Two large uploads within three updates are a run, which the fourth idle update ends.
        try Self.idle(renderer, body: body)
        #expect(state.retainedStagingBytes <= Self.allowance)
    }

    /// Draws `body` unchanged for as many updates as end a run of large uploads.
    private static func idle(_ renderer: OffscreenRenderer, body: ViewportBody) throws {
        for _ in 0...HeightfieldStaging.largeRunUpdates {
            _ = try #require(renderer.render(bodies: [body], options: options))
        }
    }

    @Test("A host that replaces the whole field every frame reuses one buffer, then gives it back")
    func recurringLargeUploadsReuseABuffer() throws {
        guard let renderer = OffscreenRenderer(), let fresh = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let field = try Self.terrain(holes: false)
        let body = HeightfieldScene.body(field)
        _ = try #require(renderer.render(bodies: [body], options: Self.options))
        let state = try #require(renderer.heightfieldState(forBodyID: "field"))
        #expect(state.largeStagingAllocations == 1)

        var last: [UInt8] = []
        for frame in 0..<6 {
            Self.replaceAll(field, seed: 20 + frame, holes: false)
            last =
                HeightfieldScene.pixels(
                    try #require(renderer.render(bodies: [body], options: Self.options))
                ).pixels
        }
        // The first upload's buffer went, the next frame's is kept, and the rest reuse it.
        #expect(state.largeStagingAllocations == 2)
        #expect(state.retainedStagingBytes > 4 * Self.side * Self.side)
        let copy = try HeightfieldUpdates.copy(of: field)
        let reference = HeightfieldScene.pixels(
            try #require(
                fresh.render(bodies: [HeightfieldScene.body(copy)], options: Self.options)))
        #expect(last == reference.pixels, "a reused staging buffer uploaded the wrong data")
        let freshState = try #require(fresh.heightfieldState(forBodyID: "field"))
        #expect(try Self.sameTextures((renderer, state), (fresh, freshState)))

        try Self.idle(renderer, body: body)
        #expect(state.retainedStagingBytes <= Self.allowance)
    }

    @Test("A pick map between two frames does not end a run of large uploads")
    func pickMapsBetweenFramesKeepTheRun() throws {
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let field = try Self.terrain(holes: false)
        let body = HeightfieldScene.body(field)
        _ = try #require(renderer.render(bodies: [body], options: Self.options))
        let state = try #require(renderer.heightfieldState(forBodyID: "field"))
        for frame in 0..<4 {
            _ = try #require(renderer.renderPickMap(bodies: [body], options: Self.options))
            Self.replaceAll(field, seed: 40 + frame, holes: false)
            _ = try #require(renderer.render(bodies: [body], options: Self.options))
        }
        #expect(state.largeStagingAllocations == 2)
    }

    @Test("Hiding the body frees the buffer a run of large uploads kept")
    func hidingTheBodyFreesTheKeptBuffer() throws {
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let field = try Self.terrain(holes: false)
        var body = HeightfieldScene.body(field)
        _ = try #require(renderer.render(bodies: [body], options: Self.options))
        let state = try #require(renderer.heightfieldState(forBodyID: "field"))
        for frame in 0..<2 {
            Self.replaceAll(field, seed: 50 + frame, holes: false)
            _ = try #require(renderer.render(bodies: [body], options: Self.options))
        }
        #expect(state.retainedStagingBytes > 4 * Self.side * Self.side)
        body.isVisible = false
        _ = try #require(renderer.render(bodies: [body], options: Self.options))
        #expect(state.retainedStagingBytes <= Self.allowance)
    }

    @Test("The live renderer gives the first upload's buffer back, and the frame still picks")
    func liveRendererGivesTheBufferBack() async throws {
        let field = try Self.terrain(holes: false)
        let body = HeightfieldScene.body(field)
        var setup = SkirtScene.Setup()
        setup.size = Self.view.width
        let rig = try SkirtScene.liveRig([body], camera: Self.view.camera, setup: setup)
        _ = try #require(
            rig.renderer.renderHeadlessBGRA(
                width: setup.size, height: setup.size,
                backgroundColor: HeightfieldScene.background))
        let state = try #require(rig.renderer.heightfieldCache.states["field"])
        #expect(state.fullUploads == 1)
        #expect(
            state.retainedStagingBytes <= Self.allowance,
            "\(state.retainedStagingBytes) bytes of staging held after the first upload")

        // The pick pass of that frame is encoded now, in a command buffer of its own (#304).
        let centre = SIMD2(setup.size / 2, setup.size / 2)
        let hit: PickResult? = await withCheckedContinuation { continuation in
            rig.renderer.performPick(at: centre) { continuation.resume(returning: $0) }
        }
        #expect(hit?.bodyID == "field")
    }

    /// Prints the Metal memory a field adds once its first frame has completed.
    ///
    /// Opt-in, as the largest field takes 80 MB of CPU memory and 104 MB of Metal memory. Run it
    /// alone: the figure is the device's whole allocation, which other suites change.
    ///
    ///   VIEWPORT_HEIGHTFIELD_MEMORY=1 swift test --filter HeightfieldStagingTests
    @Test(
        "Metal memory a field adds (VIEWPORT_HEIGHTFIELD_MEMORY)",
        .enabled(if: ProcessInfo.processInfo.environment["VIEWPORT_HEIGHTFIELD_MEMORY"] != nil),
        .serialized,
        arguments: [1000, 2000, 4000])
    func metalMemoryAdded(side: Int) throws {
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        // A small field first, so the pipelines and render targets are not counted.
        let small = try Heightfield(width: 64, height: 64)
        _ = try #require(
            renderer.render(
                bodies: [HeightfieldScene.body(small, id: "small")], options: Self.options))
        let device = try #require(renderer.heightfieldState(forBodyID: "small")).device
        let before = device.currentAllocatedSize
        let field = try Heightfield(width: side, height: side)
        // The command buffer holds what it read until it is deallocated, which is when the pool
        // it was autoreleased into drains: once per pass of the run loop in an app.
        try autoreleasepool {
            _ = try #require(
                renderer.render(bodies: [HeightfieldScene.body(field)], options: Self.options))
        }
        let added = device.currentAllocatedSize - before
        let megabytes = (Double(added) / 1_048_576 * 10).rounded() / 10
        print("HEIGHTFIELD MEMORY \(side) x \(side): \(megabytes) MB of Metal memory added")
        #expect(added > 0)
    }
}
