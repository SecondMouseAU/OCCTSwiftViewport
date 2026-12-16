// ViewportController.swift
// ViewportKit
//
// Observable controller for viewport state management.

import Combine
import Foundation
import simd

#if os(macOS)
    import AppKit
#elseif os(iOS) || os(visionOS)
    import UIKit
#endif

/// Observable controller managing viewport state and interactions.
///
/// ViewportController is the main interface for controlling the viewport.
/// It manages camera state, handles user input, and coordinates with
/// the Metal renderer.
///
/// ## Example
///
/// ```swift
/// struct MyView: View {
///     @StateObject private var controller = ViewportController()
///     @State private var bodies: [ViewportBody] = [.box()]
///
///     var body: some View {
///         MetalViewportView(controller: controller, bodies: $bodies)
///             .toolbar {
///                 Button("Top") { controller.goToStandardView(.top) }
///             }
///     }
/// }
/// ```
@MainActor
public final class ViewportController: ObservableObject {

    // MARK: - Published Properties

    /// Current camera state.
    @Published public private(set) var cameraState: CameraState

    /// Current display mode.
    @Published public var displayMode: DisplayMode

    /// Opacity ceiling for surfaces in `.xray` mode, `0...1`, adjustable live.
    ///
    /// Starts at `configuration.xrayOpacity` (default `DisplayMode.defaultXRayOpacity`) and is
    /// clamped on set with `DisplayMode.clampedXRayOpacity(_:)`. Lower is more see-through; at 1
    /// x-ray surfaces are drawn opaque.
    @Published public var xrayOpacity: Float {
        didSet {
            let clamped = DisplayMode.clampedXRayOpacity(xrayOpacity)
            if clamped != xrayOpacity { xrayOpacity = clamped }
        }
    }

    /// Whether the ViewCube is visible.
    @Published public var showViewCube: Bool

    /// Whether the coordinate axes are visible.
    @Published public var showAxes: Bool

    /// Whether the grid is visible.
    @Published public var showGrid: Bool

    /// Whether the screen-space orientation gnomon (HUD corner axes) is visible.
    @Published public var showOrientationGnomon: Bool

    /// Whether the screen-space scale bar (HUD) is visible.
    @Published public var showScaleBar: Bool

    /// Whether an animation is in progress.
    ///
    /// This is `CameraController.isAnimating`, republished. A camera call made from an observer
    /// takes effect, as there.
    @Published public private(set) var isAnimating: Bool = false

    /// Lighting configuration for live adjustment.
    @Published public var lightingConfiguration: LightingConfiguration

    // MARK: - Theme (runtime-tunable)

    /// Surface tint blended into the bodies in ``selectedBodyIDs``, adjustable live.
    ///
    /// Starts at `configuration.selectionTint` (`.selection`, a faint blue). Both renderers read it
    /// for each frame they draw, so a host with a theme switch or a user-chosen selection colour
    /// assigns it and the next frame has it, with the camera, the selection and the hover state
    /// kept. `.off` removes the wash. See `ViewportConfiguration.selectionTint`.
    @Published public var selectionTint: SelectionTintStyle

    /// Surface tint for the hovered body when it is not also selected, adjustable live.
    ///
    /// Starts at `configuration.hoverTint` (`.hover`). Read for each frame drawn.
    @Published public var hoverTint: SelectionTintStyle

    /// Outline ring around the bodies in ``selectedBodyIDs``, adjustable live.
    ///
    /// Starts at `configuration.selectionOutline` (`.selection`). Read for each frame drawn; a
    /// width of 0 hides the ring. See `ViewportConfiguration.selectionOutline`.
    @Published public var selectionOutline: SelectionOutlineStyle

    /// Outline ring around the hovered body when it is not also selected, adjustable live.
    ///
    /// Starts at `configuration.hoverOutline` (`.hover`). Read for each frame drawn.
    @Published public var hoverOutline: SelectionOutlineStyle

    /// The viewport background in the light appearance, adjustable live.
    ///
    /// Starts at `configuration.backgroundColor`. `MetalViewportView` observes the controller and
    /// takes the colour for its current appearance from ``resolvedBackgroundColor(isDark:)``, so
    /// an assignment reaches the view with no redraw forced by hand, and the grid's colours, which
    /// are derived from the colour the frame clears to, follow it. In dark appearance
    /// ``darkModeBackgroundColor`` is used instead, unless that is `nil`.
    @Published public var backgroundColor: SIMD4<Float>

    /// The viewport background in the dark appearance, adjustable live, or `nil` to keep
    /// ``backgroundColor`` in both.
    ///
    /// Starts at `configuration.darkModeBackgroundColor`
    /// (`ViewportConfiguration.defaultDarkModeBackgroundColor` by default).
    @Published public var darkModeBackgroundColor: SIMD4<Float>?

    /// The background colour in effect for an appearance, from the live ``backgroundColor`` and
    /// ``darkModeBackgroundColor``.
    ///
    /// The same rule as `ViewportConfiguration.resolvedBackgroundColor(isDark:)`, over the values
    /// the controller holds now rather than the ones it was created with.
    public func resolvedBackgroundColor(isDark: Bool) -> SIMD4<Float> {
        if isDark, let dark = darkModeBackgroundColor { return dark }
        return backgroundColor
    }

    /// The most recent pick result on the user-geometry layer, or nil if nothing
    /// is selected.
    ///
    /// Pick events on bodies with `pickLayer == .widget` are routed to
    /// `widgetPickResult` instead.
    @Published public private(set) var pickResult: PickResult?

    /// The most recent pick result on the widget layer (e.g., manipulator handles
    /// from OCCTSwiftAIS), or nil.
    ///
    /// Populated for bodies with `pickLayer == .widget`.
    @Published public private(set) var widgetPickResult: PickResult?

    /// Set of currently selected body IDs.
    ///
    /// Bodies in this set render with a highlight outline.
    @Published public var selectedBodyIDs: Set<String> = []

    /// ID of the currently hovered body (mouse hover), or nil.
    @Published public var hoveredBodyID: String?

    /// NDC coordinates of the last pick tap (for sub-body selection).
    @Published public private(set) var lastPickNDC: SIMD2<Float> = .zero

    /// The modifier keys held when the last tap or click was pressed (macOS); empty elsewhere.
    ///
    /// Set together with `lastPickNDC`, before the pick is published, so it can be read from
    /// `onPick`. A click is published on release, when the keys may already be up.
    public private(set) var lastPickModifiers: ViewportModifierKeys = []

    /// Edge/wireframe intensity (0 = invisible, 1 = default and fully opaque; values above 1 act as 1).
    @Published public var edgeIntensity: Float = ViewportController.defaultEdgeIntensity

    /// The `edgeIntensity` a new controller starts with; `OffscreenRenderOptions` defaults to it.
    nonisolated public static let defaultEdgeIntensity: Float = 1.0

    /// Width, dash pattern and quad expansion of the edge lines, adjustable live.
    ///
    /// Starts at `configuration.edgeLineConfiguration`. It styles every line that takes the
    /// style: a body's edges (an edge-only body's, an overlay-layer body's too), its analytic
    /// arcs, and the lattice of a heightfield drawn in `.wireframe` or `.shadedWithEdges`. The
    /// renderer reads it for each frame it draws, so a change reaches the next frame, and the
    /// pick footprint that follows the drawn width follows it from the first pick after that
    /// frame (a pick reads the frame last drawn). A host's line-width or dashed-line
    /// control sets it without recreating the controller, which would lose the camera, the
    /// selection and the hover state. `OffscreenRenderOptions(matching:width:height:)` copies it.
    /// The value is used as given, with no clamping on the controller, as it is in the
    /// configuration. See `ViewportConfiguration.edgeLineConfiguration` and
    /// `EdgeLineConfiguration`.
    @Published public var edgeLineConfiguration: EdgeLineConfiguration

    /// Clipping planes for section views.
    ///
    /// Only enabled planes are applied, and at most ``ClipPlane/maxActivePlanes`` (4) of them,
    /// in array order. Enabled planes past the fourth are ignored by the renderer; debug builds
    /// log a warning when this is set with more.
    @Published public var clipPlanes: [ClipPlane] = [] {
        didSet {
            #if DEBUG
                let dropped = ClipPlane.activePlanes(in: clipPlanes).dropped
                if dropped > 0 {
                    NSLog(
                        "[ViewportController] %ld enabled clip plane(s) beyond the limit of %ld "
                            + "will not be applied", dropped, ClipPlane.maxActivePlanes)
                }
            #endif
        }
    }

