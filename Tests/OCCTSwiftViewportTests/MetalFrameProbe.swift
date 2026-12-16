// MetalFrameProbe.swift
// OCCTSwiftViewport Tests
//
// What one frame asks of the GPU, read from outside the library (#334): how many render passes it
// encodes and what they are, how many draws each makes, and, where the GPU can say, how long each
// pass takes. The library has no hook for any of this. The probe swizzles the command buffer's
// encoder factories (and, when asked, the encoder's draw calls) on the concrete Metal classes, and
// looks only at command buffers made by the one queue it is told about, so a test that runs beside
// others, or an app with other queues, is not counted. (A draw hook runs for every encoder of the
// class, so an encoder is credited with its draws only between its creation by the queue and its
// `endEncoding`: a finished encoder's address can be handed to another queue's encoder, and must
// not be credited.)
//
// This file is compiled twice: by the test target, for the machine-independent checks in
// `FrameCostTests`, and by `Examples/PowerBench`, for the per-pass times of the baseline. It
// imports nothing but Metal and Foundation so that both can take it as it is.
//
// Costs, so a caller can decide what to leave on while timing the CPU: with no session running the
// swizzled factories only forward the call. Draw counting adds a lock per draw call, so it is a
// separate switch, and the PowerBench baseline uses it for one census frame and never while it times
// the CPU.

import Foundation
@preconcurrency import Metal
import ObjectiveC

/// What one frame encoded.
struct FrameCensus: Sendable, Equatable {
    struct Pass: Sendable, Equatable {
        var name: String
        var width: Int
        var height: Int
        var sampleCount: Int
        var draws: Int
    }

    var passes: [Pass] = []
    var computeEncoders = 0
    var blitEncoders = 0

    var names: [String] { passes.map(\.name) }
    var draws: Int { passes.reduce(0) { $0 + $1.draws } }
}

/// One render pass of one frame, on the GPU's clock, in milliseconds.
struct PassTiming: Sendable, Codable, Equatable {
    var name: String
    /// The length of the vertex stage, first sample to last, and of the fragment stage.
    ///
    /// A render pass on these GPUs runs its vertex stage ahead of its fragment stage, by as much as a whole
    /// frame when frames queue up, and the vertex stage of one pass runs while the fragment stage
    /// of the one before does. So these two lengths overlap each other and the neighbouring
    /// passes, and are not shares of a frame: nothing here is to be added up but `exclusiveMs`.
    var vertexMs: Double
    var fragmentMs: Double
    /// Where the pass starts, from the later of its first sample and the end of every pass encoded
    /// before it, and where it ends, on the GPU's clock.
    var startMs: Double
    var endMs: Double
    /// The part of the pass that no pass encoded before it covers, `endMs - startMs`.
    ///
    /// Over a run of frames these add up to the time at least one pass was running, so they, and only they, are
    /// summed into a frame. A pass that waits for its vertex stage owns that wait.
    var exclusiveMs: Double
}

final class MetalFrameProbe: @unchecked Sendable {
    static let shared = MetalFrameProbe()

    /// A render pass as seen when its encoder is made.
    private struct Record {
        var name: String
        var width: Int
        var height: Int
        var sampleCount: Int
        var draws = 0
        /// First of the four samples this pass owns in the sample buffer, when it has them.
        var sampleBase: Int?
    }

    private struct FrameRecord {
        var passes: [Record] = []
        var computeEncoders = 0
        var blitEncoders = 0
    }

    private final class Session {
        let queue: ObjectIdentifier
        var frames: [FrameRecord] = []
        var encoderPass: [ObjectIdentifier: (frame: Int, pass: Int)] = [:]
        var finalColor: ObjectIdentifier?
        var sawMain = false
        var sampleBuffer: MTLCounterSampleBuffer?
        var samplesUsed = 0
        var sampleCapacity = 0
        /// A frame's encoders before the first `markFrame` land here and are dropped.
        var preamble = FrameRecord()

        init(queue: ObjectIdentifier) { self.queue = queue }
    }

    private let lock = NSLock()
    private var session: Session?
    private var restore: [() -> Void] = []

    private init() {}

    // MARK: Installing

