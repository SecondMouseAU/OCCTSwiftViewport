// BaselineRunner.swift
// The `baseline` plan (#334): what a frame costs, taken the same way on a Mac and on a device, so
// that a change to the viewport can be judged by a before and an after.
//
// For each scene, in rounds, two identical rigs ("base" and "base-again") are built one after the
// other, in the opposite order on alternate rounds, and each is measured with the camera still and
// orbiting: CPU time to encode a frame, GPU time of a frame, and, orbiting, the GPU time of each
// render pass. The two identical rigs show the noise of the run itself; a build is compared with
// another by `scripts/summarize.py` on two logs. Alongside come the one-off costs the epic names:
// loading a million triangles (with and without normal smoothing), the first frame of 1,000 bodies,
// Metal memory per scene, the CPU a still view uses, and a `Heightfield.replace`.
//
// Heat is what ends a run on a phone, so the measurements are short bursts with rests between
// them, a burst is warmed up until the frame time holds still, the scenes that tell most come first,
// and the plan stops by itself when the system reports "serious".

import Foundation
@preconcurrency import Metal
import MetalKit
import SwiftUI

@testable import OCCTSwiftViewport

// MARK: - Records

/// One line of the baseline's log (`PB-BASE`).
///
/// `kind` says what the numbers in `metrics` are: `frames` (a still or orbiting burst), `passes`
/// (the per-pass times of an orbiting burst), `census` (passes and draws of one frame), `load`,
/// `firstFrame`, `memory`, `idle`, `replace`, `note` and `stopped`.
struct BaselineRecord: Codable {
    var kind: String
    var round = 0
    var order = 0
    var scene = ""
    var variant = ""
    var motion = ""
    var width = 0
    var height = 0
    var metrics: [String: Double] = [:]
    var passes: [PassTiming]?
    var census: [CensusPass]?
    var note: String?
    var thermal = ""
    var lowPowerMode = false
    var power = ""
    /// The one-minute load average of the machine when the record was taken.
    var load = 0.0
    /// GPU time other processes used in the window, per second (macOS).
    var otherGPUMsPerSecond: Double?
}

struct CensusPass: Codable {
    var name: String
    var draws: Int
    var width: Int
    var height: Int
    var samples: Int
}

/// A renderer drawing one scene into off-screen targets, and the camera it is moved with.
@MainActor
final class BaselineRig {
    let scene: BenchScene
    let controller: ViewportController
    let renderer: ViewportRenderer
    let targets: HeadlessRenderTargets
    let view: MTKView?
    let size: CGSize
    private let camera: CameraState
    /// Metal memory held by the process before this rig was made.
    let memoryBefore: UInt64

    init(
        scene: BenchScene, controller: ViewportController, renderer: ViewportRenderer,
        targets: HeadlessRenderTargets, view: MTKView?, size: CGSize, camera: CameraState,
        memoryBefore: UInt64
    ) {
        self.scene = scene
        self.controller = controller
        self.renderer = renderer
        self.targets = targets
        self.view = view
        self.size = size
        self.camera = camera
        self.memoryBefore = memoryBefore
    }

    /// The camera as the scene frames it.
    func rest() {
        controller.cameraController.animateTo(camera, duration: 0)
    }

    /// The camera turned round the scene's vertical axis by a number of steps.
    ///
    /// The steps repeat every hundred frames, so bursts of different lengths see the same views.
    func orbit(frame: Int) {
        var state = camera
        let angle = 0.02 * Float(frame % 100)
        state.rotation = simd_quatf(angle: angle, axis: SIMD3(0, 0, 1)) * camera.rotation
        controller.cameraController.animateTo(state, duration: 0)
    }
}

/// What one burst of frames did.
struct BaselineBurst {
    var frames = 0
    var seconds = 0.0
    /// Thread CPU time of each `encodeFrame`, in milliseconds.
    var cpu: [Double] = []
    /// Instructions and cycles retired by the process during the encodes.
    var instructions: UInt64 = 0
    var cycles: UInt64 = 0
    var counted = false
    var samples: [GPUSample] = []
    var failed = false

    /// Wall time per frame, which for a burst with frames queued back to back is the cost of one.
    var wallMsPerFrame: Double { frames > 0 ? seconds * 1000 / Double(frames) : 0 }
}

private func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
}

