# OCCTSwiftMetalDemo

A gallery of OCCTSwift shown in OCCTSwiftViewport, with the viewport's own tools (selection,
materials, CAD file loading, script watcher, input inspector) and a headless runner.

It is a **separate package** from the root library because it depends on the kernel (`OCCTSwift`,
`from: 4.0.1`) and the bridge (`OCCTSwiftTools`, a product of `OCCTSwiftInteraction`,
`from: 3.2.1`), and `OCCTSwiftTools` depends back on `OCCTSwiftViewport`. Keeping the demo here
stops that cycle reaching the published manifest, which has no dependencies. See the comment in
`Package.swift`. `project.yml` at the repository root carries the same two floors.

## Run

```bash
# from the repository root
swift run --package-path Examples/MetalDemo OCCTSwiftMetalDemo
```

Headless, without opening a window:

```bash
swift build --package-path Examples/MetalDemo
demo=Examples/MetalDemo/.build/debug/OCCTSwiftMetalDemo
$demo --list-demos                               # areas and titles
$demo --test-all-demos --render                  # the check to run before a change lands
$demo --test-all-demos --render --snapshots out  # also writes one PNG per demo
$demo --test-all-demos --only curve2D/           # ids containing the text
$demo --test-all-demos --iterations 3 --render   # leak check (scripts/overnight-stress.sh)
```

A demo fails when it throws, fails an expectation, adds no body with geometry, has a coordinate
that is not finite or is beyond 1e5, reports `nan`, `inf` or a `1e+10` sentinel, records no
summary, or (with `--render`) lights fewer than 120 of 65,536 pixels. The runner cannot tell a
wrong picture from a right one: look at the snapshots.

## Building from a worktree

SwiftPM takes a path dependency's identity from its directory name, so the demo resolves only
when the checkout's directory is named `OCCTSwiftViewport`. A symlink of that name does not help,
because SwiftPM resolves it. Make a directory of that name that holds links to the contents:

```bash
shadow=/path/outside/the/repository/OCCTSwiftViewport
mkdir -p "$shadow/Examples/MetalDemo"
for f in Package.swift Sources Tests; do ln -s "$PWD/$f" "$shadow/$f"; done
for f in Package.swift Sources scripts; do ln -s "$PWD/Examples/MetalDemo/$f" "$shadow/Examples/MetalDemo/$f"; done
swift build --package-path "$shadow/Examples/MetalDemo"
```

SwiftPM also prints a "conflicting identity for occtswiftviewport" warning, because this package
reaches the library twice: by `path: "../.."` and, through `OCCTSwiftTools`, by URL. The path
wins, which is what is wanted.

## iOS

```bash
xcodegen
xcodebuild -project OCCTSwiftViewport.xcodeproj -scheme OCCTSwiftMetalDemo_iOS \
  -destination generic/platform=iOS build CODE_SIGNING_ALLOWED=NO
```

## Layout

`Sources/OCCTSwiftMetalDemo/Demos/` holds the gallery. One file covers one area of OCCTSwift's
`docs/reference`, and its header comment names the pages. `DemoCatalog.swift` lists the files in
sidebar order, and `DemoArea` (in `Demo.swift`) names the groups.

| Demo file | Reference pages |
|---|---|
| `Shape*Demos.swift` | `Shape`, `Shape-Features`, `Shape-Builders-1` and `-2`, `Shape-Completions`, `Shape-Healing`, `Shape-Measurement`, `Shape-Recognition`, `Shape-HLR-Geom` |
| `GPropsDemos.swift` | `GProps`, `Matrix` |
| `WireDemos`, `EdgeFaceDemos` | `Wire`, `Edge`, `Face` |
| `Curve2D*Demos.swift` | `Curve2D`, `-Analysis`, `-Analytic-Types`, `-Constraint-Solvers`, `Geometry2D` |
| `Curve3D*Demos.swift` | `Curve3D`, `-Construction`, `-Analytic-Types`, `-Analysis`, `CurveAdaptors` |
| `Surface*Demos.swift` | `Surface`, `-Analytic-Types`, `-Advanced`, `-BSpline-Bezier`, `-Analysis` |
| `MeshDemos`, `ExchangeDemos`, `VectorExportDemos` | `Mesh`, `Exporter`, `Export-Vector` |
| `Document*Demos.swift` | `Document` and the `Document-*` pages |
| `BRepGraphDemos.swift` | `BRepGraph*` |
| `AnnotationDemos`, `DrawingDemos` | `Annotation`, `DrawingAnnotation`, `Drawing`, `Drawing-Automation` |
| `ConstructionDemos`, `RecognitionDemos` | `Construction`, `FeatureRecognition`, `FeatureReconstructor` |
| `SheetMetalThreadDemos.swift` | `SheetMetal`, `ThreadFeatures` |
| `ColorDisplayDemos`, `SelectionDateDemos` | `Color-Material`, `Display`, `Selection`, `DateTime` |
| `GeometrySolverDemos`, `MeasurementDemos` | `GeometrySolvers`, `Measurement` |
| `PlatformDemos.swift` | `Kernel`, `Diagnostics`, `IOStatus`, `Concurrency` |

A demo is a `Demo(area, name, title) { scene in ... }`. Everything it shows goes through the
`DemoScene`: `require` turns a nil into a recorded failure, `expect` records a condition, `num`
refuses a value that is not finite, `note` is the one-line summary shown under the viewport, and
the `add`, `line`, `marker` and `arrow` helpers build the bodies. Put a new file's `all` in
`DemoCatalog`.

`GeometryUtils.swift` and `MeshVertexReader.swift` are also built by
`Examples/MeshVertexReaderCheck` through symlinks, so do not move them.

## Regenerating at the next OCCTSwift major

The demos were written from the reference of OCCTSwift 4.0.1. At a new major, write them from
the reference again rather than patching the old calls: a patched call still compiles when the
library's advice has moved to another one.

1. Record what the current demos use, before touching them:
   `Examples/MetalDemo/scripts/api-coverage.sh dump /tmp/before.symbols`
2. Raise the floors in `Package.swift` here and in `project.yml`. Raise Interaction with
   OCCTSwift, since its major follows the kernel's.
3. Read the reference at the tag, one page at a time, and rewrite that page's file. Confirm
   signatures against the resolved sources under `.build/checkouts`, never from memory.
4. Add demos for new pages that have something to show.
5. `Examples/MetalDemo/scripts/api-coverage.sh diff /tmp/before.symbols` lists what the old
   demos used and the new ones do not. Every line is either a gap to fill or something removed
   from OCCTSwift. It also lists the demo's own extensions of OCCTSwift types and a few type
   names whose members are used without naming the type.
6. Run `--test-all-demos --render --snapshots out` and look at every picture.
7. Build the iOS scheme, and update the area table above and the UI smoke test's list in
   `UITests/OCCTSwiftMetalDemoUITests/DemoSmokeTests.swift`.
8. Rewrite the timing baseline that `scripts/overnight-stress.sh` checks against, on an idle
   Mac: `--test-all-demos --iterations 3 --render --write-baseline Tests/baselines/demo-timings.json`.
