// LowPowerModeResponseTests.swift
// OCCTSwiftViewport Tests
//
// The Low Power Mode response (issue #290). The power state is injected, so nothing here depends
// on the machine's own. The reference for each pixel check is a controller out of Low Power Mode
// whose configuration has the response's levers set by hand: under the response a viewport must
// draw the same bytes, and out of it what it drew before. One test pins the default response's
// values; the rest read them from `LowPowerModeResponse.default`.

import Foundation
import Metal
import MetalKit
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite("Low Power Mode caps the live view (#290)")
struct LowPowerModeResponseTests {

    typealias Scene = LiveQualityScene

    /// The configuration with the response's levers set as a host would set them itself.
    private static func applying(
        _ response: LowPowerModeResponse, to configuration: ViewportConfiguration
    ) -> ViewportConfiguration {
        var config = configuration
        let disabled = response.disabledEffects
        if disabled.contains(.shadows) { config.lightingConfiguration.shadowsEnabled = false }
        if disabled.contains(.ambientOcclusion) { config.lightingConfiguration.enableSSAO = false }
        if disabled.contains(.silhouettes) { config.enableSilhouettes = false }
        if disabled.contains(.temporalAntiAliasing) { config.enableTAA = false }
        if disabled.contains(.depthOfField) { config.enableDepthOfField = false }
        if let quality = response.maximumRenderingQuality {
            config.renderingQuality = config.renderingQuality.capped(at: quality)
        }
        if let factor = response.maximumTessellationFactor {
            config.tessellationMaxFactor = min(config.tessellationMaxFactor, factor)
        }
        return config
    }

    // MARK: The settings

    @Test("A viewport has the default response, and a configuration can change or remove it")
    func seededFromConfiguration() {
        #expect(ViewportConfiguration().lowPowerModeResponse == .default)
        #expect(ViewportController.defaultConfiguration.lowPowerModeResponse == .default)
        #expect(ViewportController().lowPowerModeResponse == .default)
        // The decided default: what a viewport that says nothing gives up.
        #expect(
            LowPowerModeResponse.default
                == LowPowerModeResponse(
                    maximumFramesPerSecond: 30, maximumRenderingQuality: .standard,
                    maximumTessellationFactor: nil,
                    disabledEffects: [.shadows, .ambientOcclusion]))