private final class BodyHolder: @unchecked Sendable {
    var bodies: [ViewportBody]
    init(_ bodies: [ViewportBody]) { self.bodies = bodies }
    var binding: Binding<[ViewportBody]> {
        Binding(get: { self.bodies }, set: { self.bodies = $0 })
    }
}

// MARK: - The plan

extension BenchRunner {
    private static var speedCheckBuilt = false
    private static var speedCheckShared: GPUSpeedCheck?

    /// The speed check of this device, built once.
    private var speedCheck: GPUSpeedCheck? {
        if !Self.speedCheckBuilt {
            Self.speedCheckBuilt = true
            Self.speedCheckShared = GPUSpeedCheck(device: device)
        }
        return Self.speedCheckShared
    }

    private var isDebugBuild: Bool {
        #if DEBUG
            true
        #else
            false
        #endif
    }

    /// The measured variants of a round: `base`, any levers asked for, and `base` again.
    private func variants() -> [Lever] {
        let known = Lever.effects + Lever.terrainDetail + Lever.refinements
        let asked = known.filter { options.levers.contains($0.name) && $0.name != "base" }
        var again = Lever.base
        again.name = "base-again"
        return [Lever.base] + asked + [again]
    }

    func runBaseline(screen: CGSize, maximumFPS: Int) async {
        let state = MachineState.current()
        let timing = MetalFrameProbe.supportsPassTiming(device)
        if let path = options.meshPath {
            do {
                BenchScene.meshBodies = [try MeshFile.load(path: path)]
            } catch {
                // The error text names the file, and a log is for sharing, so it is left out.
                emitNote("the mesh file could not be read as an STL; the mesh scene is left out")
                BenchScene.meshBodies = []
            }
        }
        let scenes = options.scenes.filter { $0 != .mesh || !BenchScene.meshBodies.isEmpty }
        emit(
            "ENV",
            BenchEnvironment(
                model: MachineState.model,
                os: ProcessInfo.processInfo.operatingSystemVersionString, gpu: device.name,
                meshShaders: device.supportsFamily(.apple9), screenWidth: Int(screen.width),
                screenHeight: Int(screen.height), screenMaximumFPS: maximumFPS,
                scenes: Dictionary(uniqueKeysWithValues: scenes.map { ($0.rawValue, $0.size) }),
                plan: "baseline", rounds: options.rounds, lowPowerMode: state.lowPowerMode,
                power: state.power, battery: state.battery, thermal: state.thermal,
                commit: options.commit, dirty: options.dirty,
                build: isDebugBuild ? "debug" : "release",
                passTiming: timing
                    ? "supported"
                    : "not supported: this GPU cannot sample counters at a stage boundary",
                instructionCounters: RetiredCounters.read() != nil,
                speedCheck: speedCheck == nil ? nil : GPUSpeedCheck.name))
        if isDebugBuild { emitNote("a debug build: these figures say nothing about release") }
        if !timing {
            emitNote("per-pass times left out: the GPU cannot sample counters at a stage boundary")
        }
        if RetiredCounters.read() == nil {
            emitNote("no instruction counts: the system does not give them to this process")
        }
        if speedCheck == nil {
            emitNote("no GPU speed check: its kernel could not be built, so runs cannot be scaled")
        }

        let blankMegabytes = await blankMemory()
        for round in 0..<options.rounds {
            for scene in scenes {
                var lineup = variants()
                // Alternate the order, so slow drift (heat, clocks) does not favour one rig.
                if round % 2 == 1 { lineup.reverse() }
                for lever in lineup {
                    if stoppedForHeat() { return }
                    await measureRig(
                        scene: scene, lever: lever, round: round, blankMegabytes: blankMegabytes)
                    await rest()
                }
            }
            if round == 0 {
                if stoppedForHeat() { return }
                await oneOffCosts(scenes: scenes)
            }
        }
        emit("DONE", "\(self.order) measurements")
    }

    // MARK: Notes, state, rests

    func emitNote(_ text: String) {
        var record = BaselineRecord(kind: "note", note: text)
        stamp(&record)
        emit("BASE", record)
    }

    func stamp(_ record: inout BaselineRecord) {
        let state = MachineState.current()
        record.order = order
        record.thermal = state.thermal
        record.lowPowerMode = state.lowPowerMode
        record.power = state.power
        record.load = loadAverage()
    }

