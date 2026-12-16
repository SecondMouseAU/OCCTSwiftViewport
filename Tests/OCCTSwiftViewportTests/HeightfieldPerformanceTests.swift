// HeightfieldPerformanceTests.swift
// OCCTSwiftViewport Tests
//
// Frame-time measurements for a 2000 x 2000-cell field, with and without 200
// edits of 130 x 120 cells per frame. Hardware-dependent, so nothing here asserts a timing and the
// whole suite runs only with `VIEWPORT_HEIGHTFIELD_PERF=1`:
//
//     VIEWPORT_HEIGHTFIELD_PERF=1 swift test -c release -Xswiftc -enable-testing \
//         --filter HeightfieldPerformanceTests
//
// Run it in a RELEASE build: a debug build's GPU times are 2 to 4 times worse and its CPU times
// far worse, and say nothing about release.
//
// Each scenario prints its median CPU and GPU milliseconds over the measured frames. `latticeCost`
// (#254, #263) draws the `.wireframe` lattice, or the lattice over the surface in
// `.shadedWithEdges`, and the shaded surface alternately, frame by frame, because the GPU's clock
// state otherwise moves one variant's figure against the next.

import Foundation
import Testing
import simd

@testable import OCCTSwiftViewport

@MainActor
@Suite(
    "Heightfield performance (VIEWPORT_HEIGHTFIELD_PERF=1)",
    .enabled(if: ProcessInfo.processInfo.environment["VIEWPORT_HEIGHTFIELD_PERF"] == "1"),
    .serialized)
struct HeightfieldPerformanceTests {

    struct Sample {
        var replaceMs: Double
        var updateMs: Double
        var planMs: Double
        var encodeMs: Double
        var gpuMs: Double
        var uploadedBytes: Int
        var uploadedTiles: Int
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }

    /// Renders `frames` frames of a camera orbiting the field, applying `edits(frame)` before each,
    /// and returns the per-frame samples after `warmup` frames.
    private func run(
        width: Int, height: Int, msaa: Int, frames: Int, warmup: Int = 8,
        edits: (Heightfield, Int) -> Void
    ) throws -> [Sample] {
        guard let renderer = OffscreenRenderer() else {
            Issue.record("Metal device unavailable; skipping")
            return []
        }
        let field = try HeightfieldScene.terrainField(width: 2000, height: 2000)
        let body = HeightfieldScene.body(field)
        var samples: [Sample] = []
        for frame in 0..<(frames + warmup) {
            // The camera moves every frame, so every frame re-plans its levels.
            let angle = Float(frame) * 0.03
            let camera = CameraState(
                rotation: simd_quatf(angle: angle, axis: SIMD3(0, 0, 1))
                    * simd_quatf(angle: 0.9, axis: SIMD3(1, 0, 0)),
                distance: 2600, pivot: SIMD3(1000, 1000, 0))
            var options = HeightfieldScene.options(width: width, height: height, camera: camera)
            options.msaaSampleCount = msaa
            let editStart = DispatchTime.now().uptimeNanoseconds
            edits(field, frame)
            let replaceMs = Double(DispatchTime.now().uptimeNanoseconds - editStart) * 1e-6
            let state = renderer.heightfieldState(forBodyID: "field")
            let bytesBefore = state?.uploadedBytes ?? 0
            let tilesBefore = state?.uploadedTiles ?? 0
            _ = renderer.render(bodies: [body], options: options)
            guard frame >= warmup, let state = renderer.heightfieldState(forBodyID: "field") else {
                continue
            }
            samples.append(
                Sample(
                    replaceMs: replaceMs, updateMs: state.lastUpdateSeconds * 1e3,
                    planMs: state.lastPlanSeconds * 1e3,
                    encodeMs: renderer.lastEncodeSeconds * 1e3,
                    gpuMs: renderer.lastGPUSeconds * 1e3,
                    uploadedBytes: state.uploadedBytes - bytesBefore,
                    uploadedTiles: state.uploadedTiles - tilesBefore))
        }
        return samples
    }

