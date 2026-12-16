// GPUSpeedCheck.swift
// A fixed GPU workload that has nothing to do with the library, run beside each baseline burst to
// say how fast the GPU is running at that moment (#334).
//
// The GPU's clock falls as a fanless machine heats and rises again as it cools, so the same frame
// takes 20 to 50% longer later in a run, or in a run that follows another, with no change to the
// code. The check is the same arithmetic every time, so its time changes only with the clock. A
// log with it can say that two runs are not like for like, and `summarize.py` can scale one to the
// other. Frame work mixes arithmetic, memory and fixed-function work, so the scaling is an
// estimate: it brings two runs closer, it does not make them equal.

import Foundation
@preconcurrency import Metal

final class GPUSpeedCheck {
    /// What the check is, written to the log; change it with any change to the kernel or its size.
    static let name = "fma-chain-v1-1M-threads-2048-rounds-before-and-after"

    private static let source = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void speed_check(
            device float *out [[buffer(0)]], constant uint &rounds [[buffer(1)]],
            uint id [[thread_position_in_grid]])
        {
            float a = float(id & 255u) * 0.01f + 0.5f;
            float b = 1.0f / (a + 1.0f);
            for (uint i = 0; i < rounds; i++) {
                a = fma(a, 0.999f, b);
                b = fma(b, 1.001f, -a * 0.0001f);
                a = a - floor(a * 0.5f) * 2.0f;
            }
            out[id] = a + b;
        }
        """

    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let output: MTLBuffer
    private let threads = 1 << 20
    private let rounds: UInt32 = 2048

    /// The check for a device, or `nil` when its kernel cannot be built.
    init?(device: MTLDevice) {
        guard let queue = device.makeCommandQueue(),
            let library = try? device.makeLibrary(source: Self.source, options: nil),
            let function = library.makeFunction(name: "speed_check"),
            let pipeline = try? device.makeComputePipelineState(function: function),
            let output = device.makeBuffer(
                length: (1 << 20) * MemoryLayout<Float>.stride, options: .storageModePrivate)
        else { return nil }
        self.queue = queue
        self.pipeline = pipeline
        self.output = output
    }

    /// The median GPU time of a few runs, in milliseconds, or `nil` when one did not complete.
    func measure(runs: Int = 3) -> Double? {
        var times: [Double] = []
        for _ in 0..<runs {
            guard let buffer = queue.makeCommandBuffer(),
                let encoder = buffer.makeComputeCommandEncoder()
            else { return nil }
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(output, offset: 0, index: 0)
            var count = rounds
            encoder.setBytes(&count, length: MemoryLayout<UInt32>.size, index: 1)
            encoder.dispatchThreads(
                MTLSize(width: threads, height: 1, depth: 1),
                threadsPerThreadgroup: MTLSize(width: 256, height: 1, depth: 1))
            encoder.endEncoding()
            buffer.commit()
            buffer.waitUntilCompleted()
            guard buffer.status == .completed, buffer.gpuEndTime > buffer.gpuStartTime
            else { return nil }
            times.append((buffer.gpuEndTime - buffer.gpuStartTime) * 1000)
        }
        return times.sorted()[times.count / 2]
    }
}
