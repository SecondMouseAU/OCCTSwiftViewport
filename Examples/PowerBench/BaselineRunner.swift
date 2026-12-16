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
//
// The value types are in `BaselineRecords.swift`, the one-off costs in `BaselineOneOffs.swift`.

import Foundation
@preconcurrency import Metal
import MetalKit
import SwiftUI

@testable import OCCTSwiftViewport

// MARK: - The plan

extension BenchRunner {
    static var speedCheckBuilt = false
    static var speedCheckShared: GPUSpeedCheck?

    /// The fastest the speed check has read in this run, which a burst is judged against.
    static var bestSpeedCheck: Double?
    /// Bursts that may still be repeated in this run (see `measureRig`).
    static var burstRetriesLeft = 0
    /// A burst whose speed checks are both within 3% of the best counts as taken at full speed,
    /// and `summarize.py` uses the same 3% to pick the bursts it reports from.
    static let speedTolerance = 1.03
    /// A burst that missed by more than this is on a machine that is hot, which a rest of a few
    /// seconds does not cure, so it is not repeated.
    static let speedRetryLimit = 1.15
    static let burstRetries = 10

    /// The speed check of this device, built once.
    var speedCheck: GPUSpeedCheck? {
        if !Self.speedCheckBuilt {
            Self.speedCheckBuilt = true
            Self.speedCheckShared = GPUSpeedCheck(device: device)
        }
        return Self.speedCheckShared
    }

    var isDebugBuild: Bool {
        #if DEBUG
            true
        #else
            false
        #endif
    }

