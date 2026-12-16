// FrameCostTests.swift
// OCCTSwiftViewport Tests
//
// What a frame costs, counted in things that do not depend on the machine (#334): the render
// passes a frame encodes, the draws in each, whether a view that has nothing new encodes anything,
// and the Metal bytes a body holds. The epic these belong to (#333) changes the cost of a frame,
// and each change should show up here as a number that moved, with its issue, rather than only as
// a time on one machine. A change that is meant to move a figure updates it in the same pull
// request; one that is not meant to has found something.
//
// Timings are not asserted anywhere: `Examples/PowerBench`'s `baseline` plan takes those.

import Foundation
import Metal
import SwiftUI
import Testing
import simd

@testable import OCCTSwiftViewport

/// A renderer and off-screen targets, encoding frames of a fixed scene.
@MainActor
struct FrameCostRig {
    static let width = 320
    static let height = 200

    let controller: ViewportController
    let renderer: ViewportRenderer
    let targets: HeadlessRenderTargets
    private let box: BodiesBox

    /// The default configuration, the camera fitted to `bodies`, then `configure`.
    init?(
        bodies: [ViewportBody] = FrameCostRig.scene(),
        configure: (inout ViewportConfiguration) -> Void = { _ in }
    ) {
        var configuration = ViewportController.defaultConfiguration
        configuration.initialCameraState = ViewportRenderBattery.fittedCamera(for: bodies)
        configure(&configuration)
        let controller = ViewportController(configuration: configuration)
        let box = BodiesBox(bodies)
        guard let renderer = ViewportRenderer(controller: controller, bodies: box.binding)
        else { return nil }
        let targets = HeadlessRenderTargets(device: renderer.metalDevice)
        guard
            targets.ensure(
                width: Self.width, height: Self.height, sampleCount: renderer.pipelineSampleCount)
        else { return nil }
        self.controller = controller
        self.renderer = renderer
        self.targets = targets
        self.box = box
    }

    /// A box and a sphere standing on a slab: three bodies, shadows and all.
    static func scene() -> [ViewportBody] { ViewportRenderBattery.shadowBodies() }

    /// What the next `frames` frames encode, one census each, with the GPU finished.
    func census(frames: Int = 1) throws -> [FrameCensus] {
        let probe = try FrameCostProbe.start(on: renderer.renderCommandQueue)
        for _ in 0..<frames { encode(probe: probe) }
        let result = probe.end()
        waitForGPU()
        return result
    }

    func encode(probe: MetalFrameProbe? = nil) {
        probe?.markFrame(finalColor: targets.resolveTexture)
        guard
            let pass = targets.makeMainPassDescriptor(
                clearColor: MTLClearColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1)),
            let resolve = targets.resolveTexture
        else { return }
        renderer.encodeFrame(
            into: FrameRenderTargets(
                mainPassDescriptor: pass, finalColorTexture: resolve,
                size: CGSize(width: Self.width, height: Self.height), presentable: nil))
    }

    func waitForGPU() {
        guard let buffer = renderer.renderCommandQueue.makeCommandBuffer() else { return }
        buffer.commit()
        buffer.waitUntilCompleted()
    }
}

/// The probe, installed on first use and left in place: a test that runs beside others changes
/// nothing for them, because the probe looks at one queue only.
enum FrameCostProbe {
    private static let installed: Bool = {
        guard let device = MTLCreateSystemDefaultDevice() else { return false }
        return MetalFrameProbe.shared.install(device: device, countDraws: true)
    }()

    @MainActor
    static func start(on queue: MTLCommandQueue) throws -> MetalFrameProbe {
        try #require(installed, "the encoder methods of this Metal build could not be probed")
        MetalFrameProbe.shared.begin(queue: queue)
        return MetalFrameProbe.shared
    }
}

@MainActor
@Suite("Frame cost, counted (#334)", .serialized)
struct FrameCostTests {

    // MARK: Passes and draws

    @Test("The probe forgets an encoder when it ends, so a reused address is not credited")
    func probeForgetsEndedEncoders() throws {
        let rig = try #require(FrameCostRig(), "Metal device unavailable")
        rig.encode()
        rig.waitForGPU()
        let probe = try FrameCostProbe.start(on: rig.renderer.renderCommandQueue)
        rig.encode(probe: probe)
        let tracked = probe.trackedEncoderCount
        let frames = probe.end()
        rig.waitForGPU()
        #expect(frames.count == 1)
        #expect(frames.first.map { $0.draws > 0 } == true, "the frame did draw")
        #expect(tracked == 0, "every encoder of the frame had ended, so none is still credited")
    }

