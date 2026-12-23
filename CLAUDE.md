# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

OCCTSwiftViewport is a reusable Metal-based 3D viewport library for CAD applications, designed as a companion to [OCCTSwift](https://github.com/gsdali/OCCTSwift). The two libraries are fully independent: OCCTSwiftViewport has no knowledge of OCCT or B-Rep topology; OCCTSwift has no knowledge of rendering. The consuming app bridges them.

**Requirements:** iOS 18+ / macOS 15+, Swift 6.0+, Xcode 16+

## Build & Test Commands

```bash
# Build (Swift Package Manager)
swift build

# Run all tests (Swift Testing framework)
swift test

# Run a single test suite
swift test --filter CameraStateTests

# Run a single test
swift test --filter "CameraStateTests/Default initialization"

# Run the whole suite under Metal API validation (CI does; catches a bound buffer smaller than
# the struct the shader declares, which is otherwise silent undefined behaviour)
MTL_DEBUG_LAYER=1 swift test

# Clean build (use if stale PCH errors after renames)
swift package clean && swift build

# Run the demo app via SPM (separate package: run from its directory)
cd Examples/MetalDemo && swift run OCCTSwiftMetalDemo
```

The Xcode project (`OCCTSwiftViewport.xcodeproj`) is generated from `project.yml` via [XcodeGen](https://github.com/yonaskolb/XcodeGen). Its schemes are `OCCTSwiftMetalDemo_iOS` and `OCCTSwiftMetalDemo_macOS`, plus `DirectMeshVerify_iOS` and `DirectMeshVerify_macOS` from the included `Examples/DirectMeshVerify/target.yml`. Regenerate after structural changes with `xcodegen`.

**Note:** the library and its tests depend on no OCCTSwift package (`Package.swift`). Two examples do: `Examples/MetalDemo/Package.swift` and `project.yml` take OCCTSwift and OCCTSwiftInteraction by URL, and `Examples/CookbookRender/Package.swift` takes OCCTSwift and OCCTSwiftTools from sibling checkouts, so a public API change must still compile in both. For OCCT and OCCTSwift signatures, follow `okf/policies/context-first.md`.

## Architecture

### Layer Separation

```
Your App (bridges OCCTSwift geometry → ViewportBody → OCCTSwiftViewport display)
    |                    |
OCCTSwift           OCCTSwiftViewport
(geometry kernel)   (rendering + viewport)
No dependency between them.
```

### Core Rendering Pipeline

```
ViewportController (@MainActor, ObservableObject: central hub)
  ├─ CameraController (@MainActor: orbit/pan/zoom with inertia + animation)
  │   └─ CameraState (immutable value type: rotation, distance, pivot, projection)
  ├─ PivotStrategy (@MainActor: dynamic orbit center based on zoom level)
  └─ ViewportRenderer (@MainActor, MTKViewDelegate: Metal render loop)
      ├─ Shaded pipeline (3-light Cook-Torrance GGX + hemisphere ambient + Fresnel rim)
      ├─ Wireframe pipeline (contrast-adaptive edges, depth-biased)
      ├─ Grid (XY plane, Z-up; `.plane` lines + fill via the axis pipeline, `.dots` instanced)
      ├─ Axes pipeline (RGB unit cylinders scaled per draw + 1 px centre lines; GridAxisGeometry.swift)
      ├─ Shadow map pipeline (ShadowMapManager: directional light depth pass)
      ├─ Environment map (EnvironmentMapManager: image-based lighting)
      └─ Pick ID texture (RG32Uint, own 1x pick pass; R = 32-bit object index, G = 30-bit primitive index + 2 kind bits)
```

`MetalViewportView` is the SwiftUI entry point. It wraps `MTKView` via platform-specific representables and attaches gesture handlers (iOS: drag/pinch/rotation/tap; macOS: mouse with modifier keys + scroll wheel).

**Blend only what is translucent (#297):** every lit surface pipeline (interleaved, direct-mesh, tessellated, mesh-shader, heightfield sheet and skirt) exists with and without blending, and a draw chooses by its alpha (`RendererSharedSetup.surfaceBlending(alpha:)`). The derivatives behind the curvature term and `.flat` normals come from 2 x 2 pixel quads, and at one sample per pixel the GPU takes a quad's derivatives across two triangles that share an edge, unless the draw does not blend and its fragment function can discard, or the function reads a barycentric coordinate. So an opaque surface must not be blended, and `shadedFragmentBody` must keep its `discard_fragment`. A translucent surface at one sample still has the fault (#323). `FrameRepeatTests` catches a blended opaque surface on the interleaved, direct-mesh, heightfield-sheet (with and without empty cells) and live mesh-shader paths, not on the tessellated, skirt or overlay ones, so check those by hand; its `.flat` comparison catches a lost discard. See `docs/reference/Rendering.md#frames-that-repeat`.

### Geometry Input

`ViewportBody` is the geometry-source-agnostic container. Vertex data is interleaved `[px, py, pz, nx, ny, nz, ...]` with stride 6 floats (24 bytes). Edge polylines are `[[SIMD3<Float>]]` for wireframe rendering. A generation counter (`nonisolated(unsafe)` static) enables buffer cache invalidation without diffing. Optional `faceIndices: [Int32]` maps triangles to face IDs for sub-body selection. **Invariant:** any change that affects a body's bounds must change `generation`, or the body must expose a different `boundsKey` (`ViewportBody.boundsKey`, internal). Every cache of bounds (`PivotStrategy`, `ViewportController`'s overlay bounds, the renderers' local-bounds lookup) keys on `boundsKey`, never on `generation` directly; only GPU-buffer caches built from the value-type arrays may key on `generation` alone. A body drawing shared in-place content (`inPlaceContent`, today a heightfield) extends that one definition.

### Heightfield Surfaces

`ViewportBody.heightfield` holds a `Heightfield` (`Types/Heightfield.swift`), a shared, lock-protected handle with CPU mirrors of heights, attributes and ids, a version and a bounded change log of edited rectangles. It is drawn by `Renderer/HeightfieldRenderer.swift` in both renderers: 64 x 64-cell tiles, one instanced draw per level of detail, displaced in the vertex stage by the single `hfDisplace` function in `Shaders.metal` (every pass's vertex function calls it, so depth is identical across passes). A min pyramid (hierarchical `s - 1` window) lives in the mip levels of the height texture. `HeightfieldRenderCache.prepare` runs once per frame in each renderer: it uploads the tiles edited since that renderer last drew (staged through a pooled buffer, blitted at the head of the command buffer), rebuilds the pyramid over them, and plans tiles for the camera and, with shadows on, for the light. The plan goes to the passes as a `HeightfieldDrawSet` of plain values, which is what the shared `encodePickPass` takes too. Swift mirrors `HeightfieldDrawParams`, `HeightfieldTileInstance` and `HeightfieldPyramidParams` must match the Metal structs (`HeightfieldParams`, `HeightfieldTile`, `HeightfieldPyramidParams`); `HeightfieldTypeTests` checks the strides. In `.wireframe` it draws a lattice instead of the surface (`heightfield_lattice_vertex`/`_fragment`: the same tile draws and `hfDisplace`, fragments kept only on lines of constant grid position, spaced by a per-tile power-of-two pitch carried in `HeightfieldTile.lattice`, styled by `EdgeUniforms`), and its pick pass stamps the lattice lines (`HeightfieldDrawSet.drawsLattice(in:)` decides what is drawn, `PickStampRules.stampsHeightfieldLattice` what is picked; with `PickingConfiguration.followsDisplayMode` off the surface is stamped in every mode instead; see "The wireframe lattice" in the reference). In `.shadedWithEdges` (`HeightfieldDrawSet.drawsLatticeOverSurface(in:)`; `plansLattice(in:)` is either) the same `encodeLatticePass` draws the lattice over the shaded surface, depth tested against it, through `HeightfieldPipelines.latticeOverSurface` (`heightfield_lattice_surface_vertex`/`_fragment`: their own entry points sharing `hfDisplace`, `hfLatticeCoverage` and the tile pitch, so the `.wireframe` and lattice-pick shaders are untouched by it). The vertex function pulls each vertex toward the viewer by 3 px (as `edgeBiasedClipPosition` does for a mesh's edges; without it perspective lines lose a quarter of their pixels to depth ties with the surface) and the fragment function uses a mesh edge's contrast colour, depth fade and `edgeIntensity`. That draw adds no pick stamp, since the surface stamp already gives the same cell. A heightfield body has no mesh buffers (the renderers' `ensureBuffers` skips it). A cell with a non-finite height (`Heightfield.emptyHeight`) has no surface (#298): a quad is drawn only when its four cells hold one, and a draw tile with an empty cell among its vertices is drawn as 8 x 8-cell patches, those with an empty cell at level 0 from buffers of their own and the rest at the tile's level, which in and beside such tiles goes no coarser than 3; `HeightfieldPatchLevels` gives every patch and tile the same edge and corner levels, which is what keeps them crack-free; past `HeightfieldLayout.maxHolePatches` patches with both surface and empty cells, every tile with an empty cell is drawn whole at level 0 from one piece instead (`HeightfieldHoles.drawsTiles`) (`HeightfieldHoles`, `Renderer/HeightfieldHoleRenderer.swift`; skirt entry points `heightfield_hole_skirt_*`, shaded fragment `heightfield_hole_fragment`; CPU skirt ray in `Types/Heightfield+EmptyCells.swift`). Such a field stores `+infinity` for its empty cells on the GPU. A field with none takes the hole-free path, whose output must not change, checked by hashing (`HeightfieldHoleFreeHashTests`); a new pass or pipeline for a heightfield must handle both (`HeightfieldDrawSet`'s encoders already do). Design: `docs/reference/Heightfield.md#empty-cells`. An optional `Heightfield.skirt` (`HeightfieldSkirt`, `Types/HeightfieldSkirt.swift`; draws in `Renderer/HeightfieldSkirtRenderer.swift`) adds side walls and a base: a wall's top vertices are `hfDisplace`'s own edge vertices of the planned boundary tiles (`hfSkirtDisplace`), so it reads the same height texture, follows `replace` and meets the sheet at every level, and the skirt has vertex and fragment entry points of its own (`heightfield_skirt_*`) so a field without one compiles, draws and picks identically with or without the skirt code (checked by hashing frames and pick maps across builds, `HeightfieldSkirtDefaultOffHashTests`). The pick part (sheet, wall, base) is in bits 28 and 29 of the primitive (`PickEncoding.heightfieldCellBits`, `HF_PICK_PART_SHIFT`), the CPU ray is the internal `Heightfield.raycastWithSkirt`, and a skirt change bumps `boundsVersion` when the base height does. In the opaque shaded pass and the SSAO depth prepass the skirt's far-facing triangles are left out where `HeightfieldSkirtCulling.farFaceCull` proves them hidden (the skirt draws its base, no section plane, the block wholly beyond the near plane, base below the sheet; #284, #322); a new pass that draws the skirt draws it whole unless it can show the same. Design and decisions: `docs/reference/Heightfield.md#the-skirt`. Tap picks are refined on the CPU with `Heightfield.raycast` in `ViewportController.refinePick`. Design, limits and trade-offs: `docs/reference/Heightfield.md`.

### GPU Picking

Pick IDs are written to an RG32Uint texture by a separate 1x pick pass, which the live renderer encodes only when something picks (#304): each frame keeps a `FramePickPass` of what the pass draws from (bodies stripped by `ViewportBody.withoutGeometryArrays`, GPU buffers, a value of the uniforms), and `currentPickTexture()` encodes it before the first readback of that frame. So anything the pass reads must outlive its frame: a pooled buffer it draws from is held by a `FrameBufferLease` that both command buffers keep, not by `FrameBufferPool.release(_:after:)`, and no buffer it reads is rewritten in place by a later frame's CPU. R is the body's `objectIndex` (32 bits), G is `primitiveID` (30 bits) plus 2 kind bits, packed by `packPickID` in `Shaders.metal` and decoded by `PickEncoding` (`Picking/PickEncoding.swift`). The two must stay in sync. The pass is encoded by `RendererSharedSetup.encodePickPass` (`Renderer/RendererSharedSetup+Pick.swift`), which both `ViewportRenderer` and `OffscreenRenderer.renderPickMap(bodies:options:)` call, so a headless pick returns the same `PickResult` as the live `performPick`; change pick behaviour there, once. What the pass stamps for a display mode is decided in one place, `PickStampRules` (same file): by default faces only when the mode shows surfaces and a mesh body's edges and arcs only when it shows edges (1.3.0), or every kind in every mode with `PickingConfiguration.followsDisplayMode == false` (`OffscreenRenderOptions.pickFollowsDisplayMode` offscreen). The setting changes the pick pass only; arcs the mode hides are sampled for the pick but not drawn (`SampledArcDraw.isDrawn`). `PickingConfiguration.pickableKinds` (`OffscreenRenderOptions.pickableKinds` offscreen; a `Set<PrimitiveKind>`, every kind by default) is a kind mask decided in the same place: a kind is stamped only if it is in the mask and, with `followsDisplayMode` on, the mode shows it, so a kind the app does not want never takes a pixel (a face-only mask returns the face under an edge band, which `ViewportController.selectionFilter` cannot, as it runs after one primitive per pixel is resolved). A face outside the mask is stamped as a blank occluder (`PickEncoding.noObject`: hides what is behind it, picks as a miss) where the mode draws surfaces, `PickLayer.widget` bodies ignore the mask as they bypass `selectionFilter` (`PickStampRules.rules(for:)`), and `bestNeighborhoodPickResult(pickableKinds:)` applies it in the `pickRadius` choice. `selectionFilter` stays the per-result predicate (body ids, layers); the mask covers kinds only. `PickTextureManager` handles texture lifecycle. A region pick reads one rectangle back through `ViewportRenderer.readRegion` and decodes it with `decodeRegionPickResults` (scan order) or `RegionPickHit.nearestFirst` (nearest to a point first, with each primitive's nearest visible pixel, #275); `OffscreenPickMap` calls the same two, so the live and the headless region picks cannot order differently. CPU-side raycasting (`SceneRaycast`) provides broadphase AABB culling then narrowphase Moller-Trumbore triangle intersection. `ProjectionUtility` provides screen-space ↔ world-space coordinate conversion.

### Shaders & Uniform Struct Sync

All Metal shaders are in `Sources/OCCTSwiftViewport/Renderer/Shaders.metal`. The uniform structs (`Uniforms`, `BodyUniforms`) are defined in **both** files and must stay in sync:

- **Swift side:** `Renderer/ViewportRenderer.swift` (search for `struct Uniforms` and `struct BodyUniforms`)
- **Metal side:** `Renderer/Shaders.metal` (search for `struct Uniforms` and `struct BodyUniforms`)

When modifying: maintain identical field order, matching types (`SIMD4<Float>` ↔ `float4`, `UInt32` ↔ `uint`), and 16-byte alignment for SIMD types. `EdgeUniforms` follows the same rule. A Metal struct's size is rounded up to its alignment, but Swift's `MemoryLayout.size` is not, so end the Swift struct with explicit padding until `size == stride` (`UniformBufferSizeTests` checks the scene pipelines' bound structs against the sizes the shaders declare).

**One `Uniforms` value per frame (#336):** `encodeFrame` builds the scene uniforms once, as `frameUniforms`, and `OffscreenRenderer.render` does the same; a pass copies the value and sets what differs (`modelMatrix` per body, `shadowParams.z = 0` for an overlay body), and the frame's pick pass keeps it as `PickPassFrame.uniforms`. Do not build `Uniforms` or read a controller setting inside a per-body loop. A setting that reaches the shaders through `Uniforms` is read where `frameUniforms` is built (and in `OffscreenFrameSetup.uniforms` offscreen). A change to how uniforms are built is checked by comparing `FrameUniformsHashTests`' output before and after (`docs/reference/Rendering.md#the-frames-uniforms-internal`).

### Camera System

Three rotation styles: **arcball** (Ken Shoemake virtual sphere), **turntable** (Z-up locked spherical coords), **first-person** (yaw/pitch). Animation uses SLERP for rotation with ease-out (t³) curves on a timer at `CameraController.preferredFramesPerSecond` (120 by default, capped in Low Power Mode). `PivotStrategy` auto-adjusts the orbit center: scene center when zoomed out, raycast hit point when zoomed in, with smoothstep blending in the transition zone.

## Swift 6 Concurrency Model

- All mutable state holders are `@MainActor`: `ViewportController`, `CameraController`, `ViewportRenderer`, `PivotStrategy`
- All value types and configs are `Sendable`: `CameraState`, `ViewportBody`, `BoundingBox`, `Ray`, `ViewportConfiguration`, `GestureConfiguration`, `LightingConfiguration`
- MetalKit imported with `@preconcurrency` for MTL type conformance
- `ViewportBody` uses `nonisolated(unsafe)` only for its static generation counter
- `@Published` properties fire on main thread: no `.receive(on:)` needed in Combine subscriptions

## Key Conventions

- **Public API re-export:** `Sources/OCCTSwiftViewport/OCCTSwiftViewport.swift` uses underscore-prefixed typealiases (`public typealias _CameraState = CameraState`) to re-export most of the public types (a few, such as `GridStyle` and `HeightfieldSkirt`, have no alias). Consumers import the module and use `_TypeName` directly.
- **Primitives for testing:** `ViewportBody` has factory methods (`.box()`, `.cylinder()`, `.sphere()`) in `Primitives.swift`. Their `up:` parameter defaults to `.y` for source compatibility; pass `.z` for the Z-up viewport world
- **Platform branching:** `#if os(iOS)` / `#elseif os(macOS)` within shared files (not separate files per platform). macOS uses a custom `ScrollCaptureMTKView` subclass for scroll/mouse events.
- **Resources:** never touch `Bundle.module`. Its generated accessor ends in `fatalError` when the resource bundle is missing, which the failable renderer inits cannot catch. `ModuleResourceBundle.locate()` (`Renderer/ModuleResourceBundle.swift`) searches the directories the accessor does and returns `nil`, so a missing bundle reaches `RendererSharedSetup.loadLibrary`'s `nil` path (#276). `BundleLookupTests` runs `Tests/BundleLookupProbe`, a non-product executable, copied away from the bundle to prove it.
- **Tests:** Swift Testing framework (`import Testing`, `@Test`, `@Suite`), not XCTest
- **Configuration presets:** `LightingConfiguration` (`.threePoint`, `.studio`, `.architectural`, `.flat`), `GestureConfiguration` (`.blender`, `.fusion360`, `.default`), `RotationStyle` (`.cadDefault`, `.modelingDefault`)
- **Live settings:** `ViewportController.configuration` is a `let`, so a setting a host changes at run time is a `@Published` property on the controller, seeded from the configuration in `init`, and the renderers read it from the controller, never from `configuration`: `showGrid`, `displayMode`, `pickableKinds`, `pickFollowsDisplayMode`, `pickRadius`, `gridSize`, `gridBaseSpacing`, `gridSubdivisions`, `gridStyle`, `axisLength`, `axisRadius`, `axisStyle`, `edgeLineConfiguration`, `enableSilhouettes`, `silhouetteThickness`, `silhouetteIntensity`, `selectionTint`, `hoverTint`, `selectionOutline`, `hoverOutline`, `backgroundColor` (the view reads it through `controller.resolvedBackgroundColor(isDark:)`), `darkModeBackgroundColor`, `renderingQuality`, `tessellationMaxFactor`, `adaptiveTessellation`, `uniformTessellationFactor`, `lowPowerModeResponse`, `drawsOnlyOnChanges` and the others. `OffscreenRenderOptions(matching:)` and `GridAxisSettings(controller:)` read the same properties (all but `lowPowerModeResponse` and `drawsOnlyOnChanges`, which are for the live view only). A new live setting is seeded in `init`, read from the controller at every place the renderers read the field (once per frame, before the passes, never per body: #336), copied by `matching:`, given a field in `SettingsPictureState` (next item), and tested against a controller created with the value
- **Draw only on change (#303, #305):** the live `draw(in:)` skips a frame when the picture is unchanged and nothing is converging, and the same comparison restarts the TAA history (`PictureState` and `RedrawSignal`, `Renderer/PictureState.swift`). The controller's settings are compared by value at each refresh, never announced, so a write of the current value draws nothing (#337): a new `@Published` controller property that is drawn needs a field of the same name in `SettingsPictureState` and a line in its `init`, an `Equatable` type, and a case in the tests' `ControllerChange` (`DrawOnChangeTests` and `SameValueRedrawTests` fail without them; only the pick results are left out). Any other new input of the picture must be a `BodyPictureState` field, a bump of in-place content's `version` or `boundsVersion`, or a `RedrawSignal.raise()`; one that is none of these leaves a stale picture on screen and raises no error. Off-screen renders ignore the setting
- **A still view is paused (#343):** `StillViewPacer` (`Renderer/StillViewPacer.swift`) pauses the `MTKView` a `MetalViewportView` made once it has drawn nothing for `stillPeriod` (0.5 s), and from then on asks `ViewportRenderer.frameIsDue(in:)`, the question a refresh asks, only when told to: by the controller's `objectWillChange`, by one-shot wakers (`ChangeWakers`, `Types/ChangeWakers.swift`) it sets on the `RedrawSignal` and on each body's in-place content (a `Heightfield` calls `changeWakers?.wakeAll()` after every edit, from any thread), by the view's layout, its SwiftUI update and each evaluation of `MetalViewportView`'s body (`viewMayHaveChanged()`), and by its own timer every `checkInterval` (250 ms) for what announces nothing (a hand-made `Binding`). Being asked draws nothing by itself: the comparison decides, so #337 holds while paused. A frame that is due is drawn at once with `view.draw()` and the view runs again. Rules that follow: a new mutation of a heightfield, or of any `InPlaceBodyContent` with wakers, calls `wakeAll()` after it; a new input of the picture that is not a published property, not behind the signal, not in-place content and not part of the view's layout shows up to 250 ms late on a paused view unless its writer calls `viewMayHaveChanged()`; code that makes the next refresh draw by other means (as an off-screen frame does by clearing `drawnPicture`) calls it too; and a check reads the settings only if `objectWillChange` has fired since they last matched, so a field of `SettingsPictureState` must stay a published property of the controller (`everyPublishedPropertyIsCompared` checks). A host's own `MTKView` is never paused, nor is a view in no window or (iOS, visionOS) in a scene out of the foreground (`StillViewPacer.isOnScreen`), where a paused view runs again without drawing. `StillViewPacerTests` tries every kind of change against a paused view, calling the delegate's `draw(in:)` for a refresh because `draw()` does nothing on a view that is neither paused nor in a window. See `docs/reference/Views.md#a-still-view`
- **Quality and power (#290):** `renderingQuality` and `tessellationMaxFactor` are down-only, because the renderer builds its pipelines for the configuration's values and none later (`surfaceRefinement` in `ViewportRenderer`; `.maximum` holds the tessellation pipelines too). The Low Power Mode response (`LowPowerModeResponse`, on by default, `nil` opts out) is a cap applied while a frame is encoded, never a write to the controller's settings, and only on live frames (those with a `frameBudget`), so a new lever is applied in `encodeFrame` through `powerSaving`; `.default` in `Configuration/LowPowerModeResponse.swift` is the one place its values are set. The power state is injected (`SystemPowerState`, `ViewportController(configuration:powerState:)`), so tests never depend on the machine's own
- **Clip planes:** `ClipPlane` in `Configuration/` for section views
- **Measurements:** `Measurement` type + `MeasurementOverlay` SwiftUI view for dimension display

## Demo App

`Examples/MetalDemo/Sources/OCCTSwiftMetalDemo/` is a gallery-based demo app exercising OCCTSwift features. It is a **standalone SPM package** (`Examples/MetalDemo/Package.swift`, taking Viewport via `path: "../.."`), kept out of the root manifest to avoid a Viewport → Tools → Viewport cycle. It builds only from a checkout directory named `OCCTSwiftViewport`; `Examples/MetalDemo/README.md` says how to do that from a worktree, how to run the headless check (`--test-all-demos --render`), and how to rewrite the gallery at the next OCCTSwift major.

Entry point is `MetalSpikeApp.swift` → `SpikeView.swift`. The gallery is under `Demos/`, one file per area of OCCTSwift's `docs/reference` (`ShapeDemos.swift`, `BRepGraphDemos.swift`, ...), listed in `DemoCatalog.swift` and grouped by `DemoArea`. A demo draws through `DemoScene`, which records an empty or invalid result as a failure. `SelectionManager` handles body/face selection with highlighting. `CADFileLoader` (OCCTSwiftTools) handles STEP/STL/OBJ/BREP file import. New OCCTSwift API gets a demo in the file for its reference page.

## Script Harness

A companion SPM package at `/Users/elb/Projects/OCCTSwiftScripts/` provides a CadQuery/OpenSCAD-like workflow for OCCTSwift. Edit `Sources/Script/main.swift` using the **full OCCTSwift API** (~400+ methods), run `swift run Script`, and geometry appears automatically in the viewport.

The script has access to everything: primitives, sketches (`Wire.polygon`, `.circle`, `.rectangle`), extrude/revolve/sweep/loft, booleans (union/cut/intersect), fillets/chamfers, holes/pockets/bosses, offset/shell, transforms, patterns, curves (2D/3D), surfaces, constraint solvers (`GccAna`), `Document` (XDE assembly + GD&T), file I/O, and analysis.

### How It Works

```
OCCTSwiftScripts/Sources/Script/main.swift  (full OCCTSwift API access)
    │  swift run Script (~1-2s incremental)
    ▼
~/.occtswift-scripts/output/
    ├─ body-0.brep          (wire sketch: wireframe)
    ├─ body-1.brep          (filleted solid)
    ├─ body-2.brep          (bolt assembly)
    ├─ output.step           (combined: for external tools)
    └─ manifest.json         (written LAST: triggers watcher)
    │  kqueue file watcher (200ms debounce)
    ▼
Demo app (ScriptWatcher auto-reloads geometry into viewport)
```

### Usage

```bash
cd /Users/elb/Projects/OCCTSwiftScripts
swift build          # First time ~30s
# Edit Sources/Script/main.swift, then:
swift run Script     # ~1-2s incremental
```

In the demo app (macOS only): sidebar → File & Tools → Script Watcher → toggle on.

### ScriptContext API

```swift
let ctx = ScriptContext()           // also writes output.step on emit
let ctx = ScriptContext(exportSTEP: false)  // BREP only, faster
let C = ScriptContext.Colors.self   // .red .blue .steel .brass etc.

// Solids
try ctx.add(shape, id: "part", color: C.steel, name: "Bracket")

// Wires / sketches (displayed as wireframe edges)
try ctx.add(wire, id: "sketch", color: C.yellow)

// Edges
try ctx.add(edge, id: "axis", color: C.red)

// Compounds (assemblies)
try ctx.addCompound([part1, part2], id: "asm", color: C.gray)

// Emit: writes output.step + manifest.json (call LAST)
try ctx.emit(description: "My parametric design")
```

### Key Files

| File | Purpose |
|------|---------|
| `OCCTSwiftScripts/Sources/Script/main.swift` | User-editable script (full OCCTSwift API) |
| `OCCTSwiftScripts/Sources/ScriptHarness/ScriptContext.swift` | Shape/Wire/Edge accumulator, BREP+STEP writer |
| `OCCTSwiftScripts/Sources/ScriptHarness/Manifest.swift` | `ScriptManifest` / `BodyDescriptor` Codable types |
| `Examples/MetalDemo/Sources/OCCTSwiftMetalDemo/ScriptWatcher.swift` | kqueue file watcher (macOS only) |

### File Format Support

- **Import:** STEP (.step/.stp), STL (.stl), OBJ (.obj), BREP (.brep/.brp)
- **Export:** OBJ, PLY, STEP, BREP
- **Script output:** BREP per body (~1ms each) + combined STEP for external tools
