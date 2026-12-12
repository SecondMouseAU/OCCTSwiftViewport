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
        for step in 0..<5 {
            var moved = rig.controller.cameraState
            moved.pivot = SIMD3(Float(step) * 0.15, 0, 0)
            rig.controller.cameraController.animateTo(moved, duration: 0)
            rig.draw()
            guard let fresh = Self.rig(rig.model.bodies) else { return }
            fresh.controller.cameraController.animateTo(rig.controller.cameraState, duration: 0)
            fresh.draw()
            let picked = await rig.region()
            #expect(picked == (await fresh.region()), "step \(step)")
            #expect(picked.contains { $0.bodyID == "arc" }, "step \(step)")
        }
        // The arc buffers of two frames at most: one set being drawn, one held for its picks.
        #expect(rig.renderer.arcBufferPool.allocatedCount <= 4)
    }

    @Test("A held buffer is not handed out until the next frame has completed")
    func heldBuffers() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
            let queue = device.makeCommandQueue()
        else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let pool = FrameBufferPool(device: device)
        let first = try #require(pool.acquire(byteCount: 64))
        pool.hold(first)
        let second = try #require(pool.acquire(byteCount: 64))
        #expect(second !== first)

        let nextFrame = try #require(queue.makeCommandBuffer())
        pool.releaseHeld(after: nextFrame)
        let third = try #require(pool.acquire(byteCount: 64))
        #expect(third !== first)
        nextFrame.commit()
        nextFrame.waitUntilCompleted()
        #expect(try #require(pool.acquire(byteCount: 64)) === first)
    }

    @Test("The body a pick pass keeps holds none of the app's arrays")
    func keptBodyHasNoArrays() {
        var body = ViewportBody(
            id: "full", vertexData: [0, 0, 0, 0, 0, 1], indices: [0],
            edges: [[.zero, SIMD3(1, 0, 0)]], arcs: Self.arcBody.arcs, faceIndices: [1],
            edgeIndices: [2], vertices: [.zero], vertexIndices: [3], vertexColors: [.one],
            triangleStyles: [.none], color: SIMD4(1, 0, 0, 1))
        body.edgeColors = [.one]
        body.meshPositions = [0, 0, 0]
        body.meshNormals = [0, 0, 1]

        func arrays(_ body: ViewportBody) -> [(label: String, count: Int)] {
            Mirror(reflecting: body).children.compactMap { child in
                let mirror = Mirror(reflecting: child.value)
                guard mirror.displayStyle == .collection else { return nil }
                return (child.label ?? "?", mirror.children.count)
            }
        }
        // A new array property has to be filled above, or this fails.
        for array in arrays(body) { #expect(array.count > 0, "\(array.label) is not filled") }
        let slim = body.withoutGeometryArrays
        #expect(arrays(slim).count == arrays(body).count)
        for array in arrays(slim) { #expect(array.count == 0, "\(array.label) is kept") }
        #expect(slim.id == body.id)
        #expect(slim.color == body.color)
    }
}
