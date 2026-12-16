// RendererSurfaceRefinement.swift
// OCCTSwiftViewport
//
// The GPU surface-refinement paths (PN-triangle tessellation and mesh shaders) shared by
// ViewportRenderer and OffscreenRenderer: pipeline construction, per-body buffers, the frame's
// tessellation factor, and the draw calls.

@preconcurrency import Metal
import simd

// MARK: - Pipelines

extension RendererSharedSetup {

    /// Whether `quality` asks for PN-triangle tessellation (`.enhanced` and `.maximum`).
    nonisolated static func wantsTessellation(_ quality: RenderingQuality) -> Bool {
        quality == .enhanced || quality == .maximum
    }

    /// Whether `quality` asks for mesh shaders and `device` can run them.
    ///
    /// Mesh shaders need an Apple9 GPU (M3, A17 and later). Without one, `.maximum` falls back to
    /// tessellation.
    static func wantsMeshShaders(_ quality: RenderingQuality, device: MTLDevice) -> Bool {
        quality == .maximum && device.supportsFamily(.apple9)
    }

    /// Configures `descriptor` for the PN-triangle patch pipelines.
    ///
    /// `maxFactor` must already be clamped with `TessellationManager.clampedMaxFactor(_:)`.
    static func applyTessellation(to descriptor: MTLRenderPipelineDescriptor, maxFactor: Int) {
        descriptor.maxTessellationFactor = maxFactor
        descriptor.tessellationFactorStepFunction = .perPatch
        descriptor.tessellationPartitionMode = .fractionalEven
        descriptor.tessellationFactorFormat = .half
        descriptor.tessellationOutputWindingOrder = .counterClockwise
        descriptor.vertexDescriptor = nil  // Patch data is read from buffer 0 by patch_id.
    }