    /// Active measurement annotations displayed on the viewport.
    @Published public var measurements: [ViewportMeasurement] = []

    /// Current measurement interaction mode.
    ///
    /// When set to anything other than `.none`, taps on geometry feed
    /// `addMeasurementPoint(_:)` instead of the selection stream, accumulating
    /// points until a measurement is complete (2 for `.distance`/`.radius`,
    /// 3 for `.angle`). Changing the mode clears any in-progress points.
    @Published public var measurementMode: MeasurementMode = .none {
        didSet {
            if measurementMode != oldValue {
                pendingMeasurementPoints.removeAll()
            }
        }
    }

    /// World-space points picked so far for the in-progress measurement, in the
    /// order they were tapped.
    ///
    /// Cleared when a measurement completes, the mode changes, or
    /// `cancelPendingMeasurement()` is called. Drives in-progress feedback
    /// (e.g. a rubber-band line) in the overlay.
    @Published public private(set) var pendingMeasurementPoints: [SIMD3<Float>] = []

    // MARK: - Post-Process Toggles (runtime-tunable)

    /// Whether depth of field is enabled, adjustable live.
    ///
    /// It needs no other effect: the composite pass that draws it runs for it with SSAO and
    /// silhouettes off (before 1.3.8 it did not, and nothing was blurred). `.wireframe` and
    /// `.unlit` run no composite, so they draw no depth of field. Off-screen renders have none.
    ///
    /// ```swift
    /// controller.enableSilhouettes = false
    /// controller.dofAperture = 0.6
    /// controller.enableDepthOfField = true
    /// ```
    @Published public var enableDepthOfField: Bool = false

    /// DoF aperture (smaller = shallower).
    @Published public var dofAperture: Float = 2.8

    /// DoF focal distance along the line of sight: from the eye in perspective, from a
    /// reference eye in front of the pivot in orthographic.
    ///
    /// 0 autofocuses on the view depth of the visible geometry's centre; see
    /// `ViewportConfiguration.dofFocalDistance`.
    @Published public var dofFocalDistance: Float = 0

    /// Maximum DoF blur radius in pixels.
    @Published public var dofMaxBlurRadius: Float = 8.0

    /// Whether screen-space edge silhouettes are drawn, adjustable live.
    ///
    /// Starts at `configuration.enableSilhouettes` (`true`). The renderers read it, with
    /// `silhouetteThickness` and `silhouetteIntensity`, for each frame they draw, so a change
    /// reaches the next frame and turning it off and on again restores the frame it had; the
    /// headless counterpart follows through `OffscreenRenderOptions(matching:width:height:)`.
    /// Silhouettes are drawn by the same composite pass that applies SSAO and depth of field. The
    /// live renderer runs it while any of the three is on and the display mode shows surfaces, so
    /// `.wireframe` and `.unlit` draw no silhouettes whatever this says. See
    /// `ViewportConfiguration.enableSilhouettes`.
    @Published public var enableSilhouettes: Bool

    /// Silhouette edge thickness, adjustable live (1 = normal, 2 = thick).
    ///
    /// Starts at `configuration.silhouetteThickness` (1). Not clamped, as the configuration's is
    /// not; it has no effect while `enableSilhouettes` is `false`.
    @Published public var silhouetteThickness: Float

    /// Silhouette edge darkness, adjustable live (0 = invisible, 1 = fully dark).
    ///
    /// Starts at `configuration.silhouetteIntensity` (0.7). Not clamped, as the configuration's is
    /// not; it has no effect while `enableSilhouettes` is `false`. At 0 with `enableSilhouettes`
    /// on the composite pass still runs, as it does for a controller created with 0.
    @Published public var silhouetteIntensity: Float

    /// Debug: disable screen-space curvature enhancement in shaded fragment.
    @Published public var debugDisableCurvature: Bool = false

    /// Debug: disable GPU tessellation (fall back to standard triangles).
    @Published public var debugDisableTessellation: Bool = false

    /// Whether temporal anti-aliasing is enabled.
    @Published public var enableTAA: Bool = false

    /// TAA blend factor (0 = no history, 1 = full history).
    @Published public var taaBlendFactor: Float = 0.9

    /// Whether progressive idle accumulation is enabled.
    ///
    /// Requires `enableTAA`. While nothing in the picture changes, history weight grows as
    /// `N/(N+1)` rather than the fixed `taaBlendFactor`, up to 256 frames. Disabled by default.
    @Published public var enableProgressiveAccumulation: Bool = false

    // MARK: - Pick Settings (runtime-tunable)

    /// The kinds the pick pass writes, adjustable live.
    ///
    /// Starts at `configuration.pickingConfiguration.pickableKinds` (every kind by default). The
    /// renderer reads it for each frame it draws, so a change reaches the pick pass from the next
    /// frame and the next `performPick` after that frame returns the new answer. In a running
    /// view that is the next display refresh; with `ViewportRenderer.renderHeadlessBGRA`, the next
    /// call. A pick taken before that frame reads the texture of the last one, except that the
    /// `pickRadius` neighbourhood choice already uses the new set. The headless pick follows
    /// through `OffscreenRenderOptions(matching:width:height:)`. The meaning of the set, and the
    /// rest of its rules, are in `PickingConfiguration.pickableKinds`.
    @Published public var pickableKinds: Set<PrimitiveKind>

    /// Whether what the pick pass writes follows the display mode, adjustable live.
    ///
    /// Starts at `configuration.pickingConfiguration.followsDisplayMode` (`true`). Taken per
    /// frame, like `pickableKinds`, and it also decides which arcs the frame samples for the
    /// pick, so the arcs a mode hides are sampled from the next frame when this turns `false`
    /// and no longer once it is `true` again. See `PickingConfiguration.followsDisplayMode`.
    @Published public var pickFollowsDisplayMode: Bool

    /// Pick tolerance in pixels for `ViewportRenderer.performPick(at:completion:)`, adjustable
    /// live.
    ///
    /// Starts at `configuration.pickingConfiguration.pickRadius` (0, the exact pixel) and is
    /// clamped to `0...32` on set. It is read when a pick is taken, so the next pick uses the new
    /// value, with no frame in between. See `PickingConfiguration.pickRadius`.
    @Published public var pickRadius: Int {
        didSet {
            let clamped = min(max(0, pickRadius), 32)
            if clamped != pickRadius { pickRadius = clamped }
        }
    }

    // MARK: - Grid Settings (runtime-tunable)

    /// Side length, in world units, of the square grid around the origin, adjustable live.
    ///
    /// Starts at `configuration.gridSize` (100). `0`, a negative value or `.infinity` leaves the
    /// grid unbounded. The renderer reads it, with `gridBaseSpacing` and `gridSubdivisions`, for
    /// each frame, so a host can size the grid to a scene it learns of after it makes the
    /// controller. See `ViewportConfiguration.gridSize`.
    @Published public var gridSize: Float

    /// Fundamental grid spacing in world units, adjustable live.
    ///
    /// Starts at `configuration.gridBaseSpacing` (1). The grid steps in powers of
    /// `gridSubdivisions` times this as the camera zooms, so 25.4 puts the lines on whole inches
    /// of a scene held in millimetres. See `ViewportConfiguration.gridBaseSpacing`.
    @Published public var gridBaseSpacing: Float

    /// The factor between grid spacing levels, adjustable live.
    ///
    /// Starts at `configuration.gridSubdivisions` (10). See
    /// `ViewportConfiguration.gridSubdivisions`.
    @Published public var gridSubdivisions: Int

    /// How the ground grid is drawn, adjustable live.
    ///
    /// Starts at `configuration.gridStyle` (`.plane`). Switching between `.plane` and `.dots`
    /// changes the next frame drawn. See `ViewportConfiguration.gridStyle`.
    @Published public var gridStyle: GridStyle

    /// Length, in world units, of each world axis from the origin, adjustable live.
    ///
    /// Starts at `configuration.axisLength` (`nil`). `nil` sizes the axes to the visible
    /// geometry, so writing `nil` goes back to automatic whatever the value was. In orthographic
    /// the controller's eye is kept in front of the axes, so a new length also re-places it.
    /// See `ViewportConfiguration.axisLength`.
    @Published public var axisLength: Float?

    /// Radius, in world units, of the axis cylinders, adjustable live.
    ///
    /// Starts at `configuration.axisRadius` (`nil`). `nil` is automatic (1 % of the axis length
    /// for `.cylinder`), so writing `nil` goes back to automatic whatever the value was. See
    /// `ViewportConfiguration.axisRadius`.
    @Published public var axisRadius: Float?

