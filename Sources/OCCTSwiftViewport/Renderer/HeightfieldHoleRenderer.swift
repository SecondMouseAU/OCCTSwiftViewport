// HeightfieldHoleRenderer.swift
// OCCTSwiftViewport
//
// A heightfield with empty cells on the GPU side (#298). A draw tile with an empty cell is drawn as
// 8 x 8 patches of 8 x 8 cells: a patch with none keeps the tile's level of detail, and one with
// some is drawn at level 0 from buffers of its own. Past `maxHolePatches` of those, every tile with
// an empty cell is drawn whole at level 0 instead, which costs more GPU time and far less CPU. This file has the triangles and skirt walls of
// these pieces, their state and their draws; a field with no empty cell builds and draws none of it.
// Design: docs/reference/Heightfield.md#empty-cells.

import Foundation
@preconcurrency import Metal
import simd

// MARK: - Geometry

/// What a piece with an empty cell in its range is drawn from: plain values, built from the CPU
/// mirror of the heights.
///
/// A piece is a patch, or past `maxHolePatches` a whole tile.
struct HeightfieldHoleGeometry: Equatable {
    /// The drawn quads: bit `i` of row `j` is the quad whose first vertex is `(i, j)` of the piece.
    var quads: [UInt64]
    /// `uint16` triangle indices of the drawn quads into the piece's level-0 vertex grid (9 x 9, or
    /// 65 x 65), in the order and winding of a whole tile's.
    var indices: [UInt16]
    /// The skirt wall segments by the side they face (-X, +X, -Y, +Y): the piece-local first vertex
    /// of a one-cell edge, `i | j << 8`.
    var walls: [[UInt32]]

    var isEmpty: Bool { indices.isEmpty && walls.allSatisfy(\.isEmpty) }
}

extension HeightfieldLayout {

    /// Cells per side of a patch: the part of a draw tile that drops to level 0 for an empty cell.
    ///
    /// Smaller patches draw fewer level-0 triangles round a hole and take more draw calls and CPU
    /// planning; a patch also sets the coarsest level of a tile that has an empty cell or borders one
    /// that does. 8 is from measurement (docs/reference/Heightfield.md#cost-of-empty-cells).
    static let patchCells = 8
    static var patchesPerTile: Int { tileCells / patchCells }
    /// The level index buffer of a patch at level `L` is that of a whole tile at `L + patchShift`.
    static var patchShift: Int {
        tileCells.trailingZeroBitCount - patchCells.trailingZeroBitCount
    }
    /// The coarsest level a patch has: one quad.
    ///
    /// Tiles in and beside holes are held to it.
    static var maxPatchLevel: Int { patchCells.trailingZeroBitCount }

    /// The most patches with both empty cells and surface drawn one by one, each with draws and
    /// buffers of its own.
    ///
    /// Past it every tile with an empty cell is drawn whole at level 0, which bounds both by the
    /// tile count. A patch with no surface at all draws nothing and is not counted.
    static let maxHolePatches = 16_384

    /// Patches along an axis of `cells` cells: those with a quad.
    static func patchCount(cells: Int) -> Int { (cells - 1 + patchCells - 1) / patchCells }

    /// Whether patch `(px, py)` has an empty cell, and one with a surface, among the vertices it
    /// spans, its borders included.
    static func contents(
        px: Int, py: Int, width: Int, height: Int, heights: UnsafeBufferPointer<Float>
    ) -> (empty: Bool, present: Bool) {
        let x0 = px * patchCells
        let y0 = py * patchCells
        var found = (empty: false, present: false)
        for y in y0...min(y0 + patchCells, height - 1) {
            for x in x0...min(x0 + patchCells, width - 1) {
                if heights[y * width + x].isFinite {
                    found.present = true
                } else {
                    found.empty = true
                }
                if found.empty && found.present { return found }
            }
        }
        return found
    }

