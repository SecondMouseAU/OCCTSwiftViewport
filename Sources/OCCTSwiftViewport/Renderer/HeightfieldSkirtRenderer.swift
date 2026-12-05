// HeightfieldSkirtRenderer.swift
// OCCTSwiftViewport
//
// The skirt of a heightfield on the GPU side (#277): the wall instances in the tile plan, the index
// buffers and pipelines of a wall, and the draws every pass issues after the sheet's. The shaders
// are the "Heightfield skirt" section of Shaders.metal; the configuration is `HeightfieldSkirt`.

import Foundation
@preconcurrency import Metal
import simd

// MARK: - Layout

extension HeightfieldLayout {

    /// Triangle indices of one tile edge's wall at `level`: `2 * (n + 1)` vertices, a top and a
    /// bottom at each of the edge's `n = 64 >> level` quads' corners (vertex `2m` the top of
    /// position `m`, `2m + 1` its bottom), two triangles per quad, counter-clockwise seen from
    /// outside. `hfSkirtDisplace` runs each edge the way that makes one pattern right for all four.
    static func skirtWallIndices(level: Int) -> [UInt16] {
        let n = tileCells >> level
        var indices: [UInt16] = []
        indices.reserveCapacity(n * 6)
        for m in 0..<n {
            let top0 = UInt16(2 * m)
            let bottom0 = top0 + 1
            let top1 = top0 + 2
            let bottom1 = top0 + 3
            indices += [top0, bottom0, bottom1, top0, bottom1, top1]
        }
        return indices
    }
}

// MARK: - Shared resources

/// A heightfield's pipeline for one pass: the sheet's, and the skirt's, which differs from it only in
/// the vertex function (and, shaded, the fragment function) and is built on first use, so a renderer
/// that draws no skirt never compiles it.
struct HeightfieldPipeline {
    let sheet: MTLRenderPipelineState
    let skirt: LazyPipeline
}

/// What every skirt of one renderer shares: the pick pipeline and the wall index buffers.
final class HeightfieldSkirtShared {
    /// The skirt's face pick: `heightfield_skirt_pick_vertex` + `heightfield_skirt_pick_fragment`.
    let pickPipeline: LazyPipeline
    /// `uint16` indices of a tile edge's wall per level (`HeightfieldLayout.skirtWallIndices`).
    let indexBuffers: [MTLBuffer]
    let indexCounts: [Int]

