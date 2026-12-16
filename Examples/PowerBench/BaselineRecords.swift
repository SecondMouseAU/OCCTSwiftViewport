// BaselineRecords.swift
// The values the `baseline` plan (#334) passes around and logs: one line of the log, a rig (one
// scene built once, with its renderer and targets), the result of a burst, and two small helpers.
// The plan itself is in `BaselineRunner.swift`, the one-off costs in `BaselineOneOffs.swift`.

import Foundation
@preconcurrency import Metal
import MetalKit
import SwiftUI

@testable import OCCTSwiftViewport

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
    var load: Double?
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
    let memoryBefore: Int

    init(
        scene: BenchScene, controller: ViewportController, renderer: ViewportRenderer,
        targets: HeadlessRenderTargets, view: MTKView?, size: CGSize, camera: CameraState,
        memoryBefore: Int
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

    /// Frames in one full turn of `orbit(frame:)`.
    static let orbitFrames = 60

    /// The camera turned round the scene's vertical axis: one full turn in `orbitFrames` frames.
    ///
    /// A burst of exactly that many frames sees the same views whatever the speed of the machine.
    /// (A burst of a set number of seconds does not: a slow GPU gets through fewer frames, and so
    /// through fewer of the views, and the cost of a frame depends on the view.)
    func orbit(frame: Int) {
        var state = camera
        let angle = 2 * Float.pi * Float(frame % Self.orbitFrames) / Float(Self.orbitFrames)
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

func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
}

final class BodyHolder: @unchecked Sendable {
    var bodies: [ViewportBody]
    init(_ bodies: [ViewportBody]) { self.bodies = bodies }
    var binding: Binding<[ViewportBody]> {
        Binding(get: { self.bodies }, set: { self.bodies = $0 })
    }
}
