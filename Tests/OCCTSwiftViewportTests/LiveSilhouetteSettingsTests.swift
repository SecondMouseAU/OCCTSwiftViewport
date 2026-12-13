// LiveSilhouetteSettingsTests.swift
// OCCTSwiftViewport Tests
//
// `ViewportController.enableSilhouettes`, `silhouetteThickness` and `silhouetteIntensity` (issue
// #288): the silhouette settings a host can change after the controller exists, as a visual
// "outline the model" toggle. Both renderers read them each frame, and
// `OffscreenRenderOptions(matching:)` copies the live values. As in `LiveGridSettingsTests`, the
// reference for each pixel check is a controller created with the value in its configuration,
// which is how the setting worked before: a live change must draw the same bytes, and changing
// back must draw what the controller drew at the start.
//
// Turning silhouettes on after creation needs nothing the renderer allocates at creation: the
// composite pipeline and the depth prepass pipelines are built unconditionally, and the
// single-sample colour and depth the composite reads are made on the first frame that runs it.
// The tests that start with silhouettes (and SSAO) off draw a frame first, so that the composite
// has never run when the setting turns on.

import CoreGraphics
import Foundation
import Metal
import MetalKit
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite("Silhouette settings change on a live controller (#288)")
struct LiveSilhouetteSettingsTests {

    static let width = ViewportRenderBattery.width
    static let height = ViewportRenderBattery.height
    static let bodies = ViewportRenderBattery.standardBodies()

    /// What a test changes. `thickness` and `intensity` start with silhouettes on, since they
    /// have nothing to show otherwise.
    enum Change: CaseIterable, CustomStringConvertible {
        case turnOn, turnOff, thickness, intensity

        var description: String {
            switch self {
            case .turnOn: "enableSilhouettes off to on"
            case .turnOff: "enableSilhouettes on to off"
            case .thickness: "silhouetteThickness"
            case .intensity: "silhouetteIntensity"
            }
        }

        /// The configuration the controller starts from.
        func start(_ base: ViewportConfiguration) -> ViewportConfiguration {
            var config = base
            config.enableSilhouettes = self != .turnOn
            return config
        }

        @MainActor
        func apply(to controller: ViewportController) {
            switch self {
            case .turnOn: controller.enableSilhouettes = true
            case .turnOff: controller.enableSilhouettes = false
            case .thickness: controller.silhouetteThickness = 2.5
            case .intensity: controller.silhouetteIntensity = 0.2
            }
        }

        /// The configuration the same change makes when it is there from the start.
        func applied(to base: ViewportConfiguration) -> ViewportConfiguration {
            var config = start(base)
            switch self {
            case .turnOn: config.enableSilhouettes = true
            case .turnOff: config.enableSilhouettes = false
            case .thickness: config.silhouetteThickness = 2.5
            case .intensity: config.silhouetteIntensity = 0.2
            }
            return config
        }

        @MainActor
        func reset(on controller: ViewportController, to start: ViewportConfiguration) {
            controller.enableSilhouettes = start.enableSilhouettes
            controller.silhouetteThickness = start.silhouetteThickness
            controller.silhouetteIntensity = start.silhouetteIntensity
        }
    }

    private static func lighting(ssao: Bool) -> LightingConfiguration {
        ViewportRenderBattery.lighting(ssao: ssao)
    }

    private static func configuration(
        ssao: Bool = false, mode: DisplayMode = .shaded
    ) -> ViewportConfiguration {
        var config = ViewportConfiguration(
            initialCameraState: ViewportRenderBattery.fittedCamera(for: bodies),
            displayMode: mode,
            lightingConfiguration: lighting(ssao: ssao),
            showAxes: false,
            showGrid: false,
            enableTAA: false)
        config.silhouetteThickness = 1
        config.silhouetteIntensity = 0.7
        return config
    }

    private static func made(
        _ configuration: ViewportConfiguration
    ) -> (controller: ViewportController, renderer: ViewportRenderer)? {
        let controller = ViewportController(configuration: configuration)
        controller.showGrid = false
        controller.showAxes = false
        controller.enableTAA = configuration.enableTAA
        guard let renderer = ViewportRenderer(controller: controller, bodies: .constant(bodies))
        else { return nil }
        return (controller, renderer)
    }

    private static func frame(_ renderer: ViewportRenderer, frames: Int = 1) -> [UInt8]? {
        renderer.renderHeadlessBGRA(
            width: width, height: height,
            backgroundColor: ViewportConfiguration().backgroundColor, frameCount: frames)
    }

