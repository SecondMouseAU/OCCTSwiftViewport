// PictureState.swift
// OCCTSwiftViewport
//
// The one answer to "has the picture changed?" (#303, #305). The live renderer reads it for two
// decisions: whether a frame is worth encoding, and whether the TAA history still holds this
// picture. A new input of the picture belongs here, so that it cannot reach one decision and miss
// the other.

import CoreGraphics
import Foundation
import Metal
import os
import simd

/// Counts what comparing a picture's inputs cannot show.
///
/// Any thread may raise it. A change of the picture draws a frame and restarts TAA. The
/// renderer raises it for what it is told to load or rebuild and for a frame the GPU failed to
/// draw, and `ViewportController.setNeedsRedraw()` for what the host knows and the library does
/// not. The controller's published settings are not counted here: they are compared by value
/// (`SettingsPictureState`), so writing one its current value is no change (#337). A request to
/// present only draws a frame: the screen may have lost the picture, which is as it was.
final class RedrawSignal: Sendable {
    private struct Counts {
        var changes: UInt64 = 0
        var presents: UInt64 = 0
        var framesReported = 0
    }
    private let counts = OSAllocatedUnfairLock(initialState: Counts())
    private let wakers = ChangeWakers()

    /// Changes of the picture: compared for equality only.
    var revision: UInt64 { counts.withLock { $0.changes } }
    /// Requests to present the picture again: compared for equality only.
    var presentation: UInt64 { counts.withLock { $0.presents } }
    /// Live frames the GPU has reported on; for tests.
    var framesReported: Int { counts.withLock { $0.framesReported } }

    func raise() {
        counts.withLock { $0.changes &+= 1 }
        wakers.wakeAll()
    }

    /// The same picture is due on screen again.
    func present() {
        counts.withLock { $0.presents &+= 1 }
        wakers.wakeAll()
    }

    /// A frame the GPU failed to draw leaves the view as it was, so it asks for another, and
    /// what it left in the TAA history is not to be built on.
    func frameEnded(_ status: MTLCommandBufferStatus) {
        counts.withLock {
            $0.framesReported += 1
            if status == .error { $0.changes &+= 1 }
        }
        if status == .error { wakers.wakeAll() }
    }

    /// Calls `waker` once, on the thread that next raises or presents, for a view that has
    /// stopped asking at each refresh (#343).
    ///
    /// It is called at once when either count has already moved on from the ones given, so a
    /// change made between reading them and asking is not missed.
    func wakeOnChange(
        of owner: AnyObject, revision: UInt64, presentation: UInt64,
        _ waker: @escaping @Sendable () -> Void
    ) {
        wakers.set(for: owner, waker)
        let isCurrent = counts.withLock { $0.changes == revision && $0.presents == presentation }
        if !isCurrent { wakers.remove(for: owner)?() }
    }

    /// Forgets what `owner` asked to be woken with.
    func cancelWake(of owner: AnyObject) {
        wakers.remove(for: owner)
    }
}

/// What of one body is drawn or picked.
///
/// The geometry arrays are stood for by the generations a change to them takes, and a
/// heightfield's shared contents by its versions, so no array is compared.
struct BodyPictureState: Equatable {
    var id: String
    var generation: UInt64
    var triangleStylesGeneration: UInt64
    var edgeColorsGeneration: UInt64
    var contentVersion: UInt64
    var contentBoundsVersion: UInt64
    var color: SIMD4<Float>
    var transform: simd_float4x4
    var roughness: Float
    var metallic: Float
    var material: PBRMaterial?
    var isVisible: Bool
    var isPickable: Bool
    var renderLayer: RenderLayer
    var pickLayer: PickLayer
    var vertexColorMode: VertexColorMode
    var vertexColorSpace: AuthoredColorSpace
    var edgeColorSpace: AuthoredColorSpace
    var edgeDrawRange: Range<Int>?
    var pointRadius: Float
    var primitiveKind: BodyPrimitiveKind

    init(_ body: ViewportBody) {
        id = body.id
        generation = body.generation
        triangleStylesGeneration = body.triangleStylesGeneration
        edgeColorsGeneration = body.edgeColorsGeneration
        contentVersion = body.inPlaceContent?.version ?? 0
        contentBoundsVersion = body.inPlaceContent?.boundsVersion ?? 0
        color = body.color
        transform = body.transform
        roughness = body.roughness
        metallic = body.metallic
        material = body.material
        isVisible = body.isVisible
        isPickable = body.isPickable
        renderLayer = body.renderLayer
        pickLayer = body.pickLayer
        vertexColorMode = body.vertexColorMode
        vertexColorSpace = body.vertexColorSpace
        edgeColorSpace = body.edgeColorSpace
        edgeDrawRange = body.edgeDrawRange
        pointRadius = body.pointRadius
        primitiveKind = body.primitiveKind
    }
}