    /// Stops the plan, with a record the run scripts read as heat, when the system says "serious".
    private func stoppedForHeat() -> Bool {
        let state = MachineState.current()
        guard state.thermal == "serious" || state.thermal == "critical" else { return false }
        var record = BaselineRecord(
            kind: "stopped",
            note:
                "stopped by the plan: the device reports \(state.thermal); let it cool and run again"
        )
        stamp(&record)
        emit("BASE", record)
        return true
    }

    /// A rest between measurements, longer when the device is warm.
    private func rest() async {
        var seconds = options.pause ?? (stage == nil ? 0.25 : 2.0)
        // Warm already: rest twice as long, as a fanless machine's clocks fall with its heat.
        if MachineState.current().thermal != "nominal" { seconds *= 2 }
        await pause(seconds)
    }

    // MARK: Rigs

    private func makeRig(scene: BenchScene, lever: Lever) async -> BaselineRig? {
        order += 1
        let bodies = scene.bodies()
        let aspect = Float(targetSize.width / targetSize.height)
        let camera = scene.camera(aspectRatio: aspect)
        let controller = ViewportController(configuration: lever.configuration(camera: camera))
        stage?.status = "\(order): \(scene.rawValue) \(lever.name)"
        let before = UInt64(device.currentAllocatedSize)
        let attached = await attach(controller, bodies: bodies)
        guard let renderer = attached.renderer else {
            emitNote("no renderer for \(scene.rawValue) \(lever.name)")
            return nil
        }
        var size = attached.size
        if lever.renderScale != 1 {
            size = CGSize(
                width: (size.width * lever.renderScale).rounded(),
                height: (size.height * lever.renderScale).rounded())
        }
        // The live view draws no more: every frame measured is one this plan encodes.
        attached.view?.isPaused = true
        guard let targets = targets(renderer, size: size) else {
            emitNote("no render targets of \(Int(size.width)) x \(Int(size.height))")
            return nil
        }
        await pause(0.2)
        return BaselineRig(
            scene: scene, controller: controller, renderer: renderer, targets: targets,
            view: attached.view, size: size, camera: camera, memoryBefore: before)
    }

    private func release(_ rig: BaselineRig?) async {
        stage?.content = nil
        await pause(0.3)
    }

    /// Metal memory a renderer holds with no body at all, at the size a rig is drawn at.
    private func blankMemory() async -> Double {
        order += 1
        let before = UInt64(device.currentAllocatedSize)
        let controller = ViewportController(
            configuration: Lever.base.configuration(camera: CameraState()))
        let attached = await attach(controller, bodies: [])
        var megabytes = 0.0
        if let renderer = attached.renderer {
            attached.view?.isPaused = true
            if let targets = targets(renderer, size: attached.size) {
                for _ in 0..<3 { autoreleasepool { encode(renderer, targets: targets) } }
                waitForGPU(renderer)
                megabytes = Double(UInt64(device.currentAllocatedSize) &- before) / 1_048_576
                var record = BaselineRecord(kind: "memory", scene: "blank", variant: "base")
                record.width = Int(attached.size.width)
                record.height = Int(attached.size.height)
                record.metrics["metalMB"] = megabytes
                stamp(&record)
                emit("BASE", record)
            }
        }
        await release(nil)
        return megabytes
    }

    func waitForGPU(_ renderer: ViewportRenderer) {
        guard let buffer = renderer.renderCommandQueue.makeCommandBuffer() else { return }
        buffer.commit()
        buffer.waitUntilCompleted()
    }

    // MARK: Frames

