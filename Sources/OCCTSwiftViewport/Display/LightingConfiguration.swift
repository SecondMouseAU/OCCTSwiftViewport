// LightingConfiguration.swift
// ViewportKit
//
// Lighting presets and configuration for 3D scenes.

import Foundation
import simd

/// Configuration for scene lighting.
///
/// Defines light positions, intensities, and colors for consistent
/// CAD visualization lighting.
public struct LightingConfiguration: Sendable, Equatable {

    // MARK: - Properties

    /// Key light (main directional light).
    public var keyLight: LightSettings

    /// Fill light (secondary, softer light).
    public var fillLight: LightSettings

    /// Back/rim light (for edge definition).
    public var backLight: LightSettings

    /// Ambient light intensity (0-1).
    ///
    /// Scales the hemisphere ambient (`ambientSkyColor`/`ambientGroundColor` plus the side and
    /// depth tints, `ambientTintNegativeX` and friends). It is relative to `.threePoint`'s 0.25,
    /// which gives the renderer's reference ambient level; 0 removes ambient light entirely.
    ///
    /// While an environment map is loaded the ambient fades out as `environmentIntensity` rises,
    /// unless `environmentReplacesAmbient` is off.
    public var ambientIntensity: Float

    /// Ambient light colour, multiplied into the hemisphere ambient (white leaves it untinted).
    public var ambientColor: SIMD3<Float>

    /// Whether shadows are enabled.
    public var shadowsEnabled: Bool

    /// Shadow softness (0 = hard, 1 = soft); ignored.
    ///
    /// The PCSS soft-shadow filter takes its penumbra width from `shadowLightSize` (and its
    /// blocker search from `shadowSearchRadius`); this value was never read. Mapping it onto the
    /// light size as well would give one penumbra two competing controls.
    @available(
        *, deprecated, message: "Ignored. Use shadowLightSize to soften PCSS shadow penumbras."
    )
    public var shadowSoftness: Float {
        get { _shadowSoftness }
        set { _shadowSoftness = newValue }
    }
    private var _shadowSoftness: Float

    /// Shadow map resolution (width and height in pixels).
    public var shadowMapSize: Int

    /// Shadow intensity (0 = no shadow, 1 = fully opaque).
    public var shadowIntensity: Float

    /// Depth bias to prevent shadow acne.
    public var shadowBias: Float

    /// Blinn-Phong shininess exponent; ignored.
    ///
    /// The shaded pipeline is Cook-Torrance GGX, not Blinn-Phong. Highlight tightness comes from
    /// each body's `PBRMaterial.roughness` (and `clearcoatRoughness`); a scene-wide exponent
    /// would override every material's roughness, so it is not mapped onto GGX.
    @available(
        *, deprecated,
        message:
            "Ignored: shading is GGX. Set the body's roughness (or PBRMaterial.roughness) instead."
    )
    public var specularPower: Float {
        get { _specularPower }
        set { _specularPower = newValue }
    }
    private var _specularPower: Float

    /// Strength of the specular highlights from the three direct lights (0–1 typical).
    ///
    /// Scales the GGX specular lobe (base and clearcoat) relative to the default 0.5, which is
    /// the unscaled, physically based strength: 0 removes direct highlights, 1 doubles them.
    /// Environment reflections (IBL or the procedural sky) are not affected.
    public var specularIntensity: Float

    /// Fresnel rim falloff exponent.
    public var fresnelPower: Float

    /// Fresnel rim brightness (0–1).
    public var fresnelIntensity: Float

    /// Matcap blend factor (0 = pure lighting, 1 = pure matcap).
    public var matcapBlend: Float

    /// Hemisphere ambient sky color (upper hemisphere), as an sRGB value.
    public var ambientSkyColor: SIMD3<Float>

    /// Hemisphere ambient ground color (lower hemisphere), as an sRGB value.
    public var ambientGroundColor: SIMD3<Float>

