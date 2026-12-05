// LiveGridSettingsTests.swift
// OCCTSwiftViewport Tests
//
// `ViewportController.gridSize`, `gridBaseSpacing` and `gridSubdivisions` (issue #267): the grid
// settings a host can change after the controller exists, because the scene it learns of later
// (a file open) decides the unit. The renderer reads them each frame through
// `GridAxisSettings(controller:)`, and `OffscreenRenderOptions(matching:)` copies the live values.
// The reference for each pixel check is a controller created with the value in its configuration,
// which is how the setting worked before: a live change must draw the same bytes, and changing
// back must draw what the controller drew at the start.

import CoreGraphics
import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite("Grid settings change on a live controller (#267)")
struct LiveGridSettingsTests {

    static let size = 128
    static let black = SIMD4<Float>(0, 0, 0, 1)

    /// The three grid settings, so a test can run once for each.
    enum Setting: CaseIterable, CustomStringConvertible {
        case baseSpacing, size, subdivisions

        var description: String {
            switch self {
            case .baseSpacing: "gridBaseSpacing"
            case .size: "gridSize"
            case .subdivisions: "gridSubdivisions"
            }
        }

        /// A value other than the default that draws a different grid from the camera below.
        @MainActor
        func apply(to controller: ViewportController) {
            switch self {
            case .baseSpacing: controller.gridBaseSpacing = 25.4
            case .size: controller.gridSize = 6
            case .subdivisions: controller.gridSubdivisions = 4
            }
        }

        func apply(to configuration: inout ViewportConfiguration) {
            switch self {
            case .baseSpacing: configuration.gridBaseSpacing = 25.4
            case .size: configuration.gridSize = 6
            case .subdivisions: configuration.gridSubdivisions = 4
            }
        }

        @MainActor
        func reset(on controller: ViewportController, to configuration: ViewportConfiguration) {
            switch self {
            case .baseSpacing: controller.gridBaseSpacing = configuration.gridBaseSpacing
            case .size: controller.gridSize = configuration.gridSize
            case .subdivisions: controller.gridSubdivisions = configuration.gridSubdivisions
            }
        }
    }

    /// A top-ish view of the ground grid, with nothing else drawn.
    private static func configuration() -> ViewportConfiguration {
        var camera = CameraState(distance: 40)
        camera.rotation = simd_quatf(angle: 0.35, axis: SIMD3(1, 0, 0))
        var config = ViewportConfiguration()
        config.initialCameraState = camera
        config.backgroundColor = black
        config.showGrid = true
        config.showAxes = false
        config.showViewCube = false
        config.msaaSampleCount = 1
        config.enableTAA = false
        return config
    }

    private static func frame(_ renderer: ViewportRenderer) -> [UInt8]? {
        renderer.renderHeadlessBGRA(
            width: size, height: size, backgroundColor: black, frameCount: 2)
    }

    private static func made(
        _ configuration: ViewportConfiguration
    ) -> (controller: ViewportController, renderer: ViewportRenderer)? {
        let controller = ViewportController(configuration: configuration)
        controller.enableTAA = false
        guard let renderer = ViewportRenderer(controller: controller, bodies: .constant([]))
        else { return nil }
        return (controller, renderer)
    }

    // MARK: The settings

    @Test("The controller starts from its configuration, which stays as it was created")
    func seededFromConfiguration() {
        let defaults = ViewportController()
        let cad = ViewportController.defaultConfiguration
        #expect(defaults.gridSize == cad.gridSize)
        #expect(defaults.gridBaseSpacing == cad.gridBaseSpacing)
        #expect(defaults.gridSubdivisions == cad.gridSubdivisions)

        var config = ViewportConfiguration()
        config.gridSize = 12
        config.gridBaseSpacing = 0.25
        config.gridSubdivisions = 4
        let controller = ViewportController(configuration: config)
        #expect(controller.gridSize == 12)
        #expect(controller.gridBaseSpacing == 0.25)
        #expect(controller.gridSubdivisions == 4)

        controller.gridSize = 0
        controller.gridBaseSpacing = 25.4
        controller.gridSubdivisions = 10
        #expect(controller.configuration.gridSize == 12)
        #expect(controller.configuration.gridBaseSpacing == 0.25)
        #expect(controller.configuration.gridSubdivisions == 4)
    }

