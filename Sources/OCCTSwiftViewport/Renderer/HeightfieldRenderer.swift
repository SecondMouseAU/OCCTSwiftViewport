// HeightfieldRenderer.swift
// OCCTSwiftViewport
//
// GPU side of `Heightfield`: the height pyramid, dirty-tile uploads, per-tile level of detail and
// the instanced tile draws. Shared by the live and offscreen renderers.

import Foundation
@preconcurrency import Metal
import os
import simd

// MARK: - Layout

enum HeightfieldLayout {
    /// Cells along one side of a tile.
    static let tileCells = 64
    /// The coarsest level of detail: stride `1 << maxLevel` cells, one quad per tile.
    static let maxLevel = 6
    static let levelCount = maxLevel + 1

    static func tileCount(cells: Int) -> Int { (cells + tileCells - 1) / tileCells }

    /// Tiles drawn along a side: one quad spans two vertices, so `cells - 1` quads.
    static func drawTileCount(cells: Int) -> Int { max(1, (cells - 1 + tileCells - 1) / tileCells) }

    /// The level of detail whose cell stride is the largest not wider than `targetPixels` on
    /// screen, given how wide one cell is (`cellPixels`).
    static func level(cellPixels: Float, targetPixels: Float) -> Int {
        guard cellPixels > 0, targetPixels > 0 else { return maxLevel }
        let ratio = targetPixels / cellPixels
        guard ratio >= 1 else { return 0 }
        return min(maxLevel, Int(log2(ratio).rounded(.down)))
    }
}

// MARK: - Shader mirrors

/// Mirrors `HeightfieldParams` in Shaders.metal.
///
/// Stride 48.
struct HeightfieldDrawParams {
    var size: SIMD2<UInt32>
    var level: UInt32
    var quads: UInt32
    var cellSize: SIMD2<Float>
    var origin: SIMD2<Float>
    var rampMode: UInt32
    /// Which part of the field a draw is.
    ///
    /// 0 for the sheet. A skirt draw: 1 to 4 a wall (-X, +X, -Y, +Y), 5 the base.
    var part: UInt32 = 0
    /// The skirt's base height, read by the skirt draws only.
    var baseHeight: Float = 0
    var pad2: UInt32 = 0
}

/// Mirrors `HeightfieldTile`.
///
/// Stride 16.
struct HeightfieldTileInstance {
    var origin: SIMD2<UInt32>
    /// The levels shared with neighbours, 3 bits each (edges, then corners), and from bit 24 the
    /// `.wireframe` lattice borders the tile draws for its neighbours
    /// (`HeightfieldLayout.latticeBorders`); 0 there in every other display mode.
    var levels: UInt32
    /// The lattice line pitch, a power of two of cells (see `HeightfieldLayout.latticeLevel`); 0 in
    /// every display mode that draws no lattice (all but `.wireframe` and `.shadedWithEdges`).
    var lattice: UInt32 = 0
}

/// Mirrors `HeightfieldPyramidParams`.
///
/// Stride 32.
struct HeightfieldPyramidParams {
    var size: SIMD2<UInt32>
    var level: UInt32
    var tileTexels: UInt32
    var tileCount: UInt32
    var pad0: UInt32 = 0
    var pad1: UInt32 = 0
    var pad2: UInt32 = 0
}

// MARK: - Shared resources

/// A render pipeline built on first use, so a renderer that never picks a heightfield never
/// compiles the pick pipeline.
final class LazyPipeline {
    private var state: MTLRenderPipelineState?
    private var built = false
    private let make: () -> MTLRenderPipelineState?

    init(make: @escaping () -> MTLRenderPipelineState?) { self.make = make }

    /// Whether `value` has been asked for, which is when the pipeline is compiled.
    var isBuilt: Bool { built }

    var value: MTLRenderPipelineState? {
        if !built {
            state = make()
            built = true
        }
        return state
    }
}

/// What every heightfield of one renderer shares: the pyramid kernel and the per-level index
/// buffers of a tile.
final class HeightfieldShared {
    let pyramidPipeline: MTLComputePipelineState
    /// The face-pick pipeline: `heightfield_pick_vertex` + `heightfield_pick_fragment`, which
    /// stamps the cell index.
    let pickPipeline: LazyPipeline
    /// The lattice-pick pipeline for `.wireframe`: `heightfield_lattice_vertex` +
    /// `heightfield_lattice_pick_fragment`, which stamps the cell index on the lattice lines only.
    let latticePickPipeline: LazyPipeline
    /// `uint16` triangle indices of an `n x n`-quad tile grid, per level (`n = 64 >> level`).
    let indexBuffers: [MTLBuffer]
    let indexCounts: [Int]
    /// What the skirt draws share: its pick pipeline and the index buffers of a tile's wall.
    let skirt: HeightfieldSkirtShared

    init?(device: MTLDevice, library: MTLLibrary) {
        guard let function = library.makeFunction(name: "heightfield_build_pyramid"),
            let pipeline = try? device.makeComputePipelineState(function: function),
            let skirt = HeightfieldSkirtShared(device: device, library: library)
        else { return nil }
        pyramidPipeline = pipeline
        self.skirt = skirt
        pickPipeline = LazyPipeline {
            RendererSharedSetup.makePipelineState(
                device: device, label: "pick_heightfield", library: library,
                vertexFunction: "heightfield_pick_vertex",
                fragmentFunction: "heightfield_pick_fragment",
                colorPixelFormat: PickPipelines.colorPixelFormat,
                depthPixelFormat: PickPipelines.depthPixelFormat)
        }
        latticePickPipeline = LazyPipeline {
            RendererSharedSetup.makePipelineState(
                device: device, label: "pick_heightfield_lattice", library: library,
                vertexFunction: "heightfield_lattice_vertex",
                fragmentFunction: "heightfield_lattice_pick_fragment",
                colorPixelFormat: PickPipelines.colorPixelFormat,
                depthPixelFormat: PickPipelines.depthPixelFormat)
        }
        var buffers: [MTLBuffer] = []
        var counts: [Int] = []
        for level in 0..<HeightfieldLayout.levelCount {
            let n = HeightfieldLayout.tileCells >> level
            var indices: [UInt16] = []
            indices.reserveCapacity(n * n * 6)
            for j in 0..<n {
                for i in 0..<n {
                    let v00 = UInt16(j * (n + 1) + i)
                    let v10 = v00 + 1
                    let v01 = v00 + UInt16(n + 1)
                    let v11 = v01 + 1
                    indices += [v00, v10, v11, v00, v11, v01]
                }
            }
            guard
                let buffer = indices.withUnsafeBytes({
                    device.makeBuffer(
                        bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
                })
            else { return nil }
            buffers.append(buffer)
            counts.append(indices.count)
        }
        indexBuffers = buffers
        indexCounts = counts
    }
}

/// The render pipelines of the heightfield passes for one sample count.
struct HeightfieldPipelines {
    /// The surface and skirt of an opaque field.
    let shaded: HeightfieldPipeline
    /// `shaded` with source-over blending, for a translucent one.
    let translucent: HeightfieldPipeline
    /// The `.wireframe` lattice, built on first use so a renderer that never draws one never
    /// compiles it.
    let lattice: LazyPipeline
    /// The lattice over the shaded surface in `.shadedWithEdges`, built on first use.
    ///
    /// Its vertex function pulls the lines toward the viewer and its fragment function colours them
    /// as a mesh's edges. They are entry points of their own (#263), so `.wireframe` and the
    /// lattice pick stay as they were.
    let latticeOverSurface: LazyPipeline

