// LiveQualityScene.swift
// OCCTSwiftViewport Tests
//
// Shared by the live quality and Low Power Mode tests (issue #290): a scene in which every lever
// shows, an injected power state, so that no test depends on the power or thermal state of the
// machine it runs on, and a controller with its renderer.

import Foundation
import Metal
import SwiftUI
import Testing
import simd

@testable import OCCTSwiftViewport

/// A power state a test sets, with a notification center of its own.
final class FakePowerState: @unchecked Sendable {
    private let lock = NSLock()
    private var lowPower: Bool
    private var thermal = ProcessInfo.ThermalState.nominal
    let center = NotificationCenter()

    init(lowPower: Bool = false) {
        self.lowPower = lowPower
    }

    var source: SystemPowerState {
        SystemPowerState(
            isLowPowerModeEnabled: { [self] in lock.withLock { lowPower } },
            thermalState: { [self] in lock.withLock { thermal } },
            notificationCenter: { [self] in center })
    }

    /// Changes the thermal state and posts nothing.
    func setThermalState(_ state: ProcessInfo.ThermalState) {
        lock.withLock { thermal = state }
    }

    /// Changes the state and posts the notification off the main thread, as the system does, then
    /// waits for what the post put on the main queue.
    @MainActor
    func setLowPower(_ on: Bool) async {
        lock.withLock { lowPower = on }
        await Task.detached { [center] in
            center.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        }.value
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

enum LiveQualityScene {
    static let width = 192
    static let height = 144
    static let budget = 1.0 / 60

    /// A coarse sphere and cylinder, so tessellation changes their outlines, over a slab that
    /// catches their shadows.
    static let bodies: [ViewportBody] = {
        var sphere = ViewportBody.sphere(
            id: "sphere", radius: 0.7, segments: 10, rings: 6,
            color: SIMD4<Float>(0.25, 0.55, 0.9, 1))
        sphere.transform = ViewportRenderBattery.translation(-0.8, 0.1, 0)
        var cylinder = ViewportBody.cylinder(
            id: "cylinder", radius: 0.5, height: 1.2, segments: 8,
            color: SIMD4<Float>(0.85, 0.45, 0.2, 1))
        cylinder.transform = ViewportRenderBattery.translation(0.8, 0, 0)
        var ground = ViewportBody.box(
            id: "ground", width: 5, height: 0.2, depth: 5,
            color: SIMD4<Float>(0.75, 0.75, 0.78, 1))
        ground.transform = ViewportRenderBattery.translation(0, -0.9, 0)
        return [sphere, cylinder, ground]
    }()

    /// A scene configuration with shadows, SSAO, silhouettes and picking on, and no grid or axes.
    static func configuration(_ quality: RenderingQuality = .standard) -> ViewportConfiguration {
        var lighting = LightingConfiguration.threePoint
        lighting.shadowsEnabled = true
        lighting.shadowIntensity = 0.6
        lighting.enableSSAO = true
        var camera = CameraState()
        camera.rotation = simd_quatf(angle: -0.5, axis: SIMD3<Float>(1, 0, 0))
        camera.distance = 6
        return ViewportConfiguration(
            initialCameraState: camera,
            lightingConfiguration: lighting,
            showAxes: false,
            showGrid: false,
            pickingConfiguration: PickingConfiguration(isEnabled: true),
            renderingQuality: quality)
    }

    /// Whether this machine can run mesh shaders, which `.maximum` needs.
    static var hasMeshShaders: Bool {
        MTLCreateSystemDefaultDevice()?.supportsFamily(.apple9) == true
    }

    /// A controller on an injected power state, with its renderer.
    @MainActor
    struct Rig {
        let power: FakePowerState
        let controller: ViewportController
        let renderer: ViewportRenderer

        init?(_ configuration: ViewportConfiguration, lowPower: Bool = false) {
            let power = FakePowerState(lowPower: lowPower)
            let controller = ViewportController(
                configuration: configuration, powerState: power.source)
            guard
                let renderer = ViewportRenderer(
                    controller: controller, bodies: .constant(LiveQualityScene.bodies))
            else { return nil }
            self.power = power
            self.controller = controller
            self.renderer = renderer
        }

        private func frame(frames: Int, budget: Double?) -> [UInt8]? {
            renderer.renderHeadlessBGRA(
                width: width, height: height,
                backgroundColor: controller.backgroundColor, frameCount: frames,
                frameBudget: budget)
        }

        /// Frames encoded as the live view encodes them; the last one's pixels.
        func live(frames: Int = 1) -> [UInt8]? {
            frame(frames: frames, budget: LiveQualityScene.budget)
        }

        /// Off-screen frames on the same renderer.
        func offscreenFrame(frames: Int = 1) -> [UInt8]? {
            frame(frames: frames, budget: nil)
        }

        /// What the last frame's pick texture holds under every pixel.
        func picks() async -> [String] {
            await withCheckedContinuation { continuation in
                renderer.performRegionPick(
                    rect: CGRect(x: 0, y: 0, width: width, height: height),
                    around: SIMD2(width / 2, height / 2)
                ) { hits in
                    continuation.resume(
                        returning: hits.map {
                            "\($0.result.bodyID) \($0.result.pickValue) \($0.pixel)"
                        })
                }
            }
        }

        /// The factor of the first edge of every patch of the first body, as last computed.
        func tessellationFactors() -> [Float] {
            let batch = renderer.tessellationFactorBatch(for: LiveQualityScene.bodies).batch
            guard let tessellation = batch.first?.0 else { return [] }
            let halves = tessellation.tessFactorBuffer.contents().bindMemory(
                to: Float16.self, capacity: tessellation.patchCount * 4)
            return (0..<tessellation.patchCount).map { Float(halves[$0 * 4]) }
        }

        /// What an `OffscreenRenderer` draws for this controller.
        func rendered(by offscreen: OffscreenRenderer) -> [UInt8]? {
            var options = OffscreenRenderOptions(
                matching: controller, width: width, height: height)
            options.appearance = .light
            return offscreen.render(bodies: LiveQualityScene.bodies, options: options)
                .map(GridAxisRenderingTests.readBGRA)
        }
    }

    static func differingPixels(_ a: [UInt8], _ b: [UInt8]) -> Int {
        ViewportRenderBattery.compare(a, b).differingPixels
    }
}
