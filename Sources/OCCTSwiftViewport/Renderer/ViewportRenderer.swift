// ViewportRenderer.swift
// ViewportKit
//
// MTKViewDelegate that drives Metal rendering for the viewport.

@preconcurrency import MetalKit
import SwiftUI
import simd

// MARK: - Uniform Types (Swift-side, must match Shaders.metal)

struct LightDataSwift {
    var directionAndIntensity: SIMD4<Float>  // xyz = direction, w = intensity
    var colorAndEnabled: SIMD4<Float>  // rgb = color, a = enabled flag
    var typeAndParams: SIMD4<Float>  // x = type (0=directional, 1=point), y = radius, z/w = unused
    var positionAndPad: SIMD4<Float>  // xyz = world position (point lights), w = unused
}

struct Uniforms {
    var viewProjectionMatrix: simd_float4x4
    // Setting the model matrix refreshes `normalMatrix` with it, so every per-body
    // `uniforms.modelMatrix = body.transform` also hands the shaders the matching normal matrix.
    var modelMatrix: simd_float4x4 {
        didSet { normalMatrix = Uniforms.normalMatrix(forModel: modelMatrix) }
    }
    var viewMatrix: simd_float4x4
    var cameraPosition: SIMD4<Float>  // xyz + nearPlane in w
    var light0: LightDataSwift
    var light1: LightDataSwift
    var light2: LightDataSwift
    var ambientSkyColor: SIMD4<Float>  // rgb, w unused
    var ambientGroundColor: SIMD4<Float>  // rgb, w unused
    // rgb = ambient scale (ambientColor × ambientIntensity, 1 = .threePoint), w = specular scale
    var lightingScales: SIMD4<Float>
    var materialParams: SIMD4<Float>  // fresnelPower, fresnelIntensity, matcapBlend, farPlane
    var lightViewProjectionMatrix: simd_float4x4  // for shadow mapping
    var shadowParams: SIMD4<Float>  // x = bias, y = intensity, z = enabled (1/0), w = edgeIntensity
    var shadowParams2: SIMD4<Float> = .zero  // x = lightSize, y = searchRadius, z/w = unused (PCSS)
    var iblParams: SIMD4<Float> = .zero  // x = intensity, y = rotationY (radians),
    // z = backgroundExposure, w = hasEnvMap
    var clipPlanes: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (
        .zero, .zero, .zero, .zero
    )
    var clipPlaneCount: UInt32 = 0
    var unlit: UInt32 = 0  // 1 = unlit/flat-colour (skip lighting + tone map), 2 = faceted
    var toneMapExposure: Float = 1.1  // LightingConfiguration.exposure
    var toneMapWhitePoint: Float = 1.0  // LightingConfiguration.whitePoint
    // xy = render target size in pixels, zw unused. The pixel-sized depth bias of native edges.
    var viewportParams: SIMD4<Float> = .zero
    // Inverse transpose of `modelMatrix`'s upper 3x3 (see `Uniforms.normalMatrix(forModel:)`): the
    // matrix the vertex stages transform normals with. Kept in step with `modelMatrix`.
    var normalMatrix: simd_float3x3 = matrix_identity_float3x3
    // rgb = sRGB colour at the -X, +X, -Y and +Y ends of the ambient side and depth axes
    // (LightingConfiguration.ambientTint*). Four 16-byte slots, so the struct stays aligned.
    var ambientAxisTints: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (
        .zero, .zero, .zero, .zero
    )
    // rgb = sRGB ground, horizon and sky colours of the procedural environment
    // (LightingConfiguration.proceduralEnvironment*Color).
    var proceduralEnvironment: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (.zero, .zero, .zero)
    // rgb = sRGB tint colour, w = mix amount (0 = off): ViewportController.selectionTint/hoverTint
    var selectionTint: SIMD4<Float> = .zero
    var hoverTint: SIMD4<Float> = .zero
}

// Per-body shader uniforms.
//
// IMPORTANT: Swift↔Metal sync:
// The matching `struct BodyUniforms` lives in Renderer/Shaders.metal.
// Field order, types, and 16-byte alignment must stay identical.
// Total stride is 64 bytes (4 × float4-equivalent slots).
struct BodyUniforms {
    var color: SIMD4<Float>  // offset  0  (16): base colour rgb, opacity in a
    var objectIndex: UInt32 = 0  // offset 16
    var roughness: Float = 0.5  // offset 20
    var metallic: Float = 0.0  // offset 24
    var isSelected: UInt32 = 0  // offset 28  (1 = selected, 2 = hovered)
    var clearcoat: Float = 0  // offset 32
    var clearcoatRoughness: Float = 0.03  // offset 36
    var ior: Float = 1.5  // offset 40
    var _pad0: Float = 0  // offset 44
    // offset 48: xyz = emissive linear RGB, w = strength
    var emissiveAndStrength: SIMD4<Float> = .zero
}

extension BodyUniforms {
    /// Builds per-body uniforms from the body's effective material.
    init(body: ViewportBody, objectIndex: UInt32 = 0, isSelected: UInt32 = 0) {
        let m = body.effectiveMaterial
        self.color = SIMD4<Float>(m.baseColor.x, m.baseColor.y, m.baseColor.z, m.opacity)
        // `objectIndex` is the body's draw-order ordinal and is read only by the pick shaders,
        // which write it whole into the pick texture's R channel (issue #160). `0xFFFF_FFFF` is
        // reserved to mean "no object".
        self.objectIndex = objectIndex
        self.roughness = m.roughness
        self.metallic = m.metallic
        self.isSelected = isSelected
        self.clearcoat = m.clearcoat
        self.clearcoatRoughness = m.clearcoatRoughness
        self.ior = m.ior
        self.emissiveAndStrength = SIMD4<Float>(
            m.emissive.x, m.emissive.y, m.emissive.z, m.emissiveStrength)
    }
}

// IMPORTANT: Swift↔Metal sync (see Renderer/Shaders.metal `struct PointParams`).
// Field order, types, and 16-byte alignment must stay identical. Total stride = 32 bytes.
struct PointParamsSwift {
    var baseColor: SIMD4<Float>  // offset  0: fallback colour when vertexColors empty
    var worldRadius: Float  // offset 16
    var pxPerWorldFactor: Float  // offset 20: viewportHeight * projection[1][1] / 2
    var useVertexColors: UInt32  // offset 24
    var vertexColorSpace: UInt32 = 0  // offset 28: 0 = sRGB display values, 1 = linear
}

// Swift↔Metal sync: Renderer/Shaders.metal `struct GridUniforms` (same field order; `rows`
// fills the 4 bytes of padding before the 16-byte-aligned `dotColor`, so the size stays 112).
struct GridUniforms {
    var viewProjectionMatrix: simd_float4x4
    /// World position of the window's minimum-index dot.
    var gridOrigin: SIMD3<Float>
    var spacing: Float
    /// Dots along X.
    var columns: Int32
    var dotSize: Float
    /// Dots along Y.
    var rows: Int32
    var dotColor: SIMD4<Float>
}

struct AxisUniforms {
    var viewProjectionMatrix: simd_float4x4
}

// IMPORTANT: Swift↔Metal sync (see Renderer/Shaders.metal `struct SelectionOutlineParams`).
// Field order, types, and 16-byte alignment must stay identical. Total stride = 32 bytes.
struct SelectionOutlineParamsSwift {
    var selected: SIMD4<Float>  // offset  0: rgb = selected outline colour, w = width (pixels)
    var hovered: SIMD4<Float>  // offset 16: rgb = hover outline colour, w = width (pixels)
}

// IMPORTANT: Swift↔Metal sync (see Renderer/Shaders.metal `struct EdgeUniforms`).
// Field order, types, and 16-byte alignment must stay identical. Total size = stride = 352 bytes:
// the Metal struct is 16-byte aligned, so its declared size is rounded up to a multiple of 16, but
// Swift's `MemoryLayout.size` is not (the struct ended at 344 until `_pad2` was added, and the
// encoders bind `.size` bytes). A buffer shorter than the declared struct aborts under
// `MTL_DEBUG_LAYER=1` (#231), so the trailing pad is explicit on both sides.
struct EdgeUniforms {
    var viewProjectionMatrix: simd_float4x4
    var modelMatrix: simd_float4x4
    var viewMatrix: simd_float4x4
    var cameraPosition: SIMD4<Float>  // xyz + nearPlane in w
    var materialParams: SIMD4<Float>  // fresnelPower, fresnelIntensity, matcapBlend, farPlane
    var dashPatternParams: SIMD4<Float>  // dashLength, gapLength, dotLength, phase
    var edgeParams: SIMD4<Float>  // x = width (px), y = edgeIntensity, z/w = unused
    var clipPlanes: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (
        .zero, .zero, .zero, .zero
    )
    var clipPlaneCount: UInt32 = 0
    var dashPatternType: UInt32 = 0
    var viewportSize: SIMD2<Float> = .zero
    var _pad: SIMD2<Float> = .zero
    var _pad2: SIMD2<Float> = .zero  // rounds the size up to the 16-byte alignment (#231)
}

extension EdgeUniforms {
    /// Quad-edge uniforms for one draw, taken from that draw's scene `Uniforms`.
    ///
    /// The edge intensity comes from `uniforms.shadowParams.w`, where both renderers already put
    /// it for the native wireframe path, so the two edge paths fade and dim identically.
    ///
    /// - Parameters:
    ///   - uniforms: The draw's scene uniforms (matrices, camera, clip planes, edge intensity).
    ///   - configuration: Width and dash pattern.
    ///   - viewportSize: Render target size in pixels.
    ///   - width: Overrides `configuration.width`, e.g. for a wider pick footprint.
    init(
        uniforms: Uniforms,
        configuration: EdgeLineConfiguration,
        viewportSize: SIMD2<Float>,
        width: Float? = nil
    ) {
        let dash = configuration.dashPattern
        self.init(
            viewProjectionMatrix: uniforms.viewProjectionMatrix,
            modelMatrix: uniforms.modelMatrix,
            viewMatrix: uniforms.viewMatrix,
            cameraPosition: uniforms.cameraPosition,
            materialParams: uniforms.materialParams,
            dashPatternParams: SIMD4<Float>(
                dash.dashLength, dash.gapLength, dash.dotLength, dash.phase),
            edgeParams: SIMD4<Float>(width ?? configuration.width, uniforms.shadowParams.w, 0, 0),
            clipPlanes: uniforms.clipPlanes,
            clipPlaneCount: uniforms.clipPlaneCount,
            dashPatternType: dash.kind.rawValue,
            viewportSize: simd_max(viewportSize, SIMD2<Float>(1, 1))
        )
    }
}

struct ShadowUniformsSwift {
    var lightViewProjectionMatrix: simd_float4x4
    var modelMatrix: simd_float4x4
}

struct SSAOParamsSwift {
    var texelSize: SIMD2<Float>
    var radius: Float
    var intensity: Float
    var nearPlane: Float
    var farPlane: Float
    var silhouetteThickness: Float
    var silhouetteIntensity: Float
    // Pixels per world unit: at view depth 1 (perspective), or everywhere (orthographic).
    var pixelsPerUnit: Float
    var orthographic: Float  // 1 = orthographic depth (linear), 0 = perspective
    var dofAperture: Float
    var dofFocalDistance: Float
    var dofMaxBlurRadius: Float
    var dofEnabled: Float
}

// IMPORTANT: Swift↔Metal sync (see Renderer/Shaders.metal `struct TAAParams`).
struct TAAParamsSwift {
    var blendFactor: Float
    var disableClamp: Float = 0  // 1.0 = skip neighborhood AABB clamp (use for static scenes)
    var jitterOffset: SIMD2<Float>
    var texelSize: SIMD2<Float>
}

// IMPORTANT: Swift↔Metal sync (see Renderer/Shaders.metal `struct SkyboxUniforms`).
struct SkyboxUniformsSwift {
    var inverseViewProjection: simd_float4x4
    // x = rotationY, y = backgroundExposure, z = mipLevel, w = tone-map scale (exposure / whitePoint)
    var params: SIMD4<Float>
}

// MARK: - Cached Body Buffers

private struct BodyBuffers {
    let vertexBuffer: MTLBuffer?
    /// De-interleaved normal buffer (stride 12) for the direct-mesh path (Option A).
    ///
    /// When non-nil, `vertexBuffer` holds positions only (stride 12) and the body draws via
    /// `directMeshPipeline` in the opaque shaded pass; the shadow / pick / depth passes skip it.
    var normalBuffer: MTLBuffer? = nil
    /// Per-vertex RGBA colours (stride 16) for the shaded pass (issue #142).
    ///
    /// Nil unless `body.vertexColorMode` asked for them and `body.vertexColors` matched the mesh's
    /// vertex count; the shaded pass then uses the body colour. Built lazily, so a body that
    /// switches mode on gets its buffer without a rebuild of the rest.
    var vertexColorBuffer: MTLBuffer? = nil
    let indexBuffer: MTLBuffer?
    let indexCount: Int
    let edgeVertexBuffer: MTLBuffer?
    let edgeVertexCount: Int
    /// Number of line segments (edge primitives), equal to `edgeVertexCount / 2`.
    ///
    /// Used to gate edge picking, since the line primitive count must equal
    /// `body.edgeIndices.count` for the index map to be usable.
    let edgePrimitiveCount: Int
    /// Quad-expanded edge vertex buffer (9 floats per vertex: endpoint, arc length,
    /// corner offset, and segment direction; 6 vertices per segment including strip breaks).
    ///
    /// Used by the quad-edge pipeline for variable width and dash patterns.
    let quadEdgeVertexBuffer: MTLBuffer?
    let quadEdgeVertexCount: Int
    /// Vertex buffer for point-sprite picking, built from `body.vertices`.
    ///
    /// Same stride as the mesh vertex buffer (position + zeroed normal) so it
    /// can reuse the standard pick vertex descriptor.
    let pointVertexBuffer: MTLBuffer?
    let pointVertexCount: Int
    /// Position-only buffer for the visible point-cloud pass (stride 12).
    ///
    /// The visible-point shader reads this with `[[vertex_id]]` instead of
    /// going through a vertex descriptor.
    let pointPositionBuffer: MTLBuffer?
    /// Per-point colour buffer (stride 16).
    ///
    /// Nil when the body has no `vertexColors` set; the pass falls back to the body colour.
    let pointColorBuffer: MTLBuffer?
    let vertexCount: Int
    // Tessellation (nil when tessellation disabled or edge-only body)
    let tessellation: TessellationBuffers?
    // Mesh shader meshlets (nil when mesh shaders disabled or edge-only body)
    let meshlets: MeshletBuffers?
    /// Per-triangle highlight style buffer.
    ///
    /// Nil when `body.triangleStyles` is empty. RGBA per triangle, indexed by
    /// `[[primitive_id]]` in the highlight fragment shader.
    var triangleStyleBuffer: MTLBuffer?
    /// Per-segment edge colours (`ViewportBody.edgeColors`, #140): RGBA per flattened edge segment.
    ///
    /// Nil when the body has none, or their count does not match its segment count, in which case
    /// the edge pass draws in the body colour. Re-uploaded on its own when the colours change.
    var edgeColorBuffer: MTLBuffer?
    /// The body's local-space AABB, computed once when buffers are built.
    ///
    /// Cached here so per-frame frustum culling (issue #42) doesn't rescan vertices.
    let localBoundingBox: BoundingBox?
}

extension PickPassBuffers {
    fileprivate init(_ buffers: BodyBuffers) {
        self.init(
            vertexBuffer: buffers.vertexBuffer, normalBuffer: buffers.normalBuffer,
            indexBuffer: buffers.indexBuffer, indexCount: buffers.indexCount,
            edgeVertexBuffer: buffers.edgeVertexBuffer,
            edgePrimitiveCount: buffers.edgePrimitiveCount,
            quadEdgeVertexBuffer: buffers.quadEdgeVertexBuffer,
            quadEdgeVertexCount: buffers.quadEdgeVertexCount,
            pointVertexBuffer: buffers.pointVertexBuffer,
            pointVertexCount: buffers.pointVertexCount, tessellation: buffers.tessellation,
            meshlets: buffers.meshlets)
    }
}

// MARK: - Frame Render Targets

/// The attachment set one frame is encoded into.
///
/// `draw(in:)` fills this from the live `MTKView` drawable and `renderHeadless(...)` fills it from
/// renderer-owned off-screen textures built to the same specification, so both drive the identical
/// encode path. See `docs/reference/Rendering.md`.
struct FrameRenderTargets {
    /// Main colour pass descriptor, with attachments, load/store actions and clear values set.
    let mainPassDescriptor: MTLRenderPassDescriptor

    /// Texture the frame's final composite lands in: the drawable's texture on the live path.
    let finalColorTexture: MTLTexture

    /// Target size in pixels.
    let size: CGSize

    /// Drawable presented when the frame's command buffer commits; `nil` off-screen.
    let presentable: (any MTLDrawable)?

    /// Time available per frame, in seconds, on the live path; `nil` off-screen.
    ///
    /// Drives the uniform-tessellation load governor; off-screen frames leave it `nil` so they
    /// tessellate at the configured factor and stay deterministic.
    var frameBudget: Double?
}

// MARK: - ViewportRenderer

@MainActor
public final class ViewportRenderer: NSObject, MTKViewDelegate, Sendable {

    // MARK: - Properties

    /// One sampled arc of this frame: its vertex range in the frame's arc line buffer
    /// (`start`/`count`) and in its quad-strip buffer (`quadStart`/`quadCount`).
    private typealias FrameArcDraw = RendererSharedBuffers.SampledArcDraw

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    // MSAA pipelines (sampleCount matches view: 4 or 1)
    private let shadedPipeline: MTLRenderPipelineState
    /// Direct-mesh shaded pipeline (Option A).
    ///
    /// Same shaders as `shadedPipeline`, but its vertex descriptor reads position from buffer 0
    /// and normal from buffer 2 (de-interleaved), so bodies built via
    /// `ViewportBody.directMesh(...)` render without a CPU interleave.
    private let directMeshPipeline: MTLRenderPipelineState
    /// `shadedPipeline` and `directMeshPipeline` with source-over blending, for translucent
    /// surfaces.
    private let translucentShadedPipeline: MTLRenderPipelineState
    private let translucentDirectMeshPipeline: MTLRenderPipelineState
    private let wireframePipeline: MTLRenderPipelineState
    /// Quad-expanded wireframe pipeline (variable width + dash patterns).
    private let quadEdgePipeline: MTLRenderPipelineState?
    /// `wireframePipeline` / `quadEdgePipeline` with the per-segment colour fragment shaders
    /// (`ViewportBody.edgeColors`, #140).
    private let wireframeSegmentPipeline: MTLRenderPipelineState?
    private let quadEdgeSegmentPipeline: MTLRenderPipelineState?
    private let gridPipeline: MTLRenderPipelineState
    private let axisPipeline: MTLRenderPipelineState
    /// The 1x pick-only pipelines every renderer builds (the pick texture is always
    /// sampleCount=1): faces, direct-mesh faces, edges, arcs, quad edges and vertex sprites.
    ///
    /// The tessellated and mesh-shader face pipelines are `tessellatedPickPipeline` and
    /// `meshShaderPickPipeline`; `pickPipelines` joins them.
    private let basePickPipelines: PickPipelines
    /// MSAA point-sprite pipeline for visible point-cloud bodies.
    ///
    /// Renders a `.point` body's `vertices` as disc-masked point sprites with a world-space
    /// radius projected to screen pixels.
    private let visiblePointPipeline: MTLRenderPipelineState?
    // Depth-only pipeline for SSAO depth pass
    private let depthOnlyPipeline: MTLRenderPipelineState
    /// Direct-mesh depth-only pipeline (Option A).
    ///
    /// `depth_only_vertex` with the two-buffer descriptor (position@0 / normal@2) so direct-mesh
    /// bodies are written into the SSAO / silhouette depth prepass too. The depth shader reads
    /// only position; the normal binding just satisfies the descriptor's attribute 1.
    private let depthOnlyDirectPipeline: MTLRenderPipelineState
    // Shadow mapping
    private let shadowPipeline: MTLRenderPipelineState
    /// Direct-mesh shadow pipeline (Option A).
    ///
    /// `shadow_vertex` with the two-buffer descriptor (position@0 / normal@2) so direct-mesh
    /// bodies cast shadows too. The shadow shader reads only position; the normal binding just
    /// satisfies the descriptor's attribute 1.
    private let shadowDirectPipeline: MTLRenderPipelineState
    private let shadowMapManager: ShadowMapManager
    // Selection outline (#209): a full-screen dilation of the selection mask, which the
    // single-sample selection-mask pass draws before the main pass.
    private let outlinePipeline: MTLRenderPipelineState
    private var selectionMaskPipelines: SelectionMaskPipelines
    private var selectionMaskTexture: MTLTexture?
    /// Colourless stencil masks marking each selected or hovered body's whole silhouette.
    ///
    /// The selection outline draws only where they left the stencil unmarked, which is the ring
    /// around the body. Drawn with `selectionMaskState`.
    private let stencilMaskPipeline: MTLRenderPipelineState
    private let stencilMaskDirectPipeline: MTLRenderPipelineState

    // Per-triangle highlight overlay (issue #25).
    // Drawn with the same vertex pipeline as shaded (so identical positions)
    // but composites per-triangle style color over the existing fragment.
    private let highlightPipeline: MTLRenderPipelineState
    /// Direct-mesh per-triangle highlight pipeline (two-buffer descriptor, position@0 /
    /// normal@2), so `triangleStyles` overlay `ViewportBody.directMesh(...)` bodies correctly.
    private let highlightDirectPipeline: MTLRenderPipelineState
    private let stencilTestState: MTLDepthStencilState
    private let depthState: MTLDepthStencilState
    /// Always-pass, no-write depth state for overlay-layer bodies such as manipulator widgets.
    ///
    /// Drawn after the selection outline so they remain visible even when occluded by user
    /// geometry.
    private let overlayDepthState: MTLDepthStencilState

    // .lessEqual + write disabled, for the per-triangle highlight pass.
    // Identical-position highlight triangles win ties with the shaded pass
    // without depth-fighting; depth write off so later passes aren't disturbed.
    private let highlightDepthState: MTLDepthStencilState
    private let transparentSurfaceDepthState: MTLDepthStencilState
    /// Always-pass depth, no depth write, stencil set to the reference: marks a selected body's
    /// whole silhouette for the outline pass, including where nearer geometry covers it (#177).
    private let selectionMaskState: MTLDepthStencilState
    private let matcapTexture: MTLTexture
    private let msaaSampleCount: Int
    // Skybox (HDR background draw: IBL cubemap as fullscreen background)
    private let skyboxPipeline: MTLRenderPipelineState?
    private let skyboxDepthState: MTLDepthStencilState?

    // Hardware tessellation (PN triangles)
    private let tessellationManager: TessellationManager?
    private let tessellatedShadedPipeline: MTLRenderPipelineState?
    private let tessellatedTranslucentPipeline: MTLRenderPipelineState?
    private let tessellatedShadowPipeline: MTLRenderPipelineState?
    private let tessellatedDepthOnlyPipeline: MTLRenderPipelineState?
    // Internal (not private) so headless tests can tell whether the tessellated pick path ran.
    let tessellatedPickPipeline: MTLRenderPipelineState?
    /// Highlight, stencil mask and selection mask on the tessellated surface (#202, #209).
    ///
    /// Drawn there rather than on the flat mesh under it. Internal so tests can see them.
    let tessellatedHighlightPipeline: MTLRenderPipelineState?
    let tessellatedStencilMaskPipeline: MTLRenderPipelineState?
    let tessellationEnabled: Bool
    /// The `maxTessellationFactor` the tessellated pipelines were built with (clamped, even).
    ///
    /// Per-frame factors are capped to this, since a later `tessellationMaxFactor` raise cannot
    /// exceed what the pipelines were created for.
    private let pipelineMaxTessFactor: Int
    /// Load governor for the uniform tessellation factor (live frames only).
    private var tessLoadGovernor = TessellationLoadGovernor()
    /// Latest GPU frame time, fed to `tessLoadGovernor`.
    private var gpuFrameTimes = GPUFrameTimeRecorder()
    /// Whether the last frame encoded was a live one, which the Low Power Mode response applies
    /// to, and whether the last live one was under a response.
    private var lastFrameWasLive = false
    private var lastLiveFrameWasCapped = false

