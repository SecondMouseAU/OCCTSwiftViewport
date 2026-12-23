// DrawOnChangeTests.swift
// OCCTSwiftViewport Tests
//
// Issue #303: a live viewport draws a frame only when something that affects the picture has
// changed, or while a picture is still converging. The failure to design against is a stale
// picture, which raises no error, so every way of changing it is tried here against a real
// `MTKView` driving `draw(in:)`. Each tick below is one `view.draw()`, as one refresh of the
// view's own timer is.

import Foundation
import MetalKit
import SwiftUI
import Testing
import simd

@testable import OCCTSwiftViewport

#if os(macOS)
    import AppKit
#endif

/// A viewport as `MetalViewportView` builds one, over an `MTKView` a test ticks by hand.
@MainActor
final class DrawingViewport: CustomTestStringConvertible {
    nonisolated var testDescription: String { "viewport" }

    let power = FakePowerState()
    let controller: ViewportController
    let box: BodiesBox
    let field: Heightfield
    let renderer: ViewportRenderer
    let view: MTKView

    /// A box, a sphere and a small heightfield, shaded, with no TAA.
    static func configuration() -> ViewportConfiguration {
        var lighting = LightingConfiguration.threePoint
        lighting.shadowsEnabled = false
        lighting.enableSSAO = false
        return ViewportConfiguration(
            initialCameraState: ViewportRenderBattery.fittedCamera(
                for: ViewportRenderBattery.standardBodies()),
            lightingConfiguration: lighting, showAxes: false, showGrid: false,
            pickingConfiguration: PickingConfiguration(isEnabled: true))
    }

    init(_ configuration: ViewportConfiguration = DrawingViewport.configuration()) throws {
        let controller = ViewportController(configuration: configuration, powerState: power.source)
        let field = try Heightfield(width: 8, height: 8, initialHeight: 0)
        var ground = HeightfieldScene.body(field)
        ground.transform = ViewportRenderBattery.translation(-4, -4, -2)
        let box = BodiesBox(ViewportRenderBattery.standardBodies() + [ground])
        let renderer = try #require(
            ViewportRenderer(controller: controller, bodies: box.binding),
            "Metal device unavailable")
        self.controller = controller
        self.box = box
        self.field = field
        self.renderer = renderer
        view = Self.makeView(for: renderer)
    }

    static func makeView(for renderer: ViewportRenderer) -> MTKView {
        let view = MTKView(
            frame: CGRect(x: 0, y: 0, width: 160, height: 120), device: renderer.metalDevice)
        configure(view, for: renderer)
        return view
    }

    static func configure(_ view: MTKView, for renderer: ViewportRenderer) {
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float_stencil8
        view.sampleCount = renderer.pipelineSampleCount
        view.framebufferOnly = false
        view.clearColor = MTLClearColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1)
        // Only `draw()` draws, so that a test decides when a refresh happens.
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.delegate = renderer
    }

    /// One display refresh: whether it encoded a frame.
    @discardableResult
    func tick(_ target: MTKView? = nil) -> Bool {
        let before = renderer.liveFramesDrawn
        (target ?? view).draw()
        return renderer.liveFramesDrawn > before
    }

    /// Ticks until two refreshes in a row draw nothing; the frames drawn.
    @discardableResult
    func settle(limit: Int = 700) -> Int {
        var frames = 0
        var quiet = 0
        for _ in 0..<limit {
            if tick() {
                frames += 1
                quiet = 0
            } else {
                quiet += 1
                if quiet == 2 { return frames }
            }
        }
        Issue.record("still drawing after \(limit) refreshes")
        return frames
    }

    /// A settled viewport that has drawn at least once.
    static func settled(
        _ configuration: ViewportConfiguration = DrawingViewport.configuration()
    ) throws -> DrawingViewport {
        let viewport = try DrawingViewport(configuration)
        try #require(viewport.settle() > 0, "the view drew nothing at all")
        return viewport
    }
}

