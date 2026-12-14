// SpikeView.swift
// Test UI for OCCTSwift Metal Demo.

import SwiftUI
import UniformTypeIdentifiers
import simd
import OCCTSwift
import OCCTSwiftViewport
import OCCTSwiftTools

/// A `DisclosureGroup` wrapped in its own `View` type.
///
/// This exists to keep the sidebar off the iOS main thread's 1 MB stack (issue #87).
/// SwiftUI's `List.body` is generic over its content and gets specialised for that
/// concrete type; Swift then reserves stack for every intermediate value in the
/// specialised function. Written inline, the sidebar's whole tree (then 23 groups of 235
/// buttons) was one type, so that single frame asked for more than 1 MB and
/// `__chkstk_darwin` hit the guard page (`EXC_BAD_ACCESS`) the moment the settings
/// sheet laid out. macOS survived on its 8 MB stack, and the Simulator survived
/// because simulator apps are macOS processes and inherit that 8 MB, so this only
/// ever reproduced on device.
///
/// Being a separate `View` is load-bearing: `List` then sees a tuple of small
/// structs, and each group's subtree is built later in its own `body` frame. A
/// computed property or an inline closure does *not* do this: it is materialised
/// into the parent's frame. Keep the sidebar's groups using this type.
private struct SidebarGroup<Content: View>: View {
    private let title: String
    @ViewBuilder private let content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        DisclosureGroup(title) { content() }
    }
}

struct SpikeView: View {
    @StateObject private var controller = ViewportController(configuration: SpikeView.makeConfiguration())

    /// Builds the viewport configuration, using the visionOS-tuned gesture preset
    /// when running on visionOS (issue #36, Phase 2).
    private static func makeConfiguration() -> ViewportConfiguration {
        #if os(visionOS)
        var gestures: GestureConfiguration = .visionOS
        #else
        var gestures: GestureConfiguration = .default
        #endif
        // View reset is opt-in. On macOS, ⇧⌘H resets to the initial view (MetalViewportView
        // handles the key itself). Other platforms would forward keys to handleKeyCombination.
        gestures.resetViewTriggers = [.keyCombination(key: "h", modifiers: [.command, .shift])]
        return ViewportConfiguration(
            rotationStyle: .turntable,
            gestureConfiguration: gestures,
            showViewCube: true,
            showAxes: true,
            showGrid: true,
            pickingConfiguration: PickingConfiguration(isEnabled: true)
        )
    }

    @StateObject private var selectionManager = SelectionManager()

    /// Stores the original (unselected) color for each body.
    @State private var originalColors: [String: SIMD4<Float>] = [:]

    @State private var bodies: [ViewportBody] = [
        .box(
            id: "box",
            width: 1.5, height: 1.5, depth: 1.5,
            color: SIMD4<Float>(0.4, 0.6, 0.9, 1.0)
        ),
        .cylinder(
            id: "cylinder",
            radius: 0.5, height: 2.0, segments: 32,
            color: SIMD4<Float>(0.9, 0.5, 0.3, 1.0)
        ),
        .sphere(
            id: "sphere",
            radius: 0.7, segments: 32, rings: 16,
            color: SIMD4<Float>(0.3, 0.8, 0.4, 1.0)
        ),
        // Edge-only body: a wireframe triangle on the ground plane
        ViewportBody(
            id: "wire-triangle",
            vertexData: [],
            indices: [],
            edges: [
                [
                    SIMD3<Float>(-1.0, 0.0, 2.0),
                    SIMD3<Float>( 1.0, 0.0, 2.0),
                    SIMD3<Float>( 0.0, 0.0, 4.0),
                    SIMD3<Float>(-1.0, 0.0, 2.0),
                ]
            ],
            color: SIMD4<Float>(1.0, 1.0, 0.0, 1.0)
        ),
        // Analytic arc edge (issue #48): a smooth circle, tessellated adaptively
        // by the renderer regardless of zoom.
        ViewportBody(
            id: "arc-circle",
            vertexData: [],
            indices: [],
            edges: [],
            arcs: [
                ViewportArc.circle(
                    center: SIMD3<Float>(0, 0.8, 0),
                    radius: 2.4,
                    xAxis: SIMD3<Float>(1, 0, 0),
                    yAxis: SIMD3<Float>(0, 1, 0)
                )
            ],
            color: SIMD4<Float>(1.0, 0.2, 0.1, 1.0)
        ),
    ]

