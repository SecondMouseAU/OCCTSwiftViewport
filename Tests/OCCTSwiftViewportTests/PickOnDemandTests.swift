// PickOnDemandTests.swift
// OCCTSwiftViewport
//
// The pick pass is encoded when a pick asks for it, not with every frame (#304). What it must not
// change is what a pick answers: the frame last drawn, whatever has happened since.

import Foundation
import Metal
import SwiftUI
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite("The pick pass is encoded on demand (#304)")
struct PickOnDemandTests {

    private static let width = 256
    private static let height = 192
    private static let everything = CGRect(x: 0, y: 0, width: width, height: height)

    /// What the renderer reads bodies from, so a test can change them after a frame.
    @MainActor
    private final class Model {
        var bodies: [ViewportBody]
        init(_ bodies: [ViewportBody]) { self.bodies = bodies }
    }

    @MainActor
    private struct Rig {
        let controller: ViewportController
        let renderer: ViewportRenderer
        let model: Model

        @discardableResult
        func draw() -> Bool {
            renderer.renderHeadlessBGRA(
                width: PickOnDemandTests.width, height: PickOnDemandTests.height,
                backgroundColor: ViewportConfiguration().backgroundColor) != nil
        }

        func pick(_ pixel: SIMD2<Int>) async -> PickResult? {
            await withCheckedContinuation { continuation in
                renderer.performPick(at: pixel) { continuation.resume(returning: $0) }
            }
        }

        func region() async -> [PickResult] {
            await withCheckedContinuation { continuation in
                renderer.performRegionPick(rect: PickOnDemandTests.everything) {
                    continuation.resume(returning: $0)
                }
            }
        }
    }

    private static func rig(
        _ bodies: [ViewportBody] = ViewportRenderBattery.standardBodies(),
        picking: Bool = true
    ) -> Rig? {
        var config = ViewportConfiguration(
            initialCameraState: ViewportRenderBattery.fittedCamera(
                for: ViewportRenderBattery.standardBodies()),
            lightingConfiguration: ViewportRenderBattery.lighting(ssao: false),
            showAxes: false,
            showGrid: false,
            enableTAA: false)
        config.pickingConfiguration = PickingConfiguration(isEnabled: picking)
        let controller = ViewportController(configuration: config)
        controller.showGrid = false
        controller.showAxes = false
        controller.enableTAA = false
        let model = Model(bodies)
        let binding = Binding(get: { model.bodies }, set: { model.bodies = $0 })
        guard let renderer = ViewportRenderer(controller: controller, bodies: binding) else {
            return nil
        }
        return Rig(controller: controller, renderer: renderer, model: model)
    }

    private static var arcBody: ViewportBody {
        ViewportBody(
            id: "arc", vertexData: [], indices: [], edges: [],
            arcs: [
                ViewportArc(
                    center: .zero, radius: 1.2, xAxis: SIMD3(1, 0, 0), yAxis: SIMD3(0, 1, 0))
            ],
            color: SIMD4(0.1, 0.1, 0.1, 1))
    }

    @Test("A frame encodes no pick pass, and the picks of one frame share one")
    func oncePerPickedFrame() async throws {
        guard let rig = Self.rig() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        #expect(await rig.pick(SIMD2(90, 96)) == nil, "a pick before the first frame hit")
        for _ in 0..<3 { rig.draw() }
        #expect(rig.renderer.pickPassesEncoded == 0)

        let first = try #require(await rig.pick(SIMD2(90, 96)))
        #expect(rig.renderer.pickPassesEncoded == 1)
        let again = await rig.pick(SIMD2(90, 96))
        #expect(again == first)
        #expect(!(await rig.region()).isEmpty)
        #expect(rig.renderer.pickPassesEncoded == 1)

        rig.draw()
        #expect(rig.renderer.pickPassesEncoded == 1)
        #expect(await rig.pick(SIMD2(90, 96)) == first)
        #expect(rig.renderer.pickPassesEncoded == 2)
    }

    @Test("With picking disabled a pick misses and nothing is encoded")
    func disabled() async throws {
        guard let rig = Self.rig(picking: false) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        rig.draw()
        #expect(await rig.pick(SIMD2(90, 96)) == nil)
        #expect((await rig.region()).isEmpty)
        #expect(rig.renderer.pickPassesEncoded == 0)
    }

    /// What a host can change between a frame and the pick of it.
    enum LaterChange: CaseIterable {
        case camera, bodiesRemoved, bodyMoved, geometryEdited, displayMode, pickableKinds
    }

    @Test(
        "A pick answers for the frame drawn, not for changes no frame has drawn yet",
        arguments: LaterChange.allCases)
    func answersForTheDrawnFrame(change: LaterChange) async throws {
        guard let rig = Self.rig(ViewportRenderBattery.standardBodies() + [Self.arcBody]),
            let reference = Self.rig(ViewportRenderBattery.standardBodies() + [Self.arcBody])
        else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        rig.draw()
        reference.draw()
        let expected = await reference.region()
        #expect(expected.contains { $0.bodyID == "arc" })

        switch change {
        case .camera:
            var moved = rig.controller.cameraState
            moved.pivot += SIMD3(10, 0, 0)
            rig.controller.cameraController.animateTo(moved, duration: 0)
        case .bodiesRemoved: rig.model.bodies = []
        case .bodyMoved:
            rig.model.bodies[0].transform.columns.3 += SIMD4(10, 0, 0, 0)
        case .geometryEdited:
            rig.model.bodies[0].vertexData = rig.model.bodies[0].vertexData.map { $0 * 3 }
        case .displayMode: rig.controller.displayMode = .wireframe
        case .pickableKinds: rig.controller.pickableKinds = []
        }

        #expect(await rig.region() == expected)
    }