    /// Ambient side tint on faces whose normal points along -X, an sRGB value.
    ///
    /// The ambient is `0.6 × hemisphere + 0.2 × side + 0.2 × depth`. The side term runs from this
    /// colour at N.x = -1 to `ambientTintPositiveX` at N.x = +1; the depth term runs from
    /// `ambientTintNegativeY` at N.y = -1 to `ambientTintPositiveY` at N.y = +1. The sum is
    /// blended in sRGB like `ambientSkyColor`, decoded to linear, then scaled by `ambientColor` and
    /// `ambientIntensity`. The default is a warm grey, `(0.35, 0.30, 0.28)`.
    public var ambientTintNegativeX: SIMD3<Float>

    /// Ambient side tint on faces whose normal points along +X, an sRGB value.
    ///
    /// A cool grey, `(0.28, 0.30, 0.35)`, by default. See `ambientTintNegativeX`.
    public var ambientTintPositiveX: SIMD3<Float>

    /// Ambient depth tint on faces whose normal points along -Y, an sRGB value.
    ///
    /// -Y faces a front-view camera. `(0.32, 0.32, 0.30)` by default. See `ambientTintNegativeX`.
    public var ambientTintNegativeY: SIMD3<Float>

    /// Ambient depth tint on faces whose normal points along +Y, an sRGB value.
    ///
    /// +Y faces away from a front-view camera. `(0.25, 0.25, 0.27)` by default. See
    /// `ambientTintNegativeX`.
    public var ambientTintPositiveY: SIMD3<Float>

    /// Ground colour of the procedural environment, an sRGB value.
    ///
    /// `(0.3, 0.28, 0.25)` by default. With no environment map loaded, reflections sample a
    /// sky-horizon-ground gradient along the world's Z axis: this colour at -Z,
    /// `proceduralEnvironmentHorizonColor` at the horizon, `proceduralEnvironmentSkyColor` at +Z.
    /// It shows up on glossy and metallic surfaces; it is not the visible background and is unused
    /// once an environment map loads.
    public var proceduralEnvironmentGroundColor: SIMD3<Float>

    /// Horizon colour of the procedural environment, an sRGB value.
    ///
    /// `(0.7, 0.72, 0.75)` by default. See `proceduralEnvironmentGroundColor`.
    public var proceduralEnvironmentHorizonColor: SIMD3<Float>

    /// Sky colour of the procedural environment, an sRGB value.
    ///
    /// `(0.85, 0.9, 1.0)` by default, shown toward +Z. See `proceduralEnvironmentGroundColor`.
    public var proceduralEnvironmentSkyColor: SIMD3<Float>

    /// Whether screen-space ambient occlusion is enabled.
    public var enableSSAO: Bool

    /// SSAO sampling radius in world units.
    ///
    /// Projected to pixels at each fragment's depth (clamped to 2...64 px). Only surfaces
    /// in front of a fragment's tangent plane within this distance occlude it, so flat and
    /// convex surfaces are never darkened.
    public var ssaoRadius: Float

    /// SSAO darkening intensity (0 = none, 1 = maximum).
    public var ssaoIntensity: Float

    /// Whether the SSAO term is smoothed by a depth-aware 4x4 blur before it is applied
    /// (default `true`).
    ///
    /// The occlusion kernel is rotated per pixel from a 4x4 ordered pattern, which shows as a
    /// faint period-4 texture on large flat faces beside an occluder unless the term is blurred.
    /// The blur averages a 4x4 window weighted by depth, so it doesn't cross silhouettes, and it
    /// costs one extra full-screen pass. Set `false` to skip that pass and apply the raw,
    /// dithered occlusion (slightly crisper at creases, cheaper). Has no effect when `enableSSAO`
    /// is `false`, which runs neither pass. Applies to both `ViewportRenderer` and
    /// `OffscreenRenderer`.
    public var ssaoBlur: Bool

    /// Tone mapping exposure multiplier (default 1.1).
    ///
    /// Lit surfaces are ACES tone mapped on every frame, in both `ViewportRenderer` and
    /// `OffscreenRenderer`, whether or not SSAO or silhouettes are on. Unlit bodies, edges,
    /// grid, axes, background and overlays are not tone mapped, so this does not affect them.
    public var exposure: Float

    /// White point for tone mapping normalization (default 1.0).
    ///
    /// The tone mapper's input is `color * exposure / whitePoint`. Applies wherever `exposure`
    /// does.
    public var whitePoint: Float

    /// PCSS light source size (larger = softer shadow penumbras).
    public var shadowLightSize: Float