/// One published property of `ViewportController`, changed.
///
/// The raw value is its name, so that a property added without a case here fails
/// `everyPublishedPropertyHasACase`.
enum ControllerChange: String, CaseIterable, Sendable {
    case cameraState, displayMode, xrayOpacity, showViewCube, showAxes, showGrid
    case showOrientationGnomon, showScaleBar, isAnimating, lightingConfiguration
    case selectionTint, hoverTint, selectionOutline, hoverOutline, backgroundColor
    case darkModeBackgroundColor, pickResult, widgetPickResult, selectedBodyIDs, hoveredBodyID
    case lastPickNDC, edgeIntensity, edgeLineConfiguration, clipPlanes, measurements
    case measurementMode, pendingMeasurementPoints, enableDepthOfField, dofAperture
    case dofFocalDistance, dofMaxBlurRadius, enableSilhouettes, silhouetteThickness
    case silhouetteIntensity, debugDisableCurvature, debugDisableTessellation, enableTAA
    case taaBlendFactor, enableProgressiveAccumulation, pickableKinds, pickFollowsDisplayMode
    case pickRadius, gridSize, gridBaseSpacing, gridSubdivisions, gridStyle, axisLength
    case axisRadius, axisStyle, renderingQuality, tessellationMaxFactor, adaptiveTessellation
    case uniformTessellationFactor, lowPowerModeResponse, isLowPowerModeEnabled
    case drawsOnlyOnChanges

    /// False for the pick results, what a tap or a hover finds: nothing draws them.
    var asksForAFrame: Bool {
        switch self {
        case .pickResult, .widgetPickResult, .lastPickNDC: return false
        default: return true
        }
    }

    /// What `apply` needs in place first, so that it changes this property and no other.
    @MainActor
    func prepare(_ viewport: DrawingViewport) {
        if self == .pendingMeasurementPoints { viewport.controller.measurementMode = .distance }
    }

    @MainActor
    func apply(_ viewport: DrawingViewport) async {
        let controller = viewport.controller
        switch self {
        case .cameraState: controller.cameraController.zoom(factor: 1.4)
        case .displayMode: controller.displayMode = .wireframe
        case .xrayOpacity: controller.xrayOpacity = 0.5
        case .showViewCube: controller.showViewCube.toggle()
        case .showAxes: controller.showAxes.toggle()
        case .showGrid: controller.showGrid.toggle()
        case .showOrientationGnomon: controller.showOrientationGnomon.toggle()
        case .showScaleBar: controller.showScaleBar.toggle()
        case .isAnimating:
            var target = controller.cameraState
            target.distance += 5
            controller.animateTo(target, duration: 1e7)
        case .lightingConfiguration: controller.lightingConfiguration.keyLight.intensity *= 0.5
        case .selectionTint: controller.selectionTint.strength = 0.1
        case .hoverTint: controller.hoverTint.strength = 0.1
        case .selectionOutline: controller.selectionOutline.width = 7
        case .hoverOutline: controller.hoverOutline.width = 7
        case .backgroundColor: controller.backgroundColor = SIMD4(0.1, 0.2, 0.3, 1)
        case .darkModeBackgroundColor: controller.darkModeBackgroundColor = nil
        case .pickResult: controller.handlePick(result: nil)
        case .widgetPickResult: controller.clearWidgetPick()
        case .selectedBodyIDs: controller.selectedBodyIDs = ["box"]
        case .hoveredBodyID: controller.hoveredBodyID = "sphere"
        case .lastPickNDC: controller.handlePick(result: nil, ndc: SIMD2(0.5, 0.5))
        case .edgeIntensity: controller.edgeIntensity = 0.2
        case .edgeLineConfiguration: controller.edgeLineConfiguration.width = 3
        case .clipPlanes: controller.clipPlanes = [ClipPlane(normal: SIMD3(1, 0, 0), distance: 0)]
        case .measurements:
            controller.measurements = [
                .distance(DistanceMeasurement(start: .zero, end: SIMD3(1, 0, 0)))
            ]
        case .pendingMeasurementPoints: controller.addMeasurementPoint(SIMD3(1, 2, 3))
        case .measurementMode: controller.measurementMode = .distance
        case .enableDepthOfField: controller.enableDepthOfField.toggle()
        case .dofAperture: controller.dofAperture = 1
        case .dofFocalDistance: controller.dofFocalDistance = 3
        case .dofMaxBlurRadius: controller.dofMaxBlurRadius = 2
        case .enableSilhouettes: controller.enableSilhouettes.toggle()
        case .silhouetteThickness: controller.silhouetteThickness = 3
        case .silhouetteIntensity: controller.silhouetteIntensity = 0.2
        case .debugDisableCurvature: controller.debugDisableCurvature.toggle()
        case .debugDisableTessellation: controller.debugDisableTessellation.toggle()
        case .enableTAA: controller.enableTAA.toggle()
        case .taaBlendFactor: controller.taaBlendFactor = 0.5
        case .enableProgressiveAccumulation: controller.enableProgressiveAccumulation.toggle()
        case .pickableKinds: controller.pickableKinds = [.face]
        case .pickFollowsDisplayMode: controller.pickFollowsDisplayMode.toggle()
        case .pickRadius: controller.pickRadius = 3
        case .gridSize: controller.gridSize = 20
        case .gridBaseSpacing: controller.gridBaseSpacing = 2
        case .gridSubdivisions: controller.gridSubdivisions = 4
        case .gridStyle: controller.gridStyle = .dots
        case .axisLength: controller.axisLength = 3
        case .axisRadius: controller.axisRadius = 0.2
        case .axisStyle: controller.axisStyle = .constantScreenWidth
        case .renderingQuality: controller.renderingQuality = .enhanced
        case .tessellationMaxFactor: controller.tessellationMaxFactor = 8
        case .adaptiveTessellation: controller.adaptiveTessellation.toggle()
        case .uniformTessellationFactor: controller.uniformTessellationFactor = .fixed(4)
        case .lowPowerModeResponse: controller.lowPowerModeResponse = nil
        case .isLowPowerModeEnabled: await viewport.power.setLowPower(true)
        case .drawsOnlyOnChanges: controller.drawsOnlyOnChanges = false
        }
    }
}