    /// How the world axes are drawn, adjustable live.
    ///
    /// Starts at `configuration.axisStyle` (`.cylinder`). It decides what `axisRadius` means
    /// and what an automatic radius is. See `ViewportConfiguration.axisStyle`.
    @Published public var axisStyle: AxisStyle

    // MARK: - Quality Settings (runtime-tunable)

    /// Rendering quality, adjustable live: down from `configuration.renderingQuality` and back.
    ///
    /// Starts at `configuration.renderingQuality`. The renderer builds the pipelines for that
    /// quality when it is created, so a lower value changes the path the next frame draws through
    /// with nothing to build (a renderer created at `.maximum` holds the tessellation pipelines
    /// `.enhanced` draws with too), and a value above the created quality draws at the created
    /// one: raising it needs a new controller and view. The value is kept as written;
    /// ``effectiveRenderingQuality`` is what is drawn. Shadows, picks and highlights follow the
    /// surface drawn, and `OffscreenRenderOptions(matching:width:height:)` takes the lower of
    /// this and the created quality. See `ViewportConfiguration.renderingQuality`.
    ///
    /// ```swift
    /// // Draw without tessellation from the next frame.
    /// controller.renderingQuality = .standard
    /// ```
    @Published public var renderingQuality: RenderingQuality

    /// Maximum tessellation factor, adjustable live: down from
    /// `configuration.tessellationMaxFactor` and back.
    ///
    /// Starts at `configuration.tessellationMaxFactor` (32). Each frame takes it clamped as the
    /// configuration's is, and no higher than the factor the pipelines were built with, which is
    /// the created value. A larger value is kept as written and draws at the created one.
    /// `OffscreenRenderOptions(matching:width:height:)` takes the lower of the two. See
    /// `ViewportConfiguration.tessellationMaxFactor`.
    @Published public var tessellationMaxFactor: Int

    /// Whether tessellation adapts to screen-space edge length, adjustable live.
    ///
    /// Starts at `configuration.adaptiveTessellation` (`true`). Read for each frame drawn.
    /// `false` tessellates uniformly at the factor ``uniformTessellationFactor`` chooses. See
    /// `ViewportConfiguration.adaptiveTessellation`.
    @Published public var adaptiveTessellation: Bool

    /// The factor used while ``adaptiveTessellation`` is `false`, adjustable live.
    ///
    /// Starts at `configuration.uniformTessellationFactor` (`.loadAdaptive()`). Read for each
    /// frame drawn. The load governor behind `.loadAdaptive` keeps its state only while it is
    /// choosing the factor: a new `minimum` or ``tessellationMaxFactor`` bounds it from the next
    /// frame, but a frame drawn adaptively, at `.fixed` or at `.standard` discards it, so coming
    /// back to `.loadAdaptive` starts at the full factor with no old frame timings. See
    /// `ViewportConfiguration.uniformTessellationFactor`.
    @Published public var uniformTessellationFactor: UniformTessellationFactor

    // MARK: - Low Power Mode

    /// What the live view gives up while the device is in Low Power Mode, adjustable live, or
    /// `nil` to opt out.
    ///
    /// Starts at `configuration.lowPowerModeResponse` (`LowPowerModeResponse.default`). It is a
    /// cap on the frames drawn, the view's frame rate and the camera's animation timer; none of
    /// the controller's settings change, so leaving Low Power Mode, or setting this to `nil`,
    /// restores them. Off-screen renders ignore it. See `LowPowerModeResponse`.
    ///
    /// ```swift
    /// // In Low Power Mode, cap the frame rate and keep shadows and ambient occlusion.
    /// controller.lowPowerModeResponse = LowPowerModeResponse(maximumFramesPerSecond: 30)
    /// // Or opt out altogether.
    /// controller.lowPowerModeResponse = nil
    /// ```
    @Published public var lowPowerModeResponse: LowPowerModeResponse? {
        didSet { applyLowPowerFrameRate() }
    }

    /// Whether the device is in Low Power Mode, updated when the system says it changed.
    @Published public private(set) var isLowPowerModeEnabled: Bool {
        didSet { applyLowPowerFrameRate() }
    }

    /// ``lowPowerModeResponse`` while Low Power Mode is on, else `nil`: the caps the live view is
    /// under now.
    public var activeLowPowerModeResponse: LowPowerModeResponse? {
        isLowPowerModeEnabled ? lowPowerModeResponse : nil
    }

    /// The frame rate the live view asks for now: `configuration.preferredFramesPerSecond`, no
    /// higher than the active Low Power Mode response allows.
    ///
    /// `MetalViewportView` keeps its view at this. A host that drives a `ViewportRenderer` from
    /// its own `MTKView` sets that view's `preferredFramesPerSecond` from it.
    public var effectivePreferredFramesPerSecond: Int {
        let preferred = configuration.preferredFramesPerSecond
        guard let cap = activeLowPowerModeResponse?.maximumFramesPerSecond else { return preferred }
        return min(preferred, max(1, cap))
    }

    /// Where the power state comes from; the renderer reads the thermal state from it too.
    let powerState: SystemPowerState

    // MARK: - Drawing

    /// Whether the live view draws a frame only when the picture has changed, adjustable live.
    ///
    /// Starts at `configuration.drawsOnlyOnChanges` (`true`). With `false` the view draws a frame
    /// at every display refresh. See `docs/reference/Views.md#drawing-only-on-changes`.
    ///
    /// ```swift
    /// // A host that adds its own passes to the view's drawable after `draw(in:)`.
    /// controller.drawsOnlyOnChanges = false
    /// ```
    @Published public var drawsOnlyOnChanges: Bool

    /// Asks the live view for a frame, for a change the library cannot see.
    ///
    /// Published properties, the bodies behind the view's binding and heightfield edits are seen
    /// without it.
    ///
    /// ```swift
    /// // Something outside the library changed what the frame should show.
    /// controller.setNeedsRedraw()
    /// ```
    public func setNeedsRedraw() {
        redrawSignal.raise()
    }

    private func applyLowPowerFrameRate() {
        cameraController.frameRateCap = activeLowPowerModeResponse?.maximumFramesPerSecond
    }

    /// The system notifications that ask for a new frame: the app or a window coming back, a
    /// change of screen, and thermal pressure, which the tessellation governor reads.
    nonisolated static var redrawNotifications: [Notification.Name] {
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
        #elseif os(iOS) || os(visionOS)
            names += [
                UIApplication.willEnterForegroundNotification,
                UIApplication.didBecomeActiveNotification,
                UIScene.willEnterForegroundNotification,
                UIScene.didActivateNotification,
            ]
        #endif
        return names
    }

    private func refreshPowerState() {
        let enabled = powerState.isLowPowerModeEnabled()
        if enabled != isLowPowerModeEnabled { isLowPowerModeEnabled = enabled }
    }

    // MARK: - Configuration

    /// Viewport configuration, as the controller was created with.
    ///
    /// Fixed for the controller's lifetime. A setting the controller publishes under the name of
    /// a field here starts from that field and is then read from the controller, so changing it
    /// there is what takes effect, while this value keeps what the controller started with:
    ///
    /// - Display: `displayMode`, `xrayOpacity`, `lightingConfiguration`, `showViewCube`,
    ///   `showAxes`, `showGrid`, `showOrientationGnomon`, `showScaleBar`.
    /// - Theming: `selectionTint`, `hoverTint`, `selectionOutline`, `hoverOutline`,
    ///   `backgroundColor`, `darkModeBackgroundColor`.
    /// - Edges and silhouettes: `edgeLineConfiguration`, `enableSilhouettes`,
    ///   `silhouetteThickness`, `silhouetteIntensity`.
    /// - Grid and axes: `gridSize`, `gridBaseSpacing`, `gridSubdivisions`, `gridStyle`,
    ///   `axisLength`, `axisRadius`, `axisStyle`.
    /// - Picking: `pickableKinds`, `pickFollowsDisplayMode`, `pickRadius`.
    /// - Quality and power: `renderingQuality`, `tessellationMaxFactor`, `adaptiveTessellation`,
    ///   `uniformTessellationFactor`, `lowPowerModeResponse`.
    /// - Drawing: `drawsOnlyOnChanges`.
    /// - Depth of field and anti-aliasing: `enableDepthOfField`, `dofAperture`,
    ///   `dofFocalDistance`, `dofMaxBlurRadius`, `enableTAA`, `taaBlendFactor`.
    ///
    /// `edgeIntensity`, `clipPlanes` and the other published properties have no configuration
    /// field. A field with no live property is read from here for the controller's lifetime.
    public let configuration: ViewportConfiguration