    /// Swizzles the encoder factories of a device's command buffers, and with draw counting the
    /// draw calls of its render encoders.
    ///
    /// Returns `false` when the Metal classes do not have the methods; nothing is changed then.
    ///
    /// Calling it again replaces the previous installation.
    @discardableResult
    func install(device: MTLDevice, countDraws: Bool = false) -> Bool {
        uninstall()
        guard let queue = device.makeCommandQueue(), let buffer = queue.makeCommandBuffer(),
            let bufferClass = object_getClass(buffer)
        else { return false }
        // A throwaway encoder to learn the encoder's class, drawn into a texture of one pixel.
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .private
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = device.makeTexture(descriptor: descriptor)
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .dontCare
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass),
            let encoderClass = object_getClass(encoder)
        else { return false }
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()

        guard swizzleRenderFactory(on: bufferClass) else { return false }
        swizzleCountingFactory(on: bufferClass, selector: "computeCommandEncoder") {
            $0.computeEncoders += 1
        }
        swizzleCountingFactory(on: bufferClass, selector: "blitCommandEncoder") {
            $0.blitEncoders += 1
        }
        if countDraws {
            swizzleDraws(on: encoderClass)
            swizzleEndEncoding(on: encoderClass)
        }
        return true
    }

    /// Puts back every method `install` replaced.
    func uninstall() {
        lock.lock()
        let undo = restore
        restore = []
        lock.unlock()
        for step in undo { step() }
    }

    private func replace(block: Any, original: IMP, method: Method) {
        let replacement = imp_implementationWithBlock(block)
        method_setImplementation(method, replacement)
        lock.lock()
        restore.append {
            method_setImplementation(method, original)
            imp_removeBlock(replacement)
        }
        lock.unlock()
    }

    private func swizzleRenderFactory(on cls: AnyClass) -> Bool {
        let selector = NSSelectorFromString("renderCommandEncoderWithDescriptor:")
        guard let method = class_getInstanceMethod(cls, selector) else { return false }
        typealias Factory =
            @convention(c) (AnyObject, Selector, MTLRenderPassDescriptor) -> AnyObject?
        let original = method_getImplementation(method)
        let call = unsafeBitCast(original, to: Factory.self)
        let block: @convention(block) (AnyObject, MTLRenderPassDescriptor) -> AnyObject? = {
            buffer, descriptor in
            guard let queue = (buffer as? any MTLCommandBuffer)?.commandQueue,
                let plan = MetalFrameProbe.shared.plan(
                    queue: ObjectIdentifier(queue as AnyObject), descriptor: descriptor)
            else { return call(buffer, selector, descriptor) }
            var used = descriptor
            if let base = plan.sampleBase, let sampleBuffer = plan.sampleBuffer,
                let copy = descriptor.copy() as? MTLRenderPassDescriptor,
                let attachment = copy.sampleBufferAttachments[0]
            {
                attachment.sampleBuffer = sampleBuffer
                attachment.startOfVertexSampleIndex = base
                attachment.endOfVertexSampleIndex = base + 1
                attachment.startOfFragmentSampleIndex = base + 2
                attachment.endOfFragmentSampleIndex = base + 3
                used = copy
            }
            let encoder = call(buffer, selector, used)
            if let encoder { MetalFrameProbe.shared.made(encoder, plan: plan) }
            return encoder
        }
        replace(block: block, original: original, method: method)
        return true
    }

    private func swizzleCountingFactory(
        on cls: AnyClass, selector name: String,
        count: @escaping @Sendable (inout FrameRecord) -> Void
    ) {
        let selector = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(cls, selector) else { return }
        typealias Factory = @convention(c) (AnyObject, Selector) -> AnyObject?
        let original = method_getImplementation(method)
        let call = unsafeBitCast(original, to: Factory.self)
        let block: @convention(block) (AnyObject) -> AnyObject? = { buffer in
            if let queue = (buffer as? any MTLCommandBuffer)?.commandQueue {
                MetalFrameProbe.shared.note(queue: ObjectIdentifier(queue as AnyObject), count)
            }
            return call(buffer, selector)
        }
        replace(block: block, original: original, method: method)
    }

    // MARK: Draw calls

    /// Forgets an encoder when it ends, so that an address Metal reuses for another queue's encoder
    /// is not credited to the pass this one drew.
    private func swizzleEndEncoding(on cls: AnyClass) {
        let selector = NSSelectorFromString("endEncoding")
        guard let method = class_getInstanceMethod(cls, selector) else { return }
        typealias End = @convention(c) (AnyObject, Selector) -> Void
        let original = method_getImplementation(method)
        let call = unsafeBitCast(original, to: End.self)
        let block: @convention(block) (AnyObject) -> Void = { encoder in
            MetalFrameProbe.shared.ended(encoder)
            call(encoder, selector)
        }
        replace(block: block, original: original, method: method)
    }

    private func swizzleDraws(on cls: AnyClass) {
        func swizzle<T>(_ name: String, _ type: T.Type, make: (T, Selector) -> Any) {
            let selector = NSSelectorFromString(name)
            guard let method = class_getInstanceMethod(cls, selector) else { return }
            let original = method_getImplementation(method)
            replace(
                block: make(unsafeBitCast(original, to: type), selector), original: original,
                method: method)
        }
        typealias Plain = @convention(c) (AnyObject, Selector, UInt, Int, Int) -> Void
        swizzle("drawPrimitives:vertexStart:vertexCount:", Plain.self) { call, selector in
            let block: @convention(block) (AnyObject, UInt, Int, Int) -> Void = {
                encoder, type, start, count in
                MetalFrameProbe.shared.drew(encoder)
                call(encoder, selector, type, start, count)
            }
            return block
        }
        typealias PlainInstanced = @convention(c) (AnyObject, Selector, UInt, Int, Int, Int) -> Void
        swizzle("drawPrimitives:vertexStart:vertexCount:instanceCount:", PlainInstanced.self) {
            call, selector in
            let block: @convention(block) (AnyObject, UInt, Int, Int, Int) -> Void = {
                encoder, type, start, count, instances in
                MetalFrameProbe.shared.drew(encoder)
                call(encoder, selector, type, start, count, instances)
            }
            return block
        }
        typealias Indexed =
            @convention(c) (AnyObject, Selector, UInt, Int, UInt, AnyObject, Int) -> Void
        swizzle(
            "drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:",
            Indexed.self
        ) { call, selector in
            let block: @convention(block) (AnyObject, UInt, Int, UInt, AnyObject, Int) -> Void = {
                encoder, type, count, indexType, buffer, offset in
                MetalFrameProbe.shared.drew(encoder)
                call(encoder, selector, type, count, indexType, buffer, offset)
            }
            return block
        }
        typealias IndexedInstanced =
            @convention(c) (AnyObject, Selector, UInt, Int, UInt, AnyObject, Int, Int) -> Void
        swizzle(
            "drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:",
            IndexedInstanced.self
        ) { call, selector in
            let block:
                @convention(block) (AnyObject, UInt, Int, UInt, AnyObject, Int, Int) -> Void = {
                    encoder, type, count, indexType, buffer, offset, instances in
                    MetalFrameProbe.shared.drew(encoder)
                    call(encoder, selector, type, count, indexType, buffer, offset, instances)
                }
            return block
        }
        typealias Patches =
            @convention(c) (AnyObject, Selector, Int, Int, Int, AnyObject?, Int, Int, Int) -> Void
        swizzle(
            "drawPatches:patchStart:patchCount:patchIndexBuffer:patchIndexBufferOffset:"
                + "instanceCount:baseInstance:", Patches.self
        ) { call, selector in
            let block:
                @convention(block) (AnyObject, Int, Int, Int, AnyObject?, Int, Int, Int) -> Void =
                    { encoder, points, start, count, buffer, offset, instances, base in
                        MetalFrameProbe.shared.drew(encoder)
                        call(
                            encoder, selector, points, start, count, buffer, offset, instances, base
                        )
                    }
            return block
        }
        typealias Mesh = @convention(c) (AnyObject, Selector, MTLSize, MTLSize, MTLSize) -> Void
        swizzle(
            "drawMeshThreadgroups:threadsPerObjectThreadgroup:threadsPerMeshThreadgroup:",
            Mesh.self
        ) { call, selector in
            let block: @convention(block) (AnyObject, MTLSize, MTLSize, MTLSize) -> Void = {
                encoder, groups, object, mesh in
                MetalFrameProbe.shared.drew(encoder)
                call(encoder, selector, groups, object, mesh)
            }
            return block
        }
    }

    // MARK: Recording

    /// Starts recording what `queue` encodes, replacing any session.
    ///
    /// With `timing` the passes get timestamp samples at the boundaries of their vertex and
    /// fragment stages; `capacity` is the most passes that can be timed. Returns `false`, and
    /// records without times, when the device cannot sample counters at a stage boundary.
    @discardableResult
    func begin(queue: MTLCommandQueue, timing: Bool = false, capacity: Int = 512) -> Bool {
        let session = Session(queue: ObjectIdentifier(queue as AnyObject))
        var timed = false
        let device = queue.device
        if timing, Self.supportsPassTiming(device),
            let set = device.counterSets?.first(where: {
                $0.name == MTLCommonCounterSet.timestamp.rawValue
            })
        {
            let descriptor = MTLCounterSampleBufferDescriptor()
            descriptor.counterSet = set
            descriptor.storageMode = .shared
            descriptor.sampleCount = capacity * 4
            session.sampleBuffer = try? device.makeCounterSampleBuffer(descriptor: descriptor)
            session.sampleCapacity = capacity * 4
            timed = session.sampleBuffer != nil
        }
        lock.lock()
        self.session = session
        lock.unlock()
        return !timing || timed
    }

    /// Whether `device` can sample the GPU's clock at the stage boundaries of a render pass.
    static func supportsPassTiming(_ device: MTLDevice) -> Bool {
        device.supportsCounterSampling(.atStageBoundary)
            && device.counterSets?.contains { $0.name == MTLCommonCounterSet.timestamp.rawValue }
                == true
    }

    /// Marks where the next frame begins. `finalColor` is the texture its composite lands in.
    func markFrame(finalColor: MTLTexture?) {
        lock.lock()
        if let session {
            session.frames.append(FrameRecord())
            session.finalColor = finalColor.map { ObjectIdentifier($0 as AnyObject) }
            session.sawMain = false
        }
        lock.unlock()
    }

    /// Stops recording and returns what each marked frame encoded.
    func end() -> [FrameCensus] {
        lock.lock()
        let session = self.session
        self.session = nil
        lock.unlock()
        return (session?.frames ?? []).map { frame in
            FrameCensus(
                passes: frame.passes.map {
                    FrameCensus.Pass(
                        name: $0.name, width: $0.width, height: $0.height,
                        sampleCount: $0.sampleCount, draws: $0.draws)
                },
                computeEncoders: frame.computeEncoders, blitEncoders: frame.blitEncoders)
        }
    }

    /// The pass times of each marked frame, read from the sample buffer after the GPU has finished
    /// them, and then `end()`'s census as well. The unit of the GPU's timestamps is taken to be
    /// nanoseconds, as it is on Apple silicon Macs; the caller checks the result against the
    /// command buffers' own times.
    func endTimed() -> (census: [FrameCensus], timings: [[PassTiming]]) {
        lock.lock()
        let session = self.session
        lock.unlock()
        var timings: [[PassTiming]] = []
        if let session, let buffer = session.sampleBuffer, session.samplesUsed > 0,
            let data = try? buffer.resolveCounterRange(0..<session.samplesUsed)
        {
            let stamps = data.withUnsafeBytes {
                Array($0.bindMemory(to: MTLCounterResultTimestamp.self)).map(\.timestamp)
            }
            // One sweep across the frames, in the order they were encoded, so that a pass that
            // ran its vertex stage while the frame before was still in its fragment stage is
            // charged only from where that frame ended.
            var edge = -Double.infinity
            for frame in session.frames {
                timings.append(Self.timings(of: frame.passes, stamps: stamps, edge: &edge))
            }
        }
        return (end(), timings)
    }

    private static func timings(
        of passes: [Record], stamps: [UInt64], edge: inout Double
    ) -> [PassTiming] {
        func value(_ index: Int) -> Double? {
            guard index < stamps.count, stamps[index] != 0, stamps[index] != UInt64.max
            else { return nil }
            return Double(stamps[index]) / 1e6
        }
        var result: [PassTiming] = []
        for pass in passes {
            guard let base = pass.sampleBase else { continue }
            let samples = (0..<4).map { value(base + $0) }
            let present = samples.compactMap { $0 }
            guard let first = present.min(), let last = present.max() else { continue }
            func length(_ from: Int, _ to: Int) -> Double {
                guard let a = samples[from], let b = samples[to], b > a else { return 0 }
                return b - a
            }
            let start = max(first, edge)
            let end = max(last, start)
            result.append(
                PassTiming(
                    name: pass.name, vertexMs: length(0, 1), fragmentMs: length(2, 3),
                    startMs: start, endMs: end, exclusiveMs: end - start))
            edge = max(edge, last)
        }
        return result
    }

    // MARK: Called from the swizzled methods

    private struct Plan {
        var frame: Int
        var pass: Int
        var sampleBase: Int?
        var sampleBuffer: MTLCounterSampleBuffer?
    }

    private func plan(queue: ObjectIdentifier, descriptor: MTLRenderPassDescriptor) -> Plan? {
        lock.lock()
        defer { lock.unlock() }
        guard let session, session.queue == queue else { return nil }
        let color = descriptor.colorAttachments[0].texture
        let depth = descriptor.depthAttachment.texture
        let name = Self.name(
            color: color, depth: depth, finalColor: session.finalColor, sawMain: session.sawMain)
        if name == "main" { session.sawMain = true }
        let size = color ?? depth
        var record = Record(
            name: name, width: size?.width ?? 0, height: size?.height ?? 0,
            sampleCount: size?.sampleCount ?? 0)
        if session.frames.isEmpty {
            session.preamble.passes.append(record)
            return Plan(frame: -1, pass: session.preamble.passes.count - 1)
        }
        if session.sampleBuffer != nil, session.samplesUsed + 4 <= session.sampleCapacity {
            record.sampleBase = session.samplesUsed
            session.samplesUsed += 4
        }
        let frame = session.frames.count - 1
        session.frames[frame].passes.append(record)
        return Plan(
            frame: frame, pass: session.frames[frame].passes.count - 1,
            sampleBase: record.sampleBase, sampleBuffer: session.sampleBuffer)
    }

    private func made(_ encoder: AnyObject, plan: Plan) {
        guard plan.frame >= 0 else { return }
        lock.lock()
        session?.encoderPass[ObjectIdentifier(encoder)] = (plan.frame, plan.pass)
        lock.unlock()
    }

    private func ended(_ encoder: AnyObject) {
        lock.lock()
        session?.encoderPass[ObjectIdentifier(encoder)] = nil
        lock.unlock()
    }

    /// Encoders the session has seen made and not yet ended (zero once a frame is fully encoded).
    var trackedEncoderCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return session?.encoderPass.count ?? 0
    }

    private func drew(_ encoder: AnyObject) {
        lock.lock()
        if let session, let at = session.encoderPass[ObjectIdentifier(encoder)], at.frame >= 0,
            at.frame < session.frames.count, at.pass < session.frames[at.frame].passes.count
        {
            session.frames[at.frame].passes[at.pass].draws += 1
        }
        lock.unlock()
    }

    private func note(queue: ObjectIdentifier, _ count: (inout FrameRecord) -> Void) {
        lock.lock()
        if let session, session.queue == queue {
            if session.frames.isEmpty {
                count(&session.preamble)
            } else {
                count(&session.frames[session.frames.count - 1])
            }
        }
        lock.unlock()
    }

    /// Names a render pass from what it draws into.
    ///
    /// The library does not label its encoders. Its passes differ in what they attach: the shadow
    /// map and the depth prepass only a depth texture (the shadow map first, before the main pass);
    /// the main pass a colour and a depth texture; the occlusion and blur passes colour textures
    /// the library does label; the composite the frame's final colour texture.
    private static func name(
        color: MTLTexture?, depth: MTLTexture?, finalColor: ObjectIdentifier?, sawMain: Bool
    ) -> String {
        if let label = color?.label {
            switch label {
            case "ssao_occlusion": return "ssao"
            case "ssao_occlusion_blurred": return "ssao blur"
            case "selection_mask": return "selection mask"
            default: break
            }
        }
        guard let color else {
            guard depth != nil else { return "other" }
            return sawMain ? "depth prepass" : "shadow map"
        }
        if depth != nil { return color.pixelFormat == .rg32Uint ? "pick" : "main" }
        if finalColor == ObjectIdentifier(color as AnyObject) { return "composite" }
        return "taa resolve"
    }
}