    /// CAD metadata for sub-body selection (populated by CADFileLoader or procedural primitives).
    @State private var cadMetadata: [String: CADBodyMetadata] = [:]

    /// Original OCCTSwift shapes for export, healing, and classification.
    @State private var loadedShapes: [OCCTSwift.Shape] = []

    /// Whether a file is currently loading.
    @State private var isLoadingFile = false

    /// Error message from the last load attempt.
    @State private var loadError: String?

    /// Status message for healing/export operations.
    @State private var operationStatus: String?

    /// Controls the file importer sheet.
    @State private var showFileImporter = false

    /// Controls the export file dialog.
    @State private var showExportDialog = false
    @State private var pendingExportFormat: ExportFormat?

    /// Proximity detection result text.
    @State private var proximityInfo: String?

    /// GD&T data from STEP files.
    @State private var dimensions: [OCCTSwift.Document.Dimension] = []
    @State private var geomTolerances: [OCCTSwift.Document.GeomTolerance] = []
    @State private var datums: [OCCTSwift.Document.Datum] = []

    @State private var columnVisibility: NavigationSplitViewVisibility = .detailOnly
    @State private var showSettings = false

    @StateObject private var scriptWatcher = ScriptWatcher()

    @StateObject private var materialLibrary = MaterialLibrary()

    // Input-event inspector (issue #35 on-device verification).
    @StateObject private var inputLog = InputEventLog()
    @State private var showInputInspector = false