    // MARK: - Internal Components

    /// The camera controller managing movement.
    public let cameraController: CameraController

    /// Cancellables for Combine subscriptions.
    private var cancellables = Set<AnyCancellable>()

    /// What the live renderer cannot learn by comparing values: this controller's published
    /// changes, and what the renderer and the host say changed (`PictureState`).
    let redrawSignal = RedrawSignal()

    /// Dynamic pivot strategy for automatic orbit center adjustment.
    ///
    /// Internal so the input router's focus-on-point raycast and the public `sceneBounds(of:)`
    /// share its bounding-box cache.
    lazy var pivotStrategy = PivotStrategy()

    /// Overlay bodies' local bounds by ID, with the `boundsKey` they were read at (not
    /// `generation`: see `ViewportBody.generation`).
    private var overlayBoundsCache: [String: (key: BoundsKey, bounds: BoundingBox?)] = [:]

    /// Current aspect ratio (updated by MetalViewportView).
    public internal(set) var lastAspectRatio: Float = 1.0

    /// Records the size of the view, in points, that gestures move over.
    ///
    /// Sets `lastAspectRatio` and `CameraController.viewportHeight`, which keeps pan 1:1 with the
    /// pointer. `MetalViewportView` calls it whenever its size changes; call it yourself when
    /// you drive the controller from another view. An empty size is ignored.
    public func updateViewportSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        lastAspectRatio = Float(size.width / size.height)
        cameraController.viewportHeight = Float(size.height)
    }

    /// Coalescing work item for dynamic pivot updates.
    private var pivotWorkItem: DispatchWorkItem?

    // MARK: - Initialization

    /// The configuration `init()` uses when none is given: `.cad`.
    ///
    /// `OffscreenRenderOptions` takes its defaults from it, so a default offscreen render matches
    /// a default live viewport.
    nonisolated public static let defaultConfiguration = ViewportConfiguration.cad

    /// Creates a viewport controller with the specified configuration.
    public convenience init(
        configuration: ViewportConfiguration = ViewportController.defaultConfiguration
    ) {
        self.init(configuration: configuration, powerState: .system)
    }

    /// The designated initializer, with the source of the power state injected.
    init(configuration: ViewportConfiguration, powerState: SystemPowerState) {
        self.configuration = configuration
        self.powerState = powerState
        self.cameraState = configuration.effectiveInitialCameraState
        self.displayMode = configuration.displayMode
        self.xrayOpacity = DisplayMode.clampedXRayOpacity(configuration.xrayOpacity)
        self.showViewCube = configuration.showViewCube
        self.showAxes = configuration.showAxes
        self.showGrid = configuration.showGrid
        self.showOrientationGnomon = configuration.showOrientationGnomon
        self.showScaleBar = configuration.showScaleBar
        self.lightingConfiguration = configuration.lightingConfiguration
        self.selectionTint = configuration.selectionTint
        self.hoverTint = configuration.hoverTint
        self.selectionOutline = configuration.selectionOutline
        self.hoverOutline = configuration.hoverOutline
        self.backgroundColor = configuration.backgroundColor
        self.darkModeBackgroundColor = configuration.darkModeBackgroundColor
        self.enableDepthOfField = configuration.enableDepthOfField
        self.dofAperture = configuration.dofAperture
        self.dofFocalDistance = configuration.dofFocalDistance
        self.dofMaxBlurRadius = configuration.dofMaxBlurRadius
        self.enableSilhouettes = configuration.enableSilhouettes
        self.silhouetteThickness = configuration.silhouetteThickness
        self.silhouetteIntensity = configuration.silhouetteIntensity
        self.enableTAA = configuration.enableTAA
        self.taaBlendFactor = configuration.taaBlendFactor
        self.edgeLineConfiguration = configuration.edgeLineConfiguration
        let picking = configuration.pickingConfiguration
        self.pickableKinds = picking.pickableKinds
        self.pickFollowsDisplayMode = picking.followsDisplayMode
        self.pickRadius = min(max(0, picking.pickRadius), 32)
        self.gridSize = configuration.gridSize
        self.gridBaseSpacing = configuration.gridBaseSpacing
        self.gridSubdivisions = configuration.gridSubdivisions
        self.gridStyle = configuration.gridStyle
        self.axisLength = configuration.axisLength
        self.axisRadius = configuration.axisRadius
        self.axisStyle = configuration.axisStyle
        self.renderingQuality = configuration.renderingQuality
        self.tessellationMaxFactor = configuration.tessellationMaxFactor
        self.adaptiveTessellation = configuration.adaptiveTessellation
        self.uniformTessellationFactor = configuration.uniformTessellationFactor
        self.lowPowerModeResponse = configuration.lowPowerModeResponse
        self.isLowPowerModeEnabled = false  // read below, once subscribed
        self.drawsOnlyOnChanges = configuration.drawsOnlyOnChanges

        self.cameraController = CameraController(
            initialState: configuration.effectiveInitialCameraState)
        cameraController.rotationStyle = configuration.rotationStyle
        cameraController.minDistance = configuration.minDistance
        cameraController.maxDistance = configuration.maxDistance

        // Apply gesture configuration
        let gc = configuration.gestureConfiguration
        cameraController.orbitSensitivity = gc.orbitSensitivity
        cameraController.panSensitivity = gc.panSensitivity
        cameraController.zoomSensitivity = gc.zoomSensitivity
        cameraController.scrollZoomSensitivity = gc.scrollZoomSensitivity
        cameraController.minPanSpeed = gc.minPanSpeed
        cameraController.enableInertia = gc.enableInertia
        cameraController.dampingFactor = gc.dampingFactor
        cameraController.preferredFramesPerSecond = configuration.preferredFramesPerSecond

        // Sync zoom-toward-cursor pivot shift with dynamic pivot config
        cameraController.zoomTowardShiftsPivot = configuration.dynamicPivotConfiguration.isEnabled

        // Subscribe to camera controller updates.
        // Both objects are @MainActor so @Published already fires on main:
        // do NOT use .receive(on:) which re-dispatches asynchronously and
        // causes the renderer to read a stale cameraState for one frame.
        cameraController.$cameraState
            .sink { [weak self] state in
                self?.cameraState = state
            }
            .store(in: &cancellables)

        cameraController.$isAnimating
            .sink { [weak self] animating in
                self?.isAnimating = animating
            }
            .store(in: &cancellables)

        // Every published change is a reason to draw again and to restart TAA (#303, #305),
        // except the pick results: nothing draws them, and a host that picks on hover publishes
        // them with every move. Taking those back, rather than listing what is drawn, covers a
        // new property without a line here.
        // The closures are `@Sendable` so that a host publishing off the main thread does not
        // trap in them: the signal takes a raise from any thread.
        objectWillChange
            .sink { @Sendable [redrawSignal] _ in
                redrawSignal.raise()
            }
            .store(in: &cancellables)
        $pickResult.dropFirst()
            .sink { @Sendable [redrawSignal] _ in redrawSignal.excuse() }
            .store(in: &cancellables)
        $widgetPickResult.dropFirst()
            .sink { @Sendable [redrawSignal] _ in redrawSignal.excuse() }
            .store(in: &cancellables)
        $lastPickNDC.dropFirst()
            .sink { @Sendable [redrawSignal] _ in redrawSignal.excuse() }
            .store(in: &cancellables)

        // Notifications after which the screen may no longer show the last frame (#303). They
        // change no picture, so TAA keeps its history; what a new screen or thermal state does
        // change is seen as a new size or tessellation factor. Some are posted off the main
        // thread.
        let center = powerState.notificationCenter()
        Publishers.MergeMany(Self.redrawNotifications.map { center.publisher(for: $0) })
            .sink { @Sendable [redrawSignal] _ in
                redrawSignal.present()
            }
            .store(in: &cancellables)

        // Posted on a global queue, so this one does need `.receive(on:)` (#290).
        powerState.notificationCenter()
            .publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshPowerState()
            }
            .store(in: &cancellables)
        // Read after subscribing, so no change can fall between the two. Assigned by a method, so
        // the property's observer runs and caps the camera's timer.
        refreshPowerState()
    }

    // MARK: - Standard Views

    /// Animates to a standard view, keeping the pivot and the view's size; during an animation,
    /// the ones it is going to.
    ///
    /// - Parameters:
    ///   - view: The target standard view
    ///   - duration: Animation duration in seconds
    public func goToStandardView(_ view: StandardView, duration: Float = 0.3) {
        cameraController.animateTo(view, duration: duration)
    }

    /// Animates to a specific camera state.
    public func animateTo(_ state: CameraState, duration: Float = 0.3) {
        cameraController.animateTo(state, duration: duration)
    }

    /// Animates to a ViewCube region (face / edge / corner), preserving the pivot, distance
    /// and projection, so only the orientation changes (issue #60).
    ///
    /// During an animation those are the ones it is going to.
    public func goToRegion(_ region: ViewCubeRegion, duration: Float = 0.3) {
        var target = cameraController.destinationState
        target.rotation = region.cameraState().rotation
        cameraController.animateTo(target, duration: duration)
    }

    // MARK: - Camera Control

    /// Handles orbit gesture input: a drag delta in points, y down.
    ///
    /// This is the raw call. The model always turns with the delta, and
    /// `GestureConfiguration.dragRotation` is not applied; `dispatch(_:)` applies it.
    public func handleOrbit(translation: CGSize) {
        cameraController.orbit(
            deltaX: Float(translation.width),
            deltaY: Float(translation.height)
        )
    }

    /// Ends orbit with velocity for inertia, snapping to a nearby axis view on gentle release.
    ///
    /// `velocity` is in points per second, signed like `handleOrbit(translation:)`. The momentum
    /// starts at `GestureConfiguration.momentumScale` of it. A `.firstPerson` drag never snaps,
    /// since snapping turns the view about the pivot and would move the camera.
    public func endOrbit(velocity: CGSize) {
        defer { cameraController.endOrbitDrag() }
        let speed = sqrt(velocity.width * velocity.width + velocity.height * velocity.height)

        // If release velocity is low, check for snap to nearby axis view
        if speed < 200, cameraController.rotationStyle != .firstPerson {
            if let snapView = cameraController.nearestStandardView(threshold: 3.0) {
                // Snap the orientation only. `animateTo(StandardView)` also takes the view's
                // projection, which turned a perspective camera orthographic on a slow release.
                var target = cameraController.destinationState
                target.rotation = snapView.rotation
                cameraController.animateTo(target, duration: 0.15)
                return
            }
        }

        cameraController.setAngularVelocity(momentum(fromReleaseVelocity: velocity))
    }

    /// Converts a release velocity in points per second into the camera's momentum, in points
    /// per 1/60 s, scaled by `GestureConfiguration.momentumScale`.
    func momentum(fromReleaseVelocity velocity: CGSize) -> SIMD2<Float> {
        SIMD2(Float(velocity.width), Float(velocity.height))
            * (configuration.gestureConfiguration.momentumScale / 60)
    }

    /// Handles pan gesture input.
    public func handlePan(translation: CGSize) {
        cameraController.pan(
            deltaX: Float(translation.width),
            deltaY: Float(translation.height)
        )
    }

    /// Ends pan with velocity for inertia.
    ///
    /// `velocity` is in points per second; the momentum starts at
    /// `GestureConfiguration.momentumScale` of it.
    public func endPan(velocity: CGSize) {
        cameraController.setPanVelocity(momentum(fromReleaseVelocity: velocity))
    }

    /// Handles zoom gesture input, scaled by `GestureConfiguration.zoomSensitivity`.
    public func handleZoom(magnification: CGFloat) {
        cameraController.pinchZoom(magnification: Float(magnification))
    }

    /// Pinch zoom toward the gesture centre (NDC), so fingers stay over the same world point.
    ///
    /// The magnification is scaled by `GestureConfiguration.zoomSensitivity`.
    public func handleZoom(
        magnification: CGFloat, centerNormalized: SIMD2<Float>, aspectRatio: Float
    ) {
        cameraController.pinchZoom(
            magnification: Float(magnification), cursorNormalized: centerNormalized,
            aspectRatio: aspectRatio)
    }

    /// Handles scroll wheel zoom.
    public func handleScrollZoom(delta: CGFloat) {
        cameraController.scrollZoom(delta: Float(delta))
    }

    /// Handles scroll wheel zoom toward cursor position.
    public func handleScrollZoom(delta: CGFloat, cursorNormalized: SIMD2<Float>, aspectRatio: Float)
    {
        cameraController.scrollZoom(
            delta: Float(delta), cursorNormalized: cursorNormalized, aspectRatio: aspectRatio)
    }

    /// Handles roll gesture input.
    public func handleRoll(angle: CGFloat) {
        cameraController.roll(deltaAngle: Float(angle))
    }

    /// Focuses on a specific point.
    ///
    /// During an animation, what this does not set is taken from where the animation is going.
    public func focusOn(point: SIMD3<Float>, distance: Float? = nil, animated: Bool = true) {
        cameraController.focusOn(point: point, distance: distance, animated: animated)
    }

    /// Resets the camera to `configuration.initialCameraState`.
    public func reset(animated: Bool = true) {
        cameraController.reset(animated: animated)
    }

    // MARK: - Display Mode

    /// Cycles to the next display mode.
    public func cycleDisplayMode() {
        let modes = DisplayMode.allCases
        guard let currentIndex = modes.firstIndex(of: displayMode) else { return }
        let nextIndex = (currentIndex + 1) % modes.count
        displayMode = modes[nextIndex]
    }

    // MARK: - Toggle Methods

    /// Toggles ViewCube visibility.
    public func toggleViewCube() {
        showViewCube.toggle()
    }

    /// Toggles axes visibility.
    public func toggleAxes() {
        showAxes.toggle()
    }

    /// Toggles grid visibility.
    public func toggleGrid() {
        showGrid.toggle()
    }

    // MARK: - Projection Mode

    /// Toggles between perspective and orthographic projection.
    ///
    /// The view keeps its size at the pivot: orthographic takes the height the perspective view
    /// showed there, and perspective takes the distance that shows the orthographic height.
    /// During an animation it toggles the projection the animation is going to.
    public func toggleProjection() {
        let orthographic = !cameraController.destinationState.isOrthographic
        animateTo(
            cameraController.switchedProjection(toOrthographic: orthographic), duration: 0.3)
    }

    // MARK: - Picking

    /// Optional callback invoked when a user-geometry pick occurs.
    ///
    /// From `MetalViewportView` on macOS that is on the release of a click; a drag picks nothing.
    public var onPick: ((PickResult?) -> Void)?

    /// Optional callback invoked when a widget-layer pick occurs.
    public var onWidgetPick: ((PickResult?) -> Void)?

    /// Optional observer of the portable input-event stream, fired for every event
    /// passed to `dispatch(_:)`.
    ///
    /// Useful for debugging / HUD input inspectors; does not affect interpretation.
    /// See `ViewportInputEvent`.
    public var onInputEvent: ((ViewportInputEvent) -> Void)?

    /// Drag mode the unified pointer drag is currently interpreted as.
    ///
    /// Tracked across `dragChanged` so `dragEnded` applies the matching inertia.
    /// Internal, used by the input router (`dispatch(_:)`).
    enum InputDragMode { case orbit, pan, zoom }
    var activeInputDragMode: InputDragMode = .orbit

    /// The primary drag's pointer, in points from the view centre (y down); `nil` between drags.
    ///
    /// Internal, used by the input router.
    var inputDragPointer: SIMD2<Float>?

    /// Where the next primary drag starts, from `setDragOrigin(offsetFromCenter:)`.
    var pendingDragOrigin: SIMD2<Float>?

    /// Whether a two-finger drag is in progress.
    ///
    /// Internal, used by the input router.
    var twoFingerDragActive = false

    /// The two-finger drag's centroid, in points from the view centre (y down).
    ///
    /// `nil` between drags. Internal, used by the input router.
    var twoFingerDragPointer: SIMD2<Float>?

    /// Where the next two-finger drag starts, from `setTwoFingerDragOrigin(offsetFromCenter:)`.
    var pendingTwoFingerDragOrigin: SIMD2<Float>?

    /// Scene bodies that a `.focusOnPoint` double-tap or double-click raycasts against.
    ///
    /// `MetalViewportView` refreshes this before it dispatches a tap. Internal, used by the
    /// input router (`dispatch(_:)`).
    var inputSceneBodies: [ViewportBody] = []

    /// Optional filter constraining what the user-geometry pick stream accepts.
    ///
    /// When set, a user-geometry pick that fails the filter is treated as a miss
    /// (clearing `pickResult`), since GPU picking resolves a single primitive per
    /// pixel and has no alternate candidate to fall through to. Widget-layer picks
    /// bypass the filter, since that stream is owned by an external consumer.
    ///
    /// To make the kind underneath win instead (a face under an edge's pick band), leave the
    /// unwanted kinds out of `PickingConfiguration.pickableKinds`; the filter keeps deciding
    /// per result (body IDs, layers).
    public var selectionFilter: PickResultFilter?

    /// Called by the view layer after a GPU pick readback completes.
    ///
    /// Routes the result to either `pickResult` (default) or `widgetPickResult`
    /// based on the picked body's `pickLayer`. A nil result clears `pickResult`
    /// only: `widgetPickResult` keeps its last value, since the widget-pick
    /// stream is owned by an external consumer (e.g., AIS) that decides when to
    /// reset it. The user-geometry stream additionally honours `selectionFilter`.
    public func handlePick(result: PickResult?) {
        lastPickModifiers = []
        route(result)
    }

    /// Publishes a pick on the stream its layer belongs to.
    private func route(_ result: PickResult?) {
        if let result, result.pickLayer == .widget {
            widgetPickResult = result
            onWidgetPick?(result)
        } else {
            // A result that fails the selection filter is treated as a miss.
            let passed = result.flatMap { selectionFilter?.matches($0) == false ? nil : $0 }
            pickResult = passed
            onPick?(passed)
        }
    }

    /// Called by the view layer after a GPU pick readback completes, with NDC coordinates.
    public func handlePick(result: PickResult?, ndc: SIMD2<Float>) {
        publishPick(result: result, ndc: ndc, modifiers: [])
    }

    /// `handlePick(result:ndc:)` with the modifier keys of the press, both recorded before the
    /// result is published.
    private func publishPick(
        result: PickResult?, ndc: SIMD2<Float>, modifiers: ViewportModifierKeys
    ) {
        lastPickModifiers = modifiers
        lastPickNDC = ndc
        route(result)
    }

    /// Makes the cell of a heightfield pick exact, using the camera ray through `ndc`.
    ///
    /// The GPU pick hits the heightfield as drawn, whose coarse levels of detail are lowered to
    /// their cell minimum, so away from the camera, or beside a tall step, an oblique pick can
    /// land cells from the true one. This walks `ndc`'s ray over the field's full-resolution
    /// heights (microseconds) and returns `result` with ``PickResult/heightfield`` and
    /// ``PickResult/triangleIndex`` set to the cell the ray really enters. A result that is not a
    /// heightfield pick, or whose ray misses the field, is returned unchanged.
    ///
    /// With a ``Heightfield/skirt`` a pick that landed on a wall or the base is refined against the
    /// sheet, the walls and the base, and keeps the part it hit; a pick that landed on the sheet is
    /// refined on the sheet alone, as the skirt is picked only in the display modes that draw it.
    ///
    /// `MetalViewportView` applies this to every tap or click before publishing it. Call it
    /// yourself on a pick from ``ViewportRenderer/performPick(at:completion:)`` that you route
    /// elsewhere. A region pick has no single ray and stays at the drawn surface's cell.
    ///
    /// - Parameters:
    ///   - result: The decoded GPU pick.
    ///   - ndc: The normalised device coordinates the pick was taken at, x right and y up.
    ///   - bodies: The scene bodies the pick was taken against.
    /// - Returns: The refined result.
    public func refinePick(
        _ result: PickResult?, ndc: SIMD2<Float>, bodies: [ViewportBody]
    ) -> PickResult? {
        refinePick(
            result, ndc: ndc, bodies: bodies, cameraState: cameraState,
            aspectRatio: lastAspectRatio)
    }

    /// `refinePick(_:ndc:bodies:)` through the camera the pick was taken with.
    private func refinePick(
        _ result: PickResult?, ndc: SIMD2<Float>, bodies: [ViewportBody],
        cameraState: CameraState, aspectRatio: Float
    ) -> PickResult? {
        guard let result, result.heightfield != nil,
            let body = Self.body(for: result, in: bodies)
        else { return result }
        let ray = Ray.fromCamera(
            ndc: ndc, cameraState: cameraState, aspectRatio: aspectRatio,
            sceneBounds: cameraState.isOrthographic
                ? orthographicEyeBounds(of: bodies, cameraState: cameraState) : nil)
        // The skirt only where the pick landed on it: it is stamped, like the sheet's surface, only
        // in the display modes that draw it, and a pick on the sheet stays on the sheet.
        let onSkirt = result.heightfield?.part != .top
        guard let (_, refined) = body.heightfieldHit(ray: ray, includesSkirt: onSkirt)
        else { return result }
        return result.refiningHeightfield(to: refined)
    }

    /// Routes the GPU pick of a tap: to the measurement accumulator while a measurement tool is
    /// active, else, refined (see ``refinePick(_:ndc:bodies:)``), to ``handlePick(result:ndc:)``.
    ///
    /// `MetalViewportView` calls this when a pick readback completes (iOS / visionOS).
    func handleTapPick(
        result: PickResult?, ndc: SIMD2<Float>, bodies: [ViewportBody], aspectRatio: Float
    ) {
        tapPickPublication(
            result: result, ndc: ndc, bodies: bodies, aspectRatio: aspectRatio,
            cameraState: cameraState, modifiers: [])()
    }

    /// Routes the GPU pick of a macOS press (#313): a widget hit at once, anything else when
    /// `press` is released without a drag, and never if it drags.
    ///
    /// `MetalViewportView` calls this when a pick readback completes; `ndc`, `bodies`,
    /// `cameraState` and `modifiers` are as they were at the press.
    func handlePressPick(
        result: PickResult?, press: PointerPress, ndc: SIMD2<Float>, bodies: [ViewportBody],
        aspectRatio: Float, cameraState: CameraState, modifiers: ViewportModifierKeys
    ) {
        // While measuring, every hit is a measurement point, a widget's too.
        let isWidget = measurementMode == .none && result?.pickLayer == .widget
        press.pickRead(
            publishesAtPress: isWidget,
            publish: tapPickPublication(
                result: result, ndc: ndc, bodies: bodies, aspectRatio: aspectRatio,
                cameraState: cameraState, modifiers: modifiers))
    }

    /// Works out the pick of a tap or click through `cameraState` and returns what publishes
    /// it: a click is published later than it is read back.
    private func tapPickPublication(
        result: PickResult?, ndc: SIMD2<Float>, bodies: [ViewportBody], aspectRatio: Float,
        cameraState: CameraState, modifiers: ViewportModifierKeys
    ) -> () -> Void {
        if measurementMode != .none {
            let point = measurementPoint(
                result: result, ndc: ndc, bodies: bodies, aspectRatio: aspectRatio,
                cameraState: cameraState)
            return {
                self.lastPickModifiers = modifiers
                self.lastPickNDC = ndc
                if let point { self.addMeasurementPoint(point) }
            }
        }
        let refined = refinePick(
            result, ndc: ndc, bodies: bodies, cameraState: cameraState, aspectRatio: aspectRatio)
        return { self.publishPick(result: refined, ndc: ndc, modifiers: modifiers) }
    }

    // MARK: - Region Picking

    /// Weak back-reference to the renderer currently driving this controller's
    /// on-screen viewport.
    ///
    /// Set by `ViewportRenderer.init`. Lets the controller forward region-pick requests
    /// to the live GPU pick texture without extending the renderer's lifetime: the
    /// renderer itself is owned by `MetalViewportView`'s view state, not the controller.
    weak var attachedRenderer: ViewportRenderer?

    /// Drawable pixel size of the attached renderer's viewport, or `.zero` before the first
    /// frame has drawn (or if no renderer is attached yet). Use this to convert a
    /// screen-space rectangle (in SwiftUI view points, e.g. from your own drag/lasso gesture)
    /// into the pixel space `performRegionPick(pixelRect:completion:)` expects:
    /// ```swift
    /// let scale = controller.drawablePixelSize.width / viewSize.width
    /// let pixelRect = CGRect(x: dragRect.minX * scale, y: dragRect.minY * scale,
    ///                        width: dragRect.width * scale, height: dragRect.height * scale)
    /// ```
    public var drawablePixelSize: CGSize { attachedRenderer?.lastDrawableSize ?? .zero }

    /// The rendering quality the attached renderer actually draws with, or `nil` before a
    /// renderer is attached.
    ///
    /// Lower than ``renderingQuality`` when the device can't run it (`.maximum` runs `.enhanced`
    /// on a GPU without mesh shaders, before Apple9: M3 / A17 Pro), when it is above the quality
    /// the renderer was created with, while a Low Power Mode response caps it, or with
    /// `debugDisableTessellation` on. See `ViewportRenderer.effectiveRenderingQuality`.
    public var effectiveRenderingQuality: RenderingQuality? {
        attachedRenderer?.effectiveRenderingQuality
    }

    /// Requests a batched/region GPU pick (issue #90), the screen-space-rectangle
    /// analogue of the tap-driven single-pixel pick that already populates `pickResult`.
    ///
    /// Blits the whole rectangle from the pick texture in one GPU round trip, instead of
    /// one `performPick` call per pixel.
    ///
    /// Pull-based: unlike a point pick, this does not update `pickResult` or fire `onPick`,
    /// so results go only to `completion`. `selectionFilter` is honoured with the same
    /// widget-bypass semantics as `handlePick(result:)`: widget-layer picks pass through
    /// unfiltered (that stream is owned by an external consumer), and a user-geometry pick
    /// that fails the filter is dropped. Apply your own enclosure semantics (fully-inside vs.
    /// any-intersecting) over the returned candidates: this only resolves which primitives
    /// are under the rectangle, occlusion-aware and pixel-accurate.
    ///
    /// - Parameters:
    ///   - pixelRect: The rectangle to sample, in drawable **pixel** coordinates. See
    ///     `drawablePixelSize` to convert from SwiftUI view points.
    ///   - completion: Called with every distinct primitive under the rectangle, in scan
    ///     order of first appearance. `[]` if no renderer is attached yet, the rectangle
    ///     misses the pick texture, or every primitive was filtered out.
    public func performRegionPick(
        pixelRect: CGRect, completion: @escaping @Sendable ([PickResult]) -> Void
    ) {
        guard let attachedRenderer else {
            completion([])
            return
        }
        let filter = selectionFilter
        attachedRenderer.performRegionPick(rect: pixelRect) { results in
            completion(Self.applySelectionFilter(results, filter: filter))
        }
    }

    /// The nearest-first form of `performRegionPick(pixelRect:completion:)` (issue #275): the
    /// primitives under the rectangle ordered by their distance from `around`, each with the
    /// pixel it is nearest at, in one readback.
    ///
    /// For a touch: pass a fingertip-sized square centred on the tap as `pixelRect` and the tap's
    /// pixel as `around`, and step through `hits` from the front. It returns exactly the
    /// primitives the plain form returns for `pixelRect`, de-duplicated and occlusion-aware, with
    /// `selectionFilter` applied the same way, so only the order and the extra fields differ.
    /// `RegionPickHit` defines the metric, the tie-break and what "nearest" means.
    ///
    /// ```swift
    /// let scale = controller.drawablePixelSize.width / viewSize.width
    /// let tap = SIMD2(Int(point.x * scale), Int(point.y * scale))  // drawable pixels
    /// let half = Int(22 * scale)  // a 44 pt square
    /// let side = 2 * half + 1  // the tap pixel is the centre
    /// let square = CGRect(x: tap.x - half, y: tap.y - half, width: side, height: side)
    /// controller.performRegionPick(pixelRect: square, around: tap) { hits in
    ///     let faces = hits.filter { $0.result.kind == .face }  // nearest the tap first
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - pixelRect: The rectangle to sample, in drawable pixels, clamped to the pick texture.
    ///   - around: The pixel to measure from, in drawable pixels. It need not lie inside
    ///     `pixelRect`, and a rectangle clamped at the drawable's edge does not move it. Any
    ///     point is accepted: a coordinate beyond ±2^30 is treated as exactly ±2^30, which orders
    ///     the same as the real point for any drawable Metal can make.
    ///   - completion: Called once with the hits, nearest first. `[]` if no renderer is attached
    ///     yet, the rectangle misses the pick texture, or every primitive was filtered out.
    public func performRegionPick(
        pixelRect: CGRect, around: SIMD2<Int>,
        completion: @escaping @Sendable ([RegionPickHit]) -> Void
    ) {
        guard let attachedRenderer else {
            completion([])
            return
        }
        let filter = selectionFilter
        attachedRenderer.performRegionPick(rect: pixelRect, around: around) { hits in
            completion(RegionPickHit.filtered(hits, by: filter))
        }
    }

    /// Applies the widget-bypass semantics of `selectionFilter` to a batch of region-pick
    /// results.
    ///
    /// Mirrors the per-primitive routing in `handlePick(result:)`. Pulled out as a pure
    /// function so the routing logic is directly unit-testable.
    nonisolated static func applySelectionFilter(
        _ results: [PickResult],
        filter: PickResultFilter?
    ) -> [PickResult] {
        guard let filter else { return results }
        return results.filter { $0.pickLayer == .widget || filter.matches($0) }
    }

    /// The single-result form of `applySelectionFilter(_:filter:)`: a widget-layer hit passes, a
    /// user-geometry hit that fails the filter is a miss.
    nonisolated static func applySelectionFilter(
        _ result: PickResult?,
        filter: PickResultFilter?
    ) -> PickResult? {
        guard let result, let filter else { return result }
        return result.pickLayer == .widget || filter.matches(result) ? result : nil
    }

    // MARK: - Measurement Interaction

    /// Number of world points a measurement of the given mode requires before it
    /// is committed. `.none` returns 0.
    public nonisolated static func pointCount(for mode: MeasurementMode) -> Int {
        switch mode {
        case .none: return 0
        case .distance, .radius: return 2
        case .angle: return 3
        }
    }

    /// Feeds a world-space point into the active measurement.
    ///
    /// Call this from the tap/pick path while `measurementMode != .none` (the
    /// view layer does this automatically). The point is appended to
    /// `pendingMeasurementPoints`; once enough points for the current mode have
    /// been gathered, a `ViewportMeasurement` is appended to `measurements` and
    /// the pending buffer is cleared, ready for the next measurement. A no-op
    /// when the mode is `.none`.
    ///
    /// Point order per mode:
    /// - `.distance`: start, end
    /// - `.angle`: armA, vertex, armB
    /// - `.radius`: center, edge point
    public func addMeasurementPoint(_ point: SIMD3<Float>) {
        guard measurementMode != .none else { return }
        pendingMeasurementPoints.append(point)

        let needed = ViewportController.pointCount(for: measurementMode)
        guard pendingMeasurementPoints.count >= needed else { return }

        let pts = pendingMeasurementPoints
        pendingMeasurementPoints.removeAll()

        switch measurementMode {
        case .none:
            break
        case .distance:
            measurements.append(.distance(DistanceMeasurement(start: pts[0], end: pts[1])))
        case .angle:
            measurements.append(
                .angle(AngleMeasurement(pointA: pts[0], vertex: pts[1], pointB: pts[2])))
        case .radius:
            measurements.append(.radius(RadiusMeasurement(center: pts[0], edgePoint: pts[1])))
        }
    }

    /// Routes a GPU pick to the active measurement instead of the selection
    /// stream, reconstructing the world-space surface point under the tap.
    ///
    /// The view layer does the same (in place of `handlePick`) while
    /// `measurementMode != .none`; call this for a pick you route yourself. Only `.face`
    /// picks yield a point; edge/vertex picks and misses are ignored. The point is the
    /// ray/triangle intersection in world space (respecting the body's transform), then fed
    /// to `addMeasurementPoint(_:)`. On a heightfield body it is where the ray meets the
    /// field's full-resolution surface instead, and a ray that passes beside the field
    /// adds no point.
    public func handleMeasurementPick(
        result: PickResult?,
        ndc: SIMD2<Float>,
        bodies: [ViewportBody],
        aspectRatio: Float
    ) {
        lastPickModifiers = []
        lastPickNDC = ndc
        guard
            let point = measurementPoint(
                result: result, ndc: ndc, bodies: bodies, aspectRatio: aspectRatio,
                cameraState: cameraState)
        else { return }
        addMeasurementPoint(point)
    }

    /// The world point a measurement takes from a pick, or `nil` when it takes none.
    private func measurementPoint(
        result: PickResult?, ndc: SIMD2<Float>, bodies: [ViewportBody], aspectRatio: Float,
        cameraState: CameraState
    ) -> SIMD3<Float>? {
        guard measurementMode != .none, let result, result.kind == .face else { return nil }
        guard let body = Self.body(for: result, in: bodies) else { return nil }

        // In orthographic the ray starts in front of the picked body (issue #211).
        let ray = Ray.fromCamera(
            ndc: ndc, cameraState: cameraState, aspectRatio: aspectRatio,
            sceneBounds: Self.worldBounds(of: body))
        // A heightfield has no triangles: its point is where the ray meets the field itself.
        // On a skirt only where the pick landed on it, as `refinePick` does.
        let onSkirt = result.heightfield.map { $0.part != .top } ?? false
        return body.heightfield != nil
            ? body.heightfieldHit(ray: ray, includesSkirt: onSkirt)?.point
            : body.worldHitPoint(ray: ray, triangleIndex: result.triangleIndex)
    }

    /// The world-space bounds of `body`, which an orthographic pick ray starts in front of.
    nonisolated static func worldBounds(of body: ViewportBody) -> BoundingBox? {
        body.boundingBox?.transformed(by: body.transform)
    }

    /// The body a pick names: by draw-order index when that still matches the ID, else by ID.
    nonisolated static func body(for result: PickResult, in bodies: [ViewportBody]) -> ViewportBody?
    {
        if result.bodyIndex >= 0, result.bodyIndex < bodies.count,
            bodies[result.bodyIndex].id == result.bodyID
        {
            return bodies[result.bodyIndex]
        }
        return bodies.first { $0.id == result.bodyID }
    }

    /// Discards any in-progress measurement points without committing a measurement.
    ///
    /// The mode is left unchanged.
    public func cancelPendingMeasurement() {
        pendingMeasurementPoints.removeAll()
    }

    /// Removes all committed measurements and any in-progress points.
    public func clearMeasurements() {
        measurements.removeAll()
        pendingMeasurementPoints.removeAll()
    }

    /// Clears the current selection.
    public func clearSelection() {
        pickResult = nil
        selectedBodyIDs.removeAll()
        onPick?(nil)
    }

    /// Clears the most recent widget-layer pick result.
    public func clearWidgetPick() {
        widgetPickResult = nil
        onWidgetPick?(nil)
    }

    /// Selects a body by ID, optionally toggling (for multi-select).
    public func selectBody(_ bodyID: String, toggle: Bool = false) {
        if toggle {
            if selectedBodyIDs.contains(bodyID) {
                selectedBodyIDs.remove(bodyID)
            } else {
                selectedBodyIDs.insert(bodyID)
            }
        } else {
            selectedBodyIDs = [bodyID]
        }
    }

    /// Deselects all bodies.
    public func deselectAll() {
        selectedBodyIDs.removeAll()
    }
}

