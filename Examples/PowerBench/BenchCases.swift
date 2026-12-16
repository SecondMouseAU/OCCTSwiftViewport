// BenchCases.swift
// The levers, one at a time against the default viewport (`ViewportController()`), and the result
// record each measurement produces.

import OCCTSwiftViewport

/// One configuration to measure, as differences from the default viewport.
struct Lever: Sendable {
    var name: String
    var fps = 120
    var quality: RenderingQuality = .standard
    var maxFactor = 32
    /// `nil` keeps adaptive tessellation; a value sets that uniform factor.
    var uniformFactor: Int?
    var msaa = 4
    var shadows = true
    var ssao = true
    var silhouettes = true
    var taa = false
    var shadowMapSize = 2048
    /// `false` turns picking off. Since #304 a frame draws no pick pass either way.
    var picking = true
    /// The heightfield's widest mesh cell on screen, in pixels.
    var meshCellPixels: Float = Heightfield.defaultMeshCellPixels
    /// Drawable size as a share of the native one, in each direction.
    ///
    /// The library has no setting for this today; the harness sets the view's drawable size
    /// itself.
    var renderScale = 1.0
    /// The view stops drawing and keeps its last frame, as an on-demand view would when idle.
    var paused = false
    /// The live downgrade to the standard pipelines, `debugDisableTessellation`.
    var disableTessellation = false
    /// No viewport at all, only the app.
    var blank = false

    func configuration(camera: CameraState) -> ViewportConfiguration {
        var configuration = ViewportController.defaultConfiguration
        configuration.initialCameraState = camera
        configuration.preferredFramesPerSecond = fps
        // The levers are measured per frame, so a still scene must go on being drawn (#303).
        configuration.drawsOnlyOnChanges = false
        configuration.renderingQuality = quality
        configuration.tessellationMaxFactor = maxFactor
        if let uniformFactor {
            configuration.adaptiveTessellation = false
            configuration.uniformTessellationFactor = .fixed(uniformFactor)
        }
        configuration.msaaSampleCount = msaa
        configuration.lightingConfiguration.shadowsEnabled = shadows
        configuration.lightingConfiguration.enableSSAO = ssao
        configuration.enableSilhouettes = silhouettes
        configuration.enableTAA = taa
        configuration.lightingConfiguration.shadowMapSize = shadowMapSize
        configuration.pickingConfiguration.isEnabled = picking
        configuration.heightfieldMeshCellPixels = meshCellPixels
        return configuration
    }

    /// Whether the frame this lever draws can differ from the default's.
    var changesPixels: Bool { !paused && !blank && !name.hasPrefix("fps") }

    static let base = Lever(name: "base")
    static let lite = Lever(name: "lite", msaa: 1, shadows: false, ssao: false, silhouettes: false)

    static func rate(_ lever: Lever, _ fps: Int, _ name: String) -> Lever {
        var copy = lever
        copy.fps = fps
        copy.name = name
        return copy
    }

    /// The levers that change what one frame costs.
    static let effects: [Lever] = [
        .base,
        Lever(name: "msaa1", msaa: 1),
        Lever(name: "no-shadows", shadows: false),
        Lever(name: "shadow-map-1024", shadowMapSize: 1024),
        Lever(name: "no-ssao", ssao: false),
        Lever(name: "no-silhouettes", silhouettes: false),
        Lever(name: "no-ssao-no-silhouettes", ssao: false, silhouettes: false),
        Lever(name: "taa-on", taa: true),
        Lever(name: "no-picking", picking: false),
        .lite,
        Lever(name: "scale-75", renderScale: 0.75),
    ]

    /// The heightfield's own level-of-detail lever.
    static let terrainDetail: [Lever] = [
        Lever(name: "cell-6px", meshCellPixels: 6),
        Lever(name: "cell-8px", meshCellPixels: 8),
    ]

