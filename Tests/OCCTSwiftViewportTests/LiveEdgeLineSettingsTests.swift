// LiveEdgeLineSettingsTests.swift
// OCCTSwiftViewport Tests
//
// `ViewportController.edgeLineConfiguration` (issue #286): the edge line style (width, dash
// pattern, quad expansion) a host can change after the controller exists, as a line-width or
// dashed-line control does. Both renderers read it from the controller for each frame, and
// `OffscreenRenderOptions(matching:)` copies the live value. The reference for every pixel check
// is a controller created with the style in its configuration, which is how the setting worked
// before: a live change must draw the same bytes and pick the same primitives, and changing back
// must give what the controller drew at the start. Each kind of line that takes the style is its
// own scene: a mesh's edges, an edge-only body's, an analytic arc, an overlay-layer body's edges,
// and the lattice of a heightfield in `.wireframe` and in `.shadedWithEdges`.

import CoreGraphics
import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

/// One kind of line that takes `EdgeLineConfiguration`, with the frame it is drawn in.
enum EdgeLineScene: CaseIterable, CustomStringConvertible {
    case meshEdges, wire, arcs, overlayEdges, latticeWireframe, latticeOverSurface

    var description: String {
        switch self {
        case .meshEdges: "mesh edges"
        case .wire: "edge-only body"
        case .arcs: "arcs"
        case .overlayEdges: "overlay edges"
        case .latticeWireframe: "lattice (.wireframe)"
        case .latticeOverSurface: "lattice (.shadedWithEdges)"
        }
    }

    var isLattice: Bool { self == .latticeWireframe || self == .latticeOverSurface }

    @MainActor
    var size: Int { isLattice ? LatticeScene.size : EdgeRenderingGapsTests.size }

    @MainActor
    var background: SIMD4<Float> { isLattice ? HeightfieldScene.background : SIMD4(0, 0, 0, 1) }

    @MainActor
    var camera: CameraState {
        isLattice ? LatticeScene.topDown : EdgeRenderingGapsTests.orthoCamera
    }

    var displayMode: DisplayMode {
        switch self {
        case .latticeWireframe: .wireframe
        default: .shadedWithEdges
        }
    }

    /// A dash pattern that leaves visible gaps at this scene's scale (world units, or the
    /// lattice's tile units).
    var dashPattern: EdgeLineDashPattern {
        isLattice
            ? EdgeLineDashPattern(dashLength: 6, gapLength: 6)
            : EdgeLineDashPattern(kind: .dashed, dashLength: 0.4, gapLength: 0.4)
    }

    @MainActor
    func bodies() throws -> [ViewportBody] {
        switch self {
        case .meshEdges: return [EdgeRenderingGapsTests.meshedBodyWithLine()]
        case .wire: return [EdgeRenderingGapsTests.wire()]
        case .arcs: return [EdgeRenderingGapsTests.arcBody()]
        case .overlayEdges:
            var body = EdgeRenderingGapsTests.wire()
            body.renderLayer = .overlay
            return [body]
        case .latticeWireframe, .latticeOverSurface:
            return [
                LatticeScene.body(try LatticeScene.flatField(), color: ShadedEdgesScene.pale)
            ]
        }
    }
}

/// What a test changes, as the from and to styles for a scene.
enum EdgeLineChange: CaseIterable, CustomStringConvertible {
    case width, dash, nativeLines

    var description: String {
        switch self {
        case .width: "width"
        case .dash: "dash"
        case .nativeLines: "quad expansion off"
        }
    }

    func from(_ scene: EdgeLineScene) -> EdgeLineConfiguration {
        switch self {
        case .width: EdgeLineConfiguration(width: 1)
        case .dash: EdgeLineConfiguration(width: 3)
        case .nativeLines: EdgeLineConfiguration(width: 5)
        }
    }

    func to(_ scene: EdgeLineScene) -> EdgeLineConfiguration {
        switch self {
        case .width: EdgeLineConfiguration(width: 5)
        case .dash: EdgeLineConfiguration(width: 3, dashPattern: scene.dashPattern)
        case .nativeLines: EdgeLineConfiguration(width: 5, useQuadExpansion: false)
        }
    }
}

/// Whether two styles are the same in every field.
private func same(_ a: EdgeLineConfiguration, _ b: EdgeLineConfiguration) -> Bool {
    a.width == b.width && a.dashPattern == b.dashPattern
        && a.useQuadExpansion == b.useQuadExpansion
}

@MainActor
@Suite("edgeLineConfiguration changes on a live controller (#286)")
struct LiveEdgeLineSettingsTests {

    typealias Scene = EdgeLineScene
    typealias Change = EdgeLineChange

