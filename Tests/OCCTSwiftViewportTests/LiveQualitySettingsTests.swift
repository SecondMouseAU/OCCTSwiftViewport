// LiveQualitySettingsTests.swift
// OCCTSwiftViewport Tests
//
// `ViewportController.renderingQuality`, `tessellationMaxFactor`, `adaptiveTessellation` and
// `uniformTessellationFactor` (issue #290): rendering quality and tessellation a host can change
// after the controller exists. The reference for each pixel check is a controller created with
// the value, which is how the settings worked before: a live change must draw the same bytes, and
// changing back must draw what the controller drew at the start. Quality and the maximum factor
// are down-only: the renderer builds its pipelines for the created values.

import Foundation
import Metal
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite("Rendering quality and tessellation change on a live controller (#290)")
struct LiveQualitySettingsTests {

    typealias Scene = LiveQualityScene

    /// A created quality, and a lower one to switch to.
    struct Downgrade: CustomStringConvertible, Sendable {
        let from: RenderingQuality
        let to: RenderingQuality
        var description: String { ".\(from) to .\(to)" }

        static let all = [
            Downgrade(from: .enhanced, to: .standard),
            Downgrade(from: .maximum, to: .enhanced),
            Downgrade(from: .maximum, to: .standard),
        ]
    }

    /// A configuration that tessellates every patch at 8, so each quality and factor shows.
    private static func uniform(_ quality: RenderingQuality) -> ViewportConfiguration {
        var config = Scene.configuration(quality)
        config.adaptiveTessellation = false
        config.uniformTessellationFactor = .fixed(64)
        config.tessellationMaxFactor = 8
        return config
    }

    @Test("The controller starts from its configuration, which stays as it was created")
    func seededFromConfiguration() {
        let defaults = ViewportController()
        let cad = ViewportController.defaultConfiguration
        #expect(defaults.renderingQuality == cad.renderingQuality)
        #expect(defaults.tessellationMaxFactor == cad.tessellationMaxFactor)
        #expect(defaults.adaptiveTessellation == cad.adaptiveTessellation)
        #expect(defaults.uniformTessellationFactor == cad.uniformTessellationFactor)

        var config = ViewportConfiguration()
        config.renderingQuality = .maximum
        config.tessellationMaxFactor = 12
        config.adaptiveTessellation = false
        config.uniformTessellationFactor = .fixed(3)
        let controller = ViewportController(configuration: config)
        #expect(controller.renderingQuality == .maximum)
        #expect(controller.tessellationMaxFactor == 12)
        #expect(controller.adaptiveTessellation == false)
        #expect(controller.uniformTessellationFactor == .fixed(3))

        controller.renderingQuality = .standard
        controller.tessellationMaxFactor = 4
        controller.adaptiveTessellation = true
        controller.uniformTessellationFactor = .loadAdaptive(minimum: 2)
        #expect(controller.configuration.renderingQuality == .maximum)
        #expect(controller.configuration.tessellationMaxFactor == 12)
        #expect(controller.configuration.adaptiveTessellation == false)
        #expect(controller.configuration.uniformTessellationFactor == .fixed(3))
    }

    @Test(
        "A live adaptive or uniform switch draws what a controller created with it draws",
        arguments: [RenderingQuality.enhanced, .maximum])
    func tessellationPolicy(quality: RenderingQuality) throws {
        if quality == .maximum, !Scene.hasMeshShaders { return }
        let offscreen = try #require(OffscreenRenderer())
        let config = Scene.configuration(quality)
        let rig = try #require(Scene.Rig(config))
        let start = try #require(rig.live())
        let startOffscreen = try #require(rig.rendered(by: offscreen))

        rig.controller.adaptiveTessellation = false
        rig.controller.uniformTessellationFactor = .fixed(2)
        let changed = try #require(rig.live())
        #expect(Scene.differingPixels(changed, start) > 0)
        #expect(rig.tessellationFactors().allSatisfy { $0 == 2 })
        #expect(rig.renderer.lastUniformTessellationFactor == 2)

        var changedConfig = config
        changedConfig.adaptiveTessellation = false
        changedConfig.uniformTessellationFactor = .fixed(2)
        let created = try #require(Scene.Rig(changedConfig))
        #expect(changed == created.live())
        #expect(rig.rendered(by: offscreen) == created.rendered(by: offscreen))

        // The factor alone changes while uniform.
        rig.controller.uniformTessellationFactor = .fixed(16)
        #expect(rig.live() != nil)
        #expect(rig.tessellationFactors().allSatisfy { $0 == 16 })

        rig.controller.adaptiveTessellation = true
        #expect(rig.live() == start)
        #expect(rig.renderer.lastUniformTessellationFactor == nil)
        #expect(rig.rendered(by: offscreen) == startOffscreen)
    }

