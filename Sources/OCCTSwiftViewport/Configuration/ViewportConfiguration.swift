// ViewportConfiguration.swift
// ViewportKit
//
// Master configuration for viewport behavior and appearance.

import Foundation
import simd

// MARK: - Edge Line Style

/// Dash pattern kind for edge lines.
public enum EdgeLineDashKind: UInt32, Sendable, Hashable {
    case solid
    case dashed
    case dotted
    case dashDot
}

/// Dash pattern for edge lines.
public struct EdgeLineDashPattern: Sendable, Hashable {
    /// Pattern kind.
    public var kind: EdgeLineDashKind
    /// Dash length in world units.
    public var dashLength: Float
    /// Gap length in world units.
    public var gapLength: Float
    /// Dot length in world units.
    public var dotLength: Float
    /// Phase offset in world units.
    public var phase: Float

    public init(
        dashLength: Float = 0,
        gapLength: Float = 0,
        dotLength: Float = 2,
        phase: Float = 0
    ) {
        self.kind = dashLength > 0 ? .dashed : .solid
        self.dashLength = dashLength
        self.gapLength = gapLength
        self.dotLength = dotLength
        self.phase = phase
    }

    public init(
        kind: EdgeLineDashKind,
        dashLength: Float,
        gapLength: Float,
        dotLength: Float = 2,
        phase: Float = 0
    ) {
        self.kind = kind
        self.dashLength = dashLength
        self.gapLength = gapLength
        self.dotLength = dotLength
        self.phase = phase
    }

    /// Solid line (no dash).
    public static let solid = EdgeLineDashPattern()

    /// Standard dashed line.
    public static let dashed = EdgeLineDashPattern(
        kind: .dashed, dashLength: 10, gapLength: 5)

    /// Dotted line, rendered as very short square-ended dashes (`dashLength`/`gapLength`);
    /// round dots are not supported and `dotLength` is unused for this kind.
    public static let dotted = EdgeLineDashPattern(
        kind: .dotted, dashLength: 2, gapLength: 3, dotLength: 2)

    /// Dash-dot line.
    public static let dashDot = EdgeLineDashPattern(
        kind: .dashDot, dashLength: 8, gapLength: 3, dotLength: 2)
}

/// Configuration for edge/wireframe line rendering.
public struct EdgeLineConfiguration: Sendable, Equatable {
    /// Line width in pixels (1.0 = default thin line).
    public var width: Float
    /// Dash pattern for edges.
    public var dashPattern: EdgeLineDashPattern
    /// Whether to use quad-expanded lines (true) or native Metal lines (false).
    ///
    /// Quad expansion enables variable width and dash patterns. Native lines are always one pixel
    /// wide and solid, so `width` and `dashPattern` have no effect when this is `false`.
    public var useQuadExpansion: Bool

    public init(
        width: Float = 1.0,
        dashPattern: EdgeLineDashPattern = .solid,
        useQuadExpansion: Bool = true
    ) {
        self.width = width
        self.dashPattern = dashPattern
        self.useQuadExpansion = useQuadExpansion
    }

    /// Default thin solid lines.
    public static let `default` = EdgeLineConfiguration()

    /// Bold lines for selection highlighting.
    public static let bold = EdgeLineConfiguration(width: 3.0)

    /// Dashed lines for construction/hidden geometry.
    public static let dashed = EdgeLineConfiguration(dashPattern: .dashed)
}

// MARK: - Selection Outline Style

/// Colour and width of the outline ring drawn around a selected or hovered body.
public struct SelectionOutlineStyle: Sendable, Hashable {
    /// Outline colour as an sRGB (display) value, drawn as given.
    public var color: SIMD3<Float>

    /// Outline width in drawable pixels, constant at any zoom and model scale; 0 hides it.
    public var width: Float

    public init(color: SIMD3<Float>, width: Float = 3.0) {
        self.color = color
        self.width = width
    }

    /// Default outline for selected bodies: bright blue, 3 px.
    public static let selection = SelectionOutlineStyle(color: SIMD3<Float>(0.1, 0.5, 1.0))

    /// Default outline for the hovered body: light blue, 3 px.
    public static let hover = SelectionOutlineStyle(color: SIMD3<Float>(0.4, 0.7, 1.0))
}

// MARK: - Selection Tint Style