    private static func offscreenPixels(
        _ controller: ViewportController, renderer: OffscreenRenderer
    ) throws -> [UInt8] {
        var options = OffscreenRenderOptions(matching: controller, width: width, height: height)
        options.appearance = .light
        let image = try #require(renderer.render(bodies: bodies, options: options))
        return GridAxisRenderingTests.readBGRA(image)
    }

    private static func differingPixels(_ a: [UInt8], _ b: [UInt8]) -> Int {
        ViewportRenderBattery.compare(a, b).differingPixels
    }

    // MARK: The settings

    @Test("The controller starts from its configuration, which stays as it was created")
    func seededFromConfiguration() {
        let defaults = ViewportController()
        let cad = ViewportController.defaultConfiguration
        #expect(defaults.enableSilhouettes == cad.enableSilhouettes)
        #expect(defaults.silhouetteThickness == cad.silhouetteThickness)
        #expect(defaults.silhouetteIntensity == cad.silhouetteIntensity)

        var config = ViewportConfiguration()
        config.enableSilhouettes = false
        config.silhouetteThickness = 2.5
        config.silhouetteIntensity = 0.25
        let controller = ViewportController(configuration: config)
        #expect(controller.enableSilhouettes == false)
        #expect(controller.silhouetteThickness == 2.5)
        #expect(controller.silhouetteIntensity == 0.25)

        controller.enableSilhouettes = true
        controller.silhouetteThickness = 1
        controller.silhouetteIntensity = 1
        #expect(controller.configuration.enableSilhouettes == false)
        #expect(controller.configuration.silhouetteThickness == 2.5)
        #expect(controller.configuration.silhouetteIntensity == 0.25)
    }

    @Test("OffscreenRenderOptions(matching:) copies the live silhouette settings")
    func matchingCopiesLiveValues() {
        var config = ViewportConfiguration()
        config.enableSilhouettes = true
        config.silhouetteThickness = 1
        config.silhouetteIntensity = 0.7
        let controller = ViewportController(configuration: config)
        let created = OffscreenRenderOptions(matching: controller, width: 32, height: 32)
        #expect(created.enableSilhouettes && created.silhouetteThickness == 1)
        #expect(created.silhouetteIntensity == 0.7)

        controller.enableSilhouettes = false
        controller.silhouetteThickness = 3
        controller.silhouetteIntensity = 0.1
        let live = OffscreenRenderOptions(matching: controller, width: 32, height: 32)
        #expect(live.enableSilhouettes == false)
        #expect(live.silhouetteThickness == 3)
        #expect(live.silhouetteIntensity == 0.1)
    }

    // MARK: What is drawn, live

    @Test(
        "The live frame follows each setting: the bytes equal a controller created with it",
        arguments: Change.allCases, [false, true])
    func liveFrameFollowsSetting(change: Change, ssao: Bool) throws {
        let start = change.start(Self.configuration(ssao: ssao))
        guard let live = Self.made(start) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let before = try #require(Self.frame(live.renderer))

        change.apply(to: live.controller)
        let changed = try #require(Self.frame(live.renderer))
        #expect(changed != before, "\(change), ssao \(ssao): the frame did not change")

        let created = try #require(Self.made(change.applied(to: Self.configuration(ssao: ssao))))
        #expect(
            changed == Self.frame(created.renderer),
            "\(change), ssao \(ssao): a live change draws differently from a controller created with it"
        )