    /// The uniform tessellation factor the last frame used (`nil` when adaptive or untessellated).
    private(set) var lastUniformTessellationFactor: Float?

    // Mesh shaders (Apple9+ / M3+ / A17+)
    private let meshShaderShadedPipeline: MTLRenderPipelineState?
    private let meshShaderTranslucentPipeline: MTLRenderPipelineState?
    private let meshShaderShadowPipeline: MTLRenderPipelineState?
    private let meshShaderDepthOnlyPipeline: MTLRenderPipelineState?
    // Internal (not private) so headless tests can tell whether the mesh-shader pick path ran.
    let meshShaderPickPipeline: MTLRenderPipelineState?
    /// Highlight and stencil mask on the subdivided mesh-shader surface (#175).
    ///
    /// The selection mask is `selectionMaskPipelines.mesh`. Internal so tests can see them.
    let meshShaderHighlightPipeline: MTLRenderPipelineState?
    let meshShaderStencilMaskPipeline: MTLRenderPipelineState?
    let meshShadersEnabled: Bool

    /// Off-screen attachment set backing `renderHeadless(...)`; `nil` until the first such call.
    ///
    /// Kept out of every live-path code path, so headless mode cannot perturb on-screen rendering.
    var headlessTargets: HeadlessRenderTargets?

    /// Near/far planes the last encoded frame used, as depths from the controller camera's eye.
    ///
    /// The frame may draw an orthographic camera with its eye placed further back along the line
    /// of sight than the controller's (#215); the planes are shifted by that, so projecting
    /// `controller.cameraState` with them gives the frame's depth range. Equal to the frame's
    /// own planes otherwise. Internal so tests can check that a body's first frame is fitted
    /// (#157).
    private(set) var lastFrameClipPlanes: (near: Float, far: Float)?

    /// Every pick pipeline: the always-built set plus the tessellated and mesh-shader face ones,
    /// where this renderer built them.
    private var pickPipelines: PickPipelines {
        var pipelines = basePickPipelines
        pipelines.tessellated = tessellatedPickPipeline
        pipelines.meshShader = meshShaderPickPipeline
        return pipelines
    }

    /// Depth texture for the 1x pick pass (separate from the MSAA depth).
    private var pickDepthTexture: MTLTexture?
    private var pickDepthWidth: Int = 0
    private var pickDepthHeight: Int = 0

    // SSAO post-process
    private let ssaoPipeline: MTLRenderPipelineState?
    /// The SSAO occlusion pass and its depth-aware blur (#188), which run between the depth
    /// prepass and the composite when `LightingConfiguration.enableSSAO` is on.
    private let ssaoOcclusionPipelines: SSAOOcclusionPipelines?
    /// The occlusion textures, allocated only on frames that run SSAO.
    ///
    /// Internal so tests can check that SSAO off allocates and encodes nothing.
    private(set) var ssaoOcclusionTargets = SSAOOcclusionTargets()
    /// 1x resolved color texture for SSAO input (MSAA resolves into this).
    private var resolvedColorTexture: MTLTexture?
    /// 1x resolved depth texture for SSAO depth sampling.
    private var resolvedDepthTexture: MTLTexture?
    private var resolvedWidth: Int = 0
    private var resolvedHeight: Int = 0

    // TAA
    private let taaPipeline: MTLRenderPipelineState?
    private var taaHistoryTexture: MTLTexture?
    private var taaOutputTexture: MTLTexture?
    private(set) var taaFrameIndex: UInt32 = 0
    /// The picture the TAA history holds, or `nil` when the last frame ran without TAA.
    private var accumulatedPicture: PictureState?

    // Draw only on changes (#303): what `draw(in:)` last drew, and where.
    private var drawnPicture: PictureState?
    private var drawnPresentation: UInt64 = 0
    private weak var drawnView: MTKView?
    private weak var drawnWindow: AnyObject?
    private var drawnBoundsSize: CGSize = .zero
    /// Frames the live view has drawn since its picture last changed.
    private var framesSincePictureChange = 0
    /// Whether the next frame would differ from this one with nothing changed: the TAA history
    /// is still filling, or the load governor has not settled on a tessellation factor.
    private(set) var isTemporalAccumulating = false
    private(set) var isGovernorSettling = false
    /// The governed factor of the last live frame, and for how many frames it has held.
    private var governedFactor: Float?
    private var framesAtGovernedFactor = 0
    /// Times `draw(in:)` was called and times it encoded and committed a frame; for tests.
    private(set) var liveDrawCalls = 0
    private(set) var liveFramesDrawn = 0
    /// Pauses the view of a `MetalViewportView` while its picture is still (#343).
    let stillness = StillViewPacer()

    // Environment map IBL
    private var environmentMapManager: EnvironmentMapManager?
    /// Heightfield bodies: GPU state, pipelines and per-frame tile plans.
    let heightfieldCache: HeightfieldRenderCache
    /// Body ID to heightfield handle for the bodies drawn this frame, so a pick resolves to its
    /// cell data when it is decoded.
    private var currentHeightfields: [String: Heightfield] = [:]

    private weak var controller: ViewportController?
    private var bodiesBinding: Binding<[ViewportBody]>

    /// Cached MTLBuffers keyed by body ID.
    private var bodyBufferCache: [String: BodyBuffers] = [:]
    /// Generation counter per body ID (detects geometry changes).
    ///
    /// A geometry-only cache key, deliberately `generation` and not `boundsKey`: the buffers are
    /// built from the body's value-type arrays, which cannot change in place. Bounds caches use
    /// `ViewportBody.boundsKey` (#237).
    private var bodyGeneration: [String: UInt64] = [:]
    /// `ViewportBody.triangleStylesGeneration` each cached `triangleStyleBuffer` was built from.
    private var bodyStyleGeneration: [String: UInt64] = [:]
    /// `ViewportBody.edgeColorsGeneration` each cached `edgeColorBuffer` was built from.
    private var bodyEdgeColorGeneration: [String: UInt64] = [:]

    /// Axis cylinders and the cached `.plane` grid-line buffer.
    private let gridAxisBuffers: GridAxisBuffers

    // MARK: - Picking

    /// Manages the RG32Uint pick ID texture the 1x pick pass renders into.
    private let pickTextureManager: PickTextureManager
    /// Shared-mode readback buffers for exact and region picks (issue #90).
    ///
    /// Each pick takes a buffer no other in-flight pick holds and returns it once its completion
    /// handler has read it, so overlapping picks never read each other's pixels (issue #184).
    /// Beyond 1 MB the pool keeps only the most recently returned buffer, so a burst of large
    /// overlapping region picks does not leave several full-screen readbacks allocated. Internal
    /// so tests can check reuse.
    lazy var pickReadbackPool = FrameBufferPool(device: device, maxRetainedBytes: 1 << 20)

    /// The pick pass of the last committed frame, encoded when a pick asks for it (#304).
    private struct FramePickPass {
        /// What that frame drew from: its bodies' buffers, uniforms, pick rules and arcs.
        let bodies: [PickPassBody]
        let frame: PickPassFrame
        /// Holds the arc buffers; a heightfield's plan holds its own.
        let arcLease: FrameBufferLease
        let width: Int
        let height: Int
        /// Whether the pick texture holds this pass.
        var isDrawn = false
    }
    /// `nil` before the first frame, and with picking disabled.
    private var framePickPass: FramePickPass?
    /// How many pick passes have been encoded; exposed for tests.
    private(set) var pickPassesEncoded = 0
    /// Maps objectIndex → bodyID, rebuilt each frame.
    private var currentIndexMap: [Int: String] = [:]
    /// Maps bodyID → PickLayer, rebuilt each frame.
    ///
    /// Routes GPU pick results to either `ViewportController.pickResult` or `widgetPickResult`.
    private var currentLayerMap: [String: PickLayer] = [:]

    /// Buffers for the per-frame adaptively-sampled analytic arc edges (issue #48): line
    /// segments and, with quad expansion, their quad strips.
    ///
    /// Written CPU-side each frame. Each frame takes buffers no earlier frame still has in flight
    /// and returns them when its command buffer completes, so the CPU never overwrites arc data
    /// the GPU is still drawing or picking from. Internal so tests can check reuse.
    lazy var arcBufferPool = FrameBufferPool(device: device)

    /// Drawable pixels per point, updated each live frame from the view.
    ///
    /// Scales the vertex pick sprite and the minimum edge pick width so pick footprints keep their
    /// size in points on Retina displays. Headless renders keep `1`.
    var pickContentScale: Float = 1

    /// Most recent drawable size in pixels, updated each frame.
    ///
    /// Lets the view layer derive the point→pixel scale without `UIScreen`/`NSScreen` (works on
    /// iOS / macOS / visionOS alike).
    public private(set) var lastDrawableSize: CGSize = .zero

    /// One-shot guard for the DEBUG "bodies have no tessellation data" warning, so the
    /// per-frame check can't log on every frame.
    private var didLogMissingTessellationData = false

    // MARK: - Initialization

    public init?(controller: ViewportController, bodies: Binding<[ViewportBody]>) {
        guard let device = MTLCreateSystemDefaultDevice(),
            let commandQueue = device.makeCommandQueue()
        else {
            return nil
        }

        self.device = device
        self.commandQueue = commandQueue
        self.controller = controller
        self.bodiesBinding = bodies

        // Clamp the requested MSAA count to one the device supports (#136 L2), using the same
        // mapping as OffscreenRenderer (#134). An unsupported count would otherwise fail pipeline
        // creation, `init` would return nil and MetalViewportView would show its fallback colour.
        let sampleCount = OffscreenRenderer.supportedSampleCount(
            controller.configuration.msaaSampleCount
        ) { device.supportsTextureSampleCount($0) }
        self.msaaSampleCount = sampleCount

        // Load shader library: the build-time default.metallib, else the bundled source.
        guard let library = RendererSharedSetup.loadLibrary(device: device) else { return nil }

        let vertexDesc = RendererSharedSetup.interleavedVertexDescriptor()
        let directVertexDesc = RendererSharedSetup.directMeshVertexDescriptor()

        let depthFormat: MTLPixelFormat = .depth32Float_stencil8

        // --- MSAA pipelines (color-only, no pick texture) ---

        guard
            let shadedPipeline = RendererSharedSetup.makeShadedPipelineState(
                device: device, library: library, sampleCount: sampleCount,
                depthFormat: depthFormat, vertexDescriptor: vertexDesc)
        else {
            return nil
        }
        self.shadedPipeline = shadedPipeline

        guard
            let directMeshPipeline = RendererSharedSetup.makeShadedPipelineState(
                device: device, library: library, sampleCount: sampleCount,
                depthFormat: depthFormat, vertexDescriptor: directVertexDesc)
        else {
            return nil
        }
        self.directMeshPipeline = directMeshPipeline

        guard
            let translucentShadedPipeline = RendererSharedSetup.makeShadedPipelineState(
                device: device, library: library, sampleCount: sampleCount,
                depthFormat: depthFormat, vertexDescriptor: vertexDesc, blending: .sourceOver),
            let translucentDirectMeshPipeline = RendererSharedSetup.makeShadedPipelineState(
                device: device, library: library, sampleCount: sampleCount,
                depthFormat: depthFormat, vertexDescriptor: directVertexDesc,
                blending: .sourceOver)
        else {
            return nil
        }
        self.translucentShadedPipeline = translucentShadedPipeline
        self.translucentDirectMeshPipeline = translucentDirectMeshPipeline

        guard
            let wireframePipeline = RendererSharedSetup.makeWireframePipelineState(
                device: device, library: library, sampleCount: sampleCount,
                depthFormat: depthFormat, vertexDescriptor: vertexDesc)
        else {
            return nil
        }
        self.wireframePipeline = wireframePipeline

        self.quadEdgePipeline = RendererSharedSetup.makeQuadEdgePipelineState(
            device: device, library: library, sampleCount: sampleCount,
            depthFormat: depthFormat,
            vertexDescriptor: RendererSharedSetup.quadEdgeVertexDescriptor())
        self.wireframeSegmentPipeline = RendererSharedSetup.makeWireframePipelineState(
            device: device, library: library, sampleCount: sampleCount,
            depthFormat: depthFormat, vertexDescriptor: vertexDesc,
            fragmentFunction: "wireframe_segment_fragment", label: "wireframe_segment")
        self.quadEdgeSegmentPipeline = RendererSharedSetup.makeQuadEdgePipelineState(
            device: device, library: library, sampleCount: sampleCount,
            depthFormat: depthFormat,
            vertexDescriptor: RendererSharedSetup.quadEdgeVertexDescriptor(),
            fragmentFunction: "quad_edge_segment_fragment", label: "quad_edge_segment")

        guard
            let gridPipeline = RendererSharedSetup.makeGridPipelineState(
                device: device, library: library, sampleCount: sampleCount,
                depthFormat: depthFormat)
        else {
            return nil
        }
        self.gridPipeline = gridPipeline

        guard
            let axisPipeline = RendererSharedSetup.makeAxisPipelineState(
                device: device, library: library, sampleCount: sampleCount,
                depthFormat: depthFormat)
        else {
            return nil
        }
        self.axisPipeline = axisPipeline

        // Skybox pipeline (MSAA, no vertex buffer: fullscreen triangle from vertex_id)
        self.skyboxPipeline = RendererSharedSetup.makeSkyboxPipelineState(
            device: device, library: library, sampleCount: sampleCount,
            depthFormat: depthFormat, label: "skybox")

        // Skybox depth state: depth test always, no depth write.
        // Drawn first; subsequent geometry overwrites via normal depth test.
        self.skyboxDepthState = RendererSharedSetup.makeDepthStencilState(
            device: device, compareFunction: .always, isDepthWriteEnabled: false)

        // --- 1x pick-only pipelines (RG32Uint, no MSAA), shared with OffscreenRenderer ---

        guard let basePickPipelines = PickPipelines(device: device, library: library) else {
            return nil
        }
        self.basePickPipelines = basePickPipelines

        self.visiblePointPipeline = RendererSharedSetup.makeVisiblePointPipelineState(
            device: device, library: library, sampleCount: sampleCount,
            depthFormat: depthFormat, label: "visible_point")

        // Depth-only pipeline (for SSAO depth pass: no color attachments)
        guard
            let depthOnlyPipeline = RendererSharedSetup.makeDepthOnlyPipelineState(
                device: device, library: library, vertexDescriptor: vertexDesc,
                label: "depth_only")
        else {
            return nil
        }
        self.depthOnlyPipeline = depthOnlyPipeline

        // Direct-mesh depth-only pipeline (Option A): same depth shaders, two-buffer descriptor.
        guard
            let depthOnlyDirectPipeline = RendererSharedSetup.makeDepthOnlyPipelineState(
                device: device, library: library, vertexDescriptor: directVertexDesc,
                label: "depth_only_direct")
        else {
            return nil
        }
        self.depthOnlyDirectPipeline = depthOnlyDirectPipeline

        // Shadow map pipeline (depth-only from light perspective)
        guard
            let shadowPipeline = RendererSharedSetup.makeShadowPipelineState(
                device: device, library: library, vertexDescriptor: vertexDesc,
                label: "shadow_map")
        else {
            return nil
        }
        self.shadowPipeline = shadowPipeline

        // Direct-mesh shadow pipeline (Option A): same shadow shaders, two-buffer descriptor.
        guard
            let shadowDirectPipeline = RendererSharedSetup.makeShadowPipelineState(
                device: device, library: library, vertexDescriptor: directVertexDesc,
                label: "shadow_map_direct")
        else {
            return nil
        }
        self.shadowDirectPipeline = shadowDirectPipeline
        self.shadowMapManager = ShadowMapManager(device: device)

        // Selection outline (MSAA, the dilated selection mask where stencil != 1) and the
        // single-sample selection-mask pipelines it reads (#209).
        guard
            let outlinePipeline = RendererSharedSetup.makeSelectionOutlinePipelineState(
                device: device, library: library, sampleCount: sampleCount,
                depthFormat: depthFormat, label: "selection_outline"),
            let selectionMaskPipelines = RendererSharedSetup.makeSelectionMaskPipelines(
                device: device, library: library)
        else {
            return nil
        }
        self.outlinePipeline = outlinePipeline
        self.selectionMaskPipelines = selectionMaskPipelines

        guard
            let stencilMaskPipeline = RendererSharedSetup.makeStencilMaskPipelineState(
                device: device, library: library, sampleCount: sampleCount,
                depthFormat: depthFormat, vertexDescriptor: vertexDesc,
                label: "selection_stencil_mask"),
            let stencilMaskDirectPipeline = RendererSharedSetup.makeStencilMaskPipelineState(
                device: device, library: library, sampleCount: sampleCount,
                depthFormat: depthFormat, vertexDescriptor: directVertexDesc,
                label: "selection_stencil_mask_direct")
        else {
            return nil
        }
        self.stencilMaskPipeline = stencilMaskPipeline
        self.stencilMaskDirectPipeline = stencilMaskDirectPipeline

        // Highlight pipeline (per-triangle style buffer; alpha-composite over base shading)
        guard
            let highlightPipeline = RendererSharedSetup.makeHighlightPipelineState(
                device: device, library: library, sampleCount: sampleCount,
                depthFormat: depthFormat, vertexDescriptor: vertexDesc,
                label: "triangle_highlight")
        else {
            return nil
        }
        self.highlightPipeline = highlightPipeline

        guard
            let highlightDirectPipeline = RendererSharedSetup.makeHighlightPipelineState(
                device: device, library: library, sampleCount: sampleCount,
                depthFormat: depthFormat, vertexDescriptor: directVertexDesc,
                label: "triangle_highlight_direct")
        else {
            return nil
        }
        self.highlightDirectPipeline = highlightDirectPipeline

        // --- Hardware tessellation pipelines (PN triangles) ---
        // Built through RendererSharedSetup, which OffscreenRenderer shares (#165).
        let quality = controller.configuration.renderingQuality

        if RendererSharedSetup.wantsTessellation(quality),
            let tessMgr = TessellationManager(device: device, library: library)
        {
            self.tessellationManager = tessMgr
            let maxTessFactor = TessellationManager.clampedMaxFactor(
                controller.configuration.tessellationMaxFactor)
            self.pipelineMaxTessFactor = maxTessFactor

            var diagErrors: [String] = []
            // Both or neither, so opaque and translucent bodies are drawn by the same path.
            do {
                let opaque = try RendererSharedSetup.makeTessellatedShadedPipelineState(
                    device: device, library: library, sampleCount: sampleCount,
                    depthFormat: depthFormat, maxFactor: maxTessFactor)
                let translucent = try RendererSharedSetup.makeTessellatedShadedPipelineState(
                    device: device, library: library, sampleCount: sampleCount,
                    depthFormat: depthFormat, maxFactor: maxTessFactor, blending: .sourceOver,
                    label: "tessellated_translucent")
                self.tessellatedShadedPipeline = opaque
                self.tessellatedTranslucentPipeline = translucent
            } catch {
                self.tessellatedShadedPipeline = nil
                self.tessellatedTranslucentPipeline = nil
                diagErrors.append("shaded: \(error.localizedDescription)")
            }
            do {
                self.tessellatedShadowPipeline =
                    try RendererSharedSetup.makeTessellatedShadowPipelineState(
                        device: device, library: library, maxFactor: maxTessFactor)
            } catch {
                self.tessellatedShadowPipeline = nil
                diagErrors.append("shadow: \(error.localizedDescription)")
            }
            do {
                self.tessellatedDepthOnlyPipeline =
                    try RendererSharedSetup.makeTessellatedDepthOnlyPipelineState(
                        device: device, library: library, maxFactor: maxTessFactor)
            } catch {
                self.tessellatedDepthOnlyPipeline = nil
                diagErrors.append("depth: \(error.localizedDescription)")
            }
            do {
                self.tessellatedPickPipeline =
                    try RendererSharedSetup.makeTessellatedPickPipelineState(
                        device: device, library: library, maxFactor: maxTessFactor)
            } catch {
                self.tessellatedPickPipeline = nil
                diagErrors.append("pick: \(error.localizedDescription)")
            }
            do {
                self.tessellatedHighlightPipeline =
                    try RendererSharedSetup.makeTessellatedHighlightPipelineState(
                        device: device, library: library, sampleCount: sampleCount,
                        depthFormat: depthFormat, maxFactor: maxTessFactor)
            } catch {
                self.tessellatedHighlightPipeline = nil
                diagErrors.append("highlight: \(error.localizedDescription)")
            }
            do {
                self.tessellatedStencilMaskPipeline =
                    try RendererSharedSetup.makeTessellatedStencilMaskPipelineState(
                        device: device, library: library, sampleCount: sampleCount,
                        depthFormat: depthFormat, maxFactor: maxTessFactor)
            } catch {
                self.tessellatedStencilMaskPipeline = nil
                diagErrors.append("stencil mask: \(error.localizedDescription)")
            }

            if let maskPipeline = try? RendererSharedSetup.makeTessellatedPipelineState(
                device: device, library: library, label: "selection_mask_tessellated",
                vertexFunction: "tessellated_depth_vertex",
                fragmentFunction: "selection_mask_fragment",
                colorPixelFormat: RendererSharedSetup.selectionMaskPixelFormat,
                depthPixelFormat: .invalid, maxFactor: maxTessFactor)
            {
                self.selectionMaskPipelines.tessellated = maskPipeline
            } else {
                diagErrors.append("selection mask: pipeline failed")
            }

            self.tessellationEnabled = tessellatedShadedPipeline != nil

            #if DEBUG
                let diagMsg: String
                if diagErrors.isEmpty {
                    diagMsg = """
                        OK: shaded=\(tessellatedShadedPipeline != nil) \
                        shadow=\(tessellatedShadowPipeline != nil) \
                        depth=\(tessellatedDepthOnlyPipeline != nil) \
                        pick=\(tessellatedPickPipeline != nil)
                        """
                } else {
                    diagMsg = "ERRORS:\n" + diagErrors.joined(separator: "\n")
                }
                NSLog("[ViewportRenderer] Tessellation: %@", diagMsg)
            #endif
        } else {
            self.tessellationManager = nil
            self.tessellatedShadedPipeline = nil
            self.tessellatedTranslucentPipeline = nil
            self.tessellatedShadowPipeline = nil
            self.tessellatedDepthOnlyPipeline = nil
            self.tessellatedPickPipeline = nil
            self.tessellatedHighlightPipeline = nil
            self.tessellatedStencilMaskPipeline = nil
            self.tessellationEnabled = false
            self.pipelineMaxTessFactor = 0
            #if DEBUG
                NSLog("[ViewportRenderer] Tessellation disabled")
            #endif
        }

        // --- Mesh shader pipelines (Apple9+ / M3+ / A17+) ---
        let supportsMeshShaders = device.supportsFamily(.apple9)
        // Mesh pipelines that failed to build, reported with the fallback below (#161).
        var meshPipelineErrors: [String] = []
        func meshPipeline(
            _ make: () throws -> MTLRenderPipelineState
        ) -> MTLRenderPipelineState? {
            do {
                return try make()
            } catch {
                meshPipelineErrors.append("\(error)")
                return nil
            }
        }
        if RendererSharedSetup.wantsMeshShaders(quality, device: device) {
            // Both or neither, as for the tessellated pair.
            let opaqueMesh = meshPipeline {
                try RendererSharedSetup.makeMeshShaderShadedPipelineState(
                    device: device, library: library, sampleCount: sampleCount,
                    depthFormat: depthFormat)
            }
            let translucentMesh = meshPipeline {
                try RendererSharedSetup.makeMeshShaderShadedPipelineState(
                    device: device, library: library, sampleCount: sampleCount,
                    depthFormat: depthFormat, blending: .sourceOver, label: "mesh_translucent")
            }
            let hasMeshPair = opaqueMesh != nil && translucentMesh != nil
            self.meshShaderShadedPipeline = hasMeshPair ? opaqueMesh : nil
            self.meshShaderTranslucentPipeline = hasMeshPair ? translucentMesh : nil
            // Both the shadow map (#162) and the SSAO/silhouette prepass honour section planes.
            self.meshShaderShadowPipeline = meshPipeline {
                try RendererSharedSetup.makeMeshShaderShadowPipelineState(
                    device: device, library: library)
            }
            self.meshShaderDepthOnlyPipeline = meshPipeline {
                try RendererSharedSetup.makeMeshShaderDepthOnlyPipelineState(
                    device: device, library: library)
            }
            self.meshShaderPickPipeline = meshPipeline {
                try RendererSharedSetup.makeMeshShaderPickPipelineState(
                    device: device, library: library)
            }
            // The highlight, stencil mask and selection mask follow the subdivided surface (#175).
            self.meshShaderHighlightPipeline = meshPipeline {
                try RendererSharedSetup.makeMeshShaderHighlightPipelineState(
                    device: device, library: library, sampleCount: sampleCount,
                    depthFormat: depthFormat)
            }
            self.meshShaderStencilMaskPipeline = meshPipeline {
                try RendererSharedSetup.makeMeshShaderStencilMaskPipelineState(
                    device: device, library: library, sampleCount: sampleCount,
                    depthFormat: depthFormat)
            }
            self.selectionMaskPipelines.mesh =
                RendererSharedSetup.makeMeshShaderSelectionMaskPipelineState(
                    device: device, library: library)
            // The mesh stage subdivides from the PN patches and per-frame factors, which
            // `tessellationManager` builds (#175).
            self.meshShadersEnabled = meshShaderShadedPipeline != nil && tessellationManager != nil
            #if DEBUG
                NSLog(
                    "[ViewportRenderer] Mesh shaders: %@",
                    meshShaderShadedPipeline != nil ? "enabled" : "FAILED")
            #endif
        } else {
            self.meshShaderShadedPipeline = nil
            self.meshShaderTranslucentPipeline = nil
            self.meshShaderShadowPipeline = nil
            self.meshShaderDepthOnlyPipeline = nil
            self.meshShaderPickPipeline = nil
            self.meshShaderHighlightPipeline = nil
            self.meshShaderStencilMaskPipeline = nil
            self.meshShadersEnabled = false
            #if DEBUG
                NSLog(
                    "[ViewportRenderer] Mesh shaders: skipped (supports=%d)",
                    device.supportsFamily(.apple9))
            #endif
        }

        // An explicit, one-time report when the requested quality can't run (#161): it used to
        // drop silently to a lower path. `effectiveRenderingQuality` exposes the result.
        if let reason = Self.renderingQualityFallbackReason(
            requested: quality,
            tessellationEnabled: tessellationEnabled,
            meshShadersEnabled: meshShadersEnabled,
            supportsMeshShaders: supportsMeshShaders,
            pipelineErrors: meshPipelineErrors)
        {
            NSLog("[ViewportRenderer] %@", reason)
        }

        // SSAO post-process pipeline (1x, renders to drawable).
        // Output goes directly to the MSAA resolve target (drawable), so sampleCount = 1,
        // and the fullscreen pass needs no depth attachment.
        self.ssaoPipeline = RendererSharedSetup.makeSSAOCompositePipelineState(
            device: device, library: library, label: "ssao_postprocess")
        self.ssaoOcclusionPipelines = RendererSharedSetup.makeSSAOOcclusionPipelines(
            device: device, library: library, labelPrefix: "viewport")

        // TAA resolve pipeline (1x fullscreen pass)
        self.taaPipeline = RendererSharedSetup.makePipelineState(
            device: device, label: "taa_resolve", library: library,
            vertexFunction: "fullscreen_vertex", fragmentFunction: "taa_resolve_fragment",
            colorPixelFormat: .bgra8Unorm, depthPixelFormat: .invalid)

        // Depth stencil state
        guard
            let depthState = RendererSharedSetup.makeDepthStencilState(
                device: device, compareFunction: .less, isDepthWriteEnabled: true)
        else {
            return nil
        }
        self.depthState = depthState

        // Stencil test state: only draw where stencil != reference (the outline ring)
        guard let stencilTestState = RendererSharedSetup.makeStencilTestState(device: device)
        else {
            return nil
        }
        self.stencilTestState = stencilTestState

        // Overlay depth state: always pass, no depth or stencil writes. Used for
        // RenderLayer.overlay bodies so they render on top of all geometry.
        guard
            let overlayDepthState = RendererSharedSetup.makeDepthStencilState(
                device: device, compareFunction: .always, isDepthWriteEnabled: false)
        else {
            return nil
        }
        self.overlayDepthState = overlayDepthState

        // .lessEqual + write disabled, for the highlight pass. Same geometry as
        // the shaded pass at the same positions; we want them to win the depth
        // tie without writing depth so subsequent passes aren't disturbed.
        guard
            let highlightDepthState = RendererSharedSetup.makeDepthStencilState(
                device: device, compareFunction: .lessEqual, isDepthWriteEnabled: false)
        else {
            return nil
        }
        self.highlightDepthState = highlightDepthState

        // .less + write disabled, for the transparent surface pass (issue #53).
        // Transparent bodies test against the opaque depth buffer (so they hide
        // behind opaque geometry) but don't write depth, so back-to-front sorted
        // translucent surfaces composite without occluding each other in depth.
        guard
            let transparentSurfaceDepthState = RendererSharedSetup.makeDepthStencilState(
                device: device, compareFunction: .less, isDepthWriteEnabled: false)
        else {
            return nil
        }
        self.transparentSurfaceDepthState = transparentSurfaceDepthState

        // Selection mask: the stencil reference over each selected body's whole silhouette, so
        // the outline pass is left with only the ring around it (#177).
        guard let selectionMaskState = RendererSharedSetup.makeStencilMarkState(device: device)
        else {
            return nil
        }
        self.selectionMaskState = selectionMaskState

        // Axis cylinders + grid-line cache.
        guard let gridAxisBuffers = GridAxisBuffers(device: device) else {
            return nil
        }
        self.gridAxisBuffers = gridAxisBuffers

        // Generate procedural matcap texture (256x256 RGBA8)
        guard let matcap = RendererSharedSetup.makeMatcapTexture(device: device) else {
            return nil
        }
        self.matcapTexture = matcap

        // Picking: texture manager (readback buffers come from `pickReadbackPool`)
        self.pickTextureManager = PickTextureManager(device: device)

        // Environment map manager (IBL)
        self.environmentMapManager = EnvironmentMapManager(device: device, library: library)
        self.heightfieldCache = HeightfieldRenderCache(device: device, library: library)

        super.init()

        // Lets the controller forward performRegionPick(pixelRect:completion:) (issue #90)
        // to this renderer without the controller extending its lifetime; see
        // ViewportController.attachedRenderer.
        controller.attachedRenderer = self
    }