    /// Encodes frames back to back, at most three on the GPU, for `seconds` and at least
    /// `minFrames`, and returns what the burst did.
    ///
    /// Synchronous: it blocks the main thread on the completion semaphore, as a saturated frame
    /// loop must. `record` has the GPU probe keep the command buffers' times; `markFrames` tells
    /// the frame probe where each frame begins.
    private func runBurst(
        _ rig: BaselineRig, orbit: Bool, seconds: Double, minFrames: Int, record: Bool,
        markFrames: Bool = false
    ) -> BaselineBurst {
        var burst = BaselineBurst()
        let queue = rig.renderer.renderCommandQueue
        let done = DispatchSemaphore(value: 0)
        GPUProbe.shared.signalCompletions(of: queue, on: done)
        defer { GPUProbe.shared.signalCompletions(of: nil, on: nil) }
        var inFlight = 0
        burst.counted = RetiredCounters.read() != nil
        if record { GPUProbe.shared.start() }
        let began = CFAbsoluteTimeGetCurrent()
        while burst.frames < minFrames || CFAbsoluteTimeGetCurrent() - began < seconds {
            if burst.frames >= 4000 { break }
            if inFlight == 3 {
                guard done.wait(timeout: .now() + 5) == .success else {
                    burst.failed = true
                    break
                }
                inFlight -= 1
            }
            if orbit { rig.orbit(frame: burst.frames) }
            if markFrames {
                MetalFrameProbe.shared.markFrame(finalColor: rig.targets.resolveTexture)
            }
            let first = burst.counted ? RetiredCounters.read() : nil
            let started = threadCPUMilliseconds()
            autoreleasepool { encode(rig.renderer, targets: rig.targets) }
            let encoded = threadCPUMilliseconds() - started
            if let first, let last = RetiredCounters.read() {
                burst.instructions += last.instructions &- first.instructions
                burst.cycles += last.cycles &- first.cycles
            }
            burst.cpu.append(encoded)
            burst.frames += 1
            inFlight += 1
        }
        while inFlight > 0, done.wait(timeout: .now() + 5) == .success { inFlight -= 1 }
        if inFlight > 0 { burst.failed = true }
        burst.seconds = CFAbsoluteTimeGetCurrent() - began
        if record { burst.samples = GPUProbe.shared.stop() }
        return burst
    }

    /// Frames until the time of one holds still within 8%, after at least `seconds`.
    ///
    /// A GPU that was resting has lowered its clock and takes a moment to raise it again, which is
    /// what a burst measured straight after a rest would otherwise include.
    private func warmUp(_ rig: BaselineRig, orbit: Bool, seconds: Double) -> Bool {
        let first = runBurst(rig, orbit: orbit, seconds: seconds, minFrames: 10, record: false)
        guard !first.failed else { return false }
        var previous = first.wallMsPerFrame
        for _ in 0..<6 {
            let next = runBurst(rig, orbit: orbit, seconds: 0, minFrames: 8, record: false)
            guard !next.failed else { return false }
            if abs(next.wallMsPerFrame / previous - 1) < 0.08 { return true }
            previous = next.wallMsPerFrame
        }
        return true
    }

    /// Measures one rig: a census of its frame, then still, then orbiting, then the passes.
    private func measureRig(
        scene: BenchScene, lever: Lever, round: Int, blankMegabytes: Double
    ) async {
        guard let rig = await makeRig(scene: scene, lever: lever) else { return }
        let burstSeconds = max(0.4, options.seconds / 5)
        let first = runBurst(rig, orbit: false, seconds: 0, minFrames: 3, record: false)
        waitForGPU(rig.renderer)
        guard !first.failed else {
            emitNote("a frame did not complete: \(scene.rawValue) \(lever.name) round \(round)")
            await release(rig)
            return
        }
        if round == 0, lever.name != "base-again" { census(rig, lever: lever) }

        var megabytes = Double(UInt64(device.currentAllocatedSize) &- rig.memoryBefore) / 1_048_576
        megabytes = max(megabytes, 0)
        var completed = warmUp(rig, orbit: false, seconds: burstSeconds / 2)
        for motion in ["still", "orbit"] where completed {
            let orbiting = motion == "orbit"
            rig.rest()
            if orbiting { completed = warmUp(rig, orbit: true, seconds: burstSeconds / 2) }
            guard completed else { break }
            let speedBefore = speedCheck?.measure()
            let before = SystemSnapshot.take()
            let burst = runBurst(
                rig, orbit: orbiting, seconds: burstSeconds, minFrames: 24, record: true)
            let after = SystemSnapshot.take()
            let speedAfter = speedCheck?.measure()
            guard !burst.failed else {
                completed = false
                break
            }
            var record = framesRecord(
                burst, rig: rig, lever: lever, round: round, motion: motion, before: before,
                after: after)
            // The GPU's speed through the burst: the mean of a check just before and just after.
            let speeds = [speedBefore, speedAfter].compactMap { $0 }
            if !speeds.isEmpty {
                record.metrics["speedMs"] = speeds.reduce(0, +) / Double(speeds.count)
                record.metrics["speedBeforeMs"] = speedBefore
                record.metrics["speedAfterMs"] = speedAfter
            }
            if motion == "still" {
                record.metrics["metalMB"] = megabytes
                record.metrics["sceneMB"] = max(0, megabytes - blankMegabytes)
                record.metrics["footprintMB"] = processFootprintMegabytes()
            }
            emit("BASE", record)
        }
        if completed { passRecords(rig, lever: lever, round: round) }
        if !completed {
            emitNote("a frame did not complete: \(scene.rawValue) \(lever.name) round \(round)")
        }
        await release(rig)
    }