    /// The levers that change how often a frame is drawn.
    static let rates: [Lever] = [
        rate(.base, 60, "fps60"),
        rate(.base, 30, "fps30"),
        Lever(name: "paused", paused: true),
        // The Low Power Mode response chosen for #290: 30 fps, standard quality, no shadows or
        // ambient occlusion, anti-aliasing and silhouettes kept.
        Lever(name: "lpm-response", fps: 30, shadows: false, ssao: false),
        rate(.lite, 60, "lite-fps60"),
        rate(.lite, 30, "lite-fps30"),
    ]

    /// Rendering quality and tessellation, for the curved scene.
    static let refinements: [Lever] = [
        Lever(name: "enhanced", quality: .enhanced),
        Lever(name: "enhanced-max8", quality: .enhanced, maxFactor: 8),
        Lever(name: "enhanced-uniform4", quality: .enhanced, uniformFactor: 4),
        Lever(name: "enhanced-uniform16", quality: .enhanced, uniformFactor: 16),
        Lever(name: "maximum", quality: .maximum),
        Lever(name: "maximum-live-off", quality: .maximum, disableTessellation: true),
    ]
}

enum MeasurementMode: String, Codable, Sendable {
    /// A real `MetalViewportView` on screen at its preferred frame rate.
    case live
    /// The renderer's own frame encoding off screen, frames queued back to back, so the GPU is
    /// the bottleneck and clocks up: the work one frame takes.
    case saturated
    /// The same encoding off screen, paced at the frame rate by a timer, with at most three
    /// frames on the GPU.
    case paced
}

/// One measurement, printed as a line of JSON.
struct BenchResult: Codable {
    var round: Int
    var order: Int
    var scene: String
    var mode: MeasurementMode
    var lever: String
    var fpsRequested: Int
    var width = 0
    var height = 0
    var msaa = 0
    var quality = ""
    /// Start of the measured window, seconds since 1970, to line up with `powermetrics`.
    var startedAt = 0.0
    var seconds = 0.0
    var frames = 0
    var fps = 0.0
    var gpuMsMedian = 0.0
    var gpuMsP10 = 0.0
    var gpuMsP90 = 0.0
    /// Time the GPU ran this process's frames, per second of wall time.
    var gpuBusyMsPerSecond = 0.0
    /// Command buffers that ended with a GPU error in the window; they are in no other figure.
    var gpuErrors = 0
    /// Saturated mode: mean spacing between frame completions.
    var gpuIntervalMs: Double?
    /// Saturated mode: CPU time to encode one frame.
    var cpuEncodeMs: Double?
    var cpuMsPerSecond = 0.0
    /// CPU energy billed to this process, in milliwatts.
    var cpuMilliwatts = 0.0
    /// Whole-GPU power from the energy counter, in milliwatts (macOS).
    var gpuMilliwatts: Double?
    /// GPU time of the window server and of all other processes, per second (macOS).
    var windowServerGPUMsPerSecond: Double?
    var otherGPUMsPerSecond: Double?
    var lowPowerMode = false
    var thermal = ""
    var power = ""
    var battery: Double?
    var appActive = true
    /// Proof that the lever took effect.
    var uniformTessellationFactor: Float?
    var ssaoPasses = 0
    var taaFrames = 0
    /// Against the default's frame of the same scene: share of pixels differing by more than 2
    /// and more than 16 levels in some channel, and the mean of the largest channel difference.
    var pixelsChangedPercent: Double?
    var pixelsChanged16Percent: Double?
    var meanPixelDifference: Double?
}

struct BenchEnvironment: Codable {
    var model: String
    var os: String
    var gpu: String
    var meshShaders: Bool
    var screenWidth: Int
    var screenHeight: Int
    var screenMaximumFPS: Int
    var scenes: [String: String]
    var plan: String
    var rounds: Int
    var lowPowerMode: Bool
    var power: String
    var battery: Double?
    var thermal: String
    /// The `baseline` plan's additions; absent from the older plans' logs.
    var commit: String?
    var dirty: Bool?
    var build: String?
    /// Whether the GPU can time render passes, or why not.
    var passTiming: String?
    /// Whether the system gives this process's retired instruction count.
    var instructionCounters: Bool?
    /// The speed check the baseline ran beside each burst; results are scaled only between logs
    /// that name the same one.
    var speedCheck: String?
}