    // MARK: - Public

    /// The Metal device, exposed for MTKView configuration.
    public var metalDevice: MTLDevice { device }

    /// The renderer's command queue, shared with the off-screen readback path.
    var renderCommandQueue: MTLCommandQueue { commandQueue }

    /// MSAA sample count every colour pipeline in this renderer was built for.
    ///
    /// Off-screen targets must match it, or the main pass fails validation.
    var pipelineSampleCount: Int { msaaSampleCount }

    /// Loads an equirectangular HDR image as the environment map for IBL.
    ///
    /// Legacy path; expects raw bytes with `Int32 width | Int32 height | RGBA32Float pixels`.
    public func loadEnvironmentMap(data: Data) {
        environmentMapManager?.loadEquirectangular(data: data, commandQueue: commandQueue)
        controller?.redrawSignal.raise()
    }

    /// Loads an HDR environment map from a file URL (Radiance `.hdr`).
    ///
    /// Throws on parse failure; on success, generates the prefiltered/irradiance/cube maps.
    public func loadEnvironmentMap(url: URL) throws {
        try environmentMapManager?.loadHDR(url: url, commandQueue: commandQueue)
        controller?.redrawSignal.raise()
    }

    /// Loads pre-decoded equirectangular RGBA32Float pixels into the IBL pipeline.
    public func loadEnvironmentMap(width: Int, height: Int, pixels: [Float]) {
        environmentMapManager?.loadEquirectangular(
            width: width, height: height, pixels: pixels, commandQueue: commandQueue)
        controller?.redrawSignal.raise()
    }

    /// Clears the current environment map.
    public func clearEnvironmentMap() {
        environmentMapManager?.clear()
        controller?.redrawSignal.raise()
    }

    /// The cached edge buffers for a body, or `nil` when it has none cached; for tests.
    ///
    /// Object identity shows what a mutation re-uploaded: `edgeColors` replaces only `colors`,
    /// and `edgeDrawRange` replaces nothing (#140).
    func cachedEdgeBuffers(for bodyID: String) -> (
        native: MTLBuffer?, quad: MTLBuffer?, colors: MTLBuffer?
    )? {
        guard let buffers = bodyBufferCache[bodyID] else { return nil }
        return (buffers.edgeVertexBuffer, buffers.quadEdgeVertexBuffer, buffers.edgeColorBuffer)
    }

    /// The cached mesh buffers for a body, or `nil` when it has none cached; for tests.
    ///
    /// Object identity of the vertex, normal and index buffers shows whether a mutation re-created
    /// them (#141).
    func cachedMeshBuffers(for bodyID: String) -> (
        vertex: MTLBuffer?, normal: MTLBuffer?, index: MTLBuffer?
    )? {
        guard let buffers = bodyBufferCache[bodyID] else { return nil }
        return (buffers.vertexBuffer, buffers.normalBuffer, buffers.indexBuffer)
    }

    /// Invalidates cached buffers so they are rebuilt on next draw.
    public func invalidateBuffers() {
        bodyBufferCache.removeAll()
        bodyGeneration.removeAll()
        controller?.redrawSignal.raise()
    }

    // MARK: - MTKViewDelegate