/// Colour and strength of the surface tint blended into a selected or hovered body.
///
/// The tint is the wash over the body itself, separate from the outline ring around it
/// (``SelectionOutlineStyle``). It is mixed into the colour the body is displayed in, in every
/// display mode including `.unlit`.
public struct SelectionTintStyle: Sendable, Hashable {
    /// Tint colour as an sRGB (display) value.
    public var color: SIMD3<Float>

    /// Share of `color` mixed into the body's displayed colour, `0...1`, clamped when drawn.
    ///
    /// 0 leaves the body untouched and 1 paints it solid.
    public var strength: Float

    public init(color: SIMD3<Float>, strength: Float) {
        self.color = color
        self.strength = strength
    }

    /// Default tint for selected bodies: a 15 % wash of blue.
    public static let selection = SelectionTintStyle(
        color: SIMD3<Float>(0.3, 0.5, 1.0), strength: 0.15)

    /// Default tint for the hovered body: an 8 % wash of light blue.
    public static let hover = SelectionTintStyle(
        color: SIMD3<Float>(0.4, 0.6, 1.0), strength: 0.08)

    /// No tint, for outline-only selection.
    public static let off = SelectionTintStyle(color: .zero, strength: 0)
}

// MARK: - Grid Style

/// Rendering style for the ground grid.
///
/// The grid lies in the XY plane at z = 0 (the world is Z-up). Both styles use the adaptive
/// spacing from `gridBaseSpacing` / `gridSubdivisions`, centre on the camera pivot and stop at
/// the `gridSize` square around the origin.
public enum GridStyle: Sendable {
    /// Ground plane: grid lines over a faint translucent fill, with every
    /// `gridSubdivisions`-th line drawn stronger (default).
    case plane
    /// Adaptive dot grid that snaps spacing levels based on zoom.
    case dots
}

// MARK: - Axis Style

/// Rendering style for coordinate axes.
///
/// Either way each axis is an unlit cylinder `axisLength` long from the origin (X red, Y green,
/// Z blue) over a 1 px centre line, so it never vanishes when the radius falls below a pixel.
public enum AxisStyle: Sendable {
    /// Fixed world-space radius, `axisRadius` (default; automatic is 1 % of the axis length).
    case cylinder
    /// Radius scales with the view's visible height at the pivot, so the axes keep the screen
    /// width `axisRadius` gives from the default camera (distance 10, 45° FOV) at any zoom.
    case constantScreenWidth
}

// MARK: - Rendering Quality

/// Rendering quality level controlling tessellation and shading fidelity.
public enum RenderingQuality: Sendable {
    /// Finer CPU tessellation + crease-aware normal smoothing.
    case standard
    /// Standard + GPU hardware tessellation with PN triangles (Apple3+).
    case enhanced
    /// Enhanced, drawn by mesh shaders (Apple9+ / M3+, falls back to enhanced): per-meshlet
    /// culling, and the same PN-triangle subdivision as `.enhanced`, done in the mesh stage from
    /// the same per-frame factors (#175). The mesh stage subdivides each edge into at most 16
    /// segments, so `tessellationMaxFactor` above 16 is capped there.
    case maximum
}

/// How the uniform tessellation factor is chosen when `adaptiveTessellation` is `false`.
public enum UniformTessellationFactor: Sendable, Equatable {
    /// Scale the factor to system load, between `minimum` and `tessellationMaxFactor`.
    ///
    /// The live renderer lowers the factor when the smoothed GPU frame time nears the frame
    /// budget (`1 / preferredFramesPerSecond`), under thermal pressure, or in Low Power Mode,
    /// and raises it again when there is headroom, with hysteresis so it does not oscillate.
    /// Low Power Mode halves the ceiling; a `LowPowerModeResponse.maximumTessellationFactor`
    /// bounds the same ceiling rather than scaling it again, so the lower of the two applies.
    ///
    /// GPU frame time is longer for a frame that follows an idle GPU, which is every frame of a
    /// debug build (its CPU-side encoding leaves the GPU idle) and the first frame after a pause
    /// (#238). The governor therefore counts a frame toward lowering the factor only when the GPU
    /// was busy for at least 95% of the time since the previous frame ended, that is, when it is
    /// the bottleneck (#241). A frame that follows an idle GPU can confirm headroom but never
    /// shows overload, so a debug build or on-demand drawing keeps the factor where it was. Use
    /// `.fixed(_:)` to compare quality across builds, and measure GPU time in a release build.
    case loadAdaptive(minimum: Int = 4)
    /// Always tessellate at this factor (clamped to `1...tessellationMaxFactor`).
    case fixed(Int)
}