/// One stored property of `ViewportBody`, changed behind the binding, named by the raw value.
enum BodyChange: String, CaseIterable, Sendable {
    case id, inPlaceContent, vertexData, indices, edges, arcs, faceIndices, edgeIndices
    case vertices, vertexIndices, vertexColors, vertexColorMode, vertexColorSpace, pointRadius
    case primitiveKind, triangleStyles, edgeColors, edgeColorSpace, edgeDrawRange, color
    case roughness, metallic, material, isVisible, isPickable, renderLayer, pickLayer, transform
    case meshPositions, meshNormals

    /// Stored properties only a change of another one writes.
    static let counters = ["generation", "triangleStylesGeneration", "edgeColorsGeneration"]

    @MainActor
    func apply(_ body: inout ViewportBody) throws {
        switch self {
        case .id: body.id = "renamed"
        case .inPlaceContent:
            body.heightfield = try Heightfield(width: 4, height: 4, initialHeight: 1)
        case .vertexData: body.vertexData = body.vertexData.map { $0 * 1.1 }
        case .indices: body.indices.removeLast(3)
        case .edges: body.edges.removeLast()
        case .arcs:
            body.arcs = [
                .circle(center: .zero, radius: 1, xAxis: SIMD3(1, 0, 0), yAxis: SIMD3(0, 1, 0))
            ]
        case .faceIndices: body.faceIndices = body.faceIndices.map { _ in 0 }
        case .edgeIndices: body.edgeIndices = []
        case .vertices: body.vertices = [SIMD3(0, 0, 0)]
        case .vertexIndices: body.vertexIndices = [0]
        case .vertexColors: body.vertexColors = [SIMD4(1, 0, 0, 1)]
        case .vertexColorMode: body.vertexColorMode = .multiply
        case .vertexColorSpace: body.vertexColorSpace = .linear
        case .pointRadius: body.pointRadius = 0.5
        case .primitiveKind: body.primitiveKind = .point
        case .triangleStyles:
            body.triangleStyles = [TriangleStyle(color: SIMD4(1, 0, 0, 1))]
        case .edgeColors: body.edgeColors = [SIMD4(0, 1, 0, 1)]
        case .edgeColorSpace: body.edgeColorSpace = .linear
        case .edgeDrawRange: body.edgeDrawRange = 0..<1
        case .color: body.color = SIMD4(0.1, 0.9, 0.2, 1)
        case .roughness: body.roughness = 0.05
        case .metallic: body.metallic = 0.9
        case .material: body.material = PBRMaterial(baseColor: SIMD3(1, 0, 0))
        case .isVisible: body.isVisible = false
        case .isPickable: body.isPickable = false
        case .renderLayer: body.renderLayer = .overlay
        case .pickLayer: body.pickLayer = .widget
        case .transform: body.transform = ViewportRenderBattery.translation(0, 1, 0)
        case .meshPositions: body.meshPositions = [0, 0, 0, 1, 0, 0, 0, 1, 0]
        case .meshNormals: body.meshNormals = [0, 0, 1, 0, 0, 1, 0, 0, 1]
        }
    }
}