    /// The triangles and walls of piece `(px, py)`, `n` cells a side (a patch, or a tile).
    ///
    /// A quad is drawn when its four cells hold a surface. A wall stands on a one-cell edge with
    /// exactly one drawn quad beside it, facing the other side, so the walls of all the holed
    /// pieces close every edge of the drawn surface that the wall of a whole tile or patch on the
    /// field's edge does not. A piece's border edges are its own on its -X and -Y sides; on its +X
    /// and +Y sides they are the neighbour's when the neighbour is holed too (`rightIsHoley`,
    /// `topIsHoley`), and this piece's otherwise.
    static func holeGeometry(
        px: Int, py: Int, cells n: Int = patchCells, width: Int, height: Int, rightIsHoley: Bool,
        topIsHoley: Bool, heights: UnsafeBufferPointer<Float>
    ) -> HeightfieldHoleGeometry {
        let x0 = px * n
        let y0 = py * n
        // The drawn flags of the patch's quads and of the ring of quads round it, `(-1...n)` each
        // way.
        let side = n + 2
        var drawn = [Bool](repeating: false, count: side * side)
        for j in -1...n {
            let y = y0 + j
            guard y >= 0, y < height - 1 else { continue }
            for i in -1...n {
                let x = x0 + i
                guard x >= 0, x < width - 1 else { continue }
                let k = y * width + x
                drawn[(j + 1) * side + i + 1] =
                    heights[k].isFinite && heights[k + 1].isFinite && heights[k + width].isFinite
                    && heights[k + width + 1].isFinite
            }
        }
        func isDrawn(_ i: Int, _ j: Int) -> Bool { drawn[(j + 1) * side + i + 1] }

        var geometry = HeightfieldHoleGeometry(
            quads: [UInt64](repeating: 0, count: n), indices: [], walls: [[], [], [], []])
        let stride = n + 1
        for j in 0..<n {
            for i in 0..<n where isDrawn(i, j) {
                geometry.quads[j] |= 1 << UInt64(i)
                let v00 = UInt16(j * stride + i)
                let v10 = v00 + 1
                let v01 = v00 + UInt16(stride)
                let v11 = v01 + 1
                geometry.indices += [v00, v10, v11, v00, v11, v01]
            }
        }
        // Edges along X, between the quad below and the quad above.
        for j in 0...n where j < n || !topIsHoley {
            for i in 0..<n {
                let below = isDrawn(i, j - 1)
                let above = isDrawn(i, j)
                if below != above { geometry.walls[below ? 3 : 2].append(UInt32(i | j << 8)) }
            }
        }
        // Edges along Y, between the quad on the left and the quad on the right.
        for i in 0...n where i < n || !rightIsHoley {
            for j in 0..<n {
                let left = isDrawn(i - 1, j)
                let right = isDrawn(i, j)
                if left != right { geometry.walls[left ? 1 : 0].append(UInt32(i | j << 8)) }
            }
        }
        return geometry
    }

    /// Indices of the base of a whole tile or patch of `cells` cells a side in a field with holes: a
    /// fan from its middle to every one-cell edge of its border, wound as the sheet is (the base
    /// draws flip the front face to make it face down).
    ///
    /// Two triangles would do for the plane, but a neighbouring holed patch's base has a vertex at
    /// every cell of the shared border, and a long edge against short ones can leave pixels between
    /// them.
    static func baseFanIndices(cells n: Int) -> [UInt16] {
        let stride = n + 1
        // The border, counter-clockwise seen from above.
        var border: [(Int, Int)] = []
        border += (0..<n).map { ($0, 0) }
        border += (0..<n).map { (n, $0) }
        border += (0..<n).map { (n - $0, n) }
        border += (0..<n).map { (0, n - $0) }
        let centre = UInt16((n / 2) * stride + n / 2)
        var indices: [UInt16] = []
        for k in border.indices {
            let a = border[k]
            let b = border[(k + 1) % border.count]
            indices += [centre, UInt16(a.1 * stride + a.0), UInt16(b.1 * stride + b.0)]
        }
        return indices
    }
}

// MARK: - Per-piece GPU buffers

/// The buffers of one holed piece.
///
/// Its contents never change once built (an edit that changes them makes a new one), so a frame still
/// being drawn keeps reading what it was planned with.
final class HeightfieldHolePiece {
    let geometry: HeightfieldHoleGeometry
    /// `nil` when the patch draws no quad.
    ///
    /// The base under the patch is drawn from these too.
    let sheetIndices: MTLBuffer?
    /// The wall segments of the four facings, in one buffer; `nil` when there are none.
    let wallSegments: MTLBuffer?
    /// First segment and segment count in `wallSegments` per facing (-X, +X, -Y, +Y).
    let wallRanges: [(first: Int, count: Int)]
    var sheetIndexCount: Int { geometry.indices.count }