/// Master configuration for a viewport.
///
/// ViewportConfiguration aggregates all settings for camera behavior,
/// gesture handling, display modes, and lighting.
public struct ViewportConfiguration: Sendable {

    // MARK: - Camera Settings

    /// Initial camera state when viewport loads.
    public var initialCameraState: CameraState

    /// Rotation style (arcball or turntable).
    public var rotationStyle: RotationStyle

    /// Minimum distance from pivot.
    public var minDistance: Float

    /// Maximum distance from pivot.
    public var maxDistance: Float

    /// Vertical field of view of the initial perspective camera in degrees, or `nil` (the
    /// default) to keep `initialCameraState.fieldOfView`.
    ///
    /// When set, it overrides `initialCameraState.fieldOfView` when a `ViewportController` is
    /// created (see `effectiveInitialCameraState`). Either way the resulting FOV is the one
    /// `ViewportController.reset(animated:)` returns to. `nil` by default so that assigning
    /// `initialCameraState` after creating the configuration keeps that camera's own FOV.
    public var defaultFieldOfView: Float?

    /// `initialCameraState` with `defaultFieldOfView` applied when it is set: the camera a new
    /// `ViewportController` starts from.
    public var effectiveInitialCameraState: CameraState {
        var state = initialCameraState
        if let defaultFieldOfView { state.fieldOfView = defaultFieldOfView }
        return state
    }

    // MARK: - Gesture Settings

    /// Gesture configuration.
    public var gestureConfiguration: GestureConfiguration

    // MARK: - Display Settings

    /// Display mode for geometry.
    public var displayMode: DisplayMode

    /// Opacity ceiling for surfaces in `.xray` mode, `0...1`.
    ///
    /// Clamped on set with `DisplayMode.clampedXRayOpacity(_:)`. Seeds
    /// `ViewportController.xrayOpacity`, which is what the renderer reads and what to change live.
    public var xrayOpacity: Float = DisplayMode.defaultXRayOpacity {
        didSet {
            let clamped = DisplayMode.clampedXRayOpacity(xrayOpacity)
            if clamped != xrayOpacity { xrayOpacity = clamped }
        }
    }

    /// Lighting configuration.
    public var lightingConfiguration: LightingConfiguration

    /// Whether to show the ViewCube.
    public var showViewCube: Bool

    /// ViewCube position.
    public var viewCubePosition: ViewCubePosition

    /// Whether to show the screen-space orientation gnomon (HUD corner axes).
    public var showOrientationGnomon: Bool

    /// Whether to show the screen-space scale bar (HUD).
    public var showScaleBar: Bool

    /// Unit suffix appended to the scale bar's number, e.g. `"mm"`.
    ///
    /// Empty (the default) shows the number on its own. Purely a label: it does not convert
    /// or scale the value, which is always in the scene's own world units.
    public var scaleBarUnitLabel: String

    /// Whether to show coordinate axes.
    public var showAxes: Bool

    /// Axis length in world units, measured from the origin, or `nil` (the default) to size the
    /// axes to the scene.
    ///
    /// Automatic length is `max(1.5 × reach, 0.5 × diagonal)` of the visible geometry's world
    /// bounds, `reach` being its largest absolute coordinate, so the axes poke out of the model
    /// at any scale; an empty scene gets 2 units. A value set here always wins.
    ///
    /// The controller's starting value; `ViewportController.axisLength` changes it live.
    public var axisLength: Float?

    /// Axis cylinder radius in world units (`.cylinder`), or the radius at the default camera's
    /// zoom (`.constantScreenWidth`); `nil` (the default) for automatic.
    ///
    /// Automatic `.cylinder` axes are 1 % of the axis length thick (0.02 at 2 units), so axes
    /// sized to a large scene stay proportionate. Automatic `.constantScreenWidth` axes use 0.02.
    /// A value set here always wins.
    ///
    /// The controller's starting value; `ViewportController.axisRadius` changes it live.
    public var axisRadius: Float?

    /// Rendering style for coordinate axes.
    ///
    /// The controller's starting value; `ViewportController.axisStyle` changes it live.
    public var axisStyle: AxisStyle

    /// Whether to show ground grid.
    public var showGrid: Bool

    /// Rendering style for the ground grid.
    ///
    /// The controller's starting value; `ViewportController.gridStyle` changes it live.
    public var gridStyle: GridStyle

