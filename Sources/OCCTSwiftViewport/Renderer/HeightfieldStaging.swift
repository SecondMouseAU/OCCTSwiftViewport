// HeightfieldStaging.swift
// OCCTSwiftViewport
//
// The shared-storage buffers one heightfield's uploads are staged in (#340).

import Foundation
@preconcurrency import Metal

/// The staging buffers of one `HeightfieldGPU`.
///
/// A request of at most `pooledByteLimit` bytes comes from a pool, as an edit recurs. A larger one
/// gets a buffer that is freed when its command buffer completes, unless one of the
/// `largeRunUpdates` updates before it staged a large request too: then it is kept for the next.
/// See "Staging memory" in `docs/reference/Heightfield.md`.
///
/// `@unchecked Sendable`: a command buffer's completion handler returns buffers from another
/// thread, so every stored property is read and written under `lock`.
final class HeightfieldStaging: @unchecked Sendable {

    /// The largest request the pool serves, and so the largest buffer it keeps.
    static let pooledByteLimit = 1 << 20

    /// How many updates back a large request still counts as part of a run of them.
    ///
    /// More than one, as an off-screen host's `renderPickMap` is an update between two `render`s.
    static let largeRunUpdates = 3

    private let device: MTLDevice
    private let pool: FrameBufferPool
    private let lock = NSLock()
    /// Large buffers kept during a run of large requests.
    private var kept: [MTLBuffer] = []
    private var update = 0
    /// The last update that staged a large request; `nil` before the first and after `endRun`.
    private var lastLargeUpdate: Int?
    /// Whether `lastLargeUpdate` came within `largeRunUpdates` of a large request before it.
    private var keepsLargeBuffers = false
    private var allocatedLargeCount = 0

    init(device: MTLDevice) {
        self.device = device
        pool = FrameBufferPool(device: device, maxRetainedBytes: 2 * Self.pooledByteLimit)
    }

    /// Bytes of staging buffers held with no command buffer reading them.
    var retainedBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return pool.retainedBytes + kept.reduce(0) { $0 + $1.length }
    }

    /// How many large buffers have been allocated since creation.
    var largeAllocations: Int {
        lock.lock()
        defer { lock.unlock() }
        return allocatedLargeCount
    }

    /// Marks the start of one `encodeUpdates`; call it whether or not anything is staged.
    func beginUpdate() {
        lock.lock()
        defer { lock.unlock() }
        update += 1
        if !isInRun { dropKept() }
    }

    /// Frees the kept buffers now; for a field that is no longer drawn, which gets no updates.
    func endRun() {
        lock.lock()
        defer { lock.unlock() }
        lastLargeUpdate = nil
        dropKept()
    }

    /// Whether a large request came within the last `largeRunUpdates` updates.
    ///
    /// Read it under `lock`.
    private var isInRun: Bool {
        lastLargeUpdate.map { $0 >= update - Self.largeRunUpdates } ?? false
    }

    private func dropKept() {
        keepsLargeBuffers = false
        kept.removeAll()
    }

    /// A buffer of at least `byteCount` bytes that no command buffer is reading.
    func acquire(byteCount: Int) -> MTLBuffer? {
        guard byteCount > Self.pooledByteLimit else { return pool.acquire(byteCount: byteCount) }
        lock.lock()
        defer { lock.unlock() }
        if lastLargeUpdate != update {
            keepsLargeBuffers = isInRun
            lastLargeUpdate = update
        }
        if let index = kept.firstIndex(where: { $0.length >= byteCount }) {
            return kept.remove(at: index)
        }
        allocatedLargeCount += 1
        return device.makeBuffer(length: byteCount, options: .storageModeShared)
    }

    /// Gives `buffer` back once `commandBuffer`, the only reader of it, has completed.
    func release(_ buffer: MTLBuffer, after commandBuffer: MTLCommandBuffer) {
        guard buffer.length > Self.pooledByteLimit else {
            pool.release(buffer, after: commandBuffer)
            return
        }
        commandBuffer.addCompletedHandler { [self] _ in
            lock.lock()
            defer { lock.unlock() }
            // Otherwise the last reference goes with this handler, which frees the buffer.
            if keepsLargeBuffers, isInRun {
                // Only the newest: a second one exists when two frames were in flight.
                kept = [buffer]
            }
        }
    }
}
