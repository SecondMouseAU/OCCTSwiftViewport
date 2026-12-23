# OCCTSwiftViewport

[![Swift](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FSecondMouseAU%2FOCCTSwiftViewport%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/SecondMouseAU/OCCTSwiftViewport)
[![Platforms](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FSecondMouseAU%2FOCCTSwiftViewport%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/SecondMouseAU/OCCTSwiftViewport)

A reusable Metal-based 3D viewport library for CAD applications on iOS and macOS. Designed as a rendering companion to [OCCTSwift](https://github.com/SecondMouseAU/OCCTSwift) — the two libraries are fully independent, with your app bridging geometry and display.

Part of the [OCCTSwift ecosystem](https://github.com/SecondMouseAU/OCCTSwift/blob/main/docs/ecosystem.md) — see the ecosystem map for how this package fits with the kernel, bridge, and sibling layers. SemVer-stable from v1.0.0.

```
Your App
  ├── OCCTSwift          (geometry kernel — B-Rep, STEP, booleans, etc.)
  ├── OCCTSwiftViewport  (Metal rendering, camera, picking — no OCCT dependency)
  ├── OCCTSwiftTools     (Shape→ViewportBody bridge, file I/O, export; from OCCTSwiftInteraction)
  └── displays geometry in the viewport
```

## Features

- **Metal renderer** — PBR (Cook-Torrance GGX) shading, 3-light setup, shadow maps, environment mapping
- **Camera system** — Arcball, turntable, and first-person rotation with inertia and animation
- **ViewCube** — Interactive orientation widget with 26 clickable regions
- **GPU picking** — TBDR imageblock-based pick ID buffer for body, face, edge and vertex selection, with an optional pick tolerance radius
- **Direct-mesh path** — render a kernel's triangulation from de-interleaved arrays, skipping the interleave repack
- **Heightfield surfaces**: a grid of millions of cell heights edited in place by rectangle, coloured per cell through a ramp, with exact cell picks and cells that can be left empty (see [the cookbook](docs/guides/cookbook/heightfield-surfaces.md))
- **Display modes** — Wireframe, shaded, shaded-with-edges, with configurable edge width and dash patterns
- **Lighting presets** — `.threePoint`, `.studio`, `.architectural`, `.flat`
- **Gesture presets** — `.default`, `.blender`, `.fusion360`
- **Clip planes** — Section views with configurable cut planes
- **Measurements** — Distance, angle, and radius overlays
- **Grid and axes** — Adaptive instanced dot grid, RGB axis lines
- **Shadow maps** — Directional light depth pass
- **Swift 6 ready** — Full `Sendable` conformance, `@MainActor` isolation
- **Cross-platform** — iOS 18+ and macOS 15+ from shared source

## Requirements

- iOS 18+ / macOS 15+
- Swift 6.0+
- Xcode 16+

## Installation

This package provides one library product, `OCCTSwiftViewport`. The bridge to OCCTSwift, `OCCTSwiftTools`,
is a product of a separate package, [OCCTSwiftInteraction](https://github.com/SecondMouseAU/OCCTSwiftInteraction):

| Product | Package | Dependencies | Purpose |
|---------|---------|-------------|---------|
| `OCCTSwiftViewport` | this one | None | Pure Metal viewport: geometry-agnostic rendering |
| `OCCTSwiftTools` | OCCTSwiftInteraction | OCCTSwift + OCCTSwiftViewport + OCCTSwiftIO | Shape→ViewportBody bridge, CAD file I/O, export |

For the viewport alone:

```swift
// Package.swift
dependencies: [
    .package(url: "https://github.com/SecondMouseAU/OCCTSwiftViewport.git", from: "1.3.8")
],
targets: [
    .target(
        name: "YourApp",
        dependencies: [
            .product(name: "OCCTSwiftViewport", package: "OCCTSwiftViewport")
        ]
    )
]
```

With the OCCTSwift bridge, add OCCTSwift and OCCTSwiftInteraction as well. OCCTSwift downloads the OCCT
xcframework on the first resolve (about 150 MB to download, 600 MB unpacked), and that framework has iOS and macOS slices only:

```swift
// Package.swift
dependencies: [
    .package(url: "https://github.com/SecondMouseAU/OCCTSwiftViewport.git", from: "1.3.8"),
    .package(url: "https://github.com/SecondMouseAU/OCCTSwift.git", from: "4.0.1"),
    .package(url: "https://github.com/SecondMouseAU/OCCTSwiftInteraction.git", from: "3.0.0"),
],
targets: [
    .target(
        name: "YourApp",
        dependencies: [
            .product(name: "OCCTSwiftViewport", package: "OCCTSwiftViewport"),
            .product(name: "OCCTSwift", package: "OCCTSwift"),
            .product(name: "OCCTSwiftTools", package: "OCCTSwiftInteraction"),
        ]
    )
]
```

## Quick Start

```swift
import SwiftUI
import OCCTSwiftViewport

struct ContentView: View {
    @State private var controller = ViewportController()
    @State private var bodies: [ViewportBody] = [
        .box(id: "box", up: .z)  // 1×1×1 grey box; `up: .z` matches the Z-up viewport
    ]

    var body: some View {
        MetalViewportView(controller: controller, bodies: $bodies)
    }
}
```

The controller is held with `@State`, not `@StateObject`, so the camera moving does not re-evaluate
this view; a subview that shows a controller value observes it with `@ObservedObject`. See
[Holding the controller](docs/reference/Views.md#holding-the-controller).

## Using with OCCTSwift

### OCCTSwiftTools (recommended)

`OCCTSwiftTools` (from OCCTSwiftInteraction, see [Installation](#installation)) provides ready-made converters
for OCCTSwift geometry types. It re-exports OCCTSwiftIO, which is where the file formats, `ExportManager` and
`ScriptManifest` come from:

```swift
import OCCTSwift
import OCCTSwiftTools

// Load a CAD file (STEP, STL, OBJ, BREP)
let result = try await CADFileLoader.load(from: stepFileURL, format: .step)
// result.bodies: [ViewportBody], result.shapes: [Shape], result.metadata: [String: CADBodyMetadata]

// Convert a Shape directly
let shape = Shape.box(width: 10, height: 5, depth: 3)!
let (body, metadata) = CADFileLoader.shapeToBodyAndMetadata(shape, id: "box", color: SIMD4(0.7, 0.7, 0.75, 1))

// Convert wires, curves, surfaces
let wireBody = WireConverter.wireToBody(wire, id: "sketch", color: SIMD4(1, 1, 0, 1))
let curveBody = CurveConverter.curve3DToBody(helix, id: "helix", color: SIMD4(0, 0.8, 1, 1))
let curve2DBody = CurveConverter.curve2DToBody(circle, id: "circle", color: SIMD4(1, 0, 0, 1))
let gridBodies = SurfaceConverter.surfaceToGridBodies(surface, idPrefix: "surf",
    uColor: SIMD4(0.8, 0.3, 0.3, 1), vColor: SIMD4(0.3, 0.3, 0.8, 1))

// Utility: position markers, offset bodies
let marker = BodyUtilities.makeMarkerSphere(at: SIMD3(5, 0, 0), radius: 0.3, id: "pt", color: .one)
let shifted = BodyUtilities.offsetBody(body!, dx: 10)

// Export shapes
try await ExportManager.export(shapes: [shape], format: .step, to: outputURL)
```

### OCCTSwiftTools API Reference

| Type | Purpose |
|------|---------|
| `CADFileLoader` | Shape→ViewportBody conversion, STEP/STL/OBJ/BREP loading, manifest loading |
| `CADBodyMetadata` | Face/edge/vertex indices for sub-body selection |
| `CADLoadResult` | Aggregated load result (bodies + metadata + shapes + GD&T) |
| `CADFileFormat` | `.step`, `.stl`, `.obj`, `.brep` |
| `ExportManager` | Shape export to OBJ/PLY/STEP/BREP |
| `ExportFormat` | `.obj`, `.ply`, `.step`, `.brep` |
| `WireConverter` | Wire→edge-only ViewportBody |
| `CurveConverter` | Curve2D/Curve3D→sampled edge ViewportBody |
| `SurfaceConverter` | Surface→UV isoparametric grid bodies |
| `BodyUtilities` | `makeMarkerSphere()`, `offsetBody()` |
| `ScriptManifest` | JSON manifest types for script harness integration |

### Manual Bridging (viewport only, no OCCTSwift dependency)

If you only need `OCCTSwiftViewport` without the OCCTSwift dependency, construct `ViewportBody` directly:

```swift
import OCCTSwiftViewport

let body = ViewportBody(
    id: "my-part",
    vertexData: vertexData,   // Interleaved [px, py, pz, nx, ny, nz, ...]
    indices: indices,          // Triangle indices
    edges: edges,              // Wireframe polylines [[SIMD3<Float>]]
    color: SIMD4<Float>(0.7, 0.7, 0.75, 1.0)
)
```

## Camera Control

```swift
// Rotation styles
controller.cameraController.rotationStyle = .turntable  // Z-up locked (CAD default)
controller.cameraController.rotationStyle = .arcball    // Free rotation

// Standard views
controller.goToStandardView(.top)
controller.goToStandardView(.front)
controller.goToStandardView(.isometricFrontRight)

// Focus on geometry
if let fitted = controller.cameraState.fit(to: bodies, aspectRatio: aspect) {  // Fit all bodies in view
    controller.animateTo(fitted)
}
controller.focusOn(point: SIMD3<Float>(0, 0, 0), distance: 10)

// Reset
controller.reset()
```

## Gesture Configuration

```swift
// Use a preset
let config = ViewportConfiguration(
    gestureConfiguration: .blender  // or .fusion360, .default
)

// Or customize
let config = ViewportConfiguration(
    gestureConfiguration: GestureConfiguration(
        singleFingerDrag: .orbit,
        twoFingerDrag: .pan,
        pinchGesture: .zoom,
        enableInertia: true,
        dampingFactor: 0.1
    )
)

let controller = ViewportController(configuration: config)
```

## Display Modes and Lighting

```swift
// Display modes
controller.displayMode = .shaded
controller.displayMode = .wireframe
controller.displayMode = .shadedWithEdges

// Lighting presets
let config = ViewportConfiguration(
    lightingConfiguration: .threePoint  // Key, fill, and back lights
)
// Also: .studio, .architectural, .flat
```

## Performance & Scaling

Large, many-body scenes (thousands of `ViewportBody` objects, hundreds of
thousands of triangles) can stutter on mobile. The cost has two main sources —
**per-frame whole-scene passes** and **per-body CPU overhead** — and there are
two levers for each:

```swift
// 1. Use the performance preset: disables the expensive per-frame passes
//    (directional shadow map, SSAO, MSAA, silhouettes).
let controller = ViewportController(configuration: .performance)

// or toggle the individual levers on any configuration:
//   lightingConfiguration.shadowsEnabled = false
//   lightingConfiguration.enableSSAO     = false
//   msaaSampleCount = 1
//   enableSilhouettes = false
```

**Drawing only on changes.** A live view draws a frame only when something has
changed (the camera, a setting, a body, a heightfield, the view itself) or a
picture is still converging, so a still viewport runs no command buffers. For a
change the library cannot see, call `controller.setNeedsRedraw()`; to draw at
every refresh, set `drawsOnlyOnChanges = false`. See
[Drawing only on changes](docs/reference/Views.md#drawing-only-on-changes).

**Low Power Mode.** While the device is in Low Power Mode the live view holds
itself back by default (30 frames per second, no tessellation or mesh shaders,
no shadows or SSAO), without changing your settings. Change what it holds back,
or opt out, with [`lowPowerModeResponse`](docs/reference/Configuration.md#lowpowermoderesponse-1):
`config.lowPowerModeResponse = nil`.

**Batch many small static bodies.** Per-body overhead (buffer-cache lookups,
uniform updates, encoder state changes) scales with body *count*, independent of
triangle count — thousands of tiny bodies are far more expensive than a handful
of large ones with the same total geometry. If your source produces one body per
component (e.g. per mesh connected-component), **merge components that share a
material into a single `ViewportBody`** before handing them to the viewport. You
can keep sub-component picking by maintaining a triangle→component map and using
`ViewportBody.faceIndices`. GPU picks carry a 30-bit primitive index, so
`PickResult.triangleIndex` is exact on a merged body of any size; see
[Picking limits](docs/reference/Picking.md#limits).

**Rules of thumb**
- Aim for **low hundreds of bodies**, not thousands. Merging ~thousands of
  bodies down to dozens is typically the single biggest win.
- For dense scenes on iPhone/iPad, start from `.performance`.
- Triangle count matters less than body count for CPU cost; the GPU handles
  a few hundred thousand triangles comfortably once the per-body overhead is
  contained.

> Renderer-side scaling work (frustum culling, reduced per-body overhead) is
> tracked in [issue #42](https://github.com/SecondMouseAU/OCCTSwiftViewport/issues/42).

### Direct-mesh bodies (cutting load time)

The above levers address *frame* cost. **Load** cost has its own lever:
`ViewportBody.directMesh(...)` takes **de-interleaved** position and normal
arrays and uploads them as two GPU buffers, instead of one interleaved stride-6
buffer:

```swift
let body = ViewportBody.directMesh(
    id: "bracket",
    positions: mesh.vertexData,   // [Float] — flat [px, py, pz, …]
    normals: mesh.normalData,     // [Float] — flat [nx, ny, nz, …], parallel
    indices: mesh.indices,
    color: SIMD4<Float>(0.72, 0.74, 0.76, 1.0)
)
```

The standard path walks every vertex to repack position+normal before upload — an
extra pass and an extra in-memory copy. A CAD kernel's triangulation already
stores those arrays flat and contiguous, so that repack is pure overhead. Skipping
it is a **load-time and peak-memory win that scales with mesh size** (it matters on
a 700k-triangle part, not on a box). It also skips `NormalSmoothing`, which is
correct for OCCT-sourced geometry — those normals are already analytically accurate.

It is **opt-in**: interleaved bodies are unchanged, and both kinds coexist in one
scene. All passes support direct bodies (shaded, transparent, shadows, SSAO,
silhouettes, overlay, GPU pick) in both renderers. Two caveats: `autoSmoothNormals`
and adaptive tessellation do **not** apply to direct bodies (their normals are used
verbatim), and a direct body carries no separate B-Rep corner-vertex / per-segment
edge pick indices. See the
[Loading Geometry cookbook](docs/guides/cookbook/loading-geometry.md#direct-mesh-bodies-skip-the-interleave).

## Smooth Round Geometry

Round surfaces (cylinder / cone silhouettes, fillets) can look faceted if the
mesh you supply is coarsely tessellated. The renderer has **screen-space-adaptive
PN-triangle (Phong) tessellation** that smooths curved silhouettes on the GPU,
refining by projected size each frame — so a cylinder stays round at any zoom
without you guessing a tessellation density. It's off in the default `.standard`
quality; turn it on with the CAD-quality preset (or the quality knobs directly):

```swift
// Smooth curved surfaces, adaptive to zoom:
let controller = ViewportController(configuration: .cadHighQuality)

// or set the knobs on any configuration:
//   renderingQuality     = .enhanced     // enables GPU PN-triangle tessellation
//   adaptiveTessellation = true          // refine by projected size (vs uniform; see uniformTessellationFactor)
//   tessellationMaxFactor = 48           // upper bound on subdivision (2...64, even)
```

**What controls smoothness**
- **Surfaces:** `renderingQuality = .enhanced` (or `.maximum`, which does the
  same subdivision in mesh shaders on Apple9 GPUs) enables adaptive
  Phong tessellation. Requires an Apple3+ GPU (falls back gracefully). Smooth
  silhouettes need reasonable per-vertex normals — OCCT meshes provide these. For
  flat / per-face-normalled meshes (e.g. STL), set `autoSmoothNormals = true`
  (on by default in `.cadHighQuality`) and the renderer applies crease-aware
  smoothing when building each body, so hard edges stay sharp (tune via
  `normalSmoothingCreaseAngle`). You can also pre-smooth yourself with
  `NormalSmoothing.smoothNormals(vertexData:indices:creaseAngle:)`.
- **Feature edges:** edges are drawn as polylines, so a circular edge is only as
  smooth as its sampling. Sample BREP edges finely (e.g. 64+ points per circle)
  until analytic arc edges land — see [issue #48](https://github.com/SecondMouseAU/OCCTSwiftViewport/issues/48).
- **Tradeoff:** tessellation adds GPU work — prefer `.performance` for very large
  many-body scenes (see Performance & Scaling above).

## GPU Picking and Selection

```swift
// A tap publishes the GPU pick result
if let hit = controller.pickResult {
    print("Hit body: \(hit.bodyID), \(hit.kind), primitive: \(hit.triangleIndex)")
}

// CPU-side raycasting for more control (ndc: -1...1, y up)
let ray = Ray.fromCamera(ndc: ndc, cameraState: controller.cameraState, aspectRatio: aspect)
if let hit = SceneRaycast.cast(ray: ray, bodies: bodies) {
    print("Hit \(hit.bodyID) at \(hit.point)")
}
```

## Clip Planes

```swift
// Add a section cut
let clip = ClipPlane(
    normal: SIMD3<Float>(0, 1, 0),  // Cut along Y axis
    distance: 0.0
)
controller.clipPlanes = [clip]
```

## Measurements

```swift
// Distance between two points
let measurement = DistanceMeasurement(
    start: SIMD3<Float>(0, 0, 0),
    end: SIMD3<Float>(10, 0, 0)
)
controller.measurements = [.distance(measurement)]

// Overlay renders leader lines and labels automatically
MeasurementOverlay(controller: controller)
```

## ViewCube

```swift
// The ViewCube is built into MetalViewportView
// Click faces → orthographic views (Top, Front, Right, etc.)
// Click corners → isometric views
// Click edges → intermediate views

// Or use ViewCubeView standalone
ViewCubeView(controller: controller)
    .frame(width: 100, height: 100)
```

## Script Harness (CadQuery/OpenSCAD-style workflow)

A companion package [OCCTSwiftScripts](https://github.com/SecondMouseAU/OCCTSwiftScripts) provides a scripting workflow: edit Swift code, run it, and see geometry live in the viewport.

```
main.swift (full OCCTSwift API)
    │  swift run Script (~1-2s)
    ▼
iCloud Drive / OCCTSwiftScripts / output /
    ├─ body-0.brep
    ├─ body-1.brep
    ├─ manifest.json  ← triggers viewport reload
    └─ output.step    ← for external tools
    │
    ▼  iCloud sync (Mac ↔ iPhone)
    │
Demo app (ScriptWatcher auto-loads new geometry)
```

### Setup

```bash
git clone https://github.com/SecondMouseAU/OCCTSwiftScripts.git
cd OCCTSwiftScripts
swift build          # First build ~30s (pulls OCCTSwift)
```

### Write a script

```swift
// Sources/Script/main.swift
import OCCTSwift
import ScriptHarness

let ctx = ScriptContext(metadata: ManifestMetadata(
    name: "Bracket Assembly",
    revision: "3",
    source: "Customer drawing D-1234"
))
let C = ScriptContext.Colors.self

// Build geometry using the full OCCTSwift API
let base = Shape.box(width: 50, height: 10, depth: 30)!
let hole = Shape.cylinder(radius: 5, height: 12)!
    .translated(by: SIMD3(20, -1, 15))
let bracket = base.subtracting(hole)!
    .filleted(radius: 1.5)!

try ctx.add(bracket, id: "bracket", color: C.steel, name: "Main bracket")
try ctx.emit(description: "Bracket with mounting hole")
```

```bash
swift run Script     # Output appears in viewport automatically
```

### View on iPhone

1. Scripts write to iCloud Drive (`~/Library/Mobile Documents/com~apple~CloudDocs/OCCTSwiftScripts/output/`)
2. iCloud syncs BREP + manifest to iPhone
3. Demo app → Settings → Script Watcher → toggle on
4. Gallery view shows available scripts with metadata

### Promoting Scripts to Libraries

Once geometry code is validated in a script, extract it into a shared library that both scripts and apps import:

```swift
// Sources/BracketLib/Bracket.swift
public struct BracketResult { ... }
public enum Bracket {
    public static func build(holeRadius: Double = 5) -> BracketResult { ... }
}

// Sources/Script/main.swift — now a thin wrapper
let result = Bracket.build(holeRadius: 6)
try ctx.add(result.shape, id: "bracket", color: C.steel)
try ctx.emit(description: result.metadata.name)

// YourApp/ContentView.swift — same build() function
let result = Bracket.build(holeRadius: 6)
let body = convertToViewportBody(result.shape)
```

See [docs/SCRIPT_WORKFLOW.md](https://github.com/SecondMouseAU/OCCTSwiftScripts/blob/main/docs/SCRIPT_WORKFLOW.md) for the full workflow guide including HLR 2D views, dimension annotations, and library extraction patterns.

## Architecture

```
MetalViewportView (SwiftUI entry point)
  └─ MTKView via UIViewRepresentable / NSViewRepresentable
      └─ gesture handlers (iOS: drag/pinch/rotation/tap, macOS: mouse/scroll)

ViewportController (@MainActor, ObservableObject — central hub)
  ├─ CameraController (orbit/pan/zoom with inertia + SLERP animation)
  │   └─ CameraState (immutable value — rotation, distance, pivot, projection)
  ├─ PivotStrategy (dynamic orbit center based on zoom level)
  └─ ViewportRenderer (MTKViewDelegate — Metal render loop)
      ├─ Shaded pipeline   (3-light Cook-Torrance GGX + hemisphere ambient + Fresnel rim)
      ├─ Wireframe pipeline (contrast-adaptive edges, depth-biased)
      ├─ Grid pipeline     (adaptive instanced dots)
      ├─ Axes pipeline     (RGB colored lines)
      ├─ Shadow map        (ShadowMapManager — directional light depth pass)
      ├─ Environment map   (EnvironmentMapManager — image-based lighting)
      └─ Pick ID texture   (RG32Uint, rendered in its own 1x pick pass)
```

### Key Types

| Type | Role |
|------|------|
| `MetalViewportView` | SwiftUI view wrapping MTKView |
| `ViewportController` | Central observable state hub |
| `ViewportBody` | Geometry container (vertices + edges + color) |
| `CameraState` | Immutable camera orientation value |
| `CameraController` | Input handling + animation |
| `ViewportConfiguration` | Gesture + lighting + display settings |
| `GestureConfiguration` | Input mapping presets |
| `LightingConfiguration` | Light position/color presets |
| `ClipPlane` | Section cut plane |
| `SceneRaycast` | CPU-side ray intersection |
| `ProjectionUtility` | Screen ↔ world coordinate conversion |
| `PickResult` | GPU pick hit info |
| `ViewCubeView` | Orientation widget |

### Geometry Input

`ViewportBody` is geometry-source agnostic. It doesn't know about OCCT, BREP, or any CAD kernel:

```swift
ViewportBody(
    id: String,                    // Unique identifier
    vertexData: [Float],           // Interleaved [px,py,pz, nx,ny,nz, ...]
    indices: [UInt32],             // Triangle indices
    edges: [[SIMD3<Float>]],      // Wireframe polylines
    color: SIMD4<Float>,          // RGBA color
    faceIndices: [Int32]? = nil   // Optional: maps triangles → face IDs
)
```

### Swift 6 Concurrency

- All mutable state holders are `@MainActor`: `ViewportController`, `CameraController`, `ViewportRenderer`
- All value types are `Sendable`: `CameraState`, `ViewportBody`, `BoundingBox`, `Ray`, configurations
- No `DispatchQueue` usage — clean actor isolation throughout

## Demo App

`OCCTSwiftMetalDemo` is a gallery of OCCTSwift in the viewport, one file per area of
OCCTSwift's API reference. The sidebar groups are:

| Group | Covers |
|---------|----------|
| Shape | Primitives, builders, features, healing, measurement, recognition, hidden lines, mass properties |
| Wire, Edge and Face | Profiles, helices, adjacency, face curvature |
| Curves | 2D and 3D construction, analysis, analytic types, constraint solvers |
| Surfaces | Analytic and spline surfaces, fills, plates, analysis |
| Mesh and exchange | Meshing, STEP, IGES, STL, OBJ, BREP, DXF, PDF, SVG |
| Document | Assembly, persistence, notes, OCAF attributes, naming history, math and builders |
| BRepGraph | Topology queries, editing, assemblies, attributes |
| Drawing and annotation | Views, dimensions, GD&T, sheets |
| Modelling | Construction geometry, feature recognition and reconstruction, sheet metal, threads |
| Display and the rest | Colour, materials, camera, picking, geometry solvers, kernel diagnostics, direct mesh |

The demo also loads CAD files and watches the script harness. How to run it headlessly and how to
rewrite it at the next OCCTSwift major are in
[Examples/MetalDemo/README.md](Examples/MetalDemo/README.md).

### Running the Demo

```bash
# macOS (the demo is its own SwiftPM package)
cd Examples/MetalDemo && swift run OCCTSwiftMetalDemo

# iOS (requires the Xcode project generated from project.yml, see Build)
xcodegen                    # Generate from project.yml
open OCCTSwiftViewport.xcodeproj
# Select OCCTSwiftMetalDemo_iOS scheme → Run
```

### File Import

The demo app imports STEP, STL, OBJ, and BREP files. On macOS, drag and drop or use the file picker. On iOS, use the Files integration.

## Testing

228 tests across 40 suites using Swift Testing framework:

```bash
swift test                                    # Run all tests
swift test --filter CameraStateTests          # Single suite
swift test --filter "CameraStateTests/Default initialization"  # Single test
```

Test suites cover camera state and control, bounding boxes, clip planes, ray casting, projection, pivot strategy, picking and pick filters, viewport body primitives, and headless renders of the live renderer.

## Build

```bash
swift build                           # Debug build
swift package clean && swift build    # Clean build (stale PCH fix)
xcodegen                             # Regenerate Xcode project from project.yml
xcodegen --spec project-verify.yml   # DirectMeshVerify rig only (no OCCTSwift needed)
swift build --package-path Samples/CADInterface   # Compile the CAD interface sample
```

The library itself (`Package.swift`) has no OCCTSwift dependency. The Xcode demo project does: `project.yml` takes OCCTSwift (`from: 4.0.1`) and OCCTSwiftInteraction (`from: 3.2.2`, which ships the OCCTSwiftTools product) from their published URLs, the same pins as `Examples/MetalDemo/Package.swift`, so no sibling checkout is needed. The first resolve downloads the OCCT xcframework (about 150 MB to download, 600 MB unpacked).

`project-verify.yml` generates the OCCT-free `DirectMeshVerify` rig on its own, with no OCCT download at all.

The example packages under `Examples/` take the viewport as `.package(name: "OCCTSwiftViewport", path: "../..")`, so `DocFigures` and `DirectMeshLiveDemo` build from any checkout directory name. `MetalDemo` and `CookbookRender` also pull in OCCTSwiftTools, which depends on the viewport itself (`MetalDemo` takes it as a product of OCCTSwiftInteraction by URL; `CookbookRender` still takes sibling `OCCTSwift` and `OCCTSwiftTools` checkouts); the local copy only replaces Tools' copy when the checkout directory is named `OCCTSwiftViewport`, so build those two from a checkout with that name, not from a worktree or a renamed clone ([Examples/MetalDemo/README.md](Examples/MetalDemo/README.md) shows how to build the demo from one).

## Changelog

See [docs/CHANGELOG.md](docs/CHANGELOG.md) for release notes.

## License

LGPL-2.1-only with Open CASCADE Technology Exception 1.0. See [LICENSE](LICENSE) and [OCCT_LGPL_EXCEPTION.md](OCCT_LGPL_EXCEPTION.md).
