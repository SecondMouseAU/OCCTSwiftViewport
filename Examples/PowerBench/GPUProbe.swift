// GPUProbe.swift
// Times every committed Metal command buffer in the process, so the viewport's own frames can be
// measured without any change to the library: `commit` is swizzled to add a completion handler.

import Foundation
@preconcurrency import Metal
import ObjectiveC

/// One completed command buffer's GPU interval, on the GPU's clock.
struct GPUSample: Sendable {
    var start: Double
    var end: Double
    var queue: ObjectIdentifier
    /// The command buffer ended with an error, so its times say nothing about a frame.
    var failed = false
}

/// Process-wide record of command-buffer GPU intervals.
final class GPUProbe: @unchecked Sendable {
    static let shared = GPUProbe()

    private let lock = NSLock()
    private var samples: [GPUSample] = []
    private var recording = false
    private var signalQueue: ObjectIdentifier?
    private var signal: DispatchSemaphore?

    private init() {}

    /// Swizzles `commit` on the concrete command-buffer class of `device`.
    ///
    /// Call once at launch.
    static func install(device: MTLDevice) {
        guard let queue = device.makeCommandQueue(), let buffer = queue.makeCommandBuffer(),
            let type = object_getClass(buffer)
        else { fatalError("PowerBench: no command buffer to probe") }
        let selector = NSSelectorFromString("commit")
        guard let method = class_getInstanceMethod(type, selector) else {
            fatalError("PowerBench: \(type) has no commit method")
        }
        typealias Commit = @convention(c) (AnyObject, Selector) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Commit.self)
        let replacement: @convention(block) (AnyObject) -> Void = { object in
            if let committed = object as? any MTLCommandBuffer {
                GPUProbe.shared.willCommit(committed)
            }
            original(object, selector)
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
        buffer.commit()
    }

    private func willCommit(_ buffer: any MTLCommandBuffer) {
        let queue = ObjectIdentifier(buffer.commandQueue as AnyObject)
        lock.lock()
        let wanted = recording || signalQueue == queue
        lock.unlock()
        guard wanted else { return }
        buffer.addCompletedHandler { [weak self] done in
            self?.completed(
                GPUSample(
                    start: done.gpuStartTime, end: done.gpuEndTime, queue: queue,
                    failed: done.status == .error))
        }
    }

    private func completed(_ sample: GPUSample) {
        lock.lock()
        if recording { samples.append(sample) }
        let semaphore = signalQueue == sample.queue ? signal : nil
        lock.unlock()
        semaphore?.signal()
    }

    /// Starts a new recording window.
    func start() {
        lock.lock()
        samples.removeAll(keepingCapacity: true)
        recording = true
        lock.unlock()
    }

    /// Ends the window and returns what completed in it.
    func stop() -> [GPUSample] {
        lock.lock()
        recording = false
        let result = samples
        samples.removeAll(keepingCapacity: true)
        lock.unlock()
        return result
    }

    /// Signals `semaphore` for every command buffer of `queue` that completes, or stops with `nil`.
    func signalCompletions(of queue: (any MTLCommandQueue)?, on semaphore: DispatchSemaphore?) {
        lock.lock()
        signalQueue = queue.map { ObjectIdentifier($0 as AnyObject) }
        signal = semaphore
        lock.unlock()
    }
}

/// Summary of a window's command-buffer intervals.
struct GPUStats {
    var count = 0
    var medianMs = 0.0
    var p10Ms = 0.0
    var p90Ms = 0.0
    /// Total time at least one of the buffers was running, in milliseconds.
    var busyMs = 0.0
    /// Mean spacing between completions, in milliseconds: the frame cost when frames are queued
    /// back to back.
    var intervalMs = 0.0
    /// Buffers that ended with an error, left out of every other figure.
    var failed = 0

    init(_ samples: [GPUSample]) {
        failed = samples.filter(\.failed).count
        let valid = samples.filter { !$0.failed && $0.start > 0 && $0.end >= $0.start }
        count = valid.count
        guard count > 0 else { return }
        let durations = valid.map { ($0.end - $0.start) * 1000 }.sorted()
        medianMs = Self.percentile(durations, 0.5)
        p10Ms = Self.percentile(durations, 0.1)
        p90Ms = Self.percentile(durations, 0.9)
        var covered = 0.0
        var edge = -Double.infinity
        for sample in valid.sorted(by: { $0.start < $1.start }) {
            covered += max(0, sample.end - max(sample.start, edge))
            edge = max(edge, sample.end)
        }
        busyMs = covered * 1000
        let ends = valid.map(\.end).sorted()
        if ends.count > 1 {
            intervalMs = (ends[ends.count - 1] - ends[0]) / Double(ends.count - 1) * 1000
        }
    }

    private static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))]
    }
}