    init?(device: MTLDevice, library: MTLLibrary, sampleCount: Int, depthFormat: MTLPixelFormat) {
        func surface(
            _ blending: RendererSharedSetup.ColorBlending, suffix: String
        ) -> HeightfieldPipeline? {
            guard
                let sheet = RendererSharedSetup.makePipelineState(
                    device: device, label: "heightfield_\(suffix)", library: library,
                    vertexFunction: "heightfield_vertex",
                    fragmentFunction: "heightfield_fragment",
                    colorPixelFormat: .bgra8Unorm, depthPixelFormat: depthFormat,
                    stencilPixelFormat: depthFormat, sampleCount: sampleCount, blending: blending)
            else { return nil }
            // The skirt and the pipelines of a field with empty cells, built on first use.
            func onDemand(_ name: String, vertex: String, fragment: String) -> LazyPipeline {
                LazyPipeline {
                    RendererSharedSetup.makePipelineState(
                        device: device, label: "heightfield_\(name)_\(suffix)", library: library,
                        vertexFunction: vertex, fragmentFunction: fragment,
                        colorPixelFormat: .bgra8Unorm, depthPixelFormat: depthFormat,
                        stencilPixelFormat: depthFormat, sampleCount: sampleCount,
                        blending: blending)
                }
            }
            return HeightfieldPipeline(
                sheet: sheet,
                skirt: onDemand(
                    "skirt", vertex: "heightfield_skirt_vertex",
                    fragment: "heightfield_skirt_fragment"),
                holeSkirt: onDemand(
                    "hole_skirt", vertex: "heightfield_hole_skirt_vertex",
                    fragment: "heightfield_skirt_fragment"),
                holeSheet: onDemand(
                    "hole", vertex: "heightfield_vertex", fragment: "heightfield_hole_fragment"))
        }
        guard let shaded = surface(.disabled, suffix: "shaded"),
            let translucent = surface(.sourceOver, suffix: "translucent")
        else { return nil }
        self.shaded = shaded
        self.translucent = translucent
        lattice = LazyPipeline {
            RendererSharedSetup.makePipelineState(
                device: device, label: "heightfield_lattice", library: library,
                vertexFunction: "heightfield_lattice_vertex",
                fragmentFunction: "heightfield_lattice_fragment",
                colorPixelFormat: .bgra8Unorm, depthPixelFormat: depthFormat,
                stencilPixelFormat: depthFormat, sampleCount: sampleCount, blending: .sourceOver)
        }
        latticeOverSurface = LazyPipeline {
            RendererSharedSetup.makePipelineState(
                device: device, label: "heightfield_lattice_surface", library: library,
                vertexFunction: "heightfield_lattice_surface_vertex",
                fragmentFunction: "heightfield_lattice_surface_fragment",
                colorPixelFormat: .bgra8Unorm, depthPixelFormat: depthFormat,
                stencilPixelFormat: depthFormat, sampleCount: sampleCount, blending: .sourceOver)
        }
    }
}

// MARK: - Frame plan

/// How the camera sees a heightfield body, for choosing each tile's level of detail.
struct HeightfieldView {
    var model: simd_float4x4
    var view: simd_float4x4
    var projection: simd_float4x4
    var viewportHeight: Float
    /// A mesh cell is at most about this wide on screen.
    var targetPixels: Float = 4
    /// Draws every tile at this level (tests).
    var forcedLevel: Int?
    /// Skips tiles outside the view frustum.
    var cull = true
    /// World-space section planes (`dot(n, p) + w < 0` is clipped); a tile wholly behind one is
    /// not drawn.
    var clipPlanes: [SIMD4<Float>] = []
    /// The on-screen spacing of lattice lines, in pixels; `nil` when no lattice is drawn
    /// (`HeightfieldDrawSet.plansLattice(in:)`), which leaves every tile's lattice pitch at 0.
    var latticePixels: Float?
    /// The field's skirt as of this frame, which extends the tiles' culling boxes down to its base
    /// and gives the plan its wall instances; `nil` for a field with none.
    var skirt: HeightfieldSkirt?
}

/// The light's view of the scene, for choosing which tiles cast shadows the camera can see.
struct HeightfieldShadowView {
    var lightViewProjection: simd_float4x4
    /// The direction the light travels.
    var lightDirection: SIMD3<Float>
    /// The shadow map's side, in texels.
    var mapSize: Int
    /// How far a shadow can fall: the scene's diagonal.
    var reach: Float
    /// World bounds of the scene, which a shadow cannot leave; `nil` for unbounded.
    var sceneBounds: BoundingBox?
}

/// The tiles of one heightfield to draw this frame, grouped by level.
struct HeightfieldDrawPlan {
    var instanceBuffer: MTLBuffer?
    /// First instance and instance count per level.
    var ranges: [(first: Int, count: Int)]
    var levelHistogram: [Int]
    /// The skirt's walls and base for this frame; `nil` for a field with no skirt.
    var skirt: HeightfieldSkirtPlan?
    /// The tiles with empty cells; `nil` for a field with none.
    var holes: HeightfieldHolePlan?
    /// Holds `instanceBuffer` out of its pool while this plan may still be drawn from.
    var lease: FrameBufferLease?
    var tileCount: Int { levelHistogram.reduce(0, +) }
}

/// The level of detail of every tile of a heightfield for one camera, before any culling.
struct HeightfieldTileLevels {
    let cols: Int
    let rows: Int
    /// Per tile, row-major.
    var levels: [UInt8]
    /// Each tile's lattice line pitch as a power of two of cells (0 unless a lattice is planned).
    var lattice: [UInt8]
    /// Whether the camera's frustum reaches each tile and no section plane clips it away.
    var cameraVisible: [Bool]
    /// Whether the camera's frustum reaches each tile.
    var inFrustum: [Bool]
    /// Whether the tile is not wholly behind a section plane.
    var unclipped: [Bool]
    /// Each tile's world-space bounds.
    var worldBoxes: [BoundingBox]
    /// World size of one cell, the larger axis.
    let worldCell: Float
    /// The skirt the tiles were planned with (`HeightfieldView.skirt`).
    var skirt: HeightfieldSkirt?
    /// The tiles with empty cells, which are planned at level 0; `nil` for a field with none.
    var holes: HeightfieldHoles?

    /// Whether tile `index` has an empty cell.
    func isHoley(_ index: Int) -> Bool { holes?.isHoleyTile[index] ?? false }
}

/// Everything the encoders need to draw one planned heightfield, as plain values.
///
/// Built on the main actor by `HeightfieldGPU.drawSet(plan:)`; the encoders, including the shared
/// pick pass, which is not main-actor isolated, only read it.
struct HeightfieldDrawSet {
    let plan: HeightfieldDrawPlan
    let heights: MTLTexture
    let attributes: MTLTexture
    let ramp: MTLBuffer
    let params: HeightfieldDrawParams
    let indexBuffers: [MTLBuffer]
    let indexCounts: [Int]
    let pickPipeline: LazyPipeline
    let latticePickPipeline: LazyPipeline
    let skirtShared: HeightfieldSkirtShared
    /// The cull mode that leaves the skirt's far-facing triangles undrawn this frame.
    ///
    /// Set where nothing can show through them (`HeightfieldSkirtCulling`), and `nil` otherwise, which
    /// draws them. Set for the camera's draw set only, and used by the passes that ask for it.
    var skirtFarFaceCull: MTLCullMode?

    /// Draws every planned tile with the shaded pipeline.
    ///
    /// The caller binds the matcap, shadow map and image-based-lighting textures (fragment
    /// slots 0 to 4) and the depth-stencil state; this binds the pipeline, the uniforms, the
    /// field's textures and ramp. `leavesSkirtFarFacesUndrawn` is for the opaque pass, which draws the
    /// sheet and the skirt together, depth tested; a translucent or overlay draw leaves it `false`.
    func encodeShaded(
        encoder: MTLRenderCommandEncoder, pipeline: HeightfieldPipeline,
        uniforms: inout Uniforms, bodyUniforms: inout BodyUniforms,
        leavesSkirtFarFacesUndrawn: Bool = false
    ) {
        // With empty cells the normal at a cell beside one must not read it, which is a fragment
        // function of its own.
        encoder.setRenderPipelineState(
            (plan.holes == nil ? nil : pipeline.holeSheet?.value) ?? pipeline.sheet)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
        encoder.setFragmentBytes(&bodyUniforms, length: MemoryLayout<BodyUniforms>.size, index: 2)
        encoder.setVertexTexture(heights, index: 0)
        encoder.setFragmentTexture(heights, index: 5)
        encoder.setFragmentTexture(attributes, index: 6)
        encoder.setFragmentBuffer(ramp, offset: 0, index: 4)
        encodeDraws(encoder: encoder, setFragmentParams: true)
        encodeSkirtShaded(
            encoder: encoder, pipeline: pipeline, bodyUniforms: bodyUniforms,
            leavesFarFacesUndrawn: leavesSkirtFarFacesUndrawn)
    }

    /// Stamps every planned tile into the pick target with the pick pipeline.
    ///
    /// The caller sets the depth-stencil state.
    func encodePick(
        encoder: MTLRenderCommandEncoder, pipeline: MTLRenderPipelineState,
        uniforms: inout Uniforms, bodyUniforms: inout BodyUniforms
    ) {
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
        encoder.setFragmentBytes(&bodyUniforms, length: MemoryLayout<BodyUniforms>.size, index: 2)
        encoder.setVertexTexture(heights, index: 0)
        encodeDraws(encoder: encoder, setFragmentParams: true)
        encodeSkirt(
            encoder: encoder, pipeline: skirtShared.pickPipeline,
            holePipeline: skirtShared.holePickPipeline, setFragmentParams: true)
    }

