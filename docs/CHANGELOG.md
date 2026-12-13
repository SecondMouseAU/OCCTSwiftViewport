# Changelog

All notable changes to OCCTSwiftViewport are documented in this file.

## [Unreleased]

## [1.3.8] - 2026-12-13

A frame nobody picks in does less GPU work, and depth of field no longer depends on other effects. No
public API changes, and nothing is source-incompatible.

### Changed
- **The pick pass is drawn only when something picks** (#304). A live frame nobody picks in no longer
  encodes it. A pick answers for the frame last drawn, as before, and later picks of that frame read the
  same texture. The first pick of a frame now also waits for the pass, which it encodes on the main thread.
  On an M4 MacBook Air with 1000 boxes that added 0.3 ms there and 0.8 ms to the answer. On the same Mac a
  frame's GPU time fell by 2 to 7%, which for two of the three scenes measured is at the edge of what the
  measurement can see. `OffscreenRenderer` picks are unchanged.

### Fixed
- **Depth of field works with SSAO and silhouettes off** (#295). With both off, `enableDepthOfField` did
  nothing. **Behaviour change:** such a viewport now draws blurred, and pays for the depth prepass and the
  composite pass to do it. The default Low Power Mode response now keeps depth of field for a host with
  silhouettes off. `.wireframe`, `.unlit` and off-screen renders still have none.

### Not verified
- Neither change was run on an iPhone or iPad, or checked by eye on a screen. Depth of field rests on the
  tests; the pick pass on the tests and on off-screen runs on a Mac.

### Docs and benchmark
- `docs/reference/Power.md` gains figures for a Mac (M4 MacBook Air, off screen, library 1.3.7). The Mac on
  screen and in Low Power Mode is still not measured (#300).
- `Examples/PowerBench`'s `paced` mode keeps at most three frames on the GPU, and command buffers that end
  in a GPU error are counted apart. No library change.

## [1.3.7] - 2026-12-12

Draws less. A still view now draws nothing, Low Power Mode holds the live view back, and rendering
quality and tessellation change on a live controller. **Two defaults change; read "Changed"
before upgrading.** Nothing is source-incompatible.

### Changed (read before upgrading)
- **The live view draws only when something changes** (#303), on by default. A still viewport takes no
  drawable and encodes no frames; a camera move, a published controller property, a body changed behind
  the view's binding, a heightfield edit, a new size or a new appearance draws again, and TAA and
  progressive accumulation run to the end. `ViewportConfiguration.drawsOnlyOnChanges` and
  `ViewportController.drawsOnlyOnChanges` turn it off, and `ViewportController.setNeedsRedraw()` asks for
  a frame. A host that calls `draw()` on its own `MTKView` gets the same behaviour, and **one that adds
  its own passes to the drawable after `draw(in:)` must turn it off**. Off-screen renders are unchanged.
- **The live view holds itself back in Low Power Mode** (#290), on by default: at most 30 frames per
  second, `.standard` quality (no tessellation or mesh shaders), and no shadows or ambient occlusion,
  without changing any setting, so leaving Low Power Mode draws as before. MSAA and silhouettes are kept,
  and off-screen renders are not affected. A host with depth of field on and silhouettes off loses depth of
  field too, since the pass that draws it runs only for ambient occlusion or silhouettes (#295). Opt out with `lowPowerModeResponse = nil` on the configuration
  or the controller, or pass your own `LowPowerModeResponse`.
- A still view with TAA holds the picture it converged to instead of blending the last jitter sample into
  it. TAA is off by default.
- `ViewportRenderer.effectiveRenderingQuality` follows the live quality, the Low Power Mode response and
  `debugDisableTessellation`; it used to be fixed at creation.

### Added
- **Rendering quality and tessellation change on a live controller** (#290). `ViewportController`
  publishes `renderingQuality`, `tessellationMaxFactor`, `adaptiveTessellation` and
  `uniformTessellationFactor`. Quality and the maximum factor are down-only: they can go below the values
  the controller was created with and come back, with no pipeline build.
- `LowPowerModeResponse`, and on `ViewportController` `lowPowerModeResponse`, `isLowPowerModeEnabled`,
  `activeLowPowerModeResponse` and `effectivePreferredFramesPerSecond` (#290).
- `drawsOnlyOnChanges` (configuration and controller) and `ViewportController.setNeedsRedraw()` (#303).

### Fixed
- TAA and progressive accumulation start again after any change of the picture (#305). In 1.3.6 only a
  camera move, an animation, an edited heightfield or a resize restarted them, so any other change under
  a still camera was blended into the old picture, for hundreds of frames with progressive accumulation.

### Not verified
- Drawing only on changes was checked by hand on an iPhone 15 Pro with a static scene, and not against the
  display link of a Mac, an iPad or a Vision Pro. Body, setting and heightfield changes on an idle view,
  and TAA, rest on the tests.
- The Low Power Mode response was never observed on a device in Low Power Mode: the tests inject the power
  state. No energy was measured for either change.

### Docs and demo
- `docs/reference/Power.md` (new) records what a live viewport costs on a battery and what each setting
  that draws less saves, measured on an iPhone 15 Pro and an iPad Pro (M2) with 1.3.6 (#300). The
  benchmark app is `Examples/PowerBench`.
- The README and the getting-started guide install `OCCTSwiftTools` from OCCTSwiftInteraction, not from
  this package, and give the OCCT xcframework's real download size.
- `Examples/MetalDemo` moves to OCCTSwift 4.0.1 and OCCTSwiftInteraction 3.0.0, and `project.yml` takes
  the same pins by URL (#268). No library change.

## [1.3.6] - 2026-12-07

Makes a heightfield's skirt about a tenth as costly, and lets the edge line style, the silhouettes, the
selection and hover theme, the background colours, the grid style and the axes change on a live
controller. One output change to read about: a frame that shows a skirt from outside can differ from
1.3.5's by a pixel or two at the block's silhouette. Nothing is source-incompatible.

### Changed (read before upgrading)
- **A heightfield's skirt costs about a tenth of what it did** (#284). The far-facing walls and the base
  are no longer drawn in the opaque shaded pass or the SSAO/silhouette depth prepass where nothing can
  show through them, which is whenever the camera is outside the block, no section plane is active and
  the base is below the sheet. On a 2000 x 2000 field at the default settings the skirt added about
  0.5 ms of GPU on an M4 and now adds about 0.05 ms. A section plane, a camera inside or close to the
  block, a translucent block (`opacity < 1`, `.xray`) and the overlay layer draw everything as before,
  and the shadow, pick and selection-mask passes are unchanged. **Seen from outside, a frame can differ
  from 1.3.5's in a pixel or two at the block's silhouette:** of 90 compared frames, 74 are byte-identical
  (every section-plane, camera-inside, translucent, overlay and x-ray frame, and both pick maps) and the
  other 16 differ in 1 or 2 pixels each, 20 pixels in all. A field with no skirt draws, picks and compiles
  as before (frames and pick maps of 38 scenes are byte-identical). Measured on an M4 Mac only; not
  verified on an iPad, an iPhone or any other GPU, and no GPU capture was taken.

### Added
- **The edge line style changes on a live controller** (#286). `ViewportController` publishes
  `edgeLineConfiguration` (width, dash pattern and `useQuadExpansion`), starting from
  `ViewportConfiguration.edgeLineConfiguration`. A line-width or dashed-line control sets
  `controller.edgeLineConfiguration = EdgeLineConfiguration(width: 2, dashPattern: .dashed)` instead of
  recreating the controller, which would lose the camera, the selection and the hover state. It styles a
  body's edges (edge-only and overlay-layer bodies too), analytic arcs and the heightfield lattice, in
  the live renderer and in `OffscreenRenderOptions(matching:)`, and the pick footprint that follows the
  drawn width follows it. The change reaches the next frame drawn, and the pick footprint from the first
  pick after that frame. `configuration` keeps the creation-time value.
- **The silhouette settings change on a live controller** (#288). `ViewportController` publishes
  `enableSilhouettes`, `silhouetteThickness` and `silhouetteIntensity`, each starting from the matching
  `ViewportConfiguration` field, and both renderers read them each frame, so an "outline the model"
  toggle is `controller.enableSilhouettes.toggle()`. `OffscreenRenderOptions(matching:)` copies the live
  values. The MetalDemo silhouette toggle drives the live setting (the demo was not built for this
  release).
- **The selection and hover theme and the background colours change on a live controller** (#287).
  `ViewportController` publishes `selectionTint`, `hoverTint`, `selectionOutline`, `hoverOutline`,
  `backgroundColor` and `darkModeBackgroundColor`, each starting from the matching `ViewportConfiguration`
  field. A host with a theme switch or a user-chosen selection colour assigns them, for example
  `controller.selectionTint = SelectionTintStyle(color: accent, strength: 0.2)`. `MetalViewportView`
  follows a background change in both the light and the dark appearance through the new
  `ViewportController.resolvedBackgroundColor(isDark:)`, with no redraw forced by hand. A tint or outline
  change shows from the next frame drawn; a background change shows at SwiftUI's next update of the view.
  `OffscreenRenderOptions(matching:)` copies the live values and still resolves the dark colour by its
  `appearance`.
- **The grid style and the axes change on a live controller** (#285). `ViewportController` publishes
  `gridStyle`, `axisLength`, `axisRadius` and `axisStyle`, as `gridSize`, `gridBaseSpacing` and
  `gridSubdivisions` already did. An app that lets the user switch the grid between `.plane` and `.dots`,
  or sizes the axes to the model it just opened, sets `controller.gridStyle = .dots` or
  `controller.axisLength = 250`. `axisLength` and `axisRadius` are optional: `nil` is automatic
  (scene-sized length, 1 % radius), and writing `nil` goes back to it. Changing `axisStyle` changes what an
  automatic `axisRadius` is. `OffscreenRenderOptions(matching:)` copies the live values, and in
  orthographic the controller keeps its eye in front of the axes it now draws.

  For all four, `configuration` is unchanged and keeps the creation-time values, and a controller that
  never changes these settings draws and picks as in 1.3.5: frames and pick maps were compared against the
  previous commit for each, byte for byte. The one exception is the orthographic `.dots` grid, which could
  not be compared that way because its frames were reported to vary from run to run on `main` as well
  (#297, not yet confirmed). Not verified on a device, on iOS or visionOS, or against a running
  `MTKView`'s presented pixels.

### Note
- **Depth of field needs SSAO or silhouettes** (#295, not changed in this release). Depth of field is
  applied in the same composite pass as SSAO and the silhouettes, which the live renderer runs only while
  one of them is on (and not in `.wireframe` or `.unlit`). With both off, `enableDepthOfField` changes
  nothing. This was already so for a controller created with both off; the live silhouette setting makes
  it easier to reach, since `enableSilhouettes` can now be switched off under a running depth of field.
  The behaviour is pinned by a test and documented.

### Docs
- `docs/reference/Views.md` and `Configuration.md` cover each live setting and which `ViewportController`
  property drives it; `docs/reference/Heightfield.md` gains "Culling the far faces" with the conditions,
  the measurements and what was not measured. The cookbook's getting-started, offscreen, picking and
  heightfield pages follow.

## [1.3.5] - 2026-12-06

Fixes a host that died when the module's resource bundle was not beside its executable, lets the pick
and grid settings change on a live controller, adds a nearest-first region pick for touch, and adds an
optional skirt that makes a heightfield read as a solid block. One behaviour change to read about:
a host built with SwiftPM's `native` build system and copied away from its build directory no longer
finds the resource bundle by the build path. Nothing is source-incompatible.

### Changed (read before upgrading)
- **A `native`-built host copied away on the machine that built it no longer finds the resource bundle
  through a baked build path** (#276). SwiftPM's `native` build system puts the absolute path of its
  build directory into the generated `Bundle.module` accessor and tries it last. The module no longer
  reads `Bundle.module`, so it does not try that path: such a host gets `nil` from the renderer inits
  (with a log line naming the places searched) until `OCCTSwiftViewport_OCCTSwiftViewport.bundle` is
  installed beside its executable. An Xcode-built app already carries the bundle in `Contents/Resources`,
  and a `swiftbuild` host never had the baked path.

### Added
- **The pick and grid settings change on a live controller** (#274, #267). `ViewportController` publishes
  `pickableKinds`, `pickFollowsDisplayMode` and `pickRadius` (clamped to `0...32`), and `gridSize`,
  `gridBaseSpacing` and `gridSubdivisions`, each starting from the matching `ViewportConfiguration`
  field. An app whose pick kind is chosen at run time sets `controller.pickableKinds = [.edge]` instead
  of recreating the controller; a host that learns a scene's unit sets `controller.gridBaseSpacing = 25.4`
  (inches) after opening it. `OffscreenRenderOptions(matching:)` copies the live values. `configuration`
  keeps the creation-time values, and `PickingConfiguration.isEnabled` stays fixed with the controller.
  A change to `pickableKinds` or `pickFollowsDisplayMode` reaches the pick from the next frame drawn (the
  pick texture is rewritten every frame); `pickRadius` applies at the next pick. A controller that never
  changes them draws and picks as in 1.3.4.
- **`performRegionPick(pixelRect:around:completion:)` returns a region's primitives nearest a point
  first** (#275). Each result is a `RegionPickHit` carrying the `PickResult`, the pixel where the
  primitive is visible and nearest to the point, and its distance (`distanceSquared`, `distance`). A tap
  on a phone passes a fingertip-sized square and the tap's pixel, which replaces reading the exact pixel
  and then growing squares: one readback took 0.37 ms against 1.31 ms for four on a Mac (release build,
  102 primitives in a 133 x 133 square). Distance is Euclidean in pixels, and ties go to the pixel nearer
  the top, then the left. The primitives are those `performRegionPick(pixelRect:completion:)` returns,
  which is unchanged; the order is finer than the four-readback procedure's, and the reference page says
  where they differ. The same on `ViewportRenderer.performRegionPick(rect:around:completion:)`,
  `OffscreenPickMap.pickRegion(_:around:)` and `OffscreenRenderer.performRegionPick(bodies:rect:around:options:)`,
  which return what the live call does for the same scene. A region pick taken after the next drawn
  frame follows a live change of `pickableKinds`.
- **`HeightfieldSkirt`: optional side walls and a base for a `Heightfield`** (#277). `Heightfield(skirt:)`
  or `heightfield.skirt = HeightfieldSkirt(baseHeight:drawsBase:color:)` draws a wall from each edge
  cell's height down to `baseHeight` and, unless `drawsBase` is `false`, a base, so the field reads as the
  top of a solid block. The walls read the sheet's height texture: an edit with `replace(region:...)` moves
  them with the next frame (`generation` unchanged), and at a coarser level of detail a wall's top is the
  sheet's own edge, so there is no gap. The skirt is shaded with the body's material (or its own `color`),
  casts shadows, is clipped by section planes, is drawn translucent in `.xray` and with `opacity < 1`,
  is outlined when selected and is picked, in both renderers. It is not drawn in `.wireframe`, and the
  lattice stays on the sheet. `PickResult.heightfield` gains `part` (`HeightfieldPart`: `.top`, `.wall`,
  `.base`); a wall or base pick is a `.face` pick, with `cell` the edge cell beside a wall and the cell
  above the base. The dynamic pivot hits the walls and base, as do `refinePick` and tap-to-measure when
  the tap landed on one; a ray hits them from either side. `localBounds` reaches the base. A field with no skirt draws, picks and compiles as in 1.3.4
  (frames and pick maps of 38 scenes are byte-identical). It costs about 0.5 ms of GPU on an M4 for a
  2000 x 2000 field at the default settings (about 18%, a quarter of it the walls and the rest the base);
  **not measured on an iPad or an iPhone**.

### Fixed
- **`OffscreenRenderer()` and `ViewportRenderer.init(controller:bodies:)` no longer end the host process
  when the module's resource bundle is missing** (#276). Both are `init?`, but SwiftPM's generated
  `Bundle.module` accessor ends in `fatalError`, so the `nil` path was unreachable and a host copied away
  from its build directory (a command-line tool installed to `~/.local/bin`) died on its first renderer.
  The bundle is now looked up without the accessor, in the directories it searches and in the
  directory that holds the module's own bundle (where the `native` build system puts it beside a test
  bundle); a miss logs where it looked and returns `nil`, as for a missing Metal device. A host still
  needs the bundle installed beside its executable to get a renderer. `BundleLookupProbe`, a non-product
  executable target, lets the tests run a host copied away from the bundle; the published products are
  unchanged. Not verified on iOS, visionOS, a device or a framework layout.

### Docs
- `docs/reference/Picking.md` covers the live settings, "Picking a region" and nearest-first picking;
  `docs/reference/Heightfield.md` covers the skirt, its cost and its picks; `docs/reference/Rendering.md`
  gains "The resource bundle" and `docs/reference/Views.md` and `Configuration.md` the live settings.
  The picking, heightfield, offscreen and getting-started cookbook pages follow, including a worked
  `TouchPicker` for the fingertip case.

## [1.3.4] - 2026-12-06

Adds a kind mask for the GPU pick (`PickingConfiguration.pickableKinds`), draws a heightfield's lattice
over its shaded surface in `.shadedWithEdges`, and fixes two heightfield bugs: a tap-to-measure that was
dropped, and lattice lines that were half as wide on a tile border. One behaviour change to read about: a
heightfield in `.shadedWithEdges` now draws lines. Nothing is source-incompatible.

### Changed (read before upgrading)
- **A heightfield in `.shadedWithEdges` draws its lattice over the shaded surface** (#263, part of #139).
  In 1.3.3 it drew plain shaded, as in `.shaded`. It now draws the same lattice as `.wireframe`, over the
  surface and depth tested against it, so a line behind a ridge is hidden, as a mesh's edges are behind
  its faces. The lines take the contrast colour a mesh's edges get in that mode, the width and dash of
  `edgeLineConfiguration`, and the spacing of `heightfieldLatticePixels`. The surface is picked as
  before (a tap on a line gives the surface pick). There is no setting to turn it off: use `.shaded` for
  the surface alone. It costs about a quarter of a shaded frame on an M4 (2000 x 2000 cells, release
  build); **not measured on an iPad or an iPhone**. Every other display mode draws as in 1.3.3.

### Added
- **`PickingConfiguration.pickableKinds`** and **`OffscreenRenderOptions.pickableKinds`** (default every
  kind; `OffscreenPickMap.pickableKinds` reports the set a headless pick used) (#260). A kind outside the
  set is never written by the pick pass and never wins the `pickRadius` neighbourhood choice, so with
  only `.face` in the set a click on an edge's pick band or a vertex's square returns the face under it.
  `ViewportController.selectionFilter` cannot do that: it runs after the pick has resolved one primitive
  per pixel, so a rejected kind still takes its pixels and turns the click into a miss. A kind is written
  when it is in the set and, with `followsDisplayMode` on, the display mode shows it. A face left out of
  the set still hides the edges and vertices behind it where the mode draws surfaces, but it picks as a
  miss. `PickLayer.widget` bodies ignore the set, as they ignore `selectionFilter`. An empty set picks
  nothing outside the widget layer. The default is byte-identical to 1.3.3. `PickingConfiguration.init`
  and `OffscreenRenderOptions.init` gain a defaulted `pickableKinds:` parameter, and `PrimitiveKind` is
  now `CaseIterable`. The set is fixed when the controller is created (#274).

### Fixed
- **Tap-to-measure on a heightfield body** (#261). `handleMeasurementPick` took its point from
  `worldHitPoint`, which reads triangle corners through `indices`; a heightfield body has none, so the
  tap was dropped without a message. The tap's ray is now walked over the field's full-resolution heights
  through the body's `transform`, the step `refinePick` already did. A tap whose ray misses the field adds
  no point.
- **A heightfield's `.wireframe` lattice line on a tile border is as wide as any other** (#262). Where
  neighbouring tiles differ in pitch and the coarser pitch is 128 cells or more, the line on their shared
  border was drawn by the finer tile alone and was half as wide (1.7 to 2.1 px for a configured 4 px in the
  measurements); both tiles now draw it (about 4.0 px). The lines picked are the lines drawn. Frames in which no
  such border occurs are unchanged. The line along the field's own edge (cell 0) is still half as wide,
  because only one tile draws it and the surface ends there.

### Docs
- `docs/reference/Picking.md` gains "Picking one kind"; `docs/reference/Heightfield.md` covers the lattice
  over the shaded surface, its cost, and "Lines on a tile border" (which replaces the far-zoom limit);
  the cookbook pages for display modes, heightfield surfaces and measurements follow.

## [1.3.3] - 2026-11-25

Adds a lattice for a heightfield in `.wireframe`, an opt-out that makes the GPU pick independent of the
display mode, and `ViewportController.sceneBounds(of:)`, and fixes tap-to-measure on direct-mesh bodies
built with the initializer. One behaviour change to read about: a heightfield in `.wireframe` is no
longer a no-op. Nothing is source-incompatible.

### Changed (read before upgrading)
- **A heightfield in `.wireframe` is drawn as a lattice, and its lattice lines are picked** (#254).
  In 1.3.2 it drew nothing and picked nothing, so a terrain scene switched to `.wireframe` went blank.
  Every other display mode draws a heightfield exactly as in 1.3.2.

### Added
- **`.wireframe` draws a heightfield as a lattice** (#254, part of #139). Lines of constant grid position
  are drawn on the displaced surface, in the body's colour with the width and dash of
  `edgeLineConfiguration`, see-through like a mesh's edges, and nothing of the surface itself; section
  planes, `transform` and tile culling apply as for the shaded surface. Each tile's lines are the
  smallest power-of-two number of cells apart that spans `heightfieldLatticePixels` on screen, never
  finer than the tile's mesh cell. The lines are picked (the cell under the pixel,
  `PickResult.heightfield` set, `refinePick` unchanged) and the gaps are not. **Verified on an M4 Mac
  only**; a line is drawn half as wide on a tile border when the field is seen from very far (#262).
- **`ViewportConfiguration.heightfieldLatticePixels`** and
  **`OffscreenRenderOptions.heightfieldLatticePixels`** (default 16, range `1...256` as
  `Heightfield.latticePixelsRange`; `Heightfield.defaultLatticePixels`): how far apart the lattice lines
  are on screen. No effect in other display modes.
- **`PickingConfiguration.followsDisplayMode`** (default `true`) and
  **`OffscreenRenderOptions.pickFollowsDisplayMode`** (default `true`, copied by `init(matching:)`)
  (#250). Since 1.3.0 the GPU pick follows the display mode: faces are stamped only when the mode shows
  surfaces, and a mesh body's edges and arcs only when it shows edges, so `.shaded` and `.wireframe`
  each disable a pick kind. With `followsDisplayMode = false` every kind a body carries is stamped in
  every display mode (what the pick did before 1.3.0), depth tested against the others as in
  `.shadedWithEdges`: `.wireframe` picks faces, `.shaded` picks edges. A heightfield's surface is
  stamped in every mode (its lattice is not stamped separately), and an overlay body's edges and arcs
  are too. The setting changes only the pick, not what is drawn; the default is unchanged.
  `ViewportController.selectionFilter` narrows to one kind, but it runs after the pick resolves a
  primitive per pixel, so a rejected kind still occupies its pixels (#260). `PickingConfiguration.init`
  gains a defaulted `followsDisplayMode:` parameter.
- **`ViewportController.sceneBounds(of:)`: the scene's world bounds from the viewport's own cache**
  (#252). Returns the union of the bounds of the visible geometry-layer bodies (hidden and overlay
  bodies left out, `nil` when none has geometry), each moved by its current `transform`. A body is
  scanned only when its bounds change, so a transform change rescans nothing and the call is cheap on
  every camera move; it shares the cache the dynamic pivot, orthographic eye placement and double-tap
  focus use, so an app needs none of its own. A call with a selection leaves the rest of the scene
  cached.

### Fixed
- **Tap-to-measure on direct-mesh bodies built with the initializer** (#247, #136 M14).
  `ViewportBody.worldHitPoint(ray:triangleIndex:)` read a direct-mesh body's triangles from `vertices`
  (the vertex-pick array) instead of `meshPositions`, so a body built with
  `ViewportBody(id:vertexData: [], indices:..., meshPositions:meshNormals:)` returned `nil` for a
  measurement tap, or a wrong point when `vertices` held unrelated points, and `handleMeasurementPick`
  dropped the tap. It now reads the same positions the renderer draws and `SceneRaycast` reads, with the
  body's `transform` applied as before. Bodies from `ViewportBody.directMesh(...)` were not affected.
- The dynamic pivot's bounds cache never dropped the entry of a body that had no bounds, so such entries
  stayed until `invalidateCache()`.

### Docs
- The heightfield cost tables now cover an iPad Pro (M2) and an iPhone 15 Pro (`docs/reference/Heightfield.md`,
  "Cost on an iPad" and "Cost on an iPhone"), with a warning in the cookbook. On the iPhone the default
  (4 px, MSAA 4) measured about 4 ms early in a run and 6 to 13 ms once the phone had warmed; on the iPad
  it measured about 20 ms, a figure that is much slower than the iPhone's for no reason found, and the iPad
  is being re-measured (#139). The 4 px default is unchanged on every platform.
- The gestures cookbook no longer assigns to the immutable `ViewportController.configuration` (#249).
- The lattice's design, cost and limits are in `docs/reference/Heightfield.md` ("The wireframe lattice"),
  and the picking page documents the `followsDisplayMode` opt-out and its limits.

## [1.3.2] - 2026-11-10

Adds a dynamic heightfield surface (`Heightfield`), a headless GPU pick pass for `OffscreenRenderer`, and
fixes a blank view when `enableTAA` is on without the SSAO/silhouette composite. One behaviour change to
read about: `uniformTessellationFactor = .loadAdaptive` no longer reacts to a GPU that was idle-clocked
before a frame. Nothing is source-incompatible.

### Changed (read before upgrading)
- **`uniformTessellationFactor = .loadAdaptive` (with `adaptiveTessellation = false`) lowers the factor
  only when the GPU is saturated** (#241). A frame the GPU was busy for less than 95% of the time since
  the previous frame ended (the first frame after a pause, a debug build, on-demand drawing, a
  display-paced or clock-stretched frame) can raise the factor but no longer lowers it. Frames run back
  to back at or over the budget lower it exactly as before, so a genuinely overloaded GPU still drops
  the factor. Debug builds therefore keep the maximum factor instead of settling lower than release. The
  default `adaptiveTessellation = true` never read GPU time and is unchanged.

### Added
- **`Heightfield`: a dynamic heightfield surface** (#139). A grid of cell heights with a per-cell
  attribute (coloured through a 256-entry ramp) and an optional per-cell id, attached with
  `ViewportBody.heightfield` and edited in place with `replace(region:heights:attributes:ids:)`. Only the
  64 x 64-cell tiles an edit touched are uploaded, so replacing a 130 x 120 region 200 times per frame
  is cheap. It is drawn as instanced tiles at per-tile levels of detail with crack-free seams, in the
  shaded, translucent, shadow, depth, selection-outline, overlay and pick passes of both
  `ViewportRenderer` and `OffscreenRenderer`. Both initialisers throw `HeightfieldError` for a field that
  cannot be drawn (`Heightfield.maximumDimension` is 16,321 cells per side); `.float16` heights halve the
  height upload. `.wireframe` draws nothing for a heightfield.
  **Only verified on an M4 Mac**: measurements on an iPhone or iPad are still to be done (#139), and the
  coarse levels use a conservative minimum so a step edge can sit up to 1.5 mesh cells from its true
  position (see `docs/reference/Heightfield.md`).
- **Picking a heightfield.** `PickResult.heightfield` (cell, height, attribute, id),
  `ViewportController.refinePick(_:ndc:bodies:)` (makes a click's cell exact at every level of detail;
  `MetalViewportView` applies it to every tap) and `Heightfield.raycast(origin:direction:maxDistance:)`,
  an exact grid march that `SceneRaycast` uses, so the dynamic pivot and focus-on-point work on a
  heightfield. `Heightfield.recomputeHeightRange()` resets the running height range after edits that
  lower the surface.
- **`ViewportConfiguration.heightfieldMeshCellPixels`** and
  **`OffscreenRenderOptions.heightfieldMeshCellPixels`**: the target size in pixels of a heightfield mesh
  cell (default 4, range `1...32`; 2 px costs about nine times as much GPU time as 4 px).
- **A headless GPU pick pass for `OffscreenRenderer`** (#236). `renderPickMap(bodies:options:)`,
  `performPick(bodies:at:options:)` and `performRegionPick(bodies:rect:options:)` return the same
  `PickResult` as the live `performPick` / `performRegionPick` for the same scene and camera (faces on
  every path, edges, arcs, vertices, point clouds, overlay bodies; clip planes, display mode and body
  transforms applied). `OffscreenPickMap` is the pick texture of one render, with `pick(at:)` and
  `pickRegion(_:)`; `OffscreenRenderOptions` gains `pickRadius` and `selectionFilter`.

### Fixed
- **A blank view with `enableTAA` on and no SSAO/silhouette composite** (#244). With SSAO and silhouettes
  both off, or in `.unlit` / `.wireframe`, nothing copied the TAA output to the drawable: a live view
  showed nothing and a headless readback returned uninitialised memory. The output is now copied to the
  final target (one extra fullscreen pass, only in that case). The default `enableSilhouettes: true`
  had hidden it.
- **`TessellationLoadGovernor` dropping the uniform tessellation factor to its minimum because the GPU
  was idle-clocked before a frame** (#241, see Changed).
- **A stale cached bounding box** when a body changes in place without its `generation` changing (#237).
  Caches of per-body bounds now key on an internal `ViewportBody.boundsKey`, and `generation` documents
  the invariant.

### Docs and tooling
- GPU frame time, and so `.loadAdaptive`, is not comparable between debug and release builds: a frame
  that follows an idle GPU is 1.6-2.5x slower (an M4 measurement) and a debug build's slow CPU-side
  encoding makes every frame such a frame. Use `.fixed(_:)` to compare quality across builds and measure
  GPU time in release (#238).
- New reference page `docs/reference/Heightfield.md` and cookbook page
  `docs/guides/cookbook/heightfield-surfaces.md`; updates to the Rendering, Picking, Configuration and
  ViewportBody pages.
- `ViewportRenderer` and `OffscreenRenderer` now encode the GPU pick pass through one shared function;
  no behaviour change for the live viewport.

## [1.3.1] - 2026-11-09

Fixes a v1.3.0 regression (the renderers were `nil` in plain SwiftPM builds) and ships the follow-ups that
were waiting on the colour-pipeline release: per-vertex and per-segment colours, an SSAO blur,
configurable selection tints and ambient colours, a pick target without the old body and primitive
limits, and PN subdivision on the mesh-shader path. Nothing is source-incompatible (the old pick API is
deprecated, not removed), but a few defaults change visibly: **read "Changed" before upgrading.**

### Changed (read before upgrading)
- **SSAO is blurred by default** (#188). The occlusion is computed in its own pass and smoothed with a
  depth-aware 4x4 blur (it never crosses silhouettes) before it is composited, which removes the fine
  period-4 texture the old ordered dither left on large flat faces. The result is slightly softer.
  `LightingConfiguration.ssaoBlur = false` restores the 1.3.0 output.
- **With an environment map loaded, the hemisphere ambient is multiplied by `1 - environmentIntensity`**
  (#168), so it no longer stacks on the map's own diffuse light. A default scene with an HDR is no longer
  washed out. `LightingConfiguration.environmentReplacesAmbient = false` restores the old look.
- **`renderingQuality = .maximum` (mesh shaders, Apple9 GPUs) now subdivides with PN triangles** (#175),
  from the same per-frame factors as `.enhanced`, so those surfaces are as round as hardware-tessellated
  ones instead of faceted. `tessellationMaxFactor`, `adaptiveTessellation` and `uniformTessellationFactor`
  now act on meshlets; the mesh stage caps an edge at 16 segments (`.enhanced` still allows 64). On a
  low-poly mesh it costs more than the old flat `.maximum` (a 280-triangle sphere went from 2.1 to 4.8 ms
  per frame on an M4) and less than `.enhanced`. Only verified on an M4.
- **The GPU pick target is RG32Uint instead of R32Uint** (#160). The pick texture and each pick readback
  are 8 bytes per pixel, twice what they were (16.6 MB at 1920x1080). `PickResult.maxPickableBodies` is
  now 4,294,967,295 (was 65,536) and `maxPrimitivesPerKind` 1,073,741,824 (was 16,384).
- **Orthographic clip planes follow the scene's depth, not the eye** (#217).
  `CameraState.clipPlanes(sceneBounds:)` may return a negative `near` for an orthographic camera, so the
  edge depth fade, SSAO and silhouettes no longer change with where the orthographic eye sits, and their
  thresholds are relative to the height of the view instead of the eye's distance.
- A highlight over a mesh-shader surface is drawn with a small depth bias toward the viewer (#213).

### Added
- **Per-vertex colours for mesh bodies** (#142). `VertexColorMode` (`.ignored` default, `.multiply`,
  `.replace`) and `ViewportBody.vertexColorMode`: `ViewportBody.vertexColors` (one per mesh vertex) is
  interpolated across each triangle on the interleaved, direct-mesh, PN-tessellated and mesh-shader paths,
  in the opaque, translucent, x-ray, `.unlit` and overlay passes, live and offscreen. Empty or
  mismatched-count colours fall back to `color`; RGB only (opacity still comes from `color.w`). The default
  `.ignored` leaves every existing render unchanged. `ViewportBody.directMesh(...)` takes `vertexColors:`,
  `vertexColorMode:` and `vertexColorSpace:`.
- **`AuthoredColorSpace`** (`.sRGB` default, `.linear`), with `ViewportBody.vertexColorSpace` and
  `ViewportBody.edgeColorSpace`: the colour space per-element colours are authored in. `.sRGB` draws them
  as given; `.linear` treats them as linear light (lit surfaces use them as linear albedo, unlit surfaces,
  edges and points encode them for display, and interpolation happens in linear light). Changing a space
  does not bump `generation`.
- **Per-segment edge colours and a visible range** (#140). `ViewportBody.edgeColors` (RGBA per flattened
  edge segment), `edgeDrawRange` (`Range<Int>?`, draws and picks only those segments, so a playhead can
  reveal a path every frame without uploading anything) and `edgeSegmentCount`. Honoured by the
  quad-expanded and native edge paths, overlay edges and `OffscreenRenderer`; picks report absolute
  segment indices.
- **`LightingConfiguration.ssaoBlur`** (default `true`, see Changed) and
  **`LightingConfiguration.environmentReplacesAmbient`** (default `true`, see Changed).
- **Configurable selection and hover tint** (#174). `SelectionTintStyle`, `ViewportConfiguration.selectionTint`
  and `.hoverTint`, and the matching `OffscreenRenderOptions` properties: colour and strength of the
  surface wash on selected and hovered bodies, `.off` for outline-only selection.
- **Configurable ambient tints and procedural environment colours** (#189).
  `LightingConfiguration.ambientTintNegativeX`, `.ambientTintPositiveX`, `.ambientTintNegativeY`,
  `.ambientTintPositiveY` and `.proceduralEnvironmentGroundColor`, `.proceduralEnvironmentHorizonColor`,
  `.proceduralEnvironmentSkyColor` (sRGB; defaults unchanged).
- `PickResult.pickValue` (`UInt64`), `PickResult.init?(pickValue:indexMap:layerMap:)` and
  `PickResult.noHit`: the exact RG32Uint pick texel and its decoder.
- `_VertexColorMode` and `_AuthoredColorSpace` re-exports.

### Fixed
- **`ViewportRenderer()` and `OffscreenRenderer()` returned `nil` in plain SwiftPM builds** (regression in
  v1.3.0, from #212). The shared `RendererSharedSetup.loadLibrary` only tried the build-time
  `default.metallib`, but SwiftPM's native build system (`swift build`, `swift run` and `swift test` with
  an Xcode 26 toolchain, and hosted CI) copies `Shaders.metal` instead of compiling it, so initialisation
  failed with "no default library was found". The run-time compile of the copied source that both
  renderers had before #212 is restored. Xcode builds were never affected. This is also why the `tests`
  workflow was red on `main` from #212 onward while the suite passed on developer Macs.
- A render pipeline or the shader library failing to build is now logged (pipeline label, vertex and
  fragment function, device and Metal error) instead of silently surfacing as a `nil` renderer.
- **Picks on large scenes are exact** (#160). Taps, `performPick`, neighborhood picks and region picks on
  bodies with more than 16,384 triangles, edge segments, arcs or points, and scenes with more than 65,536
  visible bodies, report the exact primitive and body. Edge, vertex and region picks were previously left
  ambiguous and bodies past 65,535 could not be picked.
- **The HDR skybox is no longer skewed** (#228). Its view rays were normalised at the three corners of the
  full-screen triangle before interpolation (about 4 degrees at the centre of a square frame and 20 at
  2:1) and unprojected through an ill-conditioned inverse, which put tilted views 1 to 2 degrees off. Each
  panorama feature now appears where its world direction projects, at any aspect ratio and orientation.
- **The mesh-shader shadow pass bound the wrong uniforms** (#229). It bound the 128-byte `ShadowUniforms`
  where `meshlet_object` declares the 656-byte `Uniforms`, which aborted under `MTL_DEBUG_LAYER=1` and read
  past the bound range otherwise. It has its own `meshlet_shadow_object` now.
- **Quad-edge draws bound 344 bytes of `EdgeUniforms` where the shaders declare 352** (#231): variable-width
  and dashed edges, per-segment colours and edge picking aborted under Metal API validation and read past
  the bound range otherwise. The struct is padded to 352 bytes on both sides.
- **Native edges win over steep faces on small drawables**, drawn and picked (#193): the depth bias is 3 px
  of the render target, not a fixed fraction of NDC height.
- **Normals use the inverse transpose of the model matrix** (#213), so bodies with non-uniform scale or
  shear are lit correctly on the shaded, direct-mesh, tessellated and mesh-shader paths.
- `OffscreenRenderer` fits the orthographic clip planes for an `explicitOrthoBounds` projection on a
  perspective camera (#217).
- Documented and tested that equirect panoramas are not mirrored: the centre column faces world +X and
  u grows toward -Y (#168).

### Deprecated
- `PickResult.rawValue`, `PickResult.init(rawValue:...)`, `PickResult.sentinel`,
  `PickResult.isPrimitiveIndexAmbiguous` and `ViewportBody.resolveWrappedTriangleIndex(_:ray:)`. They keep
  compiling; `rawValue` is now a lossy 16/14/2 packing and `isPrimitiveIndexAmbiguous` is always `false`.
  Use `pickValue`. Removing them later would be a breaking change.

### Docs and tooling
- Examples that used nonexistent API (`controller.bodies`, `controller.pick(at:)`, `focusOnBounds()`,
  `viewProjectionMatrix`, `setCameraState`, `ViewportConfiguration.default`, `DistanceMeasurement(from:to:)`,
  `Camera`) now use the real API, and the stale "decodes orthographic depth as perspective depth" sentences
  are gone (#227). `docs/metal-architecture.md` carries a banner saying it is a historical RealityKit-era
  document (#232).
- CI runs the whole suite a second time with `MTL_DEBUG_LAYER=1`, which turns a bound buffer smaller than
  the struct its shader declares into a test failure (#229, #231).

## [1.3.0] - 2026-11-08

The medium and low findings from the hard-coded values audit (issue #136), the linear colour pipeline
(H6), a Z-up pass over the whole library, a camera and gesture feel pass, and an orthographic pass.
**Several defaults change; read "Changed" before upgrading.** This is a minor bump because a few
properties became optional (source-incompatible for code that reads them) and several behaviours changed.

### Changed (read before upgrading)
- **Linear colour pipeline with tone mapping on every frame** (#136, H6). Lit surfaces decode their sRGB
  inputs, are lit and ACES tone mapped (`exposure` / `whitePoint`) in linear space, and are encoded to
  sRGB once. This now applies in every live configuration, including `.performance` and SSAO/silhouettes
  off, and in `OffscreenRenderer`. Before, tone mapping ran only in the SSAO/silhouette composite, after
  the image had clipped. Highlights and `emissiveStrength > 1` compress instead of clipping, `exposure`
  always applies, display-mode switches no longer change brightness, and offscreen surface colours match
  the live viewport. Unlit bodies, edges, grid, axes, background and overlays keep their authored colours.
  Every shaded image looks different; re-baseline screenshot tests. All authored colours
  (`ViewportBody.color`, `PBRMaterial.baseColor`, light, ambient, background, grid, edge and outline
  colours, `TriangleStyle`) are documented as sRGB values; `PBRMaterial.emissive` and HDR environment maps
  are linear.
- **One-finger and mouse drag rotates the object on both axes** (new `GestureConfiguration.dragRotation`,
  `.rotateObject` by default, or `.orbitCamera`). Before, the horizontal drag orbited the camera, so the
  model turned against the finger. Apps that set `invertOrbitHorizontal = true` to get this feel should
  remove it. Momentum and the navigation cube follow the same convention; the cube's vertical drag
  direction changes.
- **Pan is 1:1 with the pointer.** `panSensitivity` is now a multiplier of the 1:1 speed (default `1`); it
  used to be world units per point scaled by distance (default `0.005`, about 5x the finger in an 800 pt
  view). A configuration that sets `panSensitivity: 0.005` explicitly now pans 200x slower than 1:1, so
  change it to `1`. `minPanSpeed` defaults to `0` (was `0.001`).
- **Nothing resets the view by default.** An iOS double-tap no longer resets the camera, and
  `GestureConfiguration.doubleTap` / `doubleClick` default to `.none` (was `.focusOnPoint`, which was never
  read). Opt in with `GestureConfiguration.resetViewTriggers`, for example `[.doubleTap]`.
- **Z-up throughout.** The grid lies in the XY ground plane (it stood vertical in XZ), and the hemisphere
  ambient, procedural sky, IBL and skybox put the sky above +Z. `ClipPlane()` now defaults to a +Z normal
  and `ClipPlane.groundPlane` cuts at Z = 0; the new `ClipPlane.yPlane` keeps the old Y = 0 cut.
- **X-ray opacity defaults to 0.2** (`DisplayMode.defaultXRayOpacity`, was 0.4 in the first x-ray
  implementation), live and offscreen.
- **`OffscreenRenderOptions` defaults follow a default `ViewportController`**: `.shaded`, grid and axes on,
  isometric camera, and the SSAO / silhouette / tone-map composite on. For the previous output, pass
  `displayMode: .shadedWithEdges`, `showGrid: false`, `showAxes: false`, `cameraState: CameraState()`,
  `enableSilhouettes: false` and `lightingConfiguration.enableSSAO = false`.
- **Source compatibility:** `axisLength`, `axisRadius` (on `ViewportConfiguration` and
  `OffscreenRenderOptions`) and `ViewportConfiguration.defaultFieldOfView` are now optional. Assignments
  still compile; code that reads them as `Float` needs `?? value`.
- **Axes scale to the scene.** With `axisLength == nil` (the default) they are sized from the visible
  geometry (`max(1.5 x reach, 0.5 x diagonal)`, or 2 units for an empty scene); `axisRadius == nil` makes
  `.cylinder` axes 1% of their length thick. Explicit values win.
- **`LightingConfiguration.flat`** `ambientIntensity` is 0.3 (was 0.6, never read). `specularIntensity` now
  scales the GGX highlights, so `.flat` shows none.
- **`DisplayMode.flat` and `.xray` are real modes.** `.flat` lights each triangle with its face normal;
  `.xray` draws every surface see-through. Both were identical to `.shaded` / `.shadedWithEdges`.
  `.rendered` is documented as identical to `.shaded`.
- **Picking follows the display mode.** Faces are not pickable in `.wireframe`, and the edges of mesh
  bodies are not pickable in modes that hide them (`.shaded`, `.flat`, `.unlit`, `.rendered`); bodies that
  must stay selectable in `.wireframe` need `edgeIndices`. An overlay body's edges are pickable even with
  empty `edgeIndices`, reporting `.edge` with the raw segment index, so code indexing
  `edgeIndices[primitiveIndex]` must handle an empty array.
- **`RotationStyle.firstPerson` looks around in place**, moving the pivot with the camera. The dynamic
  pivot and release snap are skipped in that style.
- **`ViewportConfiguration.preferredFramesPerSecond` defaults to 120** and drives both the `MTKView` and
  the camera animation and inertia timer (both were fixed at 60). Inertia decay is frame-rate independent.
- **Orthographic lit shading uses a parallel view vector**, so it no longer depends on where the eye sits.
- **`SceneRaycast.cast` skips widgets and non-pickable bodies by default** (`includeWidgets:`,
  `includeNonPickable:` opt back in), and honours `body.transform`, returning world-space hits.
- **Standalone `CameraController` defaults** match `GestureConfiguration.default`
  (`scrollZoomSensitivity` 0.25, was 0.1).

### Added
- **Input and camera:**
  - `GestureConfiguration.resetViewTriggers` (`ViewResetTrigger`: `.keyCombination(key:modifiers:)`,
    `.doubleClick(modifiers:)`, `.doubleTap`); `ViewportController.handleKeyCombination(_:modifiers:)`.
  - `ViewportController.handleKeyPress(_:modifiers:) -> Bool`: the view and display-mode shortcuts ignore
    presses with command, control or option held, so app shortcuts such as command-F no longer switch
    view. `handleKeyPress(_:)` remains and means "no modifiers".
  - `GestureConfiguration.dragRotation`, `momentumScale` (default 0.06, which keeps the existing feel) and
    `orbitRollSign`; `CameraController.beginOrbitDrag(at:signs:)`, `endOrbitDrag()`, `stopInertia()`,
    `isOrbitDragActive`; `ViewportController.setDragOrigin(offsetFromCenter:)` and
    `setTwoFingerDragOrigin(offsetFromCenter:)` (a two-finger drag with `.orbit` and `.arcball` starts at
    the touches' centroid and can roll).
  - `CameraController.pinchZoom(magnification:cursorNormalized:aspectRatio:)`, `homeCameraState`,
    `viewportHeight`, `orthographicScaleRange` and `ViewportController.updateViewportSize(_:)`.
  - `.focusOnPoint` on `doubleTap` / `doubleClick` now works: it raycasts under the tap and animates the
    pivot onto the surface.
  - Orthographic eye placement: `CameraState.placingOrthographicEye(inFrontOf:)`,
    `CameraController.sceneBoundsProvider` and `placeOrthographicEyeInFrontOfScene()`;
    `Ray.fromCamera(...sceneBounds:)` and `throughViewCenter(...sceneBounds:)`.
  - `SceneRaycast.cast(ray:bodies:clipPlanes:)`, and `PivotStrategy.computePivot(...clipPlanes:)`.
- **Rendering configuration:**
  - `SelectionOutlineStyle`, `ViewportConfiguration.selectionOutline` and `.hoverOutline`: colour and
    screen-pixel width (default 3) of the selection and hover outlines, which used to be a fixed 0.015
    body-local units.
  - `ViewportConfiguration.xrayOpacity`, `ViewportController.xrayOpacity` (live, `@Published`) and
    `OffscreenRenderOptions.xrayOpacity`, clamped to `0...1`.
  - `ViewportConfiguration.uniformTessellationFactor` (`UniformTessellationFactor`): with adaptive
    tessellation off, `.loadAdaptive(minimum:)` (default) scales the uniform factor from GPU frame time,
    thermal state and Low Power Mode; `.fixed(_:)` pins it.
  - `ViewportConfiguration.darkModeBackgroundColor`, `.defaultDarkModeBackgroundColor`,
    `resolvedBackgroundColor(isDark:)`, `effectiveInitialCameraState` and `ClipPlane.maxActivePlanes` (4).
  - `ViewportRenderer.effectiveRenderingQuality` and `ViewportController.effectiveRenderingQuality`: the
    quality in effect after any fallback.
- **Offscreen rendering:**
  - `OffscreenRenderOptions.clipPlanes`, `selectedBodyIDs`, `hoveredBodyID`, `selectionOutline`,
    `hoverOutline`, `autoSmoothNormals`, `normalSmoothingCreaseAngle`, `enableSilhouettes`,
    `silhouetteThickness`, `silhouetteIntensity`, `edgeIntensity`, and `init(matching:width:height:)` to
    copy a `ViewportController`'s settings.
  - `appearance` (`RenderAppearance`: `.system`, `.light`, `.dark`), `darkModeBackgroundColor`,
    `resolvedBackgroundColor`, `gridStyle`, `gridSize`, `axisLength`, `axisRadius`, `axisStyle`. Pin
    `.light` or `.dark` for reproducible CI baselines.
  - `renderingQuality`, `tessellationMaxFactor`, `adaptiveTessellation`, `uniformTessellationFactor`:
    `OffscreenRenderer` now does PN-triangle tessellation at `.enhanced` and mesh shaders at `.maximum`.
- **Geometry:** `up: PrimitiveUpAxis` (`.x` / `.y` / `.z`) on `ViewportBody.box`, `.cylinder` and `.sphere`
  (default `.y`, unchanged); `DisplayMode.clampedXRayOpacity(_:)`, `surfaceOpacity(forMaterialOpacity:xrayOpacity:)`
  and `drawsEdges(bodyHasMesh:)`.

### Fixed
- **Lighting and environment:** `ambientIntensity` and `ambientColor` now affect shading; `environmentMapURL`
  and `environmentMapData` load automatically in both renderers (and clear when set to nil), so
  `OffscreenRenderer` renders image-based lighting. Equirectangular HDR maps were sampled upside down.
- **SSAO** no longer darkens flat, sloped or convex surfaces: occlusion comes only from geometry in front of
  the surface's tangent plane. The sample radius is `ssaoRadius` world units projected to pixels (it was a
  fraction of a pixel), off-screen taps are ignored, distant occluders fade, and orthographic depth is
  linearised correctly. With silhouettes on and SSAO off, the live composite no longer applies occlusion.
- **Translucency:** a body's far wall seen through its near wall is no longer lit as a Fresnel rim, and glass
  keeps its specular highlight. Translucent surfaces no longer lower the image alpha, so `PBRMaterial.glass`
  (any `opacity < 1`) no longer renders as a flat white disc in PNGs and CGImages. Translucent bodies keep
  their edges (they vanished in `.wireframe`), and draw their far half before their near half.
- **Selection and highlights:** the selection and hover outline no longer fills the hidden part of a body over
  nearer geometry; it is a ring around the silhouette. A selected translucent body or one in `.wireframe`
  gets the tint and ring instead of a solid blob. `triangleStyles` highlights on translucent and `.xray`
  bodies composite in depth order. Reassigning `triangleStyles` updates the highlight. On the tessellated
  surface, highlights, the stencil mask and the outline follow the PN-tessellated shape.
- **Section clip planes** now apply to the shadow map (all four shadow paths), and no longer leave a
  one-pixel ghost of a clipped wall under MSAA. `SceneRaycast.cast` and the dynamic pivot honour them too.
- **Near/far fitting:** the near plane sits 1% in front of the scene's smallest view-space depth, so
  geometry square-on to the camera (a top-view face, a flat panel, edge-only bodies) is no longer clipped.
  The live renderer fits near/far on a body's first frame instead of using 0.01/10000 for one frame, and
  overlays inside the view widen the fit. The grid and axes are no longer clipped.
- **Edges:** quad-expanded edges honour `edgeIntensity` and are depth-biased by their width, so a wide edge
  on a tilted face is no longer half hidden. Arcs and overlay edges honour `EdgeLineConfiguration` width and
  dash. Native 1 px edges no longer show hidden back edges through faces when near/far is wide, and edge
  depth fade is linear in view distance. Arc buffers are no longer rewritten while the GPU reads them.
  Edge and arc picks cover the visible width, the vertex pick sprite is 8 pt (was 8 pixels), and native
  edge picks carry the same depth bias as the drawn edges.
- **Overlay layer:** overlay surfaces draw in every display mode and receive no shadows; their arcs draw on
  top; their edges, arcs and vertices pick over geometry in front of them. Overlay bodies no longer pick up
  SSAO or silhouettes, nor the depth-tested outline, and the live viewport draws overlay `.point` bodies.
- **Tessellation and mesh shaders:** tessellation factors use each body's `transform`;
  `adaptiveTessellation = false` tessellates uniformly; `tessellationMaxFactor` is clamped to 2...64 and
  rounded to even (odd or large values silently disabled tessellation); `.maximum` culls meshlets in world
  space without backface culling; `.enhanced` and `.maximum` refine bodies without `faceIndices` (STL/OBJ
  imports, primitives); mesh-shader pipeline failures are reported and a quality fallback is logged once;
  the PN crease threshold follows `normalSmoothingCreaseAngle`.
- **Shadows:** the shadow pass culls nothing, so one-sided sheets facing away from the light, or under a
  mirroring transform, cast a shadow. The shadow frustum uses cached world-space bounds of visible geometry
  bodies instead of rescanning vertices every frame.
- **Offscreen parity:** `OffscreenRenderer` matches the live viewport for clip planes, analytic arcs,
  `triangleStyles`, the selection and hover outline, the overlay layer, `autoSmoothNormals`, the SSAO /
  silhouette / tone-map composite and the HDR skybox (`drawBackground`). It drops buffers for bodies it is
  no longer given, fits near/far to the overlays that `explicitOrthoBounds` and `pixelPan` show, and places
  an orthographic eye in front of the scene. Headless `.system` appearance follows `NSApp.effectiveAppearance`.
- **Geometry mutation:** mutating a `ViewportBody`'s geometry in place now bumps `generation` (now
  `public private(set) var`, with a thread-safe counter), so changes reach the GPU and the pivot bounds. A
  body that keeps its `id` but loses all its geometry stops drawing its old buffers. `boundingBox` covers
  `meshPositions` for direct-mesh bodies, and `SceneRaycast` no longer crashes on them.
- **Input, iOS and visionOS:** a cancelled pinch or twist no longer skews the next one (pinch and roll use
  UIKit recognizers), pinch follows the fingers' current centroid, a drag interrupted by a second finger or a
  cancel no longer snaps to an axis view or coasts, and a two-finger pan no longer swallows the next
  one-finger drag.
- **Input, all platforms:** turntable and first-person horizontal drags no longer reverse after tilting over
  the pole; the arcball is a true Shoemake arcball (a drag outside the sphere rolls the view) and no longer
  turns about a world axis; momentum converts points per second correctly; a new drag stops coasting; a
  slow release near an axis view no longer switches a perspective camera to orthographic; `roll(deltaAngle:)`
  turns the same way in every style; `zoomToward` stops sliding once the distance is clamped; a view
  animation no longer overwrites a gesture made during it.
- **Gesture settings are honoured:** `twoFingerDrag`, `pinchGesture`, `trackpadPinch`, `scrollWheel`,
  `doubleTap` and `doubleClick` now drive the input router (two fingers always panned, pinch and scroll
  always zoomed, and double-tap always reset). `zoomSensitivity` scales pinch and drag zoom, and a fast
  zoom-out drag no longer collapses to `minDistance`. `reset()` returns to `initialCameraState` and the
  effective field of view, `defaultFieldOfView` works, and the first turntable orbit no longer snaps.
- **Dynamic pivot:** it moves only along the line of sight, so releasing a pan while zoomed out no longer
  re-centres the view; `adjustPivot(to:duration:)` keeps the camera's depth, so there is no zoom jump after a
  gesture; it ignores hidden and overlay bodies, measures orthographic zoom by `orthographicScale`, and reads
  the scene when it fires.
- **Orthographic:** zoom changes only `orthographicScale` (clamped to `orthographicScaleRange`), so the eye
  no longer moves into the model; the eye is kept in front of the scene, overlays and constant-width axes;
  rays, focus-on-point and measurement picks start in front of the scene; `focusOn(point:distance:)` zooms an
  orthographic camera; `ProjectionUtility` no longer projects points behind an orthographic camera; a
  measurement with one end behind the camera is cut where it leaves the view; grid spacing and dot size
  follow `orthographicScale`; translucent sorting and depth-of-field autofocus use view depth; the grid is
  depth-clamped; a manual `dofFocalDistance` no longer moves with the eye.
- **Projection and framing:** `CameraState.fit(to:)` frames bodies where they are drawn (with `transform`)
  and leaves out overlay widgets; `toggleProjection()` and projection-switching animations keep the view's
  size at the pivot; the measurement overlay projects with the renderer's fitted near/far.
- **Primitives:** `ViewportBody.cylinder` and `.sphere` triangles wound clockwise seen from outside
  (inverted relative to `box` and OCCT meshes), so the shadow pass treated them backwards; they now wind
  counter-clockwise.
- `Picking.md`'s `SceneRaycast` example no longer references the nonexistent `controller.boundingBoxCache`.
- The point-to-pixel scale used before the first frame comes from the screen's `displayScale`.
- An unsupported `ViewportConfiguration.msaaSampleCount` is clamped to one the device supports instead of
  making `ViewportRenderer` fail.
- Depth-of-field autofocus and the dynamic pivot use world-space bounds, so bodies placed by `transform` are
  focused and orbited where they are drawn.

### Deprecated
- `LightingConfiguration.specularPower` (ignored; shading is Cook-Torrance GGX, use `roughness`) and
  `shadowSoftness` (ignored; use `shadowLightSize`).
- `CameraController.minPhi` / `maxPhi` (never read; the turntable tilt is unclamped by design).
- `CameraState.panOffset` and `CameraState.init(..., panOffset:)` (never applied to the view; move `pivot`
  to pan). Still encoded, so saved states round-trip.

### Docs and tooling
- The Z-up cookbook figures are regenerated, the primitive-factory reference and cookbook are Z-up, and the
  non-existent `ViewportBody.box(size:)` and id-less `.box()` are gone from the README and cookbook.
- Example packages (`DocFigures`, `DirectMeshLiveDemo`) build from any checkout directory name. A new
  `project-verify.yml` workflow generates the OCCT-free `DirectMeshVerify` rig, and `Samples/CADInterface`
  now compiles against the library and builds in CI.
- `ViewportRenderer` and `OffscreenRenderer` share their tessellation and mesh-shader pipelines, buffers and
  draw code (`RendererSurfaceRefinement.swift`).

## [1.2.3] - 2026-10-23

The high-severity findings from the hard-coded values audit (issue #136), plus #134 and #135.

### Fixed
- **Shadows on transformed bodies** (#136, H2). The shaded fragment applied `body.transform` a second
  time before the shadow-map lookup, so any body with a non-identity `transform` sampled the shadow map
  in the wrong place. Transformed receivers now shadow exactly like the same geometry baked into vertices.
- **Section clip planes apply everywhere** (#136, H3). Clip planes were ignored by GPU picking, the
  SSAO/silhouette depth prepass, the selection outline and point clouds.
  - Clicking a sectioned model now picks the visible geometry, not the clipped-away body in front of it.
    This covers faces, edges, arcs and vertices on the standard, tessellated and mesh-shader paths.
  - Silhouettes and SSAO no longer outline or darken around removed geometry.
  - The outline is cut exactly where the section cuts the body.
  - Point clouds are sectioned.
- **Pick ID limits are guarded** (#136, H4). Picks pack a 16-bit body index and a 14-bit primitive index
  into one R32Uint.
  - Beyond 65,536 visible bodies, later bodies used to corrupt other bodies' picks; they now read back
    as a miss.
  - On a body with more than 16,384 primitives of the picked kind, the index used to wrap silently.
    Tap picks and tap-to-measure now resolve wrapped face indices with a CPU ray test, and every
    result carries `isPrimitiveIndexAmbiguous`.
- **Direct-mesh selection** (#136, H5). Selecting or hovering a `ViewportBody.directMesh(...)` body, or
  giving it `triangleStyles`, drew garbage. The outline and highlight passes now have direct-mesh
  pipelines.
- **Face picks at higher rendering quality** (#136, H7 and L10). Under `.enhanced`, the tessellated pick
  reported the B-Rep face index instead of the triangle index. Under `.maximum` on Apple9 GPUs, the
  mesh-shader pick reported a meshlet-local index (0-63). Both now report the global triangle index, so
  `faceIndices[triangleIndex]` lookups and tap-to-measure work at every quality level.
- **Tap-to-measure on direct-mesh bodies.** `worldHitPoint(ray:triangleIndex:)` returned `nil` for them.
- **`OffscreenRenderOptions.msaaSampleCount` is honoured** (issue #134). `OffscreenRenderer` built every
  main-pass pipeline for a hard-coded 4 samples and always made multisample textures. A count of `1`,
  documented as "disabled", aborted on Metal validation (`sampleCount must be > 1 for multisample
  textures`), and any count other than 4 mismatched the pipelines. Pipelines are now built per sample
  count and cached (4 at init, others on first use). A count of 1 draws straight into the readback
  texture, and unsupported counts round down to one the device supports.
- **Edges no longer disappear when they lie in front of the mesh** (issue #135). `ViewportBody.boundingBox`
  only covered mesh positions, but both renderers fit the near clip plane to it (since #116), so an
  edge nearer the camera than its body's mesh was clipped. It now includes every `edges` point and the
  full circle of every `arcs` entry (conservative for partial arcs).
  The same box also drives frustum culling, shadow framing and `CameraState.fit(to:)`. Edge-only
  bodies (wires, sketches) used to have no bounds, so they were never culled and fit-to-view ignored
  them; both now work for them.
- **Dash patterns now apply to edge-only bodies** (wires, sketches, sampled curves). The quad edge
  fragment shader returned the body colour for them before reaching the dash test, so they always drew
  solid; v1.2.2 documented this as a limitation. The dash test now runs first for every edge.

### Added
- `PickResult.isPrimitiveIndexAmbiguous`, `PickResult.maxPickableBodies` (65,536) and
  `PickResult.maxPrimitivesPerKind` (16,384). The limits are documented in the Picking reference and
  cookbook.
- `ViewportBody.resolveWrappedTriangleIndex(_:ray:)` resolves a wrapped face-pick index with a CPU ray
  test.
- `PickResult.init(rawValue:indexMap:layerMap:ambiguousKinds:)`. The new parameter is optional, so
  existing call sites are unaffected.

### Changed
- Tap picks and tap-to-measure resolve wrapped face indices before publishing `pickResult` or adding a
  measurement point. A face tap that can't be resolved on such a body adds no measurement point.
- The neighborhood pick behind `PickingConfiguration.pickRadius` (#118) is split into two pure functions,
  `clampPickNeighborhood` and `bestNeighborhoodPickResult`, as `performRegionPick` already was. No
  behaviour change.

### Tests
- `ShadowTransformTests` (new): a transformed caster and receiver shadow identically to the same geometry
  baked into vertices (H2).
- `ClipPlanePassTests` (new): headless `ViewportRenderer` tests for clip planes in the pick, point-cloud,
  selection-outline and SSAO/silhouette passes (H3).
- `PickEncodingLimitsTests` (new): object-index guard, wrap detection and resolution, and headless GPU
  checks that the tessellated and mesh-shader pick paths report input triangle indices (H4, H7).
- `DirectMeshSelectionTests` (new): selection outline, hover outline and `triangleStyles` match between
  interleaved and direct-mesh builds of the same sphere (H5).
- `OffscreenSampleCountTests` (new): sample-count mapping, and a render at 1, 2, 4 and 8 samples on one
  renderer (#134).
- `BoundingBoxTests`: six cases for #135 (edge-only bounds, edges extending a mesh, arc-only and tilted
  arc bounds, direct-mesh bounds, and the near plane covering an edge in front of the mesh).
  `EdgeDashRenderingTests` now puts its line in front of the mesh, with a solid-edge case that rendered
  nothing before the fix.
- `NeighborhoodPickTests` (new, 14 cases): clamping at texture edges, and best-hit selection (vertex over
  edge over face, nearest of the same kind, 2D distance, ties, unknown bodies, layer map).
- `EdgeDashRenderingTests` (new, 3 cases): headless renders counting dashes along a line, for an
  edge-only body and a meshed body. The edge-only case fails against the v1.2.2 shader.

## [1.2.2] - 2026-10-21

### Added
- **Pick tolerance for thin edges and vertices** (issue #118). `PickingConfiguration.pickRadius`
  (`Int`, default `0`) makes a point pick read the `(2 * radius + 1)²` square around the cursor instead of
  one pixel, and return the best hit: vertex over edge over face, then nearest to the cursor. A click
  beside a 1 px edge now selects it. Clamped to `0...32` in the initializer and again at pick time, since
  the property is mutable. `0` keeps the old exact-pixel behaviour.
- **Variable edge line width and dash patterns** (issue #119). `ViewportConfiguration.edgeLineConfiguration`
  and `OffscreenRenderOptions.edgeLineConfiguration` take an `EdgeLineConfiguration` (`width` in pixels,
  `dashPattern`, `useQuadExpansion`), with presets `.default`, `.bold` and `.dashed`.
  `EdgeLineDashPattern` (`.solid`, `.dashed`, `.dotted`, `.dashDot`, or custom lengths in world units
  along each polyline) and `EdgeLineDashKind` are new public types, re-exported as `_EdgeLine*`.
  - Edges are now drawn as screen-aligned quads by default, so width stays constant on screen at any zoom.
    `useQuadExpansion = false` restores the native 1 px line pipeline.
  - Dash patterns apply to edges of meshed bodies only. Edge-only bodies (wires, sketches, sampled
    curves) take the configured width but are drawn solid.

### Fixed
- **Orbit, pinch and rotate work again on macOS 27** (issue #127). SwiftUI `DragGesture`,
  `MagnifyGesture` and `RotateGesture` never fire over the Metal view there. `ScrollCaptureMTKView`
  now handles `mouseDragged`, `mouseUp`, `magnify` and `rotate` natively and dispatches `.dragChanged`,
  `.dragEnded`, `.pinchAtChanged` and `.rotateChanged` itself; the SwiftUI macOS gestures are removed.
  iOS/visionOS are unchanged.

### Tests
- **234 tests in 41 suites**, up from 228 in 40: `MacNativeDragTests` (new, #127), quad edge strip layout in
  `RendererSharedSetupTests` (#119), and `pickRadius` clamping in `ViewportConfigurationTests` (#118).

## [1.2.1] - 2026-09-19

### Fixed
- **The near clip plane is now measured to the scene's bounding box, not its bounding sphere**
  (issue #116). `CameraState.clipPlanes(sceneBounds:)` derived `near` from `cameraDistance - sphereRadius`.
  For any scene that is not roughly cubic, the circumscribed sphere is much larger than the geometry,
  so a camera clear of the model could still be inside the sphere. That made the expression negative,
  `near` collapsed to the `far * 1e-4` floor, and roughly four orders of magnitude of depth precision
  went with it, showing up as section-view artifacts on flat or elongated models.
  - `near` is now `BoundingBox.distance(to: cameraPosition)`. On a 20 x 20 x 2 slab viewed from 5 units
    out, `near` goes from the 0.0038 floor to the true 4.0, and the `far/near` ratio from 10,000 to
    about 9.6.
  - Behaviour is unchanged when the camera is genuinely inside the geometry: the distance to the box
    is `0` there, so the floor still applies, and unchanged for `nil` bounds.
- **Zoom-at-cursor no longer drifts the pivot when dynamic pivoting is turned off** (issue #117).
  `CameraController.zoomToward(factor:cursorNormalized:aspectRatio:)` always shifted the pivot toward
  the cursor, so apps that set `dynamicPivotConfiguration.isEnabled = false` still had their orbit
  centre walk across the model as the user scrolled. The zoom itself is unaffected; only the pivot
  shift is gated.

### Added
- **`BoundingBox.distance(to:)`**, the minimum distance from a point to the box, returning `0` for a
  point inside or on it. Extracted for the clip-plane fix above and useful on its own wherever a
  sphere approximation is too coarse.
- **`CameraController.zoomTowardShiftsPivot`** (`Bool`, defaults to `true`, so existing behaviour is
  the default). `ViewportController` keeps it in step with
  `ViewportConfiguration.dynamicPivotConfiguration.isEnabled`.

### Changed
- CI installs the Metal toolchain on Xcode 27+ runners, where it is no longer present by default and
  shader compilation failed with `cannot execute tool 'metal'` (issue #120). The step is guarded on
  `xcodebuild -downloadComponent` existing, since the macos-15 runner's Xcode predates it.
- `okf/policies/context-first.md` is resynced with the ecosystem canonical. The per-class OCCT
  reference manual **is** indexed as `occt-refman`; this copy said it was not, which sent agents to
  the bundled headers or to `WebFetch` as a first resort.

### Tests
- **228 tests in 40 suites**, up from 217 in 39. The two fixes above merged without test coverage;
  this release backfills it rather than tagging over the gap.
  - `BoundingBoxTests`: five cases for `distance(to:)` (inside, on the boundary, off one face, off a
    corner, and the slab case that distinguishes box distance from sphere distance).
  - `ClipPlaneTests`: two cases pinning #116. The camera-inside-the-sphere case was verified to fail
    against the pre-fix expression and pass after it; the pre-existing "camera inside the scene" test
    passed either way, which is why the regression was not caught.
  - `CameraControllerZoomTests` (new suite): four cases covering the pivot shift on and off, a centred
    cursor, and the `ViewportController` sync.

### Documentation
- `README.md`: the install snippet resolved from a `../OCCTSwiftViewport` sibling path, which the
  ecosystem standard reversed on 2026-08-20 in favour of URL-only resolution (a path dependency is
  never version-checked and drops the pin from `Package.resolved`). It now resolves from the published
  URL, pinned at `1.2.1` rather than the stale `1.1.23`. Test counts corrected from "37 tests across
  9 suites".
- `docs/reference/Math.md`: `BoundingBox.distance(to:)` documented.
- `docs/reference/Camera.md`: `clipPlanes(sceneBounds:)` prose corrected from sphere to box,
  `zoomTowardShiftsPivot` added to the configuration table, and `zoomToward` documents the gate.

### Note on versioning
Tags and changelog headings diverged before this release. Sections `[1.1.28]` through `[1.1.31]`
were never tagged individually: they all shipped in the **v1.2.0** tag of 2026-08-19, which has no
heading of its own. `[1.2.1]` corresponds to the `v1.2.1` tag, and headings track tags from here.

## [1.1.31] - 2026-08-19

### Changed
- **The code-style exemption manifest is now empty, so the style gate covers the whole of
  `Sources/OCCTSwiftViewport` unconditionally** (issue #113, completing the #95 rollout).
  `scripts/style-manifest-swift.txt` was a gradual-rollout exemption list that only ever shrinks;
  v1.1.30 discharged 2 of its 48 entries and this release discharges the remaining 46. Nothing is
  grandfathered back onto it: new code complies from creation.
  - **No behaviour change, and no API change.** The 46 files were run through
    `swift-format format`, which cleared 887 of their 954 `--strict` diagnostics. Every remaining
    code-token difference comes from one of five mechanical rules (`DoNotUseSemicolons`,
    `TrailingComma`, `OneVariableDeclarationPerLine`, `UseLetInEveryBoundCaseVariable`,
    `OrderedImports`), verified by stripping comments and whitespace and diffing what was left.
    The test suite is unchanged in count and result.
  - **65 hand-written doc-comment summaries**, which `swift-format` cannot generate. Several
    record behaviour that was previously undocumented: `ViewportBody.vertexColors` falls back to
    the body colour on a length mismatch as well as when empty; `ViewportBody.usesDirectMesh`
    quietly takes the interleaved path when only half-populated; `PickResult.init?` has three
    distinct failure cases, not the two its old `- Returns:` tag listed; and
    `NavigationCube.region(at:)` also returns `nil` for a widget too small for its own padding.
  - `PBRMaterial.presets` documented its keys as "lowercase identifiers"; they are lowerCamelCase
    (`brushedAluminum`, `chromedSteel`). The doc now matches the table.

## [1.1.30] - 2026-08-19

### Changed
- **`SelectionFilter` is now `PickResultFilter`** (issue #111, phase 1 of the picking consolidation
  in `ecosystem#43`). The name was defined twice in the stack: this `struct`, and OCCTSwiftAIS's
  unrelated `SelectionFilter` `protocol`. They are not duplicates and have not been merged. This
  one runs before any topology exists, on a decoded `PickResult` carrying only a body id, a kind
  and a primitive index; the AIS one runs after resolution and reasons about the actual face or
  edge. Only the shared name was the problem, since it read as though one implemented the other,
  and it was a genuine ambiguity for any file importing both modules.
  - **No API break.** `SelectionFilter` remains as
    `@available(*, deprecated, renamed: "PickResultFilter") public typealias`, as does the
    underscored re-export `_SelectionFilter` (now aliasing `PickResultFilter` directly, alongside
    the new `_PickResultFilter`). Every static factory (`all`, `nothing`, `kind(_:)`, `kinds(_:)`,
    `faces`, `edges`, `vertices`, `layer(_:)`, `bodyIDs(_:)`, `excludingBodyIDs(_:)`,
    `bodyIndices(_:)`) and combinator (`and(_:)`, `or(_:)`, `negated`, `all(of:)`, `any(of:)`)
    keeps its name and now vends a `PickResultFilter`.
  - `ViewportController.selectionFilter` keeps its name and is now typed `PickResultFilter?`. The
    property describes the role (it gates the user-geometry selection stream, and widget-layer
    picks bypass it); the type describes the value. The internal
    `ViewportController.applySelectionFilter(_:filter:)` keeps its name for the same reason, since
    it applies that property's semantics.
  - `SelectionFilterTests` is now `PickResultFilterTests`, plus one new test pinning that the
    deprecated spelling still resolves. **217 tests total.**
  - `Picking/SelectionFilter.swift` and `Views/ViewportController.swift` were brought to
    `swift-format --strict` compliance and removed from `scripts/style-manifest-swift.txt` per
    `okf/policies/code-style.md`.

## [1.1.29] - 2026-08-16

### Added
- **`ViewportRenderer` can now render off-screen, so the live renderer's own output is
  regression-testable** (issue #103, follow-up to the verification gap in #101/#102). Its draw path
  was previously reachable only through `MTKViewDelegate.draw(in:)` against a live
  `CAMetalDrawable`, so the *actual* frame the viewport produces — SSAO, silhouettes, shadows, TAA
  and the GPU pick pass all engaged — could only be checked by eye on a device. `draw(in:)` and the
  new internal `renderHeadless(...)` are now both thin wrappers over one `encodeFrame(into:)`
  parameterized over its render targets, so the off-screen path runs *every* pass the live path
  runs rather than being a parallel, smaller reimplementation (which is exactly the duplication
  #101 removed elsewhere). Off-screen targets are built to the same specification
  `MetalViewRepresentable` configures on the live view: BGRA8 colour, `depth32Float_stencil8`
  depth/stencil, matching MSAA sample count.
  - **No public API added or changed.** The new surface is `internal`, reachable from the test
    target via `@testable import`; the live `MTKView` path is byte-identical apart from reading its
    targets from a struct instead of the view.
  - Distinct from `OffscreenRenderer`, which remains a separate, deliberately smaller headless
    pipeline (no SSAO, silhouettes, TAA or pick pass) for `CGImage`/PNG output.
- **Permanent differential-render harness** (`ViewportRendererHeadlessTests`, 7 tests): a fixed
  battery of 20 deterministic scenes — shaded, shaded with edges, wireframe, unlit, transparency,
  direct-mesh, point cloud, shadows, axes, four grid distances, ortho + pan, flat lighting, plus
  the SSAO-only, silhouettes-only, picking-on, selection-outline and TAA-on variants the transient
  harness in #102 could not cover — hashed with SHA-256 over the raw BGRA readback. Setting
  `VIEWPORT_HEADLESS_DUMP_DIR` writes `hashes.json` plus one raw buffer per scene, so any two
  branches can be compared pixel-for-pixel. **216 tests total.**
  - The pick texture is populated by an off-screen frame, so `performRegionPick(rect:)` is now
    covered end to end rather than only through its pure clamp/decode helpers.
  - A negative control pins that the live grid pass really does respond to
    `ViewportConfiguration.gridSubdivisions` (it diverges at camera distances 0.5, 3 and 200, and
    happens to agree at 20 — the same three-of-four split #101 measured for the headless copy), so
    "grid unchanged" is a real result rather than a vacuous one.

## [1.1.28] - 2026-08-16

### Fixed
- **Headless renders drew the ground grid at different spacing levels than the live viewport**
  (issue #101). `OffscreenRenderer`'s copy of the adaptive grid-spacing math hardcoded a
  subdivision factor of 5 while `ViewportRenderer` reads `ViewportConfiguration.gridSubdivisions`,
  which has defaulted to 10 since the knob was added — so the two snapped to different spacing
  levels at the same camera distance (visible at, for example, distances 0.5, 3 and 200; some
  distances happened to agree). The hardcoded copy predates nothing: the config-driven version was
  already in place when the headless renderer was written, so this was a transcription slip, not a
  deliberate headless-specific choice. Both renderers now call one config-driven function, and
  `OffscreenRenderOptions` gains `gridBaseSpacing` (default `1.0`) and `gridSubdivisions`
  (default `10`) so headless output matches the live viewport's defaults and stays adjustable.
  Only affects renders with `showGrid = true` (off by default).
- **Removed unconditional debug scaffolding left over from an April-2026 tessellation debugging
  session** (issue #101). `ViewportRenderer` wrote a `renderer_diag.txt` file into the *consuming
  app's* Documents directory during pipeline setup and buffer building — an unrequested file write
  into every consumer's sandbox, in release builds too. That write is gone entirely (not merely
  `#if DEBUG`-gated). The renderer's diagnostic `NSLog` calls are now `#if DEBUG`-only, and the one
  labelled "one-time" (`WARNING: %d bodies have no tessellation data`) finally has an actual
  per-instance dedup guard instead of being able to fire on every frame.

### Changed
- **Deduplicated the Metal setup `ViewportRenderer` and `OffscreenRenderer` hand-maintained in
  parallel** (issue #101, follow-up from the #92 duplication review). ~290 near-verbatim lines —
  pipeline-descriptor construction for the shaded / direct-mesh / wireframe / grid / axis /
  visible-point / shadow pipelines, the shadow-frustum light view-projection, the adaptive grid
  spacing, the per-body vertex / edge / point buffer uploads, the procedural matcap texture, the
  axis vertex buffer, and the `Uniforms`/`LightDataSwift` packing — now live in internal
  `RendererSharedSetup`, `RendererSharedBuffers`, and `Uniforms+Scene` helpers that both renderers
  call. The CHANGELOG shows the same fix being hand-applied to both files across #26, #28, #53,
  #55, #57 and #83; the grid-spacing divergence above is what that tax eventually cost.
  - **No public API removed or changed**; the only public-surface delta is the two additive,
    defaulted `OffscreenRenderOptions` grid fields above.
  - Verified pixel-identical: a headless differential harness hashed twelve scenes (shaded, shaded
    with edges, wireframe, unlit, transparency, direct-mesh, point clouds with per-point colours,
    shadows, axes, explicit ortho bounds + pixel pan, flat lighting) before and after the
    extraction. Every hash matched except the grid scenes, which changed exactly as the
    grid-spacing fix predicts.
  - `RendererSharedSetupTests` (12) pin each extracted pure function against the implementation it
    replaced, including both sides of the grid-spacing divergence. **208 tests total.**
- `ViewportRenderer.swift` and `OffscreenRenderer.swift` are now fully `swift-format`/SwiftLint
  compliant and have been removed from `scripts/style-manifest-swift.txt` (49 files remain), per
  the code-style policy's "fix what you touch" rule.

## [1.1.27] - 2026-08-14

### Fixed
- **`CameraState.lookAt(target:from:)` placed the camera at the reflection of the requested eye
  position through the target, not at the requested position itself** (issue #98). This is the
  function behind an explicit `render-preview --camera-position` (OCCTSwiftScripts); named
  `StandardView` presets (`.isometric`, `.top`, `.front`, `.right`) do not go through `lookAt` and
  were unaffected. Reported downstream as: requesting camera position `(0, 0, 200)` against an
  origin target rendered the -Z view instead of the +Z view, and was worked around by passing
  `2*target - requestedPosition` in, reflecting the request back before it went in so the double
  reflection cancelled out.
  - Root cause: `CameraState.position`/`viewDirection`/`upVector` expect `rotation` to be a
    camera-to-world orientation quaternion, but the private `quaternionLookAt` helper built its
    rotation matrix in the world-to-camera (view-matrix) convention instead: `right` used
    `cross(up, forward)` rather than `cross(forward, up)`, `correctedUp` used
    `cross(forward, right)` rather than `cross(right, forward)`, and the forward row was stored
    unnegated. Confirmed as reflect-through-target specifically (not negate-the-point) using a
    non-origin target, since an origin target can't tell the two failure modes apart
    (`2*origin - P == -P`).
  - New regression tests: `lookAt places the eye at the requested point, not its reflection` (the
    disambiguating non-origin-target case) and `lookAt is correct for an off-axis, non-origin
    target`. 198 tests total.

## [1.1.26] - 2026-07-20

### Added
- **Batched/region GPU pick readback** (issue #90). `ViewportRenderer.performRegionPick(rect:completion:)` blits an arbitrary screen-space rectangle from the pick texture in one GPU round trip and returns the de-duplicated, occlusion-aware set of primitives it touches — instead of the only prior option, one `performPick(at:)` call per pixel. Filed from OCCTSwiftAIS#33's rectangle/lasso selection, which had shipped a CPU-side vertex-projection workaround (no occlusion handling, vertex-only approximation for curved edges/face interiors) because there was no batched entry point.
  - **New public surface on `ViewportController`** — not just the renderer. The renderer instance driving the live viewport was previously unreachable from outside `MetalViewportView` (a private `@State`), so `performPick`/a hypothetical renderer-only `performRegionPick` had no way to be called by an external consumer against the actual on-screen scene. `ViewportRenderer.init` now registers itself on its controller (`ViewportController.attachedRenderer`, weak, internal); the controller exposes:
    - `performRegionPick(pixelRect:completion:)` — pull-based (does not touch `pickResult`/`onPick`); honours `selectionFilter` with the same widget-bypass semantics as `handlePick(result:)` (widget-layer picks pass through unfiltered, a user-geometry pick failing the filter is dropped).
    - `drawablePixelSize` — the attached renderer's drawable pixel size (`.zero` before the first frame), for converting a consumer's own drag/lasso rectangle from SwiftUI view points into the pixel space `performRegionPick` expects.
  - Each row of the GPU→CPU blit is padded to a 256-byte-aligned stride (Metal's texture→buffer blit convention) and de-strided on readback — not assumed tightly packed — so a narrow region can't read garbage past its first row.
  - The region readback buffer grows on demand and is reused across calls (no per-pick allocation once warmed up to the largest rectangle requested so far).
  - `RegionPickTests` (24): pure-function coverage for rectangle clamping, row-stride alignment, raw-value decode/dedup (repeat pixels, sentinel exclusion, unknown object indices, first-appearance ordering), `SelectionFilter` composition, and the `ViewportController` ↔ `ViewportRenderer` attachment wiring — all headlessly verifiable without a live draw. The GPU blit/pixel path itself follows the project's existing convention (see the direct-mesh pick pass in `DirectMeshRenderingTests`) of being live-verified rather than headlessly pixel-tested, since the pick texture is only populated by an actual frame. **194 tests total.**
  - Source-compatible; no existing API changed.

## [1.1.25] — 2026-07-20

### Fixed
- **`swift build -c release` failed to type-check `MetalViewportView.metalView`** (issue #91). The computed property built its `#if os(macOS)`/`#else` branches, two inferred-closure-parameter trailing closures (`onScrollWheel`, `onMouseDown`), and the `Color(...)` fallback branch as one `ViewBuilder` expression — under `-c release`'s optimizer the type checker couldn't resolve it in reasonable time, failing the build entirely (debug builds were unaffected). Reported via a downstream consumer's CI (OCCTSwiftScripts#79) resolving this package transitively.
  - Split into `macOSMetalView(renderer:)` / `otherPlatformMetalView(renderer:)` `@ViewBuilder` methods (one compiled per platform) plus a standalone `metalViewFallback` property, so the type checker resolves each piece independently instead of the whole tree at once. `onScrollWheel`/`onMouseDown` are now typed local closures rather than inferred trailing-closure literals.
  - No behaviour or public API change. Verified with a clean `swift build -c release` (was failing, now completes) and the full `swift test` suite (170 tests, unaffected).

## [1.1.23] — 2026-07-16

### Added
- **Direct-mesh rendering path** — `ViewportBody.directMesh(id:positions:normals:indices:color:faceIndices:edges:material:transform:)` builds a body from **de-interleaved** position and normal arrays, uploaded as two separate GPU buffers (position @ buffer 0, normal @ buffer 2, stride 12 each) instead of one interleaved stride-6 buffer.
  - **Why:** the interleaved path walks every vertex to repack position+normal before upload — a full extra pass and an extra in-memory copy. A CAD kernel's triangulation (OCCT's `Poly_Triangulation`) already stores the two arrays flat and contiguous, so that repack is pure overhead. Skipping it is a load-time and peak-memory win that scales with mesh size.
  - It also skips `NormalSmoothing`, which is correct for OCCT-sourced geometry: those per-vertex normals are already analytically accurate, so re-deriving them is wasted work (and re-deriving them from *face* normals was the root cause of the striations fixed in 1.1.22).
  - **Opt-in and source-compatible.** Nothing changes unless you call `directMesh(...)`; interleaved bodies keep the existing path, including `autoSmoothNormals`. Both kinds coexist in one scene.
  - New public API: `ViewportBody.meshPositions`, `ViewportBody.meshNormals`, and the computed `ViewportBody.usesDirectMesh`. `ViewportBody.init` gains defaulted `meshPositions:`/`meshNormals:` parameters.
  - **Full render-pass parity**, in both `ViewportRenderer` and `OffscreenRenderer`: shaded (opaque + transparent), shadow casting, the SSAO/silhouette depth prepass, the always-on-top overlay layer, and the GPU pick pass. Each is routed by a sibling pipeline built on a direct vertex descriptor, selected per body via `usesDirectMesh`.
  - **Limitations (by design):** `autoSmoothNormals` and PN-triangle tessellation (`renderingQuality = .enhanced`) do not apply to direct bodies; because `vertices` carries the *mesh* vertices (for bounding box / `fit(to:)` / CPU raycast), a direct body does not additionally carry B-Rep corner-vertex or per-segment edge pick indices. Face display, GPU pick, CPU raycast and edge display are unaffected.
  - `DirectMeshRenderingTests` (7): differential renders proving a direct body is pixel-identical to its interleaved twin (opaque, transparent, and cast shadows), plus pipeline-construction and CPU-raycast coverage. **170 tests total.**
  - Verified live and on device beyond the headless suite: macOS under Metal API + GPU Validation with SSAO, silhouettes, shadows, overlay and picking all enabled (zero validation errors), and GPU pick readback confirmed on an iPhone 15 Pro. New `Examples/DirectMeshVerify` rig (`DirectMeshVerify_iOS`/`_macOS` schemes) — depends only on `OCCTSwiftViewport`, for on-device viewport checks.

### Fixed
- **`SceneRaycast` crash on direct-mesh bodies.** The narrowphase read `body.vertexData` (stride 6) indexed by `body.indices`. A direct-mesh body leaves `vertexData` empty, so any raycast against one indexed an empty array and trapped. The narrowphase now reads `vertices` when `vertexData` is empty. Affects CPU picking, `PivotStrategy`, and tap-to-measure against direct bodies.

## [1.1.22] — 2026-06-22

### Fixed
- **`NormalSmoothing` "brushed" striations on anisotropic meshes** (issue #81; root cause of OCCTSwift#255). `NormalSmoothing.smoothNormals` discarded the per-vertex normals it was given and recomputed each from an area-weighted *face*-normal average. On a highly anisotropic mesh — long thin triangles along a sweep, e.g. a `threadedShaft` helical flank — that average is directionally biased and renders as fine periodic "brushed" striations (a shading artifact that looks like a geometric ripple).
  - The fix assigns the **area-weighted average of the original per-vertex normals** within each crease group (snapshotted before the in-place write); face normals are still used for crease *detection* (hard edges stay crisp).
  - **Smooth B-rep meshes:** OCCT's accurate analytic normals are reproduced exactly (verified byte-identical to a raw-normal render of an M10×1.5 thread) → striations gone.
  - **Flat meshes (imported STL, vertex normal == face normal):** the vertex-normal average equals the old face-normal average → behaviour unchanged, backward-compatible.
  - New `smoothInputNormalsPreserved` + `flatInputMatchesFaceNormalAverage` tests; updated the crease test to seed realistic per-face normals. 163 tests pass.

## [1.1.21] — 2026-06-20

### Added
- **Unlit / flat-colour display mode** (issue #77). New `DisplayMode.unlit` draws each body in its constant base colour with **no lighting, ambient, shadows, fresnel, curvature, or tone mapping** — so vivid, colour-coded **diagnostic / debug renders** stay faithful and distinguishable. Previously `OffscreenRenderer` `.shaded` ran every body through the full PBR path (hemisphere ambient + fresnel rim + curvature; ACES tone map on the interactive post-pass), which desaturated and hue-shifted saturated colours (a bright magenta read as green-ish).
  - `shaded_fragment` early-returns `bodyUniforms.color` when the new `Uniforms.unlit` flag is set; clip-plane discard and selection tint still apply.
  - Both `OffscreenRenderer` (`options.displayMode`) and `ViewportRenderer` (`controller.displayMode`) set the flag; `.unlit` routes through the shaded pipeline via `showsSurfaces == true`. The interactive SSAO / ACES tone-map post-pass is skipped for `.unlit` so it can never re-desaturate.
  - `Uniforms` gains a `uint unlit` field, kept in sync Swift↔Metal by repacking the existing 16-byte clip-pad tail (stride unchanged elsewhere).
- New `UnlitColorTests`: a magenta panel renders faithfully in `.unlit` (R≈255, G≈38, B≈217) and measurably more saturated than `.shaded`. 161 tests total.

## [1.1.20] — 2026-06-12

### Added
- **Tap-to-measure** (issue #68). `ViewportController.measurementMode` (`.distance` / `.angle` / `.radius`) now actually drives interaction: while a mode is active, taps on geometry accumulate world-space surface points and commit a `ViewportMeasurement` (rendered by the existing `MeasurementOverlay`). Previously the property was published but consumed by nothing, so setting it did nothing — it read like a feature that silently didn't work.
  - Point order per mode: `.distance` → start, end (2 taps); `.angle` → armA, vertex, armB (3 taps); `.radius` → center, edge (2 taps).
  - New `ViewportBody.worldHitPoint(ray:triangleIndex:)` reconstructs the picked surface point in world space, **respecting the body's `transform`**.
  - New controller surface: `pendingMeasurementPoints` (published, for in-progress feedback), `addMeasurementPoint(_:)`, `handleMeasurementPick(result:ndc:bodies:aspectRatio:)`, `cancelPendingMeasurement()`, `clearMeasurements()`, and `static pointCount(for:)`. Changing the mode clears in-progress points; taps register on `.face` picks only and don't disturb the selection stream.
  - `MeasurementMode` is now `Equatable`.
- New `MeasurementModeTests` (14). 160 tests total.

## [1.1.19] — 2026-06-11

### Fixed
- **`StandardView` side views were all the top view — Z-up rewrite.** Reported as "clicking anything on the view cube defaults to top". `StandardView` mixed a **Y-up, front-is-identity** convention with **Z-axis yaws**. This engine is **Z-up** (turntable orbits Z; the navigation cube's top face is +Z), so the identity look direction *is* −Z — and yawing about Z does nothing to a −Z look. The result: `.front` / `.back` / `.left` / `.right` all produced the identical top-down rotation, and `.top` looked along −Y.
  - Rewritten for Z-up: `.top` = identity; side views tilt onto the horizon (`rotX π/2` = front, look +Y, up +Z) then yaw about world Z; isometrics tilt 54.7356° from the zenith then yaw to the corner.
  - All ten views are now distinct, side views keep a level Z-up horizon, and the default isometric camera is a true three-face corner view (it was a tilted, front-ish two-face view).
  - Regression tests: per-view look axes, pairwise distinctness, level horizons, and cube face-centre hit-test round-trips at isometric. 146 tests.

## [1.1.18] — 2026-06-11

### Added
- **Zoom-at-cursor / zoom-at-fingers everywhere.** New `ViewportInputEvent` case **`.pinchAtChanged(scale:centerNDC:aspectRatio:)`** carries the gesture centre, and new `CameraController.zoomToward(factor:cursorNormalized:aspectRatio:)` (the scroll-zoom pivot-shift math generalised to any factor) keeps the world point under the fingers/cursor stationary. Both platforms' magnify gestures now route through it; scroll-wheel zoom already did.

### Fixed
- **Jumpy / oversensitive trackpad zoom.** `ScrollCaptureMTKView` fed raw `scrollingDeltaY` into a linear `1 + delta·k` factor. Precise devices (trackpads, Magic Mouse) report **pixel** deltas — ±60 per event during a flick, i.e. an 8× zoom from a single event. Precise deltas are now normalised (÷10) at the AppKit source, so one unit means the same zoom on every device.
- **Zoom was not smooth.** `scrollZoom` now uses an exponential mapping `exp(delta·k)` — smooth, symmetric (in and out cancel), and never non-positive.
- **Centre-locked pinch.** Trackpad/touch pinch dispatched a plain `.pinchChanged` → `zoom(factor:)` about the view centre, ignoring where the gesture actually was. Now routed through `.pinchAtChanged` (above).
- 142 tests.

## [1.1.17] — 2026-06-10

### Added
- **`GestureConfiguration.invertOrbitHorizontal` / `invertOrbitVertical`** — let a consumer flip either orbit axis independently (object-follows-finger vs. camera-orbits-object). Applied in `ViewportInputRouter` for both drag and inertia (`endDrag`).

### Fixed
- **Taps were being swallowed as micro-orbits**, making tap-to-select feel broken. The orbit gesture's `minimumDistance` was 1 pt, which caught the sub-pixel jitter of a tap, so `SpatialTapGesture` rarely fired. Raised to 8 pt, which cleanly separates a tap (select) from a drag (orbit).
- 142 tests.

## [1.1.16] — 2026-06-08

### Fixed
- **Navigation-cube drag direction** (follow-up to #60/v1.1.15). Dragging the cube orbited the camera the wrong way — v1.1.15 reused the viewport's grab-the-model sign, but the cube is a camera proxy, so it must orbit the camera *around* the model (opposite sign on both axes). Dragging the cube now spins the view the way the drag intends.

## [1.1.15] — 2026-06-08

### Changed
- **Navigation cube is now drag-to-orbit, with discoverable edge/corner targets** (follow-up to #60). Dragging the cube now orbits the camera (grab-and-spin, independent of the viewport's gesture-action mapping); a press that doesn't move past a small threshold is still treated as a tap that snaps to the region's view. The cube draws a 3×3 grid per visible face so the edge and corner hit zones are visible, and the overlay is larger (96 pt) so they're easier to hit on touch.
- The hit-test already resolved faces / edges / corners (verified by a new round-trip test under the isometric rotation); these changes make edges/corners practically reachable and add the expected CAD cube-drag interaction. 142 tests total.

## [1.1.14] — 2026-06-08

### Added
- **`ViewportBody.isPickable`** (issue #63, default `true`). A body can now be drawn but excluded from the GPU pick buffer, so always-on-top reference geometry (datum / ground planes, overlays) no longer steals face/edge/vertex picks from the geometry behind it. Gated alongside `isVisible` in every pick sub-pass — geometry, edge, arc, vertex, and the overlay pick pass — with the object index still advancing so remaining bodies keep stable pick IDs. Unlike `selectionFilter` (which rejects a pick *after* the GPU returns it), this stops the body from occluding the pick buffer at all, so the geometry behind it is actually sampled.
- New `PickabilityTests` (3). 141 tests total. Default `true` → no behaviour change for existing bodies.

## [1.1.13] — 2026-06-08

### Fixed
- **View-cube overlay now honours `ViewportConfiguration.viewCubePosition`** (issue #62). The overlay was hardcoded to bottom-trailing, so the cube couldn't be moved — a real problem on iPhone where a bottom sheet covers that corner. It now maps the `.topLeading` / `.topTrailing` / `.bottomLeading` / `.bottomTrailing` config to the overlay alignment (within the safe area), so a host can move the cube clear of other UI. Default stays bottom-trailing (no behaviour change).
- New `ViewCubePositionTests` (2). 138 tests total.

## [1.1.12] — 2026-06-08

### Added
- **Interactive 3D navigation cube** (issue #60) — a Shapr3D / Fusion-style `NavigationCubeView` replacing the orientation-gizmo `ViewCubeView` in the corner overlay. It renders a cube that tracks `cameraState.rotation`, with **clickable faces, edges, and corners** that animate to the matching plan / elevation / isometric view.
  - New `NavigationCube` — pure, SwiftUI-free projection + hit-testing. Taps are unprojected to a ray, intersected with the unit cube, and the frontmost surface point is classified into the 3×3-per-face grid → one of the 26 `ViewCubeRegion`s (faces / edges / corners). Robust on iOS (touch) and macOS (click + hover highlight).
  - New `ViewportController.goToRegion(_:duration:)` — animates to a region's orientation, preserving the current pivot / distance / projection.
  - `NavigationCube` / `NavigationCubeView` re-exported (`_NavigationCube` / `_NavigationCubeView`). `ViewCubeView` is retained (still re-exported) for source compatibility.
  - New `NavigationCubeTests` (5): region↔base-face mapping + 26-region lookup completeness, surface-point classification, ray-cube intersection, and end-to-end identity-rotation hit-testing (centre→face, edges, corners, miss). 136 tests total; cube rendering verified on the Vision Pro simulator.

## [1.1.11] — 2026-06-06

### Fixed
- **Z-fighting from a fixed near/far clip range** (issue #57). The renderers hard-coded `near = 0.01` / `far = 10000` (ratio 1e6), which collapses hyperbolic depth precision onto distant geometry — adjacent triangles on large / real-scale models (e.g. an mm-scale STL hundreds of units out) round to the same depth and flicker. Clip planes are now **scene-adaptive**: derived each frame from the camera distance and the visible scene's bounding radius (`CameraState.clipPlanes(sceneBounds:)`), keeping `far/near` ~1e3 at any model scale. Applied in both `ViewportRenderer` (cached per-body AABBs) and `OffscreenRenderer`. Empty scenes fall back to the old wide default. No consumer tuning required; no API change.
- New `ClipPlaneTests` (5) covering unit / mm-scale / camera-inside / tiny / huge cases (131 tests total). Live rendering verified unchanged on the Vision Pro simulator.

### Note
- Reversed-Z (the issue's "best for CAD" option) would push precision even further but requires flipping every depth state / clear / compare; scene-adaptive planes resolve the reported flicker with far less risk and are the change shipped here. The measurement-overlay projection in `MetalViewportView` keeps the wide range deliberately — near/far don't affect screen-space x/y, only depth.

## [1.1.10] — 2026-06-06

### Fixed
- **`OffscreenRenderer` now honours per-body `transform`** (issue #55). Headless renders previously drew every body at its local origin because the offscreen uniforms hard-coded `modelMatrix = identity` — so transformed / instanced / assembled bodies came out piled up. The shaded, transparent, point, and shadow passes now set `modelMatrix = body.transform`, and the shadow-frustum bounds use each body's *transformed* AABB so shadows follow the moved geometry. Matches `ViewportRenderer`. Identity-transform bodies are unchanged.
- New `OffscreenTransformTests` (2): a body translated out of frame disappears; a `+X` offset shifts its rendered centroid right (126 tests total).

## [1.1.9] — 2026-06-06

### Added
- **Per-body surface transparency** (issue #53, closes it). A body with `color.w` / `effectiveMaterial.opacity` < 1 now renders as a translucent surface compositing over the geometry behind it — enabling "focus one part, fade the rest" interactions.
  - Alpha blending (`.sourceAlpha` / `.oneMinusSourceAlpha`) enabled on all shaded pipelines (standard, tessellated, mesh-shader) in both `ViewportRenderer` and `OffscreenRenderer`. Opaque bodies (alpha = 1) are unaffected.
  - Translucent bodies are drawn in a dedicated pass **after** the opaque set, sorted **back-to-front** by camera distance, with depth **test on / write off** (new `transparentSurfaceDepthState`), so they composite correctly without occluding each other in depth. Opaque bodies stay fully z-correct among themselves.
  - Works headlessly in `OffscreenRenderer` (PNG) as well as live.
  - New `SurfaceTransparencyTests` — a differential GPU render (opaque vs translucent front panel) asserting the body behind shows through (124 tests total). Live opaque rendering verified unchanged on the Vision Pro simulator.

### Note
- The alpha plumbing already existed end-to-end (`shaded_fragment` outputs `bodyUniforms.color.a`); only blending + draw order were missing.

## [1.1.8] — 2026-06-06

### Added
- **Analytic arc picking** (follow-up to #48). `ViewportArc`s are now pickable: a hit reports `PickResult.kind == .edge` with `triangleIndex` = the arc's index in `ViewportBody.arcs`. The pick pass re-draws this frame's adaptively-sampled arc segments (reusing the display pass's buffer + ranges — no re-sampling) through a new `pick_arc` pipeline; because segment counts are per-frame adaptive, each arc is drawn separately and a `pick_arc_fragment` stamps the arc index (rather than `[[primitive_id]]`).
- Fixes a latent bug found while wiring this: the arc *display* pass set the model matrix once (identity) instead of per body, so arcs on a transformed body drew at the wrong place; now set per draw.
- New pick-decode contract test (123 total). Builds + runs on the Vision Pro simulator with the pick pass active.

### Note
- A body mixing polyline `edges` and `arcs` reports both as `kind == .edge`; `kind` alone can't disambiguate — prefer one edge representation per body.

## [1.1.7] — 2026-06-06

### Added
- **Analytic arc edges** (issue #48, part 3 — closes #48). New `ViewportArc` primitive (center / radius / in-plane basis / start+end angle) and `ViewportBody.arcs`. The renderer samples arcs to line segments **adaptively to their projected size each frame** (`ArcSampling.segmentCount`), so circular feature edges render smooth at any zoom, independent of mesh density — no consumer pre-faceting. Sampled once per frame into one reused buffer and drawn per body (inheriting transform / colour) through the existing wireframe pipeline. Re-exported as `_ViewportArc` / `_ArcSampling`.
- Demo shows a smooth analytic circle.

### Fixed
- **Arc-only / data-light bodies were dropped by the renderer.** `ensureBuffers` skipped any body with no vertex/edge/point buffer, so a body carrying only `arcs` never reached the draw passes. The guard now also admits bodies with arcs. (Surfaced by on-device verification on the Vision Pro simulator.)

### Tests
- New `ViewportArcTests` (6): arc evaluation, adaptive segment count (scaling, clamps, behind-camera fallback), body integration. 122 total green; arc rendering confirmed on the Vision Pro simulator.

With this, #48 is complete: `.cadHighQuality` adaptive surface tessellation (v1.1.5) + auto normal smoothing (v1.1.6) + analytic arc edges (v1.1.7).

## [1.1.6] — 2026-06-06

### Added
- **Renderer-side auto normal smoothing** (issue #48, part 2) — `ViewportConfiguration.autoSmoothNormals` (+ `normalSmoothingCreaseAngle`). When enabled, the renderer applies crease-aware `NormalSmoothing` to each body's mesh as its buffers are built, so meshes that arrive with flat / per-face normals (e.g. STL) can actually be rounded by `.enhanced` Phong tessellation — hard edges stay sharp via the crease angle. Computed once per body (generation-gated, cached), and the smoothed normals flow into the tessellation patch control points automatically (the patch builder reads the body vertex buffer).
- Enabled by default in `.cadHighQuality`. New tests: config wiring + crease preservation (116 total).
- README "Smooth Round Geometry" updated to point at `autoSmoothNormals`.

Analytic arc edges continue in #48 (part 3).

## [1.1.5] — 2026-06-06

### Added
- **`ViewportConfiguration.cadHighQuality` preset** (issue #48, part 1) — exposes the renderer's existing screen-space-adaptive PN-triangle (Phong) tessellation for smooth round geometry. Sets `renderingQuality = .enhanced` + `adaptiveTessellation` + a higher `tessellationMaxFactor`, so curved surfaces (cylinder / cone silhouettes, fillets) stay smooth at any zoom without the consumer pre-tessellating finely. The smoothness counterpart to `.performance`.
- **README "Smooth Round Geometry" section** — documents the surface-smoothness knobs (`renderingQuality`, `adaptiveTessellation`, `tessellationMaxFactor`, `NormalSmoothing`), the edge-sampling caveat, and the perf tradeoff.
- Config preset test (114 total).

Adaptive Phong tessellation already existed but was gated behind `.enhanced` (off by default); this makes it discoverable. Auto-smoothing flat input normals and analytic arc edges continue in #48.

## [1.1.4] — 2026-06-05

### Added
- **`GestureConfiguration.visionOS` preset** (issue #36, Phase 2) — a spatial-input starting point for windowed / volumetric visionOS. Keeps the touch-style mapping (single pinch-drag orbits; two-handed pinch/twist zoom/roll) and raises inertia damping for more predictable settling with indirect (pinch + look) input. Re-exported via `_GestureConfiguration`. The demo adopts it automatically on visionOS.
  - New preset test (113 total). Builds + runs on the Vision Pro simulator.

> The exact sensitivities are a starting point: indirect spatial input feels different from a touchscreen, so final tuning — and richer `SpatialEventGesture` integration — is best done on Vision Pro hardware. Tracked in #36 (Phase 2 refinement); immersive / XR is Phase 3.

## [1.1.3] — 2026-06-05

### Changed
- **Reduced per-body CPU overhead in the main draw pass** (issue #42, part 3) — closes #42. Each visible body's GPU buffers and stable pick index are now resolved **once per frame** into a single list that the main geometry pass iterates, instead of re-filtering `bodies` and re-hashing the `String`-keyed `bodyBufferCache[body.id]` on the pass. Frustum culling moved inline on that list using the cached local AABB, dropping the separate per-frame `Set<String>` and its extra per-body hash. No render or API change (verified unchanged on the Vision Pro simulator); 112 tests green.

The remaining larger lever for extreme body counts — merging many small static bodies — is consumer-side and documented in the README "Performance & Scaling" section.

## [1.1.2] — 2026-06-05

### Added
- **Per-body frustum culling** (issue #42, part 2) — the main lever for large scenes. Bodies whose world-space bounds fall entirely outside the camera are skipped in the main geometry pass, so cost scales with what's *on screen* rather than total body count.
  - New `Frustum` (Gribb–Hartmann plane extraction, Metal `[0,1]` depth) with a conservative AABB `intersects(_:)`, and `BoundingBox.transformed(by:)` for world-space bounds (identity-transform fast path).
  - Per-body local AABBs are computed once and cached in the renderer's buffer cache (no per-frame vertex rescans); the culled set is built once per frame.
  - Pick-ID indices stay stable (culled bodies still advance the object index). The shadow pass is **not** camera-culled (off-screen casters can shadow visible geometry); bodies with no bounding box are never culled.
  - New `ViewportConfiguration.enableFrustumCulling` (default `true` — off-screen bodies aren't visible anyway; set `false` to opt out).
  - New `Frustum`/`BoundingBox.transformed` tests (8 → 112 total). Verified rendering unchanged on the Vision Pro simulator.

Per-body CPU overhead reduction continues in #42 (part 3).

## [1.1.1] — 2026-06-05

### Added
- **`ViewportConfiguration.performance` preset** (issue #42, part 1) — a discoverable fast path for large / many-body scenes on mobile. Disables the per-frame whole-scene passes that dominate cost on big models: directional shadow map, SSAO, MSAA (sample count 1), and silhouettes. Replaces hand-assembling those levers.
- **README "Performance & Scaling" section** — guidance on the two cost sources (per-frame passes vs per-body CPU overhead), batching many small static bodies into shared-material `ViewportBody`s (keeping sub-component picking via `faceIndices`), and recommended body counts.
- New `ViewportConfigurationTests` (2 tests → 104 total).

Renderer-side scaling (frustum culling, reduced per-body overhead) continues in #42.

## [1.1.0] — 2026-06-05

### Added
- **visionOS platform support (windowed / shared space)** — Phases 0+1 of #36. The viewport now builds and runs on visionOS, rendering through the existing UIKit `MTKView` + SwiftUI gesture path in a window / volume. Verified end-to-end on the Apple Vision Pro simulator (visionOS 26.5).
  - `Package.swift` declares `.visionOS(.v1)` (matching the OCCTSwift / OCCTSwiftTools ecosystem; the library uses no visionOS-2-only APIs).
  - `MetalViewRepresentable` and the `MetalViewportView` gesture / two-finger-pan code are gated `#if os(iOS) || os(visionOS)` (shared UIKit).
  - Point→pixel scale for picking is derived from the renderer's actual drawable size (new `ViewportRenderer.lastDrawableSize`) instead of `UIScreen.main` (unavailable on visionOS) / `NSScreen.main` — more correct on all platforms and removes the screen-API dependency.
  - Demo (`Examples/MetalDemo`) gains a visionOS target / `OCCTSwiftMetalDemo_visionOS` scheme.
  - No behaviour change on iOS / macOS; 102 tests green.
  - Follow-ups tracked in #36: spatial-input polish (Phase 2), immersive / XR (Phase 3).

> First minor bump in the 1.x line: a new platform is a capability expansion rather than a purely additive API, so it gets a MINOR rather than the usual PATCH.

## [1.0.8] — 2026-06-05

### Added
- **Portable input-event model** (issue #35, completing the layer). A source-neutral event type plus a single observable dispatch entry, so synthetic / XR / test input can drive the camera without any AppKit / UIKit type.
  - **`ViewportInputEvent`** — `Sendable` / `Equatable` enum (drag, two-finger pan, pinch, rotate, scroll, tap) with raw deltas. Re-exported as `_ViewportInputEvent`.
  - **`ViewportController.dispatch(_:)`** — the single interpretation entry point. It owns gesture-action resolution, the orbit X-axis inversion, and the drag-to-zoom curve; the platform layer is now a thin native→event adapter. macOS resolves drag actions via modifiers (`dragAction(for:)`); iOS via `singleFingerDrag` (both config fields preserved — no behaviour change).
  - **`ViewportController.onInputEvent`** — observation hook for the whole event stream (drives the demo's input inspector; useful for debugging / HUDs).
  - iOS + macOS gesture, scroll, and tap handlers rerouted through `dispatch`; behaviour preserved (Views keep delta math + dynamic-pivot scheduling).
  - New `ViewportInputRouterTests` (8 tests → 102 total, all green). iOS (arm64) + macOS demo builds verified.

### Demo
- **Input inspector** overlay (sidebar → Debug → "Input event inspector") showing the live `ViewportInputEvent` stream — for on-device verification of gesture interpretation.

### Fixed
- **Two-finger rotate (roll) never fired on iOS / macOS trackpad.** Pinch and rotate were attached as separate `.gesture()` modifiers, which SwiftUI treats as mutually exclusive, so pinch always won. Both two-finger continuous gestures are now `.simultaneousGesture`, so pinch + rotate coexist. (Pre-existing bug, surfaced by on-device verification of #35.)

### Note
- This closes the #35 follow-up. The shipped seam is what #36 (visionOS/XR) builds on: XR / synthetic input produces `ViewportInputEvent`s and calls `dispatch(_:)` directly.

## [1.0.7] — 2026-06-05

### Added
- **Portable input-interpretation seam** (issue #35, first increment) — an `Aspect_VKey` analogue decoupling gesture interpretation from `NSEvent` / `UIEvent`.
  - **`ViewportModifierKeys`** — a `Sendable` `OptionSet` (`.shift` / `.control` / `.option` / `.command`) with bridging initialisers from `NSEvent.ModifierFlags` (AppKit) and `UIKeyModifierFlags` (UIKit). Re-exported as `_ViewportModifierKeys`.
  - **`GestureConfiguration.dragAction(for:)`** — resolves a drag's `GestureAction` from modifier keys, preserving the historical priority (command → shift → option → unmodified).
  - The macOS drag handler now bridges native flags into `ViewportModifierKeys` and calls the resolver instead of branching on `NSEvent` inline; a stray debug `print` was removed. Behaviour is unchanged.
  - New `InputAbstractionTests` (7 tests → 94 total, all green).

### Note
- This is the modifier/key portion of #35. A full portable pointer/scroll/pinch event model remains; #35 stays open to track it. This seam is the foundation the visionOS work (#36) builds on.

## [1.0.6] — 2026-06-05

### Added
- **Screen-space HUD overlays** (issue #34) — the `Graphic3d_TransMode` analogue: orientation-only overlays pinned to viewport corners, distinct from the world-space axes/grid. Implemented as SwiftUI overlays (the ViewCube pattern), no extra Metal pass.
  - **`OrientationGnomon`** — top-leading corner gnomon drawing the world X/Y/Z axes (red/green/blue) under the current camera rotation; back-to-front depth sorted. Re-exported as `_OrientationGnomon`.
  - **`ScaleBarView`** — bottom-leading scale bar reporting the world length of a ~100-point span at the camera's focus (pivot) depth. Re-exported as `_ScaleBarView`.
  - **`CameraState.worldUnitsPerPoint(viewportHeightPoints:)`** — unified perspective (`2·distance·tan(fov/2)`) + orthographic (`orthographicScale`) world-units-per-point.
  - **`ScaleBarMetrics`** — snaps the represented length to a nice 1/2/5×10ⁿ value, recomputes the bar's point length, and formats an optional unit label. Re-exported as `_ScaleBarMetrics`.
  - **Config:** `ViewportConfiguration.showOrientationGnomon` / `showScaleBar` / `scaleBarUnitLabel` (all default off / empty → source-compatible), mirrored by `ViewportController.showOrientationGnomon` / `showScaleBar` published toggles.
  - New `HUDOverlayTests` (10 tests → 87 total, all green). Additive, no API break (PATCH).
  - Note: for perspective cameras the scale bar is exact only at the pivot depth (scale varies with depth); orthographic is exact everywhere.

## [1.0.5] — 2026-06-05

### Added
- **Selection filter chains** (issue #33). A composable `SelectionFilter` predicate over `PickResult`, the OCCTSwiftViewport analogue of OCCT's `SelectMgr_Filter`. Lets consumers constrain what the user-geometry pick stream accepts.
  - `SelectionFilter` is a `Sendable` wrapper over `@Sendable (PickResult) -> Bool`, exposing `matches(_:)` and `callAsFunction`. Re-exported as `_SelectionFilter`.
  - Built-ins: `.all` / `.nothing`, `.kind(_)` / `.kinds(_)` / `.faces` / `.edges` / `.vertices`, `.layer(_)`, `.bodyIDs(_)` / `.excludingBodyIDs(_)`, `.bodyIndices(_)`.
  - Composition: `.and(_)`, `.or(_)`, `.negated`, and chain combinators `.all(of:)` (AND) / `.any(of:)` (OR).
  - `ViewportController.selectionFilter: SelectionFilter?` — applied in `handlePick` to the user-geometry stream. A pick that fails the filter is treated as a miss (clears `pickResult`), since GPU picking resolves a single primitive per pixel with no alternate candidate to fall through to. Widget-layer picks bypass the filter (that stream is owned by an external consumer, e.g. OCCTSwiftAIS manipulators).
  - New `SelectionFilterTests` (13 tests). No public API break — additive (PATCH).
  - Builds on the face/edge/vertex pick discrimination shipped in v0.55.0.
  - Note: depth/distance filtering is intentionally absent — the GPU `PickResult` carries no depth value; use the CPU `SceneRaycast` path for distance-aware filtering.

## [1.0.4] — 2026-05-26

### Fixed
- **Package-level dependency cycle** (issue #32). OCCTSwiftViewport's manifest declared a dependency on OCCTSwiftTools (used only by the demo executable), while OCCTSwiftTools depends back on OCCTSwiftViewport — a cycle that broke `swift build` on a fresh checkout whenever the working-copy directory wasn't named exactly `OCCTSwiftViewport` (SwiftPM resolved a stale 0.55.3 copy and failed). The demo moved into its own standalone package at `Examples/MetalDemo` (takes Viewport via `path: "../.."`). The published OCCTSwiftViewport package now has **zero external dependencies**; the root `Package.resolved` was removed. Library consumers were never affected (SwiftPM prunes the demo-only Tools dep). `project.yml` and `scripts/overnight-stress.sh` updated to the new demo path.

## [1.0.3] — 2026-05-21

### Fixed
- **`quantize()` traps on out-of-range / non-finite vertex coords** (issue #30, PR #31). `NormalSmoothing.quantize` now drops non-finite coords (→0) and clamps into the Int32 range (limit `2e9`, *not* `Float(Int32.max)` which rounds up to 2³¹ and traps) before the trapping `Int32(_: Float)` init. Previously any vertex coord beyond ±21,474.8 model units, or `NaN`/`±inf`, `fatalError`'d on every body load via `CADFileLoader.loadFromManifest`. Only affects the welding key — clamped extremes simply don't weld. Added `NormalSmoothingTests` (3 tests). Source/binary compatible with 1.0.2.

## [1.0.2] — 2026-05-09

### Added
- **Point-cloud rendering pipeline** (issue #28, PR #29). New `visiblePointPipeline` in both `ViewportRenderer` and `OffscreenRenderer`.
  - `BodyPrimitiveKind` enum (`.mesh` / `.point` / `.wire`, named to avoid colliding with the pick-side `PrimitiveKind`).
  - `ViewportBody.primitiveKind` / `pointRadius` / `vertexColors` (all defaulted → source-compatible); `boundingBox` falls back to `vertices`.
  - World-radius → screen-pixels via `pxPerWorldFactor / clipPosition.w` (unified perspective + ortho), `[[point_size]]` clamped to `[1, 64]`, premultiplied-alpha blending. Mesh + wireframe paths skip `.point` bodies.
  - New `ViewportPointCloudRenderingTests` (4 tests).

## [1.0.1] — 2026-05-09

### Changed
- Docs polish + UX smoke coverage. README adds an ecosystem-map cross-link; `CHANGELOG.md` moved into `docs/` with the README link updated; `PBR_UPGRADE_PLAN.md` removed (shipped in 0.50.0); `DemoSmokeTests` now covers the v0.168 / v0.169 / v1.0 demo buttons. No library API changes.

## [1.0.0] — 2026-05-08

### Changed
- **SemVer-stable graduation** (issue #21), aligning with the OCCTSwift v1.0 family pin to OCCT 8.0.0 GA (released 2026-05-07). Demo deps bumped: OCCTSwift `from: 1.0.1`, OCCTSwiftTools `from: 1.0.0` (transitively OCCTSwiftIO 1.0.0). The viewport library itself has no OCCTSwift dependency — the bump only affects the demo + `project.yml`.
- Demo `v0.130 PointSetLib` block excised (API removed in OCCT 8.0.0 GA, no replacement). Added a `v1RootNodesAndEdgeRegularity` demo showing `NodeKind.product/occurrence` and the consolidated `setEdgeRegularity(edge, face1, face2, continuity)`.

## [0.55.3] — 2026-05-07

### Added
- **Headless measurement overlay in `OffscreenRenderer`** (issue #26). Measurement annotations now composite into offscreen renders without an on-screen `MTKView`, so server-side / snapshot pipelines get the same dimension overlays as the interactive viewport.

## [0.55.2] — 2026-05-04

### Fixed
- **xcodebuild conflicting-identity crash for downstream consumers** (issue #27). The demo target's `OCCTSwiftTools` dep is now a versioned remote URL (`from: "0.4.1"`) instead of `.package(path: "../OCCTSwiftTools")`. Pure-SPM (`swift build` / `swift test`) tolerated the path identity, but xcodebuild's SPM integration treated the path-identity and URL-identity as distinct packages with the same name and crashed in `IDESPMWorkspaceDelegate.registerDependencyFileReferences` whenever a downstream consumer (e.g. a private repository) also declared `OCCTSwiftTools` as a remote dep. Closes the option-(c) workaround that landed with #22 in v0.51.0; consumers can now adopt anything from `v0.51.0` onward in xcodeproj-based projects.

`project.yml` updated in lockstep so the regenerated Xcode project also pulls OCCTSwiftTools by URL.

## [0.55.1] — 2026-05-03

### Added

- **Per-triangle highlight overlay** (issue #25). Replaces the "cheap-route" overlay-body pattern OCCTSwiftAIS v0.1 used for face highlighting.
  - `ViewportBody.triangleStyles: [TriangleStyle]` — empty by default, no behavioural change. When populated (`count == indices.count / 3`), the renderer composites each non-zero-alpha entry over the base shading at that triangle.
  - `TriangleStyle` is a single `SIMD4<Float>` color (16 bytes per triangle). `TriangleStyle.none` and the zero-alpha default skip the highlight pass for that triangle.
  - New render pass between the shaded pass and the selection-outline pass. `MTLRenderPipelineState` (`triangle_highlight`) + `highlight_vertex` / `highlight_fragment` MSL shaders. Depth state is `.lessEqual` + write disabled, so identical-position highlights win the depth tie without disturbing depth state for subsequent passes.
  - Per-body `triangleStyleBuffer: MTLBuffer?` cached alongside the existing vertex / index / edge buffers; built only when `triangleStyles` is populated, nil otherwise. The fragment shader indexes by `[[primitive_id]]`.

### Why this beats the v0.1 cheap route

- **No silhouette flicker.** Identical geometry depth-tests cleanly with `.lessEqual` instead of needing the bbox-diagonal nudge.
- **No vertex-data churn.** Selection / hover state changes flip per-triangle alpha; no overlay body to spawn / kill on every selection change.
- **No body-count blow-up.** Style buffer scales with triangle count, not selection count.
- **Hover + multi-select for free.** Per-triangle style means hover at low alpha and primary selection at higher alpha can coexist without spawning N overlay bodies.

### Driver

OCCTSwiftAIS v0.6+ will adopt this and drop its `makeFaceOverlay(...)` cheap-route helper. Body-level selection still routes through `viewport.selectedBodyIDs` (already works).

### References

- [Issue #25](https://github.com/gsdali/OCCTSwiftViewport/issues/25)
- [OCCTSwiftAIS SPEC.md §"Hover / highlight rendering"](https://github.com/gsdali/OCCTSwiftAIS/blob/main/SPEC.md#hover--highlight-rendering)

## [0.55.0] — 2026-05-03

### Added
- **Edge / vertex picking** for OCCTSwiftAIS v0.3 (issue #24). The single GPU pick pass now resolves to face / edge / vertex via a 2-bit kind tag in the high bits of the pick raw value, so consumers get a uniform pick API across all three sub-shapes.
  - `ViewportBody` gains:
    - `edgeIndices: [Int32]` — per-line-segment source-edge index, parallel to the line primitives in `edges` flattened. Empty by default → body is not edge-pickable.
    - `vertices: [SIMD3<Float>]` — point list rendered as point sprites (8×8 px) for vertex picking. Empty by default → body is not vertex-pickable.
    - `vertexIndices: [Int32]` — per-point source-vertex index. Empty defaults to identity.
  - `PickResult.kind: PrimitiveKind` (`.face` / `.edge` / `.vertex`). New `PrimitiveKind` enum re-exported from the module.
  - Pick encoding: bits 0-15 objectIndex (unchanged), bits 16-29 primitiveID (14 bits, masked everywhere it's emitted — including the existing `pick_fragment` and `tessellated_pick_fragment`), bits 30-31 kind. `triangleIndex` keeps its name and now carries the primitive index for whatever kind matched.
  - New `pick_line_fragment`, `pick_point_vertex`, `pick_point_fragment` shaders; new `pickLinePipeline` + `pickPointPipeline` + `pickEdgeOrPointDepthState` (`.lessEqual`) so edges/vertices coplanar with a face win the pick over the face.
  - 8 new `PickResultTests` pin the encoding contract that AIS will rely on.

## [0.54.0] — 2026-05-03

### Changed
- **Bumped OCCTSwift dep to `from: "0.169.0"`** (was 0.168.0). v0.169 extends the `ImportProgress` channel to three more long-running operations: `Shape.meshWithProgress(linearDeflection:angularDeflection:progress:)`, `Exporter.writeSTEP(shape:to:progress:)` / `writeIGES(shape:to:progress:)`, and `Document.writeSTEP(to:progress:)`. New `Exporter.ExportError.cancelled` case.

### Added
- **v0.169 Mesh Progress demo** (`v169MeshProgress`): builds a sphere, runs `meshWithProgress` at fine deflection (4 progress callbacks observed end-to-end), then runs again with a cancel-after-first observer to verify `ImportError.cancelled`.
- **v0.169 Export Progress demo** (`v169ExportProgress`): builds a torus, runs `Exporter.writeSTEP` (7 callbacks), `Exporter.writeIGES` (3 callbacks), and `Document.writeSTEP` (7 callbacks) each with a recording observer, plus a STEP export with cancel-after-first that verifies `ExportError.cancelled`.

Both demos wired into the OCCT 8 sub-group of `SpikeView` and into the headless `--test-all-demos` runner (201 demos total).

## [0.53.0] — 2026-05-03

### Changed
- **Bumped OCCTSwift dep to `from: "0.168.0"`** (was 0.165.0). Pulls in:
  - v0.166.0 / v0.166.1 — Swift Package Index metadata + platform-plan docs (no API change).
  - v0.167.0 — visionOS + tvOS xcframework slices (no API change).
  - v0.168.0 — `ImportProgress` protocol + cooperative cancellation for `Shape.loadSTEP` / `loadIGES` / `loadIGESRobust` and `Document.load` / `loadSTEP`.

### Added
- **v0.168 Import Progress demo** in `OCCT8Gallery` (`v168ImportProgress`). Writes a small fused box+cylinder STEP, then re-loads three times: with a recording observer (75 progress callbacks at last run), with an observer that requests cancellation after the first callback (catches `ImportError.cancelled`), and with `progress: nil` to confirm source-compat. Wired into the OCCT 8 sub-group in `SpikeView` and into the headless `--test-all-demos` runner.

## [0.52.0] — 2026-05-03

### Added
- **Renderer-side support for OCCTSwiftAIS manipulator widgets** (issue #23):
  - `ViewportBody.renderLayer: RenderLayer` (`.geometry` / `.overlay`). Overlay bodies are drawn after the selection outline with `depthCompareFunction = .always`, so manipulator arrows remain grabbable even when occluded by their target body. Overlay bodies are also rendered into the pick texture with always-pass depth.
  - `ViewportBody.pickLayer: PickLayer` (`.userGeometry` / `.widget`). `ViewportController.pickResult` now exposes only user-geometry picks; `ViewportController.widgetPickResult` (new) carries widget-layer picks. A single GPU pick pass populates both via the body's layer. Adds `onWidgetPick` callback and `clearWidgetPick()`.
  - `ViewportBody.transform: simd_float4x4`. Drives the per-body model matrix in the main, shadow, pick, and selection-outline passes — manipulator drags can now move a body without re-uploading vertex data.
  - `PickResult.pickLayer` field; the existing `init(rawValue:indexMap:)` gains an optional `layerMap:` parameter (existing call sites stay source-compatible).

## [0.51.0] — 2026-05-03

### Removed (breaking)
- **`OCCTSwiftTools` library product** has been extracted to its own repository: <https://github.com/gsdali/OCCTSwiftTools>. Consumers depending on the viewport's `OCCTSwiftTools` product must migrate to the standalone package (`>= 0.1.0`). This unblocks SwiftPM target-name uniqueness and lets OCCTSwiftTools tag its v0.1.0 release.
  - Removed sources: `BodyUtilities.swift`, `CADFileLoader.swift`, `CurveConverter.swift`, `ExportManager.swift`, `ScriptManifest.swift`, `SurfaceConverter.swift`, `WireConverter.swift` (already mirrored in the standalone repo).

### Changed
- `OCCTSwiftMetalDemo` (executable, dev aid only — not a library product) now depends on the external `OCCTSwiftTools` package via a local path dep (`../OCCTSwiftTools`) so the demo continues to build during the transition. This will be switched to a versioned remote dep once `OCCTSwiftTools v0.1.0` is published.

## [0.26.0] — 2026-02-15

### Added
- **Annotation Gallery** (`AnnotationGallery.swift`): Demonstrates OCCTSwift AIS annotation features — dimension measurements, text labels, and colored point clouds.
  - Length dimensions (point-to-point) with rendered dimension geometry (extension lines, markers)
  - Radius & diameter dimensions on cylinders and spheres
  - Angle dimensions between edges and from three-point configurations
  - Text labels at 3D positions with marker spheres and leader lines
  - Colored point cloud (50 points, spherical distribution, height-colored)
- Sidebar section: **Annotation Demos**

## [0.25.0] — 2026-02-15

### Added
- **Naming Gallery** (`NamingGallery.swift`): Demonstrates OCCTSwift TNaming — topological naming history tracking on XDE documents.
  - Primitive history: creates a box, records it as a primitive, queries stored/current shape and naming history
  - Modification tracking: box → filleted box, records both steps, shows old (dim) vs new (shaded) with history
  - Forward/backward tracing: box − cylinder boolean, traces the naming graph in both directions
  - Named selection persistence: selects a face by name and resolves it back from the naming graph
- Sidebar section: **Naming Demos**

## [0.24.0] — 2026-02-15

### Added
- **Medial Axis Gallery** (`MedialAxisGallery.swift`): Computes and visualizes the Voronoi skeleton (medial axis) of planar shapes using OCCTSwift `MedialAxis` (BRepMAT2d).
  - Rectangle skeleton with inscribed circle node markers
  - L-shaped profile showing branching skeleton topology
  - Thickness map with arcs colored red (thin) to blue (thick) by wall distance
  - Custom T-profile skeleton with node/arc statistics
  - `computeForShape(_:)` API for use with STEP face selection
- Sidebar section: **Medial Axis Demos**

## [0.23.0] — 2026-02-15

### Added
- **Projection Gallery** (`ProjectionGallery.swift`): Projects 3D curves and points onto parametric surfaces using OCCTSwift `Surface.projectCurve3D`, `projectCurveSegments`, and `projectPoint`.
  - Curve on cylinder (diagonal line → helix on surface)
  - Curve on sphere (tilted circle → geodesic-like projection)
  - Composite projection with multi-segment UV coloring
  - Point projection with 20 scattered points, distance-colored lines (green=close, red=far)
- **Plate Gallery** (`PlateGallery.swift`): Creates and deforms plate surfaces using OCCTSwift `Surface.plateThrough`, `nlPlateDeformed` (G0), and `nlPlateDeformedG1` (G1).
  - Plate from scattered 3D points (terrain-like)
  - G0 position-constrained deformation (flat → curved)
  - G1 tangent-controlled deformation with direction arrows
- Sidebar sections: **Projection Demos**, **Plate Demos**

## [0.22.0] — 2026-02-15

### Added
- **Sweep Gallery** (`SweepGallery.swift`): Variable-section pipe sweeps using OCCTSwift `LawFunction` and `Shape.pipeShellWithLaw`.
  - Constant pipe (uniform cross-section)
  - Linear taper (narrowing from start to end)
  - S-curve sweep (smooth bulge)
  - Interpolated sweep (custom varying profile)
  - Each demo includes a 2D law function plot and spine wireframe overlay
- **GD&T display**: When STEP files with PMI data are loaded, dimensions, geometric tolerances, and datums are extracted and shown in a new **GD&T** sidebar section.

### Changed
- `CADLoadResult` now includes `dimensions: [DimensionInfo]`, `geomTolerances: [GeomToleranceInfo]`, and `datums: [DatumInfo]` arrays extracted from STEP documents via `Document.dimensions`, `Document.geomTolerances`, `Document.datums`.

## [0.21.0] — 2026-02-15

### Added
- **Surface Gallery** (`SurfaceGallery.swift`): Interactive surface demos using OCCTSwift `Surface` class.
  - Analytic surfaces: plane, cylinder, cone, sphere, torus (arranged in a row, trimmed, as UV grids)
  - Swept surfaces: extrusion along direction, revolution around axis
  - Freeform surfaces: 4×4 Bezier patch with control net overlay, 3×3 Bezier patch
  - Pipe surfaces: circular and elliptical cross-section pipes along curved spines
  - Iso-curves: U-iso (red) and V-iso (cyan) parameter curves highlighted on a Bezier surface
- Sidebar section: **Surface Demos**

## [0.20.0] — 2026-02-15

### Added
- **Curve3D Gallery** (`Curve3DGallery.swift`): 3D curve demos using OCCTSwift `Curve3D` class.
  - 3D curve showcase: line, circle, arc, ellipse, BSpline, Bezier in 3D space
  - Helix & spirals: helical interpolation, conical spiral, reversed + trimmed curves
  - Curvature combs: perpendicular comb teeth proportional to local curvature, with tip envelope
  - BSpline fitting: noisy point cloud with fitted curve (blue) vs exact interpolation (green)
- Sidebar section: **Curve3D Demos**

## [0.19.0] — 2026-02-15

### Added
- **3D geometry analysis in selection panel**: Selecting a face or edge on STEP geometry now shows rich property data in the selection info panel.
  - **Face selection**: surface type (Plane, Cylinder, BSpline, etc.), area, UV bounds, Gaussian curvature, mean curvature at the hit point
  - **Edge selection**: curve type (Line, Circle, BSpline, etc.), length, parameter bounds, curvature, projection distance at the hit point
- **Curvature direction overlays**: Toggleable overlays rendered at the selected point.
  - Faces: principal curvature directions (cyan kMin, magenta kMax) and surface normal (blue)
  - Edges: tangent direction (green), normal direction (blue), center of curvature (orange sphere + gray connector line)
- **Proximity detection**: "Check Proximity" button in the new **Analysis** sidebar section. When 2+ shapes are loaded, finds closest face pairs between shape 0 and shape 1, highlights them in color, and reports self-intersection status.
- Sidebar section: **Analysis** (curvature overlay toggle + proximity check)

## [0.18.0] — 2025-12-30

### Added
- Multi-format import (STEP, STL, OBJ) with face/edge/vertex selection
- Export to OBJ and PLY formats
- Shape healing operations (sew, upgrade, direct faces, convert to BSpline)
- Point classification (inside/outside/on boundary)

## [0.17.0] — 2025-12-30

### Added
- Curve2D gallery with showcase, intersections, hatching, and Gcc demos

## [0.16.0] — 2025-12-30

### Added
- STEP file import with face/edge/vertex selection
