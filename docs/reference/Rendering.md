---
title: Rendering
parent: API Reference
---

# Rendering

These types form the rendering layer of OCCTSwiftViewport. `ViewportRenderer` is the live Metal render loop that drives an `MTKView`; `OffscreenRenderer` is a headless variant that produces `CGImage` and PNG output without any window or view. Supporting types (`OffscreenRenderOptions`, `OffscreenRenderError`, `OrthoBounds` and `DisplayMode`) configure both renderers.

## Topics

- [DisplayMode](#displaymode) · [OrthoBounds](#orthobounds) · [OffscreenRenderOptions](#offscreenrenderoptions) · [OffscreenRenderError](#offscreenrendererror) · [OffscreenRenderer](#offscreenrenderer) · [GPU picking](#gpu-picking) · [OffscreenPickMap](#offscreenpickmap) · [ViewportRenderer](#viewportrenderer) · [Frames that repeat](#frames-that-repeat)

---

## DisplayMode

```swift
public enum DisplayMode: String, CaseIterable, Sendable
```

Controls how geometry is drawn in the viewport or an offscreen render.

### Cases

| Case | Description |
|------|-------------|
| `.wireframe` | Edges only, with no surface fill. |
| `.shaded` | Lit surface shading (Cook-Torrance GGX + hemisphere ambient + Fresnel rim). No edge overlay. |
| `.shadedWithEdges` | Shaded surfaces with a contrast-adaptive wireframe overlay. A heightfield draws its [lattice](Heightfield.md#over-the-surface-shadedwithedges) over the surface. |
| `.flat` | Surface fill without smooth normal interpolation. |
| `.unlit` | Flat-colour shading: each body drawn in its constant `color` with no lighting, ambient, shadows, Fresnel, or tone-mapping. Faithful per-body colour for diagnostic renders (v1.1.21+). |
| `.xray` | Transparent surface with visible internal edges. |
| `.rendered` | Surfaces with full material/texture treatment. |

### Computed properties

```swift
public var displayName: String        // "Wireframe", "Shaded", "Shaded + Edges", "Flat", "Unlit", "X-Ray", "Rendered"
public var showsSurfaces: Bool        // false only for .wireframe
public var showsEdges: Bool           // true for .wireframe, .shadedWithEdges, .xray
public var usesSmoothShading: Bool    // false only for .flat
public var usesTransparency: Bool     // true only for .xray
public var keyboardShortcut: Character? // "w", "s", "e", "x" for the named modes; nil otherwise
```

---

## OrthoBounds

```swift
public struct OrthoBounds: Sendable, Hashable, Codable
```

Explicit orthographic projection bounds in world units. When supplied to `OffscreenRenderOptions.explicitOrthoBounds`, the renderer uses these exact bounds instead of fitting to scene extents or deriving from `CameraState.orthographicScale`. Required when the output must be pixel-registered against an external reference (for example, a drawing view for SSIM reprojection comparison).

### Stored properties

```swift
public var left:   Float
public var right:  Float
public var bottom: Float
public var top:    Float
```

### Initializer

```swift
public init(left: Float, right: Float, bottom: Float, top: Float)
```

**Example: render a 200 × 200 mm region centred at the origin:**

```swift
let bounds = OrthoBounds(left: -100, right: 100, bottom: -100, top: 100)
var opts = OffscreenRenderOptions(width: 1024, height: 1024)
opts.explicitOrthoBounds = bounds
```

---

## OffscreenRenderOptions

```swift
public struct OffscreenRenderOptions: Sendable
```

Full configuration for a single offscreen render pass. All fields have defaults; the no-argument init is valid. Every scene default is read from `ViewportController.defaultConfiguration` (`.cad`, what `ViewportController()` uses) and `ViewportController.defaultEdgeIntensity`, so a default offscreen render shows what a default live viewport shows. The defaults below are those values.

### Stored properties

| Property | Type | Default | Notes |
|----------|------|---------|-------|
| `width` | `Int` | `1024` | Output image width in pixels. |
| `height` | `Int` | `768` | Output image height in pixels. |
| `cameraState` | `CameraState` | `.isometric` | Camera pose, projection, and FOV. |
| `displayMode` | `DisplayMode` | `.shaded` | Visual representation style. |
| `xrayOpacity` | `Float` | `DisplayMode.defaultXRayOpacity` (0.2) | Surface opacity ceiling in `.xray`; mirrors `ViewportConfiguration.xrayOpacity`. Clamped to `0...1`. |
| `lightingConfiguration` | `LightingConfiguration` | `.threePoint` | Key/fill/back lights, shadows, SSAO (`enableSSAO`, on in `.threePoint`), and tone mapping (`exposure`, `whitePoint`, applied in linear space to every lit surface). Image-based lighting and the skybox (`drawBackground`) use the map named by `environmentMapURL` / `environmentMapData`; see [Parity with the live viewport](#parity-with-the-live-viewport). |
| `backgroundColor` | `SIMD4<Float>` | `(0.95, 0.95, 0.95, 1.0)` | RGBA background colour in the light appearance, sRGB (display) values. |
| `darkModeBackgroundColor` | `SIMD4<Float>?` | `ViewportConfiguration.defaultDarkModeBackgroundColor` | Background in the dark appearance; `nil` uses `backgroundColor` for both. Matches `ViewportConfiguration.darkModeBackgroundColor`. |
| `appearance` | `RenderAppearance` | `.system` | Which background the render uses: `.system` (the system appearance at render time, like the onscreen view), `.light` or `.dark`. Pin one for reproducible output. See below. |
| `showGrid` | `Bool` | `true` | Draw the ground grid (XY plane). |
| `showAxes` | `Bool` | `true` | Draw the RGB world-space axes. |
| `gridStyle` | `GridStyle` | `.plane` | Grid style; matches `ViewportConfiguration.gridStyle`. |
| `gridSize` | `Float` | `100` | Side of the square grid around the origin; matches `ViewportConfiguration.gridSize`. |
| `axisLength` | `Float?` | `nil` | Axis length; `nil` sizes the axes to the rendered bodies, as `ViewportConfiguration.axisLength` does. |
| `axisRadius` | `Float?` | `nil` | Axis radius; `nil` is automatic (1 % of the axis length for `.cylinder`), as `ViewportConfiguration.axisRadius`. |
| `axisStyle` | `AxisStyle` | `.cylinder` | Axis style; matches `ViewportConfiguration.axisStyle`. |
| `msaaSampleCount` | `Int` | `4` | MSAA sample count. `1` or less disables MSAA; otherwise the largest of 8, 4 and 2 that does not exceed it and that the device supports is used. Can change between renders on one `OffscreenRenderer`. |
| `gridBaseSpacing` | `Float` | `1.0` | Fundamental grid unit in world units, mirroring `ViewportConfiguration.gridBaseSpacing`. |
| `gridSubdivisions` | `Int` | `10` | Subdivision factor between adaptive grid spacing levels, mirroring `ViewportConfiguration.gridSubdivisions`. |
| `edgeLineConfiguration` | `EdgeLineConfiguration` | `.default` | Edge width and dash pattern, mirroring `ViewportController.edgeLineConfiguration` (which starts from `ViewportConfiguration.edgeLineConfiguration`). See [`EdgeLineConfiguration`](Configuration.md#edgelineconfiguration). |
| `explicitOrthoBounds` | `OrthoBounds?` | `nil` | Override projection with exact world-unit bounds. See `OrthoBounds`. |
| `pixelPan` | `SIMD2<Float>?` | `nil` | Screen-space nudge in pixels. `+x` = right, `+y` = down. Lightweight alternative to adjusting the camera for small registration corrections. The near/far fit counts overlay bodies inside the panned (and `explicitOrthoBounds`) view, so an overlay either brings into view is not clipped (#209). |
| `measurements` | `[ViewportMeasurement]` | `[]` | Measurement annotations composited over the Metal pass via Core Graphics. World-space anchors must already be resolved on the input values. |
| `edgeIntensity` | `Float` | `1.0` | Edge intensity, mirroring `ViewportController.edgeIntensity`: `1` is fully opaque, lower values fade edges linearly with view distance between the near and far clip planes, `0` hides them. |
| `clipPlanes` | `[ClipPlane]` | `[]` | Section planes, mirroring `ViewportController.clipPlanes`. The first `ClipPlane.maxActivePlanes` (4) enabled planes clip every pass, the shadow map included. |
| `selectedBodyIDs` | `Set<String>` | `[]` | Bodies drawn selected (tint and outline ring), mirroring `ViewportController.selectedBodyIDs`. Meshed bodies get the ring in every display mode, translucent ones included; edge-only and point bodies get none. |
| `hoveredBodyID` | `String?` | `nil` | Body drawn hovered (lighter tint and outline), mirroring `ViewportController.hoveredBodyID`. |
| `selectionOutline` | `SelectionOutlineStyle` | `.selection` | Outline colour and pixel width for selected bodies, mirroring `ViewportConfiguration.selectionOutline`. |
| `hoverOutline` | `SelectionOutlineStyle` | `.hover` | Outline colour and pixel width for the hovered body, mirroring `ViewportConfiguration.hoverOutline`. |
| `selectionTint` | `SelectionTintStyle` | `.selection` | Surface tint colour and strength for selected bodies, mirroring `ViewportConfiguration.selectionTint`. `.off` removes the wash. See [`SelectionTintStyle`](Configuration.md#selectiontintstyle). |
| `hoverTint` | `SelectionTintStyle` | `.hover` | Surface tint for the hovered body, mirroring `ViewportConfiguration.hoverTint`. |
| `heightfieldMeshCellPixels` | `Float` | `4` | The widest a [heightfield](Heightfield.md) mesh cell may appear, in pixels, mirroring `ViewportConfiguration.heightfieldMeshCellPixels` (clamped to `1...32`; 2 is a cost cliff). |
| `heightfieldLatticePixels` | `Float` | `16` | How far apart the lines of a heightfield's [lattice](Heightfield.md#the-wireframe-lattice) (`.wireframe`, and `.shadedWithEdges` over the surface) are on screen, in pixels, mirroring `ViewportConfiguration.heightfieldLatticePixels` (clamped to `1...256`). No effect in other display modes. |
| `autoSmoothNormals` | `Bool` | `false` | Crease-aware normal smoothing of interleaved meshes, mirroring `ViewportConfiguration.autoSmoothNormals` (on in `.cadHighQuality`). |
| `normalSmoothingCreaseAngle` | `Float` | `0.524` | Crease angle in radians for `autoSmoothNormals`. |
| `enableSilhouettes` | `Bool` | `true` | Screen-space depth silhouettes, mirroring `ViewportConfiguration.enableSilhouettes`. Shares one composite pass with SSAO (tone mapping happens in the surface shader, not here); the pass is skipped in `.wireframe` and `.unlit`. |
| `silhouetteThickness` | `Float` | `1.0` | Mirrors `ViewportConfiguration.silhouetteThickness`. |
| `silhouetteIntensity` | `Float` | `0.7` | Mirrors `ViewportConfiguration.silhouetteIntensity`. |
| `renderingQuality` | `RenderingQuality` | `.standard` | Surface path, mirroring `ViewportConfiguration.renderingQuality`: GPU PN-triangle tessellation at `.enhanced`; mesh shaders at `.maximum` on Apple9 GPUs (M3, A17 and later), which subdivide each triangle with the same PN patches and per-frame factors as `.enhanced` (#175), falling back to tessellation elsewhere. Direct-mesh bodies, and bodies whose `faceIndices` don't cover every triangle, draw their mesh as given. The mesh-shader shadow map has its own object function (`meshlet_shadow_object`), so it binds the uniform struct its functions declare and no longer aborts under Metal API validation (`MTL_DEBUG_LAYER=1`). |
| `tessellationMaxFactor` | `Int` | `32` | Mirrors `ViewportConfiguration.tessellationMaxFactor`; clamped to `2...64` and rounded up to even. |
| `adaptiveTessellation` | `Bool` | `true` | Mirrors `ViewportConfiguration.adaptiveTessellation`. Adaptive factors depend only on the camera, the output size and `tessellationMaxFactor`. |
| `uniformTessellationFactor` | `UniformTessellationFactor` | `.loadAdaptive()` | Factor when `adaptiveTessellation` is `false`. `.fixed(n)` uses `n`; `.loadAdaptive` has no load to follow offscreen and always uses `tessellationMaxFactor`, so the same options always give the same image. |
| `pickRadius` | `Int` | `0` | Tolerance of the offscreen GPU pick, mirroring `PickingConfiguration.pickRadius`: `0` picks the exact pixel, above `0` the best hit in the `(2 * pickRadius + 1)` square around it. Clamped to `0...32`. Used by [`renderPickMap`](#gpu-picking) and its pick methods; it changes nothing in a render. |
| `pickFollowsDisplayMode` | `Bool` | `true` | Whether the offscreen GPU pick writes only what `displayMode` shows, mirroring `PickingConfiguration.followsDisplayMode`: faces when it shows surfaces, a mesh body's edges and arcs when it shows edges. `false` writes every kind a body carries in every mode (`.wireframe` picks faces, `.shaded` picks edges). See [Picking: Picking independent of the display mode](Picking.md#picking-independent-of-the-display-mode). It changes nothing in a render. |
| `selectionFilter` | `PickResultFilter?` | `nil` | Filter the offscreen pick passes its hit through, mirroring `ViewportController.selectionFilter`; a `.widget`-layer hit bypasses it, as live. |
| `pickableKinds` | `Set<PrimitiveKind>` | every kind | The kinds the offscreen GPU pick writes, mirroring `PickingConfiguration.pickableKinds`. A kind outside the set is never written, so it takes no pixel and never wins the `pickRadius` neighbourhood choice: with `[.face]`, a pixel on an edge's pick band or a vertex's square returns the face under it. A face outside the set still hides what is behind it where `displayMode` draws surfaces; a `.widget`-layer body ignores the set, as it bypasses `selectionFilter`. `OffscreenPickMap.pickableKinds` reports the set a map was rendered with. See [Picking: Picking one kind](Picking.md#picking-one-kind). It changes nothing in a render. |

> **Behaviour change (issue #136):** the default options now run the SSAO / silhouette composite (as the live viewport's defaults do), so a lit render is ambient-occluded and silhouetted. Lit surfaces are ACES tone-mapped in linear space whether or not the composite runs. Set `enableSilhouettes = false` and `lightingConfiguration.enableSSAO = false` for the previous look.
>
> The scene-content defaults changed too, to match a default `ViewportController`: `displayMode` is now `.shaded` (was `.shadedWithEdges`), `showGrid` and `showAxes` are now `true` (were `false`), and `cameraState` is now `.isometric` (was `CameraState()`). Pass the old values explicitly to keep the previous framing and content.

### Initializer

```swift
public init(
    width: Int = 1024,
    height: Int = 768,
    // Scene defaults come from ViewportController.defaultConfiguration (.cad).
    cameraState: CameraState = .isometric,
    displayMode: DisplayMode = .shaded,
    xrayOpacity: Float = DisplayMode.defaultXRayOpacity,
    lightingConfiguration: LightingConfiguration = .threePoint,
    backgroundColor: SIMD4<Float> = SIMD4<Float>(0.95, 0.95, 0.95, 1.0),
    darkModeBackgroundColor: SIMD4<Float>? = ViewportConfiguration.defaultDarkModeBackgroundColor,
    appearance: RenderAppearance = .system,
    showGrid: Bool = true,
    showAxes: Bool = true,
    msaaSampleCount: Int = 4,
    gridBaseSpacing: Float = 1.0,
    gridSubdivisions: Int = 10,
    gridStyle: GridStyle = .plane,
    gridSize: Float = 100.0,
    axisLength: Float? = nil,
    axisRadius: Float? = nil,
    axisStyle: AxisStyle = .cylinder,
    edgeLineConfiguration: EdgeLineConfiguration = .default,
    explicitOrthoBounds: OrthoBounds? = nil,
    pixelPan: SIMD2<Float>? = nil,
    measurements: [ViewportMeasurement] = [],
    edgeIntensity: Float = 1.0,
    clipPlanes: [ClipPlane] = [],
    selectedBodyIDs: Set<String> = [],
    hoveredBodyID: String? = nil,
    selectionOutline: SelectionOutlineStyle = .selection,
    hoverOutline: SelectionOutlineStyle = .hover,
    selectionTint: SelectionTintStyle = .selection,
    hoverTint: SelectionTintStyle = .hover,
    heightfieldMeshCellPixels: Float = 4,
    heightfieldLatticePixels: Float = 16,
    autoSmoothNormals: Bool = false,
    normalSmoothingCreaseAngle: Float = 0.524,
    enableSilhouettes: Bool = true,
    silhouetteThickness: Float = 1.0,
    silhouetteIntensity: Float = 0.7,
    renderingQuality: RenderingQuality = .standard,
    tessellationMaxFactor: Int = 32,
    adaptiveTessellation: Bool = true,
    uniformTessellationFactor: UniformTessellationFactor = .loadAdaptive(),
    pickRadius: Int = 0,
    pickFollowsDisplayMode: Bool = true,
    selectionFilter: PickResultFilter? = nil,
    pickableKinds: Set<PrimitiveKind> = Set(PrimitiveKind.allCases)
)

@MainActor
public init(matching controller: ViewportController, width: Int, height: Int)
```

`init(matching:width:height:)` copies everything the offscreen path honours from a live controller: camera, display mode, lighting, grid and axes, edge intensity, clip planes, selection and hover, the controller's `selectionFilter`, and the relevant `ViewportConfiguration` fields (background colour, MSAA, grid style, edge lines, selection and hover outline styles, silhouettes, normal smoothing). The settings the controller publishes as live properties are copied as they are now, not as the controller was created with: `gridSize`, `gridBaseSpacing`, `gridSubdivisions`, `gridStyle`, `axisLength`, `axisRadius`, `axisStyle`, `pickRadius`, `pickFollowsDisplayMode`, `pickableKinds`, `edgeLineConfiguration`, `enableSilhouettes`, `silhouetteThickness`, `silhouetteIntensity`, `renderingQuality`, `tessellationMaxFactor` (these two never above the values the controller was created with, as the live renderer draws them), `adaptiveTessellation` and `uniformTessellationFactor`, and the theme: `selectionTint`, `hoverTint`, `selectionOutline`, `hoverOutline`, `backgroundColor` and `darkModeBackgroundColor`. The background keeps its appearance rule: the options get `appearance: .system`, so the colour a render uses is `resolvedBackgroundColor`, the live dark colour in a dark system appearance. Measurements are not copied, and neither is the Low Power Mode response (`lowPowerModeResponse`, #290): an offscreen render is drawn as the controller's settings ask, in Low Power Mode or not.

**Example: thumbnail of what the viewport currently shows:**

```swift
let opts = OffscreenRenderOptions(matching: controller, width: 512, height: 384)
let image = renderer.render(bodies: bodies, options: opts)
```

### How a headless render picks its appearance

Offscreen defaults follow onscreen. `MetalViewportView` follows the SwiftUI colour scheme of its environment; a headless render has no view, so `appearance` decides:

| `RenderAppearance` | Background |
|---|---|
| `.system` (default) | As `.dark` when the appearance in effect at render time is dark, otherwise as `.light`. macOS: `NSApp.effectiveAppearance` when the process has an `NSApplication`, so an app that forces its own appearance with `NSApp.appearance` renders in it; a plain headless process with no application uses the user's Light/Dark setting. iOS/visionOS: `UITraitCollection.current`. That is usually unspecified outside a view's trait update, which makes a headless render light; call `render` inside your view's `traitCollection.performAsCurrent { … }` to follow its style, or pin `.light` / `.dark` (#202) |
| `.light` | `backgroundColor` |
| `.dark` | `darkModeBackgroundColor`, or `backgroundColor` when that is `nil` |

Because `.system` makes the image depend on the host's appearance, **pin `.light` or `.dark` wherever output must be reproducible**: tests, CI, golden/reference images and documentation figures. This package's own pixel tests and its `DocFigures` / `CookbookRender` harnesses pin `.light`. `resolvedBackgroundColor` returns the colour a render will use.

```swift
var options = OffscreenRenderOptions(width: 800, height: 600, appearance: .light)  // CI-stable
```

**Example: render a diagnostic unlit pass at 2 K:**

```swift
var opts = OffscreenRenderOptions(
    width: 2048,
    height: 2048,
    displayMode: .unlit,
    backgroundColor: SIMD4<Float>(0.1, 0.1, 0.1, 1.0),
    showAxes: true
)
```

---

## OffscreenRenderError

```swift
public enum OffscreenRenderError: Error, Sendable
```

Thrown by `OffscreenRenderer.renderToPNG(bodies:url:options:)`.

| Case | Meaning |
|------|---------|
| `.renderFailed` | The Metal render pass returned no image. |
| `.fileCreationFailed` | `CGImageDestinationCreateWithURL` could not open the destination URL. |
| `.writeFailed` | `CGImageDestinationFinalize` failed to write the PNG. |

---

## OffscreenRenderer

```swift
@MainActor
public final class OffscreenRenderer: Sendable
```

Headless Metal renderer that produces a `CGImage` from an array of `ViewportBody` values without requiring `MTKView` or a window. Uses MSAA 4× by default, an MSAA resolve pass, and a CPU-side blit readback. Translucent bodies (opacity < 1, or every body in `.xray`) have their surfaces deferred to a back-to-front sorted pass; their edges still draw. An orthographic camera (or `explicitOrthoBounds`) has its eye moved back along the line of sight in front of its bodies, overlay bodies and axes, as `CameraState.placingOrthographicEye(inFrontOf:)` does, so an eye built inside the scene does not near-clip it (issue #215). Where the eye is placed changes neither the projection, the lit shading nor the depth range: in orthographic, lit shading takes its view vector along the line of sight, the same for every pixel, rather than toward the eye (live too), the clip planes are fitted to the scene's depth rather than to the eye (`CameraState.clipPlanes(sceneBounds:)`), and the composite pass (SSAO, silhouettes) decodes orthographic depth linearly and measures its thresholds against the height of the view, so the edge depth fade and the composite look the same wherever the eye is (issue #217). Point-cloud bodies (`primitiveKind == .point`) are drawn via a dedicated point-sprite pipeline.

The renderer caches GPU buffers per body ID and regenerates them only when a body's `generation` counter changes, which happens on `init` and on any geometry mutation.

> **Picking:** `render(bodies:options:)` draws no pick texture. The GPU pick pass runs on request, through `renderPickMap(bodies:options:)`, `performPick(bodies:at:options:)` and `performRegionPick(bodies:rect:options:)`, and per-body `isPickable` is honoured there (see [GPU picking](#gpu-picking)). Selection and hover are drawn (tint and outline ring) from `OffscreenRenderOptions.selectedBodyIDs` / `hoveredBodyID`.

### Parity with the live viewport

For the same bodies and settings, `OffscreenRenderer` produces the same image as a headless frame of `ViewportRenderer` (pinned per scene by `OffscreenParityTests`). `OffscreenRenderOptions(matching:width:height:)` copies those settings from a live `ViewportController`.

Reproduced offscreen: the shadow map, grid, axes, opaque and transparent surfaces (interleaved and direct-mesh), edges (native and quad-expanded), analytic arcs, point clouds, per-vertex colours on mesh bodies (`vertexColors` with `vertexColorMode`, on every mesh path), per-triangle highlights (`triangleStyles`), per-segment edge colours and visible range (`edgeColors`, `edgeDrawRange`), the selection/hover tint and outline, the overlay render layer (drawn last on top of all geometry, in every display mode, arcs included, neither casting nor receiving shadows), clip planes (first four enabled, shadow map included), `edgeIntensity`, crease-aware normal smoothing, the linear-space lighting and ACES tone mapping (`exposure`, `whitePoint`), the SSAO occlusion and blur passes (`lightingConfiguration.ssaoBlur`) and the SSAO / silhouette composite, image-based lighting plus the HDR skybox (`drawBackground`) from the environment map named by `LightingConfiguration.environmentMapURL` / `environmentMapData`, and the `renderingQuality` surface paths: PN-triangle tessellation (`.enhanced`, `tessellationMaxFactor`, `adaptiveTessellation`, `uniformTessellationFactor`) and mesh shaders (`.maximum` on Apple9, which subdivide each triangle in the mesh stage from the same patches and factors, up to 16 segments per edge, #175) in the shaded, shadow-map and SSAO depth passes. The per-triangle highlight, the selection stencil mask and the outline are drawn on the tessellated or mesh-shader surface too, so a highlight is not hidden by the PN bulge and the ring sits outside the rounded silhouette (#202). These passes evaluate the same patch through different vertex functions and rely on them producing bit-identical positions, which Apple GPUs do in practice; Metal only guarantees it for `[[invariant]]` positions in a library compiled with `preserveInvariance`, which the build-time `default.metallib` cannot be. That guarantee is deferred (#209): SwiftPM and Xcode pass no flags to a package's build-time metallib, and the Metal compiler ignores the in-source `#pragma clang fp` and `#pragma metal fp` controls, so it needs the run-time compile path described in #209. A highlight over a mesh-shader surface does not rely on it: it is drawn with a small depth bias toward the viewer (#213). Every mesh-shader pass places vertices with that same `pnPatchPosition` through the same subdivision, so the passes agree on the surface. PN patch edges whose end normals differ by more than `normalSmoothingCreaseAngle` stay flat. Overlay bodies draw the untessellated mesh, as live, and are left out of the per-frame tessellation factors.

Not reproduced offscreen:

| Live feature | Offscreen behaviour |
|---|---|
| An environment map loaded imperatively with `ViewportRenderer.loadEnvironmentMap(...)` | Lives on that renderer and is not seen offscreen. Name the map in `LightingConfiguration` instead. |
| The tessellation load governor (`uniformTessellationFactor = .loadAdaptive`) | Not run: offscreen tessellates uniformly at `tessellationMaxFactor`, so output is deterministic. A live view whose GPU is saturated may be tessellating more coarsely. A debug build, which leaves the GPU idle, never saturates it, and the governor ignores the slow frames that follow an idle GPU (see `UniformTessellationFactor` in the Configuration reference). |
| The Low Power Mode response (`ViewportController.lowPowerModeResponse`) | Not applied, so output does not depend on the power state. The live view may be drawing less (see [`LowPowerModeResponse`](Configuration.md#lowpowermoderesponse-1)). |
| TAA and progressive accumulation | Not run; MSAA (`msaaSampleCount`) is the only anti-aliasing. |
| Depth of field | Never applied by the composite pass. |
| Frustum culling | Not run; it only affects performance. |

The GPU pick pass is reproduced, but on request rather than with every render: see [GPU picking](#gpu-picking).

### Initializer

```swift
public init?()
```

Returns `nil` if the system provides no default Metal device or command queue, if the module's resource bundle is not found (see [The resource bundle](#the-resource-bundle)), or if any required pipeline state fails to compile. In practice this succeeds on any device that supports Metal (iOS 18+, macOS 15+, visionOS 1+) when the bundle is installed.

**Example:**

```swift
guard let renderer = await MainActor.run(body: { OffscreenRenderer() }) else {
    fatalError("Metal not available")
}
```

#### The resource bundle

Both renderers load their shaders from the module's SwiftPM resource bundle, `OCCTSwiftViewport_OCCTSwiftViewport.bundle`: the build-time `default.metallib` when the build system made one (Xcode's, and SwiftPM's `swiftbuild`), else `Shaders.metal`, compiled at run time (SwiftPM's `native` build system, which only copies the source). The renderers look for the bundle in the places SwiftPM's generated `Bundle.module` accessor does, in its order, and in one more:

1. In a debug build, the directory named by the `PACKAGE_RESOURCE_BUNDLE_PATH` environment variable (or the older `PACKAGE_RESOURCE_BUNDLE_URL`).
2. The main bundle's `resourceURL`: `Contents/Resources` of a macOS app, the `.app` itself on iOS.
3. The resource directory of the bundle that holds the module: the framework, if the module is linked into one.
4. The main bundle's `bundleURL`: the directory of a command-line tool's executable. A symbolic link to the executable is followed.
5. When the module's code is in a bundle other than the main one, the directory that holds that bundle. SwiftPM's `native` build system leaves the resource bundle beside the `.xctest` in the build directory, so a test run finds it there.

When none of them holds the bundle, the init logs `No shader library on <device>: resource bundle OCCTSwiftViewport_OCCTSwiftViewport.bundle not found in <directories>` and returns `nil`, as it does for a missing Metal device. `MetalViewportView` then shows its fallback colour. The lookup is repeated on every init, so a host that installs the bundle after a first `nil` gets a renderer on the next try.

Before #276 the renderers read `Bundle.module`, whose generated accessor ends the process with a `fatalError` when it finds no bundle, so a host copied away from its build directory died on its first renderer and the `nil` could not be reached. Such a host (a command-line tool installed to `~/.local/bin`, say) has to install the bundle beside its executable: copy `.build/release/OCCTSwiftViewport_OCCTSwiftViewport.bundle` next to the binary. An app built by Xcode already carries it in `Contents/Resources`. SwiftPM's `native` build system also bakes the absolute path of its build directory into the accessor and tries it last; the renderers do not, so a host built that way and copied away needs the bundle beside it even on the machine that built it. The shaders are not embedded in the module, because SwiftPM allows one rule per resource file: embedding `Shaders.metal` would replace the precompiled `default.metallib` with a run-time compile, which took 11.5 s on a cold shader cache in one measurement on an M4 (a busy machine, so an upper-end figure).

### Rendering

#### `render(bodies:options:)`

```swift
public func render(
    bodies: [ViewportBody],
    options: OffscreenRenderOptions = .init()
) -> CGImage?
```

Renders `bodies` synchronously and returns a `CGImage` in BGRA8 format, or `nil` on failure. Blocks the calling thread until the GPU command buffer and the blit readback both complete.

Invisible bodies (`isVisible == false`) are skipped. Scene-adaptive near/far clip planes are derived from the union of all visible geometry bounding boxes.

**Example:**

```swift
@MainActor
func snapshot(bodies: [ViewportBody], camera: CameraState) -> CGImage? {
    guard let renderer = OffscreenRenderer() else { return nil }
    let opts = OffscreenRenderOptions(
        width: 1920,
        height: 1080,
        cameraState: camera,
        displayMode: .shadedWithEdges
    )
    return renderer.render(bodies: bodies, options: opts)
}
```

#### `renderToPNG(bodies:url:options:)`

```swift
@discardableResult
public func renderToPNG(
    bodies: [ViewportBody],
    url: URL,
    options: OffscreenRenderOptions = .init()
) throws -> Int
```

Renders `bodies` and writes the result as a PNG to `url`. Returns the written file size in bytes. Throws `OffscreenRenderError` on failure.

**Example:**

```swift
@MainActor
func savePNG(bodies: [ViewportBody], to url: URL) throws {
    guard let renderer = OffscreenRenderer() else { return }
    let size = try renderer.renderToPNG(bodies: bodies, url: url)
    print("Wrote \(size) bytes to \(url.lastPathComponent)")
}
```

### Heightfield bodies

A body with a [`heightfield`](Heightfield.md) renders, shadows, outlines and picks offscreen exactly as it does live, through the same tile planner and shaders: the shaded and translucent passes, the shadow map (with its own light-side tile plan), the SSAO and silhouette depth prepass, section planes, the selection outline, the overlay layer, and the GPU pick pass (`PickResult.heightfield`). The renderer keeps the GPU copy of each field and uploads only the tiles edited since it last drew, so calling `render` after `replace(region:...)` is cheap. `.wireframe` draws a heightfield as a [lattice](Heightfield.md#the-wireframe-lattice) (the surface is not drawn), through the same code, and picks its lines; `.shadedWithEdges` draws the same lattice [over the shaded surface](Heightfield.md#over-the-surface-shadedwithedges). A field with a [skirt](Heightfield.md#the-skirt) draws its walls and base the same way in both renderers, in every mode that draws the surface. A field the GPU cannot allocate is logged once (`os.Logger`, subsystem `OCCTSwiftViewport`, category `Heightfield`) and not drawn.

### GPU picking

An offscreen renderer can ask what is under a pixel without a view. The pick pass is the live viewport's own: the same pipelines, the same `PickEncoding` (RG32Uint, R = object index, G = 30-bit primitive index + 2 kind bits), the same `PickResult`. For the same scene and camera, an offscreen pick returns the same `PickResult` as `ViewportRenderer.performPick(at:completion:)` and `performRegionPick(rect:completion:)` (pinned per body kind by `OffscreenPickTests`, which compares every sampled pixel with a live headless frame).

Everything the live pick handles is stamped: interleaved and direct-mesh faces; tessellated (`.enhanced`) and mesh-shader (`.maximum`) surfaces, which report the input triangle index; edges (`edgeIndices`, `edgeDrawRange`) and analytic arcs, native or quad-expanded to the drawn width; vertices and point-cloud bodies; and overlay-layer bodies, which win over the geometry they cover. `displayMode` decides what is written (`.wireframe` writes no faces) unless `pickFollowsDisplayMode` is `false`, which writes every kind in every mode, only the kinds in `pickableKinds` are written, `clipPlanes` discard clipped fragments, each body's `transform` is applied, `isVisible` and `isPickable` are honoured, and bodies are numbered in draw order over the visible ones, so `PickResult.bodyIndex` agrees with a live viewport showing the same list. The frame is the one `render(bodies:options:)` draws for the same options: same camera, projection and scene-fitted near/far planes.

The pass shares its encoder with the live renderer (`RendererSharedSetup.encodePickPass`), so the two cannot drift apart. The pick is 1x, so `msaaSampleCount` has no effect on it.

#### `renderPickMap(bodies:options:)`

```swift
public func renderPickMap(
    bodies: [ViewportBody],
    options: OffscreenRenderOptions = .init()
) -> OffscreenPickMap?
```

Runs the pick pass and reads the whole pick texture back, synchronously. Returns `nil` when `options.width` or `height` is not positive, or a texture, pipeline or command buffer cannot be made. Pick any number of pixels, neighbourhoods and regions from the returned [`OffscreenPickMap`](#offscreenpickmap); the render is paid once. Costs `8 * width * height` bytes of readback.

#### `performPick(bodies:at:options:)`

```swift
public func performPick(
    bodies: [ViewportBody],
    at pixel: SIMD2<Int>,
    options: OffscreenRenderOptions = .init()
) -> PickResult?
```

The offscreen `performPick(at:completion:)`: renders the pick pass and returns the pick under `pixel` (render pixels, origin top left), or `nil` for background. With `options.pickRadius` above `0` it samples the `(2r + 1)` square around the pixel and returns the best hit (a vertex over an edge over a face among the `options.pickableKinds`, the nearest of equals), exactly as the live neighbourhood pick does. A hit that `options.selectionFilter` rejects is a miss, except a widget-layer hit. Synchronous, and it renders the pass on every call: to pick many pixels of one scene use `renderPickMap`.

#### `performRegionPick(bodies:rect:options:)`

```swift
public func performRegionPick(
    bodies: [ViewportBody],
    rect: CGRect,
    options: OffscreenRenderOptions = .init()
) -> [PickResult]
```

The offscreen `performRegionPick(rect:completion:)`: every distinct primitive under `rect` (render pixels, clamped to the render), in scan order of first appearance, filtered by `options.selectionFilter`. Occlusion-aware and pixel-accurate; `[]` for a rectangle that misses the render or covers only background.

#### `performRegionPick(bodies:rect:around:options:)`

```swift
public func performRegionPick(
    bodies: [ViewportBody],
    rect: CGRect,
    around: SIMD2<Int>,
    options: OffscreenRenderOptions = .init()
) -> [RegionPickHit]
```

The same primitives, nearest first (#275): ordered by the distance from `around` (render pixels, never clamped, may lie outside `rect`) to the pixel of `rect` where each shows nearest, each with that pixel, as `ViewportRenderer.performRegionPick(rect:around:completion:)` returns them. The order, the tie-break and the nearest pixel of a partly hidden primitive are defined under [Nearest first](Picking.md#nearest-first). Synchronous, and it renders the pick pass on every call; for several taps of one scene call `renderPickMap(bodies:options:)` once and use `pickRegion(_:around:)`.

```swift
let map = renderer.renderPickMap(bodies: bodies, options: options)
let tap = SIMD2(412, 233)
let square = CGRect(x: tap.x - 22, y: tap.y - 22, width: 2 * 22 + 1, height: 2 * 22 + 1)
let candidates = map?.pickRegion(square, around: tap) ?? []  // nearest the tap first
```

**Example, matching what a live viewport shows:**

```swift
@MainActor
func whatIsUnderCursor(
    controller: ViewportController, bodies: [ViewportBody], pixel: SIMD2<Int>
) -> PickResult? {
    guard let renderer = OffscreenRenderer() else { return nil }
    let opts = OffscreenRenderOptions(matching: controller, width: 1024, height: 768)
    return renderer.performPick(bodies: bodies, at: pixel, options: opts)
}
```

### OffscreenPickMap

```swift
public struct OffscreenPickMap: Sendable
```

The pick texture of one offscreen render, on the CPU. Its methods decode through the same functions the live renderer's readback uses.

| Member | Notes |
|---|---|
| `width`, `height` | Size in pixels, from the render's options. |
| `pickRadius` | Tolerance `pick(at:)` samples with (`options.pickRadius`). |
| `selectionFilter` | Filter picks pass through (`options.selectionFilter`). |
| `func pick(at: SIMD2<Int>) -> PickResult?` | The exact pixel (clamped to the render) when `pickRadius` is `0`, else the best hit in the neighbourhood. Filtered. |
| `func pickRegion(_: CGRect) -> [PickResult]` | Distinct primitives under the rectangle, in scan order of first appearance. Filtered. |
| `func pickRegion(_: CGRect, around: SIMD2<Int>) -> [RegionPickHit]` | The same primitives nearest first to `around`, each with the pixel it is nearest at (see [Nearest first](Picking.md#nearest-first)). Filtered. |

---

## ViewportRenderer

```swift
@MainActor
public final class ViewportRenderer: NSObject, MTKViewDelegate, Sendable
```

The live Metal render loop. Created by `MetalViewportView` and configured by a `ViewportController`. Implements `MTKViewDelegate` to drive the `MTKView` draw loop. Handles the full rendering pipeline including MSAA, shadow mapping, hardware tessellation (PN triangles on `.enhanced`/`.maximum` quality), mesh shaders (Apple9+ GPU families), SSAO post-processing, TAA, environment map IBL, the GPU pick texture, and per-body features such as transparency, triangle highlights, and render-layer separation.

Most behaviour is configured via `ViewportController` properties rather than directly on this type. The public surface is intentionally narrow.

`draw(in:)` encodes a frame only when something has changed or the picture is still converging, unless `ViewportController.drawsOnlyOnChanges` is `false`: see [Drawing only on changes](Views.md#drawing-only-on-changes). The environment map loads, `clearEnvironmentMap()` and `invalidateBuffers()` below each ask for a frame.

In orthographic each frame draws the controller's camera with its eye moved back, if need be, in front of the bodies, overlay bodies and axes (`CameraState.placingOrthographicEye(inFrontOf:)`), as `OffscreenRenderer` does (issue #215). The axes count as thick as they are drawn, and the grid, which the eye is not placed in front of, is drawn with depth clamping, so the part of it in front of the eye is not near-clipped; both renderers do the same (issue #217). Under `MetalViewportView` the controller already keeps the eye there, so this changes nothing; it covers a controller without a `sceneBoundsProvider`, whose `cameraState` keeps its own `distance`.

### Initializer

```swift
public init?(controller: ViewportController, bodies: Binding<[ViewportBody]>)
```

Returns `nil` if Metal device/queue creation fails, the module's resource bundle is not found (the same lookup as `OffscreenRenderer`: see [The resource bundle](#the-resource-bundle)), or any required pipeline state cannot be compiled. `configuration.msaaSampleCount` is first clamped to a count the device supports (the same mapping `OffscreenRenderer` uses), so an unsupported value no longer makes this fail; `MetalViewportView` configures its `MTKView` with the clamped count. Normally called by `MetalViewportView`; you do not need to create `ViewportRenderer` directly.

### Properties

#### `metalDevice`

```swift
public var metalDevice: MTLDevice { get }
```

The underlying `MTLDevice`. Exposed for `MTKView` configuration (for example setting `preferredFramesPerSecond`).

#### `lastDrawableSize`

```swift
public private(set) var lastDrawableSize: CGSize
```

The most recent drawable size in pixels, updated each frame. Use this to convert point coordinates to drawable pixels without accessing `UIScreen`/`NSScreen` (works on iOS, macOS, and visionOS).

#### `effectiveRenderingQuality`

```swift
public var effectiveRenderingQuality: RenderingQuality { get }
```

The [`RenderingQuality`](Configuration.md#renderingquality) the renderer actually draws with: `ViewportController.renderingQuality`, or lower when the device can't run it (`.maximum` without an Apple9 GPU runs `.enhanced`; that fallback is logged once, when the renderer is created) or when it is above the created quality, whose pipelines are all the renderer builds. Lower too with `debugDisableTessellation` on, and while a Low Power Mode response caps the live view's quality (#290). `ViewportController.effectiveRenderingQuality` forwards it (`nil` before a renderer is attached).

### Environment map (IBL)

Three overloads load an equirectangular HDR environment map into the IBL pipeline. On success, the renderer generates prefiltered, irradiance, and cube-map textures and applies them to subsequent frames.

#### `loadEnvironmentMap(data:)`

```swift
public func loadEnvironmentMap(data: Data)
```

Legacy path. Expects raw bytes in the layout `Int32 width | Int32 height | RGBA32Float pixels`.

#### `loadEnvironmentMap(url:)`

```swift
public func loadEnvironmentMap(url: URL) throws
```

Loads a Radiance `.hdr` file. Throws on parse failure.

**Example:**

```swift
if let url = Bundle.main.url(forResource: "studio", withExtension: "hdr") {
    try renderer.loadEnvironmentMap(url: url)
}
```

#### `loadEnvironmentMap(width:height:pixels:)`

```swift
public func loadEnvironmentMap(width: Int, height: Int, pixels: [Float])
```

Loads pre-decoded equirectangular RGBA32Float pixel data.

#### `clearEnvironmentMap()`

```swift
public func clearEnvironmentMap()
```

Removes the current environment map and disables IBL on subsequent frames.

### Buffer management

#### `invalidateBuffers()`

```swift
public func invalidateBuffers()
```

Clears the GPU buffer cache so all body buffers are rebuilt on the next draw call. Call this if you have replaced all body geometry outside the normal generation-counter mechanism.

### GPU picking

#### `performPick(at:completion:)`

```swift
public func performPick(at pixel: SIMD2<Int>, completion: @escaping @Sendable (PickResult?) -> Void)
```

Asynchronously reads a single pixel of the last frame's pick pass, drawing that pass first if no pick has since the frame, and calls `completion` on the main actor with the decoded `PickResult`, or `nil` for a background or no-hit pixel. The pixel coordinate is in drawable pixels (not points).

Each texel is two 32-bit channels: R is the body's draw-order `objectIndex` and G is a 30-bit primitive index plus a 2-bit kind (see [Picking: Bit layout](Picking.md#bit-layout)). The renderer rebuilds the `objectIndex → bodyID` map each frame. The texel is 8 bytes, so the readback and the texture are twice what the old R32Uint target took (see [Picking: Cost](Picking.md#cost)); in exchange a scene can hold 4 billion pickable bodies and a body 1 billion primitives per kind, and `triangleIndex` is always exact.

**Example:**

```swift
// In a tap handler, convert the tap point to drawable pixels first.
let scale = renderer.lastDrawableSize.width / viewSize.width
let drawablePx = SIMD2<Int>(Int(tapPt.x * scale), Int(tapPt.y * scale))
renderer.performPick(at: drawablePx) { result in
    if let result {
        print("Hit body \(result.bodyID), primitive \(result.triangleIndex)")
    }
}
```

### MTKViewDelegate (protocol conformance)

These are protocol requirements; you will not normally call them directly.

```swift
nonisolated public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize)
nonisolated public func draw(in view: MTKView)
```

### Off-screen frame rendering (internal)

`ViewportRenderer` can render a frame without a live `MTKView` drawable. This is **internal**, not public API: it exists so the live renderer's real per-frame output can be regression-tested, which was previously impossible (issue #103, follow-up to #101/#102).

```swift
// Internal to the module; reachable from tests via @testable import.
struct FrameRenderTargets {
    let mainPassDescriptor: MTLRenderPassDescriptor
    let finalColorTexture: MTLTexture
    let size: CGSize
    let presentable: (any MTLDrawable)?
}

func encodeFrame(into targets: FrameRenderTargets)

func renderHeadlessBGRA(
    width: Int, height: Int, backgroundColor: SIMD4<Float>, frameCount: Int = 1
) -> [UInt8]?

func renderHeadless(
    width: Int, height: Int, backgroundColor: SIMD4<Float>, frameCount: Int = 1
) -> CGImage?
```

`draw(in:)` and `renderHeadlessBGRA(...)` are both thin wrappers over the same `encodeFrame(into:)`, so the off-screen path runs **every** pass the live path runs: shadow map, skybox, grid, axes, opaque and transparent surfaces, analytic arcs, point clouds, per-triangle highlights, selection outline, overlay layer, the TAA resolve, the SSAO occlusion pass and its depth-aware blur (only when `enableSSAO` is on; the blur is skipped when `lightingConfiguration.ssaoBlur` is `false`), and the SSAO/silhouette composite. (Tone mapping is not a pass: the surface shader applies it, so both renderers get it.) The RG32Uint pick pass is not part of either frame: a pick after it draws it ([Picking: When the pass is drawn](Picking.md#when-the-pass-is-drawn)). `draw(in:)` supplies the drawable's texture and presents it; the off-screen path supplies renderer-owned textures (`HeadlessRenderTargets`) built to the same specification `MetalViewRepresentable` configures on the live view (BGRA8 colour, `depth32Float_stencil8` depth/stencil, matching MSAA sample count) and presents nothing.

This differs from `OffscreenRenderer` in kind, not just degree: `OffscreenRenderer` is a separate public pipeline that shares the live renderer's shaders and pipeline factories and reproduces most of its passes (see [Parity with the live viewport](#parity-with-the-live-viewport)), but has no TAA or depth of field, and runs its pick pass on request (see [GPU picking](#gpu-picking)), whereas this path *is* the live renderer.

Notes:

- **TAA** accumulates across frames. Pass `frameCount > 1` to warm up the history texture before readback; a single frame has no history to blend. With TAA on and no composite (SSAO, silhouettes and depth of field all off), a final pass copies the TAA output to the target (issue #244), so a mesh body keeps its colour from the first frame.
- **State.** The call updates `lastDrawableSize` and the renderer's own caches, exactly as a live frame would. Use a dedicated renderer instance rather than one currently driving an on-screen view.
- **Picking works headlessly.** The first `performPick(at:)` / `performRegionPick(rect:)` after the call draws the frame's pick pass, as on screen.

`Tests/OCCTSwiftViewportTests/ViewportRendererHeadlessTests.swift` is the permanent harness built on this: a fixed battery of deterministic scenes, hashed per scene, with a `VIEWPORT_HEADLESS_DUMP_DIR` environment variable that dumps hashes plus raw BGRA buffers so two branches can be compared pixel-for-pixel.

### The frame's uniforms (internal)

`encodeFrame(into:)` builds the scene uniforms (the `Uniforms` struct the shaders read) once per frame, as the value `frameUniforms`, from the camera, the lighting and the controller's settings as they are when the frame starts (#336). Every pass draws from a copy of that value and sets what differs for it: `modelMatrix` for each body, and `shadowParams.z = 0` for an overlay body, which receives no shadow. The frame's pick pass keeps the same value (`PickPassFrame.uniforms`), so a pick that is drawn after the frame reads what the frame read. `OffscreenRenderer.render` does the same for one render. Building the value again for each body in each pass, which read the controller's published settings each time, took close to half of `encodeFrame`'s CPU time with 1,000 bodies.

A setting that reaches the shaders through `Uniforms` is therefore read from the controller in one place per renderer: where `frameUniforms` is built in `encodeFrame`, and `OffscreenFrameSetup.uniforms(options:...)` offscreen.

Each body's draw still sends its copy to both shader stages with `setVertexBytes` and `setFragmentBytes`; one uniform buffer per frame, bound once per pass, is not done yet (#336).

`Tests/OCCTSwiftViewportTests/FrameUniformsHashTests.swift` is the check that a change here leaves the picture alone: with `VIEWPORT_FRAME_UNIFORMS_HASHES` naming a file, it writes hashes of the frames and pick maps of a scene of mixed bodies (opaque, translucent, scaled, direct-mesh, point, arc and heightfield, a mesh and a heightfield on the overlay layer, one body selected and one hovered) in every display mode, with and without a clip plane, through both renderers. Run it on the commit before the change and on the one with it, and compare the two files with `diff`.

---

## Frames that repeat

Rendering the same opaque scene again gives the same bytes, on the live renderer and offscreen (issue #297, first seen as orthographic frames with a `.dots` grid that differed; the grid was not involved). Temporal anti-aliasing, where on, still changes the picture from frame to frame while it converges. `FrameRepeatTests` renders each of its scenes 20 times and compares the frames.

**Only a translucent surface is blended.** Every lit pipeline (interleaved, direct-mesh, tessellated, mesh-shader, heightfield sheet and skirt) is built without blending and again with source-over blending, and `RendererSharedSetup.surfaceBlending(alpha:)` chooses between them by the alpha the surface is drawn with. A new lit pipeline or draw has to do the same.

The lit fragment functions take screen-space derivatives (for the curvature shading, and for the face normals of `.flat`) from each 2 x 2 pixel quad. At one sample per pixel, where a quad straddles the edge two triangles share, the GPU takes its derivatives across both triangles, so they are wrong at those pixels. Two things were found to stop that: a draw that does not blend and whose fragment function can discard, and a fragment function that reads a barycentric coordinate. No lit function reads one, so an opaque surface needs both a pipeline without blending and the clip-plane `discard_fragment` in `shadedFragmentBody`, which counts even when no plane discards anything. With blending on, the values also varied from one render to the next where one surface covered part of another's quads: a few pixels moved by about 1 of 255, most visibly in an orthographic view, where the curvature term is strongest. An opaque `.flat` surface drawn with one sample per pixel matches the same triangles carrying their face normals as vertex data.

So some opaque pixels differ from 1.3.8. In `.flat` the difference was up to 24 of 255 in the mesh scenes compared and 85 on a heightfield with cells about a pixel wide. In the smooth-shaded modes, where only the curvature term moves, it was at most 5 on meshes and 24 on heightfields.

**What can still be wrong.** Sizes are out of 255.

- **A translucent surface at one sample per pixel** (`msaaSampleCount` 1, as in the `.performance` preset; the default is 4). A translucent surface (opacity below 1, `.xray`, a translucent overlay body) has to be blended, so it still has the fault ([#323](https://github.com/SecondMouseAU/OCCTSwiftViewport/issues/323)). Drawn at an opacity just under 1, where it should match the opaque surface, `.flat` was off by up to 19 at some edge pixels of a sphere mesh and 77 on a heightfield, and the smooth-shaded modes by up to 3 on that sphere and 29 on a heightfield seen at an angle. Between renders, pixels under overlapping translucent surfaces moved by 1 or 2, and by up to 7 with 30 overlapping translucent bodies in `.flat`. Compare those frames with a tolerance. At two or four samples a single translucent surface was within 1 of the opaque one, and repeated renders at four samples were the same.
- **`.flat` at two or four samples**, opaque or translucent. A few pixels at the edges between triangles have the wrong normal, by up to 51 on a sphere mesh, because the world position is interpolated at the centroid of the covered samples (for the section planes, [#164](https://github.com/SecondMouseAU/OCCTSwiftViewport/issues/164)).

These were measured on an Apple M4 running macOS. No iOS or visionOS device was measured.