// MARK: - Dynamic Pivot

extension ViewportController {

    /// Computes and applies a dynamic pivot update.
    ///
    /// The pivot only slides along the line of sight, so the camera's position and view
    /// direction never change: releasing a pan, orbit, pinch or roll leaves the view where the
    /// gesture put it (issue #204).
    internal func updateDynamicPivot(bodies: [ViewportBody]) {
        let config = configuration.dynamicPivotConfiguration
        // First-person turns the camera in place and the pivot just follows it; moving the
        // pivot would move the camera.
        guard config.isEnabled, cameraController.rotationStyle != .firstPerson else { return }

        if let newPivot = pivotStrategy.computePivot(
            cameraState: cameraState,
            bodies: bodies,
            aspectRatio: lastAspectRatio,
            config: config,
            clipPlanes: clipPlanes
        ) {
            cameraController.slidePivotAlongLineOfSight(
                toDepthOf: newPivot, duration: config.animationDuration)
        }
    }

    /// Gives the camera the scene to keep an orthographic eye in front of (issue #211).
    ///
    /// Gives `CameraController` `orthographicEyeBounds(of: bodies(), cameraState:)` to keep the
    /// eye in front of: the bodies, and the axes and overlay bodies drawn with them (#215), the
    /// axes as thick as they are drawn for the camera being placed (#217).
    /// `MetalViewportView` calls it with its bodies.
    ///
    /// - Parameter bodies: Returns the scene bodies; it is called on each camera change in
    ///   orthographic.
    internal func attachSceneBodies(_ bodies: @escaping @MainActor () -> [ViewportBody]) {
        cameraController.setSceneBoundsProvider { [weak self] state in
            self?.orthographicEyeBounds(of: bodies(), cameraState: state)
        }
    }

