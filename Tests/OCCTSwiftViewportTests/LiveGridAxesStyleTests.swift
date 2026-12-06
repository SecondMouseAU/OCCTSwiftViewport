// LiveGridAxesStyleTests.swift
// OCCTSwiftViewport Tests
//
// `ViewportController.gridStyle`, `axisLength`, `axisRadius` and `axisStyle` (issue #285): the
// grid and axes settings a host can change after the controller exists, as `gridSize`,
// `gridBaseSpacing` and `gridSubdivisions` already can (#267). The renderers read them each frame
// through `GridAxisSettings(controller:)`, the controller's own orthographic eye placement reads
// them the same way, and `OffscreenRenderOptions(matching:)` copies the live values. The reference
// for each pixel check is a controller created with the value in its configuration, which is how
// the settings worked before: a live change must draw the same bytes, and changing back must draw
// what the controller drew at the start.

import CoreGraphics
import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite("Grid style and axes change on a live controller (#285)")
struct LiveGridAxesStyleTests {

    static let size = 128
    static let black = SIMD4<Float>(0, 0, 0, 1)

    /// The four settings, so a test can run once for each.
    enum Setting: CaseIterable, CustomStringConvertible {
        case gridStyle, axisLength, axisRadius, axisStyle

        var description: String {
            switch self {
            case .gridStyle: "gridStyle"
            case .axisLength: "axisLength"
            case .axisRadius: "axisRadius"
            case .axisStyle: "axisStyle"
            }
        }

        /// What the controller starts from: the grid alone for `gridStyle`, the axes alone for
        /// the others. `axisStyle` starts from a fixed length and radius, so its two styles draw
        /// axes of a size the camera shows apart.
        func prepare(_ configuration: inout ViewportConfiguration) {
            switch self {
            case .gridStyle:
                configuration.showGrid = true
                configuration.showAxes = false
            case .axisLength, .axisRadius:
                configuration.showGrid = false
                configuration.showAxes = true
            case .axisStyle:
                configuration.showGrid = false
                configuration.showAxes = true
                configuration.axisLength = 4
                configuration.axisRadius = 0.3
            }
        }

        /// A value other than the starting one that draws a different frame from the camera
        /// in `configuration()`.
        @MainActor
        func apply(to controller: ViewportController) {
            switch self {
            case .gridStyle: controller.gridStyle = .dots
            case .axisLength: controller.axisLength = 6
            case .axisRadius: controller.axisRadius = 0.3
            case .axisStyle: controller.axisStyle = .constantScreenWidth
            }
        }

        func apply(to configuration: inout ViewportConfiguration) {
            switch self {
            case .gridStyle: configuration.gridStyle = .dots
            case .axisLength: configuration.axisLength = 6
            case .axisRadius: configuration.axisRadius = 0.3
            case .axisStyle: configuration.axisStyle = .constantScreenWidth
            }
        }

        @MainActor
        func reset(on controller: ViewportController, to configuration: ViewportConfiguration) {
            switch self {
            case .gridStyle: controller.gridStyle = configuration.gridStyle
            case .axisLength: controller.axisLength = configuration.axisLength
            case .axisRadius: controller.axisRadius = configuration.axisRadius
            case .axisStyle: controller.axisStyle = configuration.axisStyle
            }
        }
    }

    /// A view of the ground from above and to one side, near enough that the axes are seen.
    private static func configuration(for setting: Setting) -> ViewportConfiguration {
        var camera = CameraState(distance: 14)
        camera.rotation = simd_quatf(angle: 0.35, axis: SIMD3(1, 0, 0))
        var config = ViewportConfiguration()
        config.initialCameraState = camera
        config.backgroundColor = black
        config.showViewCube = false
        config.msaaSampleCount = 1
        config.enableTAA = false
        setting.prepare(&config)
        return config
    }

    private static func frame(_ renderer: ViewportRenderer) -> [UInt8]? {
        renderer.renderHeadlessBGRA(
            width: size, height: size, backgroundColor: black, frameCount: 2)
    }

    private static func made(
        _ configuration: ViewportConfiguration, bodies: [ViewportBody] = []
    ) -> (controller: ViewportController, renderer: ViewportRenderer)? {
        let controller = ViewportController(configuration: configuration)
        controller.enableTAA = false
        guard let renderer = ViewportRenderer(controller: controller, bodies: .constant(bodies))
        else { return nil }
        return (controller, renderer)
    }