    /// The measured variants of a round: `base`, any levers asked for, and `base` again.
    func variants() -> [Lever] {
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
        Self.bestSpeedCheck = nil
        Self.burstRetriesLeft = Self.burstRetries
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
    func stoppedForHeat() -> Bool {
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
    func rest() async {
        var seconds = options.pause ?? (stage == nil ? 0.25 : 2.0)
        // Warm already: rest twice as long, as a fanless machine's clocks fall with its heat.
        if MachineState.current().thermal != "nominal" { seconds *= 2 }
        await pause(seconds)
    }

    // MARK: Rigs

    func makeRig(scene: BenchScene, lever: Lever) async -> BaselineRig? {
        order += 1
        let bodies = scene.bodies()
        let aspect = Float(targetSize.width / targetSize.height)
        let camera = scene.camera(aspectRatio: aspect)
        let controller = ViewportController(configuration: lever.configuration(camera: camera))
        stage?.status = "\(order): \(scene.rawValue) \(lever.name)"
        let before = await settledAllocatedSize()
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

    func release(_ rig: BaselineRig?) async {
        stage?.content = nil
        await pause(0.3)
    }

    /// What Metal has allocated for the device, read once an earlier rig's release has finished:
    /// the figure no longer changes between two reads 50 ms apart (or 1 s has passed).
    func settledAllocatedSize() async -> Int {
        var last = device.currentAllocatedSize
        for _ in 0..<20 {
            await pause(0.05)
            let now = device.currentAllocatedSize
            if now == last { return now }
            last = now
        }
        return last
    }

    /// Megabytes allocated since `before`, or nil when the figure fell (something else freed
    /// memory in between, so the difference says nothing about the scene).
    func megabytesAdded(since before: Int) -> Double? {
        let difference = Int64(device.currentAllocatedSize) - Int64(before)
        return difference < 0 ? nil : Double(difference) / 1_048_576
    }

    /// Metal memory a renderer holds with no body at all, at the size a rig is drawn at.
    func blankMemory() async -> Double? {
        order += 1
        let before = await settledAllocatedSize()
        let controller = ViewportController(
            configuration: Lever.base.configuration(camera: CameraState()))
        let attached = await attach(controller, bodies: [])
        var megabytes: Double?
        if let renderer = attached.renderer {
            attached.view?.isPaused = true
            if let targets = targets(renderer, size: attached.size) {
                for _ in 0..<3 { autoreleasepool { encode(renderer, targets: targets) } }
                waitForGPU(renderer)
                megabytes = megabytesAdded(since: before)
                var record = BaselineRecord(kind: "memory", scene: "blank", variant: "base")
                record.width = Int(attached.size.width)
                record.height = Int(attached.size.height)
                record.metrics["metalMB"] = megabytes
                // What the harness's own off-screen targets hold (4x MSAA colour, depth and
                // stencil, and the resolve texture, at the size of the screen). A live view has
                // targets of its own of the same kind, made by the MTKView, and not these.
                let held: [MTLTexture?] = [
                    targets.colorTexture, targets.depthStencilTexture, targets.resolveTexture,
                ]
                record.metrics["targetsMB"] =
                    Double(held.compactMap { $0?.allocatedSize }.reduce(0, +)) / 1_048_576
                record.metrics["hasView"] = attached.view == nil ? 0 : 1
                stamp(&record)
                if megabytes != nil {
                    emit("BASE", record)
                } else {
                    emitNote("Metal memory fell while a blank renderer was measured: not recorded")
                }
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
    func runBurst(
        _ rig: BaselineRig, orbit: Bool, seconds: Double, minFrames: Int, record: Bool,
        markFrames: Bool = false, exactFrames: Int? = nil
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
        func more() -> Bool {
            if let exactFrames { return burst.frames < exactFrames }
            return burst.frames < minFrames || CFAbsoluteTimeGetCurrent() - began < seconds
        }
        while more() {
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
    func warmUp(_ rig: BaselineRig, orbit: Bool, seconds: Double) -> Bool {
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
    func measureRig(
        scene: BenchScene, lever: Lever, round: Int, blankMegabytes: Double?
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

        let megabytes = megabytesAdded(since: rig.memoryBefore)
        var completed = warmUp(rig, orbit: false, seconds: burstSeconds / 2)
        for motion in ["still", "orbit"] where completed {
            let orbiting = motion == "orbit"
            rig.rest()
            if orbiting { completed = warmUp(rig, orbit: true, seconds: burstSeconds / 2) }
            guard completed else { break }
            // A burst taken while the GPU was slower than it can run (a machine or a phone that
            // has warmed up, a clock still rising) is taken again after a rest, a few times at
            // most in all, so that most of the bursts a log holds are at full speed.
            var attempt = 0
            attempts: while true {
                let speedBefore = speedCheck?.measure()
                let before = SystemSnapshot.take()
                // An orbiting burst is one full turn, so every burst sees the same views.
                let burst = runBurst(
                    rig, orbit: orbiting, seconds: burstSeconds, minFrames: 24, record: true,
                    exactFrames: orbiting ? BaselineRig.orbitFrames : nil)
                let after = SystemSnapshot.take()
                let speedAfter = speedCheck?.measure()
                guard !burst.failed else {
                    completed = false
                    break attempts
                }
                var record = framesRecord(
                    burst, rig: rig, lever: lever, round: round, motion: motion, before: before,
                    after: after)
                // The GPU's speed through the burst: the mean of a check just before and just
                // after.
                let speeds = [speedBefore, speedAfter].compactMap { $0 }
                if !speeds.isEmpty {
                    record.metrics["speedMs"] = speeds.reduce(0, +) / Double(speeds.count)
                    record.metrics["speedBeforeMs"] = speedBefore
                    record.metrics["speedAfterMs"] = speedAfter
                }
                record.metrics["attempt"] = Double(attempt)
                if motion == "still" {
                    if let megabytes {
                        record.metrics["metalMB"] = megabytes
                        if let blankMegabytes {
                            record.metrics["sceneMB"] = max(0, megabytes - blankMegabytes)
                        }
                    }
                    record.metrics["footprintMB"] = processFootprintMegabytes()
                }
                emit("BASE", record)
                for speed in speeds {
                    Self.bestSpeedCheck = min(Self.bestSpeedCheck ?? speed, speed)
                }
                guard let best = Self.bestSpeedCheck, let worst = speeds.max(),
                    worst > best * Self.speedTolerance, worst <= best * Self.speedRetryLimit,
                    attempt < 2, Self.burstRetriesLeft > 0,
                    !["serious", "critical"].contains(MachineState.current().thermal)
                else { break attempts }
                Self.burstRetriesLeft -= 1
                attempt += 1
                await pause((options.pause ?? (stage == nil ? 0.25 : 2.0)) * 3)
                rig.rest()
                completed = warmUp(rig, orbit: orbiting, seconds: burstSeconds / 2)
                guard completed else { break attempts }
            }
            guard completed else { break }
        }
        if completed { passRecords(rig, lever: lever, round: round) }
        if !completed {
            emitNote("a frame did not complete: \(scene.rawValue) \(lever.name) round \(round)")
        }
        await release(rig)
    }

    func framesRecord(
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
    func census(_ rig: BaselineRig, lever: Lever) {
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
    func passRecords(_ rig: BaselineRig, lever: Lever, round: Int) {
        guard MetalFrameProbe.supportsPassTiming(device) else { return }
        let probe = MetalFrameProbe.shared
        guard probe.install(device: device) else {
            emitNote("per-pass times left out: the encoder methods could not be probed")
            return
        }
        defer { probe.uninstall() }
        let frames = BaselineRig.orbitFrames
        guard
            probe.begin(queue: rig.renderer.renderCommandQueue, timing: true, capacity: frames * 8)
        else {
            _ = probe.end()
            emitNote("per-pass times left out: the sample buffer could not be made")
            return
        }
        rig.rest()
        let burst = runBurst(
            rig, orbit: true, seconds: 0, minFrames: frames, record: true, markFrames: true,
            exactFrames: frames)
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
}