    /// PCSS blocker search radius in light-space UV.
    public var shadowSearchRadius: Float

    /// Equirectangular environment map as raw bytes, or nil to fall back to the procedural sky.
    ///
    /// The legacy in-memory path, laid out as `Int32 width | Int32 height | RGBA32Float pixels`.
    /// Prefer `environmentMapURL` for `.hdr` files, which decodes them for you.
    ///
    /// Both renderers load it automatically when it changes, and clear it again when it (and
    /// `environmentMapURL`) go back to nil. A map loaded explicitly with
    /// `ViewportRenderer.loadEnvironmentMap(...)` stays until this configuration changes.
    public var environmentMapData: Data?

    /// File URL of a Radiance `.hdr` environment map, decoded through `HDRLoader`.
    ///
    /// Takes precedence over `environmentMapData` when both are set. Loaded automatically, like
    /// `environmentMapData`; a file that fails to decode is skipped and the procedural sky stays.
    public var environmentMapURL: URL?

    /// Environment map intensity multiplier, scaling the IBL contribution to lighting.
    public var environmentIntensity: Float

    /// Whether a loaded environment map replaces the hemisphere ambient instead of adding to it
    /// (default `true`).
    ///
    /// The map's diffuse irradiance already lights every surface from all around, so the
    /// hemisphere ambient on top would count that light twice and flatten the image. While a map
    /// is loaded, `true` multiplies the ambient by `1 - environmentIntensity` (never below 0): it
    /// is gone at the default intensity of 1 and fills back in as the environment is dimmed. With
    /// no map loaded the ambient is unchanged. Set `false` to keep the full ambient on top of the
    /// map, as releases before this option did.
    public var environmentReplacesAmbient: Bool

    /// Rotation of the environment about the world up axis (Z), in radians.
    ///
    /// Turns the reflections and image-based lighting without moving scene geometry, so it
    /// aims the environment rather than the model. Typically 0...2π. The name dates from when
    /// the environment was treated as Y-up; the world (and the panorama's horizon) is Z-up.
    public var environmentRotationY: Float

    /// Exposure of the visible sky background, separate from how brightly it lights the scene.
    ///
    /// The background is then tone mapped with `exposure` / `whitePoint`, like lit surfaces.
    ///
    /// Independent of `environmentIntensity`, so the background can be pulled down to a black
    /// product-shot backdrop while the environment keeps lighting the model.
    public var backgroundExposure: Float

    /// Whether the environment is drawn as a skybox behind the scene.
    ///
    /// When off, the background is the solid clear colour instead; the cubemap still lights
    /// the scene either way.
    public var drawBackground: Bool

    // MARK: - Initialization