    /// Draws every planned tile into the shadow map with the shadow pipeline.
    ///
    /// The fragment stage reads the scene uniforms at buffer 1, which the caller has bound for the
    /// pass.
    func encodeShadow(
        encoder: MTLRenderCommandEncoder, pipeline: HeightfieldPipeline,
        uniforms: inout ShadowUniformsSwift
    ) {
        encoder.setRenderPipelineState(pipeline.sheet)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<ShadowUniformsSwift>.size, index: 1)
        encoder.setVertexTexture(heights, index: 0)
        encodeDraws(encoder: encoder, setFragmentParams: false)
        encodeSkirt(
            encoder: encoder, pipeline: pipeline.skirt, holePipeline: pipeline.holeSkirt,
            setFragmentParams: false)
    }

    /// Draws every planned tile into the SSAO and silhouette depth target.
    ///
    /// `leavesSkirtFarFacesUndrawn` is for the depth prepass, where the sheet and the skirt are
    /// depth tested together; the selection mask, which marks the silhouette, leaves it `false`.
    func encodeDepth(
        encoder: MTLRenderCommandEncoder, pipeline: HeightfieldPipeline,
        uniforms: inout Uniforms, leavesSkirtFarFacesUndrawn: Bool = false
    ) {
        encoder.setRenderPipelineState(pipeline.sheet)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 1)
        encoder.setVertexTexture(heights, index: 0)
        encodeDraws(encoder: encoder, setFragmentParams: false)
        encodeSkirt(
            encoder: encoder, pipeline: pipeline.skirt, holePipeline: pipeline.holeSkirt,
            setFragmentParams: false, leavesFarFacesUndrawn: leavesSkirtFarFacesUndrawn)
    }

    /// Issues one instanced indexed draw per level of detail present, with the vertex stage's
    /// height texture and the pipeline already bound.
    func encodeDraws(encoder: MTLRenderCommandEncoder, setFragmentParams: Bool) {
        guard let instances = plan.instanceBuffer else { return }
        let stride = MemoryLayout<HeightfieldTileInstance>.stride
        for level in 0..<HeightfieldLayout.levelCount where plan.ranges[level].count > 0 {
            var drawParams = params
            drawParams.level = UInt32(level)
            drawParams.quads = UInt32(HeightfieldLayout.tileCells >> level)
            encoder.setVertexBuffer(
                instances, offset: plan.ranges[level].first * stride, index: 2)
            encoder.setVertexBytes(
                &drawParams, length: MemoryLayout<HeightfieldDrawParams>.size, index: 3)
            if setFragmentParams {
                encoder.setFragmentBytes(
                    &drawParams, length: MemoryLayout<HeightfieldDrawParams>.size, index: 3)
            }
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: indexCounts[level], indexType: .uint16,
                indexBuffer: indexBuffers[level], indexBufferOffset: 0,
                instanceCount: plan.ranges[level].count)
        }
        encodeHoleDraws(encoder: encoder, setFragmentParams: setFragmentParams)
    }
}

/// One deferred translucent surface of the sorted transparent pass: a mesh body or a heightfield.
enum TransparentSurface<Buffers> {
    case mesh(body: ViewportBody, buffers: Buffers, objectIndex: UInt32)
    case heightfield(HeightfieldRenderCache.Entry)

    /// The world position the surfaces are depth-sorted by.
    func worldCenter(meshBounds: (ViewportBody, Buffers) -> BoundingBox?) -> SIMD3<Float> {
        switch self {
        case .mesh(let body, let buffers, _):
            return RendererSharedSetup.worldCenter(
                of: meshBounds(body, buffers), transform: body.transform)
        case .heightfield(let entry):
            return RendererSharedSetup.worldCenter(
                of: entry.body.boundingBox, transform: entry.body.transform)
        }
    }
}

// MARK: - Per-renderer cache

/// What one renderer keeps for all of its heightfield bodies: the shared kernel and index
/// buffers, the pipelines per sample count, one `HeightfieldGPU` per body id, and the pool the
/// per-frame instance buffers come from.
@MainActor
final class HeightfieldRenderCache {

    /// One heightfield body to draw this frame.
    struct Entry {
        let body: ViewportBody
        /// The body's draw-order pick index (its ordinal among the visible bodies).
        let objectIndex: UInt32
        let state: HeightfieldGPU
        /// The tiles the camera sees.
        let draw: HeightfieldDrawSet
        /// The tiles whose shadows the camera can see; `nil` when shadows are off.
        let shadowDraw: HeightfieldDrawSet?
    }

    private let device: MTLDevice
    private let library: MTLLibrary
    private var shared: HeightfieldShared?
    private var pipelinesBySamples: [Int: HeightfieldPipelines] = [:]
    private var shadowPipeline: HeightfieldPipeline?
    private var depthPipeline: HeightfieldPipeline?
    private var selectionMaskPipeline: HeightfieldPipeline?
    private var stencilPipelinesBySamples: [Int: HeightfieldPipeline] = [:]
    private(set) var states: [String: HeightfieldGPU] = [:]
    private(set) lazy var planPool = FrameBufferPool(device: device)

    /// Draws every tile at this level (tests).
    var forcedLevel: Int?
    /// `HeightfieldLayout.maxHolePatches` outside tests; set before the first frame.
    var maxHolePatches = HeightfieldLayout.maxHolePatches
    /// Whether a skirt's far-facing triangles are left undrawn where nothing can show through them
    /// (#284); `.automatic` outside tests.
    var skirtCulling: SkirtCullingPolicy = .automatic
    /// Fields whose GPU state could not be built, so each is reported once rather than every frame.
    private var failedFields: Set<ObjectIdentifier> = []
    /// How many fields the GPU path has failed to build; exposed for tests.
    private(set) var failureCount = 0

    private static let log = Logger(subsystem: "OCCTSwiftViewport", category: "Heightfield")

    init(device: MTLDevice, library: MTLLibrary) {
        self.device = device
        self.library = library
    }

    func pipelines(sampleCount: Int, depthFormat: MTLPixelFormat) -> HeightfieldPipelines? {
        if let cached = pipelinesBySamples[sampleCount] { return cached }
        guard
            let built = HeightfieldPipelines(
                device: device, library: library, sampleCount: sampleCount,
                depthFormat: depthFormat)
        else { return nil }
        pipelinesBySamples[sampleCount] = built
        return built
    }

    /// The shadow-map pipeline (depth only): `heightfield_shadow_vertex` + `shadow_clip_fragment`,
    /// and the skirt's, which swaps in `heightfield_skirt_shadow_vertex`.
    func shadowPipelineState() -> HeightfieldPipeline? {
        if let shadowPipeline { return shadowPipeline }
        shadowPipeline = makePipeline(
            label: "heightfield_shadow", vertex: "heightfield_shadow_vertex",
            skirtVertex: "heightfield_skirt_shadow_vertex",
            holeSkirtVertex: "heightfield_hole_skirt_shadow_vertex",
            fragment: "shadow_clip_fragment", depthPixelFormat: .depth32Float)
        return shadowPipeline
    }

    /// The SSAO and silhouette depth prepass pipeline (depth only).
    func depthPipelineState() -> HeightfieldPipeline? {
        if let depthPipeline { return depthPipeline }
        depthPipeline = makePipeline(
            label: "heightfield_depth", vertex: "heightfield_depth_vertex",
            skirtVertex: "heightfield_skirt_depth_vertex",
            holeSkirtVertex: "heightfield_hole_skirt_depth_vertex",
            fragment: "depth_only_clip_fragment", depthPixelFormat: .depth32Float)
        return depthPipeline
    }

    /// The selection-mask pipeline: `heightfield_depth_vertex` + `selection_mask_fragment`,
    /// single-sample `.r8Uint` colour and no depth.
    func selectionMaskPipelineState() -> HeightfieldPipeline? {
        if let selectionMaskPipeline { return selectionMaskPipeline }
        selectionMaskPipeline = makePipeline(
            label: "heightfield_selection_mask", vertex: "heightfield_depth_vertex",
            skirtVertex: "heightfield_skirt_depth_vertex",
            holeSkirtVertex: "heightfield_hole_skirt_depth_vertex",
            fragment: "selection_mask_fragment",
            colorPixelFormat: RendererSharedSetup.selectionMaskPixelFormat,
            depthPixelFormat: .invalid)
        return selectionMaskPipeline
    }