    /// Side length of the square grid, in world units, centred on the world origin.
    ///
    /// Bounds both styles: no line or dot is drawn outside the square. Zero, negative or
    /// `.infinity` leaves the grid unbounded (it still only covers a window around the pivot).
    ///
    /// The controller's starting value; `ViewportController.gridSize` changes it live.
    public var gridSize: Float

    /// Fundamental grid unit in world units (both grid styles).
    ///
    /// The controller's starting value; `ViewportController.gridBaseSpacing` changes it live.
    public var gridBaseSpacing: Float

    /// Subdivision factor between spacing levels (both grid styles).
    ///
    /// The controller's starting value; `ViewportController.gridSubdivisions` changes it live.
    public var gridSubdivisions: Int

    /// Background color in light appearance (platform-agnostic).
    ///
    /// In dark appearance `MetalViewportView` uses `darkModeBackgroundColor` instead, unless that
    /// is `nil`.
    ///
    /// The controller's starting value; `ViewportController.backgroundColor` changes it live.
    public var backgroundColor: SIMD4<Float>

    /// Background colour used while the appearance is dark, or `nil` to opt out of following
    /// dark mode.
    ///
    /// `MetalViewportView` follows the SwiftUI colour scheme of its environment: system dark mode,
    /// or whatever the app forces with `.preferredColorScheme(_:)` /
    /// `.environment(\.colorScheme, _)`. Defaults to `defaultDarkModeBackgroundColor`; set your
    /// own colour, or `nil` to keep `backgroundColor` in both appearances. `OffscreenRenderOptions`
    /// carries the same field. The controller's starting value;
    /// `ViewportController.darkModeBackgroundColor` changes it live.
    public var darkModeBackgroundColor: SIMD4<Float>?

    /// The default dark-appearance background, a near-black grey `(0.12, 0.12, 0.12, 1)`.
    public static let defaultDarkModeBackgroundColor = SIMD4<Float>(0.12, 0.12, 0.12, 1.0)

    /// The background colour for the given colour scheme: `darkModeBackgroundColor` when `isDark`
    /// and it is set, otherwise `backgroundColor`.
    ///
    /// Over the values this configuration holds;
    /// `ViewportController.resolvedBackgroundColor(isDark:)` is the same rule over the
    /// controller's live ones.
    public func resolvedBackgroundColor(isDark: Bool) -> SIMD4<Float> {
        if isDark, let dark = darkModeBackgroundColor { return dark }
        return backgroundColor
    }

    // MARK: - Anti-Aliasing

    /// Requested MSAA sample count: 1 for no anti-aliasing, 4 (the default) for 4x.
    ///
    /// The renderer clamps the request to a count the device supports: values below 2 mean no
    /// MSAA, otherwise the largest of 8, 4 and 2 that does not exceed the request and that
    /// `MTLDevice.supportsTextureSampleCount(_:)` accepts, falling back to 1. The same mapping
    /// applies to `OffscreenRenderOptions.msaaSampleCount`.
    public var msaaSampleCount: Int

    // MARK: - Frame Rate

    /// Frame rate the viewport asks for, in frames per second (default 120).
    ///
    /// `MTKView` picks the supported display rate closest to this, so the default runs at 120 Hz
    /// on ProMotion displays and at 60 Hz on 60 Hz ones. Set 60 to cap the frame rate and save
    /// power. The camera's animation and inertia timer runs at the same rate. In Low Power Mode
    /// `lowPowerModeResponse` may cap both. On iPhone, rates above 60 also need
    /// `CADisableMinimumFrameDurationOnPhone` set to `YES` in the app's Info.plist.
    public var preferredFramesPerSecond: Int = 120

    // MARK: - Edge Silhouettes

    /// Whether screen-space edge silhouettes are enabled.
    ///
    /// The controller's starting value; `ViewportController.enableSilhouettes` changes it live.
    public var enableSilhouettes: Bool

    /// Silhouette edge thickness (1.0 = normal, 2.0 = thick).
    ///
    /// The controller's starting value; `ViewportController.silhouetteThickness` changes it live.
    public var silhouetteThickness: Float

    /// Silhouette edge darkness (0 = invisible, 1 = fully dark).
    ///
    /// The controller's starting value; `ViewportController.silhouetteIntensity` changes it live.
    public var silhouetteIntensity: Float

    // MARK: - Selection Outline