    public init(
        keyLight: LightSettings,
        fillLight: LightSettings,
        backLight: LightSettings,
        ambientIntensity: Float = 0.3,
        ambientColor: SIMD3<Float> = SIMD3<Float>(1, 1, 1),
        shadowsEnabled: Bool = true,
        shadowSoftness: Float = 0.3,
        shadowMapSize: Int = 2048,
        shadowIntensity: Float = 0.4,
        shadowBias: Float = 0.005,
        specularPower: Float = 64.0,
        specularIntensity: Float = 0.5,
        fresnelPower: Float = 3.0,
        fresnelIntensity: Float = 0.3,
        matcapBlend: Float = 0.0,
        ambientSkyColor: SIMD3<Float> = SIMD3<Float>(0.9, 0.95, 1.0),
        ambientGroundColor: SIMD3<Float> = SIMD3<Float>(0.3, 0.25, 0.2),
        enableSSAO: Bool = true,
        ssaoRadius: Float = 0.5,
        ssaoIntensity: Float = 0.6,
        ssaoBlur: Bool = true,
        exposure: Float = 1.1,
        whitePoint: Float = 1.0,
        shadowLightSize: Float = 0.02,
        shadowSearchRadius: Float = 0.01,
        environmentMapData: Data? = nil,
        environmentMapURL: URL? = nil,
        environmentIntensity: Float = 1.0,
        environmentRotationY: Float = 0,
        backgroundExposure: Float = 1.0,
        drawBackground: Bool = false,
        ambientTintNegativeX: SIMD3<Float> = SIMD3<Float>(0.35, 0.30, 0.28),
        ambientTintPositiveX: SIMD3<Float> = SIMD3<Float>(0.28, 0.30, 0.35),
        ambientTintNegativeY: SIMD3<Float> = SIMD3<Float>(0.32, 0.32, 0.30),
        ambientTintPositiveY: SIMD3<Float> = SIMD3<Float>(0.25, 0.25, 0.27),
        proceduralEnvironmentGroundColor: SIMD3<Float> = SIMD3<Float>(0.3, 0.28, 0.25),
        proceduralEnvironmentHorizonColor: SIMD3<Float> = SIMD3<Float>(0.7, 0.72, 0.75),
        proceduralEnvironmentSkyColor: SIMD3<Float> = SIMD3<Float>(0.85, 0.9, 1.0),
        environmentReplacesAmbient: Bool = true
    ) {
        self.keyLight = keyLight
        self.fillLight = fillLight
        self.backLight = backLight
        self.ambientIntensity = ambientIntensity
        self.ambientColor = ambientColor
        self.shadowsEnabled = shadowsEnabled
        self._shadowSoftness = shadowSoftness
        self.shadowMapSize = shadowMapSize
        self.shadowIntensity = shadowIntensity
        self.shadowBias = shadowBias
        self._specularPower = specularPower
        self.specularIntensity = specularIntensity
        self.fresnelPower = fresnelPower
        self.fresnelIntensity = fresnelIntensity
        self.matcapBlend = matcapBlend
        self.ambientSkyColor = ambientSkyColor
        self.ambientGroundColor = ambientGroundColor
        self.enableSSAO = enableSSAO
        self.ssaoRadius = ssaoRadius
        self.ssaoIntensity = ssaoIntensity
        self.ssaoBlur = ssaoBlur
        self.exposure = exposure
        self.whitePoint = whitePoint
        self.shadowLightSize = shadowLightSize
        self.shadowSearchRadius = shadowSearchRadius
        self.environmentMapData = environmentMapData
        self.environmentMapURL = environmentMapURL
        self.environmentIntensity = environmentIntensity
        self.environmentRotationY = environmentRotationY
        self.backgroundExposure = backgroundExposure
        self.drawBackground = drawBackground
        self.ambientTintNegativeX = ambientTintNegativeX
        self.ambientTintPositiveX = ambientTintPositiveX
        self.ambientTintNegativeY = ambientTintNegativeY
        self.ambientTintPositiveY = ambientTintPositiveY
        self.proceduralEnvironmentGroundColor = proceduralEnvironmentGroundColor
        self.proceduralEnvironmentHorizonColor = proceduralEnvironmentHorizonColor
        self.proceduralEnvironmentSkyColor = proceduralEnvironmentSkyColor
        self.environmentReplacesAmbient = environmentReplacesAmbient
    }

    // MARK: - Presets

    /// Standard three-point lighting for CAD.
    ///
    /// Provides clear definition of form with:
    /// - Key light from upper-right-front
    /// - Fill light from left to soften shadows
    /// - Back light for edge definition
    public static let threePoint = LightingConfiguration(
        keyLight: LightSettings(
            direction: simd_normalize(SIMD3<Float>(-0.5, -0.6, -0.6)),  // Higher elevation (30-45°)
            intensity: 1.0,
            color: SIMD3<Float>(1.0, 0.96, 0.90)  // Warmer key
        ),
        fillLight: LightSettings(
            direction: simd_normalize(SIMD3<Float>(0.6, -0.1, -0.5)),  // Slight downward angle
            intensity: 0.4,
            color: SIMD3<Float>(0.85, 0.92, 1.0)  // Cooler fill for contrast
        ),
        backLight: LightSettings(
            direction: simd_normalize(SIMD3<Float>(0.2, 0.8, 0.5)),  // From below-behind (kicker)
            intensity: 0.35,
            color: SIMD3<Float>(0.95, 0.97, 1.0)
        ),
        ambientIntensity: 0.25,
        shadowIntensity: 0.2,
        specularPower: 64.0,
        specularIntensity: 0.5,
        fresnelIntensity: 0.35,
        ssaoRadius: 0.8,
        ssaoIntensity: 0.8
    )

