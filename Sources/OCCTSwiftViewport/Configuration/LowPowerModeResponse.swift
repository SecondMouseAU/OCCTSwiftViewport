// LowPowerModeResponse.swift
// OCCTSwiftViewport
//
// What a live viewport gives up while the device is in Low Power Mode (#290), and where the
// controller reads that state from.

import Foundation

/// What a live viewport gives up while the device is in Low Power Mode.
///
/// Every lever is a **cap** on what is drawn, applied on top of the host's own settings and never
/// written into them: while Low Power Mode is on, a live frame takes the lower of the host's value
/// and the response's, and once it is off the host's values are drawn again. A `nil` lever, or an
/// effect not listed, leaves the host's setting alone, so `LowPowerModeResponse()` changes nothing.
///
/// A viewport has `LowPowerModeResponse.default` unless told otherwise. Set
/// `ViewportConfiguration.lowPowerModeResponse`, or `ViewportController.lowPowerModeResponse` at
/// any time, to your own value, or to `nil` to opt out. (The load-adaptive uniform tessellation
/// factor still halves its ceiling in Low Power Mode, as it did before there was a response.)
///
/// Only the live view responds. Off-screen renders (`OffscreenRenderer`, and
/// `OffscreenRenderOptions(matching:width:height:)`) draw what the host asked for in any power
/// state.
///
/// ```swift
/// controller.lowPowerModeResponse = nil  // opt out
///
/// var response = LowPowerModeResponse.default
/// response.maximumFramesPerSecond = 60
/// response.disabledEffects.insert(.silhouettes)
/// controller.lowPowerModeResponse = response
/// ```
public struct LowPowerModeResponse: Sendable, Equatable {

    /// A per-frame effect a response can switch off.
    public enum Effect: Sendable, Hashable, CaseIterable {
        /// Shadow mapping (`LightingConfiguration.shadowsEnabled`).
        case shadows
        /// Screen-space ambient occlusion (`LightingConfiguration.enableSSAO`).
        case ambientOcclusion
        /// Screen-space edge silhouettes (`ViewportController.enableSilhouettes`).
        case silhouettes
        /// Temporal anti-aliasing and the progressive accumulation built on it
        /// (`ViewportController.enableTAA`).
        case temporalAntiAliasing
        /// Depth of field (`ViewportController.enableDepthOfField`).
        ///
        /// Depth of field is drawn by the composite pass that SSAO and silhouettes run, so
        /// switching both of those off removes it too.
        case depthOfField
    }

    /// The highest frame rate the view and the camera's animation timer ask for, or `nil` to keep
    /// `ViewportConfiguration.preferredFramesPerSecond`.
    ///
    /// Values below 1 are treated as 1.
    public var maximumFramesPerSecond: Int?

    /// The highest rendering quality drawn, or `nil` to keep the host's.
    public var maximumRenderingQuality: RenderingQuality?

    /// The highest tessellation factor, or `nil` to keep the host's.
    ///
    /// It caps adaptive and uniform tessellation alike. The load-adaptive uniform factor already
    /// halves its own ceiling in Low Power Mode; the two do not compound, and the lower one
    /// applies. Values below 1 are treated as 1.
    public var maximumTessellationFactor: Int?

    /// The effects switched off.
    public var disabledEffects: Set<Effect>

    /// Creates a response.
    ///
    /// With no arguments it changes nothing.
    public init(
        maximumFramesPerSecond: Int? = nil,
        maximumRenderingQuality: RenderingQuality? = nil,
        maximumTessellationFactor: Int? = nil,
        disabledEffects: Set<Effect> = []
    ) {
        self.maximumFramesPerSecond = maximumFramesPerSecond
        self.maximumRenderingQuality = maximumRenderingQuality
        self.maximumTessellationFactor = maximumTessellationFactor
        self.disabledEffects = disabledEffects
    }

    /// The response a viewport has unless configured otherwise: 30 frames per second at most,
    /// `.standard` rendering quality (no tessellation or mesh shaders), and no shadows or ambient
    /// occlusion.
    ///
    /// Silhouettes, temporal anti-aliasing and the MSAA sample count stay as the host set them.
    /// So does depth of field, except with silhouettes off: ambient occlusion is then what runs the
    /// composite pass that draws it. It sets no tessellation cap of its own, since `.standard`
    /// does not tessellate.
    public static let `default` = LowPowerModeResponse(
        maximumFramesPerSecond: 30,
        maximumRenderingQuality: .standard,
        maximumTessellationFactor: nil,
        disabledEffects: [.shadows, .ambientOcclusion])
}

// MARK: - Applying a response

extension LowPowerModeResponse {

    /// `lighting` with the shadow and ambient occlusion passes this response switches off.
    func capped(_ lighting: LightingConfiguration) -> LightingConfiguration {
        var capped = lighting
        if disabledEffects.contains(.shadows) { capped.shadowsEnabled = false }
        if disabledEffects.contains(.ambientOcclusion) { capped.enableSSAO = false }
        return capped
    }

    /// `maximumTessellationFactor` as the factor kernel takes it; infinity when there is none.
    var tessellationFactorCap: Float {
        maximumTessellationFactor.map { Float(max(1, $0)) } ?? .infinity
    }
}

extension RenderingQuality {

    /// This quality, or `limit` when that is lower (`.standard`, `.enhanced`, `.maximum`).
    func capped(at limit: RenderingQuality) -> RenderingQuality {
        rank <= limit.rank ? self : limit
    }

    private var rank: Int {
        switch self {
        case .standard: 0
        case .enhanced: 1
        case .maximum: 2
        }
    }
}

// MARK: - System power state

/// Where a viewport reads the device's power state from, and hears that it changed.
///
/// Internal, so that tests can inject one and do not depend on the power state of the machine
/// they run on.
struct SystemPowerState: Sendable {
    var isLowPowerModeEnabled: @Sendable () -> Bool
    var thermalState: @Sendable () -> ProcessInfo.ThermalState
    /// The center `NSProcessInfoPowerStateDidChange` and the other system notifications the
    /// controller observes are posted to.
    var notificationCenter: @Sendable () -> NotificationCenter

    /// The device's own, from `ProcessInfo`.
    static let system = SystemPowerState(
        isLowPowerModeEnabled: { ProcessInfo.processInfo.isLowPowerModeEnabled },
        thermalState: { ProcessInfo.processInfo.thermalState },
        notificationCenter: { NotificationCenter.default })
}