    /// The bounds an orthographic eye is kept in front of, or `nil` in perspective.
    ///
    /// `MetalViewportView` watches it, to re-place the eye when the scene changes while the
    /// camera does not. Read from per-generation bounding-box caches, so it is cheap.
    internal func orthographicSceneBounds(of bodies: [ViewportBody]) -> BoundingBox? {
        guard cameraState.isOrthographic else { return nil }
        return orthographicEyeBounds(of: bodies, cameraState: cameraState)
    }

    /// Everything a frame draws with `bodies`, for the orthographic eye to stay in front of.
    ///
    /// The geometry-layer bodies alone left an overlay widget or the axes that reach toward the
    /// camera past the model in front of the eye, where the near plane cut them (#215). See
    /// `RendererSharedSetup.orthographicEyeBounds`, which both renderers place their eye with
    /// too. None of it depends on the pivot, so a pivot update still never moves the eye.
    ///
    /// - Parameters:
    ///   - bodies: The scene bodies.
    ///   - cameraState: The camera the axes are sized for; `nil` takes their base radius.
    /// - Returns: The bounds to keep the eye in front of.
    internal func orthographicEyeBounds(
        of bodies: [ViewportBody], cameraState: CameraState? = nil
    ) -> BoundingBox? {
        pruneOverlayBoundsCache(keeping: bodies)
        let model = pivotStrategy.sceneBounds(of: bodies)
        return RendererSharedSetup.orthographicEyeBounds(
            modelBounds: model, bodies: bodies,
            settings: GridAxisSettings(controller: self, sceneBounds: model),
            showAxes: showAxes, cameraState: cameraState, localBounds: cachedOverlayBounds(of:))
    }

