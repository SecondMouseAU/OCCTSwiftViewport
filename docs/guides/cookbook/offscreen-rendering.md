---
title: Offscreen Rendering
parent: Cookbook
nav_order: 10
---

# Offscreen Rendering

`OffscreenRenderer` renders `[ViewportBody]` to a `CGImage` or PNG file without
an `MTKView` or a window. It uses the same Metal pipelines as the interactive
viewport — the same Cook-Torrance GGX shading, the same shadow map, the same
transparent-surface sort, the same clip planes, highlights, selection outline,
overlay layer and SSAO / silhouette / tone-map composite — so for the same settings
headless output matches what a user sees on screen. An environment map named by the
lighting configuration's `environmentMapURL` or `environmentMapData` is loaded
automatically, lights headless renders, and is drawn as the skybox background when
`drawBackground` is on. To snapshot the current viewport, build the options from its
controller:

```swift
let options = OffscreenRenderOptions(matching: controller, width: 1024, height: 768)
```

The options take the controller's live settings as they are now, so the edge line width and dash a host
sets on `controller.edgeLineConfiguration` show in the snapshot.

The silhouette settings (`enableSilhouettes`, `silhouetteThickness`, `silhouetteIntensity`) are copied as the controller has them now, so a snapshot taken after the user toggled "outline the model" shows what the viewport shows.

Rendering quality and tessellation are copied the same way. The Low Power Mode response is not: an off-screen render is drawn as the controller's settings ask, even while the live view is holding shadows, ambient occlusion or tessellation back ([`LowPowerModeResponse`](../../reference/Configuration.md#lowpowermoderesponse-1)).