    init?(geometry: HeightfieldHoleGeometry, device: MTLDevice) {
        self.geometry = geometry
        if geometry.indices.isEmpty {
            sheetIndices = nil
        } else {
            guard let buffer = Self.buffer(geometry.indices, device: device) else { return nil }
            sheetIndices = buffer
        }
        var segments: [UInt32] = []
        var ranges: [(first: Int, count: Int)] = []
        for facing in geometry.walls {
            ranges.append((segments.count, facing.count))
            segments += facing
        }
        wallRanges = ranges
        if segments.isEmpty {
            wallSegments = nil
        } else {
            guard let buffer = Self.buffer(segments, device: device) else { return nil }
            wallSegments = buffer
        }
    }

    private static func buffer<T>(_ values: [T], device: MTLDevice) -> MTLBuffer? {
        values.withUnsafeBytes {
            device.makeBuffer(
                bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
        }
    }
}

// MARK: - Per-field state

/// Which patches and draw tiles of one field have an empty cell, and what is drawn for them.
struct HeightfieldHoles {
    let cols: Int
    let rows: Int
    let patchCols: Int
    let patchRows: Int
    /// The most patches with both empty cells and surface drawn one by one (`drawsTiles`).
    let maxPatches: Int
    /// Per patch, row-major: whether it has an empty cell among its vertices.
    private(set) var isHoleyPatch: [Bool]
    /// Per draw tile, row-major: whether one of its patches does.
    private(set) var isHoleyTile: [Bool]
    /// Whether each holed tile is drawn whole at level 0 rather than as patches.
    private(set) var drawsTiles = false
    /// The buffers of what draws anything: holed patches by patch index, or with `drawsTiles` holed
    /// tiles by tile index.
    private(set) var pieces: [Int: HeightfieldHolePiece] = [:]
    /// Pieces rebuilt since creation; for tests.
    private(set) var rebuiltPieces = 0
    /// Per patch: whether it has surface as well as an empty cell, so draws something of its own.
    private var isMixedPatch: [Bool]
    private(set) var mixedPatches = 0
    /// Geometry `update` made whose buffers `makeBuffers` has still to make.
    private var pending: [Int: HeightfieldHoleGeometry] = [:]

    init(width: Int, height: Int, maxPatches: Int = HeightfieldLayout.maxHolePatches) {
        cols = HeightfieldLayout.drawTileCount(cells: width)
        rows = HeightfieldLayout.drawTileCount(cells: height)
        patchCols = HeightfieldLayout.patchCount(cells: width)
        patchRows = HeightfieldLayout.patchCount(cells: height)
        self.maxPatches = maxPatches
        isHoleyPatch = [Bool](repeating: false, count: patchCols * patchRows)
        isMixedPatch = isHoleyPatch
        isHoleyTile = [Bool](repeating: false, count: cols * rows)
    }

    /// Cells per side of a piece.
    var pieceCells: Int {
        drawsTiles ? HeightfieldLayout.tileCells : HeightfieldLayout.patchCells
    }

