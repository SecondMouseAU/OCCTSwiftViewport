---
title: Getting Started
parent: Cookbook
nav_order: 1
---

# Getting Started

<script type="module" src="https://cdn.jsdelivr.net/npm/@google/model-viewer/dist/model-viewer.min.js"></script>

<model-viewer src="../../models/rounded-block.glb" camera-controls auto-rotate environment-image="neutral" exposure="1.1" shadow-intensity="1" style="width:340px;height:300px;background:#eef1f5;border-radius:6px"></model-viewer>

*The viewport rendering a solid (interactive).*


This page takes you from a blank SwiftUI project to a Metal 3D viewport with an
interactive primitive on screen. It covers the minimum viable setup and points you
toward the other cookbook pages for depth.

---

## Add the package

In `Package.swift` (or via Xcode's package manager UI):

```swift
// Package.swift
dependencies: [
    .package(url: "https://github.com/SecondMouseAU/OCCTSwiftViewport.git", from: "1.3.8"),
],
targets: [
    .target(
        name: "YourApp",
        dependencies: [
            .product(name: "OCCTSwiftViewport", package: "OCCTSwiftViewport"),
        ]
    ),
]
```

If you also need to load STEP/STL files or work with OCCTSwift geometry, add
`OCCTSwiftTools` as well. It provides `CADFileLoader` and converter utilities on top
of the viewport, and it is a product of a separate package,
[OCCTSwiftInteraction](https://github.com/SecondMouseAU/OCCTSwiftInteraction). Add
these to the same manifest:

```swift
// in `dependencies`
.package(url: "https://github.com/SecondMouseAU/OCCTSwift.git", from: "4.0.1"),
.package(url: "https://github.com/SecondMouseAU/OCCTSwiftInteraction.git", from: "3.0.0"),

// in the target's `dependencies`
.product(name: "OCCTSwift", package: "OCCTSwift"),
.product(name: "OCCTSwiftTools", package: "OCCTSwiftInteraction"),
```

OCCTSwift downloads the OCCT xcframework on the first resolve (about 150 MB to download,
600 MB unpacked). That framework has iOS and macOS slices only, so the bridge does not
build for visionOS.

**Requirements:** iOS 18+ / macOS 15+ / visionOS 1+ for the viewport (the bridge is iOS and macOS only), Swift 6, Xcode 16.

---

## Drop a viewport into a SwiftUI view

Two objects do almost all the work:

| Type | Role |
|------|------|
| `ViewportController` | `@MainActor ObservableObject` — camera, display mode, selection, HUD |
| `MetalViewportView` | SwiftUI view wrapping MTKView — gestures, overlay, render loop |

`MetalViewportView` takes a `ViewportController` and a `Binding<[ViewportBody]>`.
`ViewportBody` is the geometry-source-agnostic input type: interleaved vertex/normal
data + triangle indices + optional edge polylines.

```swift
import SwiftUI
import OCCTSwiftViewport

struct ContentView: View {
    // ViewportController holds all mutable viewport state.
    // The .cad preset enables turntable rotation, the ViewCube, axes, and grid.
    // @State, not @StateObject: the camera moving does not re-evaluate this view.
    @State private var controller = ViewportController(configuration: .cad)

    // Bodies live in @State so SwiftUI owns the binding lifetime.
    @State private var bodies: [ViewportBody] = [
        .box(id: "box1",
             width: 2, height: 1, depth: 1,
             color: SIMD4<Float>(0.5, 0.7, 1.0, 1.0)),
    ]

    var body: some View {
        MetalViewportView(controller: controller, bodies: $bodies)
            .ignoresSafeArea()
    }
}
```

Run it — you get a shaded blue box with orbit, pan, pinch-to-zoom, and a ViewCube
in the corner. On macOS, drag to orbit, ⌥-drag to pan, and scroll to zoom.

The controller is an `ObservableObject` that publishes on every camera step. Held
with `@StateObject`, it would make SwiftUI run this view's `body` on each of them;
held with `@State` it does not, and the viewport still updates because
`MetalViewportView` observes the controller itself. The reference explains the
pattern and its consequences once:
[Holding the controller](../../reference/Views.md#holding-the-controller).

---

## Built-in primitives

Three static factories on `ViewportBody` generate ready-to-render geometry with
correct normals and edge polylines:

```swift
import OCCTSwiftViewport

// Box — flat-shaded faces, 12 edge polylines; 1.0 tall along Z
let box = ViewportBody.box(
    id: "myBox",
    width: 2.0,
    height: 1.0,
    depth: 0.5,
    color: SIMD4<Float>(0.8, 0.6, 0.3, 1.0),
    up: .z
)

// Cylinder — upright, along the Z axis
let cyl = ViewportBody.cylinder(
    id: "myCyl",
    radius: 0.5,
    height: 2.0,
    segments: 64,                              // radial facets
    color: SIMD4<Float>(0.4, 0.8, 0.4, 1.0),
    up: .z
)

// UV sphere, poles on Z
let sphere = ViewportBody.sphere(
    id: "mySphere",
    radius: 1.0,
    segments: 48,                              // longitudinal
    rings: 32,                                 // latitudinal
    color: SIMD4<Float>(0.9, 0.3, 0.3, 1.0),
    up: .z
)
```

The viewport is Z-up. The factories default to `up: .y` only for source compatibility, so pass
`up: .z` to have a primitive stand on the grid.

All defaults are already set, so `.box(id: "b")` gives a 1×1×1 grey box if you just
need something on screen fast.

---

## ViewportController at a glance

`ViewportController` is the central hub. Everything the viewport can do is accessible
through it:

```swift
import OCCTSwiftViewport

// -- Configuration presets --
// .cad            turntable + ViewCube + axes + grid  (default for CAD tools)
// .modelViewer    arcball, no HUD                     (product viewers)
// .architectural  turntable, architectural lighting, longer camera distance
// .performance    shadows/SSAO/MSAA off — best for large many-body scenes
// .cadHighQuality PN-triangle tessellation on — smooth silhouettes
let controller = ViewportController(configuration: .cad)

// -- Display mode --
controller.displayMode = .shadedWithEdges   // .wireframe / .shaded / .shadedWithEdges
                                            // .flat / .unlit / .xray / .rendered

// -- HUD visibility --
controller.showViewCube = true
controller.showAxes = false
controller.showGrid = false
controller.showOrientationGnomon = true
controller.showScaleBar = true

// -- Grid, sized to the scene once it is known --
controller.gridBaseSpacing = 25.4   // lines on whole inches for a scene held in millimetres
controller.gridSize = 0             // unbounded

// -- Edge lines: width and dash, from a line-style control --
controller.edgeLineConfiguration = EdgeLineConfiguration(width: 2, dashPattern: .dashed)

// -- Theme: selection colour and background, switchable without a new controller --
controller.selectionOutline = SelectionOutlineStyle(color: SIMD3(1.0, 0.6, 0.1), width: 4)
controller.selectionTint = SelectionTintStyle(color: SIMD3(1.0, 0.6, 0.1), strength: 0.2)
controller.backgroundColor = SIMD4(0.98, 0.97, 0.94, 1)           // light appearance
controller.darkModeBackgroundColor = SIMD4(0.08, 0.08, 0.1, 1)    // dark appearance

// -- Camera: animate to a standard view --
controller.goToStandardView(.top)                   // .front .back .right .left .bottom
controller.goToStandardView(.isometricFrontRight)   // isometric diagonal views
controller.goToStandardView(.front, duration: 0.5)  // custom animation duration

// -- Camera: toggle perspective / orthographic --
controller.toggleProjection()

// -- Camera: reset --
controller.reset()

// -- Selection --
controller.selectBody("myBox")
controller.selectBody("myCyl", toggle: true)    // multi-select
controller.deselectAll()
controller.clearSelection()
```

`ViewportController.init(configuration:)` accepts any `ViewportConfiguration` —
you can also build a custom one if no preset fits (see the Configuration page).

---

## Putting multiple bodies on screen

`bodies` is a plain `[ViewportBody]` binding — update it with normal SwiftUI
state mutations:

```swift
struct MultiBodyDemo: View {
    @State private var controller = ViewportController(configuration: .cad)
    @State private var bodies: [ViewportBody] = []

    var body: some View {
        VStack {
            MetalViewportView(controller: controller, bodies: $bodies)
                .ignoresSafeArea()

            HStack {
                Button("Add Box") {
                    let id = "box-\(bodies.count)"
                    let offset = Float(bodies.count) * 2.5
                    var body = ViewportBody.box(
                        id: id,
                        color: SIMD4<Float>(0.5, 0.7, 1.0, 1.0)
                    )
                    // Translate via the per-body transform — no re-upload needed.
                    body.transform = simd_float4x4(translation: SIMD3<Float>(offset, 0, 0))
                    bodies.append(body)
                }

                Button("Clear") {
                    bodies.removeAll()
                }
            }
            .padding()
        }
    }
}

// Helper: translation-only 4×4 matrix
extension simd_float4x4 {
    init(translation t: SIMD3<Float>) {
        self = matrix_identity_float4x4
        columns.3 = SIMD4<Float>(t.x, t.y, t.z, 1)
    }
}
```

`ViewportBody` has a `transform: simd_float4x4` property (default: identity) that
the renderer applies per-body in the vertex shader. Mutating `transform` moves a
body without re-uploading its vertex data.

---

## Reacting to selection

Tapping geometry sets `ViewportController.pickResult` and updates
`selectedBodyIDs`. Show a value in a small subview that observes the controller,
so that only that subview is re-evaluated when the controller changes
([why](../../reference/Views.md#holding-the-controller)):

```swift
struct SelectionDemo: View {
    @State private var controller = ViewportController(configuration: .cad)
    @State private var bodies: [ViewportBody] = [
        .sphere(id: "s1", color: SIMD4<Float>(0.9, 0.3, 0.3, 1.0)),
        .box(id: "b1",    color: SIMD4<Float>(0.3, 0.6, 0.9, 1.0)),
    ]

    var body: some View {
        VStack {
            MetalViewportView(controller: controller, bodies: $bodies)
                .ignoresSafeArea()

            // Show the selected body ID under the viewport.
            SelectionLabel(controller: controller)
        }
        // Or react programmatically via the onPick callback:
        .onAppear {
            controller.onPick = { result in
                guard let result else { return }
                print("Picked body \(result.bodyID), face \(result.triangleIndex)")
            }
        }
    }
}

// Reads a published value, so it observes the controller.
struct SelectionLabel: View {
    @ObservedObject var controller: ViewportController

    var body: some View {
        if let id = controller.selectedBodyIDs.first {
            Text("Selected: \(id)")
                .padding()
        }
    }
}
```

`pickResult` is `@Published`, so `.onReceive(controller.$pickResult) { result in ... }`
or any other Combine subscription works too. `.onChange(of: controller.pickResult)`
works only in a view that observes the controller, such as `SelectionLabel`: in
`SelectionDemo`, which holds it with `@State`, the action would not run when the
pick happens, only the next time something else updates the view
([Holding the controller](../../reference/Views.md#holding-the-controller)).

---

## Next steps

- **Camera** — `CameraState`, `CameraController`, `focusOn`, `animateTo`, fit-to-scene
- **Custom geometry** — building a `ViewportBody` from your own vertex/index arrays
- **Display & lighting** — `LightingConfiguration` presets, shadows, environment maps
- **Picking & selection** — `PickResult`, `PickResultFilter`, face/edge/vertex IDs
- **Measurements** — tap-to-measure distance, angle, and radius overlays
- **Offscreen rendering** — `OffscreenRenderer` for headless snapshots and thumbnails