    /// The stencil-mark pipeline of the selection outline: writes no colour, so the main pass
    /// stencil marks the silhouette.
    func stencilMarkPipelineState(sampleCount: Int, depthFormat: MTLPixelFormat)
        -> HeightfieldPipeline?
    {
        if let cached = stencilPipelinesBySamples[sampleCount] { return cached }
        let device = device
        let library = library
        func make(vertex: String) -> MTLRenderPipelineState? {
            let descriptor = RendererSharedSetup.renderPipelineDescriptor(
                label: "heightfield_stencil_mark", library: library, vertexFunction: vertex,
                fragmentFunction: "depth_only_clip_fragment", colorPixelFormat: .bgra8Unorm,
                depthPixelFormat: depthFormat, stencilPixelFormat: depthFormat,
                sampleCount: sampleCount, blending: .disabled, vertexDescriptor: nil)
            descriptor.colorAttachments[0].writeMask = []
            return
                RendererSharedSetup
                .makeRenderPipelineStateReporting(device: device, descriptor: descriptor)
        }
        guard let sheet = make(vertex: "heightfield_depth_vertex") else { return nil }
        let pipeline = HeightfieldPipeline(
            sheet: sheet, skirt: LazyPipeline { make(vertex: "heightfield_skirt_depth_vertex") },
            holeSkirt: LazyPipeline { make(vertex: "heightfield_hole_skirt_depth_vertex") })
        stencilPipelinesBySamples[sampleCount] = pipeline
        return pipeline
    }

    /// A pass's pipeline for the sheet (`vertex`) and, built on first use, for the skirt
    /// (`skirtVertex`) and the skirt of a field with empty cells (`holeSkirtVertex`), which differ
    /// only in the vertex function.
    private func makePipeline(
        label: String, vertex: String, skirtVertex: String, holeSkirtVertex: String,
        fragment: String, colorPixelFormat: MTLPixelFormat = .invalid,
        depthPixelFormat: MTLPixelFormat
    ) -> HeightfieldPipeline? {
        let device = device
        let library = library
        guard
            let sheet = RendererSharedSetup.makePipelineState(
                device: device, label: label, library: library, vertexFunction: vertex,
                fragmentFunction: fragment, colorPixelFormat: colorPixelFormat,
                depthPixelFormat: depthPixelFormat)
        else { return nil }
        func makeSkirt(suffix: String, vertex: String) -> LazyPipeline {
            LazyPipeline {
                RendererSharedSetup.makePipelineState(
                    device: device, label: label + suffix, library: library,
                    vertexFunction: vertex, fragmentFunction: fragment,
                    colorPixelFormat: colorPixelFormat, depthPixelFormat: depthPixelFormat)
            }
        }
        return HeightfieldPipeline(
            sheet: sheet, skirt: makeSkirt(suffix: "_skirt", vertex: skirtVertex),
            holeSkirt: makeSkirt(suffix: "_hole_skirt", vertex: holeSkirtVertex))
    }

    /// Creates or refreshes the GPU state of every visible heightfield body, drops the state of
    /// bodies no longer passed, encodes the pending uploads at the head of `commandBuffer`, and
    /// plans each body's tiles for this camera.
    func prepare(
        bodies: [ViewportBody], commandBuffer: MTLCommandBuffer, view: simd_float4x4,
        projection: simd_float4x4, viewportHeight: Float, meshCellPixels: Float,
        latticePixels: Float? = nil, clipPlanes: [SIMD4<Float>] = [],
        shadow: HeightfieldShadowView? = nil
    ) -> [Entry] {
        let targetPixels = min(
            max(meshCellPixels, Heightfield.meshCellPixelsRange.lowerBound),
            Heightfield.meshCellPixelsRange.upperBound)
        // A NaN passes through `min` and `max`, so it takes the default.
        let latticeTarget = latticePixels.map {
            $0.isNaN
                ? Heightfield.defaultLatticePixels
                : min(
                    max($0, Heightfield.latticePixelsRange.lowerBound),
                    Heightfield.latticePixelsRange.upperBound)
        }
        var entries: [Entry] = []
        var active = Set<String>()
        var objectIndex: UInt32 = 0
        for body in bodies {
            guard let field = body.heightfield else {
                if body.isVisible { objectIndex += 1 }
                continue
            }
            active.insert(body.id)
            guard body.isVisible else {
                // A hidden field gets no updates, so nothing else would free these.
                states[body.id]?.releaseKeptStaging()
                continue
            }
            let index = objectIndex
            objectIndex += 1
            if shared == nil { shared = HeightfieldShared(device: device, library: library) }
            guard let shared else { continue }
            if states[body.id]?.field !== field {
                states[body.id] = nil
                if !failedFields.contains(ObjectIdentifier(field)) {
                    states[body.id] = HeightfieldGPU(field: field, device: device, shared: shared)
                    if states[body.id] == nil { reportFailure(of: field, bodyID: body.id) }
                }
            }
            guard let state = states[body.id] else { continue }
            state.maxHolePatches = maxHolePatches
            state.encodeUpdates(commandBuffer: commandBuffer)
            let planView = HeightfieldView(
                model: body.transform, view: view, projection: projection,
                viewportHeight: viewportHeight, targetPixels: targetPixels,
                forcedLevel: forcedLevel, clipPlanes: clipPlanes, latticePixels: latticeTarget,
                skirt: field.skirt)
            let levels = state.computeLevels(view: planView)
            let plan = state.pack(
                levels: levels, mask: levels.cameraVisible, pool: planPool,
                commandBuffer: commandBuffer)
            state.lastPlan = plan
            var shadowDraw: HeightfieldDrawSet?
            if let shadow, body.renderLayer == .geometry {
                let shadowPlan = state.makeShadowPlan(
                    levels: levels, view: planView, shadow: shadow, pool: planPool,
                    commandBuffer: commandBuffer)
                state.lastShadowPlan = shadowPlan
                shadowDraw = state.drawSet(plan: shadowPlan)
            } else {
                state.lastShadowPlan = nil
            }
            var draw = state.drawSet(plan: plan)
            switch skirtCulling {
            case .automatic:
                draw.skirtFarFaceCull = HeightfieldSkirtCulling.farFaceCull(
                    for: field, view: planView)
            case .never:
                break
            case .always:
                let order = ViewportRenderer.translucentCullOrder(for: body.transform)
                draw.skirtFarFaceCull = field.skirt == nil ? nil : order[1]
            }
            state.lastSkirtFarFaceCull = draw.skirtFarFaceCull
            entries.append(
                Entry(
                    body: body, objectIndex: index, state: state, draw: draw,
                    shadowDraw: shadowDraw))
        }
        for id in states.keys where !active.contains(id) { states.removeValue(forKey: id) }
        return entries
    }

    /// Records, and logs once, that the GPU could not hold `field`, which is then not drawn.
    private func reportFailure(of field: Heightfield, bodyID: String) {
        failedFields.insert(ObjectIdentifier(field))
        failureCount += 1
        let bytes = HeightfieldGPU.estimatedBytes(for: field)
        Self.log.error(
            "Heightfield \(field.width, privacy: .public) x \(field.height, privacy: .public) of body \(bodyID, privacy: .public) could not be allocated on the GPU (about \(bytes, privacy: .public) bytes of textures); it will not be drawn."
        )
    }
}

// MARK: - Per-body GPU state

/// The GPU copy of one `Heightfield` for one renderer.
///
/// Keeps the height texture (level 0 plus the min pyramid), the attribute texture and the colour
/// ramp, and brings them up to date from the field's change log: only the 64 x 64 tiles touched by
/// edits since the version this renderer last drew are copied (through a staging buffer from
/// `HeightfieldStaging`, blitted at the head of the frame's command buffer, so the CPU never writes
/// a texture the GPU may still be reading) and the pyramid is rebuilt over those tiles.
@MainActor
final class HeightfieldGPU {
    let field: Heightfield
    let device: MTLDevice
    let shared: HeightfieldShared
    let paddedWidth: Int
    let paddedHeight: Int
    let heights: MTLTexture
    let attributes: MTLTexture
    private let levelViews: [MTLTexture]
    private(set) var rampBuffer: MTLBuffer
    private let staging: HeightfieldStaging
    private var seenVersion: UInt64 = 0
    private var seenRampVersion: UInt64 = 0
    private var rampSpace: AuthoredColorSpace = .sRGB
    /// The tiles with empty cells as of `seenVersion`; `nil` while the field has none.
    private(set) var holes: HeightfieldHoles?
    var maxHolePatches = HeightfieldLayout.maxHolePatches