    private func report(_ name: String, _ samples: [Sample]) {
        func m(_ key: KeyPath<Sample, Double>) -> Double {
            Self.median(samples.map { $0[keyPath: key] })
        }
        let bytes = Self.median(samples.map { Double($0.uploadedBytes) })
        let tiles = Self.median(samples.map { Double($0.uploadedTiles) })
        let line = String(
            format:
                "PERF %@: gpu %.2f ms, encode (CPU, whole render) %.2f ms [update %.2f, plan %.2f], "
                + "replace x200 %.2f ms, upload %.1f MB (%.0f tiles)",
            name, m(\.gpuMs), m(\.encodeMs), m(\.updateMs), m(\.planMs), m(\.replaceMs),
            bytes / 1_048_576, tiles)
        print(line)
    }

    @Test("2000 x 2000, camera moving, no edits")
    func cameraMoving() throws {
        for (width, height, msaa) in [(1668, 1194, 4), (1024, 768, 4), (1668, 1194, 1)] {
            let samples = try run(width: width, height: height, msaa: msaa, frames: 40) { _, _ in }
            report("static \(width)x\(height) msaa\(msaa)", samples)
        }
    }

    @Test("Where the GPU time goes: variants of the static scene, drawn in turn")
    func variants() throws {
        let field = try HeightfieldScene.terrainField(width: 2000, height: 2000)
        let body = HeightfieldScene.body(field)
        struct Variant {
            var name: String
            var mode: DisplayMode = .shaded
            var msaa = 4
            var target: Float = 4
            var forced: Int?
            var size = (1668, 1194)
            var allPasses = false
        }
        let variants = [
            Variant(name: "shaded msaa4 target2", target: 2),
            Variant(name: "unlit msaa4 target2", mode: .unlit, target: 2),
            Variant(name: "shaded msaa1 target2", msaa: 1, target: 2),
            Variant(name: "shaded msaa4 target4"),
            Variant(name: "shaded msaa1 target4", msaa: 1),
            Variant(name: "shaded msaa4 target4 + shadows + SSAO + silhouettes", allPasses: true),
            Variant(name: "shaded msaa4 target8", target: 8),
            Variant(name: "shaded msaa4 forced L3", forced: 3),
            Variant(name: "shaded msaa4 forced L5", forced: 5),
            Variant(name: "shaded msaa4 forced L6", forced: 6),
            Variant(name: "shaded msaa4 target2 1024x768", target: 2, size: (1024, 768)),
        ]
        // A renderer each, and every variant drawn once per camera position, so that the GPU's
        // clock state moves all of them together rather than one against the next.
        let renderers = try variants.map { variant in
            let renderer = try #require(OffscreenRenderer())
            renderer.heightfieldForcedLevel = variant.forced
            return renderer
        }
        var gpu = [[Double]](repeating: [], count: variants.count)
        for frame in 0..<60 {
            let camera = CameraState(
                rotation: simd_quatf(angle: Float(frame) * 0.03, axis: SIMD3(0, 0, 1))
                    * simd_quatf(angle: 0.9, axis: SIMD3(1, 0, 0)),
                distance: 2600, pivot: SIMD3(1000, 1000, 0))
            for (i, variant) in variants.enumerated() {
                var options = HeightfieldScene.options(
                    width: variant.size.0, height: variant.size.1, camera: camera,
                    displayMode: variant.mode)
                options.msaaSampleCount = variant.msaa
                options.heightfieldMeshCellPixels = variant.target
                if variant.allPasses {
                    // Shadow map, SSAO and silhouettes: the shadow and depth prepasses draw the
                    // field again.
                    options.lightingConfiguration.shadowsEnabled = true
                    options.lightingConfiguration.enableSSAO = true
                    options.enableSilhouettes = true
                }
                _ = renderers[i].render(bodies: [body], options: options)
                if frame >= 10 { gpu[i].append(renderers[i].lastGPUSeconds * 1e3) }
            }
        }
        for (i, variant) in variants.enumerated() {
            let plan = renderers[i].heightfieldState(forBodyID: "field")?.lastPlan
            print(
                String(
                    format: "VARIANT %@: gpu %.2f ms (best %.2f; %d tiles, levels %@)",
                    variant.name, Self.median(gpu[i]), gpu[i].min() ?? 0, plan?.tileCount ?? 0,
                    "\(plan?.levelHistogram ?? [])"))
        }
    }