    // MARK: Rigs

    struct Rig {
        let scene: Scene
        let bodies: [ViewportBody]
        let controller: ViewportController
        let renderer: ViewportRenderer
    }

    private static func rig(_ scene: Scene, edge: EdgeLineConfiguration) throws -> Rig? {
        let bodies = try scene.bodies()
        var config = ViewportConfiguration()
        config.initialCameraState = scene.camera
        config.edgeLineConfiguration = edge
        config.backgroundColor = scene.background
        config.showViewCube = false
        config.msaaSampleCount = 1
        config.enableSilhouettes = false
        config.pickingConfiguration = PickingConfiguration(isEnabled: true, pickRadius: 0)
        var lighting = LightingConfiguration.threePoint
        lighting.shadowsEnabled = false
        lighting.enableSSAO = false
        config.lightingConfiguration = lighting
        let controller = ViewportController(configuration: config)
        controller.displayMode = scene.displayMode
        controller.lightingConfiguration = lighting
        controller.showGrid = false
        controller.showAxes = false
        controller.enableTAA = false
        guard let renderer = ViewportRenderer(controller: controller, bodies: .constant(bodies))
        else { return nil }
        return Rig(scene: scene, bodies: bodies, controller: controller, renderer: renderer)
    }

    private static func liveFrame(_ rig: Rig) -> [UInt8]? {
        rig.renderer.renderHeadlessBGRA(
            width: rig.scene.size, height: rig.scene.size,
            backgroundColor: rig.scene.background, frameCount: 2)
    }

    private static func offscreenFrame(
        _ renderer: OffscreenRenderer, _ rig: Rig
    ) -> [UInt8]? {
        let size = rig.scene.size
        var options = OffscreenRenderOptions(matching: rig.controller, width: size, height: size)
        options.appearance = .light
        options.backgroundColor = rig.scene.background
        options.msaaSampleCount = 1
        guard let image = renderer.render(bodies: rig.bodies, options: options) else {
            return nil
        }
        return GridAxisRenderingTests.readBGRA(image)
    }

    /// The pixels the style draws (not the background), so a comparison means something.
    private static func inked(_ pixels: [UInt8], _ scene: Scene) -> Int {
        let bg = scene.background
        let target = [bg.z, bg.y, bg.x].map { UInt8($0 * 255) }
        return stride(from: 0, to: pixels.count, by: 4).filter { i in
            (0..<3).contains { abs(Int(pixels[i + $0]) - Int(target[$0])) > 12 }
        }.count
    }

    // MARK: The property

    @Test("The controller starts from its configuration, which stays as it was created")
    func seededFromConfiguration() {
        let defaults = ViewportController()
        #expect(
            same(
                defaults.edgeLineConfiguration,
                ViewportController.defaultConfiguration.edgeLineConfiguration))

        var config = ViewportConfiguration()
        let dashed = EdgeLineConfiguration(
            width: 2.5, dashPattern: .dashed, useQuadExpansion: false)
        config.edgeLineConfiguration = dashed
        let controller = ViewportController(configuration: config)
        #expect(same(controller.edgeLineConfiguration, dashed))