    /// Bytes of staging buffers this state holds while no command buffer reads them; for tests.
    var retainedStagingBytes: Int { staging.retainedBytes }
    /// Frees the staging buffers kept for a run of large uploads.
    func releaseKeptStaging() { staging.endRun() }
    /// Staging buffers allocated outside the pool since creation; for tests.
    var largeStagingAllocations: Int { staging.largeAllocations }

    /// Bytes copied into staging buffers, tiles uploaded, and full uploads, since creation.
    private(set) var uploadedBytes = 0
    private(set) var uploadedTiles = 0
    private(set) var fullUploads = 0
    /// Blit copy commands encoded since creation (two per block of consecutive dirty tiles).
    private(set) var blitCommands = 0
    /// Seconds the CPU spent on the last `encodeUpdates` / `makePlan`.
    private(set) var lastUpdateSeconds: Double = 0
    private(set) var lastPlanSeconds: Double = 0
    /// The camera plan of the most recent frame.
    var lastPlan: HeightfieldDrawPlan?
    /// The shadow plan of the most recent frame, if shadows were on.
    var lastShadowPlan: HeightfieldDrawPlan?
    /// The cull mode the most recent frame drew the skirt's far-facing triangles with, if it left
    /// them out (`HeightfieldDrawSet.skirtFarFaceCull`); for tests.
    var lastSkirtFarFaceCull: MTLCullMode?

    /// Whether this build can write `Float16` heights: arm64 only, as Swift has no `Float16` on x86_64.
    static var supportsHalf: Bool {
        #if arch(arm64)
            return true
        #else
            return false
        #endif
    }

    /// The height texture format for `precision`: `.float16` falls back to 32-bit where the
    /// platform cannot write half floats (Intel Macs).
    static func storageFormat(
        for precision: HeightfieldPrecision, supportsHalf: Bool
    ) -> MTLPixelFormat {
        precision == .float16 && supportsHalf ? .r16Float : .r32Float
    }

    var pixelFormat: MTLPixelFormat {
        Self.storageFormat(for: field.precision, supportsHalf: Self.supportsHalf)
    }

    /// The GPU bytes the height pyramid and attribute texture of `field` take (float32 heights).
    static func estimatedBytes(for field: Heightfield) -> Int {
        let padded =
            (HeightfieldLayout.drawTileCount(cells: field.width) + 1) * HeightfieldLayout.tileCells
            * (HeightfieldLayout.drawTileCount(cells: field.height) + 1)
            * HeightfieldLayout.tileCells
        return padded * 4 * 4 / 3 + field.width * field.height
    }

    private var bytesPerHeight: Int { pixelFormat == .r16Float ? 2 : 4 }

    /// The widest texture the device allows, in texels.
    ///
    /// A test lowers it to provoke the failure path of a field the GPU cannot hold.
    static var textureSideLimit = 16_384