        let own = LowPowerModeResponse(maximumFramesPerSecond: 48, disabledEffects: [.silhouettes])
        let custom = ViewportConfiguration(lowPowerModeResponse: own)
        #expect(ViewportController(configuration: custom).lowPowerModeResponse == own)
        let optedOut = ViewportConfiguration(lowPowerModeResponse: nil)
        #expect(ViewportController(configuration: optedOut).lowPowerModeResponse == nil)
    }

    @Test("The system power state is ProcessInfo's, announced on the default notification center")
    func systemSource() {
        let system = SystemPowerState.system
        #expect(system.isLowPowerModeEnabled() == ProcessInfo.processInfo.isLowPowerModeEnabled)
        #expect(system.notificationCenter() === NotificationCenter.default)
        #expect(
            ViewportController().isLowPowerModeEnabled
                == ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    @Test("The controller follows the power notification, posted off the main thread")
    func followsNotification() async {
        let power = FakePowerState()
        let controller = ViewportController(
            configuration: ViewportConfiguration(), powerState: power.source)
        #expect(!controller.isLowPowerModeEnabled)
        #expect(controller.activeLowPowerModeResponse == nil)

        var changes = 0
        let observation = controller.objectWillChange.sink { changes += 1 }
        await power.setLowPower(true)
        #expect(controller.isLowPowerModeEnabled)
        #expect(controller.activeLowPowerModeResponse == .default)
        #expect(changes > 0, "a view observing the controller must hear of it")
        await power.setLowPower(false)
        #expect(!controller.isLowPowerModeEnabled)
        #expect(controller.activeLowPowerModeResponse == nil)
        observation.cancel()
    }

    // MARK: Frames

    @Test(
        "Under the default response a viewport draws it, and comes back afterwards",
        arguments: [RenderingQuality.standard, .enhanced, .maximum])
    func defaultResponse(quality: RenderingQuality) async throws {
        if quality == .maximum, !Scene.hasMeshShaders { return }
        let config = Scene.configuration(quality)
        #expect(config.adaptiveTessellation)
        let rig = try #require(Scene.Rig(config))
        let start = try #require(rig.live())

        await rig.power.setLowPower(true)
        let saving = try #require(rig.live())
        #expect(Scene.differingPixels(saving, start) > 0)
        #expect(rig.renderer.effectiveRenderingQuality == .standard)
        let reference = try #require(Scene.Rig(Self.applying(.default, to: config)))
        #expect(saving == reference.live())

        // A cap: the host's own settings are what they were.
        #expect(rig.controller.lightingConfiguration.shadowsEnabled)
        #expect(rig.controller.lightingConfiguration.enableSSAO)
        #expect(rig.controller.renderingQuality == config.renderingQuality)
        #expect(rig.controller.tessellationMaxFactor == config.tessellationMaxFactor)

        await rig.power.setLowPower(false)
        #expect(rig.live() == start)
        #expect(rig.renderer.effectiveRenderingQuality == quality)
    }

    @Test("A controller created in Low Power Mode is under the response from the first frame")
    func createdInLowPowerMode() throws {
        let config = Scene.configuration(.enhanced)
        let rig = try #require(Scene.Rig(config, lowPower: true))
        let reference = try #require(Scene.Rig(Self.applying(.default, to: config)))
        #expect(rig.live() == reference.live())
    }

    @Test("Opting out, and changing the response, act on a live controller")
    func optOut() async throws {
        var config = Scene.configuration()
        config.lowPowerModeResponse = nil
        let rig = try #require(Scene.Rig(config))
        let start = try #require(rig.live())
        await rig.power.setLowPower(true)
        #expect(rig.live() == start)
        #expect(
            rig.controller.effectivePreferredFramesPerSecond == config.preferredFramesPerSecond)

        rig.controller.lowPowerModeResponse = .default
        let saving = try #require(rig.live())
        #expect(Scene.differingPixels(saving, start) > 0)

        let silhouettesOnly = LowPowerModeResponse(disabledEffects: [.silhouettes])
        rig.controller.lowPowerModeResponse = silhouettesOnly
        let reference = try #require(Scene.Rig(Self.applying(silhouettesOnly, to: config)))
        #expect(rig.live() == reference.live())

        rig.controller.lowPowerModeResponse = nil
        #expect(rig.live() == start)
    }

    @Test(
        "Each effect lever switches its effect off, and only in Low Power Mode",
        arguments: LowPowerModeResponse.Effect.allCases)
    func effect(effect: LowPowerModeResponse.Effect) async throws {
        var config = Scene.configuration()
        // Opt-in effects, on so there is something to switch off.
        if effect == .temporalAntiAliasing { config.enableTAA = true }
        if effect == .depthOfField {
            config.enableDepthOfField = true
            config.dofAperture = 0.5
            config.dofMaxBlurRadius = 12
        }
        let response = LowPowerModeResponse(disabledEffects: [effect])
        config.lowPowerModeResponse = response
        let frames = effect == .temporalAntiAliasing ? 4 : 1

        let rig = try #require(Scene.Rig(config))
        let start = try #require(rig.live(frames: frames))
        await rig.power.setLowPower(true)
        let saving = try #require(rig.live(frames: frames))
        #expect(Scene.differingPixels(saving, start) > 0)
        let reference = try #require(Scene.Rig(Self.applying(response, to: config)))
        #expect(saving == reference.live(frames: frames))
        await rig.power.setLowPower(false)
        // TAA starts again with no history, as a new viewport does.
        #expect(rig.live(frames: frames) == start)
    }

    @Test("The default response keeps depth of field with silhouettes off (#295)")
    func defaultKeepsDepthOfField() async throws {
        var config = Scene.configuration()
        config.enableSilhouettes = false
        config.dofAperture = 0.5
        config.dofMaxBlurRadius = 12
        let rig = try #require(Scene.Rig(config))
        let full = try #require(rig.live())
        await rig.power.setLowPower(true)
        let sharp = try #require(rig.live())
        // The response is in force, so ambient occlusion is not what runs the composite below.
        #expect(Scene.differingPixels(sharp, full) > 0)
        rig.controller.enableDepthOfField = true
        let blurred = try #require(rig.live())
        #expect(Scene.differingPixels(blurred, sharp) > 0)
    }

    @Test(
        "The quality cap draws and picks the lower quality",
        arguments: [RenderingQuality.enhanced, .maximum])
    func qualityCap(quality: RenderingQuality) async throws {
        if quality == .maximum, !Scene.hasMeshShaders { return }
        var config = Scene.configuration(quality)
        let response = LowPowerModeResponse(maximumRenderingQuality: .standard)
        config.lowPowerModeResponse = response
        let rig = try #require(Scene.Rig(config))
        let start = try #require(rig.live())
        let startPicks = await rig.picks()
        #expect(rig.renderer.effectiveRenderingQuality == quality)

        await rig.power.setLowPower(true)
        let saving = try #require(rig.live())
        #expect(rig.renderer.effectiveRenderingQuality == .standard)
        #expect(Scene.differingPixels(saving, start) > 0)
        let reference = try #require(Scene.Rig(Self.applying(response, to: config)))
        #expect(saving == reference.live())
        let savingPicks = await rig.picks()
        let referencePicks = await reference.picks()
        #expect(savingPicks == referencePicks)
        #expect(rig.controller.renderingQuality == quality)

        await rig.power.setLowPower(false)
        #expect(rig.live() == start)
        #expect(rig.renderer.effectiveRenderingQuality == quality)
        let backPicks = await rig.picks()
        #expect(backPicks == startPicks)

        // A cap above the host's quality does nothing.
        rig.controller.renderingQuality = .standard
        rig.controller.lowPowerModeResponse = LowPowerModeResponse(
            maximumRenderingQuality: .maximum)
        await rig.power.setLowPower(true)
        _ = try #require(rig.live())
        #expect(rig.renderer.effectiveRenderingQuality == .standard)
    }

    @Test(
        "The tessellation cap bounds adaptive and fixed factors",
        arguments: [true, false], [RenderingQuality.enhanced, .maximum])
    func tessellationCap(adaptive: Bool, quality: RenderingQuality) async throws {
        if quality == .maximum, !Scene.hasMeshShaders { return }
        var config = Scene.configuration(quality)
        config.adaptiveTessellation = adaptive
        config.uniformTessellationFactor = .fixed(8)
        let response = LowPowerModeResponse(maximumTessellationFactor: 2)
        config.lowPowerModeResponse = response
        let rig = try #require(Scene.Rig(config))
        let start = try #require(rig.live())
        let startFactors = rig.tessellationFactors()
        #expect(startFactors.contains { $0 > 2 })

        await rig.power.setLowPower(true)
        let saving = try #require(rig.live())
        #expect(rig.tessellationFactors().allSatisfy { $0 <= 2 })
        #expect(Scene.differingPixels(saving, start) > 0)
        let reference = try #require(Scene.Rig(Self.applying(response, to: config)))
        #expect(saving == reference.live())

        // A cap above the host's maximum changes nothing.
        rig.controller.lowPowerModeResponse = LowPowerModeResponse(maximumTessellationFactor: 64)
        #expect(rig.live() == start)
        #expect(rig.tessellationFactors() == startFactors)

        rig.controller.lowPowerModeResponse = response
        await rig.power.setLowPower(false)
        #expect(rig.live() == start)
    }

    /// A host maximum, the response's cap, and the factor the load-adaptive policy must choose.
    struct Governed: CustomStringConvertible, Sendable {
        let hostMaximum: Int
        let cap: Int?
        let factor: Float
        var description: String {
            "maximum \(hostMaximum), cap \(cap.map(String.init) ?? "none"): \(factor)"
        }
    }

    @Test(
        "The governor's halving and the response's cap do not compound: the lower applies",
        arguments: [
            Governed(hostMaximum: 32, cap: 16, factor: 16),
            Governed(hostMaximum: 32, cap: nil, factor: 16),
            Governed(hostMaximum: 32, cap: 8, factor: 8),
            Governed(hostMaximum: 16, cap: 16, factor: 8),
            Governed(hostMaximum: 64, cap: 16, factor: 16),
            Governed(hostMaximum: 32, cap: 2, factor: 2),
        ])
    func notTwice(scene: Governed) throws {
        var config = Scene.configuration(.enhanced)
        config.adaptiveTessellation = false
        config.uniformTessellationFactor = .loadAdaptive(minimum: 4)
        config.tessellationMaxFactor = scene.hostMaximum
        config.lowPowerModeResponse = LowPowerModeResponse(maximumTessellationFactor: scene.cap)
        let rig = try #require(Scene.Rig(config, lowPower: true))
        // The first governed frame starts at its ceiling, whatever the GPU's timing.
        _ = try #require(rig.live())
        #expect(rig.renderer.lastUniformTessellationFactor == scene.factor)
        #expect(rig.tessellationFactors().allSatisfy { $0 == scene.factor })
    }

    @Test("Leaving Low Power Mode gives the governed factor back at once")
    func governedFactorRestored() async throws {
        var config = Scene.configuration(.enhanced)
        config.adaptiveTessellation = false
        config.tessellationMaxFactor = 32
        config.lowPowerModeResponse = LowPowerModeResponse(maximumTessellationFactor: 8)
        let rig = try #require(Scene.Rig(config, lowPower: true))
        _ = try #require(rig.live())
        #expect(rig.renderer.lastUniformTessellationFactor == 8)
        await rig.power.setLowPower(false)
        _ = try #require(rig.live())
        #expect(rig.renderer.lastUniformTessellationFactor == 32)
    }

    @Test("The governor takes a cap as a bound on its ceiling, below its minimum too")
    func governorCap() {
        func sample(cap: Float, lowPower: Bool) -> TessellationLoadSample {
            TessellationLoadSample(
                gpuFrameTime: nil, gpuIdleBefore: nil, frameBudget: Scene.budget,
                thermalState: .nominal, isLowPowerModeEnabled: lowPower, minFactor: 4,
                maxFactor: 32, factorCap: cap)
        }
        let governor = TessellationLoadGovernor()
        #expect(governor.step(sample(cap: .infinity, lowPower: false)).factor == 32)
        #expect(governor.step(sample(cap: 8, lowPower: false)).factor == 8)
        #expect(governor.step(sample(cap: 8, lowPower: true)).factor == 8)
        #expect(governor.step(sample(cap: 24, lowPower: true)).factor == 16)
        #expect(governor.step(sample(cap: 2, lowPower: false)).factor == 2)
        // A running governor snaps under a cap at once.
        let running = governor.step(sample(cap: .infinity, lowPower: false))
        #expect(running.step(sample(cap: 6, lowPower: false)).factor == 6)
    }

    // MARK: Off-screen

    @Test("Off-screen renders are not affected")
    func offscreenUnaffected() async throws {
        var config = Scene.configuration(.enhanced)
        config.enableTAA = true
        config.lowPowerModeResponse = LowPowerModeResponse(
            maximumFramesPerSecond: 20, maximumRenderingQuality: .standard,
            maximumTessellationFactor: 2,
            disabledEffects: Set(LowPowerModeResponse.Effect.allCases))
        let offscreen = try #require(OffscreenRenderer())
        let rig = try #require(Scene.Rig(config))
        let rendererStart = try #require(rig.offscreenFrame())
        let start = try #require(rig.rendered(by: offscreen))

        await rig.power.setLowPower(true)
        let options = OffscreenRenderOptions(matching: rig.controller, width: 8, height: 8)
        #expect(options.renderingQuality == .enhanced)
        #expect(options.tessellationMaxFactor == config.tessellationMaxFactor)
        #expect(options.lightingConfiguration.shadowsEnabled)
        #expect(options.lightingConfiguration.enableSSAO)
        #expect(options.enableSilhouettes)
        #expect(rig.rendered(by: offscreen) == start)
        // A frame the live renderer draws off-screen is not a live one either.
        let same = try #require(Scene.Rig(config, lowPower: true))
        #expect(same.offscreenFrame() == rendererStart)
        #expect(same.renderer.effectiveRenderingQuality == .enhanced)
    }

    // MARK: Frame rate

    @Test("The frame rate and the camera timer are capped, and the host's value is kept")
    func frameRate() async {
        let response = LowPowerModeResponse(maximumFramesPerSecond: 30)
        let power = FakePowerState()
        let controller = ViewportController(
            configuration: ViewportConfiguration(lowPowerModeResponse: response),
            powerState: power.source)
        let camera = controller.cameraController
        #expect(controller.effectivePreferredFramesPerSecond == 120)

        // A timer already running changes rate. The animation has to outlast the test, which in
        // the full suite can sit behind other main-actor tests for minutes at each `await`.
        var target = controller.cameraState
        target.distance += 5
        controller.animateTo(target, duration: 1e7)
        #expect(camera.animationTimerInterval == 1.0 / 120)
        await power.setLowPower(true)
        #expect(controller.effectivePreferredFramesPerSecond == 30)
        #expect(camera.timerFramesPerSecond == 30)
        #expect(camera.animationTimerInterval == 1.0 / 30)
        #expect(camera.preferredFramesPerSecond == 120)

        // A rate the host sets meanwhile is kept, and caps from below.
        camera.preferredFramesPerSecond = 24
        #expect(camera.timerFramesPerSecond == 24)
        camera.preferredFramesPerSecond = 90
        #expect(camera.timerFramesPerSecond == 30)

        controller.lowPowerModeResponse = nil
        #expect(camera.animationTimerInterval == 1.0 / 90)
        #expect(controller.effectivePreferredFramesPerSecond == 120)
        controller.lowPowerModeResponse = response
        #expect(camera.animationTimerInterval == 1.0 / 30)
        await power.setLowPower(false)
        #expect(camera.animationTimerInterval == 1.0 / 90)
        camera.cancelAnimation()

        // A controller created in Low Power Mode is capped from the start.
        let created = ViewportController(
            configuration: ViewportConfiguration(lowPowerModeResponse: response),
            powerState: FakePowerState(lowPower: true).source)
        #expect(created.isLowPowerModeEnabled)
        #expect(created.effectivePreferredFramesPerSecond == 30)
        #expect(created.cameraController.timerFramesPerSecond == 30)

        // A host already slower than the cap is left alone.
        var slow = ViewportConfiguration(lowPowerModeResponse: response)
        slow.preferredFramesPerSecond = 15
        let slower = ViewportController(
            configuration: slow, powerState: FakePowerState(lowPower: true).source)
        #expect(slower.effectivePreferredFramesPerSecond == 15)
        #expect(slower.cameraController.timerFramesPerSecond == 15)
    }

    #if os(macOS)
        /// Lets the main run loop turn, laying the view out, until `condition` holds.
        ///
        /// Counts turns rather than seconds: in the full suite one turn can take minutes behind
        /// other main-actor tests.
        private func settle(
            _ host: LiveThemingSettingsTests.ViewHost, until condition: () -> Bool
        ) async -> Bool {
            for _ in 0..<250 {
                if condition() { return true }
                host.hosting.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(20))
            }
            return condition()
        }

        @Test("MetalViewportView's view follows the cap, and its own frames are drawn under it")
        func view() async throws {
            guard MTLCreateSystemDefaultDevice() != nil else {
                Issue.record("Metal device unavailable; skipping")
                return
            }
            var config = Scene.configuration(.enhanced)
            config.lowPowerModeResponse = LowPowerModeResponse(
                maximumFramesPerSecond: 30, maximumRenderingQuality: .standard)
            let power = FakePowerState()
            let controller = ViewportController(configuration: config, powerState: power.source)
            let host = LiveThemingSettingsTests.ViewHost(controller: controller, isDark: false)
            _ = await settle(host) { host.metalView() != nil }
            let view = try #require(host.metalView(), "the view never made its MTKView")
            #expect(view.preferredFramesPerSecond == 120)
            #expect(controller.effectiveRenderingQuality == .enhanced)

            await power.setLowPower(true)
            let capped = await settle(host) { view.preferredFramesPerSecond == 30 }
            #expect(capped, "the view still asks for \(view.preferredFramesPerSecond)")
            // A frame drawn as the view draws it is a live one, which the response applies to.
            // `draw(in:)` draws nothing until the view has a drawable, so draw until it has.
            let drawn = await settle(host) {
                view.draw()
                return controller.effectiveRenderingQuality == .standard
            }
            #expect(drawn, "the view's own frames were not drawn under the response")

            await power.setLowPower(false)
            let restored = await settle(host) { view.preferredFramesPerSecond == 120 }
            #expect(restored, "the view still asks for \(view.preferredFramesPerSecond)")
            view.draw()
            #expect(controller.effectiveRenderingQuality == .enhanced)

            await power.setLowPower(true)
            _ = await settle(host) { view.preferredFramesPerSecond == 30 }
            controller.lowPowerModeResponse = nil
            let optedOut = await settle(host) { view.preferredFramesPerSecond == 120 }
            #expect(optedOut, "opting out left the view at \(view.preferredFramesPerSecond)")
        }
    #endif
}