    /// Re-reads the patches that the cells of `regions` can have changed, or every patch when
    /// `regions` is `nil`, and the geometry that follows; `makeBuffers` then makes it drawable.
    ///
    /// `regions` are those in which a cell gained or lost its surface.
    mutating func update(
        regions: [HeightfieldRegion]?, width: Int, height: Int,
        heights: UnsafeBufferPointer<Float>
    ) {
        var dirty = [Bool](repeating: regions == nil, count: patchCols * patchRows)
        let n = HeightfieldLayout.patchCells
        for region in regions ?? [] {
            // A cell is a corner of quads of the patch it is in and, on a border, of the patch
            // before, and a patch's walls on its far borders depend on whether the one after is
            // holed.
            let firstX = max(0, (region.x - 1) / n - 1)
            let firstY = max(0, (region.y - 1) / n - 1)
            let lastX = min(patchCols - 1, region.maxX / n)
            let lastY = min(patchRows - 1, region.maxY / n)
            guard firstX <= lastX, firstY <= lastY else { continue }
            for py in firstY...lastY {
                for px in firstX...lastX { dirty[py * patchCols + px] = true }
            }
        }
        // Every flag first: a piece's walls read its neighbours'.
        var dirtyTiles = [Bool](repeating: false, count: cols * rows)
        let perTile = HeightfieldLayout.patchesPerTile
        for index in dirty.indices where dirty[index] {
            let found = HeightfieldLayout.contents(
                px: index % patchCols, py: index / patchCols, width: width, height: height,
                heights: heights)
            let mixed = found.empty && found.present
            if mixed != isMixedPatch[index] { mixedPatches += mixed ? 1 : -1 }
            isMixedPatch[index] = mixed
            isHoleyPatch[index] = found.empty
            dirtyTiles[index / patchCols / perTile * cols + index % patchCols / perTile] = true
        }
        var flippedTiles: [Int] = []
        for tile in dirtyTiles.indices where dirtyTiles[tile] {
            let x = tile % cols * perTile
            let y = tile / cols * perTile
            let holey = (y..<min(y + perTile, patchRows)).contains { py in
                (x..<min(x + perTile, patchCols)).contains { isHoleyPatch[py * patchCols + $0] }
            }
            if holey != isHoleyTile[tile] { flippedTiles.append(tile) }
            isHoleyTile[tile] = holey
        }

        // Back to patches only well under the cap, so edits round it do not rebuild everything
        // each time.
        let wasTiles = drawsTiles
        if mixedPatches > maxPatches {
            drawsTiles = true
        } else if mixedPatches <= maxPatches / 4 * 3 {
            drawsTiles = false
        }
        if drawsTiles != wasTiles {
            pieces = [:]
            pending = [:]
            dirty = [Bool](repeating: true, count: dirty.count)
            dirtyTiles = [Bool](repeating: true, count: dirtyTiles.count)
        }

        if drawsTiles {
            // A tile's walls on its far borders depend on whether the one after is holed.
            for tile in flippedTiles {
                if tile % cols > 0 { dirtyTiles[tile - 1] = true }
                if tile >= cols { dirtyTiles[tile - cols] = true }
            }
            for tile in dirtyTiles.indices where dirtyTiles[tile] {
                let (px, py) = (tile % cols, tile / cols)
                rebuild(
                    tile, holey: isHoleyTile[tile], px: px, py: py,
                    rightIsHoley: px + 1 < cols && isHoleyTile[tile + 1],
                    topIsHoley: py + 1 < rows && isHoleyTile[tile + cols],
                    width: width, height: height, heights: heights)
            }
        } else {
            for index in dirty.indices where dirty[index] {
                let (px, py) = (index % patchCols, index / patchCols)
                rebuild(
                    index, holey: isHoleyPatch[index], px: px, py: py,
                    rightIsHoley: px + 1 < patchCols && isHoleyPatch[index + 1],
                    topIsHoley: py + 1 < patchRows && isHoleyPatch[index + patchCols],
                    width: width, height: height, heights: heights)
            }
        }
    }

    private mutating func rebuild(
        _ index: Int, holey: Bool, px: Int, py: Int, rightIsHoley: Bool, topIsHoley: Bool,
        width: Int, height: Int, heights: UnsafeBufferPointer<Float>
    ) {
        pending[index] = nil
        guard holey else {
            pieces[index] = nil
            return
        }
        let geometry = HeightfieldLayout.holeGeometry(
            px: px, py: py, cells: pieceCells, width: width, height: height,
            rightIsHoley: rightIsHoley, topIsHoley: topIsHoley, heights: heights)
        if pieces[index]?.geometry == geometry { return }
        pieces[index] = nil
        if !geometry.isEmpty { pending[index] = geometry }
    }

