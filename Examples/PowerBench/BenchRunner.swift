// BenchRunner.swift
// Runs a plan: for each scene and lever, builds a fresh controller and renderer, measures, and
// prints one line of JSON per measurement (`PB-ENV`, `PB-RESULT`, `PB-NOTE`, `PB-DONE`).

import Foundation
@preconcurrency import Metal
import MetalKit
import SwiftUI

@testable import OCCTSwiftViewport

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

struct BenchOptions {
    var plan = "full"
    var rounds = 3
    var seconds = 3.0
    var scenes = BenchScene.power
    var modes: [MeasurementMode] = [.live, .saturated]
    var captures = true
    /// Only levers with these names, or all when empty.
    var levers: Set<String> = []
    var output: URL?
    /// Off-screen target size for runs without a window.
    var size = CGSize(width: 2560, height: 1600)
    /// Window size in points for on-screen runs on macOS.
    var window = CGSize(width: 1280, height: 800)
    /// A mesh file to measure as one more scene (`baseline` plan).
    var meshPath: String?
    /// The commit the build is of, which the run scripts pass in.
    var commit: String?
    /// Whether the working tree had changes when the build was made.
    var dirty = false
    /// Seconds to rest between measurements, or the plan's own choice.
    var pause: Double?

    init(arguments: [String] = CommandLine.arguments) {
        var scenesGiven = false
        var secondsGiven = false
        var iterator = arguments.dropFirst().makeIterator()
        while let argument = iterator.next() {
            switch argument {
            case "--plan": plan = iterator.next() ?? plan
            case "--rounds": rounds = iterator.next().flatMap(Int.init) ?? rounds
            case "--seconds":
                secondsGiven = true
                seconds = iterator.next().flatMap(Double.init) ?? seconds
            case "--scenes":
                scenesGiven = true
                scenes = (iterator.next() ?? "").split(separator: ",").compactMap {
                    BenchScene(rawValue: String($0))
                }
            case "--modes":
                modes = (iterator.next() ?? "").split(separator: ",").compactMap {
                    MeasurementMode(rawValue: String($0))
                }
            case "--levers":
                levers = Set((iterator.next() ?? "").split(separator: ",").map(String.init))
            case "--no-captures": captures = false
            case "--out": output = iterator.next().map { URL(fileURLWithPath: $0) }
            case "--size": size = Self.dimensions(iterator.next()) ?? size
            case "--window": window = Self.dimensions(iterator.next()) ?? window
            case "--mesh": meshPath = iterator.next()
            case "--commit": commit = iterator.next()
            case "--dirty": dirty = true
            case "--pause": pause = iterator.next().flatMap(Double.init)
            default: break
            }
        }
        if plan == "baseline" {
            if !scenesGiven { scenes = BenchScene.baseline + (meshPath == nil ? [] : [.mesh]) }
            // A baseline burst is a fifth of this, so the plan fits in a couple of minutes.
            if !secondsGiven { seconds = 2.0 }
        }
    }

    /// Reads `WIDTHxHEIGHT`.
    private static func dimensions(_ text: String?) -> CGSize? {
        let parts = (text ?? "").split(separator: "x").compactMap { Double($0) }
        return parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : nil
    }

    /// The (mode, lever) pairs for one scene.
    func cases(for scene: BenchScene) -> [(MeasurementMode, Lever)] {
        var list: [(MeasurementMode, Lever)] = []
        for mode in modes {
            // The zoomed-in view exists for tessellation only.
            if scene == .cadClose {
                var levers = plan == "idle" ? [] : [Lever.base] + Lever.refinements
                if !self.levers.isEmpty { levers.removeAll { !self.levers.contains($0.name) } }
                list += levers.map { (mode, $0) }
                continue
            }
            var levers: [Lever]
            switch (plan, mode) {
            case ("idle", .live):
                levers = [Lever(name: "blank", blank: true), .base] + Lever.rates
            case ("idle", .paced):
                levers = [Lever(name: "blank", blank: true), .base] + Lever.rates
                levers.removeAll(where: \.paused)
            case ("idle", .saturated): levers = [.base, .lite]
            case (_, .live), (_, .paced):
                levers = Lever.effects + Lever.rates
                if scene == .cad { levers += Lever.refinements }
                if scene == .terrain { levers += Lever.terrainDetail }
                if mode == .paced {
                    levers.removeAll(where: \.paused)
                    levers.insert(Lever(name: "blank", blank: true), at: 0)
                } else if scene == scenes.first {
                    levers.insert(Lever(name: "blank", blank: true), at: 0)
                }
            case (_, .saturated):
                levers = Lever.effects
                if scene == .cad { levers += Lever.refinements }
                if scene == .terrain { levers += Lever.terrainDetail }
            }
            if !self.levers.isEmpty { levers.removeAll { !self.levers.contains($0.name) } }
            list += levers.map { (mode, $0) }
        }
        return list
    }
}

