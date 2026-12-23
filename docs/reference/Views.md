---
title: SwiftUI Views
parent: API Reference
---

# SwiftUI Views

Two types form the public entry point to the viewport: `MetalViewportView` is the SwiftUI `View` that renders the 3D scene and handles gestures; `ViewportController` is the `@MainActor ObservableObject` hub that everything (camera, display mode, picking, measurements, clip planes, post-processing) routes through.

## Topics

- [MetalViewportView](#metalviewportview) · [ViewportController](#viewportcontroller)
  - [Initialisation](#initialisation)
  - [Scene & Display](#scene--display)
  - [Camera Control](#camera-control)
  - [Toggles & Display Mode](#toggles--display-mode)
  - [Selection & Picking](#selection--picking)
  - [Measurement](#measurement)
  - [Keyboard](#keyboard)
  - [Input Dispatch](#input-dispatch)

---

## MetalViewportView

A Metal-backed 3D viewport `View`. Wraps `MTKView` through platform-specific representables and wires up the full gesture stack: on iOS / visionOS: single-finger orbit (`DragGesture`), two-finger pan, pinch-to-zoom and roll (`UIPanGestureRecognizer`, `UIPinchGestureRecognizer` and `UIRotationGestureRecognizer` on one transparent overlay, all simultaneous), single tap (pick), double-tap; on macOS: mouse drag, scroll-wheel zoom, trackpad magnify/rotate, double-click and configured reset key combinations, all handled natively by the `MTKView` subclass. A click picks on release and a drag picks nothing ([when a tap or click picks](Picking.md#when-a-tap-or-click-picks)). Double-taps, double-clicks and keys do nothing unless `GestureConfiguration.resetViewTriggers`, `doubleTap` or `doubleClick` opt in. On iOS / visionOS the double-tap recognizer is attached only when something uses it, so single-tap picks are not held back waiting for a possible second tap. Modifier-key interpretation for macOS (orbit / pan / zoom) lives in `ViewportController.dispatch(_:)` via `GestureConfiguration`.

The view passes its size to `ViewportController.updateViewportSize(_:)` whenever it changes, which keeps pan 1:1 with the pointer. On iOS / visionOS it tells the controller where each drag starts: the one-finger drag's start (`setDragOrigin(offsetFromCenter:)`) and the two-finger pan's centroid where the fingers went down (`setTwoFingerDragOrigin(offsetFromCenter:)`), so an arcball drag of either kind can roll.

The one-finger drag stands aside while a two-finger pan runs (issue #200). A second finger landing during a one-finger drag ends that drag at once, without momentum, and the rest of it is ignored even after the second finger lifts. The pan clears itself when it ends; previously only the one-finger drag's end cleared it, so a two-finger pan that never started the one-finger drag swallowed the whole next one-finger drag. A one-finger drag cut short by the second finger used to be left open, so the next drag continued it; and a cancelled drag, whose end SwiftUI never delivers, left a stale translation that made the next drag jump. A drag that starts somewhere new now ends any drag still open first.

A drag ended either way (by a second finger, or because its end never came) is *interrupted*, not released (issue #204): it ends through `ViewportController`'s internal `interruptDrag()`, with no momentum and never the slow-release snap to a nearby axis view. It used to end as a zero-velocity `.dragEnded`, which reads as a gentle release, so within 3° of an axis view the view snapped. A cancelled two-finger pan ends the same way. `onInputEvent` still sees a zero-velocity `.dragEnded` (or `.twoFingerPanEnded`) for these, so an input inspector shows the drag ending.

Pinch and roll use UIKit recognizers rather than SwiftUI's `MagnifyGesture` and `RotateGesture` (issue #204). Those skip `onEnded` when cancelled, which left the last cumulative value they kept stale and skewed the first step of the next pinch or twist; each recognizer's value is now reset after every step, and a cancel ends the gesture. A pinch zooms toward the fingers' centroid *now*, so a pinch whose fingers drift keeps the point under them under them; `MagnifyGesture` only reported where the pinch started.

The measurement overlay projects with the near/far planes the renderer fitted for its last frame, falling back to `CameraState.clipPlanes(sceneBounds: nil)` before the first frame, rather than a fixed 0.01/10000 (issue #204).

Built-in overlays that the view manages automatically:

| Overlay | Shown when |
|---|---|
| Navigation cube (`NavigationCubeView`) | `controller.showViewCube == true` |
| Orientation gnomon (`OrientationGnomon`) | `controller.showOrientationGnomon == true` |
| Scale bar (`ScaleBarView`) | `controller.showScaleBar == true` |
| Measurement annotations (`MeasurementOverlay`) | `controller.measurements` is non-empty |

### `init(controller:bodies:)`

```swift
public init(
    controller: ViewportController,
    bodies: Binding<[ViewportBody]>
)
```

Creates the viewport, binding it to an external `[ViewportBody]` array. The binding is read each frame by the renderer; mutations to the array (add, remove, replace elements) are picked up automatically on the next render cycle.

```swift
struct ContentView: View {
    @State private var controller = ViewportController(configuration: .cad)
    @State private var bodies: [ViewportBody] = [
        .box(id: "box", color: SIMD4<Float>(0.5, 0.7, 1.0, 1.0))
    ]

    var body: some View {
        MetalViewportView(controller: controller, bodies: $bodies)
    }
}
```

The controller is held with `@State`, not `@StateObject`: see [Holding the controller](#holding-the-controller).

---

## ViewportController

```swift
@MainActor
public final class ViewportController: ObservableObject
```

Central hub for all viewport state. Create one, hold it with `@State` and pass it to `MetalViewportView` (see [Holding the controller](#holding-the-controller)). Every `@Published` property causes SwiftUI to re-render the views that observe the controller, on the main actor; no `.receive(on:)` is needed.

---

### Holding the controller

Hold the controller with `@State` in the view that creates it, and read its values in small subviews that observe it:

```swift
struct ContentView: View {
    @State private var controller = ViewportController(configuration: .cad)
    @State private var bodies: [ViewportBody] = [.box(id: "box", up: .z)]

    var body: some View {
        MetalViewportView(controller: controller, bodies: $bodies)
            .overlay(alignment: .top) { SelectionLabel(controller: controller) }
    }
}

/// Shows a controller value, so it observes the controller.
struct SelectionLabel: View {
    @ObservedObject var controller: ViewportController

    var body: some View {
        Text(controller.selectedBodyIDs.first ?? "Nothing selected")
    }
}
```

**Why not `@StateObject`.** `ViewportController` is an `ObservableObject`, and an `ObservableObject` announces a change of any of its published properties to every view that observes it, whichever property the view reads. The controller publishes `cameraState` on every camera step: each drag or scroll event of an orbit, pan or zoom, and each tick of inertia or of a camera animation, which is 120 a second by default ([`preferredFramesPerSecond`](Camera.md#cameracontroller)). A view that holds the controller with `@StateObject`, `@ObservedObject` or `@EnvironmentObject` therefore has its `body` run on each of those steps. In the root view that is the host's whole interface. Measured on the main thread for one camera step, without drawing (issue #338): a root view with 300 simple rows that do not change took 0.7 ms when it observed the controller and 0.5 ms when it did not; a root view that builds a long `List` took 4.0 to 8.9 ms against 0.2 to 0.5 ms. A frame at 120 fps is 8.3 ms.

`@State` keeps the one controller alive for the life of the view, as `@StateObject` does, but does not subscribe to it: SwiftUI updates a view that stores an `ObservableObject` in `@State` only when the reference itself is replaced ([State](https://developer.apple.com/documentation/swiftui/state)). `MetalViewportView`, `NavigationCubeView`, `ViewCubeView`, `OrientationGnomon` and `ScaleBarView` observe the controller themselves, so the viewport and its overlays update exactly as before.

What changes for the view that holds the controller:

- **Showing a value** (`selectedBodyIDs`, `displayMode`, `measurementMode`, `cameraState`): read it in a subview that declares `@ObservedObject var controller: ViewportController`, as `SelectionLabel` does above. That subview's `body` still runs on every camera step, so keep it to the few views that show the value.
- **A control bound to a property** (`$controller.displayMode`, `$controller.xrayOpacity`): put it in such a subview too, and take the binding from its `@ObservedObject`.
- **Reacting to one value**: subscribe to that property's publisher with `onReceive`. Other properties, the camera included, do not run the action:

  ```swift
  MetalViewportView(controller: controller, bodies: $bodies)
      .onReceive(controller.$pickResult) { result in
          selectedName = result?.bodyID   // a @State of the root view
      }
  ```

  The action runs once with the current value when the view appears, then with the new value at every assignment, including an assignment of an equal value. [`onPick`](#onpick) is the callback alternative for picks.
- **`.onChange(of: controller.pickResult)` in that view stops working.** `onChange` compares the value from one run of `body` to the next, and the `body` of a view that holds the controller with `@State` does not run when the controller changes, so the action does not run when the pick happens. It runs late, the next time something else (a change of `bodies`, say) makes `body` run, and not at all for a pick that was replaced before then. Use `onReceive` as above, or move the `onChange` into a subview that observes the controller.
- **Calling the controller** (`controller.goToStandardView(.top)`, `controller.clipPlanes = [...]`) from a button action, `onAppear` or any other closure needs no observation and works unchanged.

`@State` builds its initial value every time SwiftUI creates the view's struct and keeps only the first, so hold the controller in a view that is created once, such as the root view of a scene. A view that a parent creates again and again should receive the controller as a plain `let controller: ViewportController` from the view that holds it; a plain reference does not observe either.

`@StateObject` still works, and suits a view whose `body` is small and shows controller values itself.

---

### Initialisation

#### `init(configuration:)`

```swift
public init(configuration: ViewportConfiguration = ViewportController.defaultConfiguration)

nonisolated public static let defaultConfiguration: ViewportConfiguration  // .cad
nonisolated public static let defaultEdgeIntensity: Float                 // 1.0
```

Creates a controller initialised from `configuration`. All `@Published` properties seed from the configuration's values. `defaultConfiguration` and `defaultEdgeIntensity` are also where `OffscreenRenderOptions` takes its defaults, so a default offscreen render matches a default controller.

```swift
let controller = ViewportController(configuration: .cadHighQuality)
```

#### `configuration`

```swift
public let configuration: ViewportConfiguration
```

The configuration the controller was created with. Immutable after initialisation, and kept as it was: changing a live property does not change it.

A setting the controller publishes starts from the matching field of this value and is then read from the controller: `showGrid`, `displayMode` and the other `@Published` properties below, and, among the pick, grid and axes, edge line, silhouette, theme, quality and power settings, [`pickableKinds`](#pickablekinds), [`pickFollowsDisplayMode`](#pickfollowsdisplaymode), [`pickRadius`](#pickradius), [`gridSize`](#gridsize), [`gridBaseSpacing`](#gridbasespacing), [`gridSubdivisions`](#gridsubdivisions), [`gridStyle`](#gridstyle), [`axisLength`](#axislength), [`axisRadius`](#axisradius), [`axisStyle`](#axisstyle), [`edgeLineConfiguration`](#edgelineconfiguration), [`enableSilhouettes`](#enablesilhouettes), [`silhouetteThickness`](#silhouettethickness), [`silhouetteIntensity`](#silhouetteintensity), [`selectionTint`](#selectiontint), [`hoverTint`](#hovertint), [`selectionOutline`](#selectionoutline), [`hoverOutline`](#hoveroutline), [`backgroundColor`](#backgroundcolor), [`darkModeBackgroundColor`](#darkmodebackgroundcolor), [`renderingQuality`](#renderingquality), [`tessellationMaxFactor`](#tessellationmaxfactor), [`adaptiveTessellation`](#adaptivetessellation), [`uniformTessellationFactor`](#uniformtessellationfactor), [`lowPowerModeResponse`](#lowpowermoderesponse) and [`drawsOnlyOnChanges`](#drawsonlyonchanges). A configuration field with no live property is read from here for the controller's lifetime, so changing it means making a new controller; `selectionFilter` is the one picking setting that is a plain property.

#### `cameraController`

```swift
public let cameraController: CameraController
```

The underlying camera controller. Exposed for advanced use (e.g. adjusting `rotationStyle`, `minDistance`, `maxDistance`, `enableInertia` at runtime). For common operations prefer the high-level methods below.

#### `lastAspectRatio`

```swift
public internal(set) var lastAspectRatio: Float
```

The most recently observed viewport aspect ratio (width / height). Updated automatically by `MetalViewportView` whenever the geometry changes.

#### `updateViewportSize(_:)`

```swift
public func updateViewportSize(_ size: CGSize)
```

Records the size of the view, in points, that gestures move over: sets `lastAspectRatio` and `CameraController.viewportHeight`, which pan uses to stay 1:1 with the pointer. `MetalViewportView` calls it whenever its size changes; call it yourself when you drive the controller from another view. An empty size is ignored.

---

### Scene & Display

#### `cameraState`

```swift
@Published public private(set) var cameraState: CameraState
```

Current camera state (rotation, distance, pivot, projection). Read-only from outside; updated by the camera controller and animations.

#### `displayMode`

```swift
@Published public var displayMode: DisplayMode
```

Current display mode (e.g. `.shaded`, `.wireframe`, `.shadedWithEdges`). Writable; cycles via `cycleDisplayMode()`.

#### `xrayOpacity`

```swift
@Published public var xrayOpacity: Float
```

Opacity ceiling for surfaces in `.xray` mode, adjustable live (bind it to a `Slider`). Starts at `configuration.xrayOpacity` (default `DisplayMode.defaultXRayOpacity`, 0.2) and is clamped to `0...1` on set; NaN or infinity resets it to the default. Lower is more see-through; at 1 x-ray surfaces draw opaque.

#### `showViewCube`

```swift
@Published public var showViewCube: Bool
```

Whether the navigation cube overlay is visible. Toggled by `toggleViewCube()`.

#### `showAxes`

```swift
@Published public var showAxes: Bool
```

Whether the world-space axis triad is rendered. Toggled by `toggleAxes()`.

#### `showGrid`

```swift
@Published public var showGrid: Bool
```

Whether the ground grid is rendered, in the style [`gridStyle`](#gridstyle) sets. Toggled by `toggleGrid()`.

#### `gridSize`

```swift
@Published public var gridSize: Float
```

Side length, in world units, of the square grid around the origin, adjustable live. Starts at `configuration.gridSize` (100). `0`, a negative value or `.infinity` leaves the grid unbounded; either way the grid only covers a window around the camera pivot. The renderer reads it, `gridBaseSpacing` and `gridSubdivisions` for each frame, so a host can size the grid to a scene it learns of after it makes the controller: a file open, a producer's promote.

#### `gridBaseSpacing`

```swift
@Published public var gridBaseSpacing: Float
```

Fundamental grid spacing in world units, adjustable live. Starts at `configuration.gridBaseSpacing` (1). The grid steps in `gridBaseSpacing` times a power of `gridSubdivisions` as the camera zooms, so for a scene held in millimetres, 25.4 puts the lines on whole inches (25.4 mm times a power of ten) and 304.8 on whole feet.

#### `gridSubdivisions`

```swift
@Published public var gridSubdivisions: Int
```

The factor between grid spacing levels, adjustable live. Starts at `configuration.gridSubdivisions` (10). In the `.plane` style every `gridSubdivisions`-th line is drawn with more contrast.

```swift
// A scene opened in inches, held in millimetres:
controller.gridSize = 0              // unbounded
controller.gridBaseSpacing = 25.4    // lines on whole inches
```

The three are one group: set the ones the new scene needs together, on the main actor, and the next frame draws with all of them. `OffscreenRenderOptions(matching:width:height:)` copies the current values. Details: [Configuration: grid](Configuration.md#gridsize).

#### `gridStyle`

```swift
@Published public var gridStyle: GridStyle
```

How the ground grid is drawn, adjustable live: `.plane` (lines over a faint fill) or `.dots`. Starts at `configuration.gridStyle` (`.plane`). The next frame drawn uses the new style, so a host that lets the user switch between the two does not recreate the controller and lose the camera, the selection and the hover.

#### `axisLength`

```swift
@Published public var axisLength: Float?
```

Length, in world units, of each world axis from the origin, adjustable live. Starts at `configuration.axisLength` (`nil`). `nil` sizes the axes to the visible geometry every frame, so a host that sizes the axes to the model it just opened writes a number, and writing `nil` goes back to automatic whatever the configuration held. In orthographic the controller's eye is kept in front of the axes, so a new length re-places it too.

#### `axisRadius`

```swift
@Published public var axisRadius: Float?
```

Radius, in world units, of the axis cylinders, adjustable live. Starts at `configuration.axisRadius` (`nil`). `nil` is automatic (1 % of the axis length for `.cylinder`, 0.02 for `.constantScreenWidth`), and writing `nil` goes back to it whatever the configuration held.

#### `axisStyle`

```swift
@Published public var axisStyle: AxisStyle
```

How the world axes are drawn, adjustable live: `.cylinder` (fixed world-space radius) or `.constantScreenWidth`. Starts at `configuration.axisStyle` (`.cylinder`). It decides what `axisRadius` means and what an automatic radius is, so the two are one group: set them together, on the main actor, and the next frame draws with both.

```swift
// The axes follow the model that was just opened:
controller.axisLength = 250
controller.axisRadius = nil          // automatic: 1 % of the length
controller.gridStyle = .dots
```

`OffscreenRenderOptions(matching:width:height:)` copies the current values.

#### `showOrientationGnomon`

```swift
@Published public var showOrientationGnomon: Bool
```

Whether the screen-space orientation gnomon (HUD corner axes) is visible.

#### `showScaleBar`

```swift
@Published public var showScaleBar: Bool
```

Whether the screen-space scale bar (HUD) is visible.

#### `isAnimating`

```swift
@Published public private(set) var isAnimating: Bool
```

`true` while a camera animation is in progress. Useful for disabling UI controls during a fly-to. It republishes `CameraController.isAnimating`, and a camera call made from an observer of either takes effect (see [`isAnimating`](Camera.md#published-var-isanimating-bool-read-only)).

#### `lightingConfiguration`

```swift
@Published public var lightingConfiguration: LightingConfiguration
```

Live lighting configuration. Assign a preset (`.threePoint`, `.studio`, `.architectural`, `.flat`) or a custom value; changes take effect on the next frame.

#### `selectionTint`

```swift
@Published public var selectionTint: SelectionTintStyle
```

Surface tint blended into the bodies in `selectedBodyIDs`, adjustable live. Starts at `configuration.selectionTint` (`.selection`, a faint blue). The renderers read it for each frame they draw, so a host with a theme switch or a user-chosen selection colour assigns it and the next frame has it, with the camera, the selection and the hover state kept. `.off` removes the wash. See [`SelectionTintStyle`](Configuration.md#selectiontintstyle).

#### `hoverTint`

```swift
@Published public var hoverTint: SelectionTintStyle
```

Surface tint for `hoveredBodyID` when that body is not also selected, adjustable live. Starts at `configuration.hoverTint` (`.hover`).

#### `selectionOutline`

```swift
@Published public var selectionOutline: SelectionOutlineStyle
```

Colour and pixel width of the outline ring around the bodies in `selectedBodyIDs`, adjustable live. Starts at `configuration.selectionOutline` (`.selection`). Read for each frame drawn. A width of `0` hides the ring. See [`SelectionOutlineStyle`](Configuration.md#selectionoutlinestyle).

#### `hoverOutline`

```swift
@Published public var hoverOutline: SelectionOutlineStyle
```

Outline ring for `hoveredBodyID` when that body is not also selected, adjustable live. Starts at `configuration.hoverOutline` (`.hover`).

#### `backgroundColor`

```swift
@Published public var backgroundColor: SIMD4<Float>
```

The viewport background in the light appearance, adjustable live. Starts at `configuration.backgroundColor`. `MetalViewportView` observes the controller, so an assignment reaches the view's clear colour with no redraw forced by hand; the grid's colours follow it, as they are derived from the colour the frame clears to. In dark appearance `darkModeBackgroundColor` is used instead, unless that is `nil`.

#### `darkModeBackgroundColor`

```swift
@Published public var darkModeBackgroundColor: SIMD4<Float>?
```

The background colour while the SwiftUI colour scheme is dark, adjustable live, or `nil` to keep `backgroundColor` in both appearances. Starts at `configuration.darkModeBackgroundColor`. A theme switch can set both colours in one turn; each write publishes, and SwiftUI coalesces the updates.

#### `resolvedBackgroundColor(isDark:)`

```swift
public func resolvedBackgroundColor(isDark: Bool) -> SIMD4<Float>
```

The background colour in effect for an appearance, from the live `backgroundColor` and `darkModeBackgroundColor` (`ViewportConfiguration.resolvedBackgroundColor(isDark:)` is the same rule over the creation-time values). `MetalViewportView` calls it with its environment's colour scheme. A host that paints its own chrome to match the viewport reads it too.

#### `edgeIntensity`

```swift
@Published public var edgeIntensity: Float
```

Edge / wireframe intensity. `1` (the default) draws edges fully opaque; lower values make them fainter, more so with depth, and `0` hides them. Values above `1` behave as `1`. Applies to both the quad-expanded and the native edge paths, including arcs and overlay edges. Edge-only bodies (no mesh) ignore it and draw in their body colour.

#### `edgeLineConfiguration`

```swift
@Published public var edgeLineConfiguration: EdgeLineConfiguration
```

Width, dash pattern and quad expansion of the edge lines, adjustable live. Starts at `configuration.edgeLineConfiguration` (`.default`: 1 px, solid). It styles every line that takes the style: a body's edges (an edge-only body's and an overlay-layer body's too), its analytic arcs, and the lattice of a [`Heightfield`](Heightfield.md) in `.wireframe` and `.shadedWithEdges`. The renderer reads it for each frame it draws, so a width or dash change reaches the next frame, and a host's line-width or dashed-line control sets it without recreating the controller (which would lose the camera, the selection and the hover state). The pick footprint of an edge, an arc or a lattice line is as wide as the drawn line, so it follows the new width too: a pick reads the frame last drawn, so the first pick after the next frame drawn sees it. `OffscreenRenderOptions(matching:width:height:)` copies the live value. The value is used as given, with no clamping on the controller, as it is in the configuration. See [`EdgeLineConfiguration`](Configuration.md#edgelineconfiguration).

```swift
controller.edgeLineConfiguration = EdgeLineConfiguration(width: 2)                       // thicker
controller.edgeLineConfiguration = EdgeLineConfiguration(width: 1, dashPattern: .dashed) // dashed
controller.edgeLineConfiguration = .default                                              // back
```

#### `clipPlanes`

```swift
@Published public var clipPlanes: [ClipPlane]
```

Clipping planes for section views. Only planes with `isEnabled == true` are applied by the renderer each frame, and at most `ClipPlane.maxActivePlanes` (4) of them, in array order. Enabled planes past the fourth are ignored; debug builds log a warning when the array is set with more. Clipped geometry is hidden from every drawn pass and from GPU picking (see `ClipPlane`).

#### `measurements`

```swift
@Published public var measurements: [ViewportMeasurement]
```

Committed measurement annotations rendered by `MeasurementOverlay`. Append directly for programmatic annotations, or let the tap-to-measure flow populate it via `measurementMode`.

#### `sceneBounds(of:)`

```swift
public func sceneBounds(of bodies: [ViewportBody]) -> BoundingBox?
```

World-space bounds of the visible geometry-layer `bodies`, for an app that needs the scene's extent on each camera move (to keep a pivot, a clip range or a custom eye near the scene). It reads the cache the controller's dynamic pivot, orthographic eye placement and double-tap focus already use, so it is cheap enough to call on every camera change and an app need not keep a cache of its own (issue #252). `ViewportBody.boundingBox` is the contrast: local, and it reads every vertex on each call.

A body's geometry is scanned the first time the cache sees it, and again only when its bounds change: a new `generation`, or an in-place edit of the content it draws, such as a [`Heightfield`](Heightfield.md) raised or recomputed through its handle. Moving a body by `transform` alone rescans nothing; the cache holds the local box and each call applies the body's current `transform` to it, so the result follows the body. A heightfield body is bounded by its field alone, with its [skirt](Heightfield.md#heightfieldskirt)'s base height included when it has one.

Hidden bodies (`isVisible == false`), `.overlay`-layer bodies and bodies with no geometry are left out, as they are from the scene bounds the renderer frames its shadows and grid with. The result is `nil` when no body is left, an empty array included.

Any list works, a selection as well as the whole scene. The cache is keyed by body `id`, and this call does not evict the bodies it leaves out, so a call with a selection does not make the next call over the whole scene rescan the rest. The one limit is on stale entries: once the cache holds more than twice the largest list it has been given since the viewport last pruned, plus 16, a call drops every entry it was not passed, and the bodies dropped are scanned again when next asked for. The viewport's own calls, which pass the whole scene, drop the entries of bodies no longer in it, so a list with bodies the viewport does not show is scanned again after each of them.

```swift
let bounds = controller.sceneBounds(of: bodies)   // BoundingBox?, world space
if let bounds {
    keepNear(bounds.center, within: bounds.diagonalLength)   // your own camera logic
}
```

---

### Post-Processing

#### `enableDepthOfField`

```swift
@Published public var enableDepthOfField: Bool
```

Whether depth-of-field blur is active. Default `false`. It needs no other effect: the composite pass that draws it runs for it with SSAO and silhouettes off (before 1.3.8 it did not, so nothing was blurred). `.wireframe` and `.unlit` run no composite and draw no depth of field, and `OffscreenRenderer` has none.

```swift
controller.enableSilhouettes = false
controller.dofAperture = 0.6
controller.enableDepthOfField = true
```

#### `dofAperture`

```swift
@Published public var dofAperture: Float
```

DoF aperture value. Smaller = shallower depth of field. Default `2.8`.

#### `dofFocalDistance`

```swift
@Published public var dofFocalDistance: Float
```

DoF focal distance in world units, measured along the line of sight from the eye (in orthographic, from a reference eye in front of the pivot; see below). `0` enables auto-focus on the view depth of the world-space centre of the visible geometry bodies: the pivot's depth (`distance`) plus the centre's depth past the pivot plane, so an off-axis centre is focused on its own plane (issue #215). In orthographic it is measured from a reference eye in front of the pivot, at the distance a perspective camera showing the same height would sit (`orthographicScale / (2 · tan(fieldOfView / 2))`), not from the eye, which is only placed in front of the scene and moves back whenever the scene grows; so the focal plane stays put as the eye moves, follows the pivot, and matches the same framing in perspective (issue #217). Following the pivot, it moves when the dynamic pivot slides along the line of sight, by the depth slid; a focal distance equal to that reference distance focuses on the pivot. Default `0`.

#### `dofMaxBlurRadius`

```swift
@Published public var dofMaxBlurRadius: Float
```

Maximum DoF blur radius in pixels. Default `8.0`.

#### `enableSilhouettes`

```swift
@Published public var enableSilhouettes: Bool
```

Whether screen-space edge silhouettes are drawn, adjustable live. Starts at `configuration.enableSilhouettes` (`true`). The renderers read it, `silhouetteThickness` and `silhouetteIntensity` for each frame, so a change reaches the next frame drawn: an "outline the model" toggle needs no new controller. Turning it off and on again restores the frame it had.

Turning it on later needs nothing the renderer made at creation: the composite pass and the depth prepass it reads have their pipelines from the start, and the single-sample colour and depth they use are made by the first frame that runs the composite. The live renderer runs that composite while SSAO, silhouettes or depth of field is on and the display mode shows surfaces (so not in `.wireframe` or `.unlit`, where this setting has no effect). Details: [Configuration: silhouettes](Configuration.md#enablesilhouettes).

#### `silhouetteThickness`

```swift
@Published public var silhouetteThickness: Float
```

Silhouette edge thickness, adjustable live. Starts at `configuration.silhouetteThickness` (`1`; `2` is thick). Not clamped, as the configuration's is not. No effect while `enableSilhouettes` is `false`.

#### `silhouetteIntensity`

```swift
@Published public var silhouetteIntensity: Float
```

Silhouette edge darkness, adjustable live (`0` invisible, `1` fully dark). Starts at `configuration.silhouetteIntensity` (`0.7`). Not clamped. No effect while `enableSilhouettes` is `false`. At `0` with `enableSilhouettes` on, the composite still runs, as it does for a controller created with `0`.

```swift
controller.enableSilhouettes.toggle()   // "outline the model"
controller.silhouetteThickness = 2      // a heavier line
controller.silhouetteIntensity = 1
```

`OffscreenRenderOptions(matching:width:height:)` copies the current values of all three.

#### `enableTAA`

```swift
@Published public var enableTAA: Bool
```

Whether temporal anti-aliasing is active.

#### `taaBlendFactor`

```swift
@Published public var taaBlendFactor: Float
```

TAA blend factor: `0` = no history, `1` = full history. Default `0.9`.

#### `enableProgressiveAccumulation`

```swift
@Published public var enableProgressiveAccumulation: Bool
```

When `true` (requires `enableTAA`), history weight grows as `N/(N+1)` while nothing in the picture changes, up to 256 frames, giving supersampling during idle. Any change of the picture starts it again (see [`enableTAA`](Configuration.md#enabletaa)). Default `false`.

#### `debugDisableCurvature`

```swift
@Published public var debugDisableCurvature: Bool
```

Debug toggle: disables screen-space curvature enhancement in the shaded fragment shader. Default `false`.

#### `debugDisableTessellation`

```swift
@Published public var debugDisableTessellation: Bool
```

Debug toggle: disables GPU tessellation and mesh shaders and falls back to standard triangles, whatever `renderingQuality` says. Default `false`.

---

### Drawing only on changes

A live view draws a frame only when something that affects the picture has changed, or while a picture is still converging (issue #303). The view's timer still runs at `preferredFramesPerSecond`: at each refresh the renderer compares what a frame would be drawn from with what the last one was, and returns without taking a drawable or encoding a command buffer when nothing differs. The picture on screen is the last frame drawn.

What asks for a frame:

- A new value of a published property of the controller, the camera, `isAnimating` and Low Power Mode included, except the pick results (`pickResult`, `widgetPickResult`, `lastPickNDC`), which nothing draws. The properties are compared by value at every refresh, so setting one to the value it already holds draws nothing and keeps the TAA history (issue #337): a host can write `hoveredBodyID` on every mouse move, or call `animateTo(cameraState, duration: 0)`, at no cost in frames. A value changed and put back between two refreshes draws nothing either. `lightingConfiguration.environmentMapData` over 4096 bytes is compared by its storage, not its bytes, so a new buffer with the same bytes draws one frame. A setting that holds a NaN never equals itself, so the view draws at every refresh while it does.
- The bodies behind the `bodies` binding, compared at every refresh, so a `Binding` that changes without telling SwiftUI is seen. Geometry arrays are compared by the body's generation, the other fields by value.
- A heightfield edit (`replace`, `skirt`, `ramp`, `rampColorSpace`, `recomputeHeightRange()`), from any thread.
- The view's size, drawable size, background colour (which is how an appearance change arrives) and window, and its return to a window.
- The app or a window coming back, a change of screen, and a change of thermal state. These draw the same picture again, so TAA keeps its history.
- The renderer's environment map loads, `clearEnvironmentMap()`, `invalidateBuffers()`, and a frame the GPU failed to draw.
- `setNeedsRedraw()`.

Some pictures take several frames, and the view goes on drawing until they are done:

- TAA draws 16 frames, progressive accumulation 256, and the view then holds that picture. A view that drew at every refresh would go on blending the last jitter sample into it, so the two differ at edge pixels. With TAA off (the default) they are the same bytes.
- With `adaptiveTessellation == false` and `.loadAdaptive`, while the load governor's factor is below `tessellationMaxFactor`, frames go on until it has held for 60, or for 600 frames at most. Within those 600, a step of the factor starts TAA again, so that the held picture is of the factor it ends on.

`performPick` and `performRegionPick` read the pick texture of the last frame drawn, which is the picture on screen, so they answer on an idle view.

The bodies are compared at each refresh, which costs CPU time that grows with the number of bodies. On an M4 MacBook Air an idle view cost 2.5 to 4 ms of CPU a second at 60 refreshes with three bodies and 7 to 16 ms with 2000, against 45 to 98 ms for drawing the three-body scene at every refresh. A getter that builds new bodies on every read gives them new generations each time, so such a view draws every refresh and TAA never accumulates; it already uploaded every buffer again each frame. The controller's settings are compared at each refresh as well (issue #337): about fifty values whatever the scene, a cost that is not in the figures above and has not been measured.

A host that drives a `ViewportRenderer` from its own `MTKView` gets the same behaviour from every call of `draw(in:)`, its `draw()` and `setNeedsDisplay` calls included: a call with nothing new draws nothing. Set `drawsOnlyOnChanges = false` for every call to draw, which a wrapper that adds its own passes to the same drawable after `draw(in:)` needs: a skipped call leaves that drawable without the viewport in it.

#### `drawsOnlyOnChanges`

```swift
@Published public var drawsOnlyOnChanges: Bool
```

Starts at `configuration.drawsOnlyOnChanges` (`true`). With `false` the view draws a frame at every refresh, as it did before issue #303: for a host that measures frame times, or that wants a frame per refresh. Off-screen renders ignore it.

#### `setNeedsRedraw()`

```swift
public func setNeedsRedraw()
```

Asks the live view for one frame (and restarts TAA), for a change the library cannot see. Published properties, the bodies behind the binding and heightfield edits are seen without it. Writing a published property its current value asks for nothing, so use this to draw the same settings again.

```swift
controller.setNeedsRedraw()   // something outside the viewport's inputs changed
controller.drawsOnlyOnChanges = false   // or draw at every refresh
```

### Camera Control

#### `goToStandardView(_:duration:)`

```swift
public func goToStandardView(_ view: StandardView, duration: Float = 0.3)
```

Animates to a preset standard view (`.top`, `.front`, `.right`, `.isometric`, etc.) over `duration` seconds. It keeps the pivot and the view's size; during an animation, the ones that animation is going to (see [calls made during an animation](Camera.md#calls-made-during-an-animation)).

```swift
Button("Top") { controller.goToStandardView(.top) }
Button("ISO") { controller.goToStandardView(.isometric, duration: 0.5) }
```

#### `animateTo(_:duration:)`

```swift
public func animateTo(_ state: CameraState, duration: Float = 0.3)
```

Animates to an arbitrary `CameraState`. Use this to restore saved camera positions. The state is the whole view, so it replaces a running animation outright.

#### `goToRegion(_:duration:)`

```swift
public func goToRegion(_ region: ViewCubeRegion, duration: Float = 0.3)
```

Animates to the orientation corresponding to a `ViewCubeRegion` (face, edge, or corner), preserving the pivot, distance, and projection (during an animation, its destination's). Called by `NavigationCubeView` when the user taps the cube.

#### `focusOn(point:distance:animated:)`

```swift
public func focusOn(
    point: SIMD3<Float>,
    distance: Float? = nil,
    animated: Bool = true
)
```

Moves the camera orbit pivot to `point`. Optionally sets the camera-to-pivot `distance`; if `nil`, the current distance is kept. In orthographic, `distance` zooms instead: `orthographicScale` becomes the height a perspective camera that far away would show, `2 · distance · tan(fieldOfView / 2)` (issue #211). Pass `animated: false` for an instant jump. During an animation, what the call does not set comes from that animation's destination. Either way it stops orbit and pan momentum; previously an instant jump left momentum coasting, which carried the camera straight off the point.

#### `reset(animated:)`

```swift
public func reset(animated: Bool = true)
```

Resets the camera to the initial state defined by `configuration.initialCameraState`. Nothing calls it by default. `MetalViewportView` calls it for any input listed in `GestureConfiguration.resetViewTriggers` (a key combination, a double-click with modifiers, or a double-tap). Apps can also call it from their own menu item or shortcut.

#### `toggleProjection()`

```swift
public func toggleProjection()
```

Toggles between perspective and orthographic projection, animated over 0.3 s. The view keeps its size at the pivot: orthographic takes the height the perspective view showed there, and perspective takes the distance that shows the orthographic height (clamped to the camera controller's distance range). Before issue #208 the other projection's last scale or distance was kept, so the view jumped in size. During an animation it toggles the projection the animation is going to, so two calls in a row cancel out.

#### `handleOrbit(translation:)`

```swift
public func handleOrbit(translation: CGSize)
```

Applies an incremental orbit delta (in points, y down). This is the raw call: the model always turns with the delta, and `GestureConfiguration.dragRotation` is not applied. Prefer `dispatch(_:)` for custom input sources, which applies it.

#### `endOrbit(velocity:)`

```swift
public func endOrbit(velocity: CGSize)
```

Ends an orbit gesture, optionally applying inertia from the release velocity (points per second; the momentum starts at `GestureConfiguration.momentumScale` of it). At low speeds snaps to the nearest standard view's orientation if within 3°, keeping the current projection (previously the snap also switched a perspective camera to orthographic) and, during an animation, the rest of that animation's destination, except in `.firstPerson`, where snapping would move the camera. Also ends the camera controller's orbit drag (`CameraController.endOrbitDrag()`), so the next `handleOrbit` begins a new one. A drag the touch view interrupts (a second finger lands, or the gesture is cancelled) does not end through here, so it never snaps (issue #204).

#### `handlePan(translation:)`

```swift
public func handlePan(translation: CGSize)
```

Applies an incremental pan translation (in points). At the default `GestureConfiguration.panSensitivity` of `1` the pan is 1:1: the point under the pointer (at the pivot's depth in perspective) stays under it. See `CameraController.pan(deltaX:deltaY:)`.

#### `endPan(velocity:)`

```swift
public func endPan(velocity: CGSize)
```

Ends a pan gesture, optionally applying inertia from the release velocity (points per second, scaled by `GestureConfiguration.momentumScale`).

#### `handleZoom(magnification:)`

```swift
public func handleZoom(magnification: CGFloat)
```

Zooms by a scale ratio relative to the current distance.

#### `handleZoom(magnification:centerNormalized:aspectRatio:)`

```swift
public func handleZoom(
    magnification: CGFloat,
    centerNormalized: SIMD2<Float>,
    aspectRatio: Float
)
```

Zooms toward a specific point in NDC (−1…+1 on both axes), so the world point under the pinch centre stays fixed on screen. Used for pinch-to-zoom and scroll-at-cursor.

#### `handleScrollZoom(delta:)`

```swift
public func handleScrollZoom(delta: CGFloat)
```

Applies a scroll-wheel zoom delta toward the view centre.

#### `handleScrollZoom(delta:cursorNormalized:aspectRatio:)`

```swift
public func handleScrollZoom(
    delta: CGFloat,
    cursorNormalized: SIMD2<Float>,
    aspectRatio: Float
)
```

Applies a scroll-wheel zoom delta toward the cursor position in NDC.

#### `handleRoll(angle:)`

```swift
public func handleRoll(angle: CGFloat)
```

Applies an incremental roll (in-plane rotation) in radians.

---

### Toggles & Display Mode

#### `cycleDisplayMode()`

```swift
public func cycleDisplayMode()
```

Advances `displayMode` through all `DisplayMode` cases in order.

#### `toggleViewCube()`

```swift
public func toggleViewCube()
```

Flips `showViewCube`.

#### `toggleAxes()`

```swift
public func toggleAxes()
```

Flips `showAxes`.

#### `toggleGrid()`

```swift
public func toggleGrid()
```

Flips `showGrid`.

---

### Rendering quality

The first four are live (#290): the renderers read them for each frame. The renderer builds its pipelines for the quality and maximum factor the controller was created with, and no pipeline is built later, so those two are down-only: they can go below the created value and come back. To offer a quality switch, create the controller with the highest quality offered.

```swift
let controller = ViewportController(configuration: .cadHighQuality)
controller.renderingQuality = .standard   // stop tessellating
controller.renderingQuality = .enhanced   // and back
```

#### `renderingQuality`

```swift
@Published public var renderingQuality: RenderingQuality
```

Starts at `configuration.renderingQuality`. A value above the created one draws at the created one: the property keeps what you wrote, and `effectiveRenderingQuality` says what is drawn. A controller created with `.maximum` can drop to `.enhanced` or `.standard`.

#### `tessellationMaxFactor`

```swift
@Published public var tessellationMaxFactor: Int
```

Starts at `configuration.tessellationMaxFactor`. Down-only: a value above the created one tessellates as the created one does. Clamped as the configuration's is (`2...64`, rounded up to even) when a frame uses it. No effect at `.standard`.

#### `adaptiveTessellation`

```swift
@Published public var adaptiveTessellation: Bool
```

Starts at `configuration.adaptiveTessellation`. Switches between per-edge adaptive factors and the uniform factor `uniformTessellationFactor` chooses.

#### `uniformTessellationFactor`

```swift
@Published public var uniformTessellationFactor: UniformTessellationFactor
```

Starts at `configuration.uniformTessellationFactor`. Used while `adaptiveTessellation` is `false`. The load governor behind `.loadAdaptive` keeps its state only while it is choosing the factor: switching to another policy and back starts it again at its ceiling ([Configuration: `UniformTessellationFactor`](Configuration.md#uniformtessellationfactor-1)).

`OffscreenRenderOptions(matching:width:height:)` copies the current values of all four, never above the created quality and maximum factor.

#### `effectiveRenderingQuality`

```swift
public var effectiveRenderingQuality: RenderingQuality? { get }
```

The [`RenderingQuality`](Configuration.md#renderingquality) the attached renderer actually draws with, or `nil` before a renderer is attached. Lower than `renderingQuality` when the device can't run it (`.maximum` without mesh shaders runs `.enhanced`; the renderer also logs that fallback once, #161) or when it is above the created quality. Lower too with `debugDisableTessellation` on, and while a Low Power Mode response caps the live view's quality.

---

### Power

In Low Power Mode the live view holds itself back (#290), on by default. What the default changes, and its limits: [Configuration: `LowPowerModeResponse`](Configuration.md#lowpowermoderesponse-1). None of it writes to the controller's other settings, and off-screen renders are not affected.

#### `lowPowerModeResponse`

```swift
@Published public var lowPowerModeResponse: LowPowerModeResponse?
```

Starts at `configuration.lowPowerModeResponse` (`.default`). `nil` opts out.

```swift
controller.lowPowerModeResponse = nil   // e.g. the app's own "full quality on battery saver" switch
```

#### `isLowPowerModeEnabled`

```swift
@Published public private(set) var isLowPowerModeEnabled: Bool
```

Whether the device is in Low Power Mode, whatever the response does about it.

#### `activeLowPowerModeResponse`

```swift
public var activeLowPowerModeResponse: LowPowerModeResponse? { get }
```

The response in force: `lowPowerModeResponse` while the device is in Low Power Mode, else `nil`.

#### `effectivePreferredFramesPerSecond`

```swift
public var effectivePreferredFramesPerSecond: Int { get }
```

`configuration.preferredFramesPerSecond`, or less while a response caps it. `MetalViewportView` and the camera's animation timer use it; a host with its own `MTKView` sets the view's rate from it.

---

### Selection & Picking

#### `pickResult`

```swift
@Published public private(set) var pickResult: PickResult?
```

The most recent pick result for the user-geometry layer, or `nil` if nothing is selected. Updated by `handlePick(result:ndc:)`; from `MetalViewportView` on a tap, or on macOS on the release of a click. Widget-layer picks are routed to `widgetPickResult` instead. The primitive index in it is always exact, on bodies of any size; see [Picking limits](Picking.md#limits).

#### `widgetPickResult`

```swift
@Published public private(set) var widgetPickResult: PickResult?
```

The most recent pick result for the widget layer (bodies with `pickLayer == .widget`). Kept at its last value across miss-taps; the external consumer (e.g. OCCTSwiftAIS) decides when to clear it via `clearWidgetPick()`.

#### `selectedBodyIDs`

```swift
@Published public var selectedBodyIDs: Set<String>
```

The set of selected body IDs. Bodies in this set render with a highlight outline, styled by [`selectionOutline`](#selectionoutline) (colour and pixel width; it starts at `ViewportConfiguration.selectionOutline` and can change live). Assign directly for programmatic selection, or use `selectBody(_:toggle:)` / `deselectAll()`.

#### `hoveredBodyID`

```swift
@Published public var hoveredBodyID: String?
```

The ID of the hovered body (macOS mouse hover), or `nil`.

#### `lastPickNDC`

```swift
@Published public private(set) var lastPickNDC: SIMD2<Float>
```

NDC coordinates (−1…+1) of the most recent pick tap or click, for sub-body operations. On macOS they are where the button went down, set on release.

#### `lastPickModifiers`

```swift
public private(set) var lastPickModifiers: ViewportModifierKeys
```

The modifier keys held when the button went down for the click that was last published (macOS); empty on iOS / visionOS and after a pick you route yourself through `handlePick` or `handleMeasurementPick`. It is set before the pick is published, so `onPick` and `onWidgetPick` can read it. It is not `@Published`: read it where the pick arrives.

```swift
controller.onPick = { [weak controller] result in
    guard let controller, let result else { return }
    controller.selectBody(result.bodyID, toggle: controller.lastPickModifiers.contains(.shift))
}
```

#### `selectionFilter`

```swift
public var selectionFilter: PickResultFilter?
```

Optional filter constraining the user-geometry pick stream. A pick that fails the filter is treated as a miss (clearing `pickResult`). Widget-layer picks bypass the filter.

#### `pickableKinds`

```swift
@Published public var pickableKinds: Set<PrimitiveKind>
```

The kinds the pick pass writes, adjustable live. Starts at `configuration.pickingConfiguration.pickableKinds` (every kind). Set it from the app's own face / edge / vertex choice, separately from the display mode, and the next pick returns that kind: with `[.face]`, a pixel on an edge's pick band returns the face under it; set back to all three and it returns the edge. A pick reads the frame last drawn, so the change is read from the next frame drawn, which in a running view is the next display refresh. A pick taken before that frame reads the last one, except that the `pickRadius` neighbourhood choice already filters by the new set. See [Picking: Picking one kind](Picking.md#picking-one-kind).

#### `pickFollowsDisplayMode`

```swift
@Published public var pickFollowsDisplayMode: Bool
```

Whether what the pick pass writes follows the display mode, adjustable live. Starts at `configuration.pickingConfiguration.followsDisplayMode` (`true`). Read for each frame, like `pickableKinds`; it also decides which arcs the frame samples for the pick, so the arcs a mode hides are sampled from the next frame when it turns `false`. See [Picking: Picking independent of the display mode](Picking.md#picking-independent-of-the-display-mode).

#### `pickRadius`

```swift
@Published public var pickRadius: Int
```

Pick tolerance in pixels for `performPick(at:completion:)`, adjustable live and clamped to `0...32` on set. Starts at `configuration.pickingConfiguration.pickRadius` (0, the exact pixel). It is read when a pick is taken, so the next pick uses the new value with no frame in between.

```swift
controller.pickFollowsDisplayMode = false      // pick regardless of how the model is drawn
controller.pickableKinds = [.edge]             // the user chose "pick edges"
controller.pickRadius = 4
// ... later, "pick faces":
controller.pickableKinds = [.face]
```

`PickingConfiguration.isEnabled` is not live: a controller made with picking disabled has no pick pass, and one made with it enabled keeps it.

#### `onPick`

```swift
public var onPick: ((PickResult?) -> Void)?
```

Callback invoked whenever a user-geometry pick resolves (including misses, where the argument is `nil`). From `MetalViewportView` on macOS that is on the release of a click, and never for a drag ([when a tap or click picks](Picking.md#when-a-tap-or-click-picks)).

#### `onWidgetPick`

```swift
public var onWidgetPick: ((PickResult?) -> Void)?
```

Callback invoked whenever a widget-layer pick resolves. On macOS that is as the button goes down, without waiting for the release, so a gizmo drag can start from it.

#### `handlePick(result:)`

```swift
public func handlePick(result: PickResult?)
```

Routes a GPU pick result to the appropriate stream. Normally called by the view layer; call this from a custom renderer or test harness.

#### `handlePick(result:ndc:)`

```swift
public func handlePick(result: PickResult?, ndc: SIMD2<Float>)
```

As `handlePick(result:)`, additionally recording `ndc` in `lastPickNDC`.

#### `performRegionPick(pixelRect:completion:)`

```swift
public func performRegionPick(
    pixelRect: CGRect, completion: @escaping @Sendable ([PickResult]) -> Void)
```

Reads a rectangle of the pick texture in one GPU round trip and completes with every distinct primitive that shows in it, in scan order of first appearance. `pixelRect` is in drawable pixels (see `drawablePixelSize`) and is clamped to the texture. Applies `selectionFilter` (a widget-layer result bypasses it) and does not update `pickResult` or fire `onPick`. See [Picking a region](Picking.md#picking-a-region).

#### `performRegionPick(pixelRect:around:completion:)`

```swift
public func performRegionPick(
    pixelRect: CGRect, around: SIMD2<Int>,
    completion: @escaping @Sendable ([RegionPickHit]) -> Void)
```

The same primitives, nearest first (#275): ordered by the distance from the `around` pixel to the pixel of the rectangle where each shows nearest, each as a [`RegionPickHit`](Picking.md#regionpickhit) carrying that pixel. For a touch, pass a fingertip-sized square centred on the tap as `pixelRect` and the tap as `around`: one readback replaces the exact pixel and three growing squares. Applies `selectionFilter` as the plain form does. The metric, the tie-break and what "nearest" means are under [Nearest first](Picking.md#nearest-first).

```swift
controller.performRegionPick(pixelRect: square, around: tap) { hits in
    let faces = hits.filter { $0.result.kind == .face }  // nearest the tap first
}
```

#### `selectBody(_:toggle:)`

```swift
public func selectBody(_ bodyID: String, toggle: Bool = false)
```

Selects a body by ID. When `toggle` is `true`, the body is added to or removed from `selectedBodyIDs` (multi-select); when `false`, `selectedBodyIDs` is replaced with just this ID.

```swift
// Single-select on pick:
controller.selectBody(result.bodyID)

// Add to existing selection:
controller.selectBody(result.bodyID, toggle: true)
```

#### `deselectAll()`

```swift
public func deselectAll()
```

Clears `selectedBodyIDs`.

#### `clearSelection()`

```swift
public func clearSelection()
```

Clears `pickResult`, clears `selectedBodyIDs`, and fires `onPick(nil)`.

#### `clearWidgetPick()`

```swift
public func clearWidgetPick()
```

Clears `widgetPickResult` and fires `onWidgetPick(nil)`.

---

### Measurement

#### `measurementMode`

```swift
@Published public var measurementMode: MeasurementMode
```

Active measurement mode. When not `.none`, taps on geometry feed the measurement accumulator instead of the selection stream. Changing the mode discards any in-progress points. Default `.none`.

| Value | Points needed |
|---|---|
| `.none` | none |
| `.distance` | 2 (start, end) |
| `.angle` | 3 (armA, vertex, armB) |
| `.radius` | 2 (center, edge point) |

#### `pendingMeasurementPoints`

```swift
@Published public private(set) var pendingMeasurementPoints: [SIMD3<Float>]
```

World-space points accumulated so far for the in-progress measurement, in tap order. Expose these to drive a rubber-band line overlay before the measurement commits.

#### `pointCount(for:)`

```swift
public nonisolated static func pointCount(for mode: MeasurementMode) -> Int
```

Returns the number of world-space points required before a measurement in `mode` is committed. Returns `0` for `.none`.

#### `addMeasurementPoint(_:)`

```swift
public func addMeasurementPoint(_ point: SIMD3<Float>)
```

Feeds a world-space point into the active measurement. When enough points for the current mode are accumulated, a `ViewportMeasurement` is appended to `measurements` and `pendingMeasurementPoints` is cleared. A no-op when `measurementMode == .none`. `MetalViewportView` calls this automatically on tap; call it directly for programmatic measurement.

#### `handleMeasurementPick(result:ndc:bodies:aspectRatio:)`

```swift
public func handleMeasurementPick(
    result: PickResult?,
    ndc: SIMD2<Float>,
    bodies: [ViewportBody],
    aspectRatio: Float
)
```

Converts a GPU pick result into a world-space surface point (ray / triangle intersection, respecting the body's transform) and feeds it to `addMeasurementPoint(_:)`. Only `.face` picks are accepted; edge / vertex picks and misses are ignored. On a heightfield body the point is where the tap's ray meets the field's full-resolution surface (`Heightfield.raycast`, as in `refinePick`), through the body's transform; a ray that passes beside the field adds no point. Called by `MetalViewportView` while `measurementMode != .none`.

#### `cancelPendingMeasurement()`

```swift
public func cancelPendingMeasurement()
```

Discards in-progress points without committing a measurement. `measurementMode` is unchanged.

```swift
// Cancel in-progress angle measurement:
controller.cancelPendingMeasurement()
```

#### `clearMeasurements()`

```swift
public func clearMeasurements()
```

Removes all committed measurements from `measurements` and clears any in-progress points.

---

### Keyboard

#### `handleKeyPress(_:modifiers:)`

```swift
@discardableResult
public func handleKeyPress(_ key: Character, modifiers: ViewportModifierKeys) -> Bool
public func handleKeyPress(_ key: Character)  // same, with no modifiers held
```

Processes a single keystroke. Checks `StandardView.keyboardShortcut` and `DisplayMode.keyboardShortcut`; the first match executes the corresponding action and returns `true`. The shortcuts are bare keys, so a press with ⌘, ⌃ or ⌥ held is ignored and returns `false`. App shortcuts such as ⌘F or ⌘W therefore pass through instead of switching to the front view or wireframe. Wire this to an `onKeyPress` modifier, passing the modifiers along.

```swift
.onKeyPress { press in
    var modifiers: ViewportModifierKeys = []
    if press.modifiers.contains(.command) { modifiers.insert(.command) }
    if press.modifiers.contains(.control) { modifiers.insert(.control) }
    if press.modifiers.contains(.option) { modifiers.insert(.option) }
    let key = press.characters.first ?? " "
    return controller.handleKeyPress(key, modifiers: modifiers) ? .handled : .ignored
}
```

Previously the single-argument form was the only one, so ⌘F reached it as a bare "f" and switched to the front view.

---

### Input Dispatch

#### `dispatch(_:)`

```swift
public func dispatch(_ event: ViewportInputEvent)
```

The single entry point for portable input. `MetalViewportView` calls this for every gesture; custom input sources (visionOS spatial input, tests, scripting) produce the same events.

`onInputEvent` fires before any interpretation, so observers see every event regardless of how it is handled.

```swift
// Synthetic orbit from an external gamepad:
controller.dispatch(.dragChanged(
    delta: SIMD2<Float>(dx, dy),
    modifiers: []
))
```

#### `onInputEvent`

```swift
public var onInputEvent: ((ViewportInputEvent) -> Void)?
```

Observational callback fired for every event passed to `dispatch(_:)`. Does not affect how the event is interpreted. Useful for HUD input inspectors and debugging.

---

## ViewportInputEvent

```swift
public enum ViewportInputEvent: Sendable, Equatable
```

Platform-neutral viewport input event. Pass to `ViewportController.dispatch(_:)`. All deltas and velocities are in points / points-per-second; sign conventions and gesture-action mapping live in the dispatch layer, not the platform translation layer.

| Case | Description |
|---|---|
| `.dragChanged(delta:modifiers:)` | Primary pointer drag (mouse on macOS, single finger on iOS) |
| `.dragEnded(velocity:modifiers:)` | Release with velocity for inertia |
| `.twoFingerPanChanged(translation:)` | Two-finger pan translation |
| `.twoFingerPanEnded(velocity:)` | Two-finger pan release |
| `.pinchChanged(scale:)` | Pinch, incremental scale ratio (1.0 = no change) |
| `.pinchAtChanged(scale:centerNDC:aspectRatio:)` | Pinch with known gesture centre in NDC |
| `.pinchEnded` | Pinch gesture ended |
| `.rotateChanged(radians:)` | In-plane rotation, incremental radians |
| `.rotateEnded` | Rotation gesture ended |
| `.scroll(delta:cursorNDC:aspectRatio:)` | Scroll-wheel zoom toward cursor (macOS) |
| `.tap(ndc:count:)` | Tap / click; `count >= 2` runs a matching `resetViewTriggers` entry or `doubleTap` / `doubleClick` (nothing by default) |