    nonisolated public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        // Handled in draw via drawable size
    }

    nonisolated public func draw(in view: MTKView) {
        MainActor.assumeIsolated {
            drawOnMainActor(in: view)
        }
    }

    // MARK: - Draw

    /// Ensures 1x resolved color + depth textures for SSAO input.
    private func ensureResolvedTextures(width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        guard width != resolvedWidth || height != resolvedHeight else { return }

        // 1x color texture that receives the MSAA resolve output
        let colorDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        colorDesc.usage = [.renderTarget, .shaderRead]
        colorDesc.storageMode = .private
        resolvedColorTexture = device.makeTexture(descriptor: colorDesc)

        // 1x depth texture for SSAO depth sampling
        let depthDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float,
            width: width,
            height: height,
            mipmapped: false
        )
        depthDesc.usage = [.renderTarget, .shaderRead]
        depthDesc.storageMode = .private
        resolvedDepthTexture = device.makeTexture(descriptor: depthDesc)

        resolvedWidth = width
        resolvedHeight = height
    }

    /// Ensures TAA history + output textures exist at the given size.
    private func ensureTAATextures(width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        if let existing = taaHistoryTexture, existing.width == width, existing.height == height {
            return
        }

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .private

        taaHistoryTexture = device.makeTexture(descriptor: desc)
        taaOutputTexture = device.makeTexture(descriptor: desc)
        taaFrameIndex = 0
    }

    /// Halton sequence value for sub-pixel jitter.
    private func halton(index: UInt32, base: UInt32) -> Float {
        var f: Float = 1.0
        var r: Float = 0.0
        var i = index
        while i > 0 {
            f /= Float(base)
            r += f * Float(i % base)
            i /= base
        }
        return r
    }

    /// Ensures the 1x depth texture for the pick pass matches the given size.
    private func ensurePickDepthTexture(width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        guard width != pickDepthWidth || height != pickDepthHeight else { return }

        pickDepthTexture = RendererSharedSetup.makePickDepthTexture(
            device: device, width: width, height: height)
        pickDepthWidth = width
        pickDepthHeight = height
    }

    /// The view came back to a window, which need not have kept its last frame (#303).
    func viewEnteredWindow() {
        controller?.redrawSignal.present()
    }

    /// Lets the renderer pause `view`, the one a `MetalViewportView` made, while it is still.
    func pausesWhenStill(_ view: MTKView) {
        stillness.attach(view: view, renderer: self, controller: controller)
    }

    /// The view or what it is asked to show may have changed, in a way no count records: its
    /// size, its scale, its clear colour, a SwiftUI update of the bodies.
    func viewMayHaveChanged() {
        stillness.requestCheck()
    }

    /// The shared contents of the bodies, which change without the binding being written.
    var inPlaceContents: [any InPlaceBodyContent] {
        bodiesBinding.wrappedValue.compactMap(\.inPlaceContent)
    }

    /// What one refresh of a view finds.
    private struct Refresh {
        var contentScale: Float
        /// Whether the view shows the picture a frame would be drawn from now.
        var isShown: Bool
        var presentation: UInt64
        /// Whether a frame is to be drawn (#303).
        var isDue: Bool
    }

    private func refresh(
        of view: MTKView, controller: ViewportController, comparingSettings: Bool = true
    ) -> Refresh {
        let contentScale =
            view.bounds.width > 0
            ? max(Float(view.drawableSize.width / view.bounds.width), 1) : pickContentScale
        let isShown =
            view === drawnView && view.window === drawnWindow
            && view.bounds.size == drawnBoundsSize
            && drawnPicture?.matches(
                revision: controller.redrawSignal.revision, settings: controller,
                bodies: bodiesBinding.wrappedValue, size: view.drawableSize,
                contentScale: contentScale,
                clearColor: view.clearColor, comparingSettings: comparingSettings) == true
        let presentation = controller.redrawSignal.presentation
        // Nothing to draw while the view shows this picture and the next frame would be the
        // same.
        let isDue =
            !(controller.drawsOnlyOnChanges && isShown && presentation == drawnPresentation
            && !isStillSettling)
        return Refresh(
            contentScale: contentScale, isShown: isShown, presentation: presentation, isDue: isDue)
    }

    /// Whether a refresh of `view` would draw a frame now: what a paused view is asked (#343).
    ///
    /// Pass `comparingSettings` false only when the controller has published no change since
    /// the settings last matched.
    func frameIsDue(in view: MTKView, comparingSettings: Bool = true) -> Bool {
        guard let controller else { return false }
        return refresh(of: view, controller: controller, comparingSettings: comparingSettings)
            .isDue
    }

    private func drawOnMainActor(in view: MTKView) {
        guard let controller = controller else { return }
        liveDrawCalls += 1
        let refresh = refresh(of: view, controller: controller)
        let (contentScale, isShown, presentation) = (
            refresh.contentScale, refresh.isShown, refresh.presentation
        )
        // Asked before the drawable is taken, so an idle view takes none (#303).
        guard refresh.isDue else {
            stillness.viewWasStill(view)
            return
        }
        stillness.viewDrew()

        guard let drawable = view.currentDrawable,
            let renderPassDescriptor = view.currentRenderPassDescriptor
        else { return }
        // Read before encoding: an edit made while the frame is encoded then draws once more.
        let picture = pictureState(
            size: view.drawableSize, contentScale: contentScale, clearColor: view.clearColor)
        pickContentScale = contentScale
        // A changed picture gives the load governor its settling time again.
        if !isShown { framesAtGovernedFactor = 0 }

        let framesPerSecond = view.preferredFramesPerSecond > 0 ? view.preferredFramesPerSecond : 60
        let committed = encodeFrame(
            into: FrameRenderTargets(
                mainPassDescriptor: renderPassDescriptor,
                finalColorTexture: drawable.texture,
                size: view.drawableSize,
                presentable: drawable,
                frameBudget: 1.0 / Double(framesPerSecond)
            ),
            picture: picture)
        // A frame that was not committed is tried again at the next refresh.
        guard committed else { return }
        framesSincePictureChange = isShown ? framesSincePictureChange + 1 : 0
        drawnPicture = picture
        drawnPresentation = presentation
        drawnView = view
        drawnWindow = view.window
        drawnBoundsSize = view.bounds.size
        liveFramesDrawn += 1
    }

    /// Whether frames are due although the picture has not changed.
    private var isStillSettling: Bool {
        isTemporalAccumulating
            || (isGovernorSettling
                && framesSincePictureChange < TessellationLoadGovernor.maximumSettlingFrames)
    }

    /// What a frame into a target of `size` pixels, cleared to `clearColor`, would be drawn from
    /// if it were encoded now.
    func pictureState(size: CGSize, contentScale: Float, clearColor: MTLClearColor) -> PictureState
    {
        PictureState(
            revision: controller?.redrawSignal.revision ?? 0, settings: controller,
            bodies: bodiesBinding.wrappedValue, size: size, contentScale: contentScale,
            clearColor: clearColor)
    }

    /// Encodes one complete frame (every pass `draw(in:)` runs) into `targets`.
    ///
    /// The live path and the off-screen path (`renderHeadless(...)`) both go through here, so the
    /// two can never drift apart in the way a parallel headless implementation would.
    ///
    /// `picture` is what the frame is drawn from, when the caller has already read it.
    ///
    /// - Returns: Whether the frame was committed.
    @discardableResult
    func encodeFrame(into targets: FrameRenderTargets, picture: PictureState? = nil) -> Bool {
        guard let controller = controller else { return false }
        let renderPassDescriptor = targets.mainPassDescriptor

        let drawableSize = targets.size
        lastDrawableSize = drawableSize
        let aspectRatio = Float(drawableSize.width / drawableSize.height)

        // The Low Power Mode response (#290) caps what a live frame draws, one with a frame
        // budget: off-screen frames are drawn as the host asked.
        let isLiveFrame = targets.frameBudget != nil
        lastFrameWasLive = isLiveFrame
        let powerSaving = isLiveFrame ? controller.activeLowPowerModeResponse : nil
        func allows(_ effect: LowPowerModeResponse.Effect) -> Bool {
            powerSaving?.disabledEffects.contains(effect) != true
        }
        // The live `renderingQuality`, the response's cap and the debug toggle, per frame.
        let refinement = surfaceRefinement(of: controller, under: powerSaving)

        // Scene-adaptive clip planes (issue #57): fit near/far to the visible
        // geometry so hyperbolic depth precision isn't crushed by a fixed
        // 0.01/10000 range. Uses the cached per-body AABB when the cache is current for the
        // body's generation; otherwise (the body's first frame, or new geometry not yet
        // re-uploaded by `ensureBuffers` further down) computes it from the body, so the frame
        // that first shows a body is fitted too, not drawn with the wide fallback (#157).
        // The shadow frustum below reuses these model bounds, before the grid/axes widen them
        // for the clip fit (issue #183).
        let modelBounds = RendererSharedSetup.sceneBounds(
            of: bodiesBinding.wrappedValue, localBounds: cachedLocalBounds(of:))
        let clearColor = renderPassDescriptor.colorAttachments[0].clearColor
        let gridAxisSettings = GridAxisSettings(
            controller: controller,
            sceneBounds: modelBounds,
            background: SIMD4<Float>(
                Float(clearColor.red), Float(clearColor.green), Float(clearColor.blue),
                Float(clearColor.alpha))
        )
        // An orthographic eye in front of the bodies, overlays and axes (#215). The controller of
        // a `MetalViewportView` already keeps it there with these same bounds, so this changes
        // nothing there; it covers a controller without a `sceneBoundsProvider`, and makes the
        // frame match `OffscreenRenderer`, which places the eye of the camera it is given.
        var cameraState = controller.cameraState
        if cameraState.isOrthographic {
            cameraState = cameraState.placingOrthographicEye(
                inFrontOf: RendererSharedSetup.orthographicEyeBounds(
                    modelBounds: modelBounds, bodies: bodiesBinding.wrappedValue,
                    settings: gridAxisSettings, showAxes: controller.showAxes,
                    cameraState: cameraState, localBounds: cachedLocalBounds(of:)))
        }
        let viewMatrix = cameraState.viewMatrix
        let sceneBounds = GridAxisGeometry.clipBounds(
            sceneBounds: modelBounds,
            settings: gridAxisSettings,
            cameraState: cameraState,
            showGrid: controller.showGrid,
            showAxes: controller.showAxes
        )
        let clip = cameraState.clipPlanes(
            sceneBounds: RendererSharedSetup.clipFitBounds(
                sceneBounds, includingOverlaysOf: bodiesBinding.wrappedValue,
                in: RendererSharedSetup.wideViewFrustum(
                    cameraState: cameraState, aspectRatio: aspectRatio),
                // Orthographic: cap overlays as the eye placement does (#215).
                capBasis: cameraState.isOrthographic
                    ? RendererSharedSetup.overlayCapBasis(
                        modelBounds: modelBounds, settings: gridAxisSettings,
                        showAxes: controller.showAxes, cameraState: cameraState) : nil,
                localBounds: cachedLocalBounds(of:)))
        // As depths from the controller's eye, which the measurement overlay projects from:
        // the frame's orthographic eye may sit further back along the line of sight (#215).
        let eyeShift = cameraState.distance - controller.cameraState.distance
        lastFrameClipPlanes = (clip.near - eyeShift, clip.far - eyeShift)

        var projMatrix = cameraState.projectionMatrix(
            aspectRatio: aspectRatio, near: clip.near, far: clip.far)

        // TAA / progressive accumulation: apply Halton(2,3) sub-pixel jitter to the
        // projection matrix so each frame rasterizes at a different sub-pixel offset.
        // Without this, the existing TAA resolve only softens; it doesn't supersample.
        // We must compute the jitter here (pre-draw) to use the same value in the
        // TAA resolve pass below.
        let taaWillRun =
            controller.enableTAA && allows(.temporalAntiAliasing) && taaPipeline != nil
        // The TAA history is of one picture. When anything it was drawn from has changed,
        // accumulation starts again, or the old picture would fade out over hundreds of frames
        // (#305). Decided before the jitter, so the frames after a change are the ones a new
        // viewport would draw.
        if taaWillRun {
            let current =
                picture
                ?? pictureState(
                    size: drawableSize, contentScale: pickContentScale, clearColor: clearColor)
            if current != accumulatedPicture || controller.isAnimating { taaFrameIndex = 0 }
            accumulatedPicture = current
        } else {
            accumulatedPicture = nil
        }
        let jitterPx: SIMD2<Float>
        if taaWillRun {
            let jx = halton(index: taaFrameIndex + 1, base: 2) - 0.5
            let jy = halton(index: taaFrameIndex + 1, base: 3) - 0.5
            jitterPx = SIMD2<Float>(jx, jy)
            // Convert pixel offset to NDC and bake into the projection matrix's column 2.
            // For both perspective and orthographic, this shifts the rasterized image
            // by (jx, jy) pixels post-projection.
            let w = Float(drawableSize.width)
            let h = Float(drawableSize.height)
            projMatrix.columns.2[0] += 2.0 * jx / w
            projMatrix.columns.2[1] += 2.0 * jy / h
        } else {
            jitterPx = .zero
        }

        let viewProjection = projMatrix * viewMatrix

        let lighting =
            powerSaving?.capped(controller.lightingConfiguration)
            ?? controller.lightingConfiguration

        let nearPlane: Float = clip.near
        let farPlane: Float = clip.far

        let useTessellation = refinement.tessellation
        let useMeshShaders = refinement.meshShaders

        // Shadow mapping: compute light VP matrix from key light direction
        let shadowEnabled = lighting.shadowsEnabled
        let lightVP: simd_float4x4
        if shadowEnabled {
            // The model bounds above: world space (issue #105), from the cached local boxes
            // rather than a per-frame vertex rescan, and without overlay bodies (issue #183).
            lightVP = RendererSharedSetup.lightViewProjection(
                lightDirection: lighting.keyLight.direction, sceneBounds: modelBounds)
        } else {
            lightVP = matrix_identity_float4x4
        }
        let edgeIntensity = controller.edgeIntensity
        let shadowParams = SIMD4<Float>(
            lighting.shadowBias,
            lighting.shadowIntensity,
            shadowEnabled ? 1.0 : 0.0,
            edgeIntensity
        )

        // Collect active clip planes (up to 4)
        let (clipPlaneVecs, clipPlaneCount) = RendererSharedSetup.packClipPlanes(
            controller.clipPlanes)

        let shadowParams2 = SIMD4<Float>(
            lighting.shadowLightSize,
            lighting.shadowSearchRadius,
            controller.debugDisableCurvature ? 1.0 : 0.0,
            0
        )

        // Auto-load (or clear) the environment named by lighting.environmentMapURL/Data.
        environmentMapManager?.sync(with: lighting, commandQueue: commandQueue)
        let hasEnvMap: Float = (environmentMapManager?.hasEnvironmentMap ?? false) ? 1.0 : 0.0
        let iblParams = SIMD4<Float>(
            lighting.environmentIntensity,
            lighting.environmentRotationY,
            lighting.backgroundExposure,
            hasEnvMap
        )

        let displayMode = controller.displayMode
        // The frame's scene uniforms, built once (#336): every pass draws from a copy of this
        // value and sets what differs for it, as `modelMatrix` per body. Reading the controller's
        // settings again for each body in each pass took close to half of this function's CPU
        // time with 1,000 bodies.
        let frameUniforms = Uniforms(
            viewProjection: viewProjection,
            viewMatrix: viewMatrix,
            // Parallel view vectors in orthographic (#215).
            cameraPosition: RendererSharedSetup.shadingEyePosition(
                of: cameraState, orthographic: cameraState.isOrthographic),
            nearPlane: nearPlane,
            farPlane: farPlane,
            lighting: lighting,
            lightViewProjection: lightVP,
            shadowParams: shadowParams,
            shadowParams2: shadowParams2,
            iblParams: iblParams,
            clipPlanes: clipPlaneVecs,
            clipPlaneCount: clipPlaneCount,
            unlit: displayMode == .unlit,
            flatShading: !displayMode.usesSmoothShading,
            viewportSize: SIMD2(Float(drawableSize.width), Float(drawableSize.height)),
            selectionTint: controller.selectionTint,
            hoverTint: controller.hoverTint
        )
        // Quad-expanded edges (body edges, arcs, overlay edges) and their pick footprints.
        let frameEdgeConfig = controller.edgeLineConfiguration
        let edgeViewportSize = SIMD2<Float>(Float(drawableSize.width), Float(drawableSize.height))

        let bodies = bodiesBinding.wrappedValue
        let xrayOpacity = controller.xrayOpacity

        // Build index map for picking: objectIndex → bodyID
        var indexMap: [Int: String] = [:]
        var layerMap: [String: PickLayer] = [:]
        var objectIndex: UInt32 = 0

        // Ensure buffers for all visible bodies, and resolve each body's buffers +
        // stable pick index ONCE per frame (issue #42 part 3). The main draw pass
        // iterates this list instead of re-filtering `bodies` and re-hashing the
        // String-keyed `bodyBufferCache[body.id]` every pass.
        var frameVisibleBodies: [(body: ViewportBody, buffers: BodyBuffers, objectIndex: UInt32)] =
            []
        frameVisibleBodies.reserveCapacity(bodies.count)
        for body in bodies where body.isVisible {
            ensureBuffers(for: body)
            indexMap[Int(objectIndex)] = body.id
            layerMap[body.id] = body.pickLayer
            if let bufs = bodyBufferCache[body.id] {
                frameVisibleBodies.append((body, bufs, objectIndex))
            }
            objectIndex += 1
        }
        currentIndexMap = indexMap
        currentLayerMap = layerMap

        // Per-body frustum culling (issue #42): off-screen bodies are skipped
        // inline in the main pass below, using the cached local AABB, with no per-frame
        // Set / extra String hashing. The shadow pass is intentionally not
        // camera-culled (off-screen casters can shadow visible geometry); bodies
        // with no bounds are never culled.
        let cullFrustum: Frustum? =
            controller.configuration.enableFrustumCulling
            ? Frustum(viewProjection: viewProjection)
            : nil

        // The silhouette settings are live (#288): read from the controller once for the frame, so
        // the gate below and the composite parameters further down cannot see different values.
        let silhouettesEnabled = controller.enableSilhouettes && allows(.silhouettes)
        let silhouetteThickness = controller.silhouetteThickness
        let silhouetteIntensity = controller.silhouetteIntensity
        let dofEnabled = controller.enableDepthOfField && allows(.depthOfField)
        // One composite pass draws SSAO, silhouettes and depth of field, so any of the three runs
        // it (#295). Unlit mode bypasses it entirely (issue #77). Tone mapping no longer lives in
        // that pass; `shaded_fragment` applies it to lit surfaces on every frame and skips it for
        // unlit bodies.
        let compositeEnabled =
            (lighting.enableSSAO || silhouettesEnabled || dofEnabled) && ssaoPipeline != nil
            && displayMode.showsSurfaces && displayMode != .unlit
        let taaEnabled = taaWillRun
        let w = Int(drawableSize.width)
        let h = Int(drawableSize.height)

        if compositeEnabled || taaEnabled {
            ensureResolvedTextures(width: w, height: h)
        }
        if taaEnabled {
            ensureTAATextures(width: w, height: h)
        }

        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return false }

        // Heightfields: upload the tiles edited since the last frame, then choose each body's
        // levels of detail for this camera.
        let heightfieldEntries = heightfieldCache.prepare(
            bodies: bodies, commandBuffer: commandBuffer, view: viewMatrix,
            projection: projMatrix, viewportHeight: Float(h),
            meshCellPixels: controller.configuration.heightfieldMeshCellPixels,
            latticePixels: HeightfieldDrawSet.plansLattice(in: displayMode)
                ? controller.configuration.heightfieldLatticePixels : nil,
            clipPlanes: RendererSharedSetup.activeClipPlanes(clipPlaneVecs, count: clipPlaneCount),
            shadow: shadowEnabled
                ? HeightfieldShadowView(
                    lightViewProjection: lightVP, lightDirection: lighting.keyLight.direction,
                    mapSize: lighting.shadowMapSize, reach: modelBounds?.diagonalLength ?? 0,
                    sceneBounds: modelBounds)
                : nil)
        currentHeightfields = Dictionary(
            heightfieldEntries.map { ($0.body.id, $0.state.field) }, uniquingKeysWith: { $1 })

        // =========================================================
        // Pre-pass: Update tessellation factors (per-frame, camera-dependent)
        // =========================================================
        // The load governor keeps its state only while it is choosing the factor, and starts
        // afresh when a Low Power Mode response ends, so the full factor comes back at once.
        var isGoverned = false
        if useTessellation || useMeshShaders, !controller.adaptiveTessellation,
            case .loadAdaptive = controller.uniformTessellationFactor
        {
            isGoverned = true
        }
        let responseEnded = isLiveFrame && lastLiveFrameWasCapped && powerSaving == nil
        if isLiveFrame { lastLiveFrameWasCapped = powerSaving != nil }
        if !isGoverned || responseEnded { resetTessellationGovernor() }
        if !useTessellation && !useMeshShaders { lastUniformTessellationFactor = nil }
        isGovernorSettling = false

        // The mesh stage subdivides its triangles by the same factors (#175).
        if useTessellation || useMeshShaders, let tessMgr = tessellationManager {
            let (tessBufferList, nonTessBodyCount) = tessellationFactorBatch(for: bodies)
            // One-time diagnostic log, guarded so it can't repeat every frame.
            #if DEBUG
                if tessBufferList.isEmpty, nonTessBodyCount > 0, !didLogMissingTessellationData {
                    didLogMissingTessellationData = true
                    NSLog(
                        "[ViewportRenderer] WARNING: %d bodies have no tessellation data",
                        nonTessBodyCount)
                }
            #endif
            if !tessBufferList.isEmpty,
                let computeEncoder = commandBuffer.makeComputeCommandEncoder()
            {
                let maxFactor = RendererSharedBuffers.cappedMaxTessellationFactor(
                    requested: controller.tessellationMaxFactor,
                    pipelineMaxFactor: pipelineMaxTessFactor)
                let factorCap = powerSaving?.tessellationFactorCap ?? .infinity
                let adaptive = controller.adaptiveTessellation
                var factor = min(maxFactor, factorCap)
                if adaptive {
                    lastUniformTessellationFactor = nil
                } else {
                    factor = uniformTessellationFactor(
                        controller: controller, maxFactor: maxFactor, factorCap: factorCap,
                        frameBudget: targets.frameBudget, commandBuffer: commandBuffer)
                    // The factor shapes the surface but is no part of PictureState, so a step of
                    // the governor starts the TAA history again here (#305). Not past the
                    // settling cap, so that a factor that never holds cannot keep the view
                    // drawing.
                    if let previous = lastUniformTessellationFactor, factor != previous,
                        framesSincePictureChange < TessellationLoadGovernor.maximumSettlingFrames
                    {
                        taaFrameIndex = 0
                    }
                    lastUniformTessellationFactor = factor
                    if isGoverned {
                        // The governor moves the factor over many frames, so they must go on
                        // being drawn until it holds or reaches its maximum.
                        framesAtGovernedFactor =
                            factor == governedFactor ? framesAtGovernedFactor + 1 : 0
                        governedFactor = factor
                        isGovernorSettling =
                            factor < min(maxFactor, factorCap)
                            && framesAtGovernedFactor < TessellationLoadGovernor.settledFrames
                    }
                }
                tessMgr.updateTessFactors(
                    tessBuffers: tessBufferList,
                    viewProjectionMatrix: viewProjection,
                    viewportSize: SIMD2<Float>(Float(w), Float(h)),
                    adaptive: adaptive,
                    maxFactor: factor,
                    encoder: computeEncoder
                )
                computeEncoder.endEncoding()
            }
        }

        // =========================================================
        // Pass 0: Shadow map (if enabled)
        // =========================================================
        if shadowEnabled {
            let mapSize = lighting.shadowMapSize
            shadowMapManager.ensureSize(mapSize)

            if let shadowTex = shadowMapManager.texture {
                let shadowPass = MTLRenderPassDescriptor()
                shadowPass.depthAttachment.texture = shadowTex
                shadowPass.depthAttachment.loadAction = .clear
                shadowPass.depthAttachment.storeAction = .store
                shadowPass.depthAttachment.clearDepth = 1.0

                if let shadowEncoder = commandBuffer.makeRenderCommandEncoder(
                    descriptor: shadowPass)
                {
                    shadowEncoder.setDepthStencilState(depthState)
                    // No culling (#209): a closed body's light-facing side is nearer the light
                    // and wins the depth test anyway, while an open sheet casts a shadow
                    // whichever way it faces. The old `.front` cull (with Metal's default
                    // clockwise front faces and counter-clockwise meshes) dropped the faces
                    // turned away from the light, so a sheet facing away cast none, and a
                    // mirroring transform, which reverses the winding, flipped which side drew.
                    shadowEncoder.setCullMode(.none)
                    shadowEncoder.setDepthBias(0.01, slopeScale: 1.5, clamp: 0.02)
                    // shadow_clip_fragment reads the section clip planes from the scene uniforms,
                    // so clipped-away geometry casts no shadow (#162).
                    var shadowClipUniforms = frameUniforms
                    shadowEncoder.setFragmentBytes(
                        &shadowClipUniforms, length: MemoryLayout<Uniforms>.size, index: 1)

                    // Heightfield surfaces cast shadows too.
                    if !heightfieldEntries.isEmpty,
                        let heightfieldShadow = heightfieldCache.shadowPipelineState()
                    {
                        for entry in heightfieldEntries where entry.body.renderLayer == .geometry {
                            guard let draw = entry.shadowDraw else { continue }
                            var shadowUniforms = ShadowUniformsSwift(
                                lightViewProjectionMatrix: lightVP,
                                modelMatrix: entry.body.transform)
                            draw.encodeShadow(
                                encoder: shadowEncoder, pipeline: heightfieldShadow,
                                uniforms: &shadowUniforms)
                        }
                    }

                    for body in bodies where body.isVisible {
                        guard let buffers = bodyBufferCache[body.id] else { continue }
                        // Overlay bodies don't cast shadows: they are UI affordances.
                        if body.renderLayer == .overlay { continue }
                        // Direct-mesh bodies cast shadows via shadowDirectPipeline (handled in the
                        // standard draw branch below), so they are NOT excluded here.
                        let hasMesh =
                            buffers.vertexBuffer != nil && buffers.indexBuffer != nil
                            && buffers.indexCount > 0

                        if hasMesh, let vb = buffers.vertexBuffer, let ib = buffers.indexBuffer {
                            var shadowUniforms = ShadowUniformsSwift(
                                lightViewProjectionMatrix: lightVP,
                                modelMatrix: body.transform
                            )

                            if useMeshShaders, let ml = buffers.meshlets,
                                let msPipeline = meshShaderShadowPipeline
                            {
                                RendererSharedSetup.encodeMeshletDraw(
                                    encoder: shadowEncoder, pipeline: msPipeline, meshlets: ml,
                                    uniforms: &shadowUniforms)
                            } else if useTessellation, let tess = buffers.tessellation,
                                let tessPipeline = tessellatedShadowPipeline
                            {
                                RendererSharedSetup.encodeTessellatedDraw(
                                    encoder: shadowEncoder, pipeline: tessPipeline,
                                    tessellation: tess, uniforms: &shadowUniforms)
                            } else {
                                if let nb = buffers.normalBuffer {
                                    // Direct-mesh body (Option A): position@0 + normal@2.
                                    shadowEncoder.setRenderPipelineState(shadowDirectPipeline)
                                    shadowEncoder.setVertexBuffer(vb, offset: 0, index: 0)
                                    shadowEncoder.setVertexBuffer(nb, offset: 0, index: 2)
                                } else {
                                    shadowEncoder.setRenderPipelineState(shadowPipeline)
                                    shadowEncoder.setVertexBuffer(vb, offset: 0, index: 0)
                                }
                                shadowEncoder.setVertexBytes(
                                    &shadowUniforms, length: MemoryLayout<ShadowUniformsSwift>.size,
                                    index: 1)
                                shadowEncoder.drawIndexedPrimitives(
                                    type: .triangle,
                                    indexCount: buffers.indexCount,
                                    indexType: .uint32,
                                    indexBuffer: ib,
                                    indexBufferOffset: 0
                                )
                            }
                        }
                    }
                    shadowEncoder.endEncoding()
                }
            }
        }

        // =========================================================
        // Pass 0.5: Selection mask (#209)
        // =========================================================
        // The selected and hovered geometry bodies rasterised, without a depth test, into a
        // single-sample mask the outline pass (4. below) dilates in screen space.
        let selectedIDs = controller.selectedBodyIDs
        let hoveredID = controller.hoveredBodyID
        var selectionMaskDraws: [SelectionMaskDraw] = []
        for (body, buffers, _) in frameVisibleBodies
        where body.renderLayer == .geometry && body.primitiveKind != .point
            && (selectedIDs.contains(body.id) || hoveredID == body.id)
        {
            guard let vb = buffers.vertexBuffer, let ib = buffers.indexBuffer,
                buffers.indexCount > 0
            else { continue }
            let patches = drawnPatches(
                of: buffers, useMeshShaders: useMeshShaders, useTessellation: useTessellation)
            let meshlets = drawnMeshlets(of: buffers, useMeshShaders: useMeshShaders)
            selectionMaskDraws.append(
                SelectionMaskDraw(
                    code: selectedIDs.contains(body.id)
                        ? SelectionMaskCode.selected : SelectionMaskCode.hovered,
                    modelMatrix: body.transform, vertexBuffer: vb,
                    normalBuffer: buffers.normalBuffer, indexBuffer: ib,
                    indexCount: buffers.indexCount, patches: patches, meshlets: meshlets,
                    worldBounds: SelectionMaskDraw.worldBounds(
                        local: buffers.localBoundingBox, transform: body.transform,
                        tessellated: patches != nil || meshlets != nil)))
        }
        // Selected and hovered heightfields are masked through their own pipeline.
        var heightfieldMaskDraws: [HeightfieldMaskDraw] = []
        for entry in heightfieldEntries
        where entry.body.renderLayer == .geometry
            && (selectedIDs.contains(entry.body.id) || hoveredID == entry.body.id)
        {
            heightfieldMaskDraws.append(
                HeightfieldMaskDraw(
                    code: selectedIDs.contains(entry.body.id)
                        ? SelectionMaskCode.selected : SelectionMaskCode.hovered,
                    modelMatrix: entry.body.transform, draw: entry.draw,
                    worldBounds: entry.body.boundingBox?.transformed(by: entry.body.transform)))
        }
        let outlineParams = RendererSharedSetup.selectionOutlineParams(
            selected: controller.selectionOutline,
            hovered: controller.hoverOutline)
        let outlineScissor = RendererSharedSetup.selectionOutlineScissor(
            bounds: selectionMaskDraws.map(\.worldBounds) + heightfieldMaskDraws.map(\.worldBounds),
            viewProjection: viewProjection,
            size: SIMD2(w, h), margin: max(outlineParams.selected.w, outlineParams.hovered.w))
        var outlineMask: MTLTexture?
        if !selectionMaskDraws.isEmpty || !heightfieldMaskDraws.isEmpty, outlineScissor != nil,
            let mask = RendererSharedSetup.selectionMaskTexture(
                device: device, width: w, height: h, reusing: selectionMaskTexture)
        {
            selectionMaskTexture = mask
            RendererSharedSetup.encodeSelectionMaskPass(
                commandBuffer: commandBuffer, mask: mask, draws: selectionMaskDraws,
                pipelines: selectionMaskPipelines, uniforms: frameUniforms,
                heightfieldDraws: heightfieldMaskDraws,
                heightfieldPipeline: heightfieldMaskDraws.isEmpty
                    ? nil : heightfieldCache.selectionMaskPipelineState())
            outlineMask = mask
        }

        // =========================================================
        // Pass 1: Main MSAA render (color-only, no pick texture)
        // =========================================================
        renderPassDescriptor.colorAttachments[1].texture = nil

        // When the composite or TAA runs, redirect MSAA resolve to our intermediate texture
        if compositeEnabled || taaEnabled, let resolvedColor = resolvedColorTexture {
            if msaaSampleCount > 1 {
                renderPassDescriptor.colorAttachments[0].resolveTexture = resolvedColor
            } else {
                // No MSAA: render directly to resolved color texture
                renderPassDescriptor.colorAttachments[0].texture = resolvedColor
            }
        }

        guard
            let mainEncoder = commandBuffer.makeRenderCommandEncoder(
                descriptor: renderPassDescriptor)
        else { return false }
        mainEncoder.setDepthStencilState(depthState)

        // 0. Draw skybox background (HDR cubemap), if enabled.
        if lighting.drawBackground,
            let envMgr = environmentMapManager,
            let cubeMap = envMgr.cubeMap,
            let skyPipeline = skyboxPipeline,
            let skyDepth = skyboxDepthState
        {
            RendererSharedSetup.encodeSkybox(
                encoder: mainEncoder, pipeline: skyPipeline, depthState: skyDepth,
                view: viewMatrix, projection: projMatrix, lighting: lighting, cubeMap: cubeMap)
            mainEncoder.setDepthStencilState(depthState)
        }

        // 1. Draw grid
        if controller.showGrid {
            RendererSharedSetup.encodeGrid(
                encoder: mainEncoder,
                dotPipeline: gridPipeline,
                linePipeline: axisPipeline,
                fillDepthState: transparentSurfaceDepthState,
                depthState: depthState,
                buffers: gridAxisBuffers,
                viewProjection: viewProjection,
                cameraState: cameraState,
                orthographic: cameraState.isOrthographic,
                settings: gridAxisSettings
            )
        }

        // 2. Draw axes
        if controller.showAxes {
            RendererSharedSetup.encodeAxes(
                encoder: mainEncoder,
                pipeline: axisPipeline,
                buffers: gridAxisBuffers,
                viewProjection: viewProjection,
                cameraState: cameraState,
                settings: gridAxisSettings
            )
        }

        // 3. Draw bodies
        // Transparent surfaces (issue #53) are deferred to a sorted back-to-front
        // pass after the opaque bodies, so they composite correctly.
        var transparentDraws: [(body: ViewportBody, buffers: BodyBuffers, objectIndex: UInt32)] = []
        for (body, buffers, bodyObjectIndex) in frameVisibleBodies {
            // Frustum-cull off-screen geometry inline using the cached local AABB.
            // Pick IDs stay stable: bodyObjectIndex was assigned over all visible
            // bodies, independent of culling.
            if let cullFrustum, body.renderLayer == .geometry,
                let localBox = buffers.localBoundingBox,
                !cullFrustum.intersects(localBox.transformed(by: body.transform))
            {
                continue
            }
            // Overlay bodies are drawn after the selection outline, in their own pass.
            if body.renderLayer == .overlay { continue }
            // Point-cloud bodies are drawn in the dedicated visible-point pass
            // below: skip the mesh + wireframe paths so a `.point` body that
            // happens to also carry stray vertexData/edges doesn't double-draw.
            if body.primitiveKind == .point { continue }
            // Translucent geometry bodies' surfaces are deferred to the sorted transparent
            // pass below (a body with edges only, no mesh, is unaffected). Their edges still
            // draw here, so a translucent body keeps its edges, and `.xray` (which makes every
            // surface translucent) has them.
            let defersSurface =
                body.renderLayer == .geometry
                && buffers.vertexBuffer != nil && buffers.indexCount > 0
                && displayMode.surfaceOpacity(
                    forMaterialOpacity: body.effectiveMaterial.opacity, xrayOpacity: xrayOpacity)
                    < 1.0
            if defersSurface {
                transparentDraws.append((body, buffers, bodyObjectIndex))
            }

            var uniforms = frameUniforms
            uniforms.modelMatrix = body.transform

            let selState: UInt32 =
                selectedIDs.contains(body.id) ? 1 : (hoveredID == body.id ? 2 : 0)
            var bodyUniforms = BodyUniforms(
                body: body, objectIndex: bodyObjectIndex, isSelected: selState)

            // Main opaque pass: direct-mesh bodies ARE rendered here (encodeShadedSurface picks
            // the directMeshPipeline when normalBuffer is set). The shadow / pick / depth / overlay
            // passes above & below now route direct bodies through their own *Direct pipelines
            // (two-buffer descriptor: position@0 / normal@2) rather than skipping them.
            let hasMesh =
                buffers.vertexBuffer != nil && buffers.indexBuffer != nil && buffers.indexCount > 0
            let hasEdges = buffers.edgeVertexBuffer != nil && buffers.edgeVertexCount > 0

            // Shaded pass (mesh bodies only)
            if displayMode.showsSurfaces, hasMesh, !defersSurface {
                mainEncoder.setDepthStencilState(depthState)

                // Set shared fragment state (same for tessellated and non-tessellated)
                mainEncoder.setFragmentBytes(
                    &uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                mainEncoder.setFragmentBytes(
                    &bodyUniforms, length: MemoryLayout<BodyUniforms>.size, index: 2)
                mainEncoder.setFragmentTexture(matcapTexture, index: 0)
                if shadowEnabled, let shadowTex = shadowMapManager.texture {
                    mainEncoder.setFragmentTexture(shadowTex, index: 1)
                }
                if let envMgr = environmentMapManager, envMgr.hasEnvironmentMap {
                    if let spec = envMgr.prefilteredSpecularMap {
                        mainEncoder.setFragmentTexture(spec, index: 2)
                    }
                    if let diff = envMgr.irradianceMap {
                        mainEncoder.setFragmentTexture(diff, index: 3)
                    }
                    if let brdf = envMgr.brdfLUT { mainEncoder.setFragmentTexture(brdf, index: 4) }
                }

                encodeShadedSurface(
                    mainEncoder, buffers: buffers, vertexColorMode: body.vertexColorMode,
                    vertexColorSpace: body.vertexColorSpace, uniforms: &uniforms,
                    alpha: bodyUniforms.color.w, useMeshShaders: useMeshShaders,
                    useTessellation: useTessellation)

                // Per-triangle highlights (issue #25) straight over the surface they style, so
                // they composite before the translucent pass rather than over it (#171).
                if buffers.triangleStyleBuffer != nil {
                    mainEncoder.setDepthStencilState(highlightDepthState)
                    encodeTriangleHighlight(
                        mainEncoder, buffers: buffers, uniforms: &uniforms,
                        patches: drawnPatches(
                            of: buffers, useMeshShaders: useMeshShaders,
                            useTessellation: useTessellation),
                        overMeshletSurface: drawsMeshShaded(
                            buffers, useMeshShaders: useMeshShaders))
                    mainEncoder.setDepthStencilState(depthState)
                }
            }

            // Wireframe/edge pass
            let shouldDrawEdges = hasEdges && (displayMode.showsEdges || !hasMesh)
            // The slice of edge segments to draw (`edgeDrawRange`, #140); empty draws none.
            let edgeSegments = EdgeSegmentStyle.drawnRange(
                body.edgeDrawRange, segmentCount: buffers.edgePrimitiveCount)
            if shouldDrawEdges, !edgeSegments.isEmpty, let edgeVB = buffers.edgeVertexBuffer {
                // For edge-only bodies, signal the shader to use the body color directly
                // instead of contrast-adaptive edge color (metallic = -1 sentinel)
                var edgeBodyUniforms = bodyUniforms
                if !hasMesh {
                    edgeBodyUniforms.metallic = -1.0
                }

                // The frame's one read of the style, as the arcs, overlay edges and lattice take.
                let edgeConfig = frameEdgeConfig
                let useQuadExpansion = edgeConfig.useQuadExpansion

                if useQuadExpansion,
                    let quadPipeline = quadEdgePipeline,
                    let quadEdgeVB = buffers.quadEdgeVertexBuffer
                {
                    // Quad-expanded pipeline: variable width + dash patterns
                    var edgeUniforms = EdgeUniforms(
                        uniforms: uniforms, configuration: edgeConfig,
                        viewportSize: edgeViewportSize)
                    EdgeSegmentStyle.setPipeline(
                        mainEncoder, plain: quadPipeline, segmentVariant: quadEdgeSegmentPipeline,
                        colors: buffers.edgeColorBuffer, firstSegment: edgeSegments.lowerBound,
                        colorSpace: body.edgeColorSpace)
                    mainEncoder.setVertexBuffer(quadEdgeVB, offset: 0, index: 0)
                    mainEncoder.setVertexBytes(
                        &edgeUniforms,
                        length: MemoryLayout<EdgeUniforms>.size,
                        index: 1)
                    mainEncoder.setFragmentBytes(
                        &edgeUniforms,
                        length: MemoryLayout<EdgeUniforms>.size,
                        index: 1)
                    mainEncoder.setFragmentBytes(
                        &edgeBodyUniforms, length: MemoryLayout<BodyUniforms>.size, index: 2)
                    // The CPU buffer already contains the six-vertex triangle strip per segment.
                    let slice = EdgeSegmentStyle.quadVertexSlice(edgeSegments)
                    mainEncoder.drawPrimitives(
                        type: .triangleStrip,
                        vertexStart: slice.start,
                        vertexCount: slice.count)
                } else {
                    // Native Metal line pipeline (backward compatible)
                    EdgeSegmentStyle.setPipeline(
                        mainEncoder, plain: wireframePipeline,
                        segmentVariant: wireframeSegmentPipeline,
                        colors: buffers.edgeColorBuffer, firstSegment: edgeSegments.lowerBound,
                        colorSpace: body.edgeColorSpace)
                    mainEncoder.setVertexBuffer(edgeVB, offset: 0, index: 0)
                    mainEncoder.setVertexBytes(
                        &uniforms,
                        length: MemoryLayout<Uniforms>.size,
                        index: 1)
                    mainEncoder.setFragmentBytes(
                        &uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                    mainEncoder.setFragmentBytes(
                        &edgeBodyUniforms, length: MemoryLayout<BodyUniforms>.size, index: 2)
                    let slice = EdgeSegmentStyle.nativeVertexSlice(edgeSegments)
                    mainEncoder.drawPrimitives(
                        type: .line, vertexStart: slice.start, vertexCount: slice.count)
                }
            }
        }

        // 3.25 Heightfield surfaces: one instanced draw per level of detail present. A
        // translucent field (`opacity < 1`, or `.xray`) joins the sorted transparent pass below.
        var translucentHeightfields: [HeightfieldRenderCache.Entry] = []
        let heightfieldPipelines =
            heightfieldEntries.isEmpty
            ? nil
            : heightfieldCache.pipelines(
                sampleCount: msaaSampleCount, depthFormat: .depth32Float_stencil8)
        if displayMode.showsSurfaces, let heightfieldPipelines {
            for entry in heightfieldEntries where entry.body.renderLayer == .geometry {
                let body = entry.body
                if displayMode.surfaceOpacity(
                    forMaterialOpacity: body.effectiveMaterial.opacity, xrayOpacity: xrayOpacity)
                    < 1.0
                {
                    translucentHeightfields.append(entry)
                    continue
                }
                var uniforms = frameUniforms
                uniforms.modelMatrix = body.transform
                let selState: UInt32 =
                    selectedIDs.contains(body.id) ? 1 : (hoveredID == body.id ? 2 : 0)
                var bodyUniforms = BodyUniforms(
                    body: body, objectIndex: entry.objectIndex, isSelected: selState)
                mainEncoder.setDepthStencilState(depthState)
                mainEncoder.setFragmentTexture(matcapTexture, index: 0)
                if shadowEnabled, let shadowTex = shadowMapManager.texture {
                    mainEncoder.setFragmentTexture(shadowTex, index: 1)
                }
                if let envMgr = environmentMapManager, envMgr.hasEnvironmentMap {
                    if let spec = envMgr.prefilteredSpecularMap {
                        mainEncoder.setFragmentTexture(spec, index: 2)
                    }
                    if let diff = envMgr.irradianceMap {
                        mainEncoder.setFragmentTexture(diff, index: 3)
                    }
                    if let brdf = envMgr.brdfLUT { mainEncoder.setFragmentTexture(brdf, index: 4) }
                }
                // Opaque: the sheet and the skirt are depth tested together, so a skirt's
                // far-facing triangles can be left out where nothing shows through (#284).
                entry.draw.encodeShaded(
                    encoder: mainEncoder, pipeline: heightfieldPipelines.shaded,
                    uniforms: &uniforms, bodyUniforms: &bodyUniforms,
                    leavesSkirtFarFacesUndrawn: true)
            }
            if HeightfieldDrawSet.drawsLatticeOverSurface(in: displayMode),
                let latticePipeline = heightfieldPipelines.latticeOverSurface.value
            {
                // `.shadedWithEdges`: the lattice over the surface just drawn, like a mesh's edges.
                // A translucent field's surface is drawn later, over its lines, as a mesh's is.
                HeightfieldDrawSet.encodeLatticePass(
                    encoder: mainEncoder, entries: heightfieldEntries, pipeline: latticePipeline,
                    edgeConfiguration: frameEdgeConfig, viewportSize: edgeViewportSize,
                    frameUniforms: frameUniforms, depthState: highlightDepthState,
                    restoreDepthState: depthState, objectIndex: { $0.objectIndex })
            }
        } else if HeightfieldDrawSet.drawsLattice(in: displayMode), let heightfieldPipelines,
            let latticePipeline = heightfieldPipelines.lattice.value
        {
            // `.wireframe`: the surface is not drawn; its lattice is, like a mesh's edges.
            HeightfieldDrawSet.encodeLatticePass(
                encoder: mainEncoder, entries: heightfieldEntries, pipeline: latticePipeline,
                edgeConfiguration: frameEdgeConfig, viewportSize: edgeViewportSize,
                frameUniforms: frameUniforms, depthState: highlightDepthState,
                restoreDepthState: depthState, objectIndex: { $0.objectIndex })
        }

        // 3.3 Transparent surface pass (issue #53): draw the deferred translucent
        // bodies back-to-front with depth-test on / write off, so they composite
        // over the opaque set (and over each other in sorted order).
        if displayMode.showsSurfaces,
            !transparentDraws.isEmpty || !translucentHeightfields.isEmpty
        {
            // Depth along the line of sight in orthographic (#215), each key computed once, as
            // offscreen (#217). Translucent heightfields sort with the meshes.
            let surfaces: [TransparentSurface<BodyBuffers>] =
                transparentDraws.map {
                    .mesh(body: $0.body, buffers: $0.buffers, objectIndex: $0.objectIndex)
                } + translucentHeightfields.map { .heightfield($0) }
            let sorted = RendererSharedSetup.sortedBackToFront(
                surfaces, cameraState: cameraState
            ) {
                $0.worldCenter(meshBounds: { _, buffers in buffers.localBoundingBox })
            }

            mainEncoder.setDepthStencilState(transparentSurfaceDepthState)
            mainEncoder.setFragmentTexture(matcapTexture, index: 0)
            if shadowEnabled, let shadowTex = shadowMapManager.texture {
                mainEncoder.setFragmentTexture(shadowTex, index: 1)
            }
            if let envMgr = environmentMapManager, envMgr.hasEnvironmentMap {
                if let spec = envMgr.prefilteredSpecularMap {
                    mainEncoder.setFragmentTexture(spec, index: 2)
                }
                if let diff = envMgr.irradianceMap {
                    mainEncoder.setFragmentTexture(diff, index: 3)
                }
                if let brdf = envMgr.brdfLUT { mainEncoder.setFragmentTexture(brdf, index: 4) }
            }
            for surface in sorted {
                if case .heightfield(let entry) = surface {
                    guard let heightfieldPipelines else { continue }
                    var uniforms = frameUniforms
                    uniforms.modelMatrix = entry.body.transform
                    let selState: UInt32 =
                        selectedIDs.contains(entry.body.id)
                        ? 1 : (hoveredID == entry.body.id ? 2 : 0)
                    var bodyUniforms = BodyUniforms(
                        body: entry.body, objectIndex: entry.objectIndex, isSelected: selState)
                    bodyUniforms.color.w = displayMode.surfaceOpacity(
                        forMaterialOpacity: bodyUniforms.color.w, xrayOpacity: xrayOpacity)
                    mainEncoder.setDepthStencilState(transparentSurfaceDepthState)
                    // A sheet needs no cull order; with a skirt the field is a closed block, whose
                    // far-facing parts are drawn first, as a mesh's are.
                    for culled in HeightfieldDrawSet.translucentCullModes(
                        hasSkirt: entry.draw.hasSkirt, transform: entry.body.transform)
                    {
                        mainEncoder.setCullMode(culled)
                        entry.draw.encodeShaded(
                            encoder: mainEncoder, pipeline: heightfieldPipelines.translucent,
                            uniforms: &uniforms, bodyUniforms: &bodyUniforms)
                    }
                    continue
                }
                guard case .mesh(let meshBody, let meshBuffers, let meshIndex) = surface else {
                    continue
                }
                let d = (body: meshBody, buffers: meshBuffers, objectIndex: meshIndex)
                var uniforms = frameUniforms
                uniforms.modelMatrix = d.body.transform
                let selState: UInt32 =
                    selectedIDs.contains(d.body.id) ? 1 : (hoveredID == d.body.id ? 2 : 0)
                var bodyUniforms = BodyUniforms(
                    body: d.body, objectIndex: d.objectIndex, isSelected: selState)
                bodyUniforms.color.w = displayMode.surfaceOpacity(
                    forMaterialOpacity: bodyUniforms.color.w, xrayOpacity: xrayOpacity)
                // The far-facing triangles first, then the camera-facing ones, so the body's near
                // wall composites over its far wall. Each half carries its own per-triangle
                // highlights, drawn straight after it in the same order: a highlight on the far
                // wall is seen through the near wall, and one on a body behind is seen through
                // the bodies in front (#171). Every triangle is drawn in exactly one half, so a
                // mis-wound mesh only composites out of order; it never loses triangles.
                for culled in Self.translucentCullOrder(for: d.body.transform) {
                    mainEncoder.setCullMode(culled)
                    mainEncoder.setDepthStencilState(transparentSurfaceDepthState)
                    mainEncoder.setFragmentBytes(
                        &uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                    mainEncoder.setFragmentBytes(
                        &bodyUniforms, length: MemoryLayout<BodyUniforms>.size, index: 2)
                    encodeShadedSurface(
                        mainEncoder, buffers: d.buffers, vertexColorMode: d.body.vertexColorMode,
                        vertexColorSpace: d.body.vertexColorSpace, uniforms: &uniforms,
                        alpha: bodyUniforms.color.w, useMeshShaders: useMeshShaders,
                        useTessellation: useTessellation)
                    if d.buffers.triangleStyleBuffer != nil {
                        mainEncoder.setDepthStencilState(highlightDepthState)
                        encodeTriangleHighlight(
                            mainEncoder, buffers: d.buffers, uniforms: &uniforms,
                            patches: drawnPatches(
                                of: d.buffers, useMeshShaders: useMeshShaders,
                                useTessellation: useTessellation),
                            overMeshletSurface: drawsMeshShaded(
                                d.buffers, useMeshShaders: useMeshShaders))
                    }
                }
            }
            mainEncoder.setCullMode(.none)
            mainEncoder.setDepthStencilState(transparentSurfaceDepthState)
        }

        // 3.35 Analytic arc edge pass (issue #48).
        // Adaptively samples each visible body's `arcs` to line segments by their
        // projected size, so circular feature edges stay smooth at any zoom
        // independent of mesh density. Per-arc segment ranges are recorded in
        // `frameArcDraws` and the data lives in `frameArcLineBuffer`, so the pick pass
        // below re-draws the same segments to the pick texture without re-sampling.
        // With quad expansion on, the same samples are also expanded into quad strips (from
        // `frameArcQuadBuffer`, ranges `quadStart`/`quadCount`) so arcs get the configured width and
        // dash pattern like polyline edges, and their pick footprint matches.
        var frameArcDraws: [FrameArcDraw] = []
        let pickStamping = PickStampRules(
            displayMode: displayMode,
            followsDisplayMode: controller.pickFollowsDisplayMode,
            pickableKinds: controller.pickableKinds)
        let arcBodies = frameVisibleBodies.filter { !$0.body.arcs.isEmpty }
        let useQuadArcs = frameEdgeConfig.useQuadExpansion && quadEdgePipeline != nil
        var frameArcQuadBuffer: MTLBuffer?
        var frameArcLineBuffer: MTLBuffer?

        // Leased, not released with the frame: the frame's pick pass reads them later (#304).
        let arcLease = FrameBufferLease(pool: arcBufferPool)
        arcLease.keep(until: commandBuffer)

        /// Draws one of this frame's sampled arcs; the caller sets the depth-stencil state.
        func encodeArc(_ d: FrameArcDraw) {
            var uniforms = frameUniforms
            uniforms.modelMatrix = d.body.transform
            var arcBodyUniforms = BodyUniforms(
                body: d.body, objectIndex: d.objectIndex, isSelected: 0)
            if (bodyBufferCache[d.body.id]?.indexCount ?? 0) == 0 {
                arcBodyUniforms.metallic = -1.0  // edge-only body: use its colour directly
            }
            mainEncoder.setFragmentBytes(
                &arcBodyUniforms, length: MemoryLayout<BodyUniforms>.size, index: 2)
            if let quadBuf = frameArcQuadBuffer, let quadPipeline = quadEdgePipeline {
                var edgeUniforms = EdgeUniforms(
                    uniforms: uniforms, configuration: frameEdgeConfig,
                    viewportSize: edgeViewportSize)
                mainEncoder.setRenderPipelineState(quadPipeline)
                mainEncoder.setVertexBuffer(quadBuf, offset: 0, index: 0)
                mainEncoder.setVertexBytes(
                    &edgeUniforms, length: MemoryLayout<EdgeUniforms>.size, index: 1)
                mainEncoder.setFragmentBytes(
                    &edgeUniforms, length: MemoryLayout<EdgeUniforms>.size, index: 1)
                mainEncoder.drawPrimitives(
                    type: .triangleStrip, vertexStart: d.quadStart, vertexCount: d.quadCount)
            } else if let arcBuf = frameArcLineBuffer {
                mainEncoder.setRenderPipelineState(wireframePipeline)
                mainEncoder.setVertexBuffer(arcBuf, offset: 0, index: 0)
                mainEncoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                mainEncoder.setFragmentBytes(
                    &uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                mainEncoder.drawPrimitives(type: .line, vertexStart: d.start, vertexCount: d.count)
            }
        }

        if !arcBodies.isEmpty {
            // Match the edge-pass visibility rule: show feature edges when the display mode
            // draws edges, or when the body is edge-only. Arcs the mode hides are sampled too
            // when the pick pass stamps every kind in every mode, and flagged not drawn.
            let sampled = RendererSharedBuffers.sampleArcs(
                bodies: arcBodies.map { ($0.body, $0.objectIndex, $0.buffers.indexCount > 0) },
                displayMode: displayMode, viewProjection: viewProjection,
                viewportSize: SIMD2<Float>(Float(w), Float(h)), quadExpansion: useQuadArcs,
                includeHidden: pickStamping.samplesHiddenArcs
                    && controller.configuration.pickingConfiguration.isEnabled)
            frameArcDraws = sampled.draws
            let arcVerts = sampled.lineVertices
            let arcQuadVerts = sampled.quadVertices

            if !arcVerts.isEmpty,
                let arcBuf = arcLease.acquire(
                    byteCount: arcVerts.count * MemoryLayout<Float>.size)
            {
                frameArcLineBuffer = arcBuf
                arcVerts.withUnsafeBytes { raw in
                    arcBuf.contents().copyMemory(from: raw.baseAddress!, byteCount: raw.count)
                }
                if useQuadArcs, !arcQuadVerts.isEmpty,
                    let quadBuf = arcLease.acquire(
                        byteCount: arcQuadVerts.count * MemoryLayout<Float>.size)
                {
                    arcQuadVerts.withUnsafeBytes { raw in
                        quadBuf.contents().copyMemory(from: raw.baseAddress!, byteCount: raw.count)
                    }
                    frameArcQuadBuffer = quadBuf
                }
                // Overlay-layer arcs are drawn in the overlay pass, on top of everything (#170).
                mainEncoder.setDepthStencilState(depthState)
                for d in frameArcDraws where d.body.renderLayer == .geometry && d.isDrawn {
                    encodeArc(d)
                }
            }
        }

        // 3.4 Point-cloud pass (issue #28).
        // Walks bodies whose primitiveKind is .point and draws their
        // `vertices` as MTL point primitives with a world-space radius
        // projected to a clamped [[point_size]]. Premultiplied-alpha
        // blending lets per-point colours composite over earlier geometry.
        let hasPointBodies = bodies.contains { body in
            body.isVisible
                && body.renderLayer == .geometry
                && body.primitiveKind == .point
                && (bodyBufferCache[body.id]?.pointPositionBuffer != nil)
        }
        if hasPointBodies, let pointPipeline = visiblePointPipeline {
            // pxPerWorldFactor = viewportHeight * projection[1][1] / 2
            // (see Shaders.metal `visible_point_vertex` for derivation).
            let pxPerWorldFactor = Float(drawableSize.height) * projMatrix.columns.1.y * 0.5
            mainEncoder.setRenderPipelineState(pointPipeline)
            mainEncoder.setDepthStencilState(depthState)
            for body in bodies
            where body.isVisible && body.renderLayer == .geometry && body.primitiveKind == .point {
                guard let buffers = bodyBufferCache[body.id],
                    let positionBuf = buffers.pointPositionBuffer,
                    buffers.pointVertexCount > 0
                else { continue }

                var uniforms = frameUniforms
                uniforms.modelMatrix = body.transform
                let useColors = (buffers.pointColorBuffer != nil) ? UInt32(1) : UInt32(0)
                var params = PointParamsSwift(
                    baseColor: body.color,
                    worldRadius: body.pointRadius,
                    pxPerWorldFactor: pxPerWorldFactor,
                    useVertexColors: useColors,
                    vertexColorSpace: body.vertexColorSpace.shaderValue
                )

                mainEncoder.setVertexBuffer(positionBuf, offset: 0, index: 0)
                if let colorBuf = buffers.pointColorBuffer {
                    mainEncoder.setVertexBuffer(colorBuf, offset: 0, index: 1)
                } else {
                    // Bind the position buffer as a benign placeholder so the
                    // shader's `vertexColors` argument is non-null on devices
                    // that validate buffer bindings.
                    mainEncoder.setVertexBuffer(positionBuf, offset: 0, index: 1)
                }
                mainEncoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 2)
                mainEncoder.setFragmentBytes(
                    &uniforms, length: MemoryLayout<Uniforms>.size, index: 2)
                mainEncoder.setVertexBytes(
                    &params, length: MemoryLayout<PointParamsSwift>.size, index: 3)

                mainEncoder.drawPrimitives(
                    type: .point, vertexStart: 0, vertexCount: buffers.pointVertexCount)
            }
        }

        // 3.9 Selection mask: stencil-mark each selected or hovered geometry body's whole
        // silhouette, without drawing colour or testing depth. Per-triangle highlights were drawn
        // with the surfaces they style, above (#171). The mask covers the parts of the body
        // hidden behind nearer geometry too, so the outline below is only the ring around the
        // body; it no longer fills the hidden area over the occluder (#177). The ring itself is
        // still drawn on top. The mask covers bodies drawn translucent or without surfaces
        // (`.wireframe`) alike. Overlay bodies get no outline.
        var outlinedBodyIDs: Set<String> = []
        for (body, buffers, _) in frameVisibleBodies
        where body.renderLayer == .geometry && body.primitiveKind != .point
            && (selectedIDs.contains(body.id) || hoveredID == body.id)
        {
            guard let vb = buffers.vertexBuffer, let ib = buffers.indexBuffer,
                buffers.indexCount > 0
            else { continue }
            var uniforms = frameUniforms
            uniforms.modelMatrix = body.transform
            mainEncoder.setDepthStencilState(selectionMaskState)
            mainEncoder.setStencilReferenceValue(1)
            outlinedBodyIDs.insert(body.id)
            if let meshlets = drawnMeshlets(of: buffers, useMeshShaders: useMeshShaders),
                let pipeline = meshShaderStencilMaskPipeline
            {
                // The subdivided mesh-shader silhouette (#175).
                mainEncoder.setFragmentBytes(
                    &uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                RendererSharedSetup.encodeMeshletDraw(
                    encoder: mainEncoder, pipeline: pipeline, meshlets: meshlets,
                    uniforms: &uniforms)
                continue
            }
            if let patches = drawnPatches(
                of: buffers, useMeshShaders: useMeshShaders, useTessellation: useTessellation),
                let pipeline = tessellatedStencilMaskPipeline
            {
                // The tessellated silhouette, so the ring hugs the surface drawn (#202).
                mainEncoder.setFragmentBytes(
                    &uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                RendererSharedSetup.encodeTessellatedDraw(
                    encoder: mainEncoder, pipeline: pipeline, tessellation: patches,
                    uniforms: &uniforms)
                continue
            }
            mainEncoder.setVertexBuffer(vb, offset: 0, index: 0)
            if let nb = buffers.normalBuffer {
                mainEncoder.setRenderPipelineState(stencilMaskDirectPipeline)
                mainEncoder.setVertexBuffer(nb, offset: 0, index: 2)
            } else {
                mainEncoder.setRenderPipelineState(stencilMaskPipeline)
            }
            mainEncoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
            mainEncoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
            mainEncoder.drawIndexedPrimitives(
                type: .triangle, indexCount: buffers.indexCount, indexType: .uint32,
                indexBuffer: ib, indexBufferOffset: 0)
        }

        // Selected and hovered heightfields mark the stencil too.
        if !heightfieldMaskDraws.isEmpty,
            let stencilPipeline = heightfieldCache.stencilMarkPipelineState(
                sampleCount: msaaSampleCount, depthFormat: .depth32Float_stencil8)
        {
            for entry in heightfieldEntries
            where entry.body.renderLayer == .geometry
                && (selectedIDs.contains(entry.body.id) || hoveredID == entry.body.id)
            {
                var uniforms = frameUniforms
                uniforms.modelMatrix = entry.body.transform
                mainEncoder.setDepthStencilState(selectionMaskState)
                mainEncoder.setStencilReferenceValue(1)
                outlinedBodyIDs.insert(entry.body.id)
                entry.draw.encodeDepth(
                    encoder: mainEncoder, pipeline: stencilPipeline, uniforms: &uniforms)
            }
        }

        // 4. Selection outline pass (stencil test: draw only where stencil != 1): the selection
        // mask dilated in screen space by each style's width, so every outlined body is ringed
        // whatever its normals (#209). Only geometry-layer bodies are in the mask and the
        // stencil: overlay bodies are drawn later with always-pass depth and get no outline.
        if !outlinedBodyIDs.isEmpty, let mask = outlineMask, let scissor = outlineScissor {
            mainEncoder.setDepthStencilState(stencilTestState)
            mainEncoder.setStencilReferenceValue(1)
            RendererSharedSetup.encodeSelectionOutline(
                encoder: mainEncoder, pipeline: outlinePipeline, mask: mask,
                params: outlineParams, scissor: scissor, targetSize: SIMD2(w, h))
        }

        // 5. Overlay pass: RenderLayer.overlay bodies, drawn after the selection outline with
        // always-pass depth so they remain visible through any geometry. Uses the standard
        // shaded + wireframe pipelines (no tessellation / mesh shader paths, since manipulator
        // widgets are simple meshes). Widgets aren't model geometry (#170): their surfaces draw
        // in every display mode, `.wireframe` included, and receive no shadows (scene geometry
        // must not shadow a gizmo). Their edges and arcs follow the display mode's edge rule like
        // geometry edges, and are drawn on top too. The overlay pick pass stamps exactly this.
        let overlayDraws = frameVisibleBodies.filter { $0.body.renderLayer == .overlay }
        if !overlayDraws.isEmpty {
            mainEncoder.setDepthStencilState(overlayDepthState)
            // The image-based-lighting maps shaded_fragment samples. The geometry passes bind them
            // per draw, so with no geometry surface drawn this frame (`.wireframe`, a scene of
            // widgets only) they were never bound for the widgets.
            if let envMgr = environmentMapManager, envMgr.hasEnvironmentMap {
                if let spec = envMgr.prefilteredSpecularMap {
                    mainEncoder.setFragmentTexture(spec, index: 2)
                }
                if let diff = envMgr.irradianceMap {
                    mainEncoder.setFragmentTexture(diff, index: 3)
                }
                if let brdf = envMgr.brdfLUT { mainEncoder.setFragmentTexture(brdf, index: 4) }
            }
            for (body, buffers, bodyObjectIndex) in overlayDraws where body.primitiveKind != .point
            {
                var uniforms = frameUniforms
                uniforms.modelMatrix = body.transform
                uniforms.shadowParams.z = 0
                var bodyUniforms = BodyUniforms(
                    body: body, objectIndex: bodyObjectIndex, isSelected: 0)

                // Direct-mesh overlay bodies draw through the direct-mesh pipeline (handled
                // below), so they are NOT excluded here.
                let hasMesh =
                    buffers.vertexBuffer != nil && buffers.indexBuffer != nil
                    && buffers.indexCount > 0
                let hasEdges = buffers.edgeVertexBuffer != nil && buffers.edgeVertexCount > 0

                if hasMesh, let vb = buffers.vertexBuffer, let ib = buffers.indexBuffer {
                    let blended =
                        RendererSharedSetup.surfaceBlending(alpha: bodyUniforms.color.w)
                        == .sourceOver
                    if let nb = buffers.normalBuffer {
                        // Direct-mesh body (Option A): position@0 + normal@2, shared shaded shaders.
                        mainEncoder.setRenderPipelineState(
                            blended ? translucentDirectMeshPipeline : directMeshPipeline)
                        mainEncoder.setVertexBuffer(vb, offset: 0, index: 0)
                        mainEncoder.setVertexBuffer(nb, offset: 0, index: 2)
                    } else {
                        mainEncoder.setRenderPipelineState(
                            blended ? translucentShadedPipeline : shadedPipeline)
                        mainEncoder.setVertexBuffer(vb, offset: 0, index: 0)
                    }
                    // Per-vertex colours (#142): overlay widgets honour them like geometry.
                    RendererSharedSetup.encodeVertexColors(
                        encoder: mainEncoder,
                        binding: RendererSharedSetup.VertexColorBinding(
                            mode: body.vertexColorMode, space: body.vertexColorSpace,
                            colorBuffer: buffers.vertexColorBuffer, placeholder: vb, indices: ib))
                    mainEncoder.setVertexBytes(
                        &uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                    mainEncoder.setFragmentBytes(
                        &uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                    mainEncoder.setFragmentBytes(
                        &bodyUniforms, length: MemoryLayout<BodyUniforms>.size, index: 2)
                    mainEncoder.setFragmentTexture(matcapTexture, index: 0)
                    mainEncoder.drawIndexedPrimitives(
                        type: .triangle,
                        indexCount: buffers.indexCount,
                        indexType: .uint32,
                        indexBuffer: ib,
                        indexBufferOffset: 0
                    )
                }

                let shouldDrawEdges = hasEdges && displayMode.drawsEdges(bodyHasMesh: hasMesh)
                let edgeSegments = EdgeSegmentStyle.drawnRange(
                    body.edgeDrawRange, segmentCount: buffers.edgePrimitiveCount)
                if shouldDrawEdges, !edgeSegments.isEmpty, let edgeVB = buffers.edgeVertexBuffer {
                    var edgeBodyUniforms = bodyUniforms
                    if !hasMesh {
                        edgeBodyUniforms.metallic = -1.0
                    }
                    mainEncoder.setFragmentBytes(
                        &edgeBodyUniforms, length: MemoryLayout<BodyUniforms>.size, index: 2)
                    if frameEdgeConfig.useQuadExpansion, let quadPipeline = quadEdgePipeline,
                        let quadEdgeVB = buffers.quadEdgeVertexBuffer,
                        buffers.quadEdgeVertexCount > 0
                    {
                        // Same width / dash / intensity as geometry-layer edges.
                        var edgeUniforms = EdgeUniforms(
                            uniforms: uniforms, configuration: frameEdgeConfig,
                            viewportSize: edgeViewportSize)
                        EdgeSegmentStyle.setPipeline(
                            mainEncoder, plain: quadPipeline,
                            segmentVariant: quadEdgeSegmentPipeline,
                            colors: buffers.edgeColorBuffer, firstSegment: edgeSegments.lowerBound,
                            colorSpace: body.edgeColorSpace)
                        mainEncoder.setVertexBuffer(quadEdgeVB, offset: 0, index: 0)
                        mainEncoder.setVertexBytes(
                            &edgeUniforms, length: MemoryLayout<EdgeUniforms>.size, index: 1)
                        mainEncoder.setFragmentBytes(
                            &edgeUniforms, length: MemoryLayout<EdgeUniforms>.size, index: 1)
                        let slice = EdgeSegmentStyle.quadVertexSlice(edgeSegments)
                        mainEncoder.drawPrimitives(
                            type: .triangleStrip, vertexStart: slice.start,
                            vertexCount: slice.count)
                    } else {
                        EdgeSegmentStyle.setPipeline(
                            mainEncoder, plain: wireframePipeline,
                            segmentVariant: wireframeSegmentPipeline,
                            colors: buffers.edgeColorBuffer, firstSegment: edgeSegments.lowerBound,
                            colorSpace: body.edgeColorSpace)
                        mainEncoder.setVertexBuffer(edgeVB, offset: 0, index: 0)
                        mainEncoder.setVertexBytes(
                            &uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                        mainEncoder.setFragmentBytes(
                            &uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                        let slice = EdgeSegmentStyle.nativeVertexSlice(edgeSegments)
                        mainEncoder.drawPrimitives(
                            type: .line, vertexStart: slice.start, vertexCount: slice.count)
                    }
                }

                // The body's arcs, sampled with the geometry arcs above but drawn here, on top.
                for d in frameArcDraws where d.body.id == body.id && d.isDrawn {
                    encodeArc(d)
                }
            }

            // Overlay point bodies (snap markers and the like): the geometry point pass above
            // only takes `.geometry` bodies, so without this they were never drawn at all.
            if let pointPipeline = visiblePointPipeline {
                let pxPerWorldFactor = Float(drawableSize.height) * projMatrix.columns.1.y * 0.5
                for (body, buffers, _) in overlayDraws where body.primitiveKind == .point {
                    guard let positionBuf = buffers.pointPositionBuffer,
                        buffers.pointVertexCount > 0
                    else { continue }
                    var uniforms = frameUniforms
                    uniforms.modelMatrix = body.transform
                    var params = PointParamsSwift(
                        baseColor: body.color,
                        worldRadius: body.pointRadius,
                        pxPerWorldFactor: pxPerWorldFactor,
                        useVertexColors: buffers.pointColorBuffer != nil ? 1 : 0,
                        vertexColorSpace: body.vertexColorSpace.shaderValue
                    )
                    mainEncoder.setRenderPipelineState(pointPipeline)
                    mainEncoder.setVertexBuffer(positionBuf, offset: 0, index: 0)
                    mainEncoder.setVertexBuffer(
                        buffers.pointColorBuffer ?? positionBuf, offset: 0, index: 1)
                    mainEncoder.setVertexBytes(
                        &uniforms, length: MemoryLayout<Uniforms>.size, index: 2)
                    mainEncoder.setFragmentBytes(
                        &uniforms, length: MemoryLayout<Uniforms>.size, index: 2)
                    mainEncoder.setVertexBytes(
                        &params, length: MemoryLayout<PointParamsSwift>.size, index: 3)
                    mainEncoder.drawPrimitives(
                        type: .point, vertexStart: 0, vertexCount: buffers.pointVertexCount)
                }
            }
        }

        // 5.5 Overlay heightfields: like other widgets, drawn over everything with always-pass
        // depth, in every display mode, without shadows or an outline.
        let overlayHeightfields = heightfieldEntries.filter { $0.body.renderLayer == .overlay }
        if !overlayHeightfields.isEmpty, let heightfieldPipelines {
            mainEncoder.setDepthStencilState(overlayDepthState)
            mainEncoder.setFragmentTexture(matcapTexture, index: 0)
            if let envMgr = environmentMapManager, envMgr.hasEnvironmentMap {
                if let spec = envMgr.prefilteredSpecularMap {
                    mainEncoder.setFragmentTexture(spec, index: 2)
                }
                if let diff = envMgr.irradianceMap {
                    mainEncoder.setFragmentTexture(diff, index: 3)
                }
                if let brdf = envMgr.brdfLUT { mainEncoder.setFragmentTexture(brdf, index: 4) }
            }
            for entry in overlayHeightfields {
                var uniforms = frameUniforms
                uniforms.modelMatrix = entry.body.transform
                uniforms.shadowParams.z = 0
                var bodyUniforms = BodyUniforms(
                    body: entry.body, objectIndex: entry.objectIndex, isSelected: 0)
                let blended =
                    RendererSharedSetup.surfaceBlending(alpha: bodyUniforms.color.w) == .sourceOver
                entry.draw.encodeShaded(
                    encoder: mainEncoder,
                    pipeline: blended
                        ? heightfieldPipelines.translucent : heightfieldPipelines.shaded,
                    uniforms: &uniforms, bodyUniforms: &bodyUniforms)
            }
        }

        mainEncoder.endEncoding()

        // =========================================================
        // Pass 2: 1x Pick pass (RG32Uint, no MSAA)
        // =========================================================
        // Not encoded here (#304): only a pick reads it. The frame keeps what it draws from, and
        // `currentPickTexture()` encodes it through `RendererSharedSetup.encodePickPass`, which
        // OffscreenRenderer's pick shares, at most once per frame.
        var pickPass: FramePickPass?
        if controller.configuration.pickingConfiguration.isEnabled {
            pickPass = FramePickPass(
                bodies: frameVisibleBodies.map {
                    PickPassBody(
                        body: $0.body, objectIndex: $0.objectIndex,
                        buffers: PickPassBuffers($0.buffers))
                }
                    + heightfieldEntries.map {
                        PickPassBody(
                            body: $0.body, objectIndex: $0.objectIndex,
                            buffers: PickPassBuffers(), heightfield: $0.draw)
                    },
                frame: PickPassFrame(
                    pipelines: pickPipelines, depthState: depthState,
                    overlayDepthState: overlayDepthState, stamping: pickStamping,
                    useMeshShaders: useMeshShaders, useTessellation: useTessellation,
                    edgeConfiguration: frameEdgeConfig, viewportSize: edgeViewportSize,
                    contentScale: pickContentScale, arcs: frameArcDraws,
                    arcLineBuffer: frameArcLineBuffer, arcQuadBuffer: frameArcQuadBuffer,
                    uniforms: frameUniforms),
                arcLease: arcLease,
                width: Int(drawableSize.width), height: Int(drawableSize.height))
        }

        // =========================================================
        // Pass 2.5: TAA resolve (if enabled)
        // =========================================================
        isTemporalAccumulating = false
        if taaEnabled, let taaPipeline = taaPipeline,
            let resolvedColor = resolvedColorTexture,
            let taaOutput = taaOutputTexture,
            let taaHistory = taaHistoryTexture
        {

            let progressive =
                controller.enableProgressiveAccumulation && !controller.isAnimating
            // Progressive mode: history weight = N/(N+1), unbounded N up to 256, no clamp.
            // Standard TAA mode: history weight = taaBlendFactor (0.9), 16-frame jitter cycle.
            let blendFactor: Float
            if progressive {
                blendFactor =
                    taaFrameIndex == 0 ? 0 : Float(taaFrameIndex) / Float(taaFrameIndex + 1)
            } else {
                blendFactor = taaFrameIndex > 0 ? controller.taaBlendFactor : 0
            }
            let disableClamp: Float = progressive ? 1 : 0

            let taaPass = MTLRenderPassDescriptor()
            taaPass.colorAttachments[0].texture = taaOutput
            taaPass.colorAttachments[0].loadAction = .dontCare
            taaPass.colorAttachments[0].storeAction = .store

            if let taaEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: taaPass) {
                taaEncoder.setRenderPipelineState(taaPipeline)

                // In progressive mode, sample history at the same UV as current: each frame's
                // sub-pixel-jittered rasterization contributes to averaged supersampling.
                // In standard TAA, the unjitter step compensates so current and history align.
                let resolveJitter: SIMD2<Float> = progressive ? .zero : jitterPx
                var taaParams = TAAParamsSwift(
                    blendFactor: blendFactor,
                    disableClamp: disableClamp,
                    jitterOffset: resolveJitter,
                    texelSize: SIMD2<Float>(1.0 / Float(w), 1.0 / Float(h))
                )
                taaEncoder.setFragmentTexture(resolvedColor, index: 0)
                taaEncoder.setFragmentTexture(taaHistory, index: 1)
                taaEncoder.setFragmentBytes(
                    &taaParams, length: MemoryLayout<TAAParamsSwift>.size, index: 0)
                taaEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                taaEncoder.endEncoding()
            }

            // Swap history: blit taaOutput → taaHistory for next frame
            if let blitEncoder = commandBuffer.makeBlitCommandEncoder() {
                blitEncoder.copy(from: taaOutput, to: taaHistory)
                blitEncoder.endEncoding()
            }

            // Standard TAA cycles a 16-sample Halton sequence; progressive accumulates up to 256.
            let frameCap: UInt32 = progressive ? 256 : 16
            taaFrameIndex = min(taaFrameIndex + 1, frameCap)
            // The history is full once every sample of the cycle has gone in.
            isTemporalAccumulating = taaFrameIndex < frameCap
        }

        // Determine which color texture to feed into SSAO
        let ssaoInputColor: MTLTexture? = {
            if taaEnabled, let taaOutput = taaOutputTexture {
                return taaOutput
            }
            return resolvedColorTexture
        }()

        // =========================================================
        // Pass 3: SSAO / silhouette / depth-of-field composite (if any is enabled)
        // =========================================================
        if compositeEnabled, let ssaoPipeline = ssaoPipeline,
            let resolvedColor = ssaoInputColor,
            let resolvedDepth = resolvedDepthTexture
        {

            // First: render a 1x depth-only pass for SSAO sampling
            let depthOnlyPass = MTLRenderPassDescriptor()
            depthOnlyPass.depthAttachment.texture = resolvedDepth
            depthOnlyPass.depthAttachment.loadAction = .clear
            depthOnlyPass.depthAttachment.storeAction = .store
            depthOnlyPass.depthAttachment.clearDepth = 1.0

            if let depthEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: depthOnlyPass)
            {
                depthEncoder.setDepthStencilState(depthState)

                // Heightfield surfaces write depth too.
                if !heightfieldEntries.isEmpty,
                    let heightfieldDepth = heightfieldCache.depthPipelineState()
                {
                    for entry in heightfieldEntries where Self.writesSSAODepth(entry.body) {
                        var uniforms = frameUniforms
                        uniforms.modelMatrix = entry.body.transform
                        entry.draw.encodeDepth(
                            encoder: depthEncoder, pipeline: heightfieldDepth, uniforms: &uniforms,
                            leavesSkirtFarFacesUndrawn: true)
                    }
                }

                objectIndex = 0
                for body in bodies where body.isVisible {
                    guard let buffers = bodyBufferCache[body.id],
                        Self.writesSSAODepth(body)
                    else {
                        objectIndex += 1
                        continue
                    }
                    // Direct-mesh bodies are written via depthOnlyDirectPipeline (handled in the
                    // standard branch below), so they are NOT excluded here.
                    let hasMesh =
                        buffers.vertexBuffer != nil && buffers.indexBuffer != nil
                        && buffers.indexCount > 0
                    if hasMesh, let vb = buffers.vertexBuffer, let ib = buffers.indexBuffer {
                        var uniforms = frameUniforms
                        // Issue #107: every other draw site in this file sets this explicitly;
                        // this one didn't, so every body depth-rendered at its local origin
                        // instead of its real position, corrupting the SSAO/silhouette pass's
                        // depth buffer for any transformed body.
                        uniforms.modelMatrix = body.transform

                        if useMeshShaders, let ml = buffers.meshlets,
                            let msPipeline = meshShaderDepthOnlyPipeline
                        {
                            depthEncoder.setFragmentBytes(
                                &uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                            RendererSharedSetup.encodeMeshletDraw(
                                encoder: depthEncoder, pipeline: msPipeline, meshlets: ml,
                                uniforms: &uniforms)
                        } else if useTessellation, let tess = buffers.tessellation,
                            let tessPipeline = tessellatedDepthOnlyPipeline
                        {
                            depthEncoder.setFragmentBytes(
                                &uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                            RendererSharedSetup.encodeTessellatedDraw(
                                encoder: depthEncoder, pipeline: tessPipeline, tessellation: tess,
                                uniforms: &uniforms)
                        } else if let nb = buffers.normalBuffer {
                            // Direct-mesh body (Option A): position@0 + normal@2.
                            depthEncoder.setRenderPipelineState(depthOnlyDirectPipeline)
                            depthEncoder.setVertexBuffer(vb, offset: 0, index: 0)
                            depthEncoder.setVertexBuffer(nb, offset: 0, index: 2)
                            depthEncoder.setVertexBytes(
                                &uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                            depthEncoder.setFragmentBytes(
                                &uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                            depthEncoder.drawIndexedPrimitives(
                                type: .triangle,
                                indexCount: buffers.indexCount,
                                indexType: .uint32,
                                indexBuffer: ib,
                                indexBufferOffset: 0
                            )
                        } else {
                            depthEncoder.setRenderPipelineState(depthOnlyPipeline)
                            depthEncoder.setVertexBuffer(vb, offset: 0, index: 0)
                            depthEncoder.setVertexBytes(
                                &uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                            depthEncoder.setFragmentBytes(
                                &uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
                            depthEncoder.drawIndexedPrimitives(
                                type: .triangle,
                                indexCount: buffers.indexCount,
                                indexType: .uint32,
                                indexBuffer: ib,
                                indexBufferOffset: 0
                            )
                        }
                    }
                    objectIndex += 1
                }
                depthEncoder.endEncoding()
            }

            // SSAO occlusion + depth-aware blur (#188), into textures the composite reads. Skipped
            // (and its textures released) unless SSAO is on: the composite also runs for
            // silhouettes or depth of field alone, and then multiplies in no occlusion.
            var dofFocalDist = controller.dofFocalDistance
            if dofEnabled && dofFocalDist == 0 {
                // Auto-focus: the view depth of the world-space scene center
                dofFocalDist = Self.autoFocusDistance(
                    bodies: bodies, cameraState: cameraState)
            } else {
                // Orthographic: from the pivot, not the placed eye (#217).
                dofFocalDist = Self.manualFocusDistance(
                    dofFocalDist, cameraState: cameraState)
            }
            var ssaoParams = SSAOParamsSwift(
                texelSize: SIMD2<Float>(1.0 / Float(w), 1.0 / Float(h)),
                radius: lighting.ssaoRadius,
                // The composite also runs without SSAO; keep AO off unless enabled.
                intensity: lighting.enableSSAO ? lighting.ssaoIntensity : 0.0,
                nearPlane: nearPlane,
                farPlane: farPlane,
                silhouetteThickness: silhouettesEnabled ? silhouetteThickness : 0.0,
                silhouetteIntensity: silhouettesEnabled ? silhouetteIntensity : 0.0,
                pixelsPerUnit: projMatrix.columns.1.y * Float(h) * 0.5,
                orthographic: cameraState.isOrthographic ? 1.0 : 0.0,
                dofAperture: controller.dofAperture,
                dofFocalDistance: dofFocalDist,
                dofMaxBlurRadius: controller.dofMaxBlurRadius,
                dofEnabled: dofEnabled ? 1.0 : 0.0
            )
            var occlusionTexture: MTLTexture?
            if RendererSharedSetup.ssaoOcclusionActive(lighting),
                let occlusionPipelines = ssaoOcclusionPipelines
            {
                occlusionTexture = RendererSharedSetup.encodeSSAOOcclusion(
                    commandBuffer: commandBuffer, pipelines: occlusionPipelines,
                    targets: &ssaoOcclusionTargets, device: device, depth: resolvedDepth,
                    params: ssaoParams, blur: lighting.ssaoBlur)
            }
            if occlusionTexture == nil {
                ssaoOcclusionTargets.release()
                ssaoParams.intensity = 0
            }

            // SSAO composite pass: read resolved color + depth, output to drawable
            let ssaoPass = MTLRenderPassDescriptor()
            ssaoPass.colorAttachments[0].texture = targets.finalColorTexture
            ssaoPass.colorAttachments[0].loadAction = .dontCare
            ssaoPass.colorAttachments[0].storeAction = .store

            if let ssaoEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: ssaoPass) {
                ssaoEncoder.setRenderPipelineState(ssaoPipeline)
                ssaoEncoder.setFragmentTexture(resolvedDepth, index: 0)
                ssaoEncoder.setFragmentTexture(resolvedColor, index: 1)
                // With no occlusion the shader never reads this slot; bind the depth as a
                // same-shaped placeholder.
                ssaoEncoder.setFragmentTexture(occlusionTexture ?? resolvedDepth, index: 2)
                ssaoEncoder.setFragmentBytes(
                    &ssaoParams, length: MemoryLayout<SSAOParamsSwift>.size, index: 0)
                ssaoEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                ssaoEncoder.endEncoding()
            }
        } else {
            // No composite this frame (nothing for it to draw, unlit or wireframe): hold no
            // occlusion memory.
            ssaoOcclusionTargets.release()
            // With TAA on the main pass resolved into the TAA input, not the drawable, and only
            // the composite reads the TAA output; without it nothing writes the final target (#244).
            if taaEnabled, let taaPipeline = taaPipeline, let taaOutput = taaOutputTexture {
                encodeTAAPassThrough(
                    commandBuffer: commandBuffer, pipeline: taaPipeline, source: taaOutput,
                    target: targets.finalColorTexture, width: w, height: h)
            }
        }

        // Prune cache entries for bodies no longer in the scene. Walk `bodyGeneration`, a
        // superset of the buffer cache: an emptied body keeps a generation with no buffers.
        let activeIDs = Set(bodies.map(\.id))
        for id in bodyGeneration.keys where !activeIDs.contains(id) {
            bodyBufferCache.removeValue(forKey: id)
            bodyGeneration.removeValue(forKey: id)
            bodyStyleGeneration.removeValue(forKey: id)
            bodyEdgeColorGeneration.removeValue(forKey: id)
        }

        if let presentable = targets.presentable {
            let signal = controller.redrawSignal
            commandBuffer.addCompletedHandler { @Sendable in signal.frameEnded($0.status) }
            commandBuffer.present(presentable)
        } else {
            // A frame drawn off screen on this renderer takes over its pick texture and TAA
            // history, so the view draws again at its next refresh.
            drawnPicture = nil
            stillness.requestCheck()
        }
        commandBuffer.commit()
        framePickPass = pickPass
        return true
    }

    // MARK: - TAA present

    /// Copies the TAA output into `target` when no later pass does (#244).
    ///
    /// Draws the TAA resolve pipeline with no history weight, no neighbourhood clamp and no
    /// jitter, which returns the point-sampled `source` unchanged. The drawable cannot be a blit
    /// destination (`MTKView.framebufferOnly`), so this is a render pass.
    private func encodeTAAPassThrough(
        commandBuffer: MTLCommandBuffer, pipeline: MTLRenderPipelineState, source: MTLTexture,
        target: MTLTexture, width: Int, height: Int
    ) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            return
        }
        var params = TAAParamsSwift(
            blendFactor: 0, disableClamp: 1, jitterOffset: .zero,
            texelSize: SIMD2<Float>(1.0 / Float(width), 1.0 / Float(height)))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentTexture(source, index: 1)
        encoder.setFragmentBytes(&params, length: MemoryLayout<TAAParamsSwift>.size, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    // MARK: - Per-triangle styles

    /// The body's per-triangle style buffer (see `RendererSharedBuffers.makeTriangleStyleBuffer`).
    private func makeTriangleStyleBuffer(for body: ViewportBody, triangleCount: Int) -> MTLBuffer? {
        RendererSharedBuffers.makeTriangleStyleBuffer(
            device: device, body: body, triangleCount: triangleCount)
    }

    /// A body's local bounds: the buffer cache's when current for its generation, else read from
    /// the body, so the frame that first shows a body is fitted too (#157).
    ///
    /// The buffer cache's box was scanned from the value-type arrays, which cannot change without
    /// a new `generation`, so it is only trusted for a body without in-place content (whose bounds
    /// follow `boundsKey` instead, #237); those are read from the body, which is O(1) for them.
    private func cachedLocalBounds(of body: ViewportBody) -> BoundingBox? {
        let cached =
            body.inPlaceContent == nil && bodyGeneration[body.id] == body.generation
            ? bodyBufferCache[body.id]?.localBoundingBox : nil
        return cached ?? body.boundingBox
    }

    // MARK: - Depth-of-field autofocus

    /// The view depth of the mean of the visible geometry bodies' world-space bounding-box
    /// centres, or the pivot's depth (`distance`) when no such body has bounds.
    ///
    /// Bounds are transformed by each body's `transform` first, so a body positioned by its
    /// transform is focused where it is drawn rather than at its local origin (#136 M12).
    /// Overlay-layer bodies are ignored.
    ///
    /// The depth is measured along the line of sight from the eye, as the composite pass
    /// linearizes the depth buffer it blurs by, so it is the pivot plane's depth (`distance`)
    /// plus the focus point's depth past that plane. It used to be the straight-line distance
    /// from the eye, which also counted how far off-axis the centre lies (#215). A centre at or
    /// behind the eye's plane focuses just in front of the eye.
    nonisolated static func autoFocusDistance(
        bodies: [ViewportBody], cameraState: CameraState
    ) -> Float {
        let fallback = cameraState.distance
        guard let center = autoFocusCenter(bodies: bodies) else { return fallback }
        let depth =
            fallback
            + simd_dot(center - cameraState.pivot, simd_normalize(cameraState.viewDirection))
        // A centre at or behind the eye: focus just in front of it rather than at a depth the
        // composite pass has no pixels at (0 would also mean "autofocus").
        return max(depth, 1e-3)
    }

    /// The mean of the visible geometry bodies' world-space bounding-box centres, or `nil`.
    nonisolated static func autoFocusCenter(bodies: [ViewportBody]) -> SIMD3<Float>? {
        var sceneCenter = SIMD3<Float>.zero
        var count: Float = 0
        for body in bodies where body.isVisible && body.renderLayer == .geometry {
            guard let bb = body.boundingBox?.transformed(by: body.transform) else { continue }
            sceneCenter += bb.center
            count += 1
        }
        guard count > 0 else { return nil }
        return sceneCenter / count
    }

    // MARK: - SSAO depth prepass classification

    /// Whether `body` belongs in the SSAO / silhouette depth prepass.
    ///
    /// Mirrors how the main pass classifies bodies: overlay-layer bodies (manipulators, gizmos)
    /// draw in their own pass on top of everything, point clouds draw as sprites, and translucent
    /// bodies go through the sorted transparent pass without writing depth. None of them belongs
    /// in the depth the post-process reads, or they pick up silhouettes and ambient occlusion
    /// (#136 M11).
    nonisolated static func writesSSAODepth(_ body: ViewportBody) -> Bool {
        body.renderLayer == .geometry
            && body.primitiveKind != .point
            && body.effectiveMaterial.opacity >= 1.0
    }

    // MARK: - Rendering quality

    /// The ``RenderingQuality`` this renderer actually draws with.
    ///
    /// Equal to `ViewportController.renderingQuality` when the pipelines for it were built at
    /// creation. Lower when they weren't: because the device can't run it (`.maximum` needs mesh
    /// shaders, Apple9 GPU family: M3 / A17 Pro or later, and runs `.enhanced` without them),
    /// because it is above `ViewportConfiguration.renderingQuality`, the quality built for, or
    /// because tessellation pipelines failed to build. A fallback of the created quality is also
    /// logged once, when the renderer is created. Lower too with
    /// `ViewportController.debugDisableTessellation` on, and while a Low Power Mode response caps
    /// the live view's quality.
    public var effectiveRenderingQuality: RenderingQuality {
        guard let controller else {
            if meshShadersEnabled { return .maximum }
            return tessellationEnabled ? .enhanced : .standard
        }
        let refinement = surfaceRefinement(
            of: controller,
            under: lastFrameWasLive ? controller.activeLowPowerModeResponse : nil)
        if refinement.meshShaders { return .maximum }
        return refinement.tessellation ? .enhanced : .standard
    }

    /// The refined surface paths a frame of `controller` draws through under `response`.
    ///
    /// Down-only: a path the renderer did not build at creation is not available, whatever the
    /// live quality asks, and a renderer built for `.maximum` holds both.
    private func surfaceRefinement(
        of controller: ViewportController, under response: LowPowerModeResponse?
    ) -> SurfaceRefinement {
        guard !controller.debugDisableTessellation else { return .none }
        var quality = controller.renderingQuality
        if let cap = response?.maximumRenderingQuality { quality = quality.capped(at: cap) }
        return SurfaceRefinement(
            tessellation: tessellationEnabled && quality != .standard,
            meshShaders: meshShadersEnabled && quality == .maximum)
    }

    /// The one-line explanation logged when `requested` can't run, or `nil` when it runs as asked.
    ///
    /// Also non-`nil` when the quality runs but some mesh-shader pipelines failed to build: the
    /// passes that would use them (shadow, depth prepass, pick) then draw through the vertex
    /// pipelines instead.
    nonisolated static func renderingQualityFallbackReason(
        requested: RenderingQuality,
        tessellationEnabled: Bool,
        meshShadersEnabled: Bool,
        supportsMeshShaders: Bool,
        pipelineErrors: [String]
    ) -> String? {
        let effective: RenderingQuality =
            meshShadersEnabled ? .maximum : (tessellationEnabled ? .enhanced : .standard)
        if requested == effective, !pipelineErrors.isEmpty {
            return "renderingQuality .\(requested): some mesh-shader passes use the vertex "
                + "pipelines instead: " + pipelineErrors.joined(separator: "; ")
        }
        guard requested != effective, requested != .standard else { return nil }
        var why: [String] = []
        if requested == .maximum, !meshShadersEnabled {
            why.append(
                supportsMeshShaders
                    ? "mesh-shader pipelines failed to build"
                    : "this GPU has no mesh shaders (Apple9 family: M3 / A17 Pro or later)")
        }
        if !tessellationEnabled {
            why.append("tessellation pipelines failed to build")
        }
        why += pipelineErrors
        return "renderingQuality .\(requested) requested, drawing with .\(effective): "
            + why.joined(separator: "; ")
    }

    // MARK: - Shaded surface draw

    /// Cull modes the translucent pass draws each body with, in order: the far-facing triangles
    /// first, then the camera-facing ones, so a body's near wall composites over its far wall.
    ///
    /// Mesh triangles wind counter-clockwise seen from outside, which the default clockwise
    /// front-facing rule rasterises as back faces: `.back` culls the camera-facing side and
    /// leaves the far one. A mirroring `transform` (negative determinant) reverses the winding on
    /// screen, so the order is reversed for it. `OffscreenRenderer` uses the same order.
    nonisolated static func translucentCullOrder(for transform: simd_float4x4) -> [MTLCullMode] {
        let linear = simd_float3x3(
            SIMD3(transform.columns.0.x, transform.columns.0.y, transform.columns.0.z),
            SIMD3(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z),
            SIMD3(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z))
        return simd_determinant(linear) < 0 ? [.front, .back] : [.back, .front]
    }

    /// Encodes a body's shaded surface via the mesh-shader, tessellated, or standard path.
    ///
    /// The caller sets uniforms / fragment bytes / textures / depth state first. Shared by the
    /// opaque main loop and the transparent pass (#53).
    private func encodeShadedSurface(
        _ encoder: MTLRenderCommandEncoder,
        buffers: BodyBuffers,
        vertexColorMode: VertexColorMode,
        vertexColorSpace: AuthoredColorSpace,
        uniforms: inout Uniforms,
        alpha: Float,
        useMeshShaders: Bool,
        useTessellation: Bool
    ) {
        guard let vb = buffers.vertexBuffer, let ib = buffers.indexBuffer, buffers.indexCount > 0
        else { return }
        let translucent = RendererSharedSetup.surfaceBlending(alpha: alpha) == .sourceOver
        // The body's per-vertex colours (#142), bound on every shaded draw.
        let vertexColors = RendererSharedSetup.VertexColorBinding(
            mode: vertexColorMode, space: vertexColorSpace, colorBuffer: buffers.vertexColorBuffer,
            placeholder: vb, indices: ib)

        if let nb = buffers.normalBuffer {
            // Direct-mesh path (Option A): de-interleaved position@0 + normal@2, no interleave.
            encoder.setRenderPipelineState(
                translucent ? translucentDirectMeshPipeline : directMeshPipeline)
            encoder.setVertexBuffer(vb, offset: 0, index: 0)
            encoder.setVertexBuffer(nb, offset: 0, index: 2)
            RendererSharedSetup.encodeVertexColors(encoder: encoder, binding: vertexColors)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle,
                indexCount: buffers.indexCount,
                indexType: .uint32,
                indexBuffer: ib,
                indexBufferOffset: 0
            )
        } else if useMeshShaders, let ml = buffers.meshlets,
            let msPipeline = translucent ? meshShaderTranslucentPipeline : meshShaderShadedPipeline
        {
            RendererSharedSetup.encodeMeshletDraw(
                encoder: encoder, pipeline: msPipeline, meshlets: ml, uniforms: &uniforms,
                vertexColors: vertexColors)
        } else if useTessellation, let tess = buffers.tessellation,
            let tessPipeline = translucent
                ? tessellatedTranslucentPipeline : tessellatedShadedPipeline
        {
            RendererSharedSetup.encodeTessellatedDraw(
                encoder: encoder, pipeline: tessPipeline, tessellation: tess, uniforms: &uniforms,
                vertexColors: vertexColors)
        } else {
            encoder.setRenderPipelineState(translucent ? translucentShadedPipeline : shadedPipeline)
            encoder.setVertexBuffer(vb, offset: 0, index: 0)
            RendererSharedSetup.encodeVertexColors(encoder: encoder, binding: vertexColors)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle,
                indexCount: buffers.indexCount,
                indexType: .uint32,
                indexBuffer: ib,
                indexBufferOffset: 0
            )
        }
    }

    /// The PN patches a body's shaded surface is drawn from this frame through the hardware
    /// tessellator, or `nil` when it draws its plain mesh (direct mesh or no tessellation) or its
    /// meshlets (`drawnMeshlets`).
    ///
    /// Mirrors `encodeShadedSurface`'s choice, so the highlight, selection mask and outline lie
    /// on the surface actually drawn (#202).
    private func drawnPatches(
        of buffers: BodyBuffers, useMeshShaders: Bool, useTessellation: Bool
    ) -> TessellationBuffers? {
        guard buffers.normalBuffer == nil, useTessellation, tessellatedShadedPipeline != nil
        else { return nil }
        if useMeshShaders, buffers.meshlets != nil, meshShaderShadedPipeline != nil { return nil }
        return buffers.tessellation
    }

    /// Whether `encodeShadedSurface` draws a body's surface through the mesh-shader pipeline.
    private func drawsMeshShaded(_ buffers: BodyBuffers, useMeshShaders: Bool) -> Bool {
        buffers.normalBuffer == nil && useMeshShaders && buffers.meshlets != nil
            && meshShaderShadedPipeline != nil
    }

    /// The meshlets a body's shaded surface is drawn from this frame, or `nil`.
    ///
    /// `nil` when it is drawn another way. Like `drawnPatches`, so the highlight, selection mask
    /// and stencil mask follow the subdivided surface (#175).
    private func drawnMeshlets(of buffers: BodyBuffers, useMeshShaders: Bool) -> MeshletBuffers? {
        drawsMeshShaded(buffers, useMeshShaders: useMeshShaders) ? buffers.meshlets : nil
    }

    /// Composites a body's `triangleStyles` over its shaded surface (issue #25).
    ///
    /// The caller sets the depth-stencil state (`highlightDepthState`) and cull mode. Rebinds
    /// fragment buffers 1 (scene uniforms) and 2 (the style buffer). With `patches`, draws on
    /// the tessellated surface instead of the flat mesh (#202). `overMeshletSurface` biases the
    /// highlight's depth toward the viewer, so it wins its depth tie with a mesh-shader surface
    /// (#213).
    private func encodeTriangleHighlight(
        _ encoder: MTLRenderCommandEncoder,
        buffers: BodyBuffers,
        uniforms: inout Uniforms,
        patches: TessellationBuffers?,
        overMeshletSurface: Bool = false
    ) {
        guard let vb = buffers.vertexBuffer, let ib = buffers.indexBuffer,
            let styleBuf = buffers.triangleStyleBuffer, buffers.indexCount > 0
        else { return }
        if overMeshletSurface {
            RendererSharedSetup.setHighlightDepthBias(on: encoder, overMeshletSurface: true)
        }
        defer {
            if overMeshletSurface {
                RendererSharedSetup.setHighlightDepthBias(on: encoder, overMeshletSurface: false)
            }
        }
        if overMeshletSurface, let meshlets = buffers.meshlets,
            let pipeline = meshShaderHighlightPipeline
        {
            // On the subdivided mesh-shader surface the shaded pass drew (#175).
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
            encoder.setFragmentBuffer(styleBuf, offset: 0, index: 2)
            RendererSharedSetup.encodeMeshletDraw(
                encoder: encoder, pipeline: pipeline, meshlets: meshlets, uniforms: &uniforms)
            return
        }
        if let patches, let pipeline = tessellatedHighlightPipeline {
            // On the tessellated surface the shaded pass drew (#202).
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
            encoder.setFragmentBuffer(styleBuf, offset: 0, index: 2)
            RendererSharedSetup.encodeTessellatedDraw(
                encoder: encoder, pipeline: pipeline, tessellation: patches, uniforms: &uniforms)
            return
        }
        if let nb = buffers.normalBuffer {
            // Direct-mesh body: position@0 + normal@2.
            encoder.setRenderPipelineState(highlightDirectPipeline)
            encoder.setVertexBuffer(nb, offset: 0, index: 2)
        } else {
            encoder.setRenderPipelineState(highlightPipeline)
        }
        encoder.setVertexBuffer(vb, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
        encoder.setFragmentBuffer(styleBuf, offset: 0, index: 2)
        encoder.drawIndexedPrimitives(
            type: .triangle, indexCount: buffers.indexCount, indexType: .uint32,
            indexBuffer: ib, indexBufferOffset: 0)
    }

    // MARK: - Buffer Management

    private func ensureBuffers(for body: ViewportBody) {
        let currentGen = body.generation
        // A body drawn from in-place content (a heightfield) has no mesh buffers; its arrays are
        // ignored.
        if body.inPlaceContent != nil {
            bodyBufferCache.removeValue(forKey: body.id)
            bodyGeneration[body.id] = currentGen
            return
        }
        if let cachedGen = bodyGeneration[body.id], cachedGen == currentGen {
            // Geometry still valid. `triangleStyles` can be reassigned on the same body without a
            // new generation, so re-upload just the style buffer when it changed.
            if bodyStyleGeneration[body.id] != body.triangleStylesGeneration,
                var cached = bodyBufferCache[body.id]
            {
                cached.triangleStyleBuffer = makeTriangleStyleBuffer(
                    for: body, triangleCount: cached.indexCount / 3)
                bodyBufferCache[body.id] = cached
            }
            bodyStyleGeneration[body.id] = body.triangleStylesGeneration
            // Likewise `edgeColors` (#140): re-upload only the colour buffer, never the edges.
            if bodyEdgeColorGeneration[body.id] != body.edgeColorsGeneration,
                var cached = bodyBufferCache[body.id]
            {
                cached.edgeColorBuffer = EdgeSegmentStyle.makeColorBuffer(
                    device: device, colors: body.edgeColors,
                    segmentCount: cached.edgePrimitiveCount)
                bodyBufferCache[body.id] = cached
            }
            bodyEdgeColorGeneration[body.id] = body.edgeColorsGeneration
            // `vertexColorMode` is not geometry, so switching it on leaves the generation as it
            // was: upload the colours the first time a body asks for them (#142).
            if body.vertexColorMode != .ignored, var cached = bodyBufferCache[body.id],
                cached.vertexColorBuffer == nil,
                let colors = RendererSharedBuffers.makeMeshColorBuffer(
                    device: device, body: body, vertexCount: cached.vertexCount)
            {
                cached.vertexColorBuffer = colors
                bodyBufferCache[body.id] = cached
            }
            return  // buffer still valid
        }

        // Build vertex + index buffers (nil for edge-only bodies). Interleaved bodies optionally
        // get crease-aware normal smoothing first (issue #48) so meshes with flat / per-face
        // normals can be rounded by Phong tessellation: done once here (generation-gated), and
        // the tessellation patch builder reads from this vertex buffer, so smoothed normals flow
        // into the PN-triangle control points automatically. Direct-mesh bodies skip smoothing
        // (the producer supplies normals) and skip the tessellation / mesh-shader paths, which
        // consume the interleaved buffer.
        let smoothedVertexData = RendererSharedBuffers.smoothedVertexData(
            for: body,
            autoSmoothNormals: controller?.configuration.autoSmoothNormals == true,
            creaseAngle: controller?.configuration.normalSmoothingCreaseAngle ?? 0.524
        )

        let mesh = RendererSharedBuffers.makeMeshBuffers(
            device: device, body: body, interleavedVertexData: smoothedVertexData)
        let vertexBuffer = mesh.vertexBuffer
        let normalBuffer = mesh.normalBuffer
        let indexBuffer = mesh.indexBuffer
        let indexCount = mesh.indexCount
        let vertexCount = mesh.vertexCount

        // Build edge vertex buffers
        // Native lines: 2 vertices per segment (start, end)
        let nativeEdgeVertices = RendererSharedBuffers.nativeEdgeLineVertices(from: body.edges)
        let nativeEdgeVB = RendererSharedBuffers.makeEdgeBuffer(
            device: device, edgeVertices: nativeEdgeVertices)
        let nativeEdgeVertexCount = nativeEdgeVertices.count / 6
        let nativeEdgePrimitiveCount = nativeEdgeVertexCount / 2

        // Quad-expanded lines: six vertices per segment, each with a 9-float payload.
        let quadEdgeVertices = RendererSharedBuffers.quadEdgeLineVertices(from: body.edges)
        let quadEdgeVB = RendererSharedBuffers.makeEdgeBuffer(
            device: device, edgeVertices: quadEdgeVertices)
        let quadEdgeVertexCount = quadEdgeVertices.count / 9

        // Point-sprite vertices for vertex picking: each entry in body.vertices is one sprite.
        let pointVB = RendererSharedBuffers.makePointPickBuffer(
            device: device, vertices: body.vertices)
        let pointVertexCount = pointVB != nil ? body.vertices.count : 0

        // Tight position-only buffer for the visible point-cloud pass. Separate from `pointVB`
        // because the visible pass uses [[vertex_id]] indexing with no vertex descriptor: a
        // stride of 12 keeps memory bandwidth proportional to the point count rather than 2× for
        // the unused normal slots. The colour buffer is dropped when its length doesn't match.
        let pointPositionVB = RendererSharedBuffers.makePointPositionBuffer(
            device: device, vertices: body.vertices)
        let pointColorVB = RendererSharedBuffers.makePointColorBuffer(
            device: device, vertexColors: body.vertexColors, vertexCount: body.vertices.count)

        // Skip bodies with no renderable data at all. Arc-only bodies have none of
        // the baked buffers (arcs are sampled per-frame), so admit them too (#48).
        // A body that kept its `id` but lost all its geometry must drop the entry cached
        // for its previous generation, or the old buffers keep drawing (#136 M10).
        guard
            vertexBuffer != nil
                || nativeEdgeVB != nil
                || pointPositionVB != nil
                || !body.arcs.isEmpty
        else {
            bodyBufferCache.removeValue(forKey: body.id)
            bodyGeneration[body.id] = currentGen
            return
        }

        // Tessellation patches and meshlets, shared with OffscreenRenderer (#165). Direct-mesh
        // bodies get neither: both builders consume an interleaved stride-6 buffer, and a direct
        // body brings its own normals. `faceIndices` plays no part (#161). Patches read the
        // uploaded (possibly smoothed)
        // vertex buffer and meshlets the same smoothed data, so both see the smoothed normals.
        let refinement = RendererSharedBuffers.makeRefinementBuffers(
            for: body, smoothedVertexData: smoothedVertexData, mesh: mesh,
            tessellationManager: tessellationEnabled || meshShadersEnabled
                ? tessellationManager : nil,
            buildMeshlets: meshShadersEnabled,
            creaseAngle: controller?.configuration.normalSmoothingCreaseAngle ?? 0.524,
            device: device, commandQueue: commandQueue)
        let tessBuffers = refinement.tessellation
        let meshletBufs = refinement.meshlets
        #if DEBUG
            // One-shot diagnostic for the first tessellated body.
            if let tessMgr = tessellationManager, tessellationEnabled, !body.usesDirectMesh,
                indexCount > 0, !tessMgr.didLogDiagnostic
            {
                tessMgr.didLogDiagnostic = true
                let msg = """
                    ensureBuffers: body=\(body.id) tris=\(indexCount / 3) \
                    tessResult=\(tessBuffers != nil)
                    """
                NSLog("[ViewportRenderer] %@", msg)
            }
        #endif

        // Per-triangle highlight style buffer. Built only when the body has any
        // triangleStyles set; nil otherwise.
        let triStyleBuf = makeTriangleStyleBuffer(for: body, triangleCount: indexCount / 3)

        bodyBufferCache[body.id] = BodyBuffers(
            vertexBuffer: vertexBuffer,
            normalBuffer: normalBuffer,
            vertexColorBuffer: RendererSharedBuffers.makeMeshColorBuffer(
                device: device, body: body, vertexCount: vertexCount),
            indexBuffer: indexBuffer,
            indexCount: indexCount,
            edgeVertexBuffer: nativeEdgeVB,
            edgeVertexCount: nativeEdgeVertexCount,
            edgePrimitiveCount: nativeEdgePrimitiveCount,
            quadEdgeVertexBuffer: quadEdgeVB,
            quadEdgeVertexCount: quadEdgeVertexCount,
            pointVertexBuffer: pointVB,
            pointVertexCount: pointVertexCount,
            pointPositionBuffer: pointPositionVB,
            pointColorBuffer: pointColorVB,
            vertexCount: vertexCount,
            tessellation: tessBuffers,
            meshlets: meshletBufs,
            triangleStyleBuffer: triStyleBuf,
            edgeColorBuffer: EdgeSegmentStyle.makeColorBuffer(
                device: device, colors: body.edgeColors, segmentCount: nativeEdgePrimitiveCount),
            localBoundingBox: body.boundingBox
        )
        bodyGeneration[body.id] = currentGen
        bodyStyleGeneration[body.id] = body.triangleStylesGeneration
        bodyEdgeColorGeneration[body.id] = body.edgeColorsGeneration
    }

    /// The interleaved vertex data meshlets are built from, or `nil` when the body gets none.
    ///
    /// Returns the auto-smoothed data when smoothing ran (so meshlet descriptors match the vertex
    /// buffer the mesh shader reads), otherwise `body.vertexData`. Direct-mesh bodies and bodies
    /// without triangles return `nil`: the meshlet path consumes an interleaved stride-6 buffer.
    nonisolated static func meshletSourceVertexData(
        for body: ViewportBody, smoothedVertexData: [Float]?
    ) -> [Float]? {
        guard !body.usesDirectMesh, !body.vertexData.isEmpty, !body.indices.isEmpty else {
            return nil
        }
        return smoothedVertexData ?? body.vertexData
    }

    /// Forgets the load governor's factor, timings and cooldown, so the next governed frame
    /// starts at its ceiling.
    private func resetTessellationGovernor() {
        guard tessLoadGovernor != TessellationLoadGovernor() else { return }
        tessLoadGovernor = TessellationLoadGovernor()
        // A new recorder, so a frame still in flight reports to the one being dropped.
        gpuFrameTimes = GPUFrameTimeRecorder()
    }

    /// Picks this frame's uniform tessellation factor (`adaptiveTessellation == false`).
    ///
    /// For `.loadAdaptive` on a live frame (`frameBudget != nil`), steps the load governor with
    /// the last measured GPU frame time and the idle gap before it, thermal state and Low Power
    /// Mode, and has this frame's command buffer record its own GPU timing. Off-screen frames
    /// use the configured factor. `factorCap` is the Low Power Mode response's.
    private func uniformTessellationFactor(
        controller: ViewportController, maxFactor: Float, factorCap: Float, frameBudget: Double?,
        commandBuffer: MTLCommandBuffer
    ) -> Float {
        let policy = controller.uniformTessellationFactor
        var governed: Float?
        if case .loadAdaptive(let minimum) = policy, let frameBudget {
            let timing = gpuFrameTimes.latestTiming
            tessLoadGovernor = tessLoadGovernor.step(
                TessellationLoadSample(
                    gpuFrameTime: timing?.duration,
                    gpuIdleBefore: timing?.idleBefore,
                    frameBudget: frameBudget,
                    thermalState: controller.powerState.thermalState(),
                    isLowPowerModeEnabled: controller.isLowPowerModeEnabled,
                    minFactor: Float(minimum),
                    maxFactor: maxFactor,
                    factorCap: factorCap))
            governed = tessLoadGovernor.factor
            let recorder = gpuFrameTimes
            commandBuffer.addCompletedHandler { @Sendable buffer in
                recorder.record(gpuStartTime: buffer.gpuStartTime, gpuEndTime: buffer.gpuEndTime)
            }
        }
        return TessellationLoadGovernor.uniformFactor(
            policy: policy, maxFactor: min(maxFactor, factorCap), governed: governed)
    }

    /// Collects the visible bodies' tessellation buffers with each body's model matrix, the
    /// input to the per-frame tessellation-factor kernel.
    ///
    /// Also counts visible bodies that have a mesh but no tessellation data (for diagnostics).
    /// Overlay-layer bodies are left out: they always draw their plain mesh, so their factors
    /// would be computed every frame for nothing (#202), as `OffscreenRenderer` already does.
    func tessellationFactorBatch(
        for bodies: [ViewportBody]
    ) -> (batch: [(TessellationBuffers, simd_float4x4)], nonTessellatedCount: Int) {
        var batch: [(TessellationBuffers, simd_float4x4)] = []
        var nonTessellatedCount = 0
        for body in bodies where body.isVisible && body.renderLayer == .geometry {
            guard let buffers = bodyBufferCache[body.id] else { continue }
            if let tess = buffers.tessellation {
                batch.append((tess, body.transform))
            } else if buffers.indexCount > 0 {
                nonTessellatedCount += 1
            }
        }
        return (batch, nonTessellatedCount)
    }

    // MARK: - Picking

    /// Reads a pixel (or neighborhood) from the pick ID buffer and decodes the result.
    ///
    /// - Parameters:
    ///   - pixel: The pixel coordinate (in drawable pixels) to sample.
    ///   - completion: Called with the decoded `PickResult`, or `nil` for background/no hit.
    public func performPick(
        at pixel: SIMD2<Int>, completion: @escaping @Sendable (PickResult?) -> Void
    ) {
        guard let pickTexture = currentPickTexture() else {
            completion(nil)
            return
        }

        // The controller's live pick radius (0 = exact pixel, >0 = neighborhood), read per pick.
        // The controller clamps it on set; the bound is kept here as the documented 32px limit.
        let pickRadius = controller?.pickRadius ?? 0
        let radius = min(max(0, pickRadius), 32)

        if radius == 0 {
            // Fast path: exact 1x1 pixel pick
            performExactPick(at: pixel, texture: pickTexture, completion: completion)
        } else {
            // Neighborhood pick: sample (2*radius+1)² region
            performNeighborhoodPick(
                at: pixel,
                radius: radius,
                texture: pickTexture,
                completion: completion)
        }
    }

    /// The pick ID texture holding the last frame: draws that frame's pick pass into it first if
    /// no pick has since the frame (#304). `nil` before the first frame, with picking disabled, or
    /// if the pass cannot be encoded.
    ///
    /// The pass goes in a command buffer of its own, committed before the caller's blit on the
    /// same queue, and before any later frame, which may rewrite what it reads.
    private func currentPickTexture() -> MTLTexture? {
        guard let pass = framePickPass else { return nil }
        if pass.isDrawn { return pickTextureManager.texture }
        pickTextureManager.ensureSize(width: pass.width, height: pass.height)
        ensurePickDepthTexture(width: pass.width, height: pass.height)
        guard let texture = pickTextureManager.texture, let depth = pickDepthTexture,
            let commandBuffer = commandQueue.makeCommandBuffer(),
            let encoder = commandBuffer.makeRenderCommandEncoder(
                descriptor: RendererSharedSetup.makePickPassDescriptor(
                    color: texture, depth: depth))
        else { return nil }
        RendererSharedSetup.encodePickPass(
            encoder: encoder, bodies: pass.bodies, frame: pass.frame)
        encoder.endEncoding()
        // The pooled buffers it reads stay leased until it has run, whatever frames draw meanwhile.
        pass.arcLease.keep(until: commandBuffer)
        for body in pass.bodies { body.heightfield?.plan.lease?.keep(until: commandBuffer) }
        commandBuffer.addCompletedHandler { @Sendable [weak self] buffer in
            // A pass the GPU did not run (a lost device, work refused in the background) is
            // drawn again by the next pick.
            guard buffer.status == .error else { return }
            Task { @MainActor in self?.framePickPass?.isDrawn = false }
        }
        commandBuffer.commit()
        framePickPass?.isDrawn = true
        pickPassesEncoded += 1
        return texture
    }

    /// Exact 1x1 pixel pick (original implementation).
    private func performExactPick(
        at pixel: SIMD2<Int>,
        texture: MTLTexture,
        completion: @escaping @Sendable (PickResult?) -> Void
    ) {
        // Clamp to texture bounds
        let x = max(0, min(pixel.x, pickTextureManager.width - 1))
        let y = max(0, min(pixel.y, pickTextureManager.height - 1))

        let pool = pickReadbackPool
        guard let readbackBuffer = pool.acquire(byteCount: PickEncoding.bytesPerTexel) else {
            completion(nil)
            return
        }
        guard let commandBuffer = commandQueue.makeCommandBuffer(),
            let blitEncoder = commandBuffer.makeBlitCommandEncoder()
        else {
            pool.release(readbackBuffer)
            completion(nil)
            return
        }

        // Blit 1x1 region from private pick texture to this pick's own readback buffer
        blitEncoder.copy(
            from: texture,
            sourceSlice: 0,
            sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: x, y: y, z: 0),
            sourceSize: MTLSize(width: 1, height: 1, depth: 1),
            to: readbackBuffer,
            destinationOffset: 0,
            destinationBytesPerRow: PickEncoding.bytesPerTexel,
            destinationBytesPerImage: PickEncoding.bytesPerTexel
        )
        blitEncoder.endEncoding()

        let indexMap = currentIndexMap
        let layerMap = currentLayerMap
        let heightfields = currentHeightfields

        // `@Sendable` is load-bearing here, not decoration. Metal calls a completion handler on
        // its own `com.Metal.CompletionQueueDispatch` queue, never on the main thread. On an SDK
        // that does not annotate `MTLCommandBufferHandler` as Sendable, an unannotated closure
        // literal instead inherits this type's `@MainActor` isolation, and Swift 6 then asserts
        // that isolation when the handler is entered. The assertion fails on Metal's queue and
        // traps with SIGTRAP. Writing the closure `@Sendable` keeps it nonisolated on every SDK,
        // and makes the compiler check that the captures really are safe to hand to Metal.
        // See issue #110.
        commandBuffer.addCompletedHandler { @Sendable _ in
            // One RG32Uint texel: R then G in memory, so a UInt64 load is `G << 32 | R`.
            let pickValue = readbackBuffer.contents().load(as: UInt64.self)
            pool.release(readbackBuffer)
            let result = PickResult(
                pickValue: pickValue, indexMap: indexMap, layerMap: layerMap,
                heightfields: heightfields)
            Task { @MainActor in
                completion(result)
            }
        }

        commandBuffer.commit()
    }

    /// Neighborhood pick: samples a square region around the target pixel.
    ///
    /// Returns the best non-background hit, preferring edges/vertices over faces.
    private func performNeighborhoodPick(
        at pixel: SIMD2<Int>,
        radius: Int,
        texture: MTLTexture,
        completion: @escaping @Sendable (PickResult?) -> Void
    ) {
        guard
            let region = Self.clampPickNeighborhood(
                around: pixel, radius: radius,
                textureWidth: pickTextureManager.width, textureHeight: pickTextureManager.height)
        else {
            completion(nil)
            return
        }
        let (startX, startY, actualWidth, actualHeight) = region

        let bytesPerRow = Self.alignedBytesPerRow(forWidth: actualWidth)
        let totalBytes = bytesPerRow * actualHeight

        guard let commandBuffer = commandQueue.makeCommandBuffer(),
            let blitEncoder = commandBuffer.makeBlitCommandEncoder(),
            // Per-request buffer (tiny: at most 65x65 px), so an overlapping pick cannot overwrite
            // it before this completion handler reads it.
            let readbackBuffer = device.makeBuffer(length: totalBytes, options: .storageModeShared)
        else {
            completion(nil)
            return
        }

        blitEncoder.copy(
            from: texture,
            sourceSlice: 0,
            sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: startX, y: startY, z: 0),
            sourceSize: MTLSize(width: actualWidth, height: actualHeight, depth: 1),
            to: readbackBuffer,
            destinationOffset: 0,
            destinationBytesPerRow: bytesPerRow,
            destinationBytesPerImage: totalBytes
        )
        blitEncoder.endEncoding()

        let indexMap = currentIndexMap
        let layerMap = currentLayerMap
        let heightfields = currentHeightfields
        let centerX = pixel.x - startX
        let centerY = pixel.y - startY
        let kinds = controller?.pickableKinds ?? Set(PrimitiveKind.allCases)

        commandBuffer.addCompletedHandler { @Sendable _ in
            // De-stride into one flat row-major array, as performRegionPick does.
            let pickValues = PickEncoding.texels(
                from: readbackBuffer.contents(), bytesPerRow: bytesPerRow, width: actualWidth,
                height: actualHeight)
            let bestResult = Self.bestNeighborhoodPickResult(
                pickValues, width: actualWidth, center: SIMD2(centerX, centerY),
                indexMap: indexMap, layerMap: layerMap, heightfields: heightfields,
                pickableKinds: kinds)

            Task { @MainActor in
                completion(bestResult)
            }
        }

        commandBuffer.commit()
    }

    /// Reads a screen-space rectangle from the pick ID buffer in a single GPU round trip and
    /// returns the de-duplicated set of primitives it touches (issue #90).
    ///
    /// Unlike `performPick(at:)`, which blits a single pixel, this blits the whole rectangle in
    /// one command-buffer submission: one GPU round trip regardless of the rectangle's pixel
    /// count, instead of one `performPick` call per pixel. Results are occlusion-aware and
    /// pixel-accurate (including face interiors), unlike a CPU vertex-projection approximation.
    ///
    /// - Parameters:
    ///   - rect: The rectangle to sample, in drawable **pixel** coordinates, the same space as
    ///     `performPick(at:)`'s `pixel` parameter, not view points (see `MetalViewportView`'s
    ///     point→pixel conversion). Clamped to the pick texture's bounds; a rect that doesn't
    ///     intersect it completes with an empty array.
    ///   - completion: Called once with every distinct primitive under the rectangle, in scan
    ///     order of first appearance. Background pixels are excluded, so a rect entirely over
    ///     empty space completes with `[]`. Apply a `PickResultFilter` to the result the same way
    ///     you would a single `performPick` result.
    ///
    /// Each call reads back into a buffer of its own, so overlapping region picks (a new one
    /// issued before an earlier one completes) each get their own rectangle's results.
    public func performRegionPick(
        rect: CGRect, completion: @escaping @Sendable ([PickResult]) -> Void
    ) {
        readRegion(
            rect: rect,
            decode: {
                Self.decodeRegionPickResults(
                    $0.texels, indexMap: $0.indexMap, layerMap: $0.layerMap,
                    heightfields: $0.heightfields)
            }, completion: completion)
    }

    /// As `performRegionPick(rect:completion:)`, ordered by nearness to `around` and carrying
    /// each primitive's nearest pixel (issue #275): the whole nearest-first result of a touch in
    /// one readback.
    ///
    /// Returns exactly the primitives `performRegionPick(rect:completion:)` does for `rect`, one
    /// `RegionPickHit` each, nearest first. The pick settings apply as they do there: the pass
    /// writes only the kinds the display mode, `followsDisplayMode` and `pickableKinds` allow,
    /// and, as there, no `selectionFilter` is applied here (the controller applies it). See
    /// `RegionPickHit` for the metric, the tie-break and what "nearest" means where a primitive
    /// is partly hidden.
    ///
    /// - Parameters:
    ///   - rect: The rectangle to sample, in drawable **pixel** coordinates, clamped to the pick
    ///     texture as for `performRegionPick(rect:completion:)`; one that misses it completes with
    ///     `[]`.
    ///   - around: The pixel to measure from, in the same coordinates. It may lie outside `rect`
    ///     or the drawable: it is never clamped, so the distances are measured to where it is.
    ///     Any point is accepted: a coordinate beyond ±2^30 is treated as exactly ±2^30, which
    ///     orders the same as the real point for any drawable Metal can make.
    ///   - completion: Called once with the hits, nearest first. Background pixels are excluded.
    public func performRegionPick(
        rect: CGRect, around: SIMD2<Int>,
        completion: @escaping @Sendable ([RegionPickHit]) -> Void
    ) {
        readRegion(
            rect: rect,
            decode: {
                RegionPickHit.nearestFirst(
                    $0.texels, width: $0.region.width,
                    origin: SIMD2($0.region.x, $0.region.y), around: around,
                    indexMap: $0.indexMap, layerMap: $0.layerMap, heightfields: $0.heightfields)
            }, completion: completion)
    }

    /// What one region readback hands to a decoder: the clamped region's texels and the maps
    /// that name them, snapshotted when the readback was requested.
    private struct RegionReadback: Sendable {
        let texels: [UInt64]
        let region: (x: Int, y: Int, width: Int, height: Int)
        let indexMap: [Int: String]
        let layerMap: [String: PickLayer]
        let heightfields: [String: Heightfield]
    }

    /// The one region readback behind every `performRegionPick` form: clamps `rect`, blits it from
    /// the pick texture in one command buffer, de-strides it and hands it to `decode` on Metal's
    /// completion queue, then calls `completion` on the main actor.
    ///
    /// `completion` gets `[]` when no frame has drawn, `rect` misses the texture, or the buffer
    /// or command buffer cannot be made.
    private func readRegion<Output: Sendable>(
        rect: CGRect,
        decode: @escaping @Sendable (RegionReadback) -> [Output],
        completion: @escaping @Sendable ([Output]) -> Void
    ) {
        guard let pickTexture = currentPickTexture() else {
            completion([])
            return
        }

        guard
            let region = Self.clampRegionPickRect(
                rect, textureWidth: pickTextureManager.width,
                textureHeight: pickTextureManager.height
            )
        else {
            completion([])
            return
        }
        let (x, y, w, h) = region

        // Metal blit copies from a texture into a buffer expect each row on an aligned
        // stride, not necessarily a tightly-packed `width * bytesPerPixel`, so pad every row
        // rather than risk decoding garbage past row 0 on real hardware.
        let bytesPerRow = Self.alignedBytesPerRow(forWidth: w)
        let byteCount = bytesPerRow * h

        // A buffer of this request's own (issue #184): a single shared buffer let an overlapping
        // region pick blit over this one's pixels before its completion handler read them.
        let pool = pickReadbackPool
        guard let readbackBuffer = pool.acquire(byteCount: byteCount) else {
            completion([])
            return
        }
        guard let commandBuffer = commandQueue.makeCommandBuffer(),
            let blitEncoder = commandBuffer.makeBlitCommandEncoder()
        else {
            pool.release(readbackBuffer)
            completion([])
            return
        }

        // Blit the whole rectangle from the private pick texture to the readback buffer in one
        // copy: the batched alternative to N per-pixel blits.
        blitEncoder.copy(
            from: pickTexture,
            sourceSlice: 0,
            sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: x, y: y, z: 0),
            sourceSize: MTLSize(width: w, height: h, depth: 1),
            to: readbackBuffer,
            destinationOffset: 0,
            destinationBytesPerRow: bytesPerRow,
            destinationBytesPerImage: byteCount
        )
        blitEncoder.endEncoding()

        let indexMap = currentIndexMap
        let layerMap = currentLayerMap
        let heightfields = currentHeightfields

        // `@Sendable` for the same reason as in `performPick(at:)` above: this handler runs on
        // Metal's completion queue, so it must not inherit `@MainActor` isolation. See issue #110.
        commandBuffer.addCompletedHandler { @Sendable _ in
            // De-stride: read exactly the w*8 live bytes from each padded row, skipping the
            // alignment padding, into one flat row-major array for decodeRegionPickResults.
            let pickValues = PickEncoding.texels(
                from: readbackBuffer.contents(), bytesPerRow: bytesPerRow, width: w, height: h)
            pool.release(readbackBuffer)
            let results = decode(
                RegionReadback(
                    texels: pickValues, region: region, indexMap: indexMap,
                    layerMap: layerMap, heightfields: heightfields))
            Task { @MainActor in
                completion(results)
            }
        }

        commandBuffer.commit()
    }

    /// Rounds `width * bytesPerPixel` up to a 256-byte-aligned row stride, the safe
    /// conservative choice for a texture→buffer blit's `destinationBytesPerRow` (Metal's true
    /// minimum per-format alignment can be smaller, but never larger, for a plain 8-byte
    /// uncompressed format like the RG32Uint pick texture).
    nonisolated static func alignedBytesPerRow(
        forWidth width: Int, bytesPerPixel: Int = PickEncoding.bytesPerTexel
    ) -> Int {
        let alignment = 256
        let unaligned = width * bytesPerPixel
        let remainder = unaligned % alignment
        return remainder == 0 ? unaligned : unaligned + (alignment - remainder)
    }

    /// Clamps `rect` to the pick texture's bounds and returns the origin/size to blit.
    ///
    /// `rect` is in drawable pixel coordinates and is rounded outward so a fractional rect isn't
    /// under-sampled. Returns `nil` if the rect doesn't intersect the texture at all, or the
    /// texture has zero size (e.g. no frame has drawn yet).
    nonisolated static func clampRegionPickRect(
        _ rect: CGRect, textureWidth: Int, textureHeight: Int
    ) -> (x: Int, y: Int, width: Int, height: Int)? {
        let clipped = rect.intersection(
            CGRect(x: 0, y: 0, width: textureWidth, height: textureHeight))
        guard !clipped.isNull else { return nil }

        let x = max(0, Int(clipped.origin.x.rounded(.down)))
        let y = max(0, Int(clipped.origin.y.rounded(.down)))
        let w = min(textureWidth - x, max(1, Int(clipped.width.rounded(.up))))
        let h = min(textureHeight - y, max(1, Int(clipped.height.rounded(.up))))
        guard w > 0, h > 0 else { return nil }
        return (x, y, w, h)
    }

    /// Clamps the `(2 * radius + 1)²` square around `pixel` to the pick texture's bounds.
    ///
    /// Returns the origin/size to blit, or `nil` when the square misses the texture entirely or
    /// the texture has zero size (no frame drawn yet).
    nonisolated static func clampPickNeighborhood(
        around pixel: SIMD2<Int>, radius: Int, textureWidth: Int, textureHeight: Int
    ) -> (x: Int, y: Int, width: Int, height: Int)? {
        let startX = max(0, pixel.x - radius)
        let startY = max(0, pixel.y - radius)
        let endX = min(textureWidth - 1, pixel.x + radius)
        let endY = min(textureHeight - 1, pixel.y + radius)
        let width = endX - startX + 1
        let height = endY - startY + 1
        guard width > 0, height > 0 else { return nil }
        return (startX, startY, width, height)
    }

    /// Picks the best hit from a neighborhood of RG32Uint pick texels (issue #118).
    ///
    /// A vertex beats an edge, an edge beats a face; among hits of the same kind the one nearest
    /// `center` wins, and on an exact tie the first in row-major order is kept. Background and
    /// undecodable pixels are skipped, and so are kinds outside `pickableKinds`
    /// (`PickingConfiguration.pickableKinds`), which a hit on a `PickLayer.widget` body ignores.
    /// `pickValues` is flat and row-major, `width` values per row; `center` is the cursor's
    /// position within that region. Pulled out of the GPU readback path as a pure function, like
    /// `decodeRegionPickResults`, so it is testable without a live draw.
    nonisolated static func bestNeighborhoodPickResult(
        _ pickValues: [UInt64],
        width: Int,
        center: SIMD2<Int>,
        indexMap: [Int: String],
        layerMap: [String: PickLayer],
        heightfields: [String: Heightfield] = [:],
        pickableKinds: Set<PrimitiveKind> = Set(PrimitiveKind.allCases)
    ) -> PickResult? {
        guard width > 0 else { return nil }
        var bestResult: PickResult? = nil
        var bestPriority = -1
        var bestDistSq = Int.max

        for (index, pickValue) in pickValues.enumerated() {
            guard
                let result = PickResult(
                    pickValue: pickValue, indexMap: indexMap, layerMap: layerMap,
                    heightfields: heightfields)
            else {
                continue
            }
            guard pickableKinds.contains(result.kind) || result.pickLayer == .widget else {
                continue
            }

            let priority: Int
            switch result.kind {
            case .vertex: priority = 2
            case .edge: priority = 1
            case .face: priority = 0
            }

            let dx = index % width - center.x
            let dy = index / width - center.y
            let distSq = dx * dx + dy * dy
            let isCloser = priority == bestPriority && distSq < bestDistSq
            if priority > bestPriority || isCloser {
                bestPriority = priority
                bestDistSq = distSq
                bestResult = result
            }
        }
        return bestResult
    }

    /// Decodes RG32Uint pick texels into the de-duplicated primitives they represent.
    ///
    /// Input is a flat, row-major array as read back by `performRegionPick`; output keeps each
    /// primitive's first appearance, and background (no-hit) pixels are dropped. Pulled out of
    /// the GPU readback path as a pure function so the dedup/decode logic is unit-testable
    /// without a live draw (the pick texture itself is only populated by an actual frame).
    nonisolated static func decodeRegionPickResults(
        _ pickValues: [UInt64],
        indexMap: [Int: String],
        layerMap: [String: PickLayer],
        heightfields: [String: Heightfield] = [:]
    ) -> [PickResult] {
        var seen = Set<UInt64>()
        var results: [PickResult] = []
        for pickValue in pickValues {
            guard PickEncoding.isHit(pickValue), seen.insert(pickValue).inserted else { continue }
            if let result = PickResult(
                pickValue: pickValue, indexMap: indexMap, layerMap: layerMap,
                heightfields: heightfields)
            {
                results.append(result)
            }
        }
        return results
    }
}