    @Test("The .wireframe lattice against the shaded surface (#254), frame by frame")
    func latticeCost() throws {
        guard let renderer = OffscreenRenderer() else { return }
        let field = try HeightfieldScene.terrainField(width: 2000, height: 2000)
        let body = HeightfieldScene.body(field)
        struct Variant {
            var mode: DisplayMode
            var msaa = 4
            var target: Float = 4
            var latticePixels: Float = Heightfield.defaultLatticePixels
        }
        // The GPU's clock moves with load, so a variant measured after another is not comparable
        // to it. Each pair is drawn alternately, frame by frame, so both see the same clocks, and
        // the medians of the two are compared.
        let pairs: [(String, Variant, Variant)] = [
            (
                "4 px mesh cell, msaa4: lattice 16 px", Variant(mode: .shaded),
                Variant(mode: .wireframe)
            ),
            (
                "4 px mesh cell, msaa4: lattice 1 px (every mesh cell)", Variant(mode: .shaded),
                Variant(mode: .wireframe, latticePixels: 1)
            ),
            (
                "4 px mesh cell, msaa4: lattice 32 px", Variant(mode: .shaded),
                Variant(mode: .wireframe, latticePixels: 32)
            ),
            (
                "4 px mesh cell, msaa1: lattice 16 px", Variant(mode: .shaded, msaa: 1),
                Variant(mode: .wireframe, msaa: 1)
            ),
            (
                "8 px mesh cell, msaa4: lattice 16 px", Variant(mode: .shaded, target: 8),
                Variant(mode: .wireframe, target: 8)
            ),
            // The lattice over the shaded surface (#263): `.shadedWithEdges` against `.shaded`,
            // which draws the identical surface, so the difference is the lattice pass alone.
            (
                "OVER SURFACE 4 px mesh cell, msaa4: lattice 16 px", Variant(mode: .shaded),
                Variant(mode: .shadedWithEdges)
            ),
            (
                "OVER SURFACE 4 px mesh cell, msaa4: lattice 1 px (every mesh cell)",
                Variant(mode: .shaded), Variant(mode: .shadedWithEdges, latticePixels: 1)
            ),
            (
                "OVER SURFACE 4 px mesh cell, msaa1: lattice 16 px", Variant(mode: .shaded, msaa: 1),
                Variant(mode: .shadedWithEdges, msaa: 1)
            ),
            (
                "OVER SURFACE 8 px mesh cell, msaa4: lattice 16 px",
                Variant(mode: .shaded, target: 8), Variant(mode: .shadedWithEdges, target: 8)
            ),
        ]
        for (name, shaded, lattice) in pairs {
            var gpu = [[Double]](repeating: [], count: 2)
            for frame in 0..<240 {
                let camera = CameraState(
                    rotation: simd_quatf(angle: Float(frame / 2) * 0.03, axis: SIMD3(0, 0, 1))
                        * simd_quatf(angle: 0.9, axis: SIMD3(1, 0, 0)),
                    distance: 2600, pivot: SIMD3(1000, 1000, 0))
                let variant = frame % 2 == 0 ? shaded : lattice
                var options = HeightfieldScene.options(
                    width: 1668, height: 1194, camera: camera, displayMode: variant.mode)
                options.msaaSampleCount = variant.msaa
                options.heightfieldMeshCellPixels = variant.target
                options.heightfieldLatticePixels = variant.latticePixels
                _ = renderer.render(bodies: [body], options: options)
                if frame >= 40 { gpu[frame % 2].append(renderer.lastGPUSeconds * 1e3) }
            }
            // p10 and p90 of the frames within the run, so the spread is printed with the median.
            func spread(_ values: [Double]) -> String {
                let sorted = values.sorted()
                guard !sorted.isEmpty else { return "" }
                return String(
                    format: "p10 %.2f p90 %.2f", sorted[sorted.count / 10],
                    sorted[sorted.count * 9 / 10])
            }
            // Frame 2k is the shaded variant and 2k + 1 the lattice one, so they ran back to back
            // under the same clocks: the difference of each pair is the lattice's cost with the
            // clock state taken out, and its median and p10 / p90 are the figure to read.
            let paired = zip(gpu[0], gpu[1]).map { $1 - $0 }
            print(
                String(
                    format:
                        "LATTICE %@: shaded %.2f ms (best %.2f; %@), lattice %.2f ms (best %.2f; %@), "
                        + "paired difference %.2f ms (%@)",
                    name, Self.median(gpu[0]), gpu[0].min() ?? 0, spread(gpu[0]),
                    Self.median(gpu[1]), gpu[1].min() ?? 0, spread(gpu[1]), Self.median(paired),
                    spread(paired)))
        }
    }