    /// Outline drawn around selected bodies.
    ///
    /// The width is in drawable pixels, so the ring looks the same on a millimetre-scale part
    /// and a building. Defaults to ``SelectionOutlineStyle/selection``. The controller's starting
    /// value; `ViewportController.selectionOutline` changes it live.
    public var selectionOutline: SelectionOutlineStyle = .selection

    /// Outline drawn around the hovered body when it is not also selected.
    ///
    /// Defaults to ``SelectionOutlineStyle/hover``. The controller's starting value;
    /// `ViewportController.hoverOutline` changes it live.
    public var hoverOutline: SelectionOutlineStyle = .hover

    /// Surface tint blended into selected bodies.
    ///
    /// Defaults to ``SelectionTintStyle/selection``, a faint blue. Set it to match the outline
    /// colour, or to ``SelectionTintStyle/off`` (or any style with `strength` 0) for outline-only
    /// selection. The controller's starting value; `ViewportController.selectionTint` changes it
    /// live.
    public var selectionTint: SelectionTintStyle = .selection

    /// Surface tint blended into the hovered body when it is not also selected.
    ///
    /// Defaults to ``SelectionTintStyle/hover``. The controller's starting value;
    /// `ViewportController.hoverTint` changes it live.
    public var hoverTint: SelectionTintStyle = .hover

    // MARK: - Heightfield

    /// The widest a heightfield mesh cell may appear on screen, in pixels.
    ///
    /// Each 64 x 64-cell tile of a ``Heightfield`` is drawn at the coarsest level of detail whose
    /// cell is no wider than this. Smaller is sharper and costs more: 4 (the default) is the
    /// balanced setting, and 2 is a cost cliff (about four times the 4 px GPU time on an M4 at
    /// 1668 x 1194 with 4x MSAA, from 1-2 px triangles). Clamped to
    /// ``Heightfield/meshCellPixelsRange`` when drawn. `OffscreenRenderOptions` carries the same
    /// field.
    public var heightfieldMeshCellPixels: Float = Heightfield.defaultMeshCellPixels

    /// How far apart the lines of a heightfield's lattice are on screen, in pixels.
    ///
    /// A ``Heightfield`` in `.wireframe` draws a lattice on its surface, and in `.shadedWithEdges`
    /// draws the same lattice over its shaded surface, with the lines behind a ridge hidden. Each
    /// tile's lines are the smallest power-of-two number of cells apart that spans at least this
    /// many pixels, so the lattice stays legible at any zoom, and the spacing steps by factors of
    /// two as the camera moves. A line is never closer than the tile's mesh cell
    /// (``heightfieldMeshCellPixels``), so a value at or below that draws one line per mesh cell,
    /// the true wireframe of what the GPU draws. Clamped to ``Heightfield/latticePixelsRange`` when
    /// drawn. `OffscreenRenderOptions` carries the same field. Width and dash come from
    /// ``edgeLineConfiguration``; the colour is the body's in `.wireframe`, and in
    /// `.shadedWithEdges` the contrast edge colour a mesh's edges get there.
    public var heightfieldLatticePixels: Float = Heightfield.defaultLatticePixels

    // MARK: - Edge Lines

    /// Configuration for edge/wireframe line rendering (width, dash pattern, quad expansion).
    ///
    /// The controller's starting value; `ViewportController.edgeLineConfiguration` changes it live.
    public var edgeLineConfiguration: EdgeLineConfiguration

    /// Whether to skip bodies whose world-space bounds fall wholly outside the view (issue #42).
    ///
    /// On by default, since off-screen bodies are not visible anyway and skipping them is the
    /// main lever on large scenes. Two carve-outs: bodies with no `boundingBox` are never
    /// culled, and the shadow pass ignores the camera frustum entirely, because an off-screen
    /// caster can still shadow visible geometry.
    public var enableFrustumCulling: Bool

    /// Whether each body's normals get crease-aware smoothing as its buffers are built (#48).
    ///
    /// Meshes that arrive with per-face (flat) normals cannot be rounded by Phong
    /// tessellation. Smoothing averages normals across shared vertices, keeping hard edges via
    /// `normalSmoothingCreaseAngle`, so `.enhanced` tessellation yields smooth silhouettes.
    /// Off by default, on in `.cadHighQuality`. Computed once per body and cached, not per
    /// frame.
    public var autoSmoothNormals: Bool