        controller.edgeLineConfiguration = .bold
        #expect(same(controller.edgeLineConfiguration, .bold))
        #expect(same(controller.configuration.edgeLineConfiguration, dashed))
    }

    @Test("OffscreenRenderOptions(matching:) copies the live edge line style")
    func matchingCopiesLiveValue() {
        var config = ViewportConfiguration()
        config.edgeLineConfiguration = EdgeLineConfiguration(width: 2)
        let controller = ViewportController(configuration: config)
        #expect(
            same(
                OffscreenRenderOptions(matching: controller, width: 32, height: 32)
                    .edgeLineConfiguration, config.edgeLineConfiguration))

        let live = EdgeLineConfiguration(
            width: 6, dashPattern: .dashDot, useQuadExpansion: false)
        controller.edgeLineConfiguration = live
        let options = OffscreenRenderOptions(matching: controller, width: 32, height: 32)
        #expect(same(options.edgeLineConfiguration, live))
        // The configuration the controller keeps is not the live value.
        #expect(same(controller.configuration.edgeLineConfiguration, config.edgeLineConfiguration))
    }

    // MARK: What is drawn, live

    @Test(
        "The live frame follows a change of style for every kind of line: the bytes equal a controller created with it",
        arguments: Scene.allCases, Change.allCases)
    func liveFrameFollowsChange(scene: Scene, change: Change) throws {
        guard let live = try Self.rig(scene, edge: change.from(scene)) else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let start = try #require(Self.liveFrame(live))
        #expect(Self.inked(start, scene) > 30, "\(scene): nothing is drawn: vacuous")

        live.controller.edgeLineConfiguration = change.to(scene)
        let changed = try #require(Self.liveFrame(live))
        #expect(changed != start, "\(scene), \(change): the frame did not change")

        let created = try #require(try Self.rig(scene, edge: change.to(scene)))
        #expect(
            changed == Self.liveFrame(created),
            "\(scene), \(change): a live change draws differently from a controller created with it"
        )

        live.controller.edgeLineConfiguration = change.from(scene)
        #expect(
            Self.liveFrame(live) == start, "\(scene), \(change): put back, the frame differs")
    }

    @Test(
        "The headless render of matching options follows a change of style for every kind of line",
        arguments: Scene.allCases, Change.allCases)
    func offscreenFrameFollowsChange(scene: Scene, change: Change) throws {
        guard let renderer = OffscreenRenderer(),
            let live = try Self.rig(scene, edge: change.from(scene))
        else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        let start = try #require(Self.offscreenFrame(renderer, live))
        #expect(Self.inked(start, scene) > 30, "\(scene): nothing is drawn: vacuous")

        live.controller.edgeLineConfiguration = change.to(scene)
        let changed = try #require(Self.offscreenFrame(renderer, live))
        #expect(changed != start, "\(scene), \(change): the offscreen frame did not change")

        let created = try #require(try Self.rig(scene, edge: change.to(scene)))
        #expect(
            changed == Self.offscreenFrame(renderer, created),
            "\(scene), \(change): a live change renders differently from a controller created with it"
        )

        live.controller.edgeLineConfiguration = change.from(scene)
        #expect(
            Self.offscreenFrame(renderer, live) == start,
            "\(scene), \(change): put back, the offscreen frame differs")
    }

    @Test("A style that is never changed draws the same bytes with and without a no-op write")
    func unchangedStyleIsUnchanged() throws {
        for scene in Scene.allCases {
            let style = EdgeLineConfiguration(width: 3, dashPattern: scene.dashPattern)
            guard let untouched = try Self.rig(scene, edge: style),
                let rewritten = try Self.rig(scene, edge: style)
            else {
                Issue.record("Metal device unavailable; skipping")
                return
            }
            rewritten.controller.edgeLineConfiguration = style
            let first = try #require(Self.liveFrame(untouched))
            #expect(first == Self.liveFrame(rewritten), "\(scene)")
            #expect(Self.inked(first, scene) > 30, "\(scene): nothing is drawn: vacuous")
        }
    }

    @Test("A write before the first frame is the style of that frame")
    func writeBeforeFirstFrame() throws {
        for scene in [Scene.arcs, .latticeWireframe] {
            let target = EdgeLineConfiguration(width: 6, dashPattern: scene.dashPattern)
            guard let early = try Self.rig(scene, edge: .default),
                let created = try Self.rig(scene, edge: target)
            else {
                Issue.record("Metal device unavailable; skipping")
                return
            }
            early.controller.edgeLineConfiguration = target
            #expect(Self.liveFrame(early) == Self.liveFrame(created), "\(scene)")
        }
    }

    // MARK: What is picked

    /// The live pick of every second pixel of the rig's frame, row by row.
    private static func snapshot(_ rig: PickParityRig) async -> [PickResult?] {
        var results: [PickResult?] = []
        for y in stride(from: 1, to: PickParityRig.size, by: 2) {
            for x in stride(from: 1, to: PickParityRig.size, by: 2) {
                results.append(await rig.livePick(SIMD2(x, y)))
            }
        }
        return results
    }

    private static func edgeHits(_ snapshot: [PickResult?], body: String) -> Int {
        snapshot.filter { $0?.kind == .edge && $0?.bodyID == body }.count
    }

    private static let pickBodies = [
        pickableBox("a", at: SIMD3(-1, 0, 0)), pickableArcBox("b", at: SIMD3(1, 0.1, 0.3)),
    ]

    /// Changes the style on a live rig and checks that the pick follows: the same primitives as a
    /// rig created with it, from both renderers, and put back, as it was.
    private func expectPickFollows(
        from: EdgeLineConfiguration, to: EdgeLineConfiguration, widens: Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let rig = try PickParityRig(bodies: Self.pickBodies, edge: from)
        let start = await Self.snapshot(rig)
        let boxStart = Self.edgeHits(start, body: "a")
        let arcStart = Self.edgeHits(start, body: "b")
        #expect(boxStart > 10, "\(boxStart) box edge hits: vacuous", sourceLocation: sourceLocation)

        rig.controller.edgeLineConfiguration = to
        // The pick texture is rewritten by each frame, so the change is read from the next one.
        #expect(rig.redraw(), sourceLocation: sourceLocation)
        let changed = await Self.snapshot(rig)
        let boxChanged = Self.edgeHits(changed, body: "a")
        let arcChanged = Self.edgeHits(changed, body: "b")
        if widens {
            #expect(
                boxChanged > boxStart, "box edges: \(boxStart) -> \(boxChanged)",
                sourceLocation: sourceLocation)
            #expect(
                arcChanged > arcStart, "arcs: \(arcStart) -> \(arcChanged)",
                sourceLocation: sourceLocation)
        } else {
            #expect(
                boxChanged < boxStart, "box edges: \(boxStart) -> \(boxChanged)",
                sourceLocation: sourceLocation)
            #expect(
                arcChanged < arcStart, "arcs: \(arcStart) -> \(arcChanged)",
                sourceLocation: sourceLocation)
        }

        // The same as a controller created with the style.
        let created = try PickParityRig(bodies: Self.pickBodies, edge: to)
        #expect(await Self.snapshot(created) == changed, sourceLocation: sourceLocation)

        // The headless pick follows the live one through `OffscreenRenderOptions(matching:)`.
        let comparison = await rig.compare(step: 2, options: rig.currentOptions())
        rig.expectParity(comparison, sourceLocation: sourceLocation)
        // And the options made before the change would not have: the comparison can tell.
        let stale = await rig.compare(step: 2, options: rig.options)
        #expect(!stale.mismatches.isEmpty, "stale options matched", sourceLocation: sourceLocation)

        rig.controller.edgeLineConfiguration = from
        #expect(rig.redraw(), sourceLocation: sourceLocation)
        #expect(await Self.snapshot(rig) == start, sourceLocation: sourceLocation)
    }

    @Test("The pick footprint of edges and arcs follows a live width: wider, more of them")
    func pickFootprintFollowsWidth() async throws {
        try await expectPickFollows(
            from: EdgeLineConfiguration(width: 1), to: EdgeLineConfiguration(width: 9),
            widens: true)
    }

    @Test("Quad expansion off narrows the pick footprint to the 1 px line it draws")
    func pickFootprintFollowsNativeLines() async throws {
        try await expectPickFollows(
            from: EdgeLineConfiguration(width: 9),
            to: EdgeLineConfiguration(width: 9, useQuadExpansion: false), widens: false)
    }

    @Test("The pick footprint of a heightfield lattice follows a live width in both renderers")
    func latticePickFollowsWidth() async throws {
        let scene = Scene.latticeWireframe
        let thin = EdgeLineConfiguration(width: 1)
        let wide = EdgeLineConfiguration(width: 9)
        guard let live = try Self.rig(scene, edge: thin), let offscreen = OffscreenRenderer()
        else {
            Issue.record("Metal device unavailable; skipping")
            return
        }
        func snapshot(_ rig: Rig) async -> [PickResult?] {
            _ = Self.liveFrame(rig)
            var results: [PickResult?] = []
            for y in stride(from: 1, to: scene.size, by: 3) {
                for x in stride(from: 1, to: scene.size, by: 3) {
                    results.append(
                        await withCheckedContinuation { continuation in
                            rig.renderer.performPick(at: SIMD2(x, y)) {
                                continuation.resume(returning: $0)
                            }
                        })
                }
            }
            return results
        }
        let start = await snapshot(live)
        live.controller.edgeLineConfiguration = wide
        let changed = await snapshot(live)
        let startHits = start.compactMap { $0 }.count
        let changedHits = changed.compactMap { $0 }.count
        #expect(startHits > 20, "\(startHits) lattice hits: vacuous")
        #expect(changedHits > startHits * 2, "\(startHits) -> \(changedHits)")

        let created = try #require(try Self.rig(scene, edge: wide))
        #expect(await snapshot(created) == changed)

        // The headless pick map from the live controller's options agrees pixel for pixel.
        var options = OffscreenRenderOptions(
            matching: live.controller, width: scene.size, height: scene.size)
        options.appearance = .light
        options.msaaSampleCount = 1
        let map = try #require(offscreen.renderPickMap(bodies: live.bodies, options: options))
        var mismatches = 0
        var index = 0
        for y in stride(from: 1, to: scene.size, by: 3) {
            for x in stride(from: 1, to: scene.size, by: 3) {
                if map.pick(at: SIMD2(x, y)) != changed[index] { mismatches += 1 }
                index += 1
            }
        }
        #expect(
            mismatches == 0, "\(mismatches) of \(index) lattice picks differ from the live pick")

        live.controller.edgeLineConfiguration = thin
        #expect(await snapshot(live) == start)
    }
}