    /// Makes the buffers of what `update` rebuilt, apart from it so that it needs no lock on the
    /// field.
    mutating func makeBuffers(device: MTLDevice) {
        for (index, geometry) in pending {
            rebuiltPieces += 1
            pieces[index] = HeightfieldHolePiece(geometry: geometry, device: device)
        }
        pending = [:]
    }
}

// MARK: - Frame plan

/// The holed part of one planned heightfield; a plan of a field with no empty cell has none.
struct HeightfieldHolePlan {
    /// The whole tiles are the first `wholeCount` instances of the plan's instance buffer.
    var wholeCount: Int
    /// The patches with no empty cell of the planned holed tiles, by level of detail, as ranges of
    /// instances.
    var patchRanges: [(first: Int, count: Int)]
    /// With a skirt, those of them on the field's edge, by edge (-X, +X, -Y, +Y) and level.
    var patchWallRanges: [[(first: Int, count: Int)]]
    /// Each planned holed piece: its instance in the buffer and what it draws.
    var pieces: [(instance: Int, piece: HeightfieldHolePiece)]
    /// Cells per side of those pieces.
    var pieceCells: Int
}

/// The level of detail of each patch of the planned tiles, and the levels its edges and corners
/// share with its neighbours, so that whole tiles and patches meet without a crack.
struct HeightfieldPatchLevels {
    let holes: HeightfieldHoles
    /// Per draw tile; already held to `maxPatchLevel` in and beside holed tiles.
    let tileLevels: [UInt8]

    private func tile(_ px: Int, _ py: Int) -> Int {
        let perTile = HeightfieldLayout.patchesPerTile
        return py / perTile * holes.cols + px / perTile
    }

    private func contains(_ px: Int, _ py: Int) -> Bool {
        px >= 0 && py >= 0 && px < holes.patchCols && py < holes.patchRows
    }

    /// The level patch `(px, py)` is drawn at.
    func level(_ px: Int, _ py: Int) -> Int {
        holes.isHoleyPatch[py * holes.patchCols + px] ? 0 : Int(tileLevels[tile(px, py)])
    }

    /// The level patch `(px, py)` shares with what is across its edge towards `(dx, dy)`.
    ///
    /// Between two holed tiles, or inside one, the coarser of the two patches. Against a whole tile,
    /// the coarser of the two tiles' levels, which is the one the whole tile's edge is drawn at; the
    /// edge is all surface then.
    func edge(_ px: Int, _ py: Int, _ dx: Int, _ dy: Int) -> Int {
        let own = level(px, py)
        let nx = px + dx
        let ny = py + dy
        guard contains(nx, ny) else { return own }
        let here = tile(px, py)
        let there = tile(nx, ny)
        if here != there, !(holes.isHoleyTile[here] && holes.isHoleyTile[there]) {
            return Int(max(tileLevels[here], tileLevels[there]))
        }
        return max(own, level(nx, ny))
    }

    /// The level of the corner of patch `(px, py)` on its side `(dx, dy)`, the same for every patch
    /// and whole tile that meets there.
    func corner(_ px: Int, _ py: Int, _ dx: Int, _ dy: Int) -> Int {
        // Over the up to four patches meeting here; no collections, as this runs for every patch
        // of every planned holed tile each frame.
        let own = tile(px, py)
        var severalTiles = false
        var anyWhole = false
        var tileMax = 0
        var patchMax = 0
        func add(_ x: Int, _ y: Int) {
            guard contains(x, y) else { return }
            let there = tile(x, y)
            severalTiles = severalTiles || there != own
            anyWhole = anyWhole || !holes.isHoleyTile[there]
            tileMax = max(tileMax, Int(tileLevels[there]))
            patchMax = max(patchMax, level(x, y))
        }
        add(px, py)
        add(px + dx, py)
        add(px, py + dy)
        add(px + dx, py + dy)
        // A whole tile draws this point, at a corner of its own or along one of its edges.
        return severalTiles && anyWhole ? tileMax : patchMax
    }

    /// Whether no tile around tile `(tx, ty)` is coarser than it.
    func isCoarsest(tx: Int, ty: Int) -> Bool {
        let own = tileLevels[ty * holes.cols + tx]
        for y in max(ty - 1, 0)...min(ty + 1, holes.rows - 1) {
            for x in max(tx - 1, 0)...min(tx + 1, holes.cols - 1)
            where tileLevels[y * holes.cols + x] > own {
                return false
            }
        }
        return true
    }