    @Test("A live tessellationMaxFactor lowers the factor and comes back, and cannot raise it")
    func maxFactorIsDownOnly() throws {
        let offscreen = try #require(OffscreenRenderer())
        let config = Self.uniform(.enhanced)
        let rig = try #require(Scene.Rig(config))
        let start = try #require(rig.live())
        #expect(rig.tessellationFactors().allSatisfy { $0 == 8 })

        rig.controller.tessellationMaxFactor = 2
        let lowered = try #require(rig.live())
        #expect(Scene.differingPixels(lowered, start) > 0)
        #expect(rig.tessellationFactors().allSatisfy { $0 == 2 })
        var loweredConfig = config
        loweredConfig.tessellationMaxFactor = 2
        let created = try #require(Scene.Rig(loweredConfig))
        #expect(lowered == created.live())
        #expect(rig.rendered(by: offscreen) == created.rendered(by: offscreen))

        // Above the created 8 the pipelines cap it, live and off-screen alike.
        rig.controller.tessellationMaxFactor = 64
        #expect(rig.live() == start)
        #expect(rig.tessellationFactors().allSatisfy { $0 == 8 })
        #expect(rig.controller.tessellationMaxFactor == 64)
        let options = OffscreenRenderOptions(matching: rig.controller, width: 8, height: 8)
        #expect(options.tessellationMaxFactor == 8)

        rig.controller.tessellationMaxFactor = 8
        #expect(rig.live() == start)
    }

    @Test(
        "A live quality drop draws and picks as a controller created at it does, and comes back",
        arguments: Downgrade.all)
    func qualityDown(change: Downgrade) async throws {
        if change.from == .maximum, !Scene.hasMeshShaders { return }
        let offscreen = try #require(OffscreenRenderer())
        let rig = try #require(Scene.Rig(Self.uniform(change.from)))
        let start = try #require(rig.live())
        let startPicks = await rig.picks()
        #expect(rig.renderer.effectiveRenderingQuality == change.from)

        rig.controller.renderingQuality = change.to
        #expect(rig.renderer.effectiveRenderingQuality == change.to)
        #expect(rig.controller.effectiveRenderingQuality == change.to)
        let lowered = try #require(rig.live())
        let loweredPicks = await rig.picks()
        #expect(Scene.differingPixels(lowered, start) > 0)

        let created = try #require(Scene.Rig(Self.uniform(change.to)))
        #expect(lowered == created.live())
        let createdPicks = await created.picks()
        #expect(!loweredPicks.isEmpty)
        #expect(loweredPicks == createdPicks)
        #expect(rig.rendered(by: offscreen) == created.rendered(by: offscreen))

        rig.controller.renderingQuality = change.from
        #expect(rig.renderer.effectiveRenderingQuality == change.from)
        #expect(rig.live() == start)
        let backPicks = await rig.picks()
        #expect(backPicks == startPicks)
    }

    @Test("A quality above the created one draws at the created one")
    func qualityAboveCreation() throws {
        for (created, asked) in [
            (RenderingQuality.standard, RenderingQuality.enhanced),
            (.standard, .maximum), (.enhanced, .maximum),
        ] {
            let rig = try #require(Scene.Rig(Self.uniform(created)))
            let start = try #require(rig.live())
            rig.controller.renderingQuality = asked
            #expect(rig.live() == start, "created .\(created), asked .\(asked)")
            #expect(rig.renderer.effectiveRenderingQuality == created)
            #expect(rig.controller.renderingQuality == asked)
            let options = OffscreenRenderOptions(matching: rig.controller, width: 8, height: 8)
            #expect(options.renderingQuality == created)
        }
    }

