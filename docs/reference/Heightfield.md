---
title: Heightfield
parent: API Reference
---

# Heightfield

A **dynamic heightfield surface**: a grid of cell heights with a per-cell attribute and optional id,
drawn as a displaced surface and edited in place by rectangle, at interactive rates, on grids of
millions of cells. The primitive is generic: a height grid, an 8-bit attribute that picks a colour
from a 256-entry ramp, and an integer id per cell that a pick returns.

Entry points: build a [`Heightfield`](#heightfield-1), attach it with
[`ViewportBody.heightfield`](#viewportbodyheightfield), change it with
[`replace(region:heights:attributes:ids:)`](#replaceregionheightsattributesids), and read a pick
from [`PickResult.heightfield`](#pickresultheightfield). To make the surface read as the top of a
solid block, give it a [`HeightfieldSkirt`](#heightfieldskirt). For a footprint that is not a full
rectangle, leave cells [empty](#empty-cells).

## Topics
- [Heightfield](#heightfield-1) · [HeightfieldRegion](#heightfieldregion) · [HeightfieldHit](#heightfieldhit) · [HeightfieldPrecision](#heightfieldprecision) · [HeightfieldSkirt](#heightfieldskirt) · [HeightfieldPart](#heightfieldpart) · [HeightfieldError](#heightfielderror)
- [ViewportBody.heightfield](#viewportbodyheightfield) · [PickResult.heightfield](#pickresultheightfield) · [heightfieldMeshCellPixels](#heightfieldmeshcellpixels) · [heightfieldLatticePixels](#heightfieldlatticepixels) · [ViewportController.refinePick](#viewportcontrollerrefinepick)
- [How it is drawn](#how-it-is-drawn) · [The skirt](#the-skirt) · [Empty cells](#empty-cells) · [The wireframe lattice](#the-wireframe-lattice) · [Trade-offs](#trade-offs) · [Limits](#limits-and-failure) · [What is supported](#what-is-supported) · [Cost](#cost)

---

## Heightfield

`public final class Heightfield: @unchecked Sendable`

A handle, not a value. The body that references it never changes when the field does: each renderer
remembers the version of the field it last drew and uploads only the 64 x 64-cell tiles edited
since. The same handle can be drawn by any number of renderers (a live viewport and an offscreen
renderer, say) and each converges on its own.

Heights are body-local Z. Cell `(i, j)` occupies `origin + (i, j) * cellSize` to one cell further.
The surface passes through the cell **centres** (one vertex per cell), so the drawn mesh spans half
a cell inside that rectangle on every side. `localBounds` is the full rectangle, so it is half a
cell loose.

### `init(width:height:origin:cellSize:initialHeight:precision:tracksIDs:skirt:) throws`

```swift
init(
    width: Int, height: Int, origin: SIMD2<Float> = .zero, cellSize: SIMD2<Float> = SIMD2(1, 1),
    initialHeight: Float = 0, precision: HeightfieldPrecision = .float32, tracksIDs: Bool = false,
    skirt: HeightfieldSkirt? = nil
) throws
```

Every cell at `initialHeight`, attribute 0, id 0. Throws a [`HeightfieldError`](#heightfielderror)
before allocating anything when a side is under 2 or over
[`maximumDimension`](#static-let-maximumdimension), or the cell size is not finite and positive.

```swift
let field = try Heightfield(width: 2000, height: 2000, cellSize: SIMD2(0.5, 0.5), initialHeight: 20)
```

### `init(width:height:origin:cellSize:heights:attributes:ids:precision:tracksIDs:skirt:) throws`

Row-major arrays, row 0 first. `attributes` and `ids` default to 0; passing `ids` implies
`tracksIDs`. `skirt` is as above: `nil`, the sheet alone, by default. Throws `HeightfieldError.countMismatch` for an array that does not hold
`width * height` values, and the same size and cell-size errors as above.

### Static values

| Name | Value |
|------|-------|
| `rampSize` | 256 |
| `maximumDimension` | 16,321 |
| `defaultMeshCellPixels` | 4 |
| `meshCellPixelsRange` | `1...32` |
| `defaultLatticePixels` | 16 |
| `latticePixelsRange` | `1...256` |
| `emptyHeight` | `Float.nan`: the height of a cell with [no surface](#empty-cells). |

#### `static let maximumDimension`

The most cells a side can have. The GPU height texture is padded to whole 64-cell tiles plus one,
and a Metal texture is at most 16,384 texels wide, which allows 16,321 cells (16,320 quads). A
larger field throws at creation, never at draw time. Memory is the other limit; see
[Limits](#limits-and-failure).

### Properties

| Property | Meaning |
|----------|---------|
| `width`, `height` | Cells along X and Y. |
| `origin`, `cellSize` | Body-local XY of the corner of cell (0, 0), and the size of one cell. |
| `precision` | GPU storage precision of the heights. The CPU mirror is always 32-bit. |
| `tracksIDs` | Whether the field keeps an id per cell. |
| `version` | Incremented by every `replace`, ramp change and change of `skirt`. |
| `heightRange` | The lowest and highest height held, [empty cells](#empty-cells) apart; see [the running range](#heightrange-and-recomputeheightrange). |
| `boundsVersion` | Bumped whenever `localBounds` changes: when `heightRange` does, and when `skirt` is added, removed or given another `baseHeight`. |
| `localBounds` | Footprint by `heightRange` (and, with a `skirt`, down or up to its `baseHeight`), in body space. |
| `skirt` | The [side walls and base](#heightfieldskirt) drawn around the field; `nil` (the default) is the sheet alone. Settable at any time. |
| `ramp` | The 256-entry colour ramp (`SIMD4<Float>`), in `rampColorSpace`. Entry 0 is never used. |
| `rampColorSpace` | `.sRGB` (default) or `.linear`. |

Changing `ramp` or `rampColorSpace` replaces a 4 KB buffer and uploads no height data.

### `replace(region:heights:attributes:ids:)`

```swift
func replace(
    region: HeightfieldRegion, heights: [Float], attributes: [UInt8]? = nil, ids: [UInt32]? = nil)
```

Replaces a rectangle of cells in place. `heights` is row-major with `region.width` values per row;
`attributes` and `ids` are the same shape, and `nil` leaves that channel as it was (`ids` is ignored
unless `tracksIDs`). A region that reaches past the field is clipped. A count that does not match
the region is a programmer error and traps.

The call copies the rows into the CPU mirror and logs the rectangle. A live view draws it at its
next refresh with nothing else to call
([Drawing only on changes](Views.md#drawing-only-on-changes)). The GPU upload happens at the next
draw, **per tile**, however many edits piled up: 200 overlapping edits of one region upload each
touched tile once. A renderer that skipped frames, or fell more than 4,096 edits behind, uploads
what it needs (or, past the log, the whole field once) and still matches.

```swift
field.replace(
    region: HeightfieldRegion(x: 600, y: 480, width: 130, height: 120),
    heights: newHeights,                                   // 130 * 120 values
    attributes: [UInt8](repeating: 3, count: 130 * 120),   // colour them from the ramp
    ids: [UInt32](repeating: eventID, count: 130 * 120))
```

`replace` runs on the caller's thread under a lock and is safe from any thread. On an M4 in a release
build, 200 regions of 130 x 120 cells (3.1 million cells) take 0.9 to 1.8 ms, 5 to 9 microseconds each.
That is for rows in which every new height is finite, which `replace` copies whole after one scan
for their range. A row that holds an [empty](#empty-cells) height, or that replaces one, is tested
cell by cell, which is several times slower (see [Cost](#cost)).

### `heightRange` and `recomputeHeightRange()`

`heightRange` is over the cells that hold a surface ([empty cells](#empty-cells) are left out; `0...0`
while the field has never held one). It is a **running** range: it grows with every edit and never
shrinks on its own. After an
edit that lowers the surface it can exceed the true extremes, so `localBounds` (the camera fit, the
clip-plane fit, tile culling, the ray march's early-out) is slightly conservative. It never changes
the picture or a pick. Tracking exact extremes under region edits would cost a rescan of every
touched tile on each `replace`, which is the update path's limiter.

Call `recomputeHeightRange()` when the slack matters (after a bulk lowering, or between playback
passes). It is O(cells), makes the range exact, and bumps `boundsVersion` only if the range changed.
Caches of the body's bounds (`PivotStrategy`, the overlay bounds, the renderers) key on that version,
so they re-measure.

### `sample(x:y:)`

```swift
func sample(x: Int, y: Int) -> (height: Float, attribute: UInt8, id: UInt32?)?
```

The cell's current contents from the CPU mirror, or `nil` outside the field. An
[empty cell](#empty-cells) is inside the field: its `height` is the non-finite value written.

### `cell(atLocal:)`

```swift
func cell(atLocal point: SIMD2<Float>) -> SIMD2<Int>?
```

The cell containing a body-local XY point, or `nil` outside the field.

### `raycast(origin:direction:maxDistance:)`

```swift
func raycast(origin: SIMD3<Float>, direction: SIMD3<Float>, maxDistance: Float = .infinity)
    -> (distance: Float, cell: SIMD2<Int>)?
```

The first hit of a **body-local** ray on the full-resolution surface. It walks the quads the ray's XY
projection crosses (Amanatides and Woo), skips a quad whose corner heights the ray passes clear of,
and tests the two triangles the renderer draws per quad. It is exact at any level of detail, one
step per quad crossed (about 75 microseconds for a grazing ray across 2,000 cells in a debug build),
and it matches a brute-force test of every quad. It passes through the quads an
[empty cell](#empty-cells) takes away. `direction` need not be unit length; the distance
is in its units. `SceneRaycast` uses it for a heightfield body, so the dynamic pivot and
focus-on-point work on one. It is the sheet alone, and unchanged by the skirt. For a field with a
[skirt](#heightfieldskirt) `SceneRaycast` uses an internal ray test that also hits the walls and the
base, in every display mode, as it hits a mesh's faces in `.wireframe`; `refinePick` and tap-to-measure
use it when the pick landed on a wall or the base, and this method when it landed on the sheet.

---

## HeightfieldRegion

`public struct HeightfieldRegion: Sendable, Hashable`

`x`, `y` (the first cell) and `width`, `height` (the extent), all `Int`; `cellCount` and `isEmpty`.

## HeightfieldHit

`public struct HeightfieldHit: Sendable, Hashable`

The cell a pick landed on and what it held when the pick was decoded (never an
[empty cell](#empty-cells)): `cell` (`SIMD2<Int>`),
`cellIndex` (`y * width + x`, also `PickResult.triangleIndex`), `height`, `attribute` and `id`
(`UInt32?`, `nil` unless the field tracks ids), and `part` ([`HeightfieldPart`](#heightfieldpart): the
sheet, a skirt wall or the skirt's base; `.top` for a field with no skirt). For a wall pick `cell` is
the edge cell beside the hit, and for a base pick the cell above it.

## HeightfieldPrecision

`public enum HeightfieldPrecision: Sendable, Hashable`: `.float32` (the default, an `r32Float`
texture) or `.float16` (`r16Float`: half the height memory and upload, 11 bits of mantissa). Where
the platform cannot write half floats (Intel Macs, which have no `Float16` in Swift) `.float16`
falls back to `.float32`; `HeightfieldGPU.storageFormat(for:supportsHalf:)` is that decision.

## HeightfieldSkirt

`public struct HeightfieldSkirt: Sendable, Hashable`

The side walls and base that make a field read as the top of a **solid block** (#277): a wall hangs
from each of the field's four edges, from the edge cells' heights down to `baseHeight`, and the base
closes the underside. It is off by default, set on the field (`Heightfield.skirt`, or the `skirt:`
parameter of either `init`), and a field without one draws, shadows and picks exactly as it did
before the skirt existed. With [empty cells](#empty-cells) a wall also hangs round every edge of the
drawn surface and the base lies under the drawn surface only.

```swift
public var baseHeight: Float          // body-local Z the walls reach down to and the base lies at
public var drawsBase: Bool            // true by default; false leaves the block open underneath
public var color: SIMD4<Float>?       // the walls' and base's own colour, as `ViewportBody.color`; nil = the body's
public init(baseHeight: Float, drawsBase: Bool = true, color: SIMD4<Float>? = nil)
```

```swift
let field = try Heightfield(width: 2000, height: 2000, initialHeight: 20,
                            skirt: HeightfieldSkirt(baseHeight: 0))

// Later, with no rebuild and no upload:
field.skirt = HeightfieldSkirt(baseHeight: -5, color: SIMD4(0.45, 0.3, 0.2, 1))   // a deeper block, brown sides
field.skirt = nil                                                                  // the sheet alone again
```

`baseHeight` should lie below the field's heights. Where an edge cell is at or below it that part of the
wall has no height: the wall collapses to a line, it does not turn inside out. Setting a `baseHeight`
that is not finite, in the initializer or later, traps. `color`'s alpha is ignored: the body's opacity
applies to the whole block. See [The skirt](#the-skirt) for how it is drawn, picked and measured.

## HeightfieldPart

`public enum HeightfieldPart: Sendable, Hashable`: `.top` (the sheet), `.wall` (a side wall of the
skirt) or `.base` (its base). `HeightfieldHit.part` says which a pick landed on.

## HeightfieldError

`public enum HeightfieldError: Error, Sendable, Hashable, CustomStringConvertible`

| Case | When |
|------|------|
| `sizeTooSmall(width:height:)` | A side under 2 cells: a surface needs at least one quad. |
| `sizeExceedsMaximum(width:height:maximum:)` | A side over `Heightfield.maximumDimension`. |
| `countMismatch(name:expected:actual:)` | `heights`, `attributes` or `ids` not `width * height` long. |
| `invalidCellSize(_:)` | A cell size that is not finite and positive on both axes. |

---

## ViewportBody.heightfield

```swift
var heightfield: Heightfield? { get set }
```

Also an `init` parameter (`heightfield:`), `nil` by default. A body with a heightfield **draws and is
bounded by the field alone**: its `vertexData`, `edges`, `arcs` and the like are ignored. `color`,
`material` (so opacity), `transform`, `isVisible`, `isPickable`, `renderLayer` and `pickLayer` apply
as for a mesh. Assigning a different handle takes a fresh `generation`; editing the field does not
(it changes `boundsKey`, which every bounds cache keys on, so a cached bounding box never goes stale).

```swift
let body = ViewportBody(
    id: "stock", vertexData: [], indices: [], edges: [],
    color: SIMD4(0.7, 0.72, 0.75, 1), heightfield: field)
```

## PickResult.heightfield

```swift
let heightfield: HeightfieldHit?
```

For a pick of a heightfield body, the cell with its height, attribute and id; `nil` for every other
pick. The result is an ordinary `.face` pick: `triangleIndex` is the cell index. Height, attribute
and id are read from the CPU mirror when the pick is **decoded**, so they are the values at the pick,
not at the frame that was drawn. Offscreen picks (`OffscreenRenderer.performPick`,
`renderPickMap`) carry it too.

With a [skirt](#heightfieldskirt) a tap on a wall or the base is the same `.face` pick of the same body,
with `PickResult.heightfield` set and `part` `.wall` or `.base`; `cell` is the edge cell beside the wall hit
or the cell above the base hit, and `triangleIndex` is its index. A consumer that only wants taps on the
top tests `hit.part == .top`.

The GPU pick hits the surface **as drawn**, which at a coarse level of detail is the min-lowered
surface, so an oblique pick can land cells from the true one (measured: a median of 1 cell at the
natural level on smooth ground, and tens of cells beside a 30-unit step at 57 degrees off vertical;
a top-down pick is exact at every level). [`refinePick`](#viewportcontrollerrefinepick) makes it
exact.

In `.wireframe` the surface is not drawn, so it is not picked either: the **lattice lines** are
(see [the wireframe lattice](#the-wireframe-lattice)). A pixel on a line returns the same `.face`
pick with the cell under it; a pixel between lines returns `nil`, as a mesh in `.wireframe` picks
at its edges and not its faces. `PickResult.heightfield` is set, and `refinePick` still makes the
cell exact.

In `.shadedWithEdges` the lattice is drawn over the surface, but it is not stamped on its own: the
surface already is, and writes the same cell under a line as the line's own stamp would. A pixel on
a line and a pixel between lines both give the surface pick, the `.face` with the cell under it and
`PickResult.heightfield` set. (A mesh's edges are picked as `.edge`s there; a heightfield has no edge
primitive for a line to report.)

With `PickingConfiguration.followsDisplayMode` off (`OffscreenRenderOptions.pickFollowsDisplayMode`
offscreen) the surface is picked in every display mode, `.wireframe` included, between the lines as
well as on them: a heightfield carries a surface, and the lattice lines are part of it. The lattice
pick is then not written. Nothing is drawn differently.

## heightfieldMeshCellPixels

```swift
ViewportConfiguration.heightfieldMeshCellPixels: Float   // default 4
OffscreenRenderOptions.heightfieldMeshCellPixels: Float  // default 4; init(matching:) copies it
```

The widest a mesh cell may appear on screen. Each tile is drawn at the coarsest level of detail whose
cell is no wider than this. **Documented range `1...32`** (clamped when drawn); the sensible range is
3 to 8.

- **4 (the default)** is the balanced setting: about 4.3 ms of GPU time for a 2000 x 2000 field on an
  M4 at 1668 x 1194 with 4x MSAA.
- **2 is a cost cliff**: about four times the 4 px cost (17 to 19 ms against 4.2 to 4.4 ms), because tiles
  become 1.7 million triangles of one to two pixels each, which MSAA 4 and a lit fragment make expensive.
  MSAA 1 at 2 px is about 10 ms. Pay it only where a cell-exact silhouette matters.
- 8 costs about 2.1 ms.
- **On an iPad the default was expensive.** On an iPad Pro (M2) rendering 2732 x 2048 with 4x MSAA,
  4 px cost about 20 ms, which misses 60 fps. 6 px cost about 5.8 ms, and 4 px with MSAA 1 about
  5.9 ms. 2 px was a 132 ms cliff there. These were measured before #297 and have not been re-measured.
  The default is the same on every platform (4); set `heightfieldMeshCellPixels` (or the MSAA sample
  count) for the device. 5 px has not been measured.

An older GPU will have its cliff elsewhere; the M4 numbers are in [Cost](#cost), and the iPad
numbers are in [Cost on an iPad](#cost-on-an-ipad).

## heightfieldLatticePixels

```swift
ViewportConfiguration.heightfieldLatticePixels: Float   // default 16
OffscreenRenderOptions.heightfieldLatticePixels: Float  // default 16; init(matching:) copies it
```

How far apart the lines of the [lattice](#the-wireframe-lattice) (`.wireframe`, and `.shadedWithEdges`
over the surface) are on screen, in drawable pixels. Each tile's lines are the smallest power-of-two number of cells apart that spans at
least this many pixels, so the pitch of a line is between this value and twice it. **Documented range
`1...256`** (clamped when drawn). A value at or below the mesh cell
([`heightfieldMeshCellPixels`](#heightfieldmeshcellpixels), 4 px) draws one line per mesh cell, the
true wireframe of what the GPU draws; at the default 4 px mesh cell that is a dense hatch (about 2 to 4
pixels apart), which fades out where lines come closer than 3 pixels. It has no effect in any display
mode but those two.

## ViewportController.refinePick

```swift
func refinePick(_ result: PickResult?, ndc: SIMD2<Float>, bodies: [ViewportBody]) -> PickResult?
```

Re-casts the camera ray through `ndc` against the picked field's full-resolution heights with
`Heightfield.raycast` (microseconds) and returns the result with `heightfield` and `triangleIndex`
set to the cell the ray really enters. A result that is not a heightfield pick, or whose ray misses
the field (a pick a few pixels off its silhouette), comes back unchanged.

For a field with a skirt, a pick that landed on a wall or the base is refined against the sheet, the walls
and the base, nearest hit first, and the refined result keeps the part it hit. A pick that landed on the
sheet is refined on the sheet alone: the skirt is picked only in the display modes that draw it, so in
`.wireframe` the ray from a camera below the block does not stop at the base, which is not drawn.

`MetalViewportView` applies it to every tap before `handlePick(result:ndc:)`, so
`controller.pickResult?.heightfield` and `onPick` are exact at every level of detail. Call it
yourself for a pick you take with `ViewportRenderer.performPick` and route elsewhere. A **region
pick** has no single ray: it reports the cell of the drawn surface under each pixel.

---

## How it is drawn

- **Tiles.** The field is 64 x 64-cell tiles, drawn instanced, one indexed draw per level of detail
  present (at most 7) per pass. There is no vertex buffer: positions come from `[[vertex_id]]` and
  the tile's `[[instance_id]]`.
- **Displacement.** One shader function (`hfDisplace`) reads the height texture with integer fetches,
  and every pass's vertex function calls it, so the shaded, shadow, depth and pick passes agree to the
  bit (tested: 65,536 of 65,536 depth values identical, seams and forced levels included).
- **Level of detail.** The CPU picks each tile's level from its projected cell width and the
  [mesh cell target](#heightfieldmeshcellpixels): stride 1, 2, 4 ... 64 cells. The height texture is
  mipmapped and level L holds a **min pyramid** (built by a compute kernel, only over the tiles an edit
  touched): texel `k` is the minimum height of the cells it covers, so pits, slots and steps survive at
  a distance.
- **No cracks.** An edge vertex of a finer tile that is not a vertex of the coarser neighbour
  interpolates between the coarser tile's edge vertices, and a tile corner takes the coarsest level of
  the four tiles meeting there; both tiles compute the same value. A test renders a 2000 x 2000 field at three levels from below the
  sheet, where a gap shows the background, and finds no hole (a one-off control with the snapping
  disabled in the shader found 391).
- **Shading.** Normals come from central differences on the full-resolution heights (so shading and
  the colour boundary are exact within one texel at any level). Attribute 0 shades with the body's
  material; any other value replaces the albedo with the ramp entry. Lighting, shadows, IBL, tone
  mapping and section planes are the mesh path's, through a shared fragment body.
- **Skirt.** Optional side walls and a base, drawn from the same height texture by entry points of their
  own after the sheet's tiles; see [The skirt](#the-skirt). A field with none draws nothing of it.
- **Updates.** Edits are logged. Each renderer, once per frame, coalesces the log into dirty tiles,
  copies those runs from the CPU mirror into a staging buffer and blits them into the private
  textures at the head of the frame's command buffer. The CPU never writes a texture the GPU may be
  reading, whatever the frames in flight, and an edit made before a frame is in that frame.
- **Staging memory.** An upload of up to 1 MB (51 tiles of `.float32` heights) is staged in a buffer
  from a pool the field keeps, which holds at most 2 MB between frames. A larger upload gets a buffer
  of its own that is freed when its command buffer completes (#340). The first draw is the main
  case: it stages the whole field, 5 bytes a cell (76 MB for 4000 x 4000), which a field used to
  hold for life. A host that stages over 1 MB frame after frame (one that replaces the whole field
  every frame, say) would then allocate every frame. So a large upload that comes within three
  updates of the one before starts a run: its buffer is kept and reused, and freed at the fourth
  update with no large upload, or when the body is hidden or removed. An update is one `render`,
  `renderPickMap` or live frame of that renderer, which is why the run allows a gap. A view that
  [draws only on changes](Views.md#drawing-only-on-changes) and goes idle straight after such a run
  holds the buffer until it has drawn those four frames.

## The skirt

A [`HeightfieldSkirt`](#heightfieldskirt) turns the sheet into the top of a block: walls down from the
edge cells to `baseHeight`, and a base (#277). It is off by default.

**How the walls are built.** A wall is not geometry the CPU builds. For each planned tile that lies on
an edge of the field the renderer draws one instanced strip of `2 (n + 1)` vertices (`n = 64 >> level`
quads): the top vertices are what `hfDisplace` returns for the sheet's own edge vertices of that tile at
that level, and the bottom vertices are those same positions dropped to `min(baseHeight, top)`. The
consequences are the point of the design:

- **No rebuild.** The walls read the sheet's height texture, so `replace(region:...)` moves them with the
  next frame and `ViewportBody.generation` does not change. Changing `baseHeight` or the colour uploads
  nothing at all.
- **No gap at any level of detail.** A wall's top is the sheet's edge, computed by the same function from
  the same texture at the tile's own level, with the same crack-free snapping at tile corners, so a coarse
  tile's wall meets its sheet exactly and neighbouring walls meet at shared corners. The tests render a
  2000 x 2000 field at three levels of detail and look for a hole between the sheet and the wall; they
  fail if the wall reads another level or a stale height (see [Cost](#cost-of-the-skirt)).
- **Few vertices.** A tile on an edge of the field adds one wall strip of `2 (n + 1)` vertices to the
  sheet's `(n + 1)^2`, and the base is 6.

The base is one quad over the sheet's footprint (cell centre to cell centre), at `baseHeight`, wound to
face down. A field with [empty cells](#empty-cells) builds its walls and base differently.

**Why separate entry points.** The skirt has its own vertex functions and its own shaded and pick fragment
functions; the sheet's functions are not branched on a flag. A branch added to the lattice shader moved
`.wireframe` pixels by a rounding (about 200 pixels of a 1024 x 1024 frame, #273), and a field with no
skirt must draw as it did, so it does: the frames and pick maps of 38 scenes (every display mode,
shadows, translucency, selection, a section plane, live and offscreen) hash identically on the commit
before the skirt and on this one, in the default and the native Swift build, and the skirt's pipelines
are not compiled until a field has a skirt.

**Where it is drawn.** Wherever the sheet is, in both renderers, through the shared encoders:

| Pass | Skirt |
|------|-------|
| Shaded | The body's material with a flat outward normal on each wall and the base, or the skirt's own colour. No ramp colour: the ramp is the sheet's. The far-facing triangles are left out where nothing can show through them ([below](#culling-the-far-faces)). |
| Shadows | Walls and base cast shadows. The shaded, shadow and depth draws take their positions from the one function, and a test compares their depths. Every triangle is drawn. |
| SSAO and silhouettes | In the depth prepass: the block is outlined and occludes as a mesh does. The far-facing triangles are left out as in the shaded pass. |
| Selection | Tinted, and in the selection mask, so the outline ring goes round the block. |
| Section planes | Clipped per fragment like the sheet, and the tile cull boxes reach down to the base so a tile whose wall is in view is not culled. |
| Translucency, `.xray` | The block is closed, so it is drawn as a translucent mesh is: far-facing parts first, then the near ones, so a near wall composites over a far one. A field with no skirt is still the one draw. |
| Picking | See below. |
| Overlay layer | As the sheet. |

**Picking.** The GPU pick writes the cell index of what is under the pixel and, in the two bits above
it, which part: the sheet, a wall or the base (a field has at most 16,321 x 16,321 cells, under 2^28,
so the cell index never reaches them). The decoded `PickResult` is a `.face` pick of the same body with
[`HeightfieldHit.part`](#heightfieldpart) set; for a wall `cell` is the edge cell beside the hit and for
the base the cell above it. On the CPU, at full resolution, the dynamic pivot and `SceneRaycast` test
the walls and base as well as the sheet, in every display mode (as a mesh's faces are tested in
`.wireframe`). [`refinePick`](#viewportcontrollerrefinepick) and tap-to-measure test them only when
the GPU pick landed on a wall or the base; a pick that landed on the sheet is refined on the sheet
alone, so in `.wireframe`, where no skirt is drawn or picked, a tap on a lattice line is not stolen by
a wall or the base that is not drawn.

The CPU ray tests the walls and the base from either side, as `SceneRaycast` tests a mesh's triangles
(it does not tell a front face from a back one), so a ray from inside the block meets the inside of a
wall, and the dynamic pivot there is on that wall as it would be on a mesh's. A region pick, plain or
nearest-first (`performRegionPick(pixelRect:)`, `performRegionPick(pixelRect:around:)`), returns each
wall cell and base cell it covers as a `.face` primitive with `PickResult.heightfield.part` set, ordered
by distance like any other primitive. `ViewportController.pickableKinds`, changed live, applies to the
skirt at the next drawn frame: without `.face` the walls and the base pick as a miss and still hide
whatever is behind them, as the sheet does.

**Bounds.** `localBounds` reaches down (or up) to `baseHeight`, `boundsVersion` changes when the base
height or the skirt's presence does, so every cached bounding box (`PivotStrategy`, the controller's
overlay bounds, the renderers, camera fit and the shadow volume) re-measures. `generation` never changes.

**Display modes.** The skirt belongs to the surface: it is drawn in every mode that draws the surface
(`.shaded`, `.shadedWithEdges`, `.flat`, `.unlit`, `.xray`) and not in `.wireframe`, which draws a lattice and
no surface. The lattice, in `.wireframe` and in `.shadedWithEdges`, is the sheet's only: the walls and the
base carry no lattice lines.

**What a coarse level shows.** The sheet at a coarse level is the minimum over its window, so the wall's top
is too: raising a single row of edge cells above its neighbours shows at level 0 only, and lowering it
shows at every level. Edit a band of edge rows (the cut of a tool is one) and the wall follows at any level.

### Culling the far faces

The skirt winds counter-clockwise seen from outside, as a mesh does, and is drawn with no face culling,
so a far-facing wall or the base is shaded behind the sheet and then covered by it. On a 2000 x 2000 field
on an M4 a skirt drawn that way costs 0.25 to 0.8 ms at the default settings, most of it the base (#284,
see [Cost of the skirt](#cost-of-the-skirt)). In the **opaque shaded pass** and the **SSAO and silhouette
depth prepass** the far-facing triangles are now left out (a `MTLCullMode` chosen per body and frame, by
`HeightfieldSkirtCulling.farFaceCull`) wherever nothing can show through them.

A field with a skirt that draws its base is a closed block, and seen from outside a closed surface hides
every far-facing triangle behind a nearer, camera-facing one: a ray that reaches a far-facing triangle was inside the
block just before, so it entered through a nearer face first. Not drawing those triangles changes
nothing the pass would have kept, as long as all of these hold, which the planner checks every frame from
the matrices it plans with:

| Condition | Where it fails, every triangle is drawn |
|-----------|------------------------------------------|
| The skirt draws its base (`drawsBase`). | With no base the block is open underneath, and a camera below it sees the inner faces of the walls through the opening (#322). |
| No section plane is active. | A plane that cuts the block removes the sheet or a wall in front of the inner faces, and they show. Any active plane counts: the rule does not measure whether it cuts this block. |
| The block's box lies wholly beyond the near plane. | A camera inside the block, or an orthographic near plane through it, starts rays inside the block, which see the inner side of the base and the walls. A camera just over the terrain with the near plane through the box of the block counts too. |
| The base is below the lowest height of the sheet by more than a thousandth of the field's longer side (more than that plus what half precision loses, for `.float16`, and for `.float16` heights within &plusmn;65,000). | A base above the sheet is a lid that shows from outside, and one that close can win a depth test against the sheet. The margin is a conservative figure, not derived from the depth buffer's precision; if it is too small the worst case is culling a base that was z-fighting with the sheet. |
| The draw is the opaque pass over the sheet. | A translucent block (`opacity < 1`, `.xray`) shows its inner faces through the near ones and is drawn far-facing first as before. The overlay layer draws with always-pass depth, so draw order is what shows and the base, drawn after the sheet, would be on top of it. `.wireframe` draws no skirt. |

A block with no base is therefore drawn whole in every frame, from every side, with or without
[empty cells](#empty-cells). From above its inner faces are hidden and could be left out; the rule does
not look at where the camera is for this.

The shadow pass and the pick pass draw every triangle, and so does the selection mask. The shadow pass
does not cull at all (#209: a sheet casts a shadow whichever way it faces, and a mirroring transform
reverses the winding), and the argument above would need the light's near plane tested as the camera's
is; a pick stamp is a different question from a drawn pixel. Neither was measured. The skirt winds the
other way under a mirroring transform, and the mode follows
(`ViewportRenderer.translucentCullOrder(for:)`).

**What it changes in a frame.** Every pixel that shows the sheet or a camera-facing wall is the same,
bit for bit; where a section plane cuts the block, the camera is inside it or the block is translucent
or an overlay, the whole frame is. What can differ is a pixel or a sample on the silhouette of the block.
In exact arithmetic the base's four edges are the bottom edges of the walls, but the rasteriser snaps the
base's two long edges and the walls' many short ones to its sub-pixel grid separately, so the base used
to cover a pixel centre just outside the walls about once in a thousand silhouette pixels. With the far
faces left out that pixel is background. Against `main` before this change, of 54 frames of 160 x 160
pixels seen from outside (a flat block and smooth hills, perspective and orthographic, from above, the
side and below, in both renderers) 38 are identical and 16 differ in one or two pixels, 20 in all, each
within two pixels of the silhouette; the 34 frames with a section plane through the block, a camera inside
it, a translucent block, an overlay block or `.xray`, and the 2 pick maps, are identical byte for byte
(`HeightfieldSkirtCullingFramesTests` writes the frames, to compare two builds;
`HeightfieldSkirtCullingTests` allows 16 pixels a frame and none further than two from the
silhouette). A hairline crack in the sheet, if there were one, would no longer show the base through
it.

Those 54 frames were a flat block at 1 and 4 samples and smooth hills at 4: other scenes did not repeat
from one render to the next while lit surfaces were blended. Opaque frames repeat since #297 (see
[Frames that repeat](Rendering.md#frames-that-repeat)). On an M4, smooth hills and hills with cell-scale
noise of up to 2, 10 and 30 units, in `.shaded`, `.shadedWithEdges` and `.flat`, at 1 and 4 samples, from
nine cameras in both renderers, gave the same bytes in every one of 16,848 repeated renders, and
`HeightfieldSkirtCullingTests` now compares hills at one sample and noisy hills as well. Measured again
on current code, with both policies in one build, the 54 frames give the same counts (38 identical, 16
differing, 20 pixels in all); 54 more, of hills at one sample and noisy hills, give 40 identical and 14
differing, 16 pixels in all, none more than two pixels from the silhouette.

### Decisions

- **Where the configuration lives, and whether the base can move.** On the field, not the body:
  `Heightfield.skirt`, set at creation or any time later. The field is the handle that already carries
  everything edited in place (heights, the ramp), and the renderers' per-field state (the uploaded
  texture, the tile plan, the bounds) is keyed to it, so the skirt is read where those are and a change
  needs no new body value. The base can move at any time: moving `baseHeight` uploads nothing, and bumps
  `boundsVersion` so the caches that measure the body re-measure; `generation` never changes.
  *Rejected:* a property of `ViewportBody`, a value copied around the app, which the renderers would
  have to compare against their per-field state every frame and whose `boundsKey` would have to carry
  the base; and an immutable `baseHeight` fixed at creation, which saves the renderers nothing (the base
  is a uniform) and would make a deeper block a rebuild of the field.
- **What a wall pick reports.** The same `.face` pick of the body, `PickResult.heightfield` set with
  `part` `.wall` or `.base`, `cell` the edge cell beside it (the cell above for the base). *Rejected:* new
  `PrimitiveKind` cases, which are source-breaking for every exhaustive `switch` over the public enum and
  would make `pickableKinds` and the display-mode stamp rules treat a wall as something other than a face
  of the body; no pick on a wall, which loses taps on the sides of the block and tap-to-measure on them;
  and a wall reported as a sheet cell with no flag, which a consumer cannot tell from a tap on the top.
- **Wireframe, the lattice over the surface, and X-ray.** `.wireframe` draws no skirt (it draws no
  surface); `.shadedWithEdges` draws the skirt shaded with the lattice on the sheet only; `.xray` draws a
  translucent block. *Rejected:* lattice lines on the walls, which would need the wall's vertical and
  along-the-edge pitch and a second lattice draw for a feature the sheet's lattice (lines of constant grid
  position) does not define on a vertical face; and an outline of the block in `.wireframe`, which would
  have no edge geometry to come from (a field has none).
- **Which modes draw the base.** Every mode that draws the surface, `.xray` included, under the one rule
  `DisplayMode.showsSurfaces`, so the block is closed or open the same way everywhere and
  `drawsBase = false` is the one switch for an open block. *Rejected:* the base in opaque modes only, so
  that the X-ray view shows no plane at the bottom of the block; it would make the same field a different
  shape in two modes.
- **Leaving the far faces out, not the base alone.** Both of the skirt's draws in the opaque shaded pass
  and the depth prepass cull the far-facing triangles, walls included, where the closed-block argument
  holds ([above](#culling-the-far-faces)). *Rejected:* skipping only the base: the two far walls are
  part of the walls' cost (0.01 to 0.13 ms of 0.19 to 0.31) and the same argument covers them, so a
  base-only rule would leave about a sixth of the saving. *Rejected:* a switch to turn it off on
  `HeightfieldSkirt`: it changes no visible pixel but a few at the silhouette, and a test hook
  (`SkirtCullingPolicy`, internal) is enough to measure it.
- **A block with no base is drawn whole from every side** (#322). *Rejected:* leaving the far faces out
  where the camera cannot see up into the opening (a perspective eye above the base plane, or an
  orthographic view that does not look up), which would keep the saving for the usual view. It is a second
  test, with a case for each projection, for what the two far walls cost: 0.01 to 0.13 ms on a 2000 x 2000
  field (see [Cost of the skirt](#cost-of-the-skirt)).
- **The test is the block's box against the near plane, not the eye against the box.** A camera outside
  the box can still have the near plane through the block (a camera close to a corner, or an
  orthographic camera whose near plane is behind the block's near side); the eight corners tested in
  clip space cover those and the perspective and orthographic cases alike, and decline a little more
  often than an exact test would, which only draws the triangles as before. *Rejected:* the eye's
  position (wrong for orthographic cameras and near planes inside the block).
- **A section plane of any kind declines it.** The tile planner does not know whether a plane cuts the
  block, and one that clips only the sheet's far corner is rare; testing it would be a second box test
  for a case that already draws correctly. *Rejected:* testing each plane against the block.
- **The shadow pass and the pick pass are unchanged.** The shadow pass already does not cull (#209) and
  its near plane is the light's; the pick pass is where a missed stamp would change a result, not a
  pixel, and neither was measured.

## Empty cells

A field need not fill its rectangle (#298). A cell whose height is **not finite** holds no surface:
write [`Heightfield.emptyHeight`](#static-values) (`Float.nan`; an infinity means the same) through
either `init` or [`replace`](#replaceregionheightsattributesids), and write a number there to put the
surface back.

```swift
// A disc of stock in a square grid.
var heights = [Float](repeating: Heightfield.emptyHeight, count: 512 * 512)
for y in 0..<512 {
    for x in 0..<512 where simd_length(SIMD2(Float(x), Float(y)) - 255.5) <= 256 {
        heights[y * 512 + x] = 20
    }
}
let field = try Heightfield(width: 512, height: 512, heights: heights,
                            skirt: HeightfieldSkirt(baseHeight: 0))

// Later, cut a hole through it.
let hole = HeightfieldRegion(x: 200, y: 200, width: 40, height: 40)
field.replace(region: hole,
              heights: [Float](repeating: Heightfield.emptyHeight, count: hole.cellCount))
```

**Why a reserved height and not a mask.** Every `replace` already passes heights, so holes open and
close with the call that exists, one value per cell, with no second channel that could disagree with
the first (a cell marked present with no height, or the reverse) and no extra memory. A non-finite
height had no meaning before: it spoiled `heightRange` and drew garbage.

**What is drawn.** The surface passes through cell centres, and a quad of it (between four
neighbouring centres) is drawn when **all four** cells hold a surface. So an empty cell is treated as a
cell outside the field is, and a rectangle of present cells draws, picks and ray-casts as a field of
that size would. It follows that:

- one empty cell opens a hole **two cells across** (the four quads that touch its centre), and a hole of
  `n` empty cells in a row is `n + 1` cells across;
- a strip or an island of present cells **one cell wide draws nothing**, since no quad has four present
  corners. Make a feature that must be seen at least two cells wide.

**Every consumer.**

| Consumer | With empty cells |
|----------|------------------|
| Shaded, flat, unlit, x-ray, translucent | The quads with an empty corner are not drawn. A cell beside a hole takes its normal from the sides that hold a surface, as a cell on the field's edge does. |
| Shadows, SSAO and silhouette depth, selection mask | The same triangles, so light falls through a hole and the outline goes round it. |
| GPU pick, region picks | Nothing is picked in a hole (whatever is behind it is). A pick never returns an empty cell, also when the cell was emptied after the picked frame was drawn. |
| `raycast`, `SceneRaycast`, pivot, `refinePick`, tap-to-measure | The ray passes through a hole, and with a skirt hits its walls. |
| Skirt walls | Round every edge of the drawn surface, holes included. |
| Skirt base | Under the drawn quads only, so a hole goes through the block. |
| Min pyramid | An empty cell is stored as `+infinity`, which a minimum passes over. |
| Levels of detail | See below. |
| Lattice (`.wireframe`, `.shadedWithEdges`) | On the drawn surface only, at the tile's spacing. The edge of a hole has no line of its own (as a mesh's opening would), so in `.wireframe`, where the lines are coarser than a small hole, the hole shows only as far as lines pass it. One difference from a tile with no hole: with a spacing of 128 cells or more, the half of a line that lies beyond a tile's high border is left out in the tiles drawn as patches, so such a line is half as wide there. |
| Height range, bounds | Over the present cells. A field with none has no bounds (`ViewportBody.boundingBox` is `nil`). The XY extent of `localBounds` is still the whole grid. |

**Levels of detail.** A coarse level would span a hole with one quad, or drop surface whole. So a draw
tile (64 x 64 quads) with an empty cell among its vertices is drawn as sixty-four **patches** of 8 x 8
cells: a patch with an empty cell is **level 0 at every distance**, in every pass, whatever
`heightfieldMeshCellPixels` says, and a patch without one keeps the tile's level. No level bridges a
hole and none loses a narrow one: where a hole is, the surface round it is the full-resolution one at
any zoom. A patch is one quad at level 3, so tiles with holes, and their eight neighbours, go no coarser
than 3 (where the field would otherwise reach 6 far away). Tiles further off are unaffected. The price
is in [Cost of empty cells](#cost-of-empty-cells).

**Past 16,384 such patches.** Each patch with both surface and an empty cell has draws and buffers of
its own, so their number is capped (`HeightfieldLayout.maxHolePatches`). A field with more than
16,384 of them, which takes something like dropouts scattered over 2000 x 2000 cells, draws **every
tile with an empty cell whole at level 0** instead: at most one tile's draws and buffers each. The
pixels are those of the patches at level 0, and picking does not change. What is lost is the coarser
level of the parts of those tiles that have no hole, which costs GPU time (see the table). It goes back
to patches when the count falls to three quarters of the cap, so edits round the cap do not rebuild
everything each time. A patch with no surface at all draws nothing and is not counted, so a large empty
region costs nothing here.

Patches meet each other and whole tiles as tiles meet: the finer side's edge vertices are moved onto the
coarser side's edge. That is a T-junction, and the rasteriser can leave a single pixel open on one. A
field without holes has the same at its tile seams; with holes there is more seam. On rough terrain seen
from below with a hole in every other patch, a 768 x 768 frame showed up to a dozen such pixels. A seam
whose two sides did not match would show tens of thousands, which is what
`HeightfieldEmptyCellRenderingTests` would see.

**How it is drawn.** A patch with no empty cell is instanced by level with the whole tiles' level index
buffers (a patch at level L has the quads of a tile at level L + 3) and the sheet's own vertex
functions. A patch with one has a `uint16` triangle list of its drawn quads over its 9 x 9 vertices,
drawn with the same vertex functions, one draw each, and a list of one-cell wall edges, drawn by entry
points of their own (`heightfield_hole_skirt_*`). Whole patches and tiles on the field's edge hang the
ordinary wall strips. The base under a holed patch is its own triangle list with the front face flipped;
under the whole tiles and patches of such a field it is a fan with a vertex at every border cell, so it
meets the base beside it without a crack. A patch's buffers are rebuilt on the CPU when a cell of it
gains or loses its surface; an edit that only moves heights rebuilds nothing. The shaded pass takes
`heightfield_hole_fragment`, which reads the same four heights as the sheet's and looks further only
where one of them is empty. Past the cap a tile has one such triangle list and wall list over its 65 x
65 vertices, through the same functions.

**A field with no empty cell** builds none of this and takes the path it took before: the frames and
pick maps of the scenes of `HeightfieldHoleFreeHashTests` and `HeightfieldSkirtDefaultOffHashTests`
hash identically on the commit before empty cells and on the one that added them.

**Alternatives rejected.** Discarding fragments over empty cells aliases at the edge and puts a test in
every fragment. Culling empty vertices with a non-finite position relies on the rasteriser. Coarse
levels that skip the quads touching a hole grow the hole with distance and lose narrow surfaces (with
scattered empty cells the surface would dissolve), and walls between two levels round a hole need their
own seam rules. Drawing the whole 64 x 64 tile at level 0 was built first and was too slow.
While every surface was still drawn with blending (before #297 was fixed), it took 27 ms of GPU for a
disc footprint on a 2000 x 2000 grid against 2.8 ms for the rectangle, patches of 16 cells took 16 ms
and patches of 8 took 7.

## The wireframe lattice

`.wireframe` draws a heightfield as a **lattice**: lines of constant grid position on the displaced
surface, in the body's own colour, as an edge-only body's edges are. Nothing else of the surface is
drawn. `.shadedWithEdges` draws the same lattice over the shaded surface (see
[Over the surface](#over-the-surface-shadedwithedges) below). (The heading keeps its name, and its
anchor, from when `.wireframe` was the only mode that drew it.)

- **Same surface.** The lattice is drawn through the tile planner and `hfDisplace` the shaded passes
  use (the lattice vertex function calls it), so its lines lie on the surface that is drawn at each
  tile's level of detail, not on a polyline sampled from the heights: a line that crosses a one-cell
  step climbs the step, and a section plane, `transform`, `isVisible` and tile culling apply exactly as
  for the shaded surface. The live renderer and `OffscreenRenderer` share the implementation. An
  overlay-layer field still draws its surface in `.wireframe`, as in every mode.
- **Spacing in pixels.** Each tile's lines are `2^k` cells apart, `k` chosen on the CPU from the
  tile's on-screen cell size (see [`heightfieldLatticePixels`](#heightfieldlatticepixels), default
  16 px), never finer than the tile's mesh cell, so no line cuts across triangles. Zooming steps the
  pitch by factors of two. Where one tile's pitch is twice its neighbour's, every second line of the
  finer tile ends at the border; lines at every multiple of the coarser pitch continue across it.
- **Line style.** Width and dash follow `edgeLineConfiguration` (`useQuadExpansion = false` gives a
  one-pixel solid line), the controller's live value, so a change reaches the next frame; the colour is the body's own, `ViewportBody.color`, or the base colour of its
  `material` when it has one (`effectiveMaterial`, as for an edge-only body): choose one that
  contrasts with the background. A dash runs along each line, measured in the field's XY plane in body-local units from
  the field's origin, so it continues across tiles. Lines are anti-aliased by their own coverage and
  fade out where, on a surface seen at a grazing angle, they come closer than 3 pixels. As for an
  edge-only body, `edgeIntensity` and the depth fade do not apply.
- **See-through.** Lines behind a ridge are drawn, as a mesh's edges are in `.wireframe`: the surface
  writes no depth. Lines are tested against opaque geometry drawn before them but write no depth.
- **Picking.** In `.wireframe` the lines are picked, not the gaps (unless
  `PickingConfiguration.followsDisplayMode` is `false`, which picks the whole surface); see
  [`PickResult.heightfield`](#pickresultheightfield).
- **Lines at multiples of the pitch.** Lines stand at the field's cell 0 and every pitch after it, so the
  far border (the last row and column) has a line only where it falls on one.
- **Lines on a tile border.** From a pitch of 64 cells a tile's lines fall on its borders, and each of
  the two tiles that meet at a border draws its half of the line. A border is a multiple of 64 cells, so
  tiles of the same pitch, or whose coarser pitch divides the border, draw it from both sides. Where
  a neighbour's finer pitch reaches a border that this tile's coarser pitch does not, the tile draws its
  half of that line too (the tile plan says which borders, in `HeightfieldTile.lattice`), so such a
  line is as wide as any other. This arises only where neighbouring tiles differ in pitch, as they do
  under a perspective camera, and the coarser pitch is 128 cells or more. The line along the field's own
  edge, at cell 0, is the exception: one tile draws it and the surface ends at it, so it is half as wide.
- **Cost.** The lattice rasterises the same triangles as the shaded surface and keeps the fragments on a
  line, so the vertex and raster cost is the surface's, with none of its lighting. On an M4 in a release
  build (2000 x 2000 cells, 1668 x 1194, 4 px mesh cell), with the lattice frame and the shaded frame drawn
  alternately, frame by frame, six runs, it was about a fifth to a third of the shaded frame: 2.0 to 2.7 ms
  against 9.0 to 9.9 ms at 4x MSAA, 1.0 against 4.8 ms at an 8 px mesh cell, and 2.2 against 6.9 ms at 1x
  MSAA. The absolute times depend on the GPU's clock state and on other load, so read the ratio. The
  lattice pitch did not change it measurably, and
  [`heightfieldMeshCellPixels`](#heightfieldmeshcellpixels) moves it as it moves the surface. M4 numbers
  only; nothing has been measured on an iPad or iPhone. The benchmark is
  `HeightfieldPerformanceTests/latticeCost` (see [Cost](#cost)).

### Over the surface (`.shadedWithEdges`)

`.shadedWithEdges` draws the shaded surface as `.shaded` does, then the same lattice over it, as a
mesh's edges are drawn over its faces (#263). It is the `.wireframe` lattice pass (the same draw loop,
tile plan, `hfDisplace` and line coverage; only its vertex and fragment entry points are its own), so
the spacing (`heightfieldLatticePixels`), width and dash (`edgeLineConfiguration`), section planes,
`transform`, tile culling and the full-width lines on tile borders (the same border bits in the tile
plan) are the same; what differs is:

- **Hidden lines are hidden.** The lines are depth tested against the surface just drawn, so the surface
  hides the lines behind a ridge (the one thing `.wireframe` deliberately does not do), and a nearer body
  hides them like any other geometry. They write no depth, so the lines of one field never knock each other
  out. A translucent field (`opacity < 1`) draws its lines in the opaque pass and its surface over them,
  as a translucent mesh does with its edges.
- **No z-fighting.** The lattice and the surface are two draws of the same triangles through two vertex
  functions, so their depth agrees only to rounding in a perspective projection, and with no allowance a
  quarter of the line pixels were lost to the depth test (78 percent of them kept at 1x MSAA on a
  perspective top-down view, 92 at 4x; an orthographic projection agrees exactly). The vertex function
  therefore pulls each vertex toward the viewer along its view ray by 3 pixels' worth of world distance at
  its depth, the pull a mesh's edges get (`edgeBiasedClipPosition`), which keeps 99 percent. The pull is in
  screen pixels, so it does not depend on the near and far planes. A hidden line within 3 pixels of depth
  of the surface in front of it still shows: at a grazing angle, over a surface rougher than a cell, that
  is a few lines, as for a mesh's edges.
- **Colour.** The body's own colour would vanish into the surface, so the lines take the contrast colour a
  mesh's edges get in this mode (dark on a pale body, light on a dark one), the depth fade, and
  `edgeIntensity` (0 hides them).
- **Picking.** Not stamped separately: the surface is, and gives the same cell under a line. A pixel on a
  line and a pixel between lines both return the surface pick (`.face`, the cell,
  `PickResult.heightfield`). See [`PickResult.heightfield`](#pickresultheightfield).
- **Cost.** One more raster of the field's triangles with the lattice's cheap fragment, drawn on top of the
  surface: about **a quarter to a third of a shaded frame**. On an M4 in a release build (2000 x 2000 cells,
  1668 x 1194, 4 px mesh cell, lattice 16 px), `.shadedWithEdges` against `.shaded` drawn alternately
  frame by frame, six runs, the paired difference (lattice frame minus the shaded frame beside it) had a
  median of 1.8 to 1.85 ms at 1x MSAA (shaded 6.9 ms), 0.75 to 1.2 ms at an 8 px mesh cell and 4x MSAA
  (shaded 4.6 to 4.8 ms), and 1.8 to 2.9 ms at the default 4x MSAA and 4 px (shaded 5.4 to 9.8 ms); one
  line per mesh cell (lattice 1 px) cost 1.9 to 3.2 ms. The GPU's clock state moved within and between
  runs, and the lattice's cost moved with it. Other work was running on the Mac. M4 numbers only;
  **nothing has been measured on an iPad or iPhone**. The benchmark is
  `HeightfieldPerformanceTests/latticeCost` (see [Cost](#cost)).

## Trade-offs

**The pyramid window is hierarchical (`s - 1`).** Level L texel `k` is the minimum of level L-1
texels `2k-1`, `2k`, `2k+1` on each axis, so the window reaches `s - 1` cells either side of a vertex
(`s = 2^L`) and nests. The interpolated coarse surface therefore **never rises above the true one**,
and a one-cell pit keeps its full depth at every level (49.9 of 50 units at stride 8). The price is
that a step edge can sit up to **1.5 mesh cells** off its true position (measured: 1.0 px at the
natural zoom, 3.6 px at the 4 px target; shading stays exact).

The alternative is a window of `s/2` built straight from level 0 (about three times the pyramid
reads, still cheap): it holds a step to under one mesh cell, but a thin pit that falls between two
vertices keeps only `1 - d/s` of its depth (62% at worst for `s = 8`, up to 38% lost). A thin removed
slot vanishing at a zoom level was judged the worse failure, so the hierarchical window is the one
built. Because the error is always toward the high side (the minimum lowers the low side outward), a
surface drawn from a coarse level is conservative, never an over-estimate.

**Picks and the min-lowered surface.** See [`PickResult.heightfield`](#pickresultheightfield) and
[`refinePick`](#viewportcontrollerrefinepick).

**The skirt follows the min-lowered edge.** A wall's top is the sheet's own edge vertex at the level of
detail drawn, which is the minimum over the window (see above), so the wall is exactly as conservative as
the sheet. A single row of edge cells raised above its neighbours shows at level 0 only (the sheet's
edge row is lowered the same way); lowering a row shows at every level. Cutting the edge of a block is
a band of rows in practice, which every level shows. The alternative, a wall at full height from the
level-0 texture at every level, would stand above the sheet beside it at a coarse level, so the wall
and the sheet would not meet: the failure the design avoids.

## Limits and failure

- A side is at most `Heightfield.maximumDimension` (16,321) cells. This is enforced at creation (a
  throwing `init`), so a field that cannot be drawn is never built.
- Memory per cell, for a 2000 x 2000 field: the CPU mirror holds 4 bytes of height, 1 byte of
  attribute and 4 bytes of id (if tracked), 20 MB at 2000 x 2000 without ids; the GPU holds the height
  texture (4 bytes, or 2 with `.float16`, per padded texel) plus about a third more for the pyramid
  and 1 byte of attribute: about 25 MB. Measured as the Metal memory a field adds once its first
  frame has completed (`MTLDevice.currentAllocatedSize`, `.float32`, M4): 7.5 MB at 1000 x 1000,
  27.8 MB at 2000 x 2000 and 101.8 MB at 4000 x 4000. While that first frame is in flight the field
  also holds the staging buffer of its upload, 5 bytes a cell (4.8, 19.1 and 76.3 MB), which is
  freed when the frame's command buffer is (see "Staging memory" under
  [How it is drawn](#how-it-is-drawn)); before #340 it was kept for the life of the field, and the
  same three fields added 12.3, 46.9 and 178.1 MB. A 16,321-cell side is over 1 GB of each; size
  the field to the device.
- The per-frame CPU plan (level of detail, culling, seams) is linear in the tile count: about
  0.12 ms for the 1,014 tiles of a 2000 x 2000 field in a release build on an M4. A field near the
  maximum side has 65,000 tiles; extrapolating, its plan would take several milliseconds a frame.
  That is **not measured**, and a field that large is outside what the spike validated.
- If the GPU still cannot allocate a field (the device's texture limit is lower than 16,384, or memory
  is exhausted), the renderer logs once through `os.Logger` (subsystem `OCCTSwiftViewport`, category
  `Heightfield`, error level) and does not draw that field. It does not retry every frame, and it
  never half-draws.
- `.float16` falls back to `.float32` where the platform has no half floats.
- A field with [empty cells](#empty-cells) adds GPU buffers for each patch that has both surface and an
  empty cell, under 5 KB a patch. Past 16,384 such patches it holds them by tile instead, about 12
  bytes a drawn cell (45 MB for a 2000 x 2000 field with 1 % of its cells empty). See
  [Cost of empty cells](#cost-of-empty-cells).

## What is supported

| Feature | Behaviour |
|---------|-----------|
| Shaded, flat, unlit, x-ray | Drawn. A heightfield has no edge geometry, so `.xray`'s edges add nothing (the lattice is drawn only in `.wireframe` and `.shadedWithEdges`). |
| `.shadedWithEdges` | The shaded surface with the **lattice drawn over it**, in the contrast colour a mesh's edges get, with the lines behind a ridge hidden by the surface. The surface is picked as in `.shaded`. See [Over the surface](#over-the-surface-shadedwithedges). |
| `.wireframe` | A **lattice** on the displaced surface, see-through, in the body's colour with the edge configuration's width and dash; the surface itself is not drawn. The lines are picked (the cell under the pixel), the gaps are not, unless `PickingConfiguration.followsDisplayMode` is off, which picks the whole surface. See [the wireframe lattice](#the-wireframe-lattice). |
| Translucency (`opacity < 1`, `.xray`) | Drawn in the sorted transparent pass with no depth writes, depth-sorted with translucent meshes by world-bounds centre. A single sheet needs no cull order; a field with a [skirt](#the-skirt) is drawn far-facing parts first, as a translucent mesh is. |
| Skirt | Optional side walls and base, drawn, shadowed, clipped, outlined, translucent and picked wherever the sheet is, and not in `.wireframe`. See [The skirt](#the-skirt). |
| Empty cells | Holes and footprints that are not rectangles, in every mode and pass above. See [Empty cells](#empty-cells). |
| Shadows | Casts shadows. The shadow plan is separate from the camera's: it keeps tiles outside the view whose shadow can fall into it, and culls the rest. |
| SSAO, silhouettes | The field writes the depth prepass (not when translucent, as for meshes). |
| Section planes | Clipped per fragment, and tiles wholly behind a plane are culled. |
| Selection | Tint, and the screen-space outline (selection mask and stencil mark), live and offscreen. |
| Tap-to-measure | `handleMeasurementPick` takes the point from the field: the tap's ray walked over the full-resolution heights through the body's transform, as `refinePick` does, so the point is on the true surface, not the coarser drawn one. A ray that passes beside the field adds no point. `ViewportBody.worldHitPoint(ray:triangleIndex:)` is for meshes and returns `nil` for a field. |
| Overlay layer (`renderLayer == .overlay`) | Drawn after the outline with always-pass depth, in every display mode, with no shadows or outline, like a widget. Picked over geometry. |
| TAA | The jittered projection reaches the tile plan and every draw. An edit restarts accumulation (like an animated body), so a field being edited does not ghost under a still camera. |
| Per-triangle highlight, vertex colours, tessellation, mesh shaders, normal smoothing | Not applicable: the per-cell attribute ramp is the colour channel, and the surface is not a mesh. |
| Offscreen | Everything above, plus picking. |

## Cost

All measured on an M4 (10-core GPU), release build, 2000 x 2000 cells, 1668 x 1194, camera orbiting.
**These are M4 numbers; they do not carry over to an iPad or an iPhone** (see
[Cost on an iPad](#cost-on-an-ipad) and [Cost on an iPhone](#cost-on-an-iphone)). An older A-series
GPU's micro-triangle and MSAA behaviour is the main risk. A debug build is 2 to 4 times slower on the
GPU and says nothing about release (the GPU is idle-clocked between frames that are far apart; see
the Rendering page). Unless a section says otherwise, the figures were taken on code that draws opaque
surfaces without blending (#297), on a MacBook Air shared with other builds and test runs.

The first six rows are the median of 50 frames, over five runs, with all the variants drawn in turn at each
camera position so that the GPU's clock state moves them together. An absolute time from one table is not
comparable with one from another.

| Scenario | GPU ms |
|----------|--------|
| Shaded, 4 px target (default), MSAA 4 | 4.2 to 4.4 |
| Shaded, 4 px target, MSAA 1 | 2.9 to 3.0 |
| Shaded, 8 px target, MSAA 4 | 2.1 |
| Shaded, 2 px target, MSAA 4 | 17 to 19 |
| Shaded, 2 px target, MSAA 1 | 9.7 to 11 |
| Shaded + shadow map + SSAO + silhouettes, 4 px, MSAA 4 | 8.2 to 9.1 |
| The same surface as an ordinary 2M-triangle `directMesh` body, MSAA 4 (drawn on its own, six runs) | 12.4 to 12.5 |
| Update only: 200 sliding 130 x 120 edits (12 tiles, 0.2 MB), six runs | 0.12 |
| Update only: 200 disjoint 130 x 120 edits (797 tiles, 15.6 MB), six runs | 1.6 to 2.8 (1.6 to 1.7 in five) |

**What #297 changed.** The same field drawn by the blended pipeline it had before #297 and by the unblended
one it has now, in turn, frame by frame (five runs, two of them with the order reversed, through a temporary
switch that is not in the repository): at 4x MSAA the unblended surface was faster, by 0.2 to 1.3 ms at
4 px, 0.05 to 0.23 ms at 8 px, 16 to 28 ms at 2 px, and 0.4 to 2.2 ms at 4 px with a skirt. **At one sample
it was slower**, by 0.6 to 1.4 ms at 4 px (0.2 to 1.1 ms with a skirt), so dropping to one sample saves
less than it did.

CPU encode of a whole frame, plan included, read 0.4 to 0.6 ms on this shared Mac (it was about 0.13 ms
when first measured; how much of that is load was not tested). `replace` x 200 takes 0.9 ms (sliding regions) to 1.8 ms (disjoint ones) on the
caller's thread. It was 2.6 to 4.2 ms when first measured, and 15 to 16 ms between #298, which added
a test of each cell for emptiness, and #331, which keeps that test to the rows that need it: a row
whose new heights are all finite, in a field with no empty cell or over old heights that are all
finite too, is scanned once for its range and copied whole. The same run with that path switched
off, so with every row tested cell by cell, read 15 to 16 ms. A region made of rows with empty cells
was not timed; it takes the per-cell loop after the scan.

The benchmark is `HeightfieldPerformanceTests`, off by default:
`VIEWPORT_HEIGHTFIELD_PERF=1 swift test -c release -Xswiftc -enable-testing --filter HeightfieldPerformanceTests`.

### Cost of empty cells

The setup of the table above, without shadows: a whole 2000 x 2000 field and the same field with cells
emptied, rendered alternately, frame by frame (`HeightfieldPerformanceTests/emptyCellsCost`), both
opaque. CPU is the time to encode a frame, its plan included.

| Footprint | Patches with surface and empty cells | GPU ms, MSAA 4: whole, with holes | GPU ms, MSAA 1: whole, with holes | CPU ms, MSAA 4: whole, with holes |
|-----------|-------------------------------------:|----------------------------------:|----------------------------------:|----------------------------------:|
| One 50 x 50 hole | 28 | 2.3, 2.4 | 1.6, 1.7 | 0.2, 0.2 |
| Disc of radius 1,000 cells | 906 | 2.3, 2.8 | 1.6, 1.9 | 0.2, 1.2 |
| One empty cell in every 64 x 64 tile (961 holes) | 3,844 | 2.3, 6.8 | 3.8, 11 | 0.2, 1.5 |
| 1 % of cells empty, scattered (past the cap: whole tiles) | about 41,000 | 2.3, 41 | 1.6, 23 | 0.2, 0.4 |

Each figure is the lowest median of three runs, taken with other work loading the machine. Compare the
two values of a pair, which were rendered alternately: a run can sit at a lower GPU clock, as the third
row at one sample did.

- **The GPU cost is the level-0 triangles round the holes.** At this view a cell is about 0.6 pixels,
  so they are smaller than a pixel. It is proportional to the **length of the holes' edges** in cells,
  and it falls as the view comes closer, where level 0 is what the field would be drawn at anyway. A
  skirt adds walls along the same edges and up to 1.4 ms of GPU time (5 ms in the last row), and takes
  the CPU to 1.4 ms for the disc and 2.9 ms for one empty cell in every tile.
- **A translucent field costs much more.** It has to be blended (see
  [Frames that repeat](Rendering.md#frames-that-repeat)), and at MSAA 4 one empty cell in every tile
  took 31 ms of GPU against 2.7 ms for the whole field at the same opacity, and 1 % of cells empty took
  260 to 340 ms.
- **The CPU cost is a draw per patch**, and with a skirt up to five more (a facing of wall each and the
  base), plus the plan of the patches.
- **Why the cap is where it is.** Each patch costs the CPU a draw and holds buffers of its own, and the
  cap bounds both. With the cap lifted, dropouts of 0.1 %, 0.3 % and 1 % (4,819, 13,531 and 41,437
  patches) took 8, 17 and 42 ms of GPU and 1.9, 4.9 and 15 ms of CPU (5, 15 and 56 ms with a skirt);
  as whole tiles each takes about 41 ms of GPU and 0.4 to 0.6 ms of CPU. So crossing the cap with dropouts
  spread over the whole field costs a step in GPU time, of about 2 times.
- **Memory:** 0.3 MB of patch buffers for the disc, 2.8 MB with one empty cell in every tile, 45 MB in
  the last row.
- **An edit** costs what it did: opening a 130 x 120 block took 0.5 to 0.6 ms of CPU in the next frame
  across the rows, filling it 0.1 to 0.7 ms.
- **What to do if it is too much:** make the holes' edges shorter (one large hole costs less than many
  small ones), fill single-cell dropouts before writing the heights, or use one sample
  (`ViewportConfiguration.msaaSampleCount`), which took the last row from 41 to 23 ms. Letting holes
  coarsen with distance would remove the cost and was not built, because a hole would then change size
  with the zoom.

These are M4 figures; they are **not measured on an iPad or an iPhone**.

### Cost of the skirt

The same field, camera and frame size as above, drawn **alternately with and without a skirt, frame by
frame** (240 frames, the first 40 discarded, `renderer.lastGPUSeconds`), so that both variants see the
same GPU clocks, as `latticeCost` does for the lattice. The skirt is `baseHeight` 100 below the terrain,
base drawn; a frame has 1,017 sheet tiles and 121 wall tiles. Measured on code after #297 and #322, twelve
runs on an M4 MacBook Air shared with other builds. A cell is the range over the runs of the **median of the
paired difference** (second minus first, frame by frame), in ms. The first table is the skirt **drawn
whole** (`SkirtCullingPolicy.never`), which is what it costs where the far faces cannot be left out; the
[second](#with-the-far-faces-left-out-284) is with them left out.

| Pair, drawn whole (4 px target, MSAA 4 unless it says) | Paired difference | Median of the runs |
|--------------------------------------------------------|-------------------|--------------------|
| Bare sheet against walls and base | +0.25 to +0.83 | +0.6 |
| Bare sheet against walls only | +0.19 to +0.31 | +0.3 |
| Walls only against walls and base (the base alone) | +0.15 to +0.53 | +0.52 |
| MSAA 1: bare sheet against walls and base | +0.41 to +0.49 | +0.47 |
| 8 px: bare sheet against walls and base | +0.33 to +1.34 | +1.3 |
| Shadow map + SSAO + silhouettes: bare sheet against walls and base | +0.54 to +1.49 | +1.2 |

The bare frame's median ran from 3.2 to 9.8 ms at the default over the runs, which is the GPU's clock state;
it was 6.8 to 6.9 ms at MSAA 1, 1.1 to 4.8 ms at 8 px and 6.9 to 13 ms with the extra passes. CPU encode,
plan included, rose by under 0.1 ms.

What this gives: at the default the skirt drawn whole adds a few tenths of a millisecond. The walls are
0.2 to 0.3 ms of it (121 wall tiles of up to 130 vertices each); the rest is the **base**, one quad over the
footprint, about 0.5 ms: it is shaded behind the sheet, about one more layer of the sheet's own pixels. That
is why the relative cost grows at 8 px, where the sheet is cheaper. `drawsBase: false` drops the base. That
the base is the larger part is read from the walls-only and walls-and-base pairs; no GPU capture was taken to
say why the hardware does not reject it behind the sheet (the section-plane `discard` in the fragment
functions is the likely reason).

The numbers are noisy: the Mac's GPU moves between clock states, and in the noisier runs the p10 to p90 of a
paired difference was wider than the difference itself. **Nothing was measured on an iPad or an iPhone**,
where the cost of a full-footprint layer under 4x MSAA is the thing to check first. The benchmark is
`HeightfieldPerformanceTests/skirtCost`, run as above.

#### With the far faces left out (#284)

The same benchmark, scene, method and twelve runs, with the pairs of
[Culling the far faces](#culling-the-far-faces): a skirt drawn whole against one with its far faces left out
(`OffscreenRenderer.heightfieldSkirtCulling`, `.never` against `.automatic`).

| Pair (4 px target, MSAA 4 unless it says) | Paired difference | Median of the runs |
|-------------------------------------------|-------------------|--------------------|
| Walls and base: drawn whole against far faces left out | &minus;0.19 to &minus;0.65 | &minus;0.58 |
| **Bare sheet against walls and base with the far faces left out** | **+0.12 to +0.22** | **+0.18** |
| Walls only: drawn whole against far faces forced out (`.always`; the rule leaves an open block whole, #322) | &minus;0.01 to &minus;0.13 | &minus;0.09 |
| MSAA 1: walls and base, drawn whole against left out | &minus;0.22 to &minus;0.36 | &minus;0.35 |
| 8 px: walls and base, drawn whole against left out | &minus;1.16 to &minus;1.24 | &minus;1.22 |
| Shadow map + SSAO + silhouettes: drawn whole against left out | &minus;0.25 to &minus;0.66 | &minus;0.48 |

At the default, leaving the far faces out takes the skirt from about **0.6 ms to about 0.2 ms**: it removes
most of the base's cost and the two far walls'. At 8 px it saves nearly all of the skirt's cost. With
shadows, SSAO and silhouettes the saving is about that of the main pass alone. **Nothing was measured on an
iPad or an iPhone**, and on a tile-based GPU the saving of one full-footprint layer under 4x MSAA is the
thing to measure first.

### Cost on an iPad

**These figures were taken before #297, when every lit surface was blended, and have not been
re-measured.** An opaque field is no longer blended, so they do not describe the current build.

Measured on an iPad Pro 12.9-inch (6th generation, M2), release build, 2000 x 2000 cells, rendered
offscreen at 2732 x 2048 (2.8 times the pixels of the M4 runs above, so the two tables are not
comparable one to one). Three runs; plain rows agreed to within 1%. The iPad was on battery, and the
default row rose by 8 to 10% after three minutes of continuous rendering.

| Scenario | GPU ms |
|----------|--------|
| Shaded, 4 px target, MSAA 4 (the default) | 18.4 cold, about 20 warm |
| Shaded, 4 px target, MSAA 1 | 5.9 |
| Shaded, 6 px target, MSAA 4 | 5.8 |
| Shaded, 2 px target, MSAA 4 | 132 |
| Shaded + shadow map + SSAO + silhouettes, 4 px, MSAA 4 | 35 to 41 |
| Shaded + shadow map + SSAO + silhouettes, 6 px, MSAA 4 | 13 to 18 |
| Update only: 200 sliding edits | +0.9 |
| Update only: 200 disjoint edits (15.6 MB per frame) | +2.2 |
| A pick through the pick pass | +1.2 |

`Heightfield.raycast` takes under 5 microseconds. `precision: .float16` cuts the upload from 15.6 MB
to 9.3 MB but does not change GPU time (20.3 ms against 20.4 ms). The field's roughness matters: a
field roughened with noise of plus or minus 30 units cost 28.5 ms against 20.3 ms for the smooth one
on a frame with no edits, so measure with your own data. 5 px has not been measured.

### Cost on an iPhone

**These figures were taken before #297, when every lit surface was blended, and have not been
re-measured.** An opaque field is no longer blended, so they do not describe the current build.

Measured on an iPhone 15 Pro (A17 Pro, 6-core GPU, iOS 27.2.1), release build, 2000 x 2000 cells,
rendered offscreen at the phone's native 2556 x 1179 (3.0 million pixels, against the iPad's 5.6
million). Unplugged, Low Power Mode off, thermal state nominal at the start of each run and fair at
the end. Two runs. The figures are the same measure as the iPad table: the interval between frames
finishing, with frames queued back to back.

**The phone's speed depends on its clock state.** The first rows of a run agreed between the two runs
to within about 5%. The same default scene measured again later in a run, after a minute or more of
heavy rendering, read 1.5 to 3 times slower (the 10th-percentile frame moved with the median, so this
is the GPU's clock and not noise). Read the first column as the best case and the second as what a
phone that has been busy gives.

| Scenario | GPU ms, early in a run | Later in the same run |
|----------|------------------------|-----------------------|
| Shaded, 4 px target, MSAA 4 (the default) | 4.3 | 6 to 13 |
| Shaded, 4 px target, MSAA 1 | 2.3 to 2.4 | not measured |
| Shaded, 6 px target, MSAA 4 | 2.6 to 2.7 | not measured |
| Shaded, 8 px target, MSAA 4 | 2.2 to 2.3 | not measured |
| Shaded, 3 px target, MSAA 4 | 8.6 to 8.7 | not measured |
| Shaded, 2 px target, MSAA 4 | 46 | not measured |
| Shaded + shadow map + SSAO + silhouettes, 4 px, MSAA 4 | 11.0 to 11.6 | about 22 |
| Shaded + shadow map + SSAO + silhouettes, 6 px, MSAA 4 | 7.8 to 8.2 | not measured |
| Shaded + shadow map + SSAO + silhouettes, 4 px, MSAA 1 | 7.8 to 8.1 | not measured |
| Update only: 200 sliding edits | +0.55 to +0.56 | not measured |
| Update only: 200 disjoint edits (15.6 MB per frame) | +2.4 to +11.7, see below | not measured |
| A pick through the pick pass | within noise (-0.4 to +0.6) | not measured |

What this gives: at the default the surface alone holds a 60 fps budget (16.6 ms) in both states, and
a 120 Hz budget (8.3 ms) early in a run and not reliably once warm. With shadows, SSAO and silhouettes
on, the default misses 60 fps once the phone is warm; 6 px is about 8 ms early in a run. 3 px or finer
is the cliff.

The 200 disjoint edits case read +11.7 ms in one run and +2.4 ms in the other, because the table it
sits in runs in a different clock state each time; neither figure is reliable.
`precision: .float16` against `.float32` showed no clear difference with no edits and about 8% less
frame time with 200 disjoint edits in both runs (upload 9.3 MB against 15.6 MB).
`Heightfield.raycast` took 0 to 3.8 microseconds median and 13.6 microseconds at worst.

On the default scene the iPhone read about four times faster than the iPad table above (4.3 ms
against 18.4 ms) with 1.9 times fewer pixels, although the iPad's M2 GPU is the larger one on paper.
That is unexplained and the iPad is being re-measured, so treat the iPad figures as provisional until
it is. Not measured: the lattice (see [The wireframe lattice](#the-wireframe-lattice), and
[over the surface](#over-the-surface-shadedwithedges)) on a phone, a
5 px target, a sustained run longer than about 90 seconds, and a second iPhone.