    /// An overlay body's local bounds, rescanned only when its `boundsKey` changes.
    ///
    /// `orthographicEyeBounds(of:)` runs on every orthographic camera change; the dynamic
    /// pivot's cache holds geometry-layer bodies only.
    func cachedOverlayBounds(of body: ViewportBody) -> BoundingBox? {
        if let entry = overlayBoundsCache[body.id], entry.key == body.boundsKey {
            return entry.bounds
        }
        let bounds = body.boundingBox
        overlayBoundsCache[body.id] = (body.boundsKey, bounds)
        return bounds
    }

    /// Drops cached overlay bounds of bodies no longer in `bodies`, once the cache has grown
    /// well past them, so removed widgets don't accumulate.
    private func pruneOverlayBoundsCache(keeping bodies: [ViewportBody]) {
        guard overlayBoundsCache.count > 2 * bodies.count + 16 else { return }
        let ids = Set(bodies.map(\.id))
        overlayBoundsCache = overlayBoundsCache.filter { ids.contains($0.key) }
    }

    /// Schedules a dynamic pivot update with a 50ms coalesce delay.
    ///
    /// - Parameters:
    ///   - delay: The coalesce delay in seconds.
    ///   - bodies: Returns the scene bodies. It is called when the update runs, not when it is
    ///     scheduled, so a body added, moved or removed within the delay is raycast as it is
    ///     then, not as it was when the gesture ended (issue #208).
    internal func scheduleDynamicPivotUpdate(
        delay: TimeInterval = 0.05,
        bodies: @escaping @MainActor @Sendable () -> [ViewportBody]
    ) {
        pivotWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.updateDynamicPivot(bodies: bodies())
            }
        }
        pivotWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
}