/// The view the runner is measuring.
@MainActor
final class BenchStage: ObservableObject {
    struct Content: Identifiable {
        var id: Int
        var controller: ViewportController
        var bodies: [ViewportBody]
    }

    @Published var content: Content?
    @Published var status = "idle"
}

@MainActor
final class BenchRunner {
    let stage: BenchStage?
    let options: BenchOptions
    let device: MTLDevice
    var order = 0
    private var references: [BenchScene: Frame] = [:]
    private var log: FileHandle?

    /// `stage` is `nil` for a run without a window.
    init(stage: BenchStage?, options: BenchOptions) {
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("no Metal device") }
        self.stage = stage
        self.options = options
        self.device = device
        GPUProbe.install(device: device)
        if let url = options.output {
            FileManager.default.createFile(atPath: url.path, contents: nil)
            log = try? FileHandle(forWritingTo: url)
        }
    }

    // MARK: Output

    func emit(_ tag: String, _ line: String) {
        let text = "PB-\(tag) \(line)\n"
        print(text, terminator: "")
        fflush(stdout)
        log?.write(Data(text.utf8))
    }

    func emit(_ tag: String, _ value: some Encodable) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(value) {
            emit(tag, String(decoding: data, as: UTF8.self))
        }
    }

    // MARK: Run

    func run(screen: CGSize, maximumFPS: Int) async {
        if options.plan == "baseline" {
            await runBaseline(screen: screen, maximumFPS: maximumFPS)
            return
        }
        let state = MachineState.current()
        emit(
            "ENV",
            BenchEnvironment(
                model: MachineState.model,
                os: ProcessInfo.processInfo.operatingSystemVersionString, gpu: device.name,
                meshShaders: device.supportsFamily(.apple9), screenWidth: Int(screen.width),
                screenHeight: Int(screen.height), screenMaximumFPS: maximumFPS,
                scenes: Dictionary(
                    uniqueKeysWithValues: options.scenes.map { ($0.rawValue, $0.size) }),
                plan: options.plan, rounds: options.rounds, lowPowerMode: state.lowPowerMode,
                power: state.power, battery: state.battery, thermal: state.thermal))

        for round in 0..<options.rounds {
            for scene in options.scenes {
                var cases = options.cases(for: scene)
                // Alternate the order, so slow drift (heat, clocks) does not favour one lever.
                // The default stays first: the others compare their pixels against it.
                if round % 2 == 1 {
                    let first = cases.filter { $0.1.name == "base" }
                    cases = first + cases.reversed().filter { $0.1.name != "base" }
                }
                for (mode, lever) in cases {
                    await measure(scene: scene, lever: lever, mode: mode, round: round)
                }
            }
        }
        emit("DONE", "\(order) measurements")
    }

    func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    private func measure(scene: BenchScene, lever: Lever, mode: MeasurementMode, round: Int) async {
        order += 1
        var result = BenchResult(
            round: round, order: order, scene: scene.rawValue, mode: mode, lever: lever.name,
            fpsRequested: lever.fps)
        let bodies = scene.bodies()
        let aspect = Float(targetSize.width / targetSize.height)
        let controller = ViewportController(
            configuration: lever.configuration(camera: scene.camera(aspectRatio: aspect)))
        controller.debugDisableTessellation = lever.disableTessellation
        stage?.status = "\(order): round \(round) \(scene.rawValue) \(mode.rawValue) \(lever.name)"

        let attached = await attach(controller, bodies: bodies, blank: lever.blank)
        let renderer = attached.renderer
        let view = attached.view
        guard lever.blank || renderer != nil else {
            emit("NOTE", "no renderer for \(scene.rawValue) \(lever.name)")
            return
        }
        var size = attached.size
        if lever.renderScale != 1 {
            size = CGSize(
                width: (size.width * lever.renderScale).rounded(),
                height: (size.height * lever.renderScale).rounded())
            view?.autoResizeDrawable = false
            view?.drawableSize = size
        }
        result.width = Int(size.width)
        result.height = Int(size.height)
        result.msaa = renderer?.pipelineSampleCount ?? 0
        result.quality = renderer.map { "\($0.effectiveRenderingQuality)" } ?? ""

        var completed = true
        switch mode {
        case .live:
            if lever.paused {
                await pause(1.0)
                view?.isPaused = true
                await pause(0.5)
            } else {
                await pause(1.5)
            }
            await window(&result, renderer: renderer) { await self.pause(self.options.seconds) }
        case .saturated:
            view?.isPaused = true
            if let renderer, let target = targets(renderer, size: size) {
                // The first frame uploads buffers and builds patches on its own command buffers.
                autoreleasepool { encode(renderer, targets: target) }
                await pause(0.3)
                completed = saturate(&result, renderer: renderer, target: target)
            } else {
                completed = false
            }
        case .paced:
            let target = renderer.flatMap { targets($0, size: size) }
            if let renderer, let target {
                // As for flat out: the first frame uploads buffers and builds patches.
                autoreleasepool { encode(renderer, targets: target) }
                await pause(0.3)
            }
            await window(&result, renderer: renderer) {
                completed = self.pacedFrames(renderer: renderer, target: target, fps: lever.fps)
            }
        }

        // A viewport that drew nothing (device locked, app out of the foreground, GPU error) is a
        // failed measurement, not a saving of 100%: note it instead of filing zeros.
        guard completed, lever.blank || lever.paused || result.frames > 0 else {
            emit("NOTE", "failed: \(scene.rawValue) \(mode.rawValue) \(lever.name) round \(round)")
            stage?.content = nil
            await pause(0.3)
            return
        }

        if let renderer {
            result.uniformTessellationFactor = renderer.lastUniformTessellationFactor
            result.ssaoPasses = renderer.ssaoOcclusionTargets.passesEncoded
            result.taaFrames = Int(renderer.taaFrameIndex)
            view?.isPaused = true
            if options.captures, round == 0, lever.changesPixels {
                capture(&result, renderer: renderer, controller: controller, scene: scene)
            }
        }
        emit("RESULT", result)
        stage?.content = nil
        await pause(0.3)
    }

    /// A renderer for `controller` and the size to draw it at.
    ///
    /// With a stage the controller is shown in the window's view, which gives the renderer its
    /// real drawable size and the view that is paused afterwards; without one the renderer stands
    /// alone and the size is `options.size`.
    func attach(
        _ controller: ViewportController, bodies: [ViewportBody], blank: Bool = false
    ) async -> (renderer: ViewportRenderer?, view: MTKView?, size: CGSize) {
        var renderer: ViewportRenderer?
        var view: MTKView?
        if let stage, !blank {
            stage.content = BenchStage.Content(id: order, controller: controller, bodies: bodies)
            for _ in 0..<50 where renderer == nil || view == nil {
                await pause(0.1)
                renderer = controller.attachedRenderer
                view = Self.findMetalView()
            }
        } else if !blank {
            renderer = ViewportRenderer(controller: controller, bodies: .constant(bodies))
        }
        var size = options.size
        if let view {
            // Let the drawable take the view's size before reading it.
            await pause(0.3)
            size = view.drawableSize
        }
        return (renderer, view, size)
    }

    /// Records the machine and the GPU around `work`.
    private func window(
        _ result: inout BenchResult, renderer: ViewportRenderer?, work: () async -> Void
    ) async {
        let state = MachineState.current()
        let before = SystemSnapshot.take()
        GPUProbe.shared.start()
        await work()
        let samples = GPUProbe.shared.stop()
        let after = SystemSnapshot.take()
        let seconds = after.wall - before.wall
        record(&result, state: state, before: before, after: after)

        let queue = renderer.map { ObjectIdentifier($0.renderCommandQueue as AnyObject) }
        let stats = GPUStats(samples.filter { $0.queue == queue })
        result.frames = stats.count
        result.fps = Double(stats.count) / seconds
        result.gpuMsMedian = stats.medianMs
        result.gpuMsP10 = stats.p10Ms
        result.gpuMsP90 = stats.p90Ms
        result.gpuBusyMsPerSecond = stats.busyMs / seconds
        result.gpuErrors = stats.failed
    }

    private func record(
        _ result: inout BenchResult, state: MachineState, before: SystemSnapshot,
        after: SystemSnapshot
    ) {
        let seconds = after.wall - before.wall
        let end = MachineState.current()
        result.startedAt = before.wall + Date.timeIntervalBetween1970AndReferenceDate
        result.seconds = seconds
        result.lowPowerMode = state.lowPowerMode
        result.thermal = end.thermal
        result.power = state.power
        result.battery = end.battery
        result.appActive = Self.isActive(stage != nil)
        result.cpuMsPerSecond = (after.cpuSeconds - before.cpuSeconds) * 1000 / seconds
        result.cpuMilliwatts = Double(after.cpuEnergyNJ &- before.cpuEnergyNJ) / 1e6 / seconds
        if let a = before.gpuEnergyNJ, let b = after.gpuEnergyNJ {
            result.gpuMilliwatts = (b - a) / 1e6 / seconds
        }
        if let other = SystemSnapshot.otherGPUMsPerSecond(from: before, to: after) {
            result.windowServerGPUMsPerSecond = other.server
            result.otherGPUMsPerSecond = other.others
        }
    }

    // MARK: Off-screen driving

    func encode(_ renderer: ViewportRenderer, targets: HeadlessRenderTargets) {
        guard
            let pass = targets.makeMainPassDescriptor(
                clearColor: MTLClearColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1)),
            let resolve = targets.resolveTexture
        else { return }
        renderer.encodeFrame(
            into: FrameRenderTargets(
                mainPassDescriptor: pass, finalColorTexture: resolve,
                size: CGSize(width: targets.width, height: targets.height), presentable: nil))
    }

    func targets(_ renderer: ViewportRenderer, size: CGSize) -> HeadlessRenderTargets? {
        let targets = HeadlessRenderTargets(device: renderer.metalDevice)
        guard
            targets.ensure(
                width: Int(size.width), height: Int(size.height),
                sampleCount: renderer.pipelineSampleCount)
        else { return nil }
        return targets
    }

    /// Encodes frames at `fps` for one measurement, with at most three on the GPU.
    ///
    /// A live view has three drawables, so its next frame waits while three are in flight, and the
    /// refreshes that pass meanwhile are dropped. Without that limit a scene the GPU cannot keep up
    /// with queues dozens of frames, and neither their times nor their count means anything.
    ///
    /// Returns `false` when a frame does not complete.
    private func pacedFrames(
        renderer: ViewportRenderer?, target: HeadlessRenderTargets?, fps: Int
    ) -> Bool {
        let done = DispatchSemaphore(value: 0)
        var inFlight = 0
        if let renderer {
            GPUProbe.shared.signalCompletions(of: renderer.renderCommandQueue, on: done)
        }
        defer { GPUProbe.shared.signalCompletions(of: nil, on: nil) }
        let start = CFAbsoluteTimeGetCurrent()
        var slot = 0
        while CFAbsoluteTimeGetCurrent() - start < options.seconds {
            let wait = start + Double(slot) / Double(fps) - CFAbsoluteTimeGetCurrent()
            if wait > 0 { usleep(useconds_t(wait * 1e6)) }
            if let renderer, let target {
                if inFlight == 3 {
                    guard done.wait(timeout: .now() + 5) == .success else { return false }
                    inFlight -= 1
                }
                autoreleasepool { encode(renderer, targets: target) }
                inFlight += 1
            }
            slot = max(slot + 1, Int((CFAbsoluteTimeGetCurrent() - start) * Double(fps)))
        }
        // Wait for the last frames, so that they do not run into the next measurement.
        while inFlight > 0, done.wait(timeout: .now() + 5) == .success { inFlight -= 1 }
        return inFlight == 0
    }

    /// Synchronous: it blocks the main thread on the completion semaphore.
    ///
    /// Returns `false`, leaving `result` unfilled, when a frame does not complete.
    private func saturate(
        _ result: inout BenchResult, renderer: ViewportRenderer, target: HeadlessRenderTargets
    ) -> Bool {
        let done = DispatchSemaphore(value: 0)
        var inFlight = 0
        var encoding = 0.0
        var encoded = 0
        GPUProbe.shared.signalCompletions(of: renderer.renderCommandQueue, on: done)
        defer { GPUProbe.shared.signalCompletions(of: nil, on: nil) }

        func frames(for seconds: Double) -> Bool {
            let start = CFAbsoluteTimeGetCurrent()
            while CFAbsoluteTimeGetCurrent() - start < seconds {
                if inFlight == 3 {
                    guard done.wait(timeout: .now() + 5) == .success else { return false }
                    inFlight -= 1
                }
                let began = CFAbsoluteTimeGetCurrent()
                autoreleasepool { encode(renderer, targets: target) }
                encoding += CFAbsoluteTimeGetCurrent() - began
                encoded += 1
                inFlight += 1
            }
            return true
        }

        guard frames(for: 0.6) else { return false }
        encoding = 0
        encoded = 0
        let state = MachineState.current()
        let before = SystemSnapshot.take()
        GPUProbe.shared.start()
        guard frames(for: max(1.0, options.seconds * 0.6)) else { return false }
        let samples = GPUProbe.shared.stop()
        let after = SystemSnapshot.take()
        while inFlight > 0, done.wait(timeout: .now() + 5) == .success { inFlight -= 1 }

        record(&result, state: state, before: before, after: after)
        let queue = ObjectIdentifier(renderer.renderCommandQueue as AnyObject)
        let stats = GPUStats(samples.filter { $0.queue == queue })
        let seconds = after.wall - before.wall
        result.frames = stats.count
        result.fps = Double(stats.count) / seconds
        result.gpuMsMedian = stats.medianMs
        result.gpuMsP10 = stats.p10Ms
        result.gpuMsP90 = stats.p90Ms
        result.gpuBusyMsPerSecond = stats.busyMs / seconds
        result.gpuIntervalMs = stats.intervalMs
        result.gpuErrors = stats.failed
        result.cpuEncodeMs = encoded > 0 ? encoding / Double(encoded) * 1000 : nil
        return true
    }

    // MARK: Visuals

    private func capture(
        _ result: inout BenchResult, renderer: ViewportRenderer, controller: ViewportController,
        scene: BenchScene
    ) {
        let width = result.width
        let height = result.height
        guard
            let pixels = renderer.renderHeadlessBGRA(
                width: width, height: height,
                backgroundColor: controller.resolvedBackgroundColor(isDark: false),
                frameCount: controller.enableTAA ? 16 : 2)
        else { return }
        let frame = Frame(pixels: pixels, width: width, height: height)
        if result.lever == "base" {
            references[scene] = frame
        }
        // A scaled frame is compared as the screen would show it: stretched to full size.
        let shown = references[scene].flatMap { frame.resized(like: $0) } ?? frame
        if let reference = references[scene], let difference = shown.difference(from: reference) {
            result.pixelsChangedPercent = difference.changedPercent
            result.pixelsChanged16Percent = difference.changed16Percent
            result.meanPixelDifference = difference.mean
        }
        if let folder = options.output?.deletingLastPathComponent(), result.lever != "base",
            let reference = references[scene], MachineState.model.hasPrefix("Mac")
        {
            let side = CGFloat(min(width, height)) / 8
            Frame.writeStrip(
                [reference, shown],
                crop: CGRect(
                    x: CGFloat(width) * 0.5 - side, y: CGFloat(height) * 0.5 - side / 2,
                    width: side * 2, height: side),
                scale: 2,
                to: folder.appendingPathComponent("\(scene.rawValue)-\(result.lever).png"))
        }
    }

    // MARK: Platform

    var targetSize: CGSize {
        guard stage != nil else { return options.size }
        if let view = Self.findMetalView(), view.drawableSize.width > 0 { return view.drawableSize }
        #if os(macOS)
            return options.window
        #else
            // The window, not the screen's native bounds: those stay portrait on a landscape iPad.
            let window = Self.windowScene?.windows.first?.bounds.size
            return window.flatMap { $0.height > 0 ? $0 : nil } ?? options.size
        #endif
    }

    static func isActive(_ hasWindow: Bool) -> Bool {
        guard hasWindow else { return true }
        #if os(macOS)
            return NSApp.windows.contains { $0.occlusionState.contains(.visible) }
        #else
            return UIApplication.shared.applicationState == .active
        #endif
    }

    #if os(macOS)
        static func findMetalView() -> MTKView? {
            NSApp.windows.lazy.compactMap { $0.contentView.flatMap(find) }.first
        }

        private static func find(_ view: NSView) -> MTKView? {
            if let metal = view as? MTKView { return metal }
            return view.subviews.lazy.compactMap(find).first
        }
    #else
        static var windowScene: UIWindowScene? {
            UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        }

        static func findMetalView() -> MTKView? {
            windowScene?.windows.lazy.compactMap(find).first
        }

        private static func find(_ view: UIView) -> MTKView? {
            if let metal = view as? MTKView { return metal }
            return view.subviews.lazy.compactMap(find).first
        }
    #endif
}
