// LiveThemingSettingsTests.swift
// OCCTSwiftViewport Tests
//
// `ViewportController.selectionTint`, `hoverTint`, `selectionOutline`, `hoverOutline`,
// `backgroundColor` and `darkModeBackgroundColor` (issue #287): the theme a host can change after
// the controller exists, without losing the camera, the selection or the hover state. Both
// renderers read the tints and outlines from the controller for each frame, `GridAxisSettings`
// takes its fallback background from it, `MetalViewportView` takes the colour for the current
// appearance from it, and `OffscreenRenderOptions(matching:)` copies the live values. The reference
// for every pixel check is a controller created with the value in its configuration, which is how
// the setting worked before: a live change must draw the same bytes, and changing back must draw
// what the controller drew at the start.

import Combine
import CoreGraphics
import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

#if os(macOS)
    import AppKit
    import MetalKit
    import SwiftUI
#endif

private let frameWidth = 160
private let frameHeight = 120
private let black = SIMD4<Float>(0, 0, 0, 1)
private let orange = SIMD3<Float>(1.0, 0.5, 0.0)
private let green = SIMD3<Float>(0.0, 1.0, 0.0)

@MainActor
@Suite("Theme settings change on a live controller (#287)")
struct LiveThemingSettingsTests {

    /// The four tint and outline settings, so a test can run once for each.
    enum Style: CaseIterable, CustomStringConvertible {
        case selectionTint, hoverTint, selectionOutline, hoverOutline

        var description: String {
            switch self {
            case .selectionTint: "selectionTint"
            case .hoverTint: "hoverTint"
            case .selectionOutline: "selectionOutline"
            case .hoverOutline: "hoverOutline"
            }
        }

        /// A value other than the default, strong enough to draw a different frame.
        var tint: SelectionTintStyle {
            switch self {
            case .selectionTint: SelectionTintStyle(color: orange, strength: 0.6)
            default: SelectionTintStyle(color: green, strength: 0.6)
            }
        }

        var outline: SelectionOutlineStyle {
            switch self {
            case .selectionOutline: SelectionOutlineStyle(color: orange, width: 6)
            default: SelectionOutlineStyle(color: green, width: 6)
            }
        }

        @MainActor
        func apply(to controller: ViewportController) {
            switch self {
            case .selectionTint: controller.selectionTint = tint
            case .hoverTint: controller.hoverTint = tint
            case .selectionOutline: controller.selectionOutline = outline
            case .hoverOutline: controller.hoverOutline = outline
            }
        }

        func apply(to configuration: inout ViewportConfiguration) {
            switch self {
            case .selectionTint: configuration.selectionTint = tint
            case .hoverTint: configuration.hoverTint = tint
            case .selectionOutline: configuration.selectionOutline = outline
            case .hoverOutline: configuration.hoverOutline = outline
            }
        }

        @MainActor
        func reset(on controller: ViewportController, to configuration: ViewportConfiguration) {
            switch self {
            case .selectionTint: controller.selectionTint = configuration.selectionTint
            case .hoverTint: controller.hoverTint = configuration.hoverTint
            case .selectionOutline: controller.selectionOutline = configuration.selectionOutline
            case .hoverOutline: controller.hoverOutline = configuration.hoverOutline
            }
        }
    }

    /// The standard box and sphere: the sphere selected, the box hovered, nothing else drawn.
    private static func configuration() -> ViewportConfiguration {
        var config = ViewportConfiguration()
        config.initialCameraState = ViewportRenderBattery.fittedCamera(
            for: ViewportRenderBattery.standardBodies())
        config.backgroundColor = black
        config.darkModeBackgroundColor = SIMD4(0.2, 0.2, 0.3, 1)
        config.showGrid = false
        config.showAxes = false
        config.showViewCube = false
        config.enableTAA = false
        return config
    }

    /// A live renderer and the offscreen one over one controller.
    @MainActor
    struct Rig {
        let controller: ViewportController
        let live: ViewportRenderer
        let offscreen: OffscreenRenderer
        let bodies = ViewportRenderBattery.standardBodies()

        /// `nil` when there is no Metal device.
        init?(_ configuration: ViewportConfiguration, selected: Bool = true, hovered: Bool = true) {
            let controller = ViewportController(configuration: configuration)
            controller.enableTAA = false
            controller.displayMode = .shadedWithEdges
            if selected { controller.selectedBodyIDs = ["sphere"] }
            if hovered { controller.hoveredBodyID = "box" }
            guard
                let live = ViewportRenderer(
                    controller: controller,
                    bodies: .constant(ViewportRenderBattery.standardBodies())),
                let offscreen = OffscreenRenderer()
            else { return nil }
            self.controller = controller
            self.live = live
            self.offscreen = offscreen
        }