    @Test("A pick follows each new frame")
    func followsNewFrames() async throws {
        guard let rig = Self.rig(ViewportRenderBattery.standardBodies() + [Self.arcBody]) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        var seen: [[PickResult]] = []
        for step in 0..<5 {
            var moved = rig.controller.cameraState
            moved.pivot = SIMD3(Float(step - 2) * 0.8, 0, 0)
            rig.controller.cameraController.animateTo(moved, duration: 0)
            rig.draw()
            guard let fresh = Self.rig(rig.model.bodies) else { return }
            fresh.controller.cameraController.animateTo(rig.controller.cameraState, duration: 0)
            fresh.draw()
            let picked = await rig.region()
            #expect(picked == (await fresh.region()), "step \(step)")
            #expect(rig.renderer.pickPassesEncoded == step + 1)
            seen.append(picked)
        }
        // The steps move far enough that a pick of a stale texture would be caught above.
        #expect(zip(seen, seen.dropFirst()).contains { $0 != $1 })
        // The arc buffers of two frames at most: one being drawn, one held for its picks.
        #expect(rig.renderer.arcBufferPool.allocatedCount <= 4)
    }

    @Test("A frame's pooled buffers stay out of their pools while its pick can read them")
    func frameBuffersAreLeased() async throws {
        let field = try HeightfieldScene.terrainField(width: 64, height: 64)
        guard let rig = Self.rig([HeightfieldScene.body(field), Self.arcBody]) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let arcs = rig.renderer.arcBufferPool
        let plans = rig.renderer.heightfieldCache.planPool
        rig.draw()
        // The frame has completed, so a buffer released with it would be back in its pool.
        #expect(arcs.allocatedCount > 0)
        #expect(plans.allocatedCount > 0)
        #expect(arcs.retainedBytes == 0)
        #expect(plans.retainedBytes == 0)
        rig.draw()
        // The next frame has replaced what a pick reads, so the first one's buffers are back.
        #expect(arcs.retainedBytes > 0)
        #expect(plans.retainedBytes > 0)
    }

    @Test("A leased buffer goes back when the lease and every command buffer reading it are done")
    func leases() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
            let queue = device.makeCommandQueue()
        else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let pool = FrameBufferPool(device: device)
        var lease: FrameBufferLease? = FrameBufferLease(pool: pool)
        _ = try #require(lease?.acquire(byteCount: 64))
        try autoreleasepool {
            let reader = try #require(queue.makeCommandBuffer())
            lease?.keep(until: reader)
            lease = nil
            #expect(pool.retainedBytes == 0, "back before its reader had run")
            reader.commit()
            reader.waitUntilCompleted()
        }
        #expect(pool.retainedBytes > 0, "not back once its reader had run")
    }

    @Test("The body a pick pass keeps holds none of the app's arrays, and all else")
    func keptBodyHasNoArrays() throws {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4(1, 2, 3, 1)
        var body = ViewportBody(
            id: "full", vertexData: [0, 0, 0, 0, 0, 1], indices: [0],
            edges: [[.zero, SIMD3(1, 0, 0)]], arcs: Self.arcBody.arcs, faceIndices: [1],
            edgeIndices: [2], vertices: [.zero], vertexIndices: [3], vertexColors: [.one],
            vertexColorMode: .replace, vertexColorSpace: .linear, triangleStyles: [.none],
            edgeDrawRange: 0..<1, edgeColorSpace: .linear, color: SIMD4(1, 0, 0, 1),
            roughness: 0.25, metallic: 0.75,
            material: PBRMaterial(baseColor: SIMD3(0, 1, 0)), pointRadius: 0.5,
            primitiveKind: .point, isVisible: false, isPickable: false, renderLayer: .overlay,
            pickLayer: .widget, transform: transform,
            heightfield: try HeightfieldScene.terrainField(width: 8, height: 8))
        body.edgeColors = [.one]
        body.meshPositions = [0, 0, 0]
        body.meshNormals = [0, 0, 1]

        func fields(_ body: ViewportBody) -> [(label: String, value: String, count: Int?)] {
            Mirror(reflecting: body).children.map { child in
                let mirror = Mirror(reflecting: child.value)
                return (
                    child.label ?? "?", String(describing: child.value),
                    mirror.displayStyle == .collection ? mirror.children.count : nil)
            }
        }
        let slim = body.withoutGeometryArrays
        let plain = ViewportBody(id: "plain", vertexData: [], indices: [], edges: [], color: .zero)
        #expect(fields(slim).count == fields(body).count)
        for ((kept, full), unset) in zip(zip(fields(slim), fields(body)), fields(plain)) {
            if let count = full.count {
                // A new array property has to be filled above, or this fails.
                #expect(count > 0, "\(full.label) is not filled")
                #expect(kept.count == 0, "\(kept.label) is kept")
            } else {
                // A new property has to be set above, or one the copy drops would go unseen.
                #expect(full.value != unset.value, "\(full.label) is left at its default")
                #expect(kept.value == full.value, "\(kept.label) is not copied")
            }
        }
    }
}
