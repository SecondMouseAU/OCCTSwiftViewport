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
    /// The walls and base of a field with empty cells (`heightfield_hole_skirt_*`).
    let holeSkirt: LazyPipeline
    /// The sheet of a field with empty cells where it needs a fragment function of its own, which
    /// is the shaded pass alone.
    var holeSheet: LazyPipeline?
}

/// What every skirt of one renderer shares: the pick pipeline and the wall index buffers.
final class HeightfieldSkirtShared {
    /// The skirt's face pick: `heightfield_skirt_pick_vertex` + `heightfield_skirt_pick_fragment`.
    let pickPipeline: LazyPipeline
    /// The same for the walls and base of a field with empty cells.
    let holePickPipeline: LazyPipeline
    /// The base of a whole tile, and of a whole patch, in a field with empty cells
    /// (`HeightfieldLayout.baseFanIndices`).
    let tileFan: (buffer: MTLBuffer, count: Int)
    let patchFan: (buffer: MTLBuffer, count: Int)
    /// `uint16` indices of a tile edge's wall per level (`HeightfieldLayout.skirtWallIndices`).
    let indexBuffers: [MTLBuffer]
    let indexCounts: [Int]

    init?(device: MTLDevice, library: MTLLibrary) {
        func makePick(label: String, vertex: String) -> LazyPipeline {
            LazyPipeline {
                RendererSharedSetup.makePipelineState(
                    device: device, label: label, library: library, vertexFunction: vertex,
                    fragmentFunction: "heightfield_skirt_pick_fragment",
                    colorPixelFormat: PickPipelines.colorPixelFormat,
                    depthPixelFormat: PickPipelines.depthPixelFormat)
            }
        }
        pickPipeline = makePick(
            label: "pick_heightfield_skirt", vertex: "heightfield_skirt_pick_vertex")
        holePickPipeline = makePick(
            label: "pick_heightfield_hole_skirt", vertex: "heightfield_hole_skirt_pick_vertex")
        func makeFan(cells: Int) -> (buffer: MTLBuffer, count: Int)? {
            let fan = HeightfieldLayout.baseFanIndices(cells: cells)
            let buffer = fan.withUnsafeBytes {
                device.makeBuffer(
                    bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
            }
            return buffer.map { ($0, fan.count) }
        }
        guard let tileFan = makeFan(cells: HeightfieldLayout.tileCells),
            let patchFan = makeFan(cells: HeightfieldLayout.patchCells)
        else { return nil }
        self.tileFan = tileFan
        self.patchFan = patchFan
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

// MARK: - Culling the far faces

/// Whether a block's far-facing triangles are drawn at all (a test hook; production is `.automatic`).
enum SkirtCullingPolicy: Sendable {
    /// Leave the far faces undrawn where `HeightfieldSkirtCulling.farFaceCull` says nothing can show.
    case automatic
    /// Draw every triangle, as before #284.
    case never
    /// Leave them undrawn whenever the field has a skirt, safe or not, to show what the rule protects.
    case always
}

/// Where the skirt's far-facing triangles cannot show, and so need not be drawn (#284).
///
/// A field with a skirt that draws its base is a closed block: the sheet, four walls and the base.
/// Seen from outside, a closed surface hides each of its far-facing triangles behind a nearer,
/// camera-facing one: a ray that reaches a far-facing triangle left the block's inside, so it entered
/// the block through a nearer face first. With `drawsBase: false` the block is open underneath and a
/// camera below it sees the walls' inner faces through the opening (#322), so nothing is left out.
/// For a closed block, not drawing the far-facing triangles changes no pixel of the opaque pass,
/// provided four things hold:
///
/// 1. **The camera sees the block from outside.** Every point of the block is beyond the near plane.
///    A near plane that cuts the block's box (a camera inside the block, or just over the terrain)
///    leaves rays that begin inside it and so see the inner face of the base and the walls.
/// 2. **No section plane is active.** A plane that cuts the block removes the sheet or a wall in front
///    of the inner faces, which then show.
/// 3. **The base lies below every height of the sheet**, by a conservative margin (`depthMargin`).
///    Where the sheet dips below the base, the base is a lid above it that shows from outside, and
///    where they touch they would fight for the pixel.
/// 4. **The pass draws the sheet and the skirt together, depth tested, opaque.** The overlay layer
///    (always-pass depth: draw order is what shows, and the base is drawn after the sheet) and a
///    translucent block (the inner faces are seen through the near ones) are not such passes; their
///    callers do not ask for the cull.
///
/// The first three are decided here, per frame and per body, from the matrices the plan was made with.
/// The test is conservative: it may decline to cull where the block would hide its far faces, never
/// the other way. The shadow pass (it does not cull at all, #209), the pick pass and the selection
/// mask are not affected; see `docs/reference/Heightfield.md#culling-the-far-faces`.
enum HeightfieldSkirtCulling {

    /// The cull mode that leaves the far-facing triangles of the field's skirt undrawn.
    ///
    /// `nil` where they could show and must be drawn.
    ///
    /// The cull mode depends on the body's transform: the skirt winds counter-clockwise seen from
    /// outside, which Metal's default clockwise front face calls the back face, and a mirroring
    /// transform reverses it (`ViewportRenderer.translucentCullOrder`).
    static func farFaceCull(for field: Heightfield, view: HeightfieldView) -> MTLCullMode? {
        // With no base the block is open below, and the walls' inner faces show from there.
        guard let skirt = view.skirt, skirt.drawsBase, view.clipPlanes.isEmpty else { return nil }
        let heights = field.heightRange
        let reach = max(abs(heights.lowerBound), abs(heights.upperBound))
        let halfPrecision = field.precision == .float16
        // A half-precision height outside its range is stored as infinity.
        if halfPrecision, reach > Self.halfPrecisionLimit { return nil }
        let slack = halfPrecision ? reach * Self.halfPrecisionRelativeError : 0
        let extent = max(
            Float(field.width) * field.cellSize.x, Float(field.height) * field.cellSize.y)
        // 3: strictly below the lowest the sheet is drawn, with the margin.
        guard skirt.baseHeight < heights.lowerBound - slack - extent * Self.depthMargin
        else { return nil }
        // 1: the block, in a box, wholly beyond the near plane.
        let low = SIMD3(field.origin.x, field.origin.y, skirt.baseHeight)
        let high = SIMD3(
            field.origin.x + Float(field.width) * field.cellSize.x,
            field.origin.y + Float(field.height) * field.cellSize.y,
            max(heights.upperBound + slack, skirt.baseHeight))
        let clip = view.projection * view.view * view.model
        for corner in 0..<8 {
            let point = SIMD4(
                corner & 1 == 0 ? low.x : high.x, corner & 2 == 0 ? low.y : high.y,
                corner & 4 == 0 ? low.z : high.z, 1)
            // Metal clip space: z is positive from the near plane on.
            guard (clip * point).z > 0 else { return nil }
        }
        // One mode serves the walls and the base: it relies on the shader's winding (counter-clockwise
        // seen from outside), pinned by `HeightfieldSkirtCullingTests.noPixelChanges`, `.mirroredBlock`.
        return ViewportRenderer.translucentCullOrder(for: view.model)[1]
    }

    /// How far below its lowest height the base must be, as a fraction of the field's longer side.
    ///
    /// This is a conservative margin, not a value derived from the depth buffer's precision (which
    /// depends on the near and far planes, and so on the camera). It only keeps a base that is nearly
    /// level with the sheet drawing as it always has. The worst case if it is too small is culling a
    /// base that was z-fighting with the sheet, which removes that artefact and shows nothing that
    /// was not already wrong. A base closer than this is simply drawn.
    static let depthMargin: Float = 1e-3
    /// The largest finite half-precision height, with room to spare.
    static let halfPrecisionLimit: Float = 65_000
    /// A half-precision store rounds a height by at most 2^-11 of its size; this is twice that.
    static let halfPrecisionRelativeError: Float = 1.0 / 1024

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
    /// this reuses. `setFragmentParams` is as for `encodeDraws`. `leavesFarFacesUndrawn` is for a pass
    /// that draws the sheet and the skirt together, opaque and depth tested (see
    /// `HeightfieldSkirtCulling`); it takes effect only where the frame's plan found it safe.
    func encodeSkirt(
        encoder: MTLRenderCommandEncoder, pipeline: LazyPipeline, holePipeline: LazyPipeline,
        setFragmentParams: Bool, leavesFarFacesUndrawn: Bool = false
    ) {
        guard plan.skirt != nil, let pipeline = pipeline.value else { return }
        encoder.setRenderPipelineState(pipeline)
        encodeSkirtDraws(
            encoder: encoder, holePipeline: holePipeline, setFragmentParams: setFragmentParams,
            cull: leavesFarFacesUndrawn ? skirtFarFaceCull : nil)
    }

    /// Draws the skirt shaded: with the body's material, or the skirt's own colour in its place.
    ///
    /// The caller has bound the matcap, shadow map and image-based-lighting textures for the sheet.
    func encodeSkirtShaded(
        encoder: MTLRenderCommandEncoder, pipeline: HeightfieldPipeline,
        bodyUniforms: BodyUniforms, leavesFarFacesUndrawn: Bool
    ) {
        guard let skirt = plan.skirt?.skirt, let state = pipeline.skirt.value else { return }
        var skirtUniforms = bodyUniforms
        if let color = skirt.color {
            skirtUniforms.color = SIMD4(color.x, color.y, color.z, bodyUniforms.color.w)
        }
        encoder.setFragmentBytes(&skirtUniforms, length: MemoryLayout<BodyUniforms>.size, index: 2)
        encoder.setRenderPipelineState(state)
        encodeSkirtDraws(
            encoder: encoder, holePipeline: pipeline.holeSkirt, setFragmentParams: true,
            cull: leavesFarFacesUndrawn ? skirtFarFaceCull : nil)
    }

    /// One instanced indexed draw per wall edge and level of detail present, then the base quad.
    ///
    /// A field with empty cells draws the walls of its holed tiles and its base through
    /// `holePipeline` instead of the base quad.
    ///
    /// With a `cull` mode the draws leave the far-facing triangles out, and the encoder goes back to
    /// no culling after, which is what the passes that draw a skirt expect.
    private func encodeSkirtDraws(
        encoder: MTLRenderCommandEncoder, holePipeline: LazyPipeline, setFragmentParams: Bool,
        cull: MTLCullMode?
    ) {
        guard let skirtPlan = plan.skirt, let instances = plan.instanceBuffer else { return }
        if let cull { encoder.setCullMode(cull) }
        defer { if cull != nil { encoder.setCullMode(.none) } }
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
        // One strip per boundary tile, then one per whole patch of a holed tile on the boundary.
        func drawWalls(_ edges: [[(first: Int, count: Int)]], cells: Int, indexShift: Int) {
            for (edge, ranges) in edges.enumerated() {
                for (level, range) in ranges.enumerated() where range.count > 0 {
                    var drawParams = params
                    drawParams.part = UInt32(edge + 1)
                    drawParams.level = UInt32(level)
                    drawParams.quads = UInt32(cells >> level)
                    drawParams.baseHeight = skirtPlan.skirt.baseHeight
                    bind(&drawParams, instanceOffset: range.first * stride)
                    let index = level + indexShift
                    encoder.drawIndexedPrimitives(
                        type: .triangle, indexCount: skirtShared.indexCounts[index],
                        indexType: .uint16, indexBuffer: skirtShared.indexBuffers[index],
                        indexBufferOffset: 0, instanceCount: range.count)
                }
            }
        }
        drawWalls(skirtPlan.wallRanges, cells: HeightfieldLayout.tileCells, indexShift: 0)
        if let holes = plan.holes {
            drawWalls(
                holes.patchWallRanges, cells: HeightfieldLayout.patchCells,
                indexShift: HeightfieldLayout.patchShift)
        }
        if plan.holes != nil {
            guard let holePipeline = holePipeline.value else { return }
            encoder.setRenderPipelineState(holePipeline)
            encodeHoleSkirtDraws(
                encoder: encoder, skirtPlan: skirtPlan, setFragmentParams: setFragmentParams)
        } else if skirtPlan.drawsBase {
            var drawParams = params
            drawParams.part = 5
            drawParams.baseHeight = skirtPlan.skirt.baseHeight
            // The base reads no tile, but the vertex function declares the instance buffer.
            bind(&drawParams, instanceOffset: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
    }
}