        change.reset(on: live.controller, to: start)
        #expect(
            Self.frame(live.renderer) == before,
            "\(change), ssao \(ssao): put back, the frame differs from the start")
    }

    @Test("Turning silhouettes on draws edge pixels and leaves the background alone")
    func turnOnOnlyAddsOutlines() throws {
        // SSAO off, so the composite is silhouettes alone. What it adds is the outline colour at
        // depth steps; the background (depth at the far plane) is returned as it was.
        var on = Self.configuration()
        on.enableSilhouettes = true
        guard let live = Self.made(on) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let withEdges = try #require(Self.frame(live.renderer))
        live.controller.enableSilhouettes = false
        let without = try #require(Self.frame(live.renderer))

        let differing = Self.differingPixels(withEdges, without)
        #expect(differing > 20, "silhouettes drew only \(differing) pixels")
        #expect(differing < Self.width * Self.height / 4, "silhouettes changed \(differing) pixels")
        // The corner pixel is background in both.
        #expect(Array(withEdges[0..<4]) == Array(without[0..<4]))
    }

    @Test("Where the composite does not run (wireframe), the settings change nothing")
    func wireframeIgnoresSettings() throws {
        let off = Self.configuration(mode: .wireframe)
        var on = off
        on.enableSilhouettes = true
        guard let live = Self.made(on) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let withSilhouettes = try #require(Self.frame(live.renderer))
        live.controller.enableSilhouettes = false
        #expect(Self.frame(live.renderer) == withSilhouettes)
        live.controller.enableSilhouettes = true
        live.controller.silhouetteThickness = 3
        live.controller.silhouetteIntensity = 1
        #expect(Self.frame(live.renderer) == withSilhouettes)

        // And back in a mode that has surfaces, on the same renderer, they show.
        live.controller.displayMode = .shaded
        let shaded = try #require(Self.frame(live.renderer))
        live.controller.enableSilhouettes = false
        #expect(Self.differingPixels(shaded, try #require(Self.frame(live.renderer))) > 20)
    }

    @Test(
        "Silhouettes toggled on a live view with TAA on draw what a controller created with them does"
    )
    func toggleWithTAA() throws {
        var config = Self.configuration()
        config.enableTAA = true
        var on = config
        on.enableSilhouettes = true
        var off = config
        off.enableSilhouettes = false
        guard let live = Self.made(off), let created = Self.made(on) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        // Any change of the picture starts the TAA history again (#305), so the frames after the
        // toggle are the frames a controller created with silhouettes draws from its first.
        _ = Self.frame(live.renderer, frames: 3)
        live.controller.enableSilhouettes = true
        let toggled = try #require(Self.frame(live.renderer, frames: 4))
        let reference = try #require(Self.frame(created.renderer, frames: 4))
        #expect(toggled == reference)
        live.controller.enableSilhouettes = false
        let passThrough = try #require(Self.frame(live.renderer, frames: 1))
        #expect(Self.differingPixels(passThrough, reference) > 20)
    }

    private static func depthOfFieldAlone() -> ViewportConfiguration {
        var config = configuration()
        config.enableSilhouettes = false
        config.dofAperture = 0.5
        config.dofFocalDistance = 1
        return config
    }

    @Test("Depth of field runs the composite by itself, with SSAO and silhouettes off (#295)")
    func depthOfFieldRunsTheComposite() throws {
        let config = Self.depthOfFieldAlone()
        guard let live = Self.made(config) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let plain = try #require(Self.frame(live.renderer))
        live.controller.enableDepthOfField = true
        let blurred = try #require(Self.frame(live.renderer))
        #expect(Self.differingPixels(blurred, plain) > 200, "depth of field did not show")

        var on = config
        on.enableDepthOfField = true
        let created = try #require(Self.made(on))
        #expect(Self.frame(created.renderer) == blurred)

        // It applies depth of field and nothing else: with no blur radius the composite hands
        // back the frame it was given, so it darkened nothing and outlined nothing.
        live.controller.dofMaxBlurRadius = 0
        #expect(Self.frame(live.renderer) == plain, "the composite added more than depth of field")

        live.controller.dofMaxBlurRadius = config.dofMaxBlurRadius
        #expect(Self.frame(live.renderer) == blurred)
        live.controller.enableDepthOfField = false
        #expect(Self.frame(live.renderer) == plain)
    }

    @Test(
        "Depth of field draws nothing where the display mode runs no composite",
        arguments: [DisplayMode.wireframe, .unlit])
    func depthOfFieldNeedsSurfaces(mode: DisplayMode) throws {
        var config = Self.depthOfFieldAlone()
        config.displayMode = mode
        guard let live = Self.made(config) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let plain = try #require(Self.frame(live.renderer))
        live.controller.enableDepthOfField = true
        #expect(Self.frame(live.renderer) == plain)
    }

    /// One frame through an off-screen `MTKView`, as `draw(in:)` hands the renderer its descriptor
    /// and drawable texture, read back from the drawable.
    private static func viewFrames(
        _ pair: (controller: ViewportController, renderer: ViewportRenderer), view: MTKView,
        frames: Int = 1
    ) -> [UInt8]? {
        var last: [UInt8]?
        for _ in 0..<frames {
            guard let drawable = view.currentDrawable,
                let descriptor = view.currentRenderPassDescriptor
            else { return nil }
            pair.renderer.encodeFrame(
                into: FrameRenderTargets(
                    mainPassDescriptor: descriptor, finalColorTexture: drawable.texture,
                    size: view.drawableSize, presentable: nil))
            let bytesPerRow = width * 4
            let byteCount = bytesPerRow * height
            guard
                let buffer = pair.renderer.metalDevice.makeBuffer(
                    length: byteCount, options: .storageModeShared),
                let commandBuffer = pair.renderer.renderCommandQueue.makeCommandBuffer(),
                let blit = commandBuffer.makeBlitCommandEncoder()
            else { return nil }
            blit.copy(
                from: drawable.texture, sourceSlice: 0, sourceLevel: 0,
                sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                sourceSize: MTLSize(width: width, height: height, depth: 1),
                to: buffer, destinationOffset: 0, destinationBytesPerRow: bytesPerRow,
                destinationBytesPerImage: byteCount)
            blit.endEncoding()
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            let raw = buffer.contents().bindMemory(to: UInt8.self, capacity: byteCount)
            last = Array(UnsafeBufferPointer(start: raw, count: byteCount))
        }
        return last
    }

    private static func offscreenView(for renderer: ViewportRenderer) -> MTKView {
        let view = MTKView(
            frame: CGRect(x: 0, y: 0, width: width, height: height), device: renderer.metalDevice)
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float_stencil8
        view.sampleCount = renderer.pipelineSampleCount
        view.framebufferOnly = false
        view.drawableSize = CGSize(width: width, height: height)
        let background = ViewportConfiguration().backgroundColor
        view.clearColor = MTLClearColor(
            red: Double(background.x), green: Double(background.y), blue: Double(background.z),
            alpha: Double(background.w))
        return view
    }

    @Test(
        "A running MTKView follows the toggle: the composite's redirected resolve does not stick",
        arguments: [false, true])
    func liveViewFollowsToggle(startsOn: Bool) throws {
        // The composite points the main pass's resolve at its own texture, on the descriptor the
        // view gave the frame. Turning silhouettes off must send the next frame's resolve to the
        // drawable again, and on must send it to the composite and back out to the drawable.
        var start = Self.configuration()
        start.enableSilhouettes = startsOn
        var other = start
        other.enableSilhouettes = !startsOn
        guard let live = Self.made(start), let reference = Self.made(other) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let view = Self.offscreenView(for: live.renderer)
        guard view.currentDrawable != nil else {
            Issue.record("an off-screen MTKView gave no drawable; skipping")
            return
        }
        let referenceView = Self.offscreenView(for: reference.renderer)
        let before = try #require(Self.viewFrames(live, view: view, frames: 2))
        let expected = try #require(Self.viewFrames(reference, view: referenceView, frames: 2))
        #expect(before != expected, "premise: the two settings draw differently in the view")

        live.controller.enableSilhouettes = !startsOn
        #expect(Self.viewFrames(live, view: view, frames: 2) == expected)
        live.controller.enableSilhouettes = startsOn
        #expect(Self.viewFrames(live, view: view, frames: 2) == before)
    }

    @Test("A controller whose silhouette settings are only rewritten draws the same bytes")
    func unchangedIsUnchanged() throws {
        let base = Self.configuration()
        let untouched = try #require(Self.made(base))
        let rewritten = try #require(Self.made(base))
        rewritten.controller.enableSilhouettes = base.enableSilhouettes
        rewritten.controller.silhouetteThickness = base.silhouetteThickness
        rewritten.controller.silhouetteIntensity = base.silhouetteIntensity
        let first = try #require(Self.frame(untouched.renderer))
        #expect(first == Self.frame(rewritten.renderer))
        // The comparison means something: silhouettes are on screen at the defaults.
        var off = base
        off.enableSilhouettes = false
        let none = try #require(Self.made(off))
        #expect(Self.differingPixels(first, try #require(Self.frame(none.renderer))) > 20)
    }

    // MARK: What is drawn, offscreen

    @Test(
        "The headless render of matching options follows each setting too",
        arguments: Change.allCases, [false, true])
    func offscreenFollowsSetting(change: Change, ssao: Bool) throws {
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let start = change.start(Self.configuration(ssao: ssao))
        let controller = ViewportController(configuration: start)
        let before = try Self.offscreenPixels(controller, renderer: renderer)

        change.apply(to: controller)
        let changed = try Self.offscreenPixels(controller, renderer: renderer)
        #expect(changed != before, "\(change), ssao \(ssao): the offscreen frame did not change")

        let created = ViewportController(
            configuration: change.applied(to: Self.configuration(ssao: ssao)))
        #expect(changed == (try Self.offscreenPixels(created, renderer: renderer)))

        change.reset(on: controller, to: start)
        #expect(try Self.offscreenPixels(controller, renderer: renderer) == before)
    }
}