    /// Angle in radians above which `autoSmoothNormals` leaves an edge sharp.
    ///
    /// Edges whose adjacent faces differ by more than this keep their crease; anything flatter
    /// gets its normals averaged. Defaults to roughly 30°. The PN-triangle patches of `.enhanced`
    /// and `.maximum` (hardware tessellation, or subdivision in the mesh stage) use the same angle:
    /// a patch edge whose end normals differ by more stays flat, and anything smoother bulges
    /// (#202). Raising it rounds coarse
    /// meshes, but also smooths shading across sharper edges when `autoSmoothNormals` is on.
    public var normalSmoothingCreaseAngle: Float

    // MARK: - Picking

    /// Configuration for GPU-accelerated picking.
    ///
    /// `isEnabled` is fixed with the controller. `pickRadius`, `followsDisplayMode` and
    /// `pickableKinds` are its starting values: `ViewportController.pickRadius`,
    /// `pickFollowsDisplayMode` and `pickableKinds` change them live.
    public var pickingConfiguration: PickingConfiguration

    // MARK: - Depth of Field

    /// Whether post-process depth of field is enabled.
    ///
    /// The controller's starting value; `ViewportController.enableDepthOfField` changes it live.
    public var enableDepthOfField: Bool

    /// DoF aperture (smaller = shallower depth of field).
    public var dofAperture: Float

    /// DoF focal distance, measured along the line of sight from the eye (in orthographic,
    /// from a reference eye in front of the pivot).
    ///
    /// 0 autofocuses on the view depth of the world-space centre of the visible geometry. The
    /// orthographic reference is described in `docs/reference/Configuration.md` (#217).
    public var dofFocalDistance: Float

    /// Maximum blur radius in pixels for DoF.
    public var dofMaxBlurRadius: Float

    // MARK: - Rendering Quality

    /// Rendering quality level (tessellation, normal smoothing, mesh shaders).
    ///
    /// The renderer builds the pipelines for this quality when it is created. The controller's
    /// starting value; `ViewportController.renderingQuality` changes it live, down from this and
    /// back, never above it.
    public var renderingQuality: RenderingQuality

    /// Maximum tessellation factor for hardware tessellation (default 32).
    ///
    /// The renderer clamps this to `2...64` and rounds odd values up to even, since Metal caps
    /// the factor at 64 and the fractional-even partitioning these pipelines use needs an even
    /// value. The tessellated pipelines are built with the value in effect when the renderer is
    /// created; a later increase is capped to that value. The mesh-shader path of `.maximum`
    /// subdivides each edge into at most 16 segments, so it caps the factor there (#175).
    ///
    /// The controller's starting value; `ViewportController.tessellationMaxFactor` changes it
    /// live, down from this and back, never above it.
    public var tessellationMaxFactor: Int

    /// Whether tessellation adapts to screen-space edge length (default `true`).
    ///
    /// `true` sizes each patch's factors from its projected edge length (target ~4 px per edge)
    /// and surface curvature, capped at `tessellationMaxFactor`. `false` tessellates every patch
    /// uniformly, regardless of size on screen, at the factor `uniformTessellationFactor`
    /// chooses. A uniform factor `f` costs roughly `f²` triangles per input triangle.
    ///
    /// The controller's starting value; `ViewportController.adaptiveTessellation` changes it live.
    public var adaptiveTessellation: Bool

    /// The factor used when `adaptiveTessellation` is `false` (default `.loadAdaptive()`).
    ///
    /// `.loadAdaptive(minimum:)` scales the factor between `minimum` and
    /// `tessellationMaxFactor` from the measured GPU frame time (counted as overload only
    /// while the GPU is saturated), the thermal state and Low Power Mode. `.fixed(_:)` pins it.
    /// Off-screen renders always use the configured factor (`tessellationMaxFactor` for
    /// `.loadAdaptive`), so their output stays deterministic.
    ///
    /// The controller's starting value; `ViewportController.uniformTessellationFactor` changes it
    /// live.
    public var uniformTessellationFactor: UniformTessellationFactor

    // MARK: - Low Power Mode

    /// What the live viewport gives up while the device is in Low Power Mode
    /// (`LowPowerModeResponse.default` unless set), or `nil` to opt out (#290).
    ///
    /// It caps what is drawn without changing any setting here or on the controller, and does not
    /// touch off-screen renders. The controller's starting value;
    /// `ViewportController.lowPowerModeResponse` changes it live.
    public var lowPowerModeResponse: LowPowerModeResponse? = .default

    // MARK: - Drawing