    @Test("GridAxisSettings(controller:) reads the live grid settings and nothing else differently")
    func settingsReadTheController() {
        let controller = ViewportController(configuration: Self.configuration())
        let bounds = BoundingBox(min: SIMD3(-3, -2, 0), max: SIMD3(4, 5, 2))
        let created = GridAxisSettings(configuration: controller.configuration, sceneBounds: bounds)
        // Unchanged, it is the settings the configuration gives.
        #expect(GridAxisSettings(controller: controller, sceneBounds: bounds) == created)

        controller.gridSize = 0
        controller.gridBaseSpacing = 25.4
        controller.gridSubdivisions = 5
        let live = GridAxisSettings(controller: controller, sceneBounds: bounds)
        #expect(live.gridSize == 0 && live.gridBaseSpacing == 25.4 && live.gridSubdivisions == 5)
        var expected = created
        expected.gridSize = 0
        expected.gridBaseSpacing = 25.4
        expected.gridSubdivisions = 5
        #expect(live == expected)
        // The configuration the controller keeps is not the live value.
        #expect(GridAxisSettings(configuration: controller.configuration) != live)
    }

    @Test("OffscreenRenderOptions(matching:) copies the live grid settings")
    func matchingCopiesLiveValues() {
        let controller = ViewportController(configuration: Self.configuration())
        controller.gridSize = 7
        controller.gridBaseSpacing = 304.8
        controller.gridSubdivisions = 3
        let options = OffscreenRenderOptions(matching: controller, width: 32, height: 32)
        #expect(options.gridSize == 7)
        #expect(options.gridBaseSpacing == 304.8)
        #expect(options.gridSubdivisions == 3)
        let settings = GridAxisSettings(options: options)
        #expect(settings.gridSize == 7 && settings.gridBaseSpacing == 304.8)
        #expect(settings.gridSubdivisions == 3)
    }

    // MARK: What is drawn

    @Test(
        "The live grid follows each setting: the bytes equal a controller created with it",
        arguments: Setting.allCases)
    func liveFrameFollowsSetting(setting: Setting) throws {
        let base = Self.configuration()
        guard let live = Self.made(base) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let start = try #require(Self.frame(live.renderer))

        setting.apply(to: live.controller)
        let changed = try #require(Self.frame(live.renderer))
        #expect(changed != start, "\(setting): the grid did not change")

        var changedConfig = base
        setting.apply(to: &changedConfig)
        let created = try #require(Self.made(changedConfig))
        #expect(
            changed == Self.frame(created.renderer),
            "\(setting): a live change draws differently from a controller created with it")

        setting.reset(on: live.controller, to: base)
        #expect(Self.frame(live.renderer) == start, "\(setting): put back, the frame differs")
    }

    @Test("The three settings reach the frame together, as one change")
    func settingsChangeTogether() throws {
        let base = Self.configuration()
        guard let live = Self.made(base) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let start = try #require(Self.frame(live.renderer))
        live.controller.gridBaseSpacing = 25.4
        live.controller.gridSize = 400
        live.controller.gridSubdivisions = 4

        var config = base
        config.gridBaseSpacing = 25.4
        config.gridSize = 400
        config.gridSubdivisions = 4
        let created = try #require(Self.made(config))
        let changed = try #require(Self.frame(live.renderer))
        #expect(changed != start)
        #expect(changed == Self.frame(created.renderer))
    }

    @Test("A grid that is never changed draws the same bytes with and without a no-op write")
    func unchangedGridIsUnchanged() throws {
        let base = Self.configuration()
        let untouched = try #require(Self.made(base))
        let rewritten = try #require(Self.made(base))
        rewritten.controller.gridSize = base.gridSize
        rewritten.controller.gridBaseSpacing = base.gridBaseSpacing
        rewritten.controller.gridSubdivisions = base.gridSubdivisions
        let first = try #require(Self.frame(untouched.renderer))
        #expect(first == Self.frame(rewritten.renderer))
        // And the grid is on screen, so the comparison means something.
        #expect(Set(first.indices.filter { first[$0] > 25 }.map { $0 / 4 }).count > 200)
    }

    @Test(
        "The headless render of matching options follows each setting too",
        arguments: Setting.allCases)
    func offscreenFollowsSetting(setting: Setting) throws {
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let base = Self.configuration()
        let controller = ViewportController(configuration: base)
        func pixels(_ controller: ViewportController) throws -> [UInt8] {
            var options = OffscreenRenderOptions(
                matching: controller, width: Self.size, height: Self.size)
            options.appearance = .light
            options.backgroundColor = Self.black
            options.msaaSampleCount = 1
            let image = try #require(renderer.render(bodies: [], options: options))
            return GridAxisRenderingTests.readBGRA(image)
        }
        let start = try pixels(controller)

        setting.apply(to: controller)
        let changed = try pixels(controller)
        #expect(changed != start, "\(setting): the offscreen grid did not change")

        var changedConfig = base
        setting.apply(to: &changedConfig)
        #expect(changed == (try pixels(ViewportController(configuration: changedConfig))))

        setting.reset(on: controller, to: base)
        #expect(try pixels(controller) == start)
    }
}