    @Test(
        "A quality or power change starts the TAA history again",
        arguments: ["quality", "factor", "low power"])
    func historyStartsAgain(change: String) async throws {
        var config = Self.uniform(.enhanced)
        config.enableTAA = true
        let rig = try #require(Scene.Rig(config))
        let created = try #require(Scene.Rig(config, lowPower: change == "low power"))
        for each in [rig, created] { each.controller.enableProgressiveAccumulation = true }
        let start = try #require(rig.live(frames: 6))

        switch change {
        case "quality": rig.controller.renderingQuality = .standard
        case "factor": rig.controller.tessellationMaxFactor = 2
        default: await rig.power.setLowPower(true)
        }
        if change == "quality" { created.controller.renderingQuality = .standard }
        if change == "factor" { created.controller.tessellationMaxFactor = 2 }

        // The first frame after the change holds nothing of the frames before it.
        let first = try #require(rig.live())
        #expect(rig.renderer.taaFrameIndex == 1)
        #expect(Scene.differingPixels(first, start) > 0)
        #expect(first == created.live())
        // And with nothing changing it accumulates again.
        _ = try #require(rig.live(frames: 3))
        #expect(rig.renderer.taaFrameIndex == 4)
    }

    @Test("debugDisableTessellation still switches refinement off at any live quality")
    func debugToggle() throws {
        let rig = try #require(Scene.Rig(Self.uniform(.enhanced)))
        let standard = try #require(Scene.Rig(Self.uniform(.standard)))
        let start = try #require(rig.live())
        rig.controller.debugDisableTessellation = true
        #expect(rig.renderer.effectiveRenderingQuality == .standard)
        #expect(rig.live() == standard.live())
        let options = OffscreenRenderOptions(matching: rig.controller, width: 8, height: 8)
        #expect(options.renderingQuality == .standard)
        rig.controller.debugDisableTessellation = false
        #expect(rig.live() == start)
    }

    @Test(
        "The load governor starts afresh after a frame it did not choose the factor of",
        arguments: ["adaptive", "fixed", "standard"])
    func governorResetsOnPolicySwitch(away: String) async throws {
        var config = Scene.configuration(.enhanced)
        config.adaptiveTessellation = false
        config.uniformTessellationFactor = .loadAdaptive(minimum: 4)
        config.tessellationMaxFactor = 32
        // Opted out, so only the governor's own halving moves the factor.
        config.lowPowerModeResponse = nil
        let rig = try #require(Scene.Rig(config, lowPower: true))
        _ = try #require(rig.live())
        #expect(rig.renderer.lastUniformTessellationFactor == 16)

        // Its state carries over while it stays in charge: the ceiling is 32 again, but the
        // factor climbs to it rather than jumping. A new minimum bounds it at once.
        await rig.power.setLowPower(false)
        _ = try #require(rig.live())
        let carried = try #require(rig.renderer.lastUniformTessellationFactor)
        #expect(carried < 32)
        rig.controller.uniformTessellationFactor = .loadAdaptive(minimum: 20)
        _ = try #require(rig.live())
        let bounded = try #require(rig.renderer.lastUniformTessellationFactor)
        #expect(bounded >= 20 && bounded < 32)

        switch away {
        case "adaptive": rig.controller.adaptiveTessellation = true
        case "fixed": rig.controller.uniformTessellationFactor = .fixed(6)
        default: rig.controller.renderingQuality = .standard
        }
        _ = try #require(rig.live())
        rig.controller.adaptiveTessellation = false
        rig.controller.uniformTessellationFactor = .loadAdaptive(minimum: 4)
        rig.controller.renderingQuality = .enhanced
        _ = try #require(rig.live())
        #expect(rig.renderer.lastUniformTessellationFactor == 32)
    }
}