    @Test("A default frame encodes six render passes and nothing else")
    func passesPerFrame() throws {
        let rig = try #require(FrameCostRig(), "Metal device unavailable")
        rig.encode()
        rig.waitForGPU()
        let frames = try rig.census(frames: 3)
        for frame in frames {
            #expect(
                frame.names == [
                    "shadow map", "main", "depth prepass", "ssao", "ssao blur", "composite",
                ])
            #expect(frame.computeEncoders == 0)
            #expect(frame.blitEncoders == 0)
        }
    }

    @Test("The draws of each pass of a default frame")
    func drawsPerFrame() throws {
        let rig = try #require(FrameCostRig(), "Metal device unavailable")
        rig.encode()
        rig.waitForGPU()
        let frame = try #require(rig.census().first)
        let draws = Dictionary(uniqueKeysWithValues: frame.passes.map { ($0.name, $0.draws) })
        #expect(draws["shadow map"] == 3, "one for each body")
        #expect(draws["main"] == 9, "one for each body, and six for the grid and the axes")
        #expect(draws["depth prepass"] == 3, "one for each body")
        #expect(draws["ssao"] == 1)
        #expect(draws["ssao blur"] == 1)
        #expect(draws["composite"] == 1)
        #expect(frame.draws == 18)
    }

    @Test("Each body adds a draw to the shadow map, the main pass and the depth prepass")
    func drawsPerBody() throws {
        func draws(bodies: Int) throws -> Int {
            let scene = (0..<bodies).map { index -> ViewportBody in
                var box = ViewportBody.box(id: "box-\(index)", width: 1, height: 1, depth: 1)
                box.transform.columns.3 = SIMD4(Float(index) * 2, 0, 0, 1)
                return box
            }
            let rig = try #require(FrameCostRig(bodies: scene), "Metal device unavailable")
            rig.encode()
            rig.waitForGPU()
            return try #require(rig.census().first).draws
        }
        #expect(try draws(bodies: 4) - draws(bodies: 1) == 3 * 3)
    }

    @Test("A frame with no shadows, no occlusion and no silhouettes is the main pass alone")
    func effectsOff() throws {
        let rig = try #require(
            FrameCostRig {
                $0.lightingConfiguration.shadowsEnabled = false
                $0.lightingConfiguration.enableSSAO = false
                $0.enableSilhouettes = false
            }, "Metal device unavailable")
        rig.encode()
        rig.waitForGPU()
        let frame = try #require(rig.census().first)
        #expect(frame.names == ["main"])
    }

    // MARK: Nothing changed

    @Test("A view with nothing new encodes no render pass, compute or blit")
    func stillViewEncodesNothing() throws {
        let viewport = try DrawingViewport.settled()
        let probe = try FrameCostProbe.start(on: viewport.renderer.renderCommandQueue)
        probe.markFrame(finalColor: nil)
        for _ in 0..<60 { #expect(!viewport.tick()) }
        let frames = probe.end()
        #expect(frames == [FrameCensus()])
    }

    // MARK: Metal memory

    @Test("A body holds 24 bytes a vertex, 12 a triangle and 264 an edge segment")
    func bytesPerBody() throws {
        let device = try #require(MTLCreateSystemDefaultDevice(), "Metal device unavailable")
        let rings = (0..<10).map { ring in
            (0...32).map { step -> SIMD3<Float> in
                let angle = Float(step) / 32 * 2 * .pi
                return SIMD3(cos(angle), sin(angle), Float(ring) * 0.1)
            }
        }
        var body = ViewportBody.sphere(id: "fixed", radius: 1, segments: 64, rings: 32)
        body.edges = rings
        let vertices = body.vertexData.count / 6
        let triangles = body.indices.count / 3
        let segments = 10 * 32
        #expect(vertices == 65 * 33)
        #expect(triangles == 64 * 32 * 2)

        // The buffers `ViewportRenderer.ensureBuffers` and `OffscreenRenderer` build for a mesh body
        // with edges, from the same functions they call.
        let mesh = RendererSharedBuffers.makeMeshBuffers(device: device, body: body)
        let native = RendererSharedBuffers.makeEdgeBuffer(
            device: device,
            edgeVertices: RendererSharedBuffers.nativeEdgeLineVertices(from: body.edges))
        let quad = RendererSharedBuffers.makeEdgeBuffer(
            device: device,
            edgeVertices: RendererSharedBuffers.quadEdgeLineVertices(from: body.edges))
        #expect(mesh.vertexBuffer?.length == vertices * 24)
        #expect(mesh.indexBuffer?.length == triangles * 12)
        #expect(native?.length == segments * 48, "two vertices of six floats a segment")
        #expect(quad?.length == segments * 216, "six vertices of nine floats a segment")
        let total = [mesh.vertexBuffer, mesh.indexBuffer, native, quad].compactMap { $0?.length }
            .reduce(0, +)
        #expect(total == vertices * 24 + triangles * 12 + segments * 264)
    }
}

/// Writing a setting the value it already has (#337).
///
/// Every one of these raises the redraw signal today, so the view draws a frame for a picture that
/// has not changed. A host that does it on each mouse move keeps the viewport drawing.
@MainActor
@Suite("Writing a setting its current value (#337)", .serialized)
struct SameValueWriteTests {

    enum Write: String, CaseIterable, Sendable {
        case hoveredBodyID, selectedBodyIDs, displayMode, lightingConfiguration, clipPlanes
        case measurementMode, cameraToItsOwnState

        @MainActor
        func apply(to controller: ViewportController) {
            switch self {
            case .hoveredBodyID: controller.hoveredBodyID = controller.hoveredBodyID
            case .selectedBodyIDs: controller.selectedBodyIDs = controller.selectedBodyIDs
            case .displayMode: controller.displayMode = controller.displayMode
            case .lightingConfiguration:
                controller.lightingConfiguration = controller.lightingConfiguration
            case .clipPlanes: controller.clipPlanes = controller.clipPlanes
            case .measurementMode: controller.measurementMode = controller.measurementMode
            case .cameraToItsOwnState:
                controller.cameraController.animateTo(controller.cameraState, duration: 0)
            }
        }
    }

    @Test("A write that changes nothing draws no frame", arguments: Write.allCases)
    func sameValue(write: Write) throws {
        let viewport = try DrawingViewport.settled()
        write.apply(to: viewport.controller)
        // Remove this wrapper when #337 is fixed: the test then fails with "known issue not
        // recorded" until it is gone.
        withKnownIssue("#337: the write raises the redraw signal although nothing changed") {
            #expect(!viewport.tick(), "\(write)")
        }
    }
}