/// A lighting configuration, compared cheaply enough to ask at every refresh.
///
/// The environment map's bytes are stood for by `ConfiguredSource.same`, which compares a large
/// buffer by its storage, as the renderer does when it decides whether to load the map again.
struct LightingPictureState: Equatable {
    /// The configuration without `environmentMapData`.
    var settings: LightingConfiguration
    var environmentMapData: Data?

    init(_ lighting: LightingConfiguration) {
        environmentMapData = lighting.environmentMapData
        settings = lighting
        settings.environmentMapData = nil
    }

    static func == (lhs: LightingPictureState, rhs: LightingPictureState) -> Bool {
        lhs.settings == rhs.settings
            && EnvironmentMapManager.ConfiguredSource.same(
                lhs.environmentMapData.map { .data($0) }, rhs.environmentMapData.map { .data($0) })
    }
}

/// The controller's published settings, by value (#337).
///
/// Each field is the published property of the same name. Every one is here but the pick
/// results (`pickResult`, `widgetPickResult`, `lastPickNDC`), which nothing draws, so a new
/// published property needs a field and a line in `init`; `SameValueRedrawTests` fails without
/// them.
struct SettingsPictureState: Equatable {
    var cameraState: CameraState
    var displayMode: DisplayMode
    var xrayOpacity: Float
    var showViewCube: Bool
    var showAxes: Bool
    var showGrid: Bool
    var showOrientationGnomon: Bool
    var showScaleBar: Bool
    var isAnimating: Bool
    var lightingConfiguration: LightingPictureState
    var selectionTint: SelectionTintStyle
    var hoverTint: SelectionTintStyle
    var selectionOutline: SelectionOutlineStyle
    var hoverOutline: SelectionOutlineStyle
    var backgroundColor: SIMD4<Float>
    var darkModeBackgroundColor: SIMD4<Float>?
    var selectedBodyIDs: Set<String>
    var hoveredBodyID: String?
    var edgeIntensity: Float
    var edgeLineConfiguration: EdgeLineConfiguration
    var clipPlanes: [ClipPlane]
    var measurements: [ViewportMeasurement]
    var measurementMode: MeasurementMode
    var pendingMeasurementPoints: [SIMD3<Float>]
    var enableDepthOfField: Bool
    var dofAperture: Float
    var dofFocalDistance: Float
    var dofMaxBlurRadius: Float
    var enableSilhouettes: Bool
    var silhouetteThickness: Float
    var silhouetteIntensity: Float
    var debugDisableCurvature: Bool
    var debugDisableTessellation: Bool
    var enableTAA: Bool
    var taaBlendFactor: Float
    var enableProgressiveAccumulation: Bool
    var pickableKinds: Set<PrimitiveKind>
    var pickFollowsDisplayMode: Bool
    var pickRadius: Int
    var gridSize: Float
    var gridBaseSpacing: Float
    var gridSubdivisions: Int
    var gridStyle: GridStyle
    var axisLength: Float?
    var axisRadius: Float?
    var axisStyle: AxisStyle
    var renderingQuality: RenderingQuality
    var tessellationMaxFactor: Int
    var adaptiveTessellation: Bool
    var uniformTessellationFactor: UniformTessellationFactor
    var lowPowerModeResponse: LowPowerModeResponse?
    var isLowPowerModeEnabled: Bool
    var drawsOnlyOnChanges: Bool