    var body: some View {
        viewportLayout
        .onAppear {
            // Position primitives so they don't overlap
            offsetBody(id: "box", dx: -2.5, dy: 0.75, dz: 0)
            offsetBody(id: "cylinder", dx: 0, dy: 1.0, dz: 0)
            offsetBody(id: "sphere", dx: 2.5, dy: 0.7, dz: 0)
            // Store original colors for selection highlighting
            for body in bodies {
                originalColors[body.id] = body.color
            }
            // Build procedural metadata for primitive face selection
            buildProceduralMetadata()

            // Feed the input-event inspector (issue #35).
            controller.onInputEvent = { [inputLog] event in
                inputLog.record(event)
            }

        }
        .onChange(of: controller.pickResult) {
            handleSelectionChange()
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: supportedContentTypes,
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result)
        }
        .onChange(of: showExportDialog) {
            if showExportDialog, let format = pendingExportFormat {
                showExportDialog = false
                exportShapes(format: format)
            }
        }
    }

    // MARK: - Content Types

    private var supportedContentTypes: [UTType] {
        let stepType = UTType(filenameExtension: "step") ?? .data
        let stpType = UTType(filenameExtension: "stp") ?? .data
        let stlType = UTType(filenameExtension: "stl") ?? .data
        let objType = UTType(filenameExtension: "obj") ?? .data
        let brepType = UTType(filenameExtension: "brep") ?? .data
        let brpType = UTType(filenameExtension: "brp") ?? .data
        return [stepType, stpType, stlType, objType, brepType, brpType]
    }

    // MARK: - Layout

    @ViewBuilder
    private var viewportLayout: some View {
        #if os(macOS)
        NavigationSplitView {
            sidebar
        } detail: {
            MetalViewportView(controller: controller, bodies: $bodies)
                .overlay(alignment: .topTrailing) { inputInspectorOverlay }
                .overlay(alignment: .bottom) { statusOverlay }
        }
        #else
        MetalViewportView(controller: controller, bodies: $bodies)
            .overlay(alignment: .topTrailing) { inputInspectorOverlay }
            .overlay(alignment: .topLeading) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.title2)
                        .padding(10)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityIdentifier("settingsButton")
                .padding(12)
            }
            .overlay(alignment: .bottom) { statusOverlay }
            .sheet(isPresented: $showSettings) {
                NavigationStack {
                    sidebar
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showSettings = false }
                            }
                        }
                }
                .presentationDetents([.medium, .large])
            }
        #endif
    }

    @ViewBuilder
    private var inputInspectorOverlay: some View {
        if showInputInspector {
            InputInspectorView(log: inputLog)
                .padding(12)
        }
    }

    @ViewBuilder
    private var statusOverlay: some View {
        if let status = operationStatus {
            Text(status)
                .font(.caption)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                .padding(.bottom, 8)
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List {
            SidebarGroup("Debug") {
                Toggle("Input event inspector", isOn: $showInputInspector)
                    .accessibilityIdentifier("inputInspectorToggle")
            }

            SidebarGroup("File & Tools") {
                fileSection
                exportSection
                healingSection
                analysisSection
                scriptWatcherSection
            }

            SidebarGroup("Materials") {
                MaterialEditorPanel(
                    bodies: $bodies,
                    controller: controller,
                    library: materialLibrary
                )
            }

            SidebarGroup("OCCTSwift Demos") {
                ForEach(DemoArea.allCases) { area in
                    SidebarGroup(area.title) {
                        ForEach(DemoCatalog.demos(in: area)) { demo in
                            Button(demo.title) { load(demo) }
                                .accessibilityIdentifier("demo.\(demo.id)")
                        }
                    }
                }
            }

            gdtSection

            SidebarGroup("Viewport") {
                selectionModeSection
                selectionSection
                standardViewsSection
                displayModeSection
                overlaysSection
                projectionSection
                lightingSection
                shadowSection
                dofSection
                taaSection
                debugRenderingSection
            }

            statusSection
        }
        .navigationTitle("OCCTSwift Metal Demo")
        #if os(macOS)
        .navigationSplitViewColumnWidth(min: 200, ideal: 260)
        #endif
    }

    // MARK: - File Section

    private var fileSection: some View {
        Section("File") {
            Button {
                // On iOS, dismiss the settings sheet first so the file
                // importer can present without conflicting sheets.
                showSettings = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    showFileImporter = true
                }
            } label: {
                Label("Open File (STEP/STL/OBJ/BREP)...", systemImage: "doc.badge.plus")
            }
            .disabled(isLoadingFile)

            if isLoadingFile {
                HStack {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading...")
                        .foregroundStyle(.secondary)
                }
            }

            if let error = loadError {
                Text(error)
                    .foregroundStyle(.red)
                    .font(.caption)
            }

            if let status = operationStatus {
                Text(status)
                    .foregroundStyle(.green)
                    .font(.caption)
            }
        }
    }

    // MARK: - Export Section

    private var exportSection: some View {
        Section("Export") {
            Button("Export as OBJ...") {
                pendingExportFormat = .obj
                showExportDialog = true
            }
            Button("Export as PLY...") {
                pendingExportFormat = .ply
                showExportDialog = true
            }
            Button("Export as STEP...") {
                pendingExportFormat = .step
                showExportDialog = true
            }
            Button("Export as BREP...") {
                pendingExportFormat = .brep
                showExportDialog = true
            }
        }
        .disabled(loadedShapes.isEmpty)
    }

    // MARK: - Script Watcher Section

    private var scriptWatcherSection: some View {
        Section("Script Watcher") {
            Toggle("Watch Scripts", isOn: $scriptWatcher.isWatching)

            if scriptWatcher.isWatching {
                Button("Reload") {
                    scriptWatcher.reload()
                }

                // Metadata display
                if let meta = scriptWatcher.manifestMetadata {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meta.name)
                            .font(.caption.bold())
                        if let rev = meta.revision {
                            Text("Rev \(rev)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if let source = meta.source {
                            Text(source)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if let tags = meta.tags, !tags.isEmpty {
                            Text(tags.joined(separator: ", "))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 2)
                }

                if !scriptWatcher.scriptBodies.isEmpty {
                    Text("\(scriptWatcher.scriptBodies.count) bodies loaded")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }

                if let time = scriptWatcher.lastLoadTime {
                    Text("Last: \(time.formatted(.dateTime.hour().minute().second()))")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }

                if let error = scriptWatcher.lastError {
                    Text(error)
                        .foregroundStyle(.red)
                        .font(.caption)
                }
            }

            // Gallery of available scripts
            if !scriptWatcher.availableScripts.isEmpty {
                ForEach(scriptWatcher.availableScripts) { entry in
                    Button {
                        scriptWatcher.loadScript(entry)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(entry.name)
                                    .font(.caption)
                                Text("\(entry.bodyCount) bodies · \(entry.timestamp.formatted(.dateTime.month().day().hour().minute()))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "cube")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .onChange(of: scriptWatcher.lastLoadTime) {
            guard !scriptWatcher.scriptBodies.isEmpty else { return }
            // Replace only script-prefixed bodies, keep others
            bodies.removeAll { $0.id.hasPrefix("script-") }
            bodies.append(contentsOf: scriptWatcher.scriptBodies)
            // Update shapes
            loadedShapes = scriptWatcher.scriptShapes
            // Update original colors
            for body in scriptWatcher.scriptBodies {
                originalColors[body.id] = body.color
            }
            focusOnBounds()
        }
    }

    // MARK: - Healing Section

    private var healingSection: some View {
        Section("Healing") {
            Button("Sew Faces") { applyHealing(.sew) }
            Button("Upgrade (Full Pipeline)") { applyHealing(.upgrade) }
            Button("Direct Faces") { applyHealing(.directFaces) }
            Button("Convert to BSpline") { applyHealing(.toBSpline) }
        }
        .disabled(loadedShapes.isEmpty)
    }

    // MARK: - Analysis Section

    private var analysisSection: some View {
        Section("Analysis") {
            Toggle("Curvature Overlays", isOn: $selectionManager.showCurvatureOverlays)

            Button("Check Proximity") {
                let result = selectionManager.checkProximity(
                    shapes: loadedShapes,
                    bodies: bodies,
                    metadata: cadMetadata
                )
                proximityInfo = result.info
                removeHighlights()
                bodies.append(contentsOf: result.bodies)
            }
            .disabled(loadedShapes.count < 2)

            if let info = proximityInfo {
                Text(info)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Demos

    private func load(_ demo: Demo) {
        let run = demo.run()
        bodies = run.bodies
        cadMetadata = [:]
        loadedShapes = []
        originalColors = Dictionary(
            run.bodies.map { ($0.id, $0.color) }, uniquingKeysWith: { first, _ in first })
        selectionManager.clearSelection()
        controller.clearSelection()
        // The direct-mesh demo is there to show SSAO and silhouettes on direct bodies.
        if demo.area == .viewport { controller.lightingConfiguration.enableSSAO = true }
        operationStatus =
            run.failures.isEmpty
            ? run.summary : "Failed: \(run.failures.joined(separator: ", "))"
        proximityInfo = nil
        dimensions = []
        geomTolerances = []
        datums = []
        loadError = nil
        frameCamera(on: run.bodies, from: run.view)
    }

    /// Frames `scene` seen from `view` in one animation. `focusOnBounds()` followed by
    /// `goToStandardView(_:)` does not: the second replaces the first before it has moved.
    private func frameCamera(on scene: [ViewportBody], from view: StandardView) {
        let aspect = controller.lastAspectRatio
        if let camera = view.cameraState().fit(to: scene, aspectRatio: aspect) {
            controller.animateTo(camera)
        } else {
            controller.goToStandardView(view)
        }
    }

    // MARK: - GD&T Section

    private var gdtSection: some View {
        Section("GD&T") {
            if dimensions.isEmpty && geomTolerances.isEmpty && datums.isEmpty {
                Text("No GD&T data (load STEP with PMI)")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }

            if !dimensions.isEmpty {
                ForEach(Array(dimensions.enumerated()), id: \.offset) { i, dim in
                    LabeledContent("Dim \(i)", value: Self.dimensionSummary(dim))
                }
            }

            if !geomTolerances.isEmpty {
                ForEach(Array(geomTolerances.enumerated()), id: \.offset) { i, tol in
                    LabeledContent("Tol \(i)",
                                   value: String(format: "%.4f", tol.value) + " (\(tol.type))")
                }
            }

            if !datums.isEmpty {
                ForEach(Array(datums.enumerated()), id: \.offset) { i, datum in
                    LabeledContent("Datum \(i)", value: datum.name)
                }
            }
        }
    }

    /// One line for a dimension: the nominal value (absent when the file stored none) and
    /// however its tolerance is encoded.
    private static func dimensionSummary(_ dim: OCCTSwift.Document.Dimension) -> String {
        let value = dim.value.map { String(format: "%.3f", $0) } ?? "-"
        switch dim.bounds {
        case .unset, .simple:
            return value
        case .range(let lower, let upper):
            return value + String(format: " [%.3f, %.3f]", lower, upper)
        case .plusMinus(let lower, let upper):
            return value + String(format: " [%.3f, +%.3f]", lower, upper)
        }
    }

    // MARK: - Selection Mode Section

    private var selectionModeSection: some View {
        Section("Selection Mode") {
            Picker("Mode", selection: $selectionManager.mode) {
                ForEach(SelectionMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue.capitalized).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    // MARK: - Selection Section

    private var selectionSection: some View {
        Section("Selection") {
            if let pick = controller.pickResult {
                LabeledContent("Body", value: pick.bodyID)
                LabeledContent("Triangle", value: "\(pick.triangleIndex)")

                if !selectionManager.selectionInfo.isEmpty {
                    Text(selectionManager.selectionInfo)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button("Clear Selection") {
                    controller.clearSelection()
                    selectionManager.clearSelection()
                    removeHighlights()
                    restoreAllColors()
                }
            } else {
                Text("Click a body to select")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var standardViewsSection: some View {
        Section("Standard Views") {
            Button("Fit All") { frameCamera(on: bodies, from: .isometricFrontRight) }
            Button("Top") { controller.goToStandardView(.top) }
            Button("Front") { controller.goToStandardView(.front) }
            Button("Right") { controller.goToStandardView(.right) }
            Button("Isometric") { controller.goToStandardView(.isometricFrontRight) }
        }
    }

    private var displayModeSection: some View {
        Section("Display Mode") {
            Picker("Mode", selection: $controller.displayMode) {
                ForEach(DisplayMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.inline)

            // Live x-ray surface opacity (#136): tune on device, applies in X-Ray mode.
            VStack(alignment: .leading) {
                Text("X-Ray Opacity: \(controller.xrayOpacity, specifier: "%.2f")")
                Slider(value: $controller.xrayOpacity, in: 0...1)
            }

            VStack(alignment: .leading) {
                Text("Edge Intensity: \(controller.edgeIntensity, specifier: "%.1f")")
                Slider(value: $controller.edgeIntensity, in: 0.5...10.0)
            }
        }
    }

    private var overlaysSection: some View {
        Section("Overlays") {
            Toggle("Grid", isOn: $controller.showGrid)
            Toggle("Axes", isOn: $controller.showAxes)
            Toggle("ViewCube", isOn: $controller.showViewCube)
        }
    }

    private var projectionSection: some View {
        Section("Projection") {
            Button(controller.cameraState.isOrthographic ? "Switch to Perspective" : "Switch to Orthographic") {
                controller.toggleProjection()
            }
        }
    }

    private var lightingSection: some View {
        Section("Lighting") {
            VStack(alignment: .leading) {
                Text("Specular Intensity: \(controller.lightingConfiguration.specularIntensity, specifier: "%.2f")")
                Slider(value: $controller.lightingConfiguration.specularIntensity, in: 0...1)
            }
            VStack(alignment: .leading) {
                Text("Ambient: \(controller.lightingConfiguration.ambientIntensity, specifier: "%.2f")")
                Slider(value: $controller.lightingConfiguration.ambientIntensity, in: 0...1)
            }
            VStack(alignment: .leading) {
                Text("Rim Light: \(controller.lightingConfiguration.fresnelIntensity, specifier: "%.2f")")
                Slider(value: $controller.lightingConfiguration.fresnelIntensity, in: 0...1)
            }
            VStack(alignment: .leading) {
                Text("Matcap Blend: \(controller.lightingConfiguration.matcapBlend, specifier: "%.2f")")
                Slider(value: $controller.lightingConfiguration.matcapBlend, in: 0...1)
            }
            VStack(alignment: .leading) {
                Text("Exposure: \(controller.lightingConfiguration.exposure, specifier: "%.2f")")
                Slider(value: $controller.lightingConfiguration.exposure, in: 0.5...3.0)
            }
            VStack(alignment: .leading) {
                Text("White Point: \(controller.lightingConfiguration.whitePoint, specifier: "%.2f")")
                Slider(value: $controller.lightingConfiguration.whitePoint, in: 0.5...2.0)
            }
        }
    }

    private var shadowSection: some View {
        Section("Shadows") {
            Toggle("Shadows", isOn: $controller.lightingConfiguration.shadowsEnabled)
            if controller.lightingConfiguration.shadowsEnabled {
                VStack(alignment: .leading) {
                    Text("Shadow Intensity: \(controller.lightingConfiguration.shadowIntensity, specifier: "%.2f")")
                    Slider(value: $controller.lightingConfiguration.shadowIntensity, in: 0...1)
                }
                VStack(alignment: .leading) {
                    Text("PCSS Light Size: \(controller.lightingConfiguration.shadowLightSize, specifier: "%.3f")")
                    Slider(value: $controller.lightingConfiguration.shadowLightSize, in: 0...0.1)
                }
                VStack(alignment: .leading) {
                    Text("PCSS Search Radius: \(controller.lightingConfiguration.shadowSearchRadius, specifier: "%.3f")")
                    Slider(value: $controller.lightingConfiguration.shadowSearchRadius, in: 0...0.05)
                }
            }
        }
    }

    private var dofSection: some View {
        Section("Depth of Field") {
            Toggle("Enable DoF", isOn: $controller.enableDepthOfField)
            if controller.enableDepthOfField {
                VStack(alignment: .leading) {
                    Text("Aperture: \(controller.dofAperture, specifier: "%.1f")")
                    Slider(value: $controller.dofAperture, in: 0.5...16.0)
                }
                VStack(alignment: .leading) {
                    Text("Focal Distance: \(controller.dofFocalDistance, specifier: "%.1f") (0 = auto)")
                    Slider(value: $controller.dofFocalDistance, in: 0...100.0)
                }
                VStack(alignment: .leading) {
                    Text("Max Blur: \(controller.dofMaxBlurRadius, specifier: "%.1f")")
                    Slider(value: $controller.dofMaxBlurRadius, in: 1...20)
                }
            }
        }
    }

    private var taaSection: some View {
        Section("Anti-Aliasing") {
            Toggle("Temporal AA (TAA)", isOn: $controller.enableTAA)
            if controller.enableTAA {
                VStack(alignment: .leading) {
                    Text("Blend Factor: \(controller.taaBlendFactor, specifier: "%.2f")")
                    Slider(value: $controller.taaBlendFactor, in: 0.5...0.98)
                }
                Toggle("Progressive accumulation (idle)", isOn: $controller.enableProgressiveAccumulation)
                    .help("Unbounded sub-pixel supersampling while the camera is still")
            }
        }
    }

    private var debugRenderingSection: some View {
        Section("Debug Rendering") {
            Toggle("1. Disable SSAO + Silhouettes", isOn: Binding(
                get: { !controller.lightingConfiguration.enableSSAO && !controller.enableSilhouettes },
                set: { disabled in
                    controller.lightingConfiguration.enableSSAO = !disabled
                    controller.enableSilhouettes = !disabled
                }
            ))
            Toggle("2. Disable Edges (Shaded Only)", isOn: Binding(
                get: { controller.displayMode == .shaded },
                set: { shadedOnly in
                    controller.displayMode = shadedOnly ? .shaded : .shadedWithEdges
                }
            ))
            Toggle("3. Disable Shadows", isOn: Binding(
                get: { !controller.lightingConfiguration.shadowsEnabled },
                set: { disabled in
                    controller.lightingConfiguration.shadowsEnabled = !disabled
                }
            ))
            Toggle("4. Disable Curvature", isOn: $controller.debugDisableCurvature)
            Toggle("5. Disable Tessellation", isOn: $controller.debugDisableTessellation)
        }
    }

    private var statusSection: some View {
        Section("Status") {
            LabeledContent("Distance", value: String(format: "%.1f", controller.cameraState.distance))
            LabeledContent("Projection", value: controller.cameraState.isOrthographic ? "Orthographic" : "Perspective")
            LabeledContent("Display", value: controller.displayMode.displayName)
            LabeledContent("Bodies", value: "\(bodies.filter { !$0.id.hasPrefix("highlight-") }.count)")
        }
    }

    // MARK: - Selection Handling

    private func handleSelectionChange() {
        // Remove old highlights
        removeHighlights()

        // Restore all body colors
        restoreAllColors()

        guard let result = controller.pickResult else { return }

        // Delegate to SelectionManager for sub-body selection
        selectionManager.handlePick(
            result: result,
            ndc: controller.lastPickNDC,
            bodies: bodies,
            metadata: cadMetadata,
            cameraState: controller.cameraState,
            aspectRatio: controller.lastAspectRatio,
            shapes: loadedShapes
        )

        // In body mode, brighten the selected body
        if selectionManager.mode == .body {
            if let idx = bodies.firstIndex(where: { $0.id == result.bodyID }),
               let orig = originalColors[result.bodyID] {
                bodies[idx].color = SIMD4<Float>(
                    min(orig.x + 0.3, 1.0),
                    min(orig.y + 0.3, 1.0),
                    min(orig.z + 0.3, 1.0),
                    orig.w
                )
            }
        }

        // Add highlight overlays
        bodies.append(contentsOf: selectionManager.highlightBodies)
    }

    private func removeHighlights() {
        bodies.removeAll { $0.id.hasPrefix("highlight-") }
    }

    private func restoreAllColors() {
        for i in bodies.indices {
            if let orig = originalColors[bodies[i].id] {
                bodies[i].color = orig
            }
        }
    }

    // MARK: - File Import

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            loadCADFile(url)
        case .failure(let error):
            loadError = error.localizedDescription
        }
    }

    private func loadCADFile(_ url: URL) {
        guard let format = CADFileFormat(fileExtension: url.pathExtension) else {
            loadError = "Unsupported file format: .\(url.pathExtension)"
            return
        }

        guard url.startAccessingSecurityScopedResource() else {
            loadError = "Cannot access file: permission denied"
            return
        }

        isLoadingFile = true
        loadError = nil
        operationStatus = nil

        Task {
            defer {
                url.stopAccessingSecurityScopedResource()
            }

            do {
                let result = try await CADFileLoader.load(from: url, format: format)

                bodies = result.bodies
                cadMetadata = result.metadata
                loadedShapes = result.shapes
                dimensions = result.dimensions
                geomTolerances = result.geomTolerances
                datums = result.datums

                originalColors = [:]
                for body in bodies {
                    originalColors[body.id] = body.color
                }

                proximityInfo = nil
                focusOnBounds()
                isLoadingFile = false
            } catch {
                loadError = error.localizedDescription
                isLoadingFile = false
            }
        }
    }

    // MARK: - Export

    private func exportShapes(format: ExportFormat) {
        #if os(macOS)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: format.fileExtension) ?? .data]
        panel.nameFieldStringValue = "export.\(format.fileExtension)"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            performExport(format: format, to: url)
        }
        #else
        // On iOS, export to a temp file and show share sheet
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("export.\(format.fileExtension)")
        performExport(format: format, to: tempURL)
        #endif
    }

    private func performExport(format: ExportFormat, to url: URL) {
        operationStatus = nil
        Task {
            do {
                try await ExportManager.export(shapes: loadedShapes, format: format, to: url)
                operationStatus = "Exported \(format.rawValue) to \(url.lastPathComponent)"
            } catch {
                loadError = "Export failed: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Healing

    private enum HealingOperation {
        case sew, upgrade, directFaces, toBSpline
    }

    private func applyHealing(_ operation: HealingOperation) {
        guard !loadedShapes.isEmpty else { return }
        operationStatus = nil

        var newShapes: [OCCTSwift.Shape] = []
        var anyChanged = false

        for shape in loadedShapes {
            let healed: OCCTSwift.Shape?
            switch operation {
            case .sew:
                healed = shape.sewn()
            case .upgrade:
                healed = shape.upgraded()
            case .directFaces:
                healed = shape.directFaces()
            case .toBSpline:
                healed = shape.convertedToBSpline()
            }

            if let healed {
                newShapes.append(healed)
                anyChanged = true
            } else {
                newShapes.append(shape)
            }
        }

        guard anyChanged else {
            operationStatus = "Healing had no effect on geometry"
            return
        }

        // Re-mesh healed shapes
        loadedShapes = newShapes
        var newBodies: [ViewportBody] = []
        var newMetadata: [String: CADBodyMetadata] = [:]

        for (i, shape) in newShapes.enumerated() {
            let bodyID = "healed-\(i)"
            let color = SIMD4<Float>(0.7, 0.7, 0.7, 1.0)
            let (body, meta) = CADFileLoader.shapeToBodyAndMetadata(shape, id: bodyID, color: color)
            if let body {
                newBodies.append(body)
                if let meta {
                    newMetadata[bodyID] = meta
                }
            }
        }

        bodies = newBodies
        cadMetadata = newMetadata
        originalColors = [:]
        for body in bodies {
            originalColors[body.id] = body.color
        }

        let opName: String
        switch operation {
        case .sew: opName = "Sew Faces"
        case .upgrade: opName = "Upgrade"
        case .directFaces: opName = "Direct Faces"
        case .toBSpline: opName = "Convert to BSpline"
        }
        operationStatus = "\(opName) applied successfully"
        focusOnBounds()
    }

    private func focusOnBounds() {
        var sceneMin = SIMD3<Float>(repeating: .infinity)
        var sceneMax = SIMD3<Float>(repeating: -.infinity)

        for body in bodies {
            guard let bb = body.boundingBox?.transformed(by: body.transform) else { continue }
            sceneMin = simd_min(sceneMin, bb.min)
            sceneMax = simd_max(sceneMax, bb.max)
        }

        guard sceneMin.x < sceneMax.x else { return }

        let center = (sceneMin + sceneMax) * 0.5
        let extent = simd_length(sceneMax - sceneMin)
        let distance = extent * 1.5

        controller.focusOn(point: center, distance: distance, animated: true)
    }

    // MARK: - Procedural Metadata

    /// Builds CADBodyMetadata for procedural primitives so face/edge/vertex
    /// selection works on the default scene before any STEP file is loaded.
    private func buildProceduralMetadata() {
        for body in bodies {
            guard !body.faceIndices.isEmpty || !body.edges.isEmpty else { continue }

            let edgePolylines: [(edgeIndex: Int, points: [SIMD3<Float>])] =
                body.edges.enumerated().map { (idx, polyline) in
                    (edgeIndex: idx, points: polyline)
                }

            let vertices = deduplicateEdgeEndpoints(from: edgePolylines)

            cadMetadata[body.id] = CADBodyMetadata(
                faceIndices: body.faceIndices,
                edgePolylines: edgePolylines,
                vertices: vertices
            )
        }
    }

    private func deduplicateEdgeEndpoints(
        from edgePolylines: [(edgeIndex: Int, points: [SIMD3<Float>])]
    ) -> [SIMD3<Float>] {
        let tolerance: Float = 1e-5
        var unique: [SIMD3<Float>] = []
        for polyline in edgePolylines {
            guard let first = polyline.points.first, let last = polyline.points.last else { continue }
            for endpoint in [first, last] {
                let isDuplicate = unique.contains { existing in
                    simd_distance(existing, endpoint) < tolerance
                }
                if !isDuplicate {
                    unique.append(endpoint)
                }
            }
        }
        return unique
    }

    // MARK: - Helpers

    private func offsetBody(id: String, dx: Float, dy: Float, dz: Float) {
        guard let index = bodies.firstIndex(where: { $0.id == id }) else { return }
        var body = bodies[index]
        var newVerts: [Float] = []
        let vertexStride = 6
        for i in Swift.stride(from: 0, to: body.vertexData.count, by: vertexStride) {
            newVerts.append(body.vertexData[i] + dx)
            newVerts.append(body.vertexData[i + 1] + dy)
            newVerts.append(body.vertexData[i + 2] + dz)
            newVerts.append(body.vertexData[i + 3])
            newVerts.append(body.vertexData[i + 4])
            newVerts.append(body.vertexData[i + 5])
        }
        body.vertexData = newVerts
        body.edges = body.edges.map { polyline in
            polyline.map { p in SIMD3<Float>(p.x + dx, p.y + dy, p.z + dz) }
        }
        bodies[index] = body
    }
}