    /// Soft studio lighting.
    public static let studio = LightingConfiguration(
        keyLight: LightSettings(
            direction: simd_normalize(SIMD3<Float>(-0.3, -0.4, -0.8)),
            intensity: 0.8,
            color: SIMD3<Float>(1.0, 1.0, 1.0)
        ),
        fillLight: LightSettings(
            direction: simd_normalize(SIMD3<Float>(0.5, 0.2, -0.6)),
            intensity: 0.5,
            color: SIMD3<Float>(1.0, 1.0, 1.0)
        ),
        backLight: LightSettings(
            direction: simd_normalize(SIMD3<Float>(0.0, 0.6, 0.6)),
            intensity: 0.4,
            color: SIMD3<Float>(1.0, 1.0, 1.0)
        ),
        ambientIntensity: 0.35,
        shadowsEnabled: true,
        shadowSoftness: 0.5,
        specularPower: 32.0,
        specularIntensity: 0.6,
        fresnelIntensity: 0.4,
        matcapBlend: 0.15
    )

    /// Architectural visualization lighting (simulates outdoor).
    public static let architectural = LightingConfiguration(
        keyLight: LightSettings(
            direction: simd_normalize(SIMD3<Float>(-0.4, -0.5, -0.7)),
            intensity: 1.2,
            color: SIMD3<Float>(1.0, 0.95, 0.9)  // Warm sunlight
        ),
        fillLight: LightSettings(
            direction: simd_normalize(SIMD3<Float>(0.5, 0.3, -0.4)),
            intensity: 0.3,
            color: SIMD3<Float>(0.8, 0.9, 1.0)  // Sky blue fill
        ),
        backLight: LightSettings(
            direction: simd_normalize(SIMD3<Float>(0.1, 0.7, 0.5)),
            intensity: 0.2,
            color: SIMD3<Float>(0.9, 0.95, 1.0)
        ),
        ambientIntensity: 0.2,
        shadowsEnabled: true,
        shadowSoftness: 0.2
    )

    /// Flat lighting for technical visualization.
    public static let flat = LightingConfiguration(
        keyLight: LightSettings(
            direction: SIMD3<Float>(0, 0, -1),
            intensity: 0.8,
            color: SIMD3<Float>(1, 1, 1)
        ),
        fillLight: LightSettings(
            direction: SIMD3<Float>(0, 0, -1),
            intensity: 0.0,
            color: SIMD3<Float>(1, 1, 1)
        ),
        backLight: LightSettings(
            direction: SIMD3<Float>(0, 0, 1),
            intensity: 0.0,
            color: SIMD3<Float>(1, 1, 1)
        ),
        ambientIntensity: 0.3,
        shadowsEnabled: false,
        specularIntensity: 0.0,
        fresnelIntensity: 0.0,
        exposure: 0.9
    )
}

// MARK: - Light Type

/// Type of light source.
public enum LightType: Sendable, Equatable {
    /// Directional light (sun-like, no falloff).
    case directional
    /// Point light with smooth radius falloff.
    case point(radius: Float)
}

// MARK: - Light Settings

/// Settings for a single light source.
public struct LightSettings: Sendable, Equatable {
    /// Normalized direction the light points, for directional lights.
    ///
    /// Ignored for `.point` lights, which take their direction from the light position
    /// relative to each shaded fragment.
    public var direction: SIMD3<Float>

    /// Light intensity (0-2 typical range).
    public var intensity: Float

    /// Light color (RGB, 0-1 range), as an sRGB value; the shader decodes it to linear.
    public var color: SIMD3<Float>

    /// Whether this light is enabled.
    public var isEnabled: Bool

    /// Type of light source.
    public var lightType: LightType

    /// World-space position (used for point lights).
    public var position: SIMD3<Float>

    public init(
        direction: SIMD3<Float>,
        intensity: Float = 1.0,
        color: SIMD3<Float> = SIMD3<Float>(1, 1, 1),
        isEnabled: Bool = true,
        lightType: LightType = .directional,
        position: SIMD3<Float> = .zero
    ) {
        self.direction = direction
        self.intensity = intensity
        self.color = color
        self.isEnabled = isEnabled
        self.lightType = lightType
        self.position = position
    }
}