    /// Whether the live view draws a frame only when the picture has changed (default `true`).
    ///
    /// `ViewportController.drawsOnlyOnChanges` changes it live. Off-screen renders ignore it.
    public var drawsOnlyOnChanges: Bool = true

    // MARK: - Temporal Anti-Aliasing

    /// Whether temporal anti-aliasing is enabled.
    public var enableTAA: Bool

    /// TAA history blend factor (0 = no history, 1 = full history).
    public var taaBlendFactor: Float

    // MARK: - Dynamic Pivot

    /// Configuration for automatic orbit-pivot adjustment.
    public var dynamicPivotConfiguration: DynamicPivotConfiguration

    // MARK: - Initialization

    /// Creates a viewport configuration with default settings.
    public init(
        initialCameraState: CameraState = .isometric,
        rotationStyle: RotationStyle = .turntable,
        minDistance: Float = 0.1,
        maxDistance: Float = 10000,
        defaultFieldOfView: Float? = nil,
        gestureConfiguration: GestureConfiguration = .default,
        displayMode: DisplayMode = .shaded,
        xrayOpacity: Float = DisplayMode.defaultXRayOpacity,
        lightingConfiguration: LightingConfiguration = .threePoint,
        showViewCube: Bool = true,
        viewCubePosition: ViewCubePosition = .bottomTrailing,
        showAxes: Bool = false,
        axisLength: Float? = nil,
        axisRadius: Float? = nil,
        axisStyle: AxisStyle = .cylinder,
        showGrid: Bool = true,
        gridStyle: GridStyle = .plane,
        gridSize: Float = 100.0,
        gridBaseSpacing: Float = 1.0,
        gridSubdivisions: Int = 10,
        backgroundColor: SIMD4<Float> = SIMD4<Float>(0.95, 0.95, 0.95, 1.0),
        darkModeBackgroundColor: SIMD4<Float>? = ViewportConfiguration
            .defaultDarkModeBackgroundColor,
        msaaSampleCount: Int = 4,
        enableSilhouettes: Bool = true,
        silhouetteThickness: Float = 1.0,
        silhouetteIntensity: Float = 0.7,
        edgeLineConfiguration: EdgeLineConfiguration = .default,
        enableFrustumCulling: Bool = true,
        autoSmoothNormals: Bool = false,
        normalSmoothingCreaseAngle: Float = 0.524,
        pickingConfiguration: PickingConfiguration = .init(),
        enableDepthOfField: Bool = false,
        dofAperture: Float = 2.8,
        dofFocalDistance: Float = 0,
        dofMaxBlurRadius: Float = 8.0,
        renderingQuality: RenderingQuality = .standard,
        tessellationMaxFactor: Int = 32,
        adaptiveTessellation: Bool = true,
        uniformTessellationFactor: UniformTessellationFactor = .loadAdaptive(),
        enableTAA: Bool = false,
        taaBlendFactor: Float = 0.9,
        dynamicPivotConfiguration: DynamicPivotConfiguration = .default,
        showOrientationGnomon: Bool = false,
        showScaleBar: Bool = false,
        scaleBarUnitLabel: String = "",
        lowPowerModeResponse: LowPowerModeResponse? = .default,
        drawsOnlyOnChanges: Bool = true
    ) {
        self.initialCameraState = initialCameraState
        self.rotationStyle = rotationStyle
        self.minDistance = minDistance
        self.maxDistance = maxDistance
        self.defaultFieldOfView = defaultFieldOfView
        self.gestureConfiguration = gestureConfiguration
        self.displayMode = displayMode
        self.xrayOpacity = DisplayMode.clampedXRayOpacity(xrayOpacity)
        self.lightingConfiguration = lightingConfiguration
        self.showViewCube = showViewCube
        self.viewCubePosition = viewCubePosition
        self.showAxes = showAxes
        self.axisLength = axisLength
        self.axisRadius = axisRadius
        self.axisStyle = axisStyle
        self.showGrid = showGrid
        self.gridStyle = gridStyle
        self.gridSize = gridSize
        self.gridBaseSpacing = gridBaseSpacing
        self.gridSubdivisions = gridSubdivisions
        self.backgroundColor = backgroundColor
        self.darkModeBackgroundColor = darkModeBackgroundColor
        self.msaaSampleCount = msaaSampleCount
        self.enableSilhouettes = enableSilhouettes
        self.silhouetteThickness = silhouetteThickness
        self.silhouetteIntensity = silhouetteIntensity
        self.edgeLineConfiguration = edgeLineConfiguration
        self.enableFrustumCulling = enableFrustumCulling
        self.autoSmoothNormals = autoSmoothNormals
        self.normalSmoothingCreaseAngle = normalSmoothingCreaseAngle
        self.pickingConfiguration = pickingConfiguration
        self.enableDepthOfField = enableDepthOfField
        self.dofAperture = dofAperture
        self.dofFocalDistance = dofFocalDistance
        self.dofMaxBlurRadius = dofMaxBlurRadius
        self.renderingQuality = renderingQuality
        self.tessellationMaxFactor = tessellationMaxFactor
        self.adaptiveTessellation = adaptiveTessellation
        self.uniformTessellationFactor = uniformTessellationFactor
        self.enableTAA = enableTAA
        self.taaBlendFactor = taaBlendFactor
        self.dynamicPivotConfiguration = dynamicPivotConfiguration
        self.showOrientationGnomon = showOrientationGnomon
        self.showScaleBar = showScaleBar
        self.scaleBarUnitLabel = scaleBarUnitLabel
        self.lowPowerModeResponse = lowPowerModeResponse
        self.drawsOnlyOnChanges = drawsOnlyOnChanges
    }