    /// `packed(px, py)`, without reading the neighbours of a patch that cannot differ from its
    /// tile.
    ///
    /// A patch with no empty cell has its tile's level on every edge and corner, unless it is on the
    /// tile's border and a tile there is coarser. `tileIsCoarsest` is `isCoarsest` of its tile.
    func packed(_ px: Int, _ py: Int, tileIsCoarsest: Bool) -> UInt32 {
        let inner = 1..<HeightfieldLayout.patchesPerTile - 1
        let isInner =
            inner.contains(px % HeightfieldLayout.patchesPerTile)
            && inner.contains(py % HeightfieldLayout.patchesPerTile)
        if (isInner || tileIsCoarsest) && !holes.isHoleyPatch[py * holes.patchCols + px] {
            // The level in all eight 3-bit fields.
            return UInt32(tileLevels[tile(px, py)]) * 0o11111111
        }
        return packed(px, py)
    }

    /// `HeightfieldTileInstance.levels` of patch `(px, py)`, without the lattice bits.
    func packed(_ px: Int, _ py: Int) -> UInt32 {
        let edges =
            UInt32(edge(px, py, -1, 0)) | UInt32(edge(px, py, 1, 0)) << 3
            | UInt32(edge(px, py, 0, -1)) << 6 | UInt32(edge(px, py, 0, 1)) << 9
        let corners =
            UInt32(corner(px, py, -1, -1)) << 12 | UInt32(corner(px, py, 1, -1)) << 15
            | UInt32(corner(px, py, -1, 1)) << 18 | UInt32(corner(px, py, 1, 1)) << 21
        return edges | corners
    }
}

extension HeightfieldHoles {

    /// Holds the levels of every holed tile and its eight neighbours to what a patch can meet.
    ///
    /// An edge cannot snap to a level coarser than a patch. With `drawsTiles`, puts holed tiles at
    /// level 0.
    func limit(_ levels: inout [UInt8]) {
        // Drawn whole, a holed tile is at level 0 and meets its neighbours as any tile does.
        if drawsTiles {
            for tile in isHoleyTile.indices where isHoleyTile[tile] { levels[tile] = 0 }
            return
        }
        let limit = UInt8(HeightfieldLayout.maxPatchLevel)
        for tile in isHoleyTile.indices where isHoleyTile[tile] {
            let x = tile % cols
            let y = tile / cols
            for ny in max(y - 1, 0)...min(y + 1, rows - 1) {
                for nx in max(x - 1, 0)...min(x + 1, cols - 1) {
                    levels[ny * cols + nx] = min(levels[ny * cols + nx], limit)
                }
            }
        }
    }
}

/// The patch instances of the planned holed tiles, gathered tile by tile.
struct HeightfieldPatchInstances {
    /// Patches with no empty cell, by level.
    var whole: [[HeightfieldTileInstance]]
    /// With a skirt, those of them on the field's edge again, by edge (-X, +X, -Y, +Y) and level.
    var walls: [[[HeightfieldTileInstance]]]
    var holed: [(instance: HeightfieldTileInstance, piece: HeightfieldHolePiece)] = []
    /// Holed tiles with anything to draw, by the tile's own level.
    var tileCounts = [Int](repeating: 0, count: HeightfieldLayout.levelCount)
    private let patchLevels: HeightfieldPatchLevels?

    init(holes: HeightfieldHoles?, levels: [UInt8], skirted: Bool) {
        patchLevels = holes.map { HeightfieldPatchLevels(holes: $0, tileLevels: levels) }
        let perLevel = [[HeightfieldTileInstance]](
            repeating: [], count: holes == nil ? 0 : HeightfieldLayout.maxPatchLevel + 1)
        whole = perLevel
        walls = [[[HeightfieldTileInstance]]](repeating: perLevel, count: skirted ? 4 : 0)
    }