    /// The headless render of the options a controller gives, on the same black background.
    private static func pixels(
        _ renderer: OffscreenRenderer, _ controller: ViewportController,
        bodies: [ViewportBody] = []
    ) throws -> [UInt8] {
        var options = OffscreenRenderOptions(matching: controller, width: size, height: size)
        options.appearance = .light
        options.backgroundColor = black
        options.msaaSampleCount = 1
        let image = try #require(renderer.render(bodies: bodies, options: options))
        return GridAxisRenderingTests.readBGRA(image)
    }

    /// A slab centred on the origin, so an automatic axis length (7.5) is longer than the
    /// explicit 2 a test compares it with.
    private static var slab: ViewportBody {
        ViewportBody.box(
            id: "slab", width: 10, height: 10, depth: 1, color: SIMD4(0.2, 0.2, 0.8, 1))
    }

    // MARK: The settings

    @Test("The controller starts from its configuration, which stays as it was created")
    func seededFromConfiguration() {
        let defaults = ViewportController()
        let cad = ViewportController.defaultConfiguration
        #expect(defaults.gridStyle == cad.gridStyle)
        #expect(defaults.axisLength == cad.axisLength)
        #expect(defaults.axisRadius == cad.axisRadius)
        #expect(defaults.axisStyle == cad.axisStyle)

        var config = ViewportConfiguration()
        config.gridStyle = .dots
        config.axisLength = 12
        config.axisRadius = 0.25
        config.axisStyle = .constantScreenWidth
        let controller = ViewportController(configuration: config)
        #expect(controller.gridStyle == .dots)
        #expect(controller.axisLength == 12)
        #expect(controller.axisRadius == 0.25)
        #expect(controller.axisStyle == .constantScreenWidth)

        controller.gridStyle = .plane
        controller.axisLength = nil
        controller.axisRadius = nil
        controller.axisStyle = .cylinder
        #expect(controller.configuration.gridStyle == .dots)
        #expect(controller.configuration.axisLength == 12)
        #expect(controller.configuration.axisRadius == 0.25)
        #expect(controller.configuration.axisStyle == .constantScreenWidth)
    }

