// BaselineOneOffs.swift
// The costs the `baseline` plan (#334) takes once, after its first round: loading a million
// triangles with and without normal smoothing, the first frame of 1,000 bodies, what a still live
// view uses, and `Heightfield.replace`.

import Foundation
@preconcurrency import Metal
import MetalKit
import SwiftUI

@testable import OCCTSwiftViewport

extension BenchRunner {
    // MARK: One-off costs

    func oneOffCosts(scenes: [BenchScene]) async {
        loadCosts(scenes: scenes)
        await idleCost()
        heightfieldReplaceCost()
    }

    /// First frame of a new scene minus a later frame, which is how long loading it stalls the
    /// main thread, and the same with normal smoothing.
    func firstFrameCost(
        bodies: [ViewportBody], smooth: Bool, repetitions: Int
    ) -> (first: Double, steady: Double)? {
        var configuration = ViewportController.defaultConfiguration
        configuration.autoSmoothNormals = smooth
        configuration.initialCameraState =
            configuration.initialCameraState.fit(to: bodies, aspectRatio: 1, padding: 0.82)
            ?? configuration.initialCameraState
        let controller = ViewportController(configuration: configuration)
        let holder = BodyHolder([])
        guard let renderer = ViewportRenderer(controller: controller, bodies: holder.binding)
        else { return nil }
        func frame() -> Double {
            let start = CFAbsoluteTimeGetCurrent()
            autoreleasepool {
                _ = renderer.renderHeadlessBGRA(
                    width: 256, height: 256, backgroundColor: SIMD4(1, 1, 1, 1))
            }
            return (CFAbsoluteTimeGetCurrent() - start) * 1000
        }
        // A small body first, so that what is made once for any scene is not billed to this one.
        holder.bodies = [SceneBuilder.loadMesh(segments: 16, rings: 8)]
        _ = frame()
        _ = frame()
        var firsts: [Double] = []
        var steadies: [Double] = []
        for repetition in 0..<repetitions {
            // A new id is a body the renderer has not seen, whatever its triangles.
            holder.bodies = bodies.map {
                var copy = $0
                copy.id = "\($0.id)-\(smooth)-\(repetition)"
                return copy
            }
            firsts.append(frame())
            steadies.append(median((0..<5).map { _ in frame() }))
            holder.bodies = []
            _ = frame()
        }
        return (median(firsts), median(steadies))
    }

    func loadCosts(scenes: [BenchScene]) {
        var subjects: [(String, [ViewportBody])] = [
            ("sphere-1M", [SceneBuilder.loadMesh()]),
            ("many", BenchScene.many.bodies()),
        ]
        if scenes.contains(.mesh) { subjects.append(("mesh", BenchScene.mesh.bodies())) }
        for (name, bodies) in subjects {
            var record = BaselineRecord(kind: "load", scene: name, variant: "base")
            let triangles = bodies.reduce(0) { $0 + $1.indices.count / 3 }
            record.metrics["triangles"] = Double(triangles)
            record.metrics["bodies"] = Double(bodies.count)
            if bodies.count == 1 {
                // The smoothing alone, on a copy of the vertex data.
                var times: [Double] = []
                var instructions: [Double] = []
                for _ in 0..<3 {
                    var copy = bodies[0].vertexData
                    let counted = RetiredCounters.read()
                    let start = CFAbsoluteTimeGetCurrent()
                    NormalSmoothing.smoothNormals(vertexData: &copy, indices: bodies[0].indices)
                    times.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
                    if let counted, let last = RetiredCounters.read() {
                        instructions.append(Double(last.instructions &- counted.instructions) / 1e6)
                    }
                }
                record.metrics["smoothNormalsMs"] = median(times)
                if !instructions.isEmpty {
                    record.metrics["smoothNormalsInstructionsM"] = median(instructions)
                }
            }
            for smooth in [false, true] {
                guard let cost = firstFrameCost(bodies: bodies, smooth: smooth, repetitions: 3)
                else { continue }
                let key = smooth ? "smoothed" : "unsmoothed"
                record.metrics["firstFrame-\(key)-Ms"] = cost.first
                record.metrics["laterFrame-\(key)-Ms"] = cost.steady
                record.metrics["stall-\(key)-Ms"] = max(0, cost.first - cost.steady)
            }
            stamp(&record)
            emit("BASE", record)
        }
    }