        /// The live frame, cleared to the colour the controller gives a light appearance, as
        /// `MetalViewportView` clears the `MTKView` it hosts.
        func liveFrame(isDark: Bool = false) -> [UInt8]? {
            live.renderHeadlessBGRA(
                width: frameWidth, height: frameHeight,
                backgroundColor: controller.resolvedBackgroundColor(isDark: isDark),
                frameCount: 2)
        }

        /// The headless frame from options copied from the controller, in `appearance`.
        func offscreenFrame(_ appearance: RenderAppearance = .light) -> [UInt8]? {
            var options = OffscreenRenderOptions(
                matching: controller, width: frameWidth,
                height: frameHeight)
            options.appearance = appearance
            guard let image = offscreen.render(bodies: bodies, options: options) else {
                return nil
            }
            return ParityRender.bgra(image).0
        }
    }

    // MARK: The settings

    @Test("The controller starts from its configuration, which stays as it was created")
    func seededFromConfiguration() {
        let defaults = ViewportController()
        let cad = ViewportController.defaultConfiguration
        #expect(defaults.selectionTint == cad.selectionTint)
        #expect(defaults.hoverTint == cad.hoverTint)
        #expect(defaults.selectionOutline == cad.selectionOutline)
        #expect(defaults.hoverOutline == cad.hoverOutline)
        #expect(defaults.backgroundColor == cad.backgroundColor)
        #expect(defaults.darkModeBackgroundColor == cad.darkModeBackgroundColor)

        var config = ViewportConfiguration()
        config.selectionTint = SelectionTintStyle(color: orange, strength: 0.4)
        config.hoverTint = .off
        config.selectionOutline = SelectionOutlineStyle(color: green, width: 5)
        config.hoverOutline = SelectionOutlineStyle(color: orange, width: 2)
        config.backgroundColor = SIMD4(0.9, 0.8, 0.7, 1)
        config.darkModeBackgroundColor = nil
        let controller = ViewportController(configuration: config)
        #expect(controller.selectionTint == config.selectionTint)
        #expect(controller.hoverTint == .off)
        #expect(controller.selectionOutline == config.selectionOutline)
        #expect(controller.hoverOutline == config.hoverOutline)
        #expect(controller.backgroundColor == SIMD4(0.9, 0.8, 0.7, 1))
        #expect(controller.darkModeBackgroundColor == nil)

        controller.selectionTint = .selection
        controller.hoverTint = .hover
        controller.selectionOutline = .selection
        controller.hoverOutline = .hover
        controller.backgroundColor = SIMD4(0, 0, 0, 1)
        controller.darkModeBackgroundColor = SIMD4(1, 1, 1, 1)
        #expect(controller.configuration.selectionTint == config.selectionTint)
        #expect(controller.configuration.hoverTint == .off)
        #expect(controller.configuration.selectionOutline == config.selectionOutline)
        #expect(controller.configuration.hoverOutline == config.hoverOutline)
        #expect(controller.configuration.backgroundColor == SIMD4(0.9, 0.8, 0.7, 1))
        #expect(controller.configuration.darkModeBackgroundColor == nil)
    }

    @Test("Each setting publishes, which is what updates a view that observes the controller")
    func writesPublish() {
        let controller = ViewportController(configuration: Self.configuration())
        var changes = 0
        let subscription = controller.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }

        let writes: [(String, () -> Void)] = [
            ("selectionTint", { controller.selectionTint = .off }),
            ("hoverTint", { controller.hoverTint = .off }),
            (
                "selectionOutline",
                { controller.selectionOutline = SelectionOutlineStyle(color: green, width: 1) }
            ),
            (
                "hoverOutline",
                { controller.hoverOutline = SelectionOutlineStyle(color: green, width: 1) }
            ),
            ("backgroundColor", { controller.backgroundColor = SIMD4(0.3, 0.3, 0.3, 1) }),
            ("darkModeBackgroundColor", { controller.darkModeBackgroundColor = nil }),
        ]
        for (name, write) in writes {
            let before = changes
            write()
            #expect(changes == before + 1, "\(name) did not publish")
        }
    }

    @Test("resolvedBackgroundColor(isDark:) follows the live colours, as the configuration's does")
    func resolvedBackgroundColor() {
        let light = SIMD4<Float>(0.9, 0.8, 0.7, 1)
        let dark = SIMD4<Float>(0.1, 0.2, 0.3, 1)
        var config = ViewportConfiguration()
        config.backgroundColor = light
        config.darkModeBackgroundColor = dark
        let controller = ViewportController(configuration: config)
        #expect(controller.resolvedBackgroundColor(isDark: false) == light)
        #expect(controller.resolvedBackgroundColor(isDark: true) == dark)
        // The controller and its configuration agree until something changes.
        #expect(
            controller.resolvedBackgroundColor(isDark: true)
                == config.resolvedBackgroundColor(isDark: true))

        let newLight = SIMD4<Float>(0.5, 0.5, 0.5, 1)
        let newDark = SIMD4<Float>(0.05, 0.05, 0.05, 1)
        controller.backgroundColor = newLight
        #expect(controller.resolvedBackgroundColor(isDark: false) == newLight)
        #expect(controller.resolvedBackgroundColor(isDark: true) == dark)
        controller.darkModeBackgroundColor = newDark
        #expect(controller.resolvedBackgroundColor(isDark: true) == newDark)
        controller.darkModeBackgroundColor = nil
        #expect(controller.resolvedBackgroundColor(isDark: true) == newLight)
        #expect(controller.resolvedBackgroundColor(isDark: false) == newLight)
        // What the controller was created with is unchanged.
        #expect(controller.configuration.resolvedBackgroundColor(isDark: true) == dark)
    }

    @Test("GridAxisSettings(controller:) takes its fallback background from the live colour")
    func gridColoursReadTheController() {
        let controller = ViewportController(configuration: Self.configuration())
        // Unchanged, it is what the configuration gives.
        #expect(
            GridAxisSettings(controller: controller)
                == GridAxisSettings(configuration: controller.configuration))

        let light = SIMD4<Float>(0.9, 0.9, 0.9, 1)
        controller.backgroundColor = light
        let settings = GridAxisSettings(controller: controller)
        #expect(settings.gridColors == GridAxisGeometry.GridColors(background: light))
        #expect(
            settings.gridColors
                != GridAxisSettings(configuration: controller.configuration).gridColors,
            "the grid colours still came from the configuration's background")
        // A colour the caller names wins, as the live renderer's clear colour does.
        let clear = SIMD4<Float>(0.3, 0.1, 0.1, 1)
        #expect(
            GridAxisSettings(controller: controller, background: clear).gridColors
                == GridAxisGeometry.GridColors(background: clear))
    }

    @Test("OffscreenRenderOptions(matching:) copies the live theme, with the appearance rule")
    func matchingCopiesLiveValues() {
        let controller = ViewportController(configuration: Self.configuration())
        controller.selectionTint = SelectionTintStyle(color: orange, strength: 0.3)
        controller.hoverTint = .off
        controller.selectionOutline = SelectionOutlineStyle(color: green, width: 7)
        controller.hoverOutline = SelectionOutlineStyle(color: orange, width: 1)
        controller.backgroundColor = SIMD4(0.6, 0.5, 0.4, 1)
        controller.darkModeBackgroundColor = SIMD4(0.06, 0.05, 0.04, 1)

        var options = OffscreenRenderOptions(matching: controller, width: 32, height: 32)
        #expect(options.selectionTint == controller.selectionTint)
        #expect(options.hoverTint == .off)
        #expect(options.selectionOutline == controller.selectionOutline)
        #expect(options.hoverOutline == controller.hoverOutline)
        #expect(options.backgroundColor == SIMD4(0.6, 0.5, 0.4, 1))
        #expect(options.darkModeBackgroundColor == SIMD4(0.06, 0.05, 0.04, 1))
        // Still system-appearance dependent, as before: the dark colour is picked by `appearance`.
        #expect(options.appearance == .system)
        options.appearance = .light
        #expect(options.resolvedBackgroundColor == SIMD4(0.6, 0.5, 0.4, 1))
        options.appearance = .dark
        #expect(options.resolvedBackgroundColor == SIMD4(0.06, 0.05, 0.04, 1))

        controller.darkModeBackgroundColor = nil
        options = OffscreenRenderOptions(matching: controller, width: 32, height: 32)
        options.appearance = .dark
        #expect(options.darkModeBackgroundColor == nil)
        #expect(options.resolvedBackgroundColor == SIMD4(0.6, 0.5, 0.4, 1))
    }

    // MARK: What is drawn

    @Test(
        "Both renderers follow each tint and outline: the bytes equal a controller created with it",
        arguments: Style.allCases)
    func framesFollowStyle(style: Style) throws {
        let base = Self.configuration()
        guard let rig = Rig(base) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let liveStart = try #require(rig.liveFrame())
        let offscreenStart = try #require(rig.offscreenFrame())

        style.apply(to: rig.controller)
        let liveChanged = try #require(rig.liveFrame())
        let offscreenChanged = try #require(rig.offscreenFrame())
        #expect(liveChanged != liveStart, "\(style): the live frame did not change")
        #expect(offscreenChanged != offscreenStart, "\(style): the offscreen frame did not change")

        var changedConfig = base
        style.apply(to: &changedConfig)
        let created = try #require(Rig(changedConfig))
        #expect(
            liveChanged == created.liveFrame(),
            "\(style): a live change draws differently from a controller created with it (live)")
        #expect(
            offscreenChanged == created.offscreenFrame(),
            "\(style): a live change draws differently from a controller created with it (offscreen)"
        )

        style.reset(on: rig.controller, to: base)
        #expect(rig.liveFrame() == liveStart, "\(style): put back, the live frame differs")
        #expect(
            rig.offscreenFrame() == offscreenStart,
            "\(style): put back, the offscreen frame differs"
        )
    }

    @Test("The tints and outlines of a body that is not selected or hovered change nothing")
    func unselectedBodiesAreUntouched() throws {
        let base = Self.configuration()
        guard let rig = Rig(base, selected: false, hovered: false) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let live = try #require(rig.liveFrame())
        let offscreen = try #require(rig.offscreenFrame())
        for style in Style.allCases { style.apply(to: rig.controller) }
        #expect(rig.liveFrame() == live)
        #expect(rig.offscreenFrame() == offscreen)
    }

    @Test("The live background reaches the live frame, the grid colours and the headless one")
    func backgroundReachesFrames() throws {
        var base = Self.configuration()
        base.showGrid = true
        base.showAxes = false
        guard let rig = Rig(base, selected: false, hovered: false) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let liveStart = try #require(rig.liveFrame())
        let offscreenStart = try #require(rig.offscreenFrame())

        let white = SIMD4<Float>(0.92, 0.92, 0.92, 1)
        rig.controller.backgroundColor = white
        let liveChanged = try #require(rig.liveFrame())
        let offscreenChanged = try #require(rig.offscreenFrame())
        #expect(liveChanged != liveStart)
        #expect(offscreenChanged != offscreenStart)

        // The same frames as a controller created with the colour, grid lines included: those are
        // black over the black start and mid-grey over the light one.
        var changedConfig = base
        changedConfig.backgroundColor = white
        let created = try #require(Rig(changedConfig, selected: false, hovered: false))
        #expect(liveChanged == created.liveFrame())
        #expect(offscreenChanged == created.offscreenFrame())
        // And the grid is not the start's: not just a different clear colour.
        let pixels = stride(from: 0, to: liveChanged.count, by: 4).map { liveChanged[$0 + 2] }
        #expect(Set(pixels).count > 1, "the frame is one flat colour: no grid drawn")

        rig.controller.backgroundColor = base.backgroundColor
        #expect(rig.liveFrame() == liveStart)
        #expect(rig.offscreenFrame() == offscreenStart)
    }

    @Test("The dark colour reaches the dark headless frame and only that one")
    func darkBackgroundReachesDarkFrame() throws {
        let base = Self.configuration()
        guard let rig = Rig(base, selected: false, hovered: false) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let lightStart = try #require(rig.offscreenFrame(.light))
        let darkStart = try #require(rig.offscreenFrame(.dark))
        #expect(lightStart != darkStart)

        let navy = SIMD4<Float>(0.0, 0.05, 0.3, 1)
        rig.controller.darkModeBackgroundColor = navy
        let darkChanged = try #require(rig.offscreenFrame(.dark))
        #expect(darkChanged != darkStart)
        #expect(rig.offscreenFrame(.light) == lightStart, "a dark change moved the light frame")
        var changedConfig = base
        changedConfig.darkModeBackgroundColor = navy
        let created = try #require(Rig(changedConfig, selected: false, hovered: false))
        #expect(darkChanged == created.offscreenFrame(.dark))
        // The live renderer clears to what the controller gives the dark appearance.
        #expect(rig.controller.resolvedBackgroundColor(isDark: true) == navy)
        #expect(rig.liveFrame(isDark: true) == created.liveFrame(isDark: true))

        // Opting out of dark mode: both appearances draw the light colour.
        rig.controller.darkModeBackgroundColor = nil
        #expect(rig.offscreenFrame(.dark) == lightStart)
        #expect(rig.liveFrame(isDark: true) == rig.liveFrame(isDark: false))
    }

    // MARK: The view

    #if os(macOS)
        /// A `MetalViewportView` hosted in a window that is never seen, so the view is made and
        /// SwiftUI runs its updates.
        @MainActor
        final class ViewHost {
            let window: NSWindow
            let hosting: NSHostingView<AnyView>

            init(controller: ViewportController, isDark: Bool) {
                let root = AnyView(
                    MetalViewportView(controller: controller, bodies: .constant([]))
                        .environment(\.colorScheme, isDark ? .dark : .light))
                hosting = NSHostingView(rootView: root)
                hosting.frame = NSRect(x: 0, y: 0, width: 200, height: 200)
                window = NSWindow(
                    contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered,
                    defer: false)
                window.contentView = hosting
                window.alphaValue = 0
                window.ignoresMouseEvents = true
                window.orderFrontRegardless()
            }

            deinit {
                MainActor.assumeIsolated { window.orderOut(nil) }
            }

            /// The hosted `MTKView`, once SwiftUI has made it.
            func metalView() -> MTKView? {
                func find(in view: NSView) -> MTKView? {
                    if let mtk = view as? MTKView { return mtk }
                    for sub in view.subviews {
                        if let found = find(in: sub) { return found }
                    }
                    return nil
                }
                return find(in: hosting)
            }

            /// Lets the main run loop turn, so SwiftUI and AppKit run their updates, until
            /// `condition` holds or `seconds` pass.
            @discardableResult
            func pump(seconds: TimeInterval = 5, until condition: () -> Bool) async -> Bool {
                let deadline = Date().addingTimeInterval(seconds)
                while !condition() {
                    if Date() > deadline { return false }
                    hosting.layoutSubtreeIfNeeded()
                    try? await Task.sleep(for: .milliseconds(20))
                }
                return true
            }
        }

        private func clearColor(of view: MTKView) -> SIMD4<Float> {
            let c = view.clearColor
            return SIMD4(Float(c.red), Float(c.green), Float(c.blue), Float(c.alpha))
        }

        @Test(
            "MetalViewportView follows a background change in each appearance, with no manual redraw",
            .serialized, arguments: [false, true])
        func viewFollowsBackground(isDark: Bool) async throws {
            guard MTLCreateSystemDefaultDevice() != nil else {
                Issue.record("Metal device unavailable; skipping")
                return
            }
            var config = Self.configuration()
            config.backgroundColor = SIMD4(0.8, 0.7, 0.6, 1)
            config.darkModeBackgroundColor = SIMD4(0.1, 0.2, 0.3, 1)
            let controller = ViewportController(configuration: config)
            let host = ViewHost(controller: controller, isDark: isDark)

            // `onAppear` makes the renderer, which makes the MTKView.
            let made = await host.pump { host.metalView() != nil }
            let view = try #require(host.metalView(), "the view never made its MTKView (\(made))")
            let appearance = isDark ? "dark" : "light"

            let started = isDark ? config.darkModeBackgroundColor! : config.backgroundColor
            #expect(clearColor(of: view) == started, "\(appearance): wrong start colour")

            // The appearance in use changes; the other one does not.
            let colour = SIMD4<Float>(0.25, 0.5, 0.75, 1)
            if isDark {
                controller.darkModeBackgroundColor = colour
            } else {
                controller.backgroundColor = colour
            }
            let followed = await host.pump { clearColor(of: view) == colour }
            #expect(followed, "\(appearance): the view still clears to \(clearColor(of: view))")

            // The other appearance's colour changes nothing the view shows.
            let other = SIMD4<Float>(0.9, 0.1, 0.1, 1)
            if isDark {
                controller.backgroundColor = other
            } else {
                controller.darkModeBackgroundColor = other
            }
            await host.pump(seconds: 0.5) { false }
            #expect(clearColor(of: view) == colour, "\(appearance): the other colour moved it")

            // `nil` makes the dark appearance show the light colour.
            if isDark {
                controller.darkModeBackgroundColor = nil
                let light = controller.backgroundColor
                let showsLight = await host.pump { clearColor(of: view) == light }
                #expect(showsLight, "dark with no dark colour: the view clears to the light one")
            }
        }
    #endif
}