    private func framesRecord(
        _ burst: BaselineBurst, rig: BaselineRig, lever: Lever, round: Int, motion: String,
        before: SystemSnapshot, after: SystemSnapshot
    ) -> BaselineRecord {
        var record = BaselineRecord(
            kind: "frames", round: round, scene: rig.scene.rawValue, variant: lever.name,
            motion: motion)
        record.width = Int(rig.size.width)
        record.height = Int(rig.size.height)
        let queue = ObjectIdentifier(rig.renderer.renderCommandQueue as AnyObject)
        let mine = burst.samples.filter { $0.queue == queue }
        let stats = GPUStats(mine)
        let chunks = Self.busyPerFrame(of: mine, inRunsOf: 12)
        let frames = Double(burst.frames)
        let cpuTotal = burst.cpu.reduce(0, +)
        record.metrics = [
            "frames": frames,
            "seconds": burst.seconds,
            "gpuMs": stats.busyMs / frames,
            "gpuChunkMs": chunks.isEmpty ? stats.busyMs / frames : median(chunks),
            "gpuChunkMinMs": chunks.min() ?? stats.busyMs / frames,
            "gpuIntervalMs": stats.intervalMs,
            "gpuMedianMs": stats.medianMs,
            "gpuP10Ms": stats.p10Ms,
            "gpuP90Ms": stats.p90Ms,
            "gpuBuffersPerFrame": Double(stats.count) / frames,
            "gpuErrors": Double(stats.failed),
            "cpuEncodeMs": median(burst.cpu),
            "cpuEncodeMeanMs": cpuTotal / frames,
            "wallMs": burst.wallMsPerFrame,
        ]
        if burst.counted, burst.instructions > 0 {
            record.metrics["instructionsM"] = Double(burst.instructions) / frames / 1e6
            record.metrics["cyclesM"] = Double(burst.cycles) / frames / 1e6
            // Cycles over CPU time: how fast the CPU ran while it encoded.
            if cpuTotal > 0 { record.metrics["cpuGHz"] = Double(burst.cycles) / cpuTotal / 1e6 }
        }
        stamp(&record)
        record.otherGPUMsPerSecond =
            SystemSnapshot.otherGPUMsPerSecond(from: before, to: after)?.others
        return record
    }

    /// GPU busy time per frame for each run of consecutive command buffers.
    ///
    /// A burst can then be summed up by its typical stretch as well as by its total: a stretch
    /// that a clock change or another process's work lengthened shows as one outlier among many.
    static func busyPerFrame(of samples: [GPUSample], inRunsOf size: Int) -> [Double] {
        let valid = samples.filter { !$0.failed && $0.start > 0 && $0.end >= $0.start }
            .sorted { $0.start < $1.start }
        var edge = -Double.infinity
        var runs: [Double] = []
        var covered = 0.0
        var count = 0
        for sample in valid {
            covered += max(0, sample.end - max(sample.start, edge))
            edge = max(edge, sample.end)
            count += 1
            if count == size {
                runs.append(covered * 1000 / Double(size))
                covered = 0
                count = 0
            }
        }
        return runs
    }

    // MARK: Passes and draws

    /// The passes and draws of one frame at default settings.
    private func census(_ rig: BaselineRig, lever: Lever) {
        let probe = MetalFrameProbe.shared
        guard probe.install(device: device, countDraws: true) else {
            emitNote("passes and draws not counted: the encoder methods could not be probed")
            return
        }
        defer { probe.uninstall() }
        probe.begin(queue: rig.renderer.renderCommandQueue)
        probe.markFrame(finalColor: rig.targets.resolveTexture)
        autoreleasepool { encode(rig.renderer, targets: rig.targets) }
        let frames = probe.end()
        waitForGPU(rig.renderer)
        guard let frame = frames.first else { return }
        var record = BaselineRecord(
            kind: "census", scene: rig.scene.rawValue, variant: lever.name)
        record.width = Int(rig.size.width)
        record.height = Int(rig.size.height)
        record.census = frame.passes.map {
            CensusPass(
                name: $0.name, draws: $0.draws, width: $0.width, height: $0.height,
                samples: $0.sampleCount)
        }
        record.metrics = [
            "passes": Double(frame.passes.count), "draws": Double(frame.draws),
            "computeEncoders": Double(frame.computeEncoders),
            "blitEncoders": Double(frame.blitEncoders),
        ]
        stamp(&record)
        emit("BASE", record)
    }