    @Test("GridAxisSettings(controller:) reads the live values and nothing else differently")
    func settingsReadTheController() {
        let controller = ViewportController(configuration: Self.configuration(for: .axisStyle))
        let bounds = BoundingBox(min: SIMD3(-3, -2, 0), max: SIMD3(4, 5, 2))
        let created = GridAxisSettings(configuration: controller.configuration, sceneBounds: bounds)
        // Unchanged, it is the settings the configuration gives.
        #expect(GridAxisSettings(controller: controller, sceneBounds: bounds) == created)

        controller.gridStyle = .dots
        controller.axisLength = 9
        controller.axisRadius = 0.4
        controller.axisStyle = .constantScreenWidth
        let live = GridAxisSettings(controller: controller, sceneBounds: bounds)
        var expected = created
        expected.gridStyle = .dots
        expected.axisLength = 9
        expected.axisRadius = 0.4
        expected.axisStyle = .constantScreenWidth
        #expect(live == expected)
        // The configuration the controller keeps is not the live value.
        #expect(
            GridAxisSettings(configuration: controller.configuration, sceneBounds: bounds) != live)
    }

    @Test("A live nil goes back to the automatic length and radius, not to the configuration's")
    func nilIsAutomatic() {
        var config = Self.configuration(for: .axisStyle)
        config.axisLength = 3
        config.axisRadius = 0.1
        let controller = ViewportController(configuration: config)
        let bounds = BoundingBox(min: SIMD3(-3, -2, 0), max: SIMD3(4, 5, 2))
        #expect(GridAxisSettings(controller: controller, sceneBounds: bounds).axisLength == 3)

        controller.axisLength = nil
        controller.axisRadius = nil
        let automatic = GridAxisSettings(controller: controller, sceneBounds: bounds)
        let length = GridAxisGeometry.resolvedAxisLength(explicit: nil, sceneBounds: bounds)
        #expect(automatic.axisLength == length)
        #expect(length != 3)
        #expect(
            automatic.axisRadius
                == GridAxisGeometry.resolvedAxisRadius(
                    explicit: nil, style: .cylinder, axisLength: length))
        // And with no scene the automatic length is the empty-scene one.
        #expect(
            GridAxisSettings(controller: controller).axisLength
                == GridAxisGeometry.emptySceneAxisLength)

        // An explicit value after nil wins again.
        controller.axisLength = 5
        controller.axisRadius = 0.2
        let explicit = GridAxisSettings(controller: controller, sceneBounds: bounds)
        #expect(explicit.axisLength == 5 && explicit.axisRadius == 0.2)
    }

    @Test("OffscreenRenderOptions(matching:) copies the live grid style and axes")
    func matchingCopiesLiveValues() {
        var config = Self.configuration(for: .axisStyle)
        config.axisLength = 3
        config.axisRadius = 0.1
        let controller = ViewportController(configuration: config)
        controller.gridStyle = .dots
        controller.axisLength = 7
        controller.axisRadius = 0.5
        controller.axisStyle = .constantScreenWidth
        var options = OffscreenRenderOptions(matching: controller, width: 32, height: 32)
        #expect(options.gridStyle == .dots)
        #expect(options.axisLength == 7)
        #expect(options.axisRadius == 0.5)
        #expect(options.axisStyle == .constantScreenWidth)

        // A nil is copied as nil (automatic), not replaced by the configuration's value.
        controller.axisLength = nil
        controller.axisRadius = nil
        options = OffscreenRenderOptions(matching: controller, width: 32, height: 32)
        #expect(options.axisLength == nil)
        #expect(options.axisRadius == nil)
    }

    @Test("The live and the headless renderer build the same settings from one controller")
    func liveAndHeadlessAgree() {
        let controller = ViewportController(configuration: Self.configuration(for: .axisStyle))
        let bounds = BoundingBox(min: SIMD3(-3, -2, 0), max: SIMD3(4, 5, 2))
        let background = SIMD4<Float>(0.1, 0.2, 0.3, 1)
        func settings() -> (live: GridAxisSettings, headless: GridAxisSettings) {
            let options = OffscreenRenderOptions(matching: controller, width: 32, height: 32)
            return (
                GridAxisSettings(
                    controller: controller, sceneBounds: bounds, background: background),
                GridAxisSettings(options: options, sceneBounds: bounds, background: background)
            )
        }
        #expect(settings().live == settings().headless)

        controller.gridStyle = .dots
        controller.axisLength = 9
        controller.axisRadius = 0.4
        controller.axisStyle = .constantScreenWidth
        #expect(settings().live == settings().headless)
        controller.axisLength = nil
        controller.axisRadius = nil
        #expect(settings().live == settings().headless)
    }

    // MARK: What is drawn

    @Test(
        "The live frame follows each setting: the bytes equal a controller created with it",
        arguments: Setting.allCases)
    func liveFrameFollowsSetting(setting: Setting) throws {
        let base = Self.configuration(for: setting)
        guard let live = Self.made(base) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let start = try #require(Self.frame(live.renderer))

        setting.apply(to: live.controller)
        let changed = try #require(Self.frame(live.renderer))
        #expect(changed != start, "\(setting): the frame did not change")

        var changedConfig = base
        setting.apply(to: &changedConfig)
        let created = try #require(Self.made(changedConfig))
        #expect(
            changed == Self.frame(created.renderer),
            "\(setting): a live change draws differently from a controller created with it")

        setting.reset(on: live.controller, to: base)
        #expect(Self.frame(live.renderer) == start, "\(setting): put back, the frame differs")
    }

    @Test(
        "The headless render of matching options follows each setting too",
        arguments: Setting.allCases)
    func offscreenFollowsSetting(setting: Setting) throws {
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let base = Self.configuration(for: setting)
        let controller = ViewportController(configuration: base)
        let start = try Self.pixels(renderer, controller)

        setting.apply(to: controller)
        let changed = try Self.pixels(renderer, controller)
        #expect(changed != start, "\(setting): the offscreen frame did not change")

        var changedConfig = base
        setting.apply(to: &changedConfig)
        #expect(
            changed == (try Self.pixels(renderer, ViewportController(configuration: changedConfig)))
        )

        setting.reset(on: controller, to: base)
        #expect(try Self.pixels(renderer, controller) == start)
    }

    @Test("A live nil draws the scene-scaled axes again, live and headless")
    func nilDrawsAutomaticAxes() throws {
        guard let offscreen = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        // From above, a 10 x 10 slab hides an axis shorter than 5; the automatic 7.5 pokes out.
        var config = Self.configuration(for: .axisLength)
        config.displayMode = .unlit
        config.initialCameraState = CameraState(distance: 30)
        let bodies = [Self.slab]
        func red(_ bgra: [UInt8]) -> Int { GridAxisRenderingTests.redPixels(bgra).count }

        // Created with nil: the automatic axes show past the slab.
        let created = try #require(Self.made(config, bodies: bodies))
        let automatic = try #require(Self.frame(created.renderer))
        #expect(red(automatic) > 0, "automatic axes hidden")
        let automaticOffscreen = try Self.pixels(offscreen, created.controller, bodies: bodies)

        // Written to 2, they stay inside it; written back to nil, they are the same frame again.
        created.controller.axisLength = 2
        let short = try #require(Self.frame(created.renderer))
        #expect(red(short) == 0, "explicit 2 is visible")
        #expect(try red(Self.pixels(offscreen, created.controller, bodies: bodies)) == 0)
        created.controller.axisLength = nil
        #expect(Self.frame(created.renderer) == automatic)
        #expect(
            try Self.pixels(offscreen, created.controller, bodies: bodies) == automaticOffscreen)

        // A controller created with 2 and then given nil draws what one created with nil draws.
        var explicit = config
        explicit.axisLength = 2
        let fromExplicit = try #require(Self.made(explicit, bodies: bodies))
        #expect(red(try #require(Self.frame(fromExplicit.renderer))) == 0)
        fromExplicit.controller.axisLength = nil
        #expect(Self.frame(fromExplicit.renderer) == automatic)
        #expect(
            try Self.pixels(offscreen, fromExplicit.controller, bodies: bodies)
                == automaticOffscreen)
    }

    @Test("A live nil draws the automatic axis radius again")
    func nilDrawsAutomaticRadius() throws {
        let base = Self.configuration(for: .axisRadius)
        let created = try #require(Self.made(base))
        let automatic = try #require(Self.frame(created.renderer))

        var fixed = base
        fixed.axisRadius = 0.3
        let fromFixed = try #require(Self.made(fixed))
        let thick = try #require(Self.frame(fromFixed.renderer))
        #expect(thick != automatic)
        fromFixed.controller.axisRadius = nil
        #expect(Self.frame(fromFixed.renderer) == automatic)
    }

    @Test("The four settings reach the frame together, as one change")
    func settingsChangeTogether() throws {
        var base = Self.configuration(for: .axisLength)
        base.showGrid = true
        guard let live = Self.made(base) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let start = try #require(Self.frame(live.renderer))
        live.controller.gridStyle = .dots
        live.controller.axisLength = 6
        live.controller.axisRadius = 0.3
        live.controller.axisStyle = .constantScreenWidth

        var config = base
        config.gridStyle = .dots
        config.axisLength = 6
        config.axisRadius = 0.3
        config.axisStyle = .constantScreenWidth
        let created = try #require(Self.made(config))
        let changed = try #require(Self.frame(live.renderer))
        #expect(changed != start)
        #expect(changed == Self.frame(created.renderer))
    }

    @Test("Axes and grid that are never changed draw the same bytes with and without a no-op write")
    func unchangedSettingsAreUnchanged() throws {
        var base = Self.configuration(for: .axisLength)
        base.showGrid = true
        base.axisLength = 6
        let untouched = try #require(Self.made(base))
        let rewritten = try #require(Self.made(base))
        rewritten.controller.gridStyle = base.gridStyle
        rewritten.controller.axisLength = base.axisLength
        rewritten.controller.axisRadius = base.axisRadius
        rewritten.controller.axisStyle = base.axisStyle
        let first = try #require(Self.frame(untouched.renderer))
        #expect(first == Self.frame(rewritten.renderer))
        // And the axes are on screen, so the comparison means something.
        #expect(GridAxisRenderingTests.redPixels(first).count > 20)
    }

    // MARK: The orthographic eye

    @Test("The orthographic eye bounds follow the live axes, not the configuration's")
    func orthographicEyeBoundsFollowLiveAxes() {
        var config = Self.configuration(for: .axisLength)
        var camera = config.effectiveInitialCameraState
        camera.isOrthographic = true
        config.initialCameraState = camera
        let controller = ViewportController(configuration: config)
        let bodies = [ViewportBody.box(id: "box", width: 1, height: 1, depth: 1)]

        let automatic = controller.orthographicEyeBounds(of: bodies)
        controller.axisLength = 50
        let long = controller.orthographicEyeBounds(of: bodies)
        #expect((automatic?.max.x ?? 0) < 10, "automatic axes reach \(automatic?.max.x ?? -1)")
        #expect((long?.max.x ?? 0) >= 50, "live 50-unit axes reach \(long?.max.x ?? -1)")

        // Back to automatic: the same bounds as at the start.
        controller.axisLength = nil
        #expect(controller.orthographicEyeBounds(of: bodies) == automatic)

        // The radius counts too: a thick axis pushes the bounds out sideways.
        controller.axisLength = 4
        let thin = controller.orthographicEyeBounds(of: bodies)
        controller.axisRadius = 3
        let thick = controller.orthographicEyeBounds(of: bodies)
        #expect((thick?.min.x ?? 0) < (thin?.min.x ?? 0), "radius did not reach the eye bounds")
    }
}