    // MARK: - Presets

    /// Configuration optimized for CAD applications.
    public static let cad = ViewportConfiguration(
        rotationStyle: .turntable,
        showViewCube: true,
        showAxes: true,
        showGrid: true
    )

    /// Configuration optimized for model viewing.
    public static let modelViewer = ViewportConfiguration(
        rotationStyle: .arcball,
        showViewCube: false,
        showAxes: false,
        showGrid: false
    )

    /// Configuration for architectural visualization.
    public static let architectural = ViewportConfiguration(
        initialCameraState: StandardView.isometricFrontRight.cameraState(distance: 50),
        rotationStyle: .turntable,
        displayMode: .shaded,
        lightingConfiguration: .architectural,
        showViewCube: true,
        showGrid: true
    )

    /// Configuration tuned for large / many-body scenes on mobile (issue #42).
    ///
    /// Disables the per-frame whole-scene passes that dominate cost on big models
    /// (directional shadow map, SSAO, MSAA, silhouettes), giving a discoverable
    /// fast path instead of hand-assembling the levers. Keep this for dense scenes
    /// (thousands of bodies / hundreds of thousands of triangles) on iPhone / iPad;
    /// see the README "Scaling" section for batching guidance and recommended body
    /// counts.
    public static let performance: ViewportConfiguration = {
        var lighting = LightingConfiguration.threePoint
        lighting.shadowsEnabled = false
        lighting.enableSSAO = false
        return ViewportConfiguration(
            rotationStyle: .turntable,
            lightingConfiguration: lighting,
            showViewCube: true,
            showAxes: true,
            showGrid: true,
            msaaSampleCount: 1,
            enableSilhouettes: false,
            renderingQuality: .standard
        )
    }()

    /// CAD configuration tuned for smooth round geometry (issue #48).
    ///
    /// Enables the GPU's screen-space-adaptive PN-triangle (Phong) tessellation
    /// (`renderingQuality = .enhanced`), so curved surfaces (cylinder and cone
    /// silhouettes, filleted faces) stay smooth at any zoom without the consumer
    /// pre-tessellating finely. Tessellation refines by projected size and surface
    /// curvature each frame, so it doesn't waste triangles on small / distant parts.
    ///
    /// - Note: This is the smoothness counterpart to `.performance`. Tessellation
    ///   adds GPU work, so prefer `.performance` for very large many-body scenes
    ///   (see #42). Smooth silhouettes need reasonable per-vertex normals on the
    ///   input mesh; OCCT meshes provide these. Requires an Apple3+ GPU (falls back
    ///   to un-tessellated rendering otherwise).
    public static let cadHighQuality = ViewportConfiguration(
        rotationStyle: .turntable,
        showViewCube: true,
        showAxes: true,
        showGrid: true,
        autoSmoothNormals: true,
        renderingQuality: .enhanced,
        tessellationMaxFactor: 48,
        adaptiveTessellation: true
    )
}

// MARK: - ViewCube Position

/// Position of the ViewCube overlay.
public enum ViewCubePosition: String, CaseIterable, Sendable {
    case topLeading
    case topTrailing
    case bottomLeading
    case bottomTrailing
}