    /// Adds holed tile `(tx, ty)`, as its patches or whole; `tileInstance` is what a whole tile
    /// there would be drawn with.
    mutating func append(tx: Int, ty: Int, tileInstance: HeightfieldTileInstance) {
        guard let patchLevels else { return }
        let holes = patchLevels.holes
        if holes.drawsTiles {
            // One with nothing to draw is left out.
            guard let piece = holes.pieces[ty * holes.cols + tx] else { return }
            holed.append((tileInstance, piece))
            tileCounts[0] += 1
            return
        }
        let lattice = tileInstance.lattice
        let borders = tileInstance.levels >> 24
        let perTile = HeightfieldLayout.patchesPerTile
        let n = HeightfieldLayout.patchCells
        var drew = false
        let coarsest = patchLevels.isCoarsest(tx: tx, ty: ty)
        for py in (ty * perTile)..<min((ty + 1) * perTile, holes.patchRows) {
            for px in (tx * perTile)..<min((tx + 1) * perTile, holes.patchCols) {
                // The lattice's half lines on a tile border: the patches on the tile's low edges
                // draw theirs. (A shader reads a far border 64 cells on, which a patch is not.)
                let lowX = px % perTile == 0 ? borders & 1 : 0
                let low = lowX | (py % perTile == 0 ? borders & 4 : 0)
                let instance = HeightfieldTileInstance(
                    origin: SIMD2(UInt32(px * n), UInt32(py * n)),
                    levels: patchLevels.packed(px, py, tileIsCoarsest: coarsest) | low << 24,
                    lattice: lattice)
                let index = py * holes.patchCols + px
                if holes.isHoleyPatch[index] {
                    // One with nothing to draw is left out.
                    guard let piece = holes.pieces[index] else { continue }
                    holed.append((instance, piece))
                } else {
                    let level = patchLevels.level(px, py)
                    whole[level].append(instance)
                    if !walls.isEmpty {
                        if px == 0 { walls[0][level].append(instance) }
                        if px == holes.patchCols - 1 { walls[1][level].append(instance) }
                        if py == 0 { walls[2][level].append(instance) }
                        if py == holes.patchRows - 1 { walls[3][level].append(instance) }
                    }
                }
                drew = true
            }
        }
        if drew { tileCounts[Int(patchLevels.tileLevels[ty * holes.cols + tx])] += 1 }
    }
}

// MARK: - Encoding

extension HeightfieldDrawSet {

    /// `HeightfieldDrawParams.part` of a base draw (`HF_PART_BASE`).
    private static var basePart: Int { 5 }

    /// The draw parameters of a patch draw at `level`.
    private func patchParams(level: Int) -> HeightfieldDrawParams {
        var drawParams = params
        drawParams.level = UInt32(level)
        drawParams.quads = UInt32(HeightfieldLayout.patchCells >> level)
        return drawParams
    }

    /// The draw parameters of the holed pieces: `cells` a side, at level 0.
    private func pieceParams(cells: Int) -> HeightfieldDrawParams {
        var drawParams = params
        drawParams.level = 0
        drawParams.quads = UInt32(cells)
        return drawParams
    }

    private func bind(
        _ drawParams: inout HeightfieldDrawParams, encoder: MTLRenderCommandEncoder,
        setFragmentParams: Bool
    ) {
        encoder.setVertexBytes(
            &drawParams, length: MemoryLayout<HeightfieldDrawParams>.size, index: 3)
        if setFragmentParams {
            encoder.setFragmentBytes(
                &drawParams, length: MemoryLayout<HeightfieldDrawParams>.size, index: 3)
        }
    }