    @MainActor
    init(_ controller: ViewportController) {
        cameraState = controller.cameraState
        displayMode = controller.displayMode
        xrayOpacity = controller.xrayOpacity
        showViewCube = controller.showViewCube
        showAxes = controller.showAxes
        showGrid = controller.showGrid
        showOrientationGnomon = controller.showOrientationGnomon
        showScaleBar = controller.showScaleBar
        isAnimating = controller.isAnimating
        lightingConfiguration = LightingPictureState(controller.lightingConfiguration)
        selectionTint = controller.selectionTint
        hoverTint = controller.hoverTint
        selectionOutline = controller.selectionOutline
        hoverOutline = controller.hoverOutline
        backgroundColor = controller.backgroundColor
        darkModeBackgroundColor = controller.darkModeBackgroundColor
        selectedBodyIDs = controller.selectedBodyIDs
        hoveredBodyID = controller.hoveredBodyID
        edgeIntensity = controller.edgeIntensity
        edgeLineConfiguration = controller.edgeLineConfiguration
        clipPlanes = controller.clipPlanes
        measurements = controller.measurements
        measurementMode = controller.measurementMode
        pendingMeasurementPoints = controller.pendingMeasurementPoints
        enableDepthOfField = controller.enableDepthOfField
        dofAperture = controller.dofAperture
        dofFocalDistance = controller.dofFocalDistance
        dofMaxBlurRadius = controller.dofMaxBlurRadius
        enableSilhouettes = controller.enableSilhouettes
        silhouetteThickness = controller.silhouetteThickness
        silhouetteIntensity = controller.silhouetteIntensity
        debugDisableCurvature = controller.debugDisableCurvature
        debugDisableTessellation = controller.debugDisableTessellation
        enableTAA = controller.enableTAA
        taaBlendFactor = controller.taaBlendFactor
        enableProgressiveAccumulation = controller.enableProgressiveAccumulation
        pickableKinds = controller.pickableKinds
        pickFollowsDisplayMode = controller.pickFollowsDisplayMode
        pickRadius = controller.pickRadius
        gridSize = controller.gridSize
        gridBaseSpacing = controller.gridBaseSpacing
        gridSubdivisions = controller.gridSubdivisions
        gridStyle = controller.gridStyle
        axisLength = controller.axisLength
        axisRadius = controller.axisRadius
        axisStyle = controller.axisStyle
        renderingQuality = controller.renderingQuality
        tessellationMaxFactor = controller.tessellationMaxFactor
        adaptiveTessellation = controller.adaptiveTessellation
        uniformTessellationFactor = controller.uniformTessellationFactor
        lowPowerModeResponse = controller.lowPowerModeResponse
        isLowPowerModeEnabled = controller.isLowPowerModeEnabled
        drawsOnlyOnChanges = controller.drawsOnlyOnChanges
    }
}

/// Everything a live frame is drawn from, as far as it can differ from one frame to the next.
///
/// Two equal values draw the same picture, up to the TAA jitter.
struct PictureState: Equatable {
    /// `RedrawSignal.revision`: what was announced.
    var revision: UInt64
    /// The controller's published settings, or `nil` with no controller.
    var settings: SettingsPictureState?
    /// The bodies, in draw order: a `Binding` can change them without announcing it.
    var bodies: [BodyPictureState]
    /// The drawable's size in pixels.
    var size: CGSize
    /// Drawable pixels per view point, which sets the width of the pick bands.
    var contentScale: Float
    /// The colour the frame is cleared to.
    var clearColor: SIMD4<Double>

    @MainActor
    init(
        revision: UInt64, settings controller: ViewportController?, bodies: [ViewportBody],
        size: CGSize, contentScale: Float, clearColor: MTLClearColor
    ) {
        self.revision = revision
        settings = controller.map(SettingsPictureState.init)
        self.bodies = bodies.map(BodyPictureState.init)
        self.size = size
        self.contentScale = contentScale
        self.clearColor = SIMD4(
            clearColor.red, clearColor.green, clearColor.blue, clearColor.alpha)
    }

    /// Whether this is still what a frame would be drawn from: the same answer as comparing with
    /// a new value, without building one, since an idle view asks at every refresh.
    ///
    /// With `comparingSettings` false the settings are taken to be the ones held, which is for
    /// a caller that knows the controller has published no change since they last matched
    /// (#343): reading them is most of the cost of asking.
    @MainActor
    func matches(
        revision: UInt64, settings controller: ViewportController?, bodies current: [ViewportBody],
        size: CGSize, contentScale: Float, clearColor: MTLClearColor,
        comparingSettings: Bool = true
    ) -> Bool {
        guard revision == self.revision, size == self.size, contentScale == self.contentScale,
            self.clearColor
                == SIMD4(clearColor.red, clearColor.green, clearColor.blue, clearColor.alpha),
            current.count == bodies.count,
            !comparingSettings || controller.map(SettingsPictureState.init) == settings
        else { return false }
        return current.withUnsafeBufferPointer { current in
            bodies.indices.allSatisfy { BodyPictureState(current[$0]) == bodies[$0] }
        }
    }
}