    /// Builds a tessellated (post-tessellation vertex function) pipeline state.
    ///
    /// Throws the device's error so a caller can report why tessellation is unavailable.
    static func makeTessellatedPipelineState(
        device: MTLDevice,
        library: MTLLibrary,
        label: String,
        vertexFunction: String,
        fragmentFunction: String,
        colorPixelFormat: MTLPixelFormat = .invalid,
        depthPixelFormat: MTLPixelFormat,
        stencilPixelFormat: MTLPixelFormat = .invalid,
        sampleCount: Int = 1,
        blending: ColorBlending = .disabled,
        maxFactor: Int
    ) throws -> MTLRenderPipelineState {
        let descriptor = renderPipelineDescriptor(
            label: label, library: library, vertexFunction: vertexFunction,
            fragmentFunction: fragmentFunction, colorPixelFormat: colorPixelFormat,
            depthPixelFormat: depthPixelFormat, stencilPixelFormat: stencilPixelFormat,
            sampleCount: sampleCount, blending: blending)
        applyTessellation(to: descriptor, maxFactor: maxFactor)
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    /// The tessellated shaded pipeline: `tessellated_vertex` + `shadedFragmentFunction` into a colour +
    /// depth/stencil main pass; `blending: .sourceOver` for per-body transparency.
    static func makeTessellatedShadedPipelineState(
        device: MTLDevice, library: MTLLibrary, sampleCount: Int, depthFormat: MTLPixelFormat,
        maxFactor: Int, blending: ColorBlending = .disabled, label: String = "tessellated_shaded"
    ) throws -> MTLRenderPipelineState {
        try makeTessellatedPipelineState(
            device: device, library: library, label: label,
            vertexFunction: "tessellated_vertex",
            fragmentFunction: shadedFragmentFunction(
                blending: blending, sampleCount: sampleCount, device: device),
            colorPixelFormat: .bgra8Unorm, depthPixelFormat: depthFormat,
            stencilPixelFormat: depthFormat, sampleCount: sampleCount, blending: blending,
            maxFactor: maxFactor)
    }

    /// The tessellated shadow-map pipeline.
    ///
    /// Its fragment function honours the section clip planes (#162).
    static func makeTessellatedShadowPipelineState(
        device: MTLDevice, library: MTLLibrary, maxFactor: Int, label: String = "tessellated_shadow"
    ) throws -> MTLRenderPipelineState {
        try makeTessellatedPipelineState(
            device: device, library: library, label: label,
            vertexFunction: "tessellated_shadow_vertex", fragmentFunction: "shadow_clip_fragment",
            depthPixelFormat: .depth32Float, maxFactor: maxFactor)
    }

    /// The tessellated SSAO / silhouette depth-prepass pipeline, honouring the clip planes.
    static func makeTessellatedDepthOnlyPipelineState(
        device: MTLDevice, library: MTLLibrary, maxFactor: Int,
        label: String = "tessellated_depth_only"
    ) throws -> MTLRenderPipelineState {
        try makeTessellatedPipelineState(
            device: device, library: library, label: label,
            vertexFunction: "tessellated_depth_vertex",
            fragmentFunction: "depth_only_clip_fragment",
            depthPixelFormat: .depth32Float, maxFactor: maxFactor)
    }

    /// The tessellated GPU-pick pipeline (live renderer only).
    static func makeTessellatedPickPipelineState(
        device: MTLDevice, library: MTLLibrary, maxFactor: Int, label: String = "tessellated_pick"
    ) throws -> MTLRenderPipelineState {
        try makeTessellatedPipelineState(
            device: device, library: library, label: label,
            vertexFunction: "tessellated_pick_vertex",
            fragmentFunction: "tessellated_pick_fragment", colorPixelFormat: .rg32Uint,
            depthPixelFormat: .depth32Float, maxFactor: maxFactor)
    }

    /// The per-triangle highlight on the tessellated surface (#202).
    ///
    /// `tessellated_highlight_vertex` + `tessellated_highlight_fragment`, blended over the shaded
    /// surface.
    static func makeTessellatedHighlightPipelineState(
        device: MTLDevice, library: MTLLibrary, sampleCount: Int, depthFormat: MTLPixelFormat,
        maxFactor: Int, label: String = "tessellated_highlight"
    ) throws -> MTLRenderPipelineState {
        try makeTessellatedPipelineState(
            device: device, library: library, label: label,
            vertexFunction: "tessellated_highlight_vertex",
            fragmentFunction: "tessellated_highlight_fragment", colorPixelFormat: .bgra8Unorm,
            depthPixelFormat: depthFormat, stencilPixelFormat: depthFormat,
            sampleCount: sampleCount, blending: .sourceOver, maxFactor: maxFactor)
    }

    /// The colourless selection stencil mask on the tessellated surface (#202).
    ///
    /// `tessellated_depth_vertex` + `depth_only_clip_fragment`, writing no colour.
    static func makeTessellatedStencilMaskPipelineState(
        device: MTLDevice, library: MTLLibrary, sampleCount: Int, depthFormat: MTLPixelFormat,
        maxFactor: Int, label: String = "tessellated_stencil_mask"
    ) throws -> MTLRenderPipelineState {
        let descriptor = renderPipelineDescriptor(
            label: label, library: library, vertexFunction: "tessellated_depth_vertex",
            fragmentFunction: "depth_only_clip_fragment", colorPixelFormat: .bgra8Unorm,
            depthPixelFormat: depthFormat, stencilPixelFormat: depthFormat,
            sampleCount: sampleCount)
        descriptor.colorAttachments[0].writeMask = []
        applyTessellation(to: descriptor, maxFactor: maxFactor)
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    /// Why a mesh-shader pipeline could not be built: its label and Metal's reason.
    struct MeshPipelineError: Error, CustomStringConvertible {
        let label: String
        let reason: String
        var description: String { "\(label): \(reason)" }
    }

    /// Builds a mesh-shader pipeline around the object function `objectFunction`, which is
    /// `meshlet_object` unless the pass binds something other than `Uniforms` there.
    ///
    /// Throws a `MeshPipelineError` when a function is missing or the device rejects the
    /// descriptor, so the caller can report it rather than fall back silently (#161).
    /// `reflected` receives the pipeline's binding reflection when given, which is how the tests
    /// read the buffer sizes the functions declare (#229).
    static func makeMeshShaderPipelineState(
        device: MTLDevice,
        library: MTLLibrary,
        objectFunction: String = "meshlet_object",
        meshFunction: String,
        fragmentFunction: String,
        colorPixelFormat: MTLPixelFormat = .invalid,
        depthPixelFormat: MTLPixelFormat,
        stencilPixelFormat: MTLPixelFormat = .invalid,
        sampleCount: Int = 1,
        blending: Bool = false,
        colorWriteMask: MTLColorWriteMask = .all,
        label: String,
        reflected: ((MTLRenderPipelineReflection) -> Void)? = nil
    ) throws -> MTLRenderPipelineState {
        guard let objectFn = library.makeFunction(name: objectFunction),
            let meshFn = library.makeFunction(name: meshFunction),
            let fragmentFn = library.makeFunction(name: fragmentFunction)
        else { throw MeshPipelineError(label: label, reason: "shader function not found") }
        let descriptor = MTLMeshRenderPipelineDescriptor()
        descriptor.label = label
        descriptor.objectFunction = objectFn
        descriptor.meshFunction = meshFn
        descriptor.fragmentFunction = fragmentFn
        if colorPixelFormat != .invalid {
            descriptor.colorAttachments[0].pixelFormat = colorPixelFormat
            descriptor.colorAttachments[0].writeMask = colorWriteMask
            if blending, let attachment = descriptor.colorAttachments[0] {
                // Per-body surface transparency (issue #53).
                apply(.sourceOver, to: attachment)
            }
        }
        descriptor.depthAttachmentPixelFormat = depthPixelFormat
        if stencilPixelFormat != .invalid {
            descriptor.stencilAttachmentPixelFormat = stencilPixelFormat
        }
        descriptor.rasterSampleCount = sampleCount
        descriptor.maxTotalThreadsPerObjectThreadgroup = 1
        descriptor.maxTotalThreadsPerMeshThreadgroup = kMeshletMeshThreads
        do {
            let (state, reflection) = try device.makeRenderPipelineState(
                descriptor: descriptor, options: reflected == nil ? [] : [.bindingInfo])
            if let reflected, let reflection { reflected(reflection) }
            return state
        } catch {
            throw MeshPipelineError(label: label, reason: error.localizedDescription)
        }
    }

    /// The mesh-shader shaded pipeline: `meshlet_mesh` + `shadedFragmentFunction`;
    /// `blending: .sourceOver` for per-body transparency.
    static func makeMeshShaderShadedPipelineState(
        device: MTLDevice, library: MTLLibrary, sampleCount: Int, depthFormat: MTLPixelFormat,
        blending: ColorBlending = .disabled, label: String = "mesh_shaded",
        reflected: ((MTLRenderPipelineReflection) -> Void)? = nil
    ) throws -> MTLRenderPipelineState {
        try makeMeshShaderPipelineState(
            device: device, library: library, meshFunction: "meshlet_mesh",
            fragmentFunction: shadedFragmentFunction(
                blending: blending, sampleCount: sampleCount, device: device),
            colorPixelFormat: .bgra8Unorm,
            depthPixelFormat: depthFormat, stencilPixelFormat: depthFormat,
            sampleCount: sampleCount, blending: blending == .sourceOver, label: label,
            reflected: reflected)
    }

    /// The mesh-shader shadow-map pipeline, honouring the section clip planes (#162).
    ///
    /// Its object function is `meshlet_shadow_object`, not `meshlet_object`: the pass binds the
    /// 128-byte `ShadowUniformsSwift` at the object and mesh uniform slots, and Metal rejects a
    /// buffer smaller than the struct the function declares there (#229).
    static func makeMeshShaderShadowPipelineState(
        device: MTLDevice, library: MTLLibrary, label: String = "mesh_shadow",
        reflected: ((MTLRenderPipelineReflection) -> Void)? = nil
    ) throws -> MTLRenderPipelineState {
        try makeMeshShaderPipelineState(
            device: device, library: library, objectFunction: "meshlet_shadow_object",
            meshFunction: "meshlet_shadow_mesh", fragmentFunction: "shadow_clip_fragment",
            depthPixelFormat: .depth32Float, label: label, reflected: reflected)
    }

    /// The mesh-shader SSAO / silhouette depth-prepass pipeline, honouring the clip planes.
    static func makeMeshShaderDepthOnlyPipelineState(
        device: MTLDevice, library: MTLLibrary, label: String = "mesh_depth_only",
        reflected: ((MTLRenderPipelineReflection) -> Void)? = nil
    ) throws -> MTLRenderPipelineState {
        try makeMeshShaderPipelineState(
            device: device, library: library, meshFunction: "meshlet_depth_mesh",
            fragmentFunction: "depth_only_clip_fragment", depthPixelFormat: .depth32Float,
            label: label, reflected: reflected)
    }

    /// The mesh-shader per-triangle highlight pipeline (#175): `meshlet_highlight_mesh` +
    /// `meshlet_highlight_fragment`, blended over the shaded surface.
    static func makeMeshShaderHighlightPipelineState(
        device: MTLDevice, library: MTLLibrary, sampleCount: Int, depthFormat: MTLPixelFormat,
        label: String = "mesh_highlight"
    ) throws -> MTLRenderPipelineState {
        try makeMeshShaderPipelineState(
            device: device, library: library, meshFunction: "meshlet_highlight_mesh",
            fragmentFunction: "meshlet_highlight_fragment", colorPixelFormat: .bgra8Unorm,
            depthPixelFormat: depthFormat, stencilPixelFormat: depthFormat,
            sampleCount: sampleCount, blending: true, label: label)
    }

    /// The colourless selection stencil mask on the mesh-shader surface (#175):
    /// `meshlet_depth_mesh` + `depth_only_clip_fragment`, writing no colour.
    static func makeMeshShaderStencilMaskPipelineState(
        device: MTLDevice, library: MTLLibrary, sampleCount: Int, depthFormat: MTLPixelFormat,
        label: String = "mesh_stencil_mask"
    ) throws -> MTLRenderPipelineState {
        try makeMeshShaderPipelineState(
            device: device, library: library, meshFunction: "meshlet_depth_mesh",
            fragmentFunction: "depth_only_clip_fragment", colorPixelFormat: .bgra8Unorm,
            depthPixelFormat: depthFormat, stencilPixelFormat: depthFormat,
            sampleCount: sampleCount, colorWriteMask: [], label: label)
    }

    // MARK: - Draws

    /// Draws a body's PN-triangle patches with `pipeline`.
    ///
    /// Binds the per-patch factor buffer, the patch data at vertex buffer 0 and `uniforms` at
    /// vertex buffer 1 (`Uniforms` for the shaded and depth paths, `ShadowUniformsSwift` for the
    /// shadow map). The caller sets fragment state and the depth-stencil state.
    ///
    /// The shaded pipeline passes `vertexColors` (#142), which adds the triangle indices at vertex
    /// buffer 2, the colours at 3 and their mode at 4. Every other pipeline leaves it `nil`.
    static func encodeTessellatedDraw<U>(
        encoder: MTLRenderCommandEncoder,
        pipeline: MTLRenderPipelineState,
        tessellation: TessellationBuffers,
        uniforms: inout U,
        vertexColors: VertexColorBinding? = nil
    ) {
        encoder.setRenderPipelineState(pipeline)
        encoder.setTessellationFactorBuffer(
            tessellation.tessFactorBuffer, offset: 0, instanceStride: 0)
        encoder.setVertexBuffer(tessellation.patchDataBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<U>.size, index: 1)
        if let vertexColors {
            encoder.setVertexBuffer(vertexColors.indices, offset: 0, index: 2)
            encodeVertexColors(encoder: encoder, binding: vertexColors)
        }
        encoder.drawPatches(
            numberOfPatchControlPoints: 3, patchStart: 0, patchCount: tessellation.patchCount,
            patchIndexBuffer: nil, patchIndexBufferOffset: 0, instanceCount: 1, baseInstance: 0)
    }

    /// The constant depth bias, in units of the smallest resolvable depth, a per-triangle highlight
    /// draws with over a mesh-shader surface.
    ///
    /// A body's meshlets are drawn by the mesh pipeline (`meshlet_mesh`), but its highlight by the
    /// plain vertex pipeline (`highlight_vertex`), with `.lessEqual` so it wins the tie with the
    /// surface underneath. The two stages compute the same clip position, yet separate shader
    /// functions are not guaranteed to round it identically, and a last-bit difference would make
    /// the highlight lose the tie in places (#213). A few units of depth toward the viewer settles
    /// it: far below anything visible (a ~1e-7 fraction of the depth range) and only applied to
    /// highlights over meshlet surfaces.
    static let meshletHighlightDepthBias: Float = -8

    /// Sets the depth bias a per-triangle highlight is drawn with: `meshletHighlightDepthBias` over
    /// a mesh-shader surface, none over any other (whose surface and highlight go through the same
    /// vertex path or the same patch evaluation).
    ///
    /// Call with `overMeshletSurface: false` after the highlight to restore the encoder.
    static func setHighlightDepthBias(
        on encoder: MTLRenderCommandEncoder, overMeshletSurface: Bool
    ) {
        encoder.setDepthBias(
            overMeshletSurface ? meshletHighlightDepthBias : 0, slopeScale: 0, clamp: 0)
    }

    /// Draws a body's meshlets with the mesh-shader `pipeline`, each triangle subdivided by its
    /// per-frame tessellation factors (#175).
    ///
    /// The object function reads the factors at buffer 2 and the mesh function the PN patches at
    /// buffer 7, both from `meshlets.tessellation`; the caller must have updated the factors
    /// this frame (`TessellationManager.updateTessFactors`). `uniforms` is bound at object
    /// buffer 1 and mesh buffer 4. The caller sets fragment state. Does nothing for meshlets
    /// built without patches.
    ///
    /// The shaded pipeline passes `vertexColors` (#142), which adds the colours at mesh buffer 5
    /// and their mode at 6. The other pipelines leave it `nil`.
    static func encodeMeshletDraw<U>(
        encoder: MTLRenderCommandEncoder,
        pipeline: MTLRenderPipelineState,
        meshlets: MeshletBuffers,
        uniforms: inout U,
        vertexColors: VertexColorBinding? = nil
    ) {
        guard let tessellation = meshlets.tessellation else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setObjectBuffer(meshlets.descriptorBuffer, offset: 0, index: 0)
        encoder.setObjectBytes(&uniforms, length: MemoryLayout<U>.size, index: 1)
        encoder.setObjectBuffer(tessellation.tessFactorBuffer, offset: 0, index: 2)
        encoder.setMeshBuffer(meshlets.descriptorBuffer, offset: 0, index: 0)
        encoder.setMeshBuffer(meshlets.vertexIndexBuffer, offset: 0, index: 2)
        encoder.setMeshBuffer(meshlets.triangleIndexBuffer, offset: 0, index: 3)
        encoder.setMeshBytes(&uniforms, length: MemoryLayout<U>.size, index: 4)
        if let vertexColors {
            var mode = vertexColors.mode
            encoder.setMeshBuffer(vertexColors.colors, offset: 0, index: 5)
            encoder.setMeshBytes(&mode, length: MemoryLayout<UInt32>.size, index: 6)
        }
        encoder.setMeshBuffer(tessellation.patchDataBuffer, offset: 0, index: 7)
        encoder.drawMeshThreadgroups(
            MTLSize(width: meshlets.meshletCount, height: 1, depth: 1),
            threadsPerObjectThreadgroup: MTLSize(width: 1, height: 1, depth: 1),
            threadsPerMeshThreadgroup: MTLSize(width: kMeshletMeshThreads, height: 1, depth: 1))
    }
}

// MARK: - Buffers and factors

extension RendererSharedBuffers {

    /// Builds the tessellation patches and meshlets a body needs for the refined surface paths.
    ///
    /// Direct-mesh bodies and edge-only bodies get neither: both builders consume the interleaved
    /// stride-6 buffer. `faceIndices` plays no part, so STL/OBJ imports and primitives without it
    /// are refined too (#161). Patches are read from `vertexBuffer` (so they see the smoothed
    /// normals) and
    /// meshlets from `smoothedVertexData` when smoothing ran, so both describe the same mesh.
    ///
    /// Meshlets subdivide their triangles from the same patches and per-frame factors (#175), so
    /// they are built only when the patches are, and carry them in `MeshletBuffers.tessellation`.
    ///
    /// - Parameters:
    ///   - body: The body the buffers are for.
    ///   - smoothedVertexData: The auto-smoothed interleaved data, or `nil` when none ran.
    ///   - mesh: The body's uploaded mesh buffers.
    ///   - tessellationManager: Builds the patches; `nil` skips tessellation and meshlets.
    ///   - buildMeshlets: Whether the mesh-shader path is in use.
    ///   - creaseAngle: `normalSmoothingCreaseAngle`; PN patches keep edges sharper than this flat.
    ///   - device: Device for the meshlet buffers.
    ///   - commandQueue: Queue for the synchronous patch-building compute pass.
    /// - Returns: The patches and meshlets, each `nil` when not built.
    @MainActor
    static func makeRefinementBuffers(
        for body: ViewportBody,
        smoothedVertexData: [Float]?,
        mesh: MeshBuffers,
        tessellationManager: TessellationManager?,
        buildMeshlets: Bool,
        creaseAngle: Float,
        device: MTLDevice,
        commandQueue: MTLCommandQueue
    ) -> (tessellation: TessellationBuffers?, meshlets: MeshletBuffers?) {
        var tessellation: TessellationBuffers?
        if let tessellationManager, !body.usesDirectMesh,
            let vb = mesh.vertexBuffer, let ib = mesh.indexBuffer, mesh.indexCount > 0
        {
            tessellation = tessellationManager.buildPatches(
                vertexBuffer: vb, indexBuffer: ib,
                triangleCount: mesh.indexCount / 3, creaseAngle: creaseAngle,
                commandQueue: commandQueue)
        }
        var meshlets: MeshletBuffers?
        if buildMeshlets, let tessellation,
            let source = ViewportRenderer.meshletSourceVertexData(
                for: body, smoothedVertexData: smoothedVertexData)
        {
            meshlets = MeshletBuilder.build(
                vertexData: source, indices: body.indices, device: device)
            meshlets?.tessellation = tessellation
        }
        return (tessellation, meshlets)
    }

    /// The configured maximum factor, clamped as the pipelines clamp it and capped to the
    /// `maxTessellationFactor` they were built with.
    ///
    /// A later `tessellationMaxFactor` raise cannot exceed the pipelines' cap.
    ///
    /// - Parameters:
    ///   - requested: The configured `tessellationMaxFactor`, before clamping.
    ///   - pipelineMaxFactor: The `maxTessellationFactor` the pipelines were built with.
    /// - Returns: The largest factor this frame may use.
    nonisolated static func cappedMaxTessellationFactor(
        requested: Int, pipelineMaxFactor: Int
    ) -> Float {
        Float(min(TessellationManager.clampedMaxFactor(requested), pipelineMaxFactor))
    }

    /// The factor the tessellation kernel caps (adaptive) or fills (uniform) patches with when no
    /// load governor runs: off-screen frames and `OffscreenRenderer`.
    ///
    /// - Parameters:
    ///   - requestedMaxFactor: The configured `tessellationMaxFactor`, before clamping.
    ///   - pipelineMaxFactor: The `maxTessellationFactor` the pipelines were built with.
    ///   - adaptive: `adaptiveTessellation`.
    ///   - policy: `uniformTessellationFactor`, used when not adaptive.
    /// - Returns: The factor passed as `maxFactor` to `TessellationManager.updateTessFactors`.
    nonisolated static func deterministicTessellationFactor(
        requestedMaxFactor: Int, pipelineMaxFactor: Int, adaptive: Bool,
        policy: UniformTessellationFactor
    ) -> Float {
        let maxFactor = cappedMaxTessellationFactor(
            requested: requestedMaxFactor, pipelineMaxFactor: pipelineMaxFactor)
        if adaptive { return maxFactor }
        return TessellationLoadGovernor.uniformFactor(
            policy: policy, maxFactor: maxFactor, governed: nil)
    }
}

// MARK: - Offscreen pipeline sets

/// Which refined surface paths a render uses, and so which per-body buffers it needs.
struct SurfaceRefinement: Hashable {
    /// PN-triangle tessellation (`.enhanced`, and `.maximum` without mesh shaders).
    var tessellation = false
    /// Mesh shaders with PN subdivision (`.maximum` on Apple9).
    var meshShaders = false

    static let none = SurfaceRefinement()
}

/// The tessellated and mesh-shader pipelines `OffscreenRenderer` uses for one sample count.
///
/// One set exists per sample count, maximum factor and mesh-shader choice (#165). Built through
/// `RendererSharedSetup` exactly as the live renderer builds them. A path whose shaded pipeline
/// fails is reported as unavailable, and its bodies draw their plain mesh.
struct RefinedPipelines {
    struct Key: Hashable {
        let sampleCount: Int
        let maxFactor: Int
        let meshShaders: Bool
    }

    let tessellatedShaded: MTLRenderPipelineState?
    /// `tessellatedShaded` with source-over blending, for translucent surfaces.
    let tessellatedTranslucent: MTLRenderPipelineState?
    let tessellatedShadow: MTLRenderPipelineState?
    let tessellatedDepthOnly: MTLRenderPipelineState?
    /// Highlight, stencil mask and selection mask on the tessellated surface (#202, #209).
    let tessellatedHighlight: MTLRenderPipelineState?
    let tessellatedStencilMask: MTLRenderPipelineState?
    let tessellatedSelectionMask: MTLRenderPipelineState?
    let meshShaded: MTLRenderPipelineState?
    /// `meshShaded` with source-over blending, for translucent surfaces.
    let meshTranslucent: MTLRenderPipelineState?
    let meshShadow: MTLRenderPipelineState?
    let meshDepthOnly: MTLRenderPipelineState?
    /// Highlight, stencil mask and selection mask on the mesh-shader surface (#175).
    let meshHighlight: MTLRenderPipelineState?
    let meshStencilMask: MTLRenderPipelineState?
    let meshSelectionMask: MTLRenderPipelineState?

    init(device: MTLDevice, library: MTLLibrary, key: Key) {
        let depthFormat: MTLPixelFormat = .depth32Float_stencil8
        func tessellated(
            _ blending: RendererSharedSetup.ColorBlending, label: String
        ) -> MTLRenderPipelineState? {
            try? RendererSharedSetup.makeTessellatedShadedPipelineState(
                device: device, library: library, sampleCount: key.sampleCount,
                depthFormat: depthFormat, maxFactor: key.maxFactor, blending: blending,
                label: label)
        }
        let opaqueTessellated = tessellated(.disabled, label: "offscreen_tessellated_shaded")
        let translucentTessellated = tessellated(
            .sourceOver, label: "offscreen_tessellated_translucent")
        // Both or neither, so opaque and translucent bodies are drawn by the same path.
        let tessellates = opaqueTessellated != nil && translucentTessellated != nil
        tessellatedShaded = tessellates ? opaqueTessellated : nil
        tessellatedTranslucent = tessellates ? translucentTessellated : nil
        tessellatedShadow = try? RendererSharedSetup.makeTessellatedShadowPipelineState(
            device: device, library: library, maxFactor: key.maxFactor,
            label: "offscreen_tessellated_shadow")
        tessellatedDepthOnly = try? RendererSharedSetup.makeTessellatedDepthOnlyPipelineState(
            device: device, library: library, maxFactor: key.maxFactor,
            label: "offscreen_tessellated_depth_only")
        tessellatedHighlight = try? RendererSharedSetup.makeTessellatedHighlightPipelineState(
            device: device, library: library, sampleCount: key.sampleCount,
            depthFormat: depthFormat, maxFactor: key.maxFactor,
            label: "offscreen_tessellated_highlight")
        tessellatedStencilMask = try? RendererSharedSetup.makeTessellatedStencilMaskPipelineState(
            device: device, library: library, sampleCount: key.sampleCount,
            depthFormat: depthFormat, maxFactor: key.maxFactor,
            label: "offscreen_tessellated_stencil_mask")
        tessellatedSelectionMask =
            RendererSharedSetup.makeSelectionMaskPipelines(
                device: device, library: library, maxTessellationFactor: key.maxFactor,
                label: "offscreen_selection_mask")?
            .tessellated
        if key.meshShaders {
            func meshSurface(
                _ blending: RendererSharedSetup.ColorBlending, label: String
            ) -> MTLRenderPipelineState? {
                try? RendererSharedSetup.makeMeshShaderShadedPipelineState(
                    device: device, library: library, sampleCount: key.sampleCount,
                    depthFormat: depthFormat, blending: blending, label: label)
            }
            let opaqueMesh = meshSurface(.disabled, label: "offscreen_mesh_shaded")
            let translucentMesh = meshSurface(.sourceOver, label: "offscreen_mesh_translucent")
            let meshes = opaqueMesh != nil && translucentMesh != nil
            meshShaded = meshes ? opaqueMesh : nil
            meshTranslucent = meshes ? translucentMesh : nil
            meshShadow = try? RendererSharedSetup.makeMeshShaderShadowPipelineState(
                device: device, library: library, label: "offscreen_mesh_shadow")
            meshDepthOnly = try? RendererSharedSetup.makeMeshShaderDepthOnlyPipelineState(
                device: device, library: library, label: "offscreen_mesh_depth_only")
            meshHighlight = try? RendererSharedSetup.makeMeshShaderHighlightPipelineState(
                device: device, library: library, sampleCount: key.sampleCount,
                depthFormat: depthFormat, label: "offscreen_mesh_highlight")
            meshStencilMask = try? RendererSharedSetup.makeMeshShaderStencilMaskPipelineState(
                device: device, library: library, sampleCount: key.sampleCount,
                depthFormat: depthFormat, label: "offscreen_mesh_stencil_mask")
            meshSelectionMask = RendererSharedSetup.makeMeshShaderSelectionMaskPipelineState(
                device: device, library: library, label: "offscreen_mesh_selection_mask")
        } else {
            meshShaded = nil
            meshTranslucent = nil
            meshShadow = nil
            meshDepthOnly = nil
            meshHighlight = nil
            meshStencilMask = nil
            meshSelectionMask = nil
        }
    }

    /// The paths these pipelines can actually draw; tessellation also needs a
    /// `TessellationManager` (`canTessellate`) to build patches and factors.
    func refinement(canTessellate: Bool) -> SurfaceRefinement {
        SurfaceRefinement(
            tessellation: canTessellate && tessellatedShaded != nil,
            // Meshlets subdivide from the PN patches and factors the manager builds (#175).
            meshShaders: canTessellate && meshShaded != nil)
    }
}