    init?(field: Heightfield, device: MTLDevice, shared: HeightfieldShared) {
        self.field = field
        self.device = device
        self.shared = shared
        paddedWidth =
            (HeightfieldLayout.drawTileCount(cells: field.width) + 1)
            * HeightfieldLayout.tileCells
        paddedHeight =
            (HeightfieldLayout.drawTileCount(cells: field.height) + 1)
            * HeightfieldLayout.tileCells
        guard max(paddedWidth, paddedHeight) <= Self.textureSideLimit else { return nil }
        let format = Self.storageFormat(for: field.precision, supportsHalf: Self.supportsHalf)

        let heightDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: paddedWidth, height: paddedHeight, mipmapped: false)
        heightDesc.mipmapLevelCount = HeightfieldLayout.levelCount
        heightDesc.usage = [.shaderRead, .shaderWrite, .pixelFormatView]
        heightDesc.storageMode = .private
        let attributeDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Uint, width: field.width, height: field.height, mipmapped: false)
        attributeDesc.usage = [.shaderRead]
        attributeDesc.storageMode = .private
        guard let heights = device.makeTexture(descriptor: heightDesc),
            let attributes = device.makeTexture(descriptor: attributeDesc),
            let ramp = device.makeBuffer(
                length: Heightfield.rampSize * MemoryLayout<SIMD4<Float>>.stride,
                options: .storageModeShared)
        else { return nil }
        heights.label = "heightfield_heights"
        attributes.label = "heightfield_attributes"
        var views: [MTLTexture] = []
        for level in 0..<HeightfieldLayout.levelCount {
            guard
                let view = heights.makeTextureView(
                    pixelFormat: format, textureType: .type2D, levels: level..<(level + 1),
                    slices: 0..<1)
            else { return nil }
            views.append(view)
        }
        self.heights = heights
        self.attributes = attributes
        self.rampBuffer = ramp
        self.levelViews = views
        self.staging = HeightfieldStaging(device: device)
    }

    // MARK: Updates

    /// Encodes the uploads and pyramid rebuild for every edit since this renderer last drew, at
    /// the head of `commandBuffer`.
    func encodeUpdates(commandBuffer: MTLCommandBuffer) {
        let started = DispatchTime.now().uptimeNanoseconds
        defer {
            lastUpdateSeconds = Double(DispatchTime.now().uptimeNanoseconds - started) * 1e-9
        }
        staging.beginUpdate()
        var dirty: [SIMD2<Int>] = []
        var staged: Staged?
        // One lock for the edit list, the copy into the staging buffer and the holed tiles, so all
        // three see the same data.
        let pending = field.withChanges(since: seenVersion) { pending, heights, attributes in
            dirty = dirtyTiles(pending.changes)
            guard !dirty.isEmpty else { return pending }
            staged = stage(
                tiles: dirty, heights: heights, attributes: attributes,
                hasEmptyCells: pending.emptyCount > 0)
            updateHoles(pending, heights: heights)
            return pending
        }
        // Outside the lock: a writer need not wait for buffer allocations.
        holes?.makeBuffers(device: device)
        if pending.rampVersion != seenRampVersion {
            updateRamp(commandBuffer: commandBuffer)
        }
        seenVersion = pending.version
        if case .full = pending.changes { fullUploads += 1 }
        guard !dirty.isEmpty else { return }
        if let staged {
            blit(staged, commandBuffer: commandBuffer)
            uploadedTiles += dirty.count
        }
        buildPyramid(tiles: dirty, commandBuffer: commandBuffer)
    }

    /// The 64 x 64-cell tiles `changes` touches.
    private func dirtyTiles(_ changes: Heightfield.Changes) -> [SIMD2<Int>] {
        var dirty: [SIMD2<Int>] = []
        let cols = HeightfieldLayout.tileCount(cells: field.width)
        let rows = HeightfieldLayout.tileCount(cells: field.height)
        switch changes {
        case .none:
            break
        case .full:
            dirty.reserveCapacity(cols * rows)
            for ty in 0..<rows { for tx in 0..<cols { dirty.append(SIMD2(tx, ty)) } }
        case .regions(let regions):
            // Coalesce into per-tile flags: however many edits piled up, a tile uploads once.
            var flags = [Bool](repeating: false, count: cols * rows)
            let t = HeightfieldLayout.tileCells
            for region in regions {
                for ty in (region.y / t)...((region.maxY - 1) / t) {
                    for tx in (region.x / t)...((region.maxX - 1) / t) {
                        flags[ty * cols + tx] = true
                    }
                }
            }
            for ty in 0..<rows {
                for tx in 0..<cols where flags[ty * cols + tx] {
                    dirty.append(SIMD2(tx, ty))
                }
            }
        }
        return dirty
    }

    /// Brings the holed tiles up to date with `pending`.
    private func updateHoles(
        _ pending: Heightfield.PendingChanges, heights: UnsafeBufferPointer<Float>
    ) {
        guard pending.emptyCount > 0 else {
            holes = nil
            return
        }
        let regions: [HeightfieldRegion]?
        if case .full = pending.changes {
            regions = nil
        } else {
            // No edit since the last update changed which cells hold a surface, so `holes` still
            // stands. It is not `nil`: had the field had no empty cell then, the edit that emptied
            // the first one would be in `presenceRegions`.
            guard !pending.presenceRegions.isEmpty else { return }
            regions = pending.presenceRegions
        }
        // Tiles not re-read were whole when the field had no empty cell, which is what a new
        // value assumes.
        var updated =
            holes
            ?? HeightfieldHoles(
                width: field.width, height: field.height, maxPatches: maxHolePatches)
        updated.update(regions: regions, width: field.width, height: field.height, heights: heights)
        holes = updated
    }

    private func updateRamp(commandBuffer: MTLCommandBuffer) {
        let snapshot = field.rampSnapshot()
        seenRampVersion = snapshot.version
        rampSpace = snapshot.space
        // A new buffer rather than an in-place write: an earlier frame may still be reading the
        // old one.
        let byteCount = Heightfield.rampSize * MemoryLayout<SIMD4<Float>>.stride
        guard let fresh = device.makeBuffer(length: byteCount, options: .storageModeShared) else {
            return
        }
        snapshot.ramp.withUnsafeBytes {
            fresh.contents().copyMemory(from: $0.baseAddress!, byteCount: byteCount)
        }
        rampBuffer = fresh
    }

    /// One run of consecutive dirty tiles in the staging buffer.
    private struct Block {
        var heightOffset: Int
        var attributeOffset: Int
        var width: Int
        var height: Int
        var origin: MTLOrigin
    }

    private struct Staged {
        var buffer: MTLBuffer
        var blocks: [Block]
        var byteCount: Int
    }

    /// Copies the heights and attributes of `tiles` from the mirrors into a staging buffer.
    ///
    /// A field with empty cells stores `+infinity` for each, whatever non-finite value it holds: the
    /// min pyramid then passes over it, and the shaders know it by that value.
    private func stage(
        tiles: [SIMD2<Int>], heights heightsMirror: UnsafeBufferPointer<Float>,
        attributes attributesMirror: UnsafeBufferPointer<UInt8>, hasEmptyCells: Bool
    ) -> Staged? {
        let t = HeightfieldLayout.tileCells
        let es = bytesPerHeight
        var blocks: [Block] = []
        blocks.reserveCapacity(tiles.count)
        var total = 0
        func align(_ n: Int) -> Int { (n + 15) & ~15 }
        // One block per run of consecutive dirty tiles in a tile row, so a densely edited field
        // costs a handful of blit commands rather than one per tile.
        var start = 0
        while start < tiles.count {
            var end = start + 1
            while end < tiles.count, tiles[end].y == tiles[start].y,
                tiles[end].x == tiles[end - 1].x + 1
            {
                end += 1
            }
            let x0 = tiles[start].x * t
            let y0 = tiles[start].y * t
            let w = min((tiles[end - 1].x + 1) * t, field.width) - x0
            let h = min(t, field.height - y0)
            let heightOffset = total
            total += align(w * h * es)
            let attributeOffset = total
            total += align(w * h)
            blocks.append(
                Block(
                    heightOffset: heightOffset, attributeOffset: attributeOffset, width: w,
                    height: h, origin: MTLOrigin(x: x0, y: y0, z: 0)))
            start = end
        }
        blitCommands += blocks.count * 2
        guard let buffer = staging.acquire(byteCount: total) else { return nil }
        let base = buffer.contents()
        let fieldWidth = field.width
        let half = pixelFormat == .r16Float
        for block in blocks {
            for row in 0..<block.height {
                let srcIndex = (Int(block.origin.y) + row) * fieldWidth + Int(block.origin.x)
                let dstHeights = base + block.heightOffset + row * block.width * es
                let dstAttributes = base + block.attributeOffset + row * block.width
                if half {
                    #if arch(arm64)
                        let out = dstHeights.bindMemory(to: Float16.self, capacity: block.width)
                        for i in 0..<block.width {
                            let v = heightsMirror[srcIndex + i]
                            out[i] = v.isFinite ? Float16(v) : .infinity
                        }
                    #endif
                } else if hasEmptyCells {
                    let out = dstHeights.bindMemory(to: Float.self, capacity: block.width)
                    for i in 0..<block.width {
                        let v = heightsMirror[srcIndex + i]
                        out[i] = v.isFinite ? v : .infinity
                    }
                } else {
                    dstHeights.copyMemory(
                        from: heightsMirror.baseAddress! + srcIndex,
                        byteCount: block.width * es)
                }
                dstAttributes.copyMemory(
                    from: attributesMirror.baseAddress! + srcIndex, byteCount: block.width)
            }
        }
        return Staged(buffer: buffer, blocks: blocks, byteCount: total)
    }

    private func blit(_ staged: Staged, commandBuffer: MTLCommandBuffer) {
        let es = bytesPerHeight
        if let blit = commandBuffer.makeBlitCommandEncoder() {
            blit.label = "heightfield_upload"
            for block in staged.blocks {
                let size = MTLSize(width: block.width, height: block.height, depth: 1)
                blit.copy(
                    from: staged.buffer, sourceOffset: block.heightOffset,
                    sourceBytesPerRow: block.width * es,
                    sourceBytesPerImage: block.width * block.height * es, sourceSize: size,
                    to: heights, destinationSlice: 0, destinationLevel: 0,
                    destinationOrigin: block.origin)
                blit.copy(
                    from: staged.buffer, sourceOffset: block.attributeOffset,
                    sourceBytesPerRow: block.width, sourceBytesPerImage: block.width * block.height,
                    sourceSize: size, to: attributes, destinationSlice: 0, destinationLevel: 0,
                    destinationOrigin: block.origin)
            }
            blit.endEncoding()
        }
        staging.release(staged.buffer, after: commandBuffer)
        uploadedBytes += staged.byteCount
    }

    private func buildPyramid(tiles: [SIMD2<Int>], commandBuffer: MTLCommandBuffer) {
        let coordinates = tiles.map { SIMD2<UInt32>(UInt32($0.x), UInt32($0.y)) }
        let byteCount = coordinates.count * MemoryLayout<SIMD2<UInt32>>.stride
        guard let tileBuffer = staging.acquire(byteCount: byteCount),
            let compute = commandBuffer.makeComputeCommandEncoder()
        else { return }
        coordinates.withUnsafeBytes {
            tileBuffer.contents().copyMemory(from: $0.baseAddress!, byteCount: byteCount)
        }
        compute.label = "heightfield_pyramid"
        compute.setComputePipelineState(shared.pyramidPipeline)
        compute.setBuffer(tileBuffer, offset: 0, index: 1)
        for level in 1...HeightfieldLayout.maxLevel {
            let texels = HeightfieldLayout.tileCells >> level
            var params = HeightfieldPyramidParams(
                size: SIMD2(UInt32(field.width), UInt32(field.height)), level: UInt32(level),
                tileTexels: UInt32(texels), tileCount: UInt32(tiles.count))
            compute.setTexture(levelViews[level - 1], index: 0)
            compute.setTexture(levelViews[level], index: 1)
            compute.setBytes(&params, length: MemoryLayout<HeightfieldPyramidParams>.size, index: 0)
            let threads = tiles.count * (texels + 2) * (texels + 2)
            compute.dispatchThreads(
                MTLSize(width: threads, height: 1, depth: 1),
                threadsPerThreadgroup: MTLSize(width: min(64, threads), height: 1, depth: 1))
        }
        compute.endEncoding()
        staging.release(tileBuffer, after: commandBuffer)
    }

    // MARK: Planning

    /// Chooses each tile's level of detail for `view`, and which tiles the camera sees.
    func computeLevels(view: HeightfieldView) -> HeightfieldTileLevels {
        let cols = HeightfieldLayout.drawTileCount(cells: field.width)
        let rows = HeightfieldLayout.drawTileCount(cells: field.height)
        let t = HeightfieldLayout.tileCells
        let range = field.heightRange
        // The boxes the frustum and section planes cull by reach down to the skirt's base, so a wall
        // is not culled with the tile it hangs from while it is still in view.
        let skirt = view.skirt
        let cullLower = skirt.map { min(range.lowerBound, $0.baseHeight) } ?? range.lowerBound
        let cullUpper = skirt.map { max(range.upperBound, $0.baseHeight) } ?? range.upperBound
        let cs = field.cellSize
        let origin = field.origin
        let frustum = Frustum(viewProjection: view.projection * view.view)
        let orthographic = view.projection.columns.3.w > 0.5
        let pixelsPerUnit = view.projection.columns.1.y * view.viewportHeight * 0.5
        let scaleX = simd_length(
            SIMD3(view.model.columns.0.x, view.model.columns.0.y, view.model.columns.0.z))
        let scaleY = simd_length(
            SIMD3(view.model.columns.1.x, view.model.columns.1.y, view.model.columns.1.z))
        let worldCell = max(cs.x * scaleX, cs.y * scaleY)
        let modelView = view.view * view.model

        var levels = [UInt8](repeating: 0, count: cols * rows)
        var lattice = [UInt8](repeating: 0, count: cols * rows)
        var inFrustum = [Bool](repeating: true, count: cols * rows)
        var unclipped = [Bool](repeating: true, count: cols * rows)
        var worldBoxes = [BoundingBox](
            repeating: BoundingBox(min: .zero, max: .zero), count: cols * rows)
        for ty in 0..<rows {
            for tx in 0..<cols {
                let x0 = Float(tx * t)
                let y0 = Float(ty * t)
                let x1 = Float(min((tx + 1) * t, field.width))
                let y1 = Float(min((ty + 1) * t, field.height))
                let lo = SIMD3(origin.x + x0 * cs.x, origin.y + y0 * cs.y, range.lowerBound)
                let hi = SIMD3(origin.x + x1 * cs.x, origin.y + y1 * cs.y, range.upperBound)
                let local = BoundingBox(min: lo, max: hi)
                let world = local.transformed(by: view.model)
                // The sheet's box picks the level of detail; with a skirt the culling box is taller.
                let cullWorld =
                    skirt == nil
                    ? world
                    : BoundingBox(
                        min: SIMD3(lo.x, lo.y, cullLower), max: SIMD3(hi.x, hi.y, cullUpper)
                    ).transformed(by: view.model)
                let index = ty * cols + tx
                worldBoxes[index] = cullWorld
                if view.cull, !frustum.intersects(cullWorld) { inFrustum[index] = false }
                if Self.isClippedAway(cullWorld, by: view.clipPlanes) { unclipped[index] = false }
                let centre = (lo + hi) * 0.5
                let radius = simd_length(world.max - world.min) * 0.5
                let viewCentre = modelView * SIMD4(centre, 1)
                if let forced = view.forcedLevel {
                    levels[index] = UInt8(max(0, min(HeightfieldLayout.maxLevel, forced)))
                } else {
                    let depth = orthographic ? 1 : max(-viewCentre.z - radius, 1e-3)
                    let cellPixels = worldCell * pixelsPerUnit / depth
                    levels[index] = UInt8(
                        HeightfieldLayout.level(
                            cellPixels: cellPixels, targetPixels: view.targetPixels))
                }
                if let latticePixels = view.latticePixels {
                    // The lattice's spacing follows what is on screen at the tile's centre, so a
                    // tile's lines are about `latticePixels` apart however far away it is.
                    let depth = orthographic ? 1 : max(-viewCentre.z, 1e-3)
                    lattice[index] = UInt8(
                        HeightfieldLayout.latticeLevel(
                            cellPixels: worldCell * pixelsPerUnit / depth,
                            latticePixels: latticePixels, meshLevel: Int(levels[index])))
                }
            }
        }
        holes?.limit(&levels)
        let visible = zip(inFrustum, unclipped).map { $0 && $1 }
        return HeightfieldTileLevels(
            cols: cols, rows: rows, levels: levels, lattice: lattice, cameraVisible: visible,
            inFrustum: inFrustum, unclipped: unclipped, worldBoxes: worldBoxes,
            worldCell: worldCell, skirt: skirt, holes: holes)
    }

    /// Whether `box` lies wholly on the clipped side of one of `planes`.
    static func isClippedAway(_ box: BoundingBox, by planes: [SIMD4<Float>]) -> Bool {
        for plane in planes {
            let normal = SIMD3(plane.x, plane.y, plane.z)
            // The corner furthest along the normal: if even it is clipped, the box is.
            let corner = SIMD3(
                normal.x >= 0 ? box.max.x : box.min.x, normal.y >= 0 ? box.max.y : box.min.y,
                normal.z >= 0 ? box.max.z : box.min.z)
            if simd_dot(normal, corner) + plane.w < 0 { return true }
        }
        return false
    }

    /// The tiles that can cast a shadow the camera sees, each at a level of detail.
    ///
    /// A tile the camera sees keeps its camera level, so its shadow is cast by the surface that is
    /// drawn. A tile off screen is kept when the light reaches it and the shadow it throws, swept
    /// along the light for up to `reach`, can enter the camera's frustum; it takes the coarser of
    /// its camera level and the level the shadow map's texel size allows.
    func makeShadowPlan(
        levels: HeightfieldTileLevels, view: HeightfieldView, shadow: HeightfieldShadowView,
        pool: FrameBufferPool, commandBuffer: MTLCommandBuffer
    ) -> HeightfieldDrawPlan {
        let lightFrustum = Frustum(viewProjection: shadow.lightViewProjection)
        let cameraFrustum = Frustum(viewProjection: view.projection * view.view)
        let m = shadow.lightViewProjection
        let texelsPerUnit =
            max(
                simd_length(SIMD3(m.columns.0.x, m.columns.1.x, m.columns.2.x)),
                simd_length(SIMD3(m.columns.0.y, m.columns.1.y, m.columns.2.y)))
            * Float(shadow.mapSize) * 0.5
        let lightLevel = UInt8(
            HeightfieldLayout.level(
                cellPixels: levels.worldCell * texelsPerUnit, targetPixels: view.targetPixels))
        let travel = simd_normalize(shadow.lightDirection) * shadow.reach

        var shadowLevels = levels
        var mask = [Bool](repeating: false, count: levels.levels.count)
        for index in levels.levels.indices where levels.unclipped[index] {
            let box = levels.worldBoxes[index]
            guard lightFrustum.intersects(box) else { continue }
            if levels.inFrustum[index] {
                mask[index] = true
                continue
            }
            var swept = BoundingBox(
                min: simd_min(box.min, box.min + travel), max: simd_max(box.max, box.max + travel))
            if let bounds = shadow.sceneBounds {
                // A shadow falls on the scene, so the sweep ends where it leaves the scene.
                swept = BoundingBox(
                    min: simd_max(swept.min, bounds.min), max: simd_min(swept.max, bounds.max))
            }
            guard !view.cull || cameraFrustum.intersects(swept) else { continue }
            mask[index] = true
            if view.forcedLevel == nil {
                shadowLevels.levels[index] = max(levels.levels[index], lightLevel)
            }
        }
        // Raised levels are held again to what a patch can meet.
        levels.holes?.limit(&shadowLevels.levels)
        return pack(levels: shadowLevels, mask: mask, pool: pool, commandBuffer: commandBuffer)
    }

    /// Packs the tiles `mask` selects, grouped by level, into one instance buffer, with the
    /// neighbour levels that keep the seams between levels crack-free.
    func pack(
        levels tileLevels: HeightfieldTileLevels, mask: [Bool], pool: FrameBufferPool,
        commandBuffer: MTLCommandBuffer
    ) -> HeightfieldDrawPlan {
        let started = DispatchTime.now().uptimeNanoseconds
        defer { lastPlanSeconds = Double(DispatchTime.now().uptimeNanoseconds - started) * 1e-9 }

        let cols = tileLevels.cols
        let rows = tileLevels.rows
        let levels = tileLevels.levels
        let t = HeightfieldLayout.tileCells
        func level(_ x: Int, _ y: Int) -> Int? {
            guard x >= 0, y >= 0, x < cols, y < rows else { return nil }
            return Int(levels[y * cols + x])
        }
        var perLevel = [[HeightfieldTileInstance]](
            repeating: [], count: HeightfieldLayout.levelCount)
        // With a skirt, the tiles on each edge of the field again, per wall edge and level.
        var perWall = [[[HeightfieldTileInstance]]](
            repeating: [[HeightfieldTileInstance]](
                repeating: [], count: HeightfieldLayout.levelCount),
            count: tileLevels.skirt == nil ? 0 : 4)
        // A tile with an empty cell is drawn as patches.
        var parts = HeightfieldPatchInstances(
            holes: tileLevels.holes, levels: levels, skirted: tileLevels.skirt != nil)
        for ty in 0..<rows {
            for tx in 0..<cols where mask[ty * cols + tx] {
                let own = Int(levels[ty * cols + tx])
                func edge(_ dx: Int, _ dy: Int) -> UInt32 {
                    UInt32(max(own, level(tx + dx, ty + dy) ?? own))
                }
                func corner(_ dx: Int, _ dy: Int) -> UInt32 {
                    // The four tiles meeting at the corner on side (dx, dy) of this tile.
                    var m = own
                    for ox in [0, dx] {
                        for oy in [0, dy] { m = max(m, level(tx + ox, ty + oy) ?? m) }
                    }
                    return UInt32(m)
                }
                let packed =
                    edge(-1, 0) | edge(1, 0) << 3 | edge(0, -1) << 6 | edge(0, 1) << 9
                    | corner(-1, -1) << 12 | corner(1, -1) << 15 | corner(-1, 1) << 18
                    | corner(1, 1) << 21
                    | HeightfieldLayout.latticeBorders(
                        tx: tx, ty: ty, cols: cols, rows: rows, pitches: tileLevels.lattice) << 24
                let instance = HeightfieldTileInstance(
                    origin: SIMD2(UInt32(tx * t), UInt32(ty * t)), levels: packed,
                    lattice: UInt32(tileLevels.lattice[ty * cols + tx]))
                if tileLevels.isHoley(ty * cols + tx) {
                    parts.append(tx: tx, ty: ty, tileInstance: instance)
                    continue
                }
                perLevel[own].append(instance)
                if !perWall.isEmpty {
                    if tx == 0 { perWall[0][own].append(instance) }
                    if tx == cols - 1 { perWall[1][own].append(instance) }
                    if ty == 0 { perWall[2][own].append(instance) }
                    if ty == rows - 1 { perWall[3][own].append(instance) }
                }
            }
        }
        let sheetTotal = perLevel.reduce(0) { $0 + $1.count }
        var ranges: [(first: Int, count: Int)] = []
        var first = 0
        for group in perLevel {
            ranges.append((first, group.count))
            first += group.count
        }
        // The wall instances follow the sheet's in the same buffer, edge by edge.
        var wallRanges: [[(first: Int, count: Int)]] = []
        for edge in perWall {
            wallRanges.append(
                edge.map { group in
                    defer { first += group.count }
                    return (first, group.count)
                })
        }
        // The patches' instances follow the walls': whole patches by level, their walls, then the
        // holed ones.
        var patchRanges: [(first: Int, count: Int)] = []
        for group in parts.whole {
            patchRanges.append((first, group.count))
            first += group.count
        }
        var patchWallRanges: [[(first: Int, count: Int)]] = []
        for edge in parts.walls {
            patchWallRanges.append(
                edge.map { group in
                    defer { first += group.count }
                    return (first, group.count)
                })
        }
        let holedFirst = first
        let total = first + parts.holed.count
        var buffer: MTLBuffer?
        // Leased, not released with the frame: the frame's pick pass reads it later (#304).
        let lease = FrameBufferLease(pool: pool)
        lease.keep(until: commandBuffer)
        if total > 0 {
            let stride = MemoryLayout<HeightfieldTileInstance>.stride
            buffer = lease.acquire(byteCount: total * stride)
            if let buffer {
                var offset = 0
                let groups =
                    perLevel + perWall.flatMap { $0 } + parts.whole + parts.walls.flatMap { $0 }
                    + [parts.holed.map(\.instance)]
                for group in groups where !group.isEmpty {
                    group.withUnsafeBytes {
                        (buffer.contents() + offset).copyMemory(
                            from: $0.baseAddress!, byteCount: $0.count)
                    }
                    offset += group.count * stride
                }
            }
        }
        var skirtPlan: HeightfieldSkirtPlan?
        if let skirt = tileLevels.skirt {
            let surface = sheetTotal + patchRanges.reduce(0) { $0 + $1.count } + parts.holed.count
            skirtPlan = HeightfieldSkirtPlan(
                skirt: skirt, wallRanges: wallRanges, drawsBase: skirt.drawsBase && surface > 0)
        }
        // A tile drawn as patches counts once, at its own level.
        var histogram = perLevel.map(\.count)
        for (level, count) in parts.tileCounts.enumerated() { histogram[level] += count }
        let holePlan = tileLevels.holes.map { _ in
            HeightfieldHolePlan(
                wholeCount: sheetTotal, patchRanges: patchRanges, patchWallRanges: patchWallRanges,
                pieces: parts.holed.enumerated().map {
                    (holedFirst + $0.offset, $0.element.piece)
                }, pieceCells: tileLevels.holes?.pieceCells ?? HeightfieldLayout.patchCells)
        }
        return HeightfieldDrawPlan(
            instanceBuffer: buffer, ranges: ranges, levelHistogram: histogram,
            skirt: skirtPlan, holes: holePlan, lease: lease)
    }

    /// The camera's plan: the tiles it sees, each at its level of detail.
    func makePlan(view: HeightfieldView, pool: FrameBufferPool, commandBuffer: MTLCommandBuffer)
        -> HeightfieldDrawPlan
    {
        let started = DispatchTime.now().uptimeNanoseconds
        let tileLevels = computeLevels(view: view)
        let plan = pack(
            levels: tileLevels, mask: tileLevels.cameraVisible, pool: pool,
            commandBuffer: commandBuffer)
        lastPlanSeconds = Double(DispatchTime.now().uptimeNanoseconds - started) * 1e-9
        lastPlan = plan
        return plan
    }

    // MARK: Drawing

    /// What the encoders need to draw `plan`, as plain values.
    func drawSet(plan: HeightfieldDrawPlan) -> HeightfieldDrawSet {
        HeightfieldDrawSet(
            plan: plan, heights: heights, attributes: attributes, ramp: rampBuffer,
            params: HeightfieldDrawParams(
                size: SIMD2(UInt32(field.width), UInt32(field.height)), level: 0, quads: 0,
                cellSize: field.cellSize, origin: field.origin,
                rampMode: rampSpace == .linear ? 6 : 2,
                baseHeight: plan.skirt?.skirt.baseHeight ?? 0),
            indexBuffers: shared.indexBuffers, indexCounts: shared.indexCounts,
            pickPipeline: shared.pickPipeline, latticePickPipeline: shared.latticePickPipeline,
            skirtShared: shared.skirt)
    }

    // MARK: Test support

    /// Runs the pending updates in a command buffer of their own and returns the GPU seconds it
    /// took, waiting for it.
    func timedUpdate(commandQueue: MTLCommandQueue) -> Double? {
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return nil }
        encodeUpdates(commandBuffer: commandBuffer)
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        return commandBuffer.gpuEndTime - commandBuffer.gpuStartTime
    }

    /// Reads pyramid level `level` back (row-major, `levelWidth x levelHeight`), waiting for the GPU.
    func readLevel(_ level: Int, commandQueue: MTLCommandQueue) -> (
        values: [Float], width: Int, height: Int
    )? {
        let w = max(1, paddedWidth >> level)
        let h = max(1, paddedHeight >> level)
        let es = bytesPerHeight
        guard let buffer = device.makeBuffer(length: w * h * es, options: .storageModeShared),
            let commandBuffer = commandQueue.makeCommandBuffer(),
            let blit = commandBuffer.makeBlitCommandEncoder()
        else { return nil }
        blit.copy(
            from: heights, sourceSlice: 0, sourceLevel: level,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: w, height: h, depth: 1), to: buffer,
            destinationOffset: 0, destinationBytesPerRow: w * es,
            destinationBytesPerImage: w * h * es)
        blit.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        var out = [Float](repeating: 0, count: w * h)
        if pixelFormat == .r16Float {
            #if arch(arm64)
                let p = buffer.contents().bindMemory(to: Float16.self, capacity: w * h)
                for i in 0..<(w * h) { out[i] = Float(p[i]) }
            #endif
        } else {
            let p = buffer.contents().bindMemory(to: Float.self, capacity: w * h)
            for i in 0..<(w * h) { out[i] = p[i] }
        }
        return (out, w, h)
    }

    /// Reads the attribute texture back (row-major).
    func readAttributes(commandQueue: MTLCommandQueue) -> [UInt8]? {
        let w = field.width
        let h = field.height
        guard let buffer = device.makeBuffer(length: w * h, options: .storageModeShared),
            let commandBuffer = commandQueue.makeCommandBuffer(),
            let blit = commandBuffer.makeBlitCommandEncoder()
        else { return nil }
        blit.copy(
            from: attributes, sourceSlice: 0, sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: w, height: h, depth: 1), to: buffer,
            destinationOffset: 0, destinationBytesPerRow: w, destinationBytesPerImage: w * h)
        blit.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        return Array(
            UnsafeBufferPointer(
                start: buffer.contents().bindMemory(to: UInt8.self, capacity: w * h), count: w * h))
    }
}