// MARK: - Keyboard Shortcuts

extension ViewportController {
    /// Handles keyboard shortcuts for standard views and display modes.
    ///
    /// Equivalent to `handleKeyPress(_:modifiers:)` with no modifiers held. Prefer that overload
    /// when the key event carries modifiers, so ⌘F or ⌘W are not taken as "f" or "w".
    public func handleKeyPress(_ key: Character) {
        handleKeyPress(key, modifiers: [])
    }

    /// Handles keyboard shortcuts for standard views and display modes.
    ///
    /// The shortcuts are bare keys, so a press with ⌘, ⌃ or ⌥ held is ignored: ⌘F and ⌘W stay
    /// with the app instead of switching to the front view or wireframe. Shift is allowed through,
    /// although the shortcuts are lowercase and match case-sensitively.
    ///
    /// - Returns: `true` if the key ran a shortcut.
    @discardableResult
    public func handleKeyPress(_ key: Character, modifiers: ViewportModifierKeys) -> Bool {
        guard modifiers.isDisjoint(with: [.command, .control, .option]) else { return false }

        // Standard view shortcuts
        for view in StandardView.allCases {
            if view.keyboardShortcut == key {
                goToStandardView(view)
                return true
            }
        }

        // Display mode shortcuts
        for mode in DisplayMode.allCases {
            if mode.keyboardShortcut == key {
                displayMode = mode
                return true
            }
        }
        return false
    }
}