/// An edit through the heightfield's shared handle, which publishes nothing.
enum HeightfieldEdit: String, CaseIterable, Sendable {
    case replace, replaceOffMain, ramp, rampColorSpace, skirt, recomputeHeightRange

    @MainActor
    func apply(_ field: Heightfield) async {
        let region = HeightfieldRegion(x: 1, y: 1, width: 2, height: 2)
        let heights = [Float](repeating: 1, count: 4)
        switch self {
        case .replace: field.replace(region: region, heights: heights)
        case .replaceOffMain:
            await Task.detached { field.replace(region: region, heights: heights) }.value
        case .ramp: field.ramp = [SIMD4(1, 0, 0, 1), SIMD4(0, 0, 1, 1)]
        case .rampColorSpace: field.rampColorSpace = .linear
        case .skirt: field.skirt = HeightfieldSkirt(baseHeight: -1)
        case .recomputeHeightRange: field.recomputeHeightRange()
        }
    }
}

@MainActor
@Suite("Drawing only on changes (#303)")
struct DrawOnChangeTests {

    // MARK: Idle

    @Test("An unchanged viewport encodes no frame")
    func idle() throws {
        let viewport = try DrawingViewport.settled()
        #expect(viewport.controller.drawsOnlyOnChanges)
        let drawn = viewport.renderer.liveFramesDrawn
        let calls = viewport.renderer.liveDrawCalls
        for _ in 0..<30 { #expect(!viewport.tick()) }
        #expect(viewport.renderer.liveDrawCalls == calls + 30, "the view stopped calling draw(in:)")
        #expect(viewport.renderer.liveFramesDrawn == drawn)
        // The same bodies assigned again are not a change.
        viewport.box.bodies = viewport.box.bodies
        #expect(!viewport.tick())
    }

    @Test("Opting out draws every refresh, live or from the configuration")
    func optOut() throws {
        #expect(ViewportConfiguration().drawsOnlyOnChanges)
        var config = DrawingViewport.configuration()
        config.drawsOnlyOnChanges = false
        let created = try DrawingViewport(config)
        #expect(!created.controller.drawsOnlyOnChanges)
        for _ in 0..<5 { #expect(created.tick()) }

        let live = try DrawingViewport.settled()
        live.controller.drawsOnlyOnChanges = false
        for _ in 0..<5 { #expect(live.tick()) }
        live.controller.drawsOnlyOnChanges = true
        live.settle()
        #expect(!live.tick())
    }

    // MARK: Controller

    @Test(
        "Each published property that is drawn asks for one frame",
        arguments: ControllerChange.allCases)
    func controllerChange(change: ControllerChange) async throws {
        let viewport = try DrawingViewport.settled()
        change.prepare(viewport)
        viewport.settle()
        // The change is of this property alone, so the frame is drawn for it and no other.
        let before = SettingsPictureState(viewport.controller)
        await change.apply(viewport)
        let changed = SettingsPictureState(viewport.controller).fields(differingFrom: before)
        #expect(changed == (change.asksForAFrame ? [change.rawValue] : []), "\(change)")
        #expect(viewport.tick() == change.asksForAFrame, "\(change)")
        viewport.controller.cameraController.cancelAnimation()
        if change != .drawsOnlyOnChanges {
            viewport.settle()
            #expect(!viewport.tick(), "\(change) never stops drawing")
        }
    }

    @Test("Every published property of the controller has a case above")
    func everyPublishedPropertyHasACase() throws {
        let controller = ViewportController()
        let published = Mirror(reflecting: controller).children.compactMap { child -> String? in
            guard "\(type(of: child.value))".hasPrefix("Published<"), let label = child.label
            else { return nil }
            return String(label.drop { $0 == "_" })
        }
        #expect(Set(published) == Set(ControllerChange.allCases.map(\.rawValue)))
    }

    @Test("A host's sink that changes what is drawn while a pick is published still draws")
    func changeInsideAPickSink() throws {
        let viewport = try DrawingViewport.settled()
        let controller = viewport.controller
        let sink = controller.$pickResult.dropFirst().sink { _ in
            MainActor.assumeIsolated { controller.selectedBodyIDs = ["box"] }
        }
        controller.handlePick(result: nil)
        #expect(viewport.tick())
        sink.cancel()
    }

    @Test("A camera animation and inertia draw while the camera moves, then stop")
    func cameraMotion() throws {
        let viewport = try DrawingViewport.settled()
        let camera = viewport.controller.cameraController
        var target = viewport.controller.cameraState
        target.distance += 3
        viewport.controller.animateTo(target, duration: 0.5)
        #expect(viewport.tick())
        for _ in 0..<10 where camera.advance(by: 1.0 / 60) {
            #expect(viewport.tick(), "a moved camera was not drawn")
        }
        while camera.advance(by: 1.0 / 60) {}
        camera.cancelAnimation()
        viewport.settle()
        #expect(!viewport.tick())

        camera.setAngularVelocity(SIMD2(2, 0))
        for _ in 0..<5 where camera.advance(by: 1.0 / 60) {
            #expect(viewport.tick(), "inertia was not drawn")
        }
        camera.cancelAnimation()
        viewport.settle()
        #expect(!viewport.tick())
    }

    // MARK: Bodies

    @Test("A body changed behind the binding asks for one frame", arguments: BodyChange.allCases)
    func bodyChange(change: BodyChange) throws {
        let viewport = try DrawingViewport.settled()
        try change.apply(&viewport.box.bodies[0])
        #expect(viewport.tick(), "\(change)")
        viewport.settle()
        #expect(!viewport.tick())
    }

    @Test("Every stored property of a body has a case above")
    func everyStoredPropertyHasACase() {
        let labels = Mirror(reflecting: ViewportBody.box(id: "box")).children.compactMap(\.label)
        #expect(
            Set(labels) == Set(BodyChange.allCases.map(\.rawValue) + BodyChange.counters))
    }

    @Test("Adding, removing and reordering bodies ask for a frame")
    func bodyList() throws {
        let viewport = try DrawingViewport.settled()
        viewport.box.bodies.append(.box(id: "added"))
        #expect(viewport.tick())
        viewport.settle()
        viewport.box.bodies.swapAt(0, 1)
        #expect(viewport.tick())
        viewport.settle()
        viewport.box.bodies.removeLast()
        #expect(viewport.tick())
        viewport.settle()
        viewport.box.bodies = []
        #expect(viewport.tick())
        viewport.settle()
        #expect(!viewport.tick())
    }

    @Test("A heightfield edited in place asks for a frame", arguments: HeightfieldEdit.allCases)
    func heightfield(edit: HeightfieldEdit) async throws {
        let viewport = try DrawingViewport.settled()
        if edit == .recomputeHeightRange {
            // A peak written and flattened again leaves a range recomputing it narrows.
            let region = HeightfieldRegion(x: 0, y: 0, width: 1, height: 1)
            viewport.field.replace(region: region, heights: [5])
            viewport.field.replace(region: region, heights: [0])
            viewport.settle()
        }
        await edit.apply(viewport.field)
        #expect(viewport.tick(), "\(edit)")
        viewport.settle()
        #expect(!viewport.tick())
    }

    // MARK: The view

    @Test("A new size, drawable size or clear colour asks for a frame")
    func viewGeometry() throws {
        let viewport = try DrawingViewport.settled()
        viewport.view.setFrameSize(CGSize(width: 200, height: 100))
        #expect(viewport.tick(), "resize")
        viewport.settle()
        viewport.view.autoResizeDrawable = false
        viewport.view.drawableSize = CGSize(width: 300, height: 150)
        #expect(viewport.tick(), "drawable size, as a change of display scale gives")
        viewport.settle()
        viewport.view.clearColor = MTLClearColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)
        #expect(viewport.tick(), "clear colour, as a change of appearance gives")
        viewport.settle()
        #expect(!viewport.tick())
    }

    @Test("Another view of the same renderer gets a frame of its own")
    func anotherView() throws {
        let viewport = try DrawingViewport.settled()
        let other = DrawingViewport.makeView(for: viewport.renderer)
        #expect(viewport.tick(other))
        #expect(!viewport.tick(other))
        #expect(viewport.tick())
    }

    #if os(macOS)
        @Test("A view moved into a window gets a frame")
        func movedIntoWindow() throws {
            let viewport = try DrawingViewport.settled()
            let window = NSWindow(
                contentRect: viewport.view.frame, styleMask: [.borderless], backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            window.contentView?.addSubview(viewport.view)
            #expect(viewport.tick())
            viewport.view.removeFromSuperview()
        }

        @Test("The library's view, taken out of its window and put back, is drawn again")
        func returnedToWindow() throws {
            let viewport = try DrawingViewport.settled()
            let renderer = viewport.renderer
            let view = ScrollCaptureMTKView(
                frame: CGRect(x: 0, y: 0, width: 160, height: 120), device: renderer.metalDevice)
            DrawingViewport.configure(view, for: renderer)
            let window = NSWindow(
                contentRect: view.frame, styleMask: [.borderless], backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            window.contentView?.addSubview(view)
            view.draw()
            let drawn = renderer.liveFramesDrawn
            view.draw()
            #expect(renderer.liveFramesDrawn == drawn)
            // No refresh happens while it is away, and nothing else differs on its return.
            view.removeFromSuperview()
            window.contentView?.addSubview(view)
            view.draw()
            #expect(renderer.liveFramesDrawn == drawn + 1)
            view.removeFromSuperview()
        }
    #endif

    // MARK: Announced changes

    @Test("setNeedsRedraw and the renderer's own loads ask for a frame")
    func announced() throws {
        let viewport = try DrawingViewport.settled()
        let renderer = viewport.renderer
        let pixels = [Float](repeating: 0.5, count: 8 * 4 * 4)
        var data = Data()
        for value in [Int32(8), 4] { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        pixels.withUnsafeBytes { data.append(contentsOf: $0) }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("draw-on-change-\(UUID().uuidString).hdr")
        var hdr = Data("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y 4 +X 8\n".utf8)
        for _ in 0..<4 {
            // One run-length scanline: its marker, then a run of eight for each of R, G, B, E.
            hdr.append(contentsOf: [2, 2, 0, 8, 136, 128, 136, 128, 136, 128, 136, 128])
        }
        try hdr.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let loads: [(String, () throws -> Void)] = [
            ("setNeedsRedraw", { viewport.controller.setNeedsRedraw() }),
            ("pixels", { renderer.loadEnvironmentMap(width: 8, height: 4, pixels: pixels) }),
            ("data", { renderer.loadEnvironmentMap(data: data) }),
            ("url", { try renderer.loadEnvironmentMap(url: url) }),
            ("clear", { renderer.clearEnvironmentMap() }),
            ("invalidateBuffers", { renderer.invalidateBuffers() }),
        ]
        for (name, load) in loads {
            try load()
            #expect(viewport.tick(), "\(name)")
            viewport.settle()
            #expect(!viewport.tick())
        }
    }

    /// Listed here too, so that dropping one from the controller's list fails.
    nonisolated static var notificationNames: [String] {
        var names: [Notification.Name] = [ProcessInfo.thermalStateDidChangeNotification]
        #if os(macOS)
            names += [
                NSApplication.didBecomeActiveNotification,
                NSApplication.didChangeScreenParametersNotification,
                NSWindow.didChangeOcclusionStateNotification,
                NSWindow.didDeminiaturizeNotification,
                NSWindow.didChangeScreenNotification,
                NSWindow.didChangeBackingPropertiesNotification,
            ]
        #else
            names += [
                UIApplication.willEnterForegroundNotification,
                UIApplication.didBecomeActiveNotification,
                UIScene.willEnterForegroundNotification,
                UIScene.didActivateNotification,
            ]
        #endif
        return names.map(\.rawValue)
    }

    @Test("The controller observes exactly the notifications tested here")
    func observedNotifications() {
        #expect(
            ViewportController.redrawNotifications.map(\.rawValue) == Self.notificationNames)
    }

    @Test(
        "A system notification asks for a frame, from any thread, and TAA keeps its history",
        arguments: notificationNames)
    func notification(name: String) async throws {
        var config = DrawingViewport.configuration()
        config.enableTAA = true
        let viewport = try DrawingViewport(config)
        viewport.settle()
        let accumulated = viewport.renderer.taaFrameIndex
        #expect(accumulated == 16)
        let center = viewport.power.center
        await Task.detached { center.post(name: Notification.Name(name), object: nil) }.value
        #expect(viewport.tick(), "\(name)")
        #expect(viewport.renderer.taaFrameIndex == accumulated, "\(name) restarted TAA")
        #expect(!viewport.tick())
    }

    @Test("A live frame reports how the GPU ended it")
    func frameReported() async throws {
        let viewport = try DrawingViewport.settled()
        let signal = viewport.controller.redrawSignal
        for _ in 0..<500 where signal.framesReported < viewport.renderer.liveFramesDrawn {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(signal.framesReported == viewport.renderer.liveFramesDrawn)
        #expect(signal.framesReported > 0)
    }

    @Test("A frame the GPU failed to draw is due again")
    func failedFrame() {
        let signal = RedrawSignal()
        signal.frameEnded(.completed)
        #expect(signal.revision == 0)
        signal.frameEnded(.error)
        #expect(signal.revision == 1)
    }

    @Test("A step of the governed tessellation factor starts the TAA history again")
    func governorStepRestartsHistory() throws {
        var config = DrawingViewport.configuration()
        config.renderingQuality = .enhanced
        config.adaptiveTessellation = false
        config.uniformTessellationFactor = .loadAdaptive(minimum: 4)
        config.lowPowerModeResponse = nil
        config.enableTAA = true
        let viewport = try DrawingViewport(config)
        viewport.controller.enableProgressiveAccumulation = true
        for _ in 0..<10 { viewport.tick() }
        #expect(viewport.renderer.taaFrameIndex == 10)
        let factor = try #require(viewport.renderer.lastUniformTessellationFactor)
        // The device gets hot and nothing is announced: only the factor moves.
        viewport.power.setThermalState(.serious)
        viewport.tick()
        #expect(try #require(viewport.renderer.lastUniformTessellationFactor) < factor)
        #expect(viewport.renderer.taaFrameIndex == 1)
    }

    // MARK: Convergence

    @Test(
        "A converging picture is drawn until it has converged, after any change",
        arguments: [(false, 16), (true, 256)])
    func converges(progressive: Bool, frames: Int) throws {
        let viewport = try DrawingViewport.settled()
        viewport.controller.enableTAA = true
        viewport.controller.enableProgressiveAccumulation = progressive
        #expect(viewport.settle() == frames)
        #expect(viewport.renderer.taaFrameIndex == frames)

        // A change part of the way through starts the whole run again.
        viewport.box.bodies[0].color = SIMD4(0, 1, 0, 1)
        for _ in 0..<5 { #expect(viewport.tick()) }
        viewport.controller.selectedBodyIDs = ["box"]
        #expect(viewport.settle() == frames)

        viewport.field.replace(
            region: HeightfieldRegion(x: 0, y: 0, width: 1, height: 1), heights: [1])
        #expect(viewport.settle() == frames)

        // Turned off, one frame is enough again.
        viewport.controller.enableTAA = false
        #expect(viewport.settle() == 1)
    }

    @Test("Low Power Mode switching TAA off ends the accumulation")
    func lowPowerStopsAccumulating() async throws {
        var config = DrawingViewport.configuration()
        config.enableTAA = true
        config.lowPowerModeResponse = LowPowerModeResponse(
            disabledEffects: [.temporalAntiAliasing])
        let viewport = try DrawingViewport(config)
        #expect(viewport.settle() == 16)
        await viewport.power.setLowPower(true)
        #expect(viewport.settle() == 1)
        await viewport.power.setLowPower(false)
        #expect(viewport.settle() == 16)
    }

    @Test("The load governor is drawn until its factor holds")
    func governorSettles() async throws {
        var config = DrawingViewport.configuration()
        config.renderingQuality = .enhanced
        config.adaptiveTessellation = false
        config.uniformTessellationFactor = .loadAdaptive(minimum: 4)
        config.lowPowerModeResponse = nil
        let viewport = try DrawingViewport(config)
        // At its maximum there is nothing for the governor to do.
        #expect(viewport.settle() == 1)
        // Low Power Mode halves the governor's ceiling, so its factor is below the maximum.
        await viewport.power.setLowPower(true)
        let frames = viewport.settle()
        #expect(frames >= TessellationLoadGovernor.settledFrames)
        #expect(frames <= TessellationLoadGovernor.maximumSettlingFrames + 1)
        #expect(!viewport.tick())
        viewport.controller.selectedBodyIDs = ["box"]
        #expect(viewport.settle() >= TessellationLoadGovernor.settledFrames)
    }

    @Test("A frame drawn off screen on the renderer makes the view draw again")
    func headlessFrameInBetween() async throws {
        let viewport = try DrawingViewport.settled()
        let before = await hits(viewport)
        _ = try #require(
            viewport.renderer.renderHeadlessBGRA(
                width: 64, height: 64, backgroundColor: viewport.controller.backgroundColor))
        #expect(viewport.tick())
        let after = await hits(viewport)
        #expect(after == before)
        #expect(!viewport.tick())
    }

    // MARK: Picking

    private func hits(_ viewport: DrawingViewport) async -> [String] {
        await withCheckedContinuation { continuation in
            let size = viewport.view.drawableSize
            viewport.renderer.performRegionPick(
                rect: CGRect(origin: .zero, size: size),
                around: SIMD2(Int(size.width) / 2, Int(size.height) / 2)
            ) { hits in
                let names = hits.map { "\($0.result.bodyID) \($0.result.pickValue) \($0.pixel)" }
                continuation.resume(returning: names)
            }
        }
    }

    private func region(_ viewport: DrawingViewport) async -> [String] {
        await withCheckedContinuation { continuation in
            viewport.renderer.performRegionPick(
                rect: CGRect(origin: .zero, size: viewport.view.drawableSize)
            ) { results in
                continuation.resume(returning: results.map { "\($0.bodyID) \($0.pickValue)" })
            }
        }
    }

    /// `performPick` at the pixel nearest the centre that shows `bodyID`.
    private func pick(_ viewport: DrawingViewport, at pixel: SIMD2<Int>) async -> String? {
        await withCheckedContinuation { continuation in
            viewport.renderer.performPick(at: pixel) { result in
                continuation.resume(returning: result?.bodyID)
            }
        }
    }

    private func pixel(of bodyID: String, in viewport: DrawingViewport) async -> SIMD2<Int>? {
        await withCheckedContinuation { continuation in
            let size = viewport.view.drawableSize
            viewport.renderer.performRegionPick(
                rect: CGRect(origin: .zero, size: size),
                around: SIMD2(Int(size.width) / 2, Int(size.height) / 2)
            ) { hits in
                continuation.resume(returning: hits.first { $0.result.bodyID == bodyID }?.pixel)
            }
        }
    }

    @Test("Picks on an idle view answer as picks on a view that draws every refresh")
    func pickingIdle() async throws {
        let idle = try DrawingViewport.settled()
        var config = DrawingViewport.configuration()
        config.drawsOnlyOnChanges = false
        let busy = try DrawingViewport(config)
        for _ in 0..<3 { busy.tick() }
        for _ in 0..<10 { #expect(!idle.tick()) }

        let idleHits = await hits(idle)
        let busyHits = await hits(busy)
        #expect(!idleHits.isEmpty)
        #expect(idleHits == busyHits)
        let idleRegion = await region(idle)
        let busyRegion = await region(busy)
        #expect(!idleRegion.isEmpty)
        #expect(idleRegion == busyRegion)
        let point = try #require(await pixel(of: "box", in: idle))
        let found = await pick(idle, at: point)
        #expect(found == "box")
        #expect(!idle.tick(), "a pick asked for a frame")

        // A change reaches the picks with the next refresh, as it does a view that never stops.
        idle.box.bodies[0].isPickable = false
        #expect(idle.tick())
        let after = await pick(idle, at: point)
        #expect(after != "box")
        idle.box.bodies[0].isPickable = true
        idle.box.bodies[0].transform = ViewportRenderBattery.translation(-0.7, 3, 0)
        #expect(idle.tick())
        let moved = await pick(idle, at: point)
        #expect(moved != "box")
    }

    @Test("A binding that builds new bodies on every read draws every refresh")
    func computedBinding() throws {
        let controller = ViewportController(configuration: DrawingViewport.configuration())
        let renderer = try #require(
            ViewportRenderer(
                controller: controller,
                bodies: Binding(get: { [ViewportBody.box(id: "box")] }, set: { _ in })))
        let view = DrawingViewport.makeView(for: renderer)
        for frame in 1...4 {
            view.draw()
            #expect(renderer.liveFramesDrawn == frame)
        }
    }
}
