---
title: Heightfield Surfaces
parent: Cookbook
nav_order: 13
---

# Heightfield Surfaces

A `Heightfield` is a grid of cell heights drawn as a displaced surface and edited **in place by
rectangle**, so a surface of millions of cells can change many times a frame. Use it when a surface
is a height function over a plane and changes over time (terrain, a stock block being cut away, a
simulation grid) and rebuilding a mesh per change would be far too slow. For ordinary geometry use
a [`ViewportBody` mesh](loading-geometry.md).

Each cell has a **height**, an 8-bit **attribute** that picks a colour from a 256-entry ramp
(0 means "untouched": shaded as the body's own material), and an optional 32-bit **id** that a pick
returns, so you can map a click back to whatever last changed the cell. The exhaustive surface is the
[Heightfield reference](../../reference/Heightfield.md).

---

## Build a field and put it on screen

```swift
import OCCTSwiftViewport

// 2000 x 2000 cells, each 0.5 units wide, starting flat at height 20. `ids` are returned by picks.
let field = try Heightfield(
    width: 2000, height: 2000, cellSize: SIMD2(0.5, 0.5), initialHeight: 20, tracksIDs: true)

let stock = ViewportBody(
    id: "stock", vertexData: [], indices: [], edges: [],
    color: SIMD4(0.72, 0.74, 0.78, 1), material: PBRMaterial.steel,
    heightfield: field)

// bodies: [stock] on a MetalViewportView, as for any other body.
```

The initializer throws a `HeightfieldError` for a side under 2 or over `Heightfield.maximumDimension`
(16,321 cells), for a cell size that is not finite and positive, and for arrays of the wrong length,
so a field that cannot be drawn never gets built:

```swift
do {
    _ = try Heightfield(width: 20_000, height: 20_000)
} catch HeightfieldError.sizeExceedsMaximum(let w, let h, let maximum) {
    print("\(w) x \(h) is over the \(maximum)-cell limit")
}
```

From existing heights, row-major with row 0 first:

```swift
let terrain = try Heightfield(
    width: 512, height: 512, origin: SIMD2(-256, -256), heights: heights,
    attributes: classes)   // `classes[i]` is 0 for untouched, 1...255 to colour
```

A heightfield body draws only the field: its mesh arrays are ignored. `color`, `material` (including
opacity), `transform`, `isVisible` and `renderLayer` apply as for a mesh. The mesh cell target
(`heightfieldMeshCellPixels`, 4 px by default) trades sharpness for GPU time; leave it alone unless
you have measured. **On an iPad the default cost about 20 ms per frame at full resolution with 4x
MSAA, which misses 60 fps**: 6 px or `msaaSampleCount: 1` took about 6 ms there (measured before #297,
not re-measured). See [Things to know](#things-to-know).

---

## Update a region every frame

`replace(region:heights:attributes:ids:)` changes cells in place. Nothing in SwiftUI has to change:
each renderer sees the field's new `version` and uploads only the 64 x 64-cell tiles that changed.

```swift
let region = HeightfieldRegion(x: 600, y: 480, width: 130, height: 120)

func cut(toolDepth: Float, eventID: UInt32) {
    // New heights for just those 130 x 120 cells, row-major.
    var heights = [Float](repeating: toolDepth, count: region.cellCount)
    heights[0] = toolDepth - 0.1
    field.replace(
        region: region,
        heights: heights,
        attributes: [UInt8](repeating: 1, count: region.cellCount),   // "cut" colour
        ids: [UInt32](repeating: eventID, count: region.cellCount))   // which event touched them
}
```

Calling it hundreds of times in a frame is fine: the cost on the GPU scales with the **tiles touched**,
not the number of edits (200 overlapping 130 x 120 edits upload 12 tiles, 0.2 MB). On the CPU, each
call copies its rows into a mirror under a lock; budget a few microseconds per 130 x 120 region in a
release build, and call from any thread.

Pass `nil` (the default) for `attributes` or `ids` to leave that channel as it was:

```swift
field.replace(region: region, heights: lowered)   // heights only
```

If a pass lowers the surface, call `recomputeHeightRange()` now and then. The field's height range is
a running one that grows with edits and never shrinks by itself, which only loosens its bounds
(a slightly larger camera fit), never the picture:

```swift
field.recomputeHeightRange()   // O(cells): between passes, not per edit
```

A renderer that did not draw for a while, or a second one added later, converges on its own; you
never tell the viewport the field changed. With on-demand drawing (not `MTKView`'s continuous loop)
you do need to ask for a redraw yourself.

---

## Colour by attribute

Attribute `n` shows ramp entry `n`. Entry 0 is never used: attribute 0 is the untouched surface and
shades as the body's material.

```swift
// A depth ramp: attributes 1...255 run from pale to deep blue.
var ramp = [SIMD4<Float>](repeating: SIMD4(1, 1, 1, 1), count: Heightfield.rampSize)
for i in 1..<Heightfield.rampSize {
    let t = Float(i) / 255
    ramp[i] = SIMD4(0.85 * (1 - t), 0.9 * (1 - t) + 0.2 * t, 1 - 0.4 * t, 1)
}
field.ramp = ramp
field.rampColorSpace = .sRGB     // display values (default); .linear for linear light
```

Changing the ramp replaces a 4 KB buffer and re-uploads no heights, so you can animate it. Shading,
shadows, tone mapping and selection tint apply on top of the ramp colour.

---

## Pick a cell, exactly

A tap on a heightfield gives the cell, its height, attribute and id, in `PickResult.heightfield`:

```swift
controller.onPick = { result in
    guard let hit = result?.heightfield else { return }
    print("cell \(hit.cell), height \(hit.height), colour \(hit.attribute)")
    if let id = hit.id { print("last changed by event \(id)") }   // needs tracksIDs
}
```

The GPU pick sees the surface **as drawn**, whose coarse levels of detail are lowered to their cell
minimum; at an oblique angle, beside a tall step, it can land cells from the true one. So
`MetalViewportView` refines every tap for you: it re-casts the tap's own ray over the full-resolution
heights (`Heightfield.raycast`, microseconds) and hands `onPick` the exact cell at every level. If you
take a pick yourself, refine it with the ray's NDC:

```swift
renderer.performPick(at: pixel) { result in
    Task { @MainActor in
        let exact = controller.refinePick(result, ndc: ndc, bodies: bodies)
        // exact?.heightfield is the cell the ray enters
    }
}
```

The same ray march is available directly, in the field's local space, for your own queries:

```swift
if let hit = field.raycast(origin: localOrigin, direction: localDirection) {
    print("hits cell \(hit.cell) at distance \(hit.distance)")
}
```

A region pick (`controller.performRegionPick`) has no single ray, so it reports the cell of the drawn
surface under each pixel. Headless, `OffscreenRenderer.performPick` and `performRegionPick` return the
same `PickResult.heightfield`.

---

## See through it, select it, put it on top

```swift
var glass = stock
glass.color.w = 0.4                  // translucent: sorted with other translucent bodies
controller.displayMode = .xray       // or make every surface translucent

controller.selectedBodyIDs = ["stock"]   // tint, and the screen-space outline ring

var gauge = stock
gauge.renderLayer = .overlay         // drawn over everything, like a widget; no outline or shadow
```

---

## A solid block: walls and a base

A heightfield is a sheet: seen from the side or from below it has no thickness. For stock, terrain
cut from a block or a model on a plinth, give it a **skirt**: walls from each edge down to a base
height, and a base, so it reads as the top of a solid.

```swift
// At creation, or later on any field.
let field = try Heightfield(
    width: 2000, height: 2000, initialHeight: 20,
    skirt: HeightfieldSkirt(baseHeight: 0))

field.skirt = HeightfieldSkirt(
    baseHeight: -5, drawsBase: true, color: SIMD4(0.45, 0.3, 0.2, 1))   // sides and base in brown
field.skirt = HeightfieldSkirt(baseHeight: 0, drawsBase: false)         // an open block, on something
field.skirt = nil                                                        // the sheet alone again
```

The walls hang from the **same height texture as the sheet**, so everything you already do keeps
working with no extra step. `replace(region:...)` cutting the edge cells moves the wall on the next
frame (the body's `generation` does not change and nothing is rebuilt), a coarser level of detail
meets its wall exactly with no gap, and changing `baseHeight` or `color` uploads nothing. Keep
`baseHeight` below the field's heights: where an edge cell is at or below it the wall has no height
there.

It is part of the surface and goes where the surface goes: it is shaded with the body's material
(or `color`, with the body's opacity), casts shadows, is clipped by section planes (which is how a
cut through the block shows its inside), is drawn translucent in `.xray` and with `color.w < 1`, is
outlined when selected, and is **not** drawn in `.wireframe`, which draws a lattice and no surface.
The lattice in `.shadedWithEdges` is on the top only.

A tap on a wall or the base is an ordinary pick of the body; `PickResult.heightfield` says which part:

```swift
controller.onPick = { result in
    guard let hit = result?.heightfield else { return }
    switch hit.part {
    case .top:  print("top of cell \(hit.cell), height \(hit.height)")
    case .wall: print("side of the block, edge cell \(hit.cell)")
    case .base: print("underside, below cell \(hit.cell)")
    }
}
```

`refinePick` and tap-to-measure hit the walls and base too, at full resolution, when the tap landed on
one, and so does the dynamic orbit pivot. A region pick returns a wall or base cell as a `.face`
primitive with `heightfield.part` set, ordered by distance like any other, and taking `.face` out of
`controller.pickableKinds` makes the walls and base pick as a miss, as the sheet does. The field's `localBounds` reaches down to the base, so fitting the camera to the scene
frames the whole block.

Edit a **band** of edge rows when you cut the edge of a block: a coarse level of detail draws the
minimum over its window, so a single row raised above its neighbours shows at full detail only
(lowering it shows at every level).

On an M4 a 2000 x 2000 field costs about **0.2 ms of GPU more with a skirt** at the default settings,
a few percent of the frame, seen from outside the block: the renderer leaves out the triangles that face
away from the camera, which are hidden anyway. Where it cannot tell they are hidden (a section plane is
active, the camera is inside the block or close enough to cut it, the block is translucent) it draws them,
and the skirt costs 0.25 to 0.8 ms there, mostly the base. A block with no base (`drawsBase: false`) is
open underneath and is always drawn whole, at 0.2 to 0.3 ms. Measured with and without the skirt frame by
frame; nothing is measured on an iPad or an iPhone. See
[Cost of the skirt](../../reference/Heightfield.md#cost-of-the-skirt).

---

## Holes and footprints that are not rectangles

A cell whose height is `Heightfield.emptyHeight` (`Float.nan`; any non-finite value) holds no surface.
Use it for a disc of stock in a square grid, a pocket cut right through, or terrain with no data:

```swift
// Cut through: the same call that lowers a surface.
let hole = HeightfieldRegion(x: 600, y: 480, width: 130, height: 120)
field.replace(region: hole,
              heights: [Float](repeating: Heightfield.emptyHeight, count: hole.cellCount))

// And put it back.
field.replace(region: hole, heights: [Float](repeating: 20, count: hole.cellCount))
```

A hole is a hole everywhere: nothing is drawn, shadowed or picked there, `raycast` passes through, and
with a skirt the walls go round it and the base has the same opening. Two rules to design around:

- The surface is drawn between cell centres, **four** at a time, and all four must be present. One
  empty cell opens a hole two cells across, and a strip of present cells one cell wide draws nothing.
- Patches of 8 x 8 cells with a hole in them are drawn at **full detail** at every distance, so a hole
  never closes up or disappears as you zoom out. That costs GPU time (far more for a translucent
  field) and draw calls in proportion to the length of the holes' edges: see
  [Cost of empty cells](../../reference/Heightfield.md#cost-of-empty-cells) before putting holes all over
  a large field.

---

## Wireframe: a lattice on the surface

`.wireframe` draws a heightfield as a **lattice** of lines on its displaced surface, in the body's colour
(its `material`'s base colour when it has one; pick one that contrasts with the background), with the
width and dash of `edgeLineConfiguration`, and nothing of the surface itself:

```swift
var config = ViewportConfiguration()
config.edgeLineConfiguration = EdgeLineConfiguration(width: 1.5)   // optional: width and dash
let controller = ViewportController(configuration: config)
controller.displayMode = .wireframe
```

The width and dash can change while the viewport runs: set `controller.edgeLineConfiguration` and the next frame
uses it.

The lines stay about **16 pixels apart on screen at any zoom** (the smallest power-of-two number of
cells that spans that), so a far-away field and a close-up read the same. Set
`heightfieldLatticePixels` (on `ViewportConfiguration`, and on `OffscreenRenderOptions`, which
`init(matching:)` copies) to change it; a value at or below the mesh cell (`heightfieldMeshCellPixels`,
4 px) draws one line per mesh cell, a dense hatch:

```swift
config.heightfieldLatticePixels = 8        // denser; the default is 16, the range 1...256
```

The lattice is see-through, as a mesh's edges are in `.wireframe`: lines behind a ridge are drawn.
Section planes, `transform` and `isVisible` apply as for the shaded surface. The lines are pickable and
the gaps are not (a mesh in `.wireframe` is picked at its edges, not its faces): a tap on a line gives
`PickResult.heightfield` with the cell under it, and `refinePick` makes it exact. With
`PickingConfiguration.followsDisplayMode` set to `false` the gaps are picked too, as the surface is in
every mode. Every other display mode but `.shadedWithEdges` (below) draws the surface as before.

---

## Shaded with edges: the lattice over the surface

`.shadedWithEdges` draws the same lattice over the shaded surface, as a mesh's edges are drawn over its
faces:

```swift
controller.displayMode = .shadedWithEdges
```

The lines are the `.wireframe` ones, at the same spacing (`heightfieldLatticePixels`), with the width
and dash of `edgeLineConfiguration`. They are coloured as a mesh's edges are, dark on a pale body and
light on a dark one (`edgeIntensity` dims them, 0 hides them), not in the body's colour, which would
vanish into the surface. The surface hides the lines behind a ridge, and a nearer body hides them like
any other geometry. The lines are not picked separately: a tap on a line or between lines gives the
surface pick (`PickResult.heightfield` with the cell under it).

---

## Things to know

- **Limits.** At most 16,321 cells a side, and memory is real: about 25 MB for 2000 x 2000 with
  float32 heights, over 1 GB at the maximum side. `precision: .float16` halves the height memory and
  upload (11 bits of mantissa; it falls back to float32 on Intel Macs).
- **If the GPU cannot hold a field** the renderer logs once (`os.Logger`, subsystem
  `OCCTSwiftViewport`, category `Heightfield`) and does not draw it.
- **Cost.** On an M4 in a release build a 2000 x 2000 field costs about 4.3 ms of GPU at the default
  target; 2 px is a cliff, about four times that. The iPad and iPhone figures that follow were measured
  before #297 and not re-measured. On an iPad Pro (M2) at 2732 x 2048 the same field cost about 20 ms at
  the default target with 4x MSAA, which misses a 60 fps budget; with 6 px, or with MSAA off at
  4 px, it was about 6 ms. The default stays at 4 px on every platform, so choose the setting for
  your device. On an iPhone 15 Pro (2556 x 1179) the default cost about 4 ms early in a run and 6
  to 13 ms once the phone had warmed, so the surface alone held 60 fps; with shadows, SSAO and
  silhouettes on it was about 11 ms early and about 22 ms warm. 5 px has not been measured anywhere.
  Measure in a **release** build, since a debug build's GPU timings are not representative. The
  reference has the [iPad table](../../reference/Heightfield.md#cost-on-an-ipad) and the
  [iPhone table](../../reference/Heightfield.md#cost-on-an-iphone).
- **Offscreen.** `OffscreenRenderer` draws, shadows, outlines and picks a heightfield exactly as the
  live viewport does; `OffscreenRenderOptions.heightfieldMeshCellPixels` carries the target.