    /// Draws the sheet of the patches and pieces of every planned holed tile, with the pass's sheet
    /// pipeline,
    /// textures and uniforms already bound.
    func encodeHoleDraws(encoder: MTLRenderCommandEncoder, setFragmentParams: Bool) {
        guard let holes = plan.holes, let instances = plan.instanceBuffer else { return }
        let stride = MemoryLayout<HeightfieldTileInstance>.stride
        for (level, range) in holes.patchRanges.enumerated() where range.count > 0 {
            var drawParams = patchParams(level: level)
            bind(&drawParams, encoder: encoder, setFragmentParams: setFragmentParams)
            encoder.setVertexBuffer(instances, offset: range.first * stride, index: 2)
            let indexLevel = level + HeightfieldLayout.patchShift
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: indexCounts[indexLevel], indexType: .uint16,
                indexBuffer: indexBuffers[indexLevel], indexBufferOffset: 0,
                instanceCount: range.count)
        }
        var drawParams = pieceParams(cells: holes.pieceCells)
        bind(&drawParams, encoder: encoder, setFragmentParams: setFragmentParams)
        for (instance, piece) in holes.pieces {
            guard let indices = piece.sheetIndices else { continue }
            encoder.setVertexBuffer(instances, offset: instance * stride, index: 2)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: piece.sheetIndexCount, indexType: .uint16,
                indexBuffer: indices, indexBufferOffset: 0)
        }
    }

    /// Draws the walls of the planned holed pieces and the base under the drawn surface, with the
    /// holed skirt pipeline of the pass already set.
    ///
    /// The walls along the field's edge of whole tiles and whole patches are ordinary skirt draws;
    /// these are all the others.
    func encodeHoleSkirtDraws(
        encoder: MTLRenderCommandEncoder, skirtPlan: HeightfieldSkirtPlan, setFragmentParams: Bool
    ) {
        guard let holes = plan.holes, let instances = plan.instanceBuffer else { return }
        let stride = MemoryLayout<HeightfieldTileInstance>.stride
        func bindParams(cells: Int, part: UInt32) {
            var drawParams = pieceParams(cells: cells)
            drawParams.part = part
            drawParams.baseHeight = skirtPlan.skirt.baseHeight
            bind(&drawParams, encoder: encoder, setFragmentParams: setFragmentParams)
        }
        // The wall vertex function declares the segments buffer, which a whole patch's strip and
        // the base do not read.
        encoder.setVertexBuffer(instances, offset: 0, index: 4)
        // Walls of the holed pieces: one instance per segment, of a one-quad wall strip.
        let oneQuad = HeightfieldLayout.maxLevel
        for facing in 0..<4 {
            bindParams(cells: holes.pieceCells, part: UInt32(facing + 1))
            for (instance, piece) in holes.pieces where piece.wallRanges[facing].count > 0 {
                guard let segments = piece.wallSegments else { continue }
                encoder.setVertexBuffer(instances, offset: instance * stride, index: 2)
                encoder.setVertexBuffer(
                    segments,
                    offset: piece.wallRanges[facing].first * MemoryLayout<UInt32>.stride, index: 4)
                encoder.drawIndexedPrimitives(
                    type: .triangle, indexCount: skirtShared.indexCounts[oneQuad],
                    indexType: .uint16, indexBuffer: skirtShared.indexBuffers[oneQuad],
                    indexBufferOffset: 0, instanceCount: piece.wallRanges[facing].count)
            }
        }
        guard skirtPlan.drawsBase else { return }
        // The base is the drawn surface seen from below, so its triangles are wound as the sheet's
        // and the front face is the other way round for them. The pass's is Metal's default.
        encoder.setFrontFacing(.counterClockwise)
        defer { encoder.setFrontFacing(.clockwise) }
        encoder.setVertexBuffer(instances, offset: 0, index: 4)
        if holes.wholeCount > 0 {
            bindParams(cells: HeightfieldLayout.tileCells, part: UInt32(Self.basePart))
            encoder.setVertexBuffer(instances, offset: 0, index: 2)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: skirtShared.tileFan.count, indexType: .uint16,
                indexBuffer: skirtShared.tileFan.buffer, indexBufferOffset: 0,
                instanceCount: holes.wholeCount)
        }
        let wholePatches = holes.patchRanges.reduce(0) { $0 + $1.count }
        if wholePatches > 0, let first = holes.patchRanges.first?.first {
            // The patches of every level are one run of instances.
            bindParams(cells: HeightfieldLayout.patchCells, part: UInt32(Self.basePart))
            encoder.setVertexBuffer(instances, offset: first * stride, index: 2)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: skirtShared.patchFan.count, indexType: .uint16,
                indexBuffer: skirtShared.patchFan.buffer, indexBufferOffset: 0,
                instanceCount: wholePatches)
        }
        bindParams(cells: holes.pieceCells, part: UInt32(Self.basePart))
        for (instance, piece) in holes.pieces {
            guard let indices = piece.sheetIndices else { continue }
            encoder.setVertexBuffer(instances, offset: instance * stride, index: 2)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: piece.sheetIndexCount, indexType: .uint16,
                indexBuffer: indices, indexBufferOffset: 0)
        }
    }
}