    /// The time of each render pass of an orbiting burst, from timestamps at the boundaries of
    /// its vertex and fragment stages.
    ///
    /// Passes overlap: the vertex work of one runs while the fragment work of the one before
    /// does. So each pass is reported three ways, and only one adds up. `exclusiveMs` is the part
    /// of the pass no earlier pass covers, and the exclusive times of a frame sum to the time the
    /// GPU had at least one pass running. `vertexMs` and `fragmentMs` are the stages' own lengths,
    /// and overlap each other and the neighbouring passes. Time the passes do not cover (compute,
    /// blits, gaps) is the difference between `gpuMs` and `coveredMs`.
    private func passRecords(_ rig: BaselineRig, lever: Lever, round: Int) {
        guard MetalFrameProbe.supportsPassTiming(device) else { return }
        let probe = MetalFrameProbe.shared
        guard probe.install(device: device) else {
            emitNote("per-pass times left out: the encoder methods could not be probed")
            return
        }
        defer { probe.uninstall() }
        let frames = 20
        guard
            probe.begin(queue: rig.renderer.renderCommandQueue, timing: true, capacity: frames * 16)
        else {
            _ = probe.end()
            emitNote("per-pass times left out: the sample buffer could not be made")
            return
        }
        rig.rest()
        let burst = runBurst(
            rig, orbit: true, seconds: 0, minFrames: frames, record: true, markFrames: true)
        let (_, timed) = probe.endTimed()
        guard !burst.failed else { return }
        // The first frames of a burst are the warmest; those with no timestamps are dropped.
        let usable = timed.dropFirst(2).filter { !$0.isEmpty }
        guard let layout = usable.first, usable.allSatisfy({ $0.count == layout.count }) else {
            emitNote("per-pass times left out: the timestamps did not come back for every pass")
            return
        }
        var passes: [PassTiming] = []
        for index in layout.indices {
            let column = usable.map { $0[index] }
            let origin = usable.map { frame in frame.map(\.startMs).min() ?? 0 }
            func offset(_ pick: (PassTiming) -> Double) -> Double {
                median(zip(usable, origin).map { frame, start in pick(frame[index]) - start })
            }
            passes.append(
                PassTiming(
                    name: layout[index].name, vertexMs: median(column.map(\.vertexMs)),
                    fragmentMs: median(column.map(\.fragmentMs)),
                    startMs: offset(\.startMs), endMs: offset(\.endMs),
                    exclusiveMs: median(column.map(\.exclusiveMs))))
        }
        let spans = usable.map { frame in
            (frame.map(\.endMs).max() ?? 0) - (frame.map(\.startMs).min() ?? 0)
        }
        let covered = usable.map { frame in frame.reduce(0) { $0 + $1.exclusiveMs } }
        let queue = ObjectIdentifier(rig.renderer.renderCommandQueue as AnyObject)
        let stats = GPUStats(burst.samples.filter { $0.queue == queue })
        let gpu = stats.busyMs / Double(burst.frames)
        var record = BaselineRecord(
            kind: "passes", round: round, scene: rig.scene.rawValue, variant: lever.name,
            motion: "orbit")
        record.width = Int(rig.size.width)
        record.height = Int(rig.size.height)
        record.passes = passes
        record.metrics = [
            "frames": Double(usable.count),
            "frameSpanMs": median(spans),
            "coveredMs": median(covered),
            "gpuMs": gpu,
            // How much of the frame the passes account for. Far from 1 means the timestamps are
            // not in nanoseconds, or that a lot of the frame is outside any render pass.
            "coverage": gpu > 0 ? median(covered) / gpu : 0,
        ]
        stamp(&record)
        emit("BASE", record)
    }

    // MARK: One-off costs

    private func oneOffCosts(scenes: [BenchScene]) async {
        loadCosts(scenes: scenes)
        await idleCost()
        heightfieldReplaceCost()
    }

    /// First frame of a new scene minus a later frame, which is how long loading it stalls the
    /// main thread, and the same with normal smoothing.
    private func firstFrameCost(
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

    private func loadCosts(scenes: [BenchScene]) {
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
    private func idleCost() async {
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
    private func idleControl() async {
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
    private func heightfieldReplaceCost() {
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