    @Test("A skirt (side walls and base) against the bare sheet (#277, #284), frame by frame")
    func skirtCost() throws {
        guard let renderer = OffscreenRenderer() else { return }
        let field = try HeightfieldScene.terrainField(width: 2000, height: 2000)
        let body = HeightfieldScene.body(field)
        struct Variant {
            var msaa = 4
            var target: Float = 4
            /// Shadow map, SSAO and silhouettes, the heavy frame.
            var allPasses = false
            var skirt: HeightfieldSkirt?
            /// Whether the skirt's far-facing triangles are left out where nothing shows through
            /// them (#284). `.never` is the skirt as #277 drew it.
            var culling = SkirtCullingPolicy.never
        }
        let skirt = HeightfieldSkirt(baseHeight: -100)
        let open = HeightfieldSkirt(baseHeight: -100, drawsBase: false)
        // Each pair is drawn alternately, frame by frame, as `latticeCost` does, so both variants
        // see the same GPU clocks; the field is the same one, its skirt switched on and off
        // between frames (no upload: a skirt is not height data).
        let pairs: [(String, Variant, Variant)] = [
            // What #277 measured: the cost of the skirt with every triangle drawn.
            ("4 px, msaa4: walls and base, drawn whole", Variant(), Variant(skirt: skirt)),
            ("4 px, msaa4: walls only, drawn whole", Variant(), Variant(skirt: open)),
            (
                "4 px, msaa4: the base alone (walls only against walls and base)",
                Variant(skirt: open), Variant(skirt: skirt)
            ),
            // What #284 saves, and what is left of the skirt's cost.
            (
                "4 px, msaa4: far faces left out, against drawn whole",
                Variant(skirt: skirt), Variant(skirt: skirt, culling: .automatic)
            ),
            (
                "4 px, msaa4: walls and base, far faces left out, against the bare sheet",
                Variant(), Variant(skirt: skirt, culling: .automatic)
            ),
            // An open block is never culled (#322), so this one forces it: what the rule gives up.
            (
                "4 px, msaa4: walls only, far faces forced out, against drawn whole",
                Variant(skirt: open), Variant(skirt: open, culling: .always)
            ),
            (
                "4 px, msaa1: walls and base, drawn whole", Variant(msaa: 1),
                Variant(msaa: 1, skirt: skirt)
            ),
            (
                "4 px, msaa1: far faces left out, against drawn whole",
                Variant(msaa: 1, skirt: skirt), Variant(msaa: 1, skirt: skirt, culling: .automatic)
            ),
            (
                "8 px, msaa4: walls and base, drawn whole", Variant(target: 8),
                Variant(target: 8, skirt: skirt)
            ),
            (
                "8 px, msaa4: far faces left out, against drawn whole",
                Variant(target: 8, skirt: skirt),
                Variant(target: 8, skirt: skirt, culling: .automatic)
            ),
            (
                "shadow map + SSAO + silhouettes, 4 px, msaa4: walls and base, drawn whole",
                Variant(allPasses: true), Variant(allPasses: true, skirt: skirt)
            ),
            (
                "shadow map + SSAO + silhouettes, 4 px, msaa4: far faces left out, against drawn whole",
                Variant(allPasses: true, skirt: skirt),
                Variant(allPasses: true, skirt: skirt, culling: .automatic)
            ),
        ]
        for (name, first, second) in pairs {
            var gpu = [[Double]](repeating: [], count: 2)
            var encode = [[Double]](repeating: [], count: 2)
            var tiles = 0
            var wallTiles = 0
            var culledFrames = 0
            for frame in 0..<240 {
                let camera = CameraState(
                    rotation: simd_quatf(angle: Float(frame / 2) * 0.03, axis: SIMD3(0, 0, 1))
                        * simd_quatf(angle: 0.9, axis: SIMD3(1, 0, 0)),
                    distance: 2600, pivot: SIMD3(1000, 1000, 0))
                let variant = frame % 2 == 0 ? first : second
                field.skirt = variant.skirt
                renderer.heightfieldSkirtCulling = variant.culling
                var options = HeightfieldScene.options(width: 1668, height: 1194, camera: camera)
                options.msaaSampleCount = variant.msaa
                options.heightfieldMeshCellPixels = variant.target
                if variant.allPasses {
                    options.lightingConfiguration.shadowsEnabled = true
                    options.lightingConfiguration.enableSSAO = true
                    options.enableSilhouettes = true
                }
                _ = renderer.render(bodies: [body], options: options)
                if frame >= 40 {
                    gpu[frame % 2].append(renderer.lastGPUSeconds * 1e3)
                    encode[frame % 2].append(renderer.lastEncodeSeconds * 1e3)
                }
                let state = renderer.heightfieldState(forBodyID: "field")
                if frame >= 40, frame % 2 == 1, state?.lastSkirtFarFaceCull != nil {
                    culledFrames += 1
                }
                if frame == 239, let plan = state?.lastPlan {
                    tiles = plan.tileCount
                    let walls = plan.skirt?.wallRanges ?? []
                    wallTiles = walls.reduce(0) { $0 + $1.reduce(0) { $0 + $1.count } }
                }
            }
            func spread(_ values: [Double]) -> String {
                let sorted = values.sorted()
                guard !sorted.isEmpty else { return "" }
                return String(
                    format: "p10 %.2f p90 %.2f", sorted[sorted.count / 10],
                    sorted[sorted.count * 9 / 10])
            }
            let paired = zip(gpu[0], gpu[1]).map { $1 - $0 }
            print(
                String(
                    format:
                        "SKIRT %@: first %.2f ms (best %.2f; %@), second %.2f ms (best %.2f; %@), "
                        + "paired difference %.2f ms (%@); encode first %.2f second %.2f ms; "
                        + "%d sheet tiles, %d wall tiles, far faces left out in %d of %d second frames",
                    name, Self.median(gpu[0]), gpu[0].min() ?? 0, spread(gpu[0]),
                    Self.median(gpu[1]), gpu[1].min() ?? 0, spread(gpu[1]), Self.median(paired),
                    spread(paired), Self.median(encode[0]), Self.median(encode[1]), tiles,
                    wallTiles, culledFrames, gpu[1].count))
            // The figures are for a person to read, but a pair that drew no walls measured nothing,
            // and a pair that claims to leave the far faces out must have left them out.
            #expect(wallTiles > 0, "\(name): the skirted frame planned no wall tiles")
            #expect(
                (second.culling != .never) == (culledFrames == gpu[1].count),
                "\(name): far faces left out in \(culledFrames) of \(gpu[1].count) frames")
        }
        renderer.heightfieldSkirtCulling = .automatic
        field.skirt = nil
    }

    @Test("Footprints with empty cells (#298) against the whole field, frame by frame")
    func emptyCellsCost() throws {
        let side = 2000
        let footprints: [(String, (Int, Int) -> Bool)] = [
            ("one 50 x 50 hole", { x, y in !((975..<1025).contains(x) && (975..<1025).contains(y)) }),
            ("disc", { x, y in (x - 1000) * (x - 1000) + (y - 1000) * (y - 1000) <= 1000 * 1000 }),
            ("one empty cell in every tile", { x, y in x % 64 != 32 || y % 64 != 32 }),
            // Past `maxHolePatches`, so the holed tiles are drawn whole.
            ("1 % of cells at random", { x, y in (x &* 7_919 &+ y &* 104_729) % 101 != 0 }),
        ]
        func median(_ values: [Double]) -> Double { Self.median(values) }
        for (name, present) in footprints {
            for skirted in [false, true] {
                let whole = try HeightfieldScene.terrainField(width: side, height: side)
                let holed = try HeightfieldScene.terrainField(width: side, height: side)
                var heights = [Float](repeating: 0, count: side * side)
                for y in 0..<side {
                    for x in 0..<side {
                        heights[y * side + x] =
                            present(x, y)
                            ? HeightfieldScene.terrain(x, y) : Heightfield.emptyHeight
                    }
                }
                holed.replace(
                    region: HeightfieldRegion(x: 0, y: 0, width: side, height: side),
                    heights: heights)
                if skirted {
                    whole.skirt = HeightfieldSkirt(baseHeight: -100)
                    holed.skirt = HeightfieldSkirt(baseHeight: -100)
                }
                // A renderer each, so neither evicts the other's uploaded field.
                let renderers = [try #require(OffscreenRenderer()), try #require(OffscreenRenderer())]
                let bodies = [whole, holed].map { HeightfieldScene.body($0) }
                var gpu = [[Double](), [Double]()]
                var encode = [[Double](), [Double]()]
                var plan = [[Double](), [Double]()]
                var histogram: [Int] = []
                for frame in 0..<48 {
                    let camera = CameraState(
                        rotation: simd_quatf(angle: Float(frame) * 0.03, axis: SIMD3(0, 0, 1))
                            * simd_quatf(angle: 0.9, axis: SIMD3(1, 0, 0)),
                        distance: 2600, pivot: SIMD3(1000, 1000, 0))
                    var options = HeightfieldScene.options(width: 1668, height: 1194, camera: camera)
                    options.msaaSampleCount = 4
                    for v in 0..<2 {
                        _ = renderers[v].render(bodies: [bodies[v]], options: options)
                        guard frame >= 8,
                            let state = renderers[v].heightfieldState(forBodyID: "field")
                        else { continue }
                        gpu[v].append(renderers[v].lastGPUSeconds * 1e3)
                        encode[v].append(renderers[v].lastEncodeSeconds * 1e3)
                        plan[v].append(state.lastPlanSeconds * 1e3)
                        if v == 1 { histogram = state.lastPlan?.levelHistogram ?? [] }
                    }
                }
                let holes = try #require(
                    renderers[1].heightfieldState(forBodyID: "field")?.holes)
                let indexBytes = holes.pieces.values.reduce(0) {
                    $0 + $1.sheetIndexCount * 2 + $1.geometry.walls.reduce(0) { $0 + $1.count } * 4
                }
                print(
                    String(
                        format:
                            "EMPTY %@%@: gpu whole %.2f ms, holed %.2f ms; encode %.2f / %.2f ms; "
                            + "plan %.2f / %.2f ms; %d pieces (%@), %.1f MB of their buffers; "
                            + "levels %@",
                        name, skirted ? " + skirt" : "", median(gpu[0]), median(gpu[1]),
                        median(encode[0]), median(encode[1]), median(plan[0]), median(plan[1]),
                        holes.pieces.count, holes.drawsTiles ? "tiles" : "patches",
                        Double(indexBytes) / 1_048_576, "\(histogram)"))

                // What an edit costs the next frame: a 130 x 120 block opened, then filled.
                var opened: [Double] = []
                var filled: [Double] = []
                let region = HeightfieldRegion(x: 700, y: 700, width: 130, height: 120)
                var block: [Float] = []
                for y in region.y..<region.maxY {
                    for x in region.x..<region.maxX { block.append(HeightfieldScene.terrain(x, y)) }
                }
                let empty = [Float](repeating: Heightfield.emptyHeight, count: region.cellCount)
                let camera = CameraState(distance: 2600, pivot: SIMD3(1000, 1000, 0))
                let options = HeightfieldScene.options(width: 1024, height: 768, camera: camera)
                for _ in 0..<12 {
                    holed.replace(region: region, heights: empty)
                    _ = renderers[1].render(bodies: [bodies[1]], options: options)
                    opened.append(
                        (renderers[1].heightfieldState(forBodyID: "field")?.lastUpdateSeconds ?? 0)
                            * 1e3)
                    holed.replace(region: region, heights: block)
                    _ = renderers[1].render(bodies: [bodies[1]], options: options)
                    filled.append(
                        (renderers[1].heightfieldState(forBodyID: "field")?.lastUpdateSeconds ?? 0)
                            * 1e3)
                }
                print(
                    String(
                        format: "EMPTY %@ update: open 130 x 120 %.2f ms CPU, fill %.2f ms CPU",
                        name, median(opened), median(filled)))
            }
        }
    }

    @Test("The same surface as an ordinary mesh body, for comparison")
    func meshBaseline() throws {
        guard let renderer = OffscreenRenderer() else { return }
        // Every other cell of the 2000 x 2000 field (stride 2): the triangle count the heightfield
        // draws at level 1.
        let n = 1000
        var positions: [Float] = []
        var normals: [Float] = []
        positions.reserveCapacity(n * n * 3)
        normals.reserveCapacity(n * n * 3)
        for j in 0..<n {
            for i in 0..<n {
                positions += [
                    Float(i * 2) + 0.5, Float(j * 2) + 0.5, HeightfieldScene.terrain(i * 2, j * 2),
                ]
                normals += [0, 0, 1]
            }
        }
        var indices: [UInt32] = []
        indices.reserveCapacity((n - 1) * (n - 1) * 6)
        for j in 0..<(n - 1) {
            for i in 0..<(n - 1) {
                let v00 = UInt32(j * n + i)
                indices += [
                    v00, v00 + 1, v00 + UInt32(n) + 1, v00, v00 + UInt32(n) + 1, v00 + UInt32(n),
                ]
            }
        }
        let body = ViewportBody.directMesh(
            id: "mesh", positions: positions, normals: normals, indices: indices,
            color: SIMD4(0.25, 0.65, 0.3, 1))
        for msaa in [4, 1] {
            var gpu: [Double] = []
            for frame in 0..<20 {
                let camera = CameraState(
                    rotation: simd_quatf(angle: Float(frame) * 0.03, axis: SIMD3(0, 0, 1))
                        * simd_quatf(angle: 0.9, axis: SIMD3(1, 0, 0)),
                    distance: 2600, pivot: SIMD3(1000, 1000, 0))
                var options = HeightfieldScene.options(width: 1668, height: 1194, camera: camera)
                options.msaaSampleCount = msaa
                _ = renderer.render(bodies: [body], options: options)
                if frame >= 5 { gpu.append(renderer.lastGPUSeconds * 1e3) }
            }
            print(
                String(
                    format: "VARIANT mesh baseline (%d tris) msaa%d: gpu %.2f ms",
                    (n - 1) * (n - 1) * 2,
                    msaa, Self.median(gpu)))
        }
    }

    /// 200 edits of 130 x 120 per frame, with the payloads built up front so only `replace` is
    /// timed. `sliding` regions overlap almost entirely; otherwise they are disjoint.
    private func editLoad(sliding: Bool) throws -> (Heightfield, Int) -> Void {
        let field = try HeightfieldScene.terrainField(width: 2000, height: 2000)
        let regions =
            sliding
            ? HeightfieldUpdates.overlappingRegions(
                count: 200, size: SIMD2(130, 120), from: SIMD2(700, 800))
            : HeightfieldUpdates.disjointRegions(count: 200, size: SIMD2(130, 120), in: field)
        let heights = [0, 1].map { v in
            regions.enumerated().map { HeightfieldUpdates.patch($1, seed: $0 + v * 1000) }
        }
        let attributes = regions.enumerated().map { HeightfieldUpdates.attributes($1, seed: $0) }
        return { field, frame in
            for (i, region) in regions.enumerated() {
                field.replace(
                    region: region, heights: heights[frame & 1][i], attributes: attributes[i])
            }
        }
    }

    @Test("GPU cost of the update alone: blits and pyramid for the dirty tiles")
    func updateOnly() throws {
        guard let renderer = OffscreenRenderer() else { return }
        for sliding in [true, false] {
            let field = try HeightfieldScene.terrainField(width: 2000, height: 2000)
            let body = HeightfieldScene.body(field)
            let options = HeightfieldScene.options(
                width: 256, height: 256,
                camera: HeightfieldScene.camera(
                    pivot: SIMD3(1000, 1000, 0), distance: 2600, tilt: 0.9))
            _ = renderer.render(bodies: [body], options: options)
            let state = try #require(renderer.heightfieldState(forBodyID: "field"))
            let edits = try editLoad(sliding: sliding)
            var gpu: [Double] = []
            var cpu: [Double] = []
            var tiles: [Double] = []
            for frame in 0..<30 {
                edits(field, frame)
                let before = state.uploadedTiles
                guard let seconds = state.timedUpdate(commandQueue: renderer.testCommandQueue)
                else { continue }
                if frame >= 5 {
                    gpu.append(seconds * 1e3)
                    cpu.append(state.lastUpdateSeconds * 1e3)
                    tiles.append(Double(state.uploadedTiles - before))
                }
            }
            print(
                String(
                    format:
                        "UPDATE-ONLY %@ x200: gpu %.2f ms, cpu encode %.2f ms, %.0f tiles, %d blit commands total",
                    sliding ? "sliding" : "disjoint", Self.median(gpu), Self.median(cpu),
                    Self.median(tiles), state.blitCommands))
        }
    }

    @Test("2000 x 2000, camera moving, 200 sliding 130 x 120 edits per frame")
    func slidingEdits() throws {
        let samples = try run(
            width: 1668, height: 1194, msaa: 4, frames: 40, edits: try editLoad(sliding: true))
        report("sliding edits x200 1668x1194 msaa4", samples)
    }

    @Test("2000 x 2000, camera moving, 200 disjoint 130 x 120 edits per frame (worst case)")
    func disjointEdits() throws {
        let samples = try run(
            width: 1668, height: 1194, msaa: 4, frames: 40, edits: try editLoad(sliding: false))
        report("disjoint edits x200 1668x1194 msaa4", samples)
    }
}