    init?(device: MTLDevice, library: MTLLibrary) {
        pickPipeline = LazyPipeline {
            RendererSharedSetup.makePipelineState(
                device: device, label: "pick_heightfield_skirt", library: library,
                vertexFunction: "heightfield_skirt_pick_vertex",
                fragmentFunction: "heightfield_skirt_pick_fragment",
                colorPixelFormat: PickPipelines.colorPixelFormat,
                depthPixelFormat: PickPipelines.depthPixelFormat)
        }
        var buffers: [MTLBuffer] = []
        var counts: [Int] = []
        for level in 0..<HeightfieldLayout.levelCount {
            let indices = HeightfieldLayout.skirtWallIndices(level: level)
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

// MARK: - Frame plan

/// The skirt of one planned heightfield: what to draw this frame, as plain values.
struct HeightfieldSkirtPlan {
    /// The skirt the plan was made with, so the draws agree with the culling and the bounds.
    let skirt: HeightfieldSkirt
    /// First instance and instance count in the plan's instance buffer, per wall edge (-X, +X, -Y,
    /// +Y) and level of detail: the planned tiles that lie on that edge of the field.
    var wallRanges: [[(first: Int, count: Int)]]
    /// Whether the base quad is drawn: the skirt has one and the plan has any tile.
    var drawsBase: Bool
}

// MARK: - Encoding

extension HeightfieldDrawSet {

    /// Whether the field is drawn with a skirt this frame.
    var hasSkirt: Bool { plan.skirt != nil }

    /// The cull modes a translucent field is drawn with, in order.
    ///
    /// A sheet alone is one draw with no culling. With a skirt the field is a closed block, so it is
    /// drawn as a translucent mesh is (`ViewportRenderer.translucentCullOrder(for:)`): the
    /// far-facing triangles first, then the camera-facing ones, so the near wall composites over the
    /// far one. The sheet and the skirt wind counter-clockwise seen from outside, as a mesh does.
    static func translucentCullModes(hasSkirt: Bool, transform: simd_float4x4) -> [MTLCullMode] {
        hasSkirt ? ViewportRenderer.translucentCullOrder(for: transform) : [.none]
    }

    /// Draws the skirt's walls and base with the pass's pipeline, `pipeline` being the skirt's half of
    /// it; does nothing for a field with no skirt.
    ///
    /// The pass has bound its uniforms and the field's height texture for the sheet's draws, which
    /// this reuses. `setFragmentParams` is as for `encodeDraws`.
    func encodeSkirt(
        encoder: MTLRenderCommandEncoder, pipeline: LazyPipeline, setFragmentParams: Bool
    ) {
        guard plan.skirt != nil, let pipeline = pipeline.value else { return }
        encoder.setRenderPipelineState(pipeline)
        encodeSkirtDraws(encoder: encoder, setFragmentParams: setFragmentParams)
    }

    /// Draws the skirt shaded: with the body's material, or the skirt's own colour in its place.
    ///
    /// The caller has bound the matcap, shadow map and image-based-lighting textures for the sheet.
    func encodeSkirtShaded(
        encoder: MTLRenderCommandEncoder, pipeline: LazyPipeline, bodyUniforms: BodyUniforms
    ) {
        guard let skirt = plan.skirt?.skirt, let pipeline = pipeline.value else { return }
        var skirtUniforms = bodyUniforms
        if let color = skirt.color {
            skirtUniforms.color = SIMD4(color.x, color.y, color.z, bodyUniforms.color.w)
        }
        encoder.setFragmentBytes(&skirtUniforms, length: MemoryLayout<BodyUniforms>.size, index: 2)
        encoder.setRenderPipelineState(pipeline)
        encodeSkirtDraws(encoder: encoder, setFragmentParams: true)
    }

    /// One instanced indexed draw per wall edge and level of detail present, then the base quad.
    private func encodeSkirtDraws(encoder: MTLRenderCommandEncoder, setFragmentParams: Bool) {
        guard let skirtPlan = plan.skirt, let instances = plan.instanceBuffer else { return }
        let stride = MemoryLayout<HeightfieldTileInstance>.stride
        func bind(_ drawParams: inout HeightfieldDrawParams, instanceOffset: Int) {
            encoder.setVertexBuffer(instances, offset: instanceOffset, index: 2)
            encoder.setVertexBytes(
                &drawParams, length: MemoryLayout<HeightfieldDrawParams>.size, index: 3)
            if setFragmentParams {
                encoder.setFragmentBytes(
                    &drawParams, length: MemoryLayout<HeightfieldDrawParams>.size, index: 3)
            }
        }
        for (edge, ranges) in skirtPlan.wallRanges.enumerated() {
            for level in 0..<HeightfieldLayout.levelCount where ranges[level].count > 0 {
                var drawParams = params
                drawParams.part = UInt32(edge + 1)
                drawParams.level = UInt32(level)
                drawParams.quads = UInt32(HeightfieldLayout.tileCells >> level)
                drawParams.baseHeight = skirtPlan.skirt.baseHeight
                bind(&drawParams, instanceOffset: ranges[level].first * stride)
                encoder.drawIndexedPrimitives(
                    type: .triangle, indexCount: skirtShared.indexCounts[level],
                    indexType: .uint16, indexBuffer: skirtShared.indexBuffers[level],
                    indexBufferOffset: 0, instanceCount: ranges[level].count)
            }
        }
        if skirtPlan.drawsBase {
            var drawParams = params
            drawParams.part = 5
            drawParams.baseHeight = skirtPlan.skirt.baseHeight
            // The base reads no tile, but the vertex function declares the instance buffer.
            bind(&drawParams, instanceOffset: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
    }
}