`renderingQuality` works as live: `.enhanced` tessellates curved surfaces with PN triangles
and `.maximum` does the same in mesh shaders on Apple9 GPUs, with a fixed (never load-governed) factor so
the output is reproducible. The headless path does not do TAA or depth of field; see
[Parity with the live viewport](../../reference/Rendering.md#parity-with-the-live-viewport).
It can also answer "what is under this pixel" without a view; see
[Picking headlessly](#picking-headlessly).

Typical uses: documentation figures, thumbnail generation, CI regression images,
export workflows, and integration tests that check rendering without a display.

{: .note }
`OffscreenRenderer` is `@MainActor`. On macOS it can be driven from a plain
`@main` Swift executable. In a test target annotate the test method
`@MainActor` or call from a `Task { @MainActor in … }`.

---

## Quick start

```swift
import OCCTSwiftViewport

// 1. Create the renderer (failable: nil if there is no Metal device, or the
//    resource bundle is not beside the host; see "Installing a headless host").
guard let renderer = await MainActor.run(body: { OffscreenRenderer() }) else {
    fatalError("No Metal device, or no resource bundle")
}

// 2. Geometry.
let body = ViewportBody.box(id: "box", width: 2, height: 3, depth: 1,
                            color: SIMD4<Float>(0.4, 0.6, 0.9, 1), up: .z)

// 3. Frame the camera to fit the geometry.
let aspectRatio: Float = 1024.0 / 768.0
let camera = CameraState.isometric.fit(to: [body], aspectRatio: aspectRatio) ?? CameraState.isometric

// 4. Render.
let options = OffscreenRenderOptions(
    width: 1024,
    height: 768,
    cameraState: camera
)
if let image = renderer.render(bodies: [body], options: options) {
    // use CGImage …
}
```

### Installing a headless host

`OffscreenRenderer()` also returns `nil` when the module's resource bundle,
`OCCTSwiftViewport_OCCTSwiftViewport.bundle`, is not beside the host: the shaders
live in it. A command-line tool run from `.build/release` has it there already. A tool
copied elsewhere, to `~/.local/bin` for example, needs the bundle copied next to the
executable:

```bash
cp -R .build/release/OCCTSwiftViewport_OCCTSwiftViewport.bundle ~/.local/bin/
```

The renderer logs where it looked when the bundle is missing, and the host keeps running.
An app built by Xcode needs no step: the bundle is in the app's `Contents/Resources`. The
lookup is listed under
[The resource bundle](../../reference/Rendering.md#the-resource-bundle).

---

## `OffscreenRenderOptions` — all fields

| Field | Type | Default | Notes |
|---|---|---|---|
| `width` | `Int` | `1024` | Output pixel width |
| `height` | `Int` | `768` | Output pixel height |
| `cameraState` | `CameraState` | `.isometric` | Camera position and projection |
| `displayMode` | `DisplayMode` | `.shaded` | See [Display modes](#display-modes) |
| `lightingConfiguration` | `LightingConfiguration` | `.threePoint` | Key/fill/back + ambient |
| `backgroundColor` | `SIMD4<Float>` | `(0.95, 0.95, 0.95, 1)` | RGBA, sRGB display values (light appearance) |
| `darkModeBackgroundColor` | `SIMD4<Float>?` | `(0.12, 0.12, 0.12, 1)` | Dark-appearance background; `nil` = same as light |
| `appearance` | `RenderAppearance` | `.system` | `.system` (follows the OS, like onscreen), `.light` or `.dark` |
| `showGrid` | `Bool` | `true` | Ground grid on the XY plane |
| `showAxes` | `Bool` | `true` | RGB world-space axes |
| `gridStyle` | `GridStyle` | `.plane` | Line grid with a faint fill, or `.dots` |
| `gridSize` | `Float` | `100` | Side of the square grid around the origin |
| `axisLength` | `Float?` | `nil` | Axis length from the origin; `nil` sizes it to the bodies |
| `axisRadius` | `Float?` | `nil` | Axis cylinder radius; `nil` = 1 % of the axis length |
| `axisStyle` | `AxisStyle` | `.cylinder` | Or `.constantScreenWidth` |
| `msaaSampleCount` | `Int` | `4` | MSAA samples (1, 2, or 4) |
| `gridBaseSpacing` | `Float` | `1.0` | Grid unit in world units (matches `ViewportConfiguration`) |
| `gridSubdivisions` | `Int` | `10` | Adaptive grid spacing factor (matches `ViewportConfiguration`) |
| `explicitOrthoBounds` | `OrthoBounds?` | `nil` | See [Pixel-registered ortho](#pixel-registered-ortho-renders) |
| `pixelPan` | `SIMD2<Float>?` | `nil` | Screen-space nudge (+x right, +y down) |
| `measurements` | `[ViewportMeasurement]` | `[]` | See [Measurement overlays](#measurement-overlays) |
| `pickRadius` | `Int` | `0` | Pick tolerance in pixels; see [Picking headlessly](#picking-headlessly) |
| `pickFollowsDisplayMode` | `Bool` | `true` | `false` writes every kind a body carries in every display mode; see [Picking](../../reference/Picking.md#picking-independent-of-the-display-mode) |
| `pickableKinds` | `Set<PrimitiveKind>` | every kind | The kinds the headless pick writes; one left out is never written, so the kind underneath is picked. See [Picking](../../reference/Picking.md#picking-one-kind) |
| `selectionFilter` | `PickResultFilter?` | `nil` | Filter the headless pick passes hits through |

All fields have defaults so you can construct with only the overrides you need. The scene
defaults are those of a default `ViewportController` (`ViewportController.defaultConfiguration`,
the `.cad` preset), so a default render looks like a default viewport: shaded, grid and axes on,
isometric camera, SSAO and silhouettes on. The table lists the most-used fields; see the
[reference](../../reference/Rendering.md#offscreenrenderoptions) for all of them.

```swift
var options = OffscreenRenderOptions()   // 1024×768, .shaded, .threePoint, grid + axes
options.backgroundColor = SIMD4<Float>(1, 1, 1, 1)   // white background
options.showGrid = false                             // just the model
options.showAxes = false
```

---

## Framing the camera with `CameraState.fit`

`CameraState.fit(to:aspectRatio:padding:)` returns a copy of the receiver with
`pivot`, `distance` (perspective), or `orthographicScale` (orthographic) set to
enclose a `BoundingBox`. The `padding` parameter is a multiplicative margin:
`1.0` is a tight fit, `1.1` (the default) adds 10 % breathing room.

```swift
// Fit to an explicit bounding box.
let bounds = BoundingBox(min: SIMD3(-5, 0, -5), max: SIMD3(5, 10, 5))
let camera = CameraState.isometric.fit(to: bounds, aspectRatio: 4.0 / 3.0, padding: 1.15)
```

The convenience overload that accepts `[ViewportBody]` unions the world-space
bounding boxes of the visible bodies (each body's `transform` applied), leaves out
`.overlay` widgets unless nothing else is visible, and returns `nil` when no body
has geometry:

```swift
if let camera = CameraState.front.fit(to: bodies, aspectRatio: Float(width) / Float(height)) {
    options.cameraState = camera
}
```

Standard presets — `CameraState.isometric`, `.top`, `.front`, `.right` — are
good starting points. Build a completely custom viewpoint with `CameraState.lookAt`:

```swift
let camera = CameraState.lookAt(
    target: SIMD3<Float>(0, 0, 0),
    from:   SIMD3<Float>(10, 8, 12)
)
```

---

## Rendering to `CGImage` and to a PNG file

### `render(bodies:options:) -> CGImage?`

Executes the Metal command buffer synchronously on the calling thread and
returns a `CGImage` backed by a shared-memory blit. Returns `nil` only if
the device is lost or texture allocation fails.

```swift
if let image = renderer.render(bodies: bodies, options: options) {
    // Write with ImageIO, pass to NSImageView / UIImageView, diff in tests …
}
```

### `renderToPNG(bodies:url:options:) throws -> Int`

Calls `render`, encodes the result as PNG via `ImageIO`, writes it to `url`,
and returns the file size in bytes. Throws `OffscreenRenderError`:

| Error | Meaning |
|---|---|
| `.renderFailed` | Metal render returned nil |
| `.fileCreationFailed` | Could not create `CGImageDestination` at the URL |
| `.writeFailed` | `CGImageDestinationFinalize` failed (disk full, permissions, …) |

```swift
let url = URL(fileURLWithPath: "/tmp/part-thumbnail.png")
do {
    let bytes = try renderer.renderToPNG(bodies: bodies, url: url, options: options)
    print("wrote \(bytes) bytes")
} catch OffscreenRenderError.renderFailed {
    // handle …
}
```

`@discardableResult` — the return value can be ignored when only the file
matters.

---

## Display modes

`OffscreenRenderOptions.displayMode` accepts any `DisplayMode` case.

| Case | Surfaces | Edges | Lighting |
|---|---|---|---|
| `.wireframe` | no | yes | — |
| `.shaded` (default) | yes | no | yes |
| `.shadedWithEdges` | yes | yes | yes |
| `.flat` | yes | no | yes (per-triangle face normals) |
| `.unlit` | yes | no | **no** |
| `.xray` | yes (see-through, at most `xrayOpacity`, default 0.2) | yes | yes |
| `.rendered` | yes | no | yes (identical to `.shaded`) |

### `.unlit` — faithful diagnostic colour renders

`.unlit` draws each body at its constant `color` with no lighting, no ambient
hemisphere, no shadows, no Fresnel rim, and no tone mapping. Every body appears
exactly as its `SIMD4<Float>` colour with no shading variation across the surface.

Use it when colours carry semantic meaning — topology colouring, deviation maps,
result visualisations — and lighting-induced brightness variation would obscure
the data.

```swift
let redBody   = ViewportBody.box(id: "red", color: SIMD4<Float>(1, 0, 0, 1), up: .z)
let greenBody = ViewportBody.box(id: "green", color: SIMD4<Float>(0, 1, 0, 1), up: .z)
// place bodies at different positions via body.transform …

let options = OffscreenRenderOptions(
    displayMode: .unlit,
    backgroundColor: SIMD4<Float>(0.12, 0.12, 0.12, 1)
)
```

---

## Lighting and background

`lightingConfiguration` accepts any `LightingConfiguration` value. The built-in
presets cover most documentation needs:

```swift
options.lightingConfiguration = .studio         // soft, balanced
options.lightingConfiguration = .architectural  // high-contrast
options.lightingConfiguration = .flat           // ambient-only, no shadows
options.lightingConfiguration = .threePoint     // default: key + fill + back
```

Lit surfaces are lit in linear space and ACES tone mapped with the
configuration's `exposure` and `whitePoint`, exactly as in the live viewport, so
the same scene and settings produce the same surface colours offscreen and on
screen. The SSAO / silhouette composite darkens that image in linear space and
does not tone map again. Unlit bodies, edges, grid, axes and the background are
not tone mapped.

`backgroundColor` is an sRGB (display) RGBA `SIMD4<Float>`, written to the image as given. Common values:

```swift
options.backgroundColor = SIMD4<Float>(1, 1, 1, 1)       // white
options.backgroundColor = SIMD4<Float>(0, 0, 0, 1)       // black
options.backgroundColor = SIMD4<Float>(0.18, 0.18, 0.18, 1)  // mid-grey
```

Like the onscreen view, a headless render follows the system appearance by default
(`appearance = .system`), so on a Mac in dark mode it uses `darkModeBackgroundColor`. In an app,
`.system` follows `NSApp.effectiveAppearance`, so an app that forces its own appearance renders
its thumbnails in it. Pin an
appearance for anything that must be reproducible, such as tests, CI or reference images:

```swift
options.appearance = .light    // always backgroundColor
options.appearance = .dark     // always darkModeBackgroundColor (default (0.12, 0.12, 0.12, 1))
```

---

## MSAA

`msaaSampleCount` accepts `1`, `2`, or `4` (the default). On Apple Silicon
4× MSAA resolves in the same pass at negligible extra cost. Set to `1` when
doing pixel-exact SSIM comparisons or when writing tests that check raw pixel
values.

```swift
options.msaaSampleCount = 1   // pixel-exact; no multi-sample blur
```

---

## Pixel-registered ortho renders

When the output must align with an external drawing or reference image —
for example SSIM-diffing against a CAD drawing view — set
`explicitOrthoBounds` to pin the world-space region exactly rather than
inferring it from `CameraState.orthographicScale` or the scene AABB:

```swift
let bounds = OrthoBounds(left: -50, right: 50, bottom: -37.5, top: 37.5)
var options = OffscreenRenderOptions(
    width: 2000, height: 1500,
    cameraState: CameraState.top,
    displayMode: .shadedWithEdges
)
options.explicitOrthoBounds = bounds
```

For sub-pixel registration nudges after the projection is set, use `pixelPan`.
Positive x pans the image right; positive y pans it down (screen-space
convention):

```swift
options.pixelPan = SIMD2<Float>(0.5, -1.2)  // nudge half a pixel right, 1.2 up
```

Overlay-layer bodies that either option brings into view are drawn like any other: the
near and far planes are fitted to the overlays inside the view the image actually shows.

`pixelPan` is a lightweight alternative to recomputing `explicitOrthoBounds`
when the calibration offset is already known in pixel space.

---

## Measurement overlays

Populate `options.measurements` with `ViewportMeasurement` values to burn
dimension annotations into the output image. `MeasurementCompositor` composites
them over the Metal render using Core Graphics and Core Text, matching the visual
style of the interactive `MeasurementOverlay` SwiftUI canvas exactly (same line
weights, label font, halo, colours).

The three measurement kinds and their required world-space data:

| Kind | Type | Required properties |
|---|---|---|
| Distance | `DistanceMeasurement` | `start`, `end`, `midpoint`, `distance` |
| Angle | `AngleMeasurement` | `vertex`, `pointA`, `pointB`, `degrees` |
| Radius | `RadiusMeasurement` | `center`, `edgePoint`, `radius` |

World-space anchor points must be resolved before passing to
`OffscreenRenderOptions`. The headless path performs no geometry or topology
lookups.

```swift
let dist = DistanceMeasurement(
    start:    SIMD3<Float>(0, 0, 0),
    end:      SIMD3<Float>(10, 0, 0),
    midpoint: SIMD3<Float>(5, 0, 0),
    distance: 10.0
)
options.measurements = [.distance(dist)]
```

Labels default to auto-formatted values (`"10.00"`, `"45.0°"`, `"R5.00"`).
Override with the `label` property on any measurement type:

```swift
var dist = DistanceMeasurement(…)
dist.label = "100 mm"
```

---

## Picking headlessly

A render has no view to tap, but it can still be asked what is under a pixel. The offscreen pick
runs the live viewport's GPU pick pass, so for the same scene and camera it returns the same
`PickResult` as `ViewportRenderer.performPick`: the body, the primitive index and the kind
(face, edge or vertex). It covers every body kind the live pick does (interleaved and
direct-mesh faces, `.enhanced` and `.maximum` surfaces, edges, arcs, vertices, point clouds,
overlay bodies) and honours `clipPlanes`, `displayMode` (unless `pickFollowsDisplayMode` is `false`), each body's `transform` and `isPickable`.

Use the options you render with, so the pick sees the same camera:

```swift
@MainActor
func hitTest(bodies: [ViewportBody], at pixel: SIMD2<Int>) -> PickResult? {
    guard let renderer = OffscreenRenderer() else { return nil }
    var options = OffscreenRenderOptions(width: 1024, height: 768)
    options.pickRadius = 3        // forgive a click a few pixels off a thin edge
    return renderer.performPick(bodies: bodies, at: pixel, options: options)
}
```

`performPick` renders the pick pass on every call. To pick many pixels of one scene, render it
once into an `OffscreenPickMap` and look pixels up in it:

```swift
let map = renderer.renderPickMap(bodies: bodies, options: options)

let hit = map?.pick(at: SIMD2(512, 384))               // exact pixel, or the pickRadius square
let inside = map?.pickRegion(CGRect(x: 100, y: 100, width: 300, height: 200))  // distinct primitives

// Nearest the point first, each with the pixel it is nearest at, for a fingertip-sized square:
let tap = SIMD2(512, 384)
let square = CGRect(x: tap.x - 22, y: tap.y - 22, width: 2 * 22 + 1, height: 2 * 22 + 1)
let candidates = map?.pickRegion(square, around: tap)
```

`PickResult.bodyID` names the body and `triangleIndex` the face, edge or vertex, exactly as in
the live viewport (index it through `faceIndices`, `edgeIndices` or `vertexIndices`). Set
`options.selectionFilter` to reject hits as `ViewportController.selectionFilter` does; a
`.widget`-layer hit bypasses it. Pixel coordinates are render pixels with the origin at the top
left. `OffscreenRenderOptions(matching: controller, ...)` copies the controller's `pickRadius`,
`pickFollowsDisplayMode`, `pickableKinds` and `selectionFilter`, its grid spacing, size and subdivisions, and its selection and
hover tints and outlines and its background colours, as
they are now: a change made on the live controller is copied, so a snapshot and a pick can share one options value. Details:
[GPU picking](../../reference/Rendering.md#gpu-picking).

---

## How the cookbook figures are made

The figures in `Examples/DocFigures/` are produced with exactly this API —
each figure is a small Swift script that constructs bodies, sets
`OffscreenRenderOptions`, and calls `renderToPNG`. Running the scripts
regenerates all figures deterministically from source geometry, with no manual
screenshot step.

---

## Thread safety

`OffscreenRenderer` is `@MainActor`. It is safe to hold a single instance and
call `render` or `renderToPNG` multiple times; the renderer caches GPU buffers
per `body.id` and only rebuilds them when `body.generation` changes.

Concurrent renders from multiple `OffscreenRenderer` instances are safe — each
instance owns its Metal command queue, buffer cache, and textures independently.