    /// CPU a still view of the default configuration uses, per second.
    ///
    /// With a window the view is the real one on its display link. Without, an `MTKView` that no
    /// window shows is asked to draw at 60 Hz by a loop on the main thread, which is every refresh
    /// of the display the library would see: the check that decides there is nothing to draw runs
    /// at each, and that is the cost measured.
    func idleCost() async {
        // What the loading above left to free is freed by now, and not billed to a window.
        await pause(1.5)
        await idleControl()
        for (name, scene) in [("cad", BenchScene.cad), ("many", BenchScene.many)] {
            let bodies = scene.bodies()
            var configuration = ViewportController.defaultConfiguration
            configuration.initialCameraState = scene.camera(aspectRatio: 1.6)
            let controller = ViewportController(configuration: configuration)
            var calls = 0
            var drawn = 0
            var driver = "timer 60 Hz"
            let seconds = 3.0
            var before = SystemSnapshot.take()
            var after = before
            var instructions: UInt64 = 0
            var mainThreadMs = 0.0
            if stage != nil {
                driver = "display link"
                order += 1
                let attached = await attach(controller, bodies: bodies)
                guard let renderer = attached.renderer else { continue }
                // Until it stops drawing.
                var last = renderer.liveFramesDrawn
                for _ in 0..<12 {
                    await pause(0.5)
                    if renderer.liveFramesDrawn == last { break }
                    last = renderer.liveFramesDrawn
                }
                await pause(0.5)
                let startCalls = renderer.liveDrawCalls
                let startDrawn = renderer.liveFramesDrawn
                let startInstructions = RetiredCounters.read()
                before = SystemSnapshot.take()
                let startThread = threadCPUMilliseconds()
                await pause(seconds)
                mainThreadMs = threadCPUMilliseconds() - startThread
                after = SystemSnapshot.take()
                if let startInstructions, let end = RetiredCounters.read() {
                    instructions = end.instructions &- startInstructions.instructions
                }
                calls = renderer.liveDrawCalls - startCalls
                drawn = renderer.liveFramesDrawn - startDrawn
                await release(nil)
            } else {
                let holder = BodyHolder(bodies)
                guard
                    let renderer = ViewportRenderer(controller: controller, bodies: holder.binding)
                else { continue }
                let view = MTKView(
                    frame: CGRect(x: 0, y: 0, width: 800, height: 500), device: device)
                view.colorPixelFormat = .bgra8Unorm
                view.depthStencilPixelFormat = .depth32Float_stencil8
                view.sampleCount = renderer.pipelineSampleCount
                view.framebufferOnly = false
                view.clearColor = MTLClearColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1)
                view.isPaused = true
                view.enableSetNeedsDisplay = false
                view.delegate = renderer
                // Draw until nothing more is drawn, as a settled window.
                var quiet = 0
                for _ in 0..<700 where quiet < 3 {
                    let count = renderer.liveFramesDrawn
                    view.draw()
                    quiet = renderer.liveFramesDrawn == count ? quiet + 1 : 0
                }
                waitForGPU(renderer)
                let startCalls = renderer.liveDrawCalls
                let startDrawn = renderer.liveFramesDrawn
                let startInstructions = RetiredCounters.read()
                before = SystemSnapshot.take()
                let startThread = threadCPUMilliseconds()
                let begin = CFAbsoluteTimeGetCurrent()
                var tick = 0
                while CFAbsoluteTimeGetCurrent() - begin < seconds {
                    view.draw()
                    tick += 1
                    let wait = begin + Double(tick) / 60 - CFAbsoluteTimeGetCurrent()
                    if wait > 0 { usleep(useconds_t(wait * 1e6)) }
                }
                mainThreadMs = threadCPUMilliseconds() - startThread
                after = SystemSnapshot.take()
                if let startInstructions, let end = RetiredCounters.read() {
                    instructions = end.instructions &- startInstructions.instructions
                }
                calls = renderer.liveDrawCalls - startCalls
                drawn = renderer.liveFramesDrawn - startDrawn
                view.delegate = nil
            }
            let window = after.wall - before.wall
            var record = BaselineRecord(kind: "idle", scene: name, variant: "base")
            record.note = driver
            record.metrics = [
                "seconds": window,
                "cpuMsPerSecond": (after.cpuSeconds - before.cpuSeconds) * 1000 / window,
                "mainThreadMsPerSecond": mainThreadMs / window,
                "drawCallsPerSecond": Double(calls) / window,
                "framesDrawn": Double(drawn),
                "bodies": Double(bodies.count),
            ]
            if instructions > 0 {
                record.metrics["instructionsMPerSecond"] = Double(instructions) / window / 1e6
            }
            stamp(&record)
            emit("BASE", record)
        }
    }

    /// The process with no view at all, for comparison with the windows above.
    func idleControl() async {
        let startInstructions = RetiredCounters.read()
        let startThread = threadCPUMilliseconds()
        let start = SystemSnapshot.take()
        await pause(2.0)
        let end = SystemSnapshot.take()
        let window = end.wall - start.wall
        var record = BaselineRecord(kind: "idle", scene: "none", variant: "base")
        record.metrics["seconds"] = window
        record.metrics["cpuMsPerSecond"] = (end.cpuSeconds - start.cpuSeconds) * 1000 / window
        record.metrics["mainThreadMsPerSecond"] = (threadCPUMilliseconds() - startThread) / window
        if let startInstructions, let last = RetiredCounters.read() {
            record.metrics["instructionsMPerSecond"] =
                Double(last.instructions &- startInstructions.instructions) / window / 1e6
        }
        stamp(&record)
        emit("BASE", record)
    }

    /// `Heightfield.replace`: 200 regions of 130 x 120 cells in a 2048 x 2048 field, the figure of
    /// #331, and one small region (16 x 16) on its own.
    func heightfieldReplaceCost() {
        let side = 2048
        var heights = [Float](repeating: 0, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                heights[y * side + x] = sin(Float(x) * 0.01) * cos(Float(y) * 0.013)
            }
        }
        guard let field = try? Heightfield(width: side, height: side, heights: heights) else {
            emitNote("Heightfield.replace not measured: the field was rejected")
            return
        }
        let large = (0..<(130 * 120)).map { Float($0 % 97) * 0.01 }
        let largeAttributes = (0..<(130 * 120)).map { UInt8($0 % 7) }
        let small = (0..<(16 * 16)).map { Float($0 % 31) * 0.02 }
        let smallAttributes = (0..<(16 * 16)).map { UInt8($0 % 5) }
        // 200 regions of 130 x 120, as the library's own benchmark makes them, with the heights
        // and the attribute channel it passes and then with the heights alone.
        func timeLarge(attributes: Bool) -> (
            wall: [Double], cpu: [Double], instructions: [Double]
        ) {
            var wall: [Double] = []
            var cpu: [Double] = []
            var instructions: [Double] = []
            for _ in 0..<9 {
                let counted = RetiredCounters.read()
                let started = CFAbsoluteTimeGetCurrent()
                let startedCPU = threadCPUMilliseconds()
                for index in 0..<200 {
                    field.replace(
                        region: HeightfieldRegion(
                            x: (index % 15) * 130, y: (index / 15) * 120, width: 130, height: 120),
                        heights: large, attributes: attributes ? largeAttributes : nil)
                }
                cpu.append(threadCPUMilliseconds() - startedCPU)
                wall.append((CFAbsoluteTimeGetCurrent() - started) * 1000)
                if let counted, let last = RetiredCounters.read() {
                    instructions.append(Double(last.instructions &- counted.instructions) / 1e6)
                }
            }
            return (wall, cpu, instructions)
        }
        let withAttributes = timeLarge(attributes: true)
        let heightsOnly = timeLarge(attributes: false)
        var smallWall: [Double] = []
        for _ in 0..<9 {
            let started = CFAbsoluteTimeGetCurrent()
            for index in 0..<500 {
                field.replace(
                    region: HeightfieldRegion(
                        x: (index % 100) * 17, y: (index / 100) * 17, width: 16, height: 16),
                    heights: small, attributes: smallAttributes)
            }
            smallWall.append((CFAbsoluteTimeGetCurrent() - started) * 1000 / 500 * 1000)
        }
        var record = BaselineRecord(kind: "replace", scene: "terrain-2048", variant: "base")
        record.metrics = [
            "replace200Ms": median(withAttributes.wall),
            "replace200MinMs": withAttributes.wall.min() ?? 0,
            "replace200CPUMs": median(withAttributes.cpu),
            "replace200InstructionsM": median(withAttributes.instructions),
            "replace200HeightsOnlyMs": median(heightsOnly.wall),
            "replaceSmallUs": median(smallWall),
        ]
        stamp(&record)
        emit("BASE", record)
    }
}
