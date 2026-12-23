// Heightfield.swift
// OCCTSwiftViewport
//
// A dynamic heightfield surface: a grid of cell heights plus an 8-bit attribute per cell, displaced
// in the vertex stage and updated in place by rectangle. Design notes live in
// docs/reference/Heightfield.md.

import Foundation
import os
import simd

/// A rectangle of cells: `x`, `y` is the first cell, `width` x `height` the extent.
public struct HeightfieldRegion: Sendable, Hashable {
    /// Column of the first cell.
    public var x: Int
    /// Row of the first cell.
    public var y: Int
    /// Cells along X.
    public var width: Int
    /// Cells along Y.
    public var height: Int

    /// Creates a region from its first cell and extent.
    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// The number of cells the rectangle covers.
    public var cellCount: Int { max(width, 0) * max(height, 0) }

    /// Whether the region covers no cells.
    public var isEmpty: Bool { width <= 0 || height <= 0 }

    /// One past the last column and row.
    var maxX: Int { x + width }
    var maxY: Int { y + height }

    /// The part of the rectangle inside a `width` x `height` field, or `nil` when none is.
    func clamped(toWidth fieldWidth: Int, height fieldHeight: Int) -> HeightfieldRegion? {
        let x0 = max(x, 0)
        let y0 = max(y, 0)
        let x1 = min(maxX, fieldWidth)
        let y1 = min(maxY, fieldHeight)
        guard x1 > x0, y1 > y0 else { return nil }
        return HeightfieldRegion(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

/// A pick that landed on a heightfield: the cell and what it held when the pick was decoded.
///
/// The cell is never an empty one (``Heightfield/emptyHeight``).
public struct HeightfieldHit: Sendable, Hashable {
    /// The cell, column `x` and row `y`.
    ///
    /// For a pick on the sheet the cell under it. For a pick on a ``HeightfieldSkirt`` wall the edge
    /// cell beside it, and for one on the base the cell above it.
    public let cell: SIMD2<Int>
    /// `y * width + x`, which is also ``PickResult/triangleIndex``.
    public let cellIndex: Int
    /// The cell's height.
    public let height: Float
    /// The cell's attribute (0 = untouched).
    public let attribute: UInt8
    /// The cell's id when the field ``Heightfield/tracksIDs``, else `nil`.
    public let id: UInt32?
    /// Which part of the field was hit: the sheet, or a wall or the base of its ``Heightfield/skirt``.
    public internal(set) var part: HeightfieldPart = .top
}

/// Why a ``Heightfield`` could not be created.
public enum HeightfieldError: Error, Sendable, Hashable, CustomStringConvertible {
    /// A side is shorter than 2 cells: a surface needs at least one quad.
    case sizeTooSmall(width: Int, height: Int)
    /// A side is longer than ``Heightfield/maximumDimension``, which the GPU height texture cannot hold.
    case sizeExceedsMaximum(width: Int, height: Int, maximum: Int)
    /// A data array does not hold one value per cell (or per region cell).
    case countMismatch(name: String, expected: Int, actual: Int)
    /// The cell size is not finite and positive on both axes.
    case invalidCellSize(SIMD2<Float>)

    public var description: String {
        switch self {
        case .sizeTooSmall(let width, let height):
            return "Heightfield \(width) x \(height) is too small: each side needs at least 2 cells"
        case .sizeExceedsMaximum(let width, let height, let maximum):
            return
                "Heightfield \(width) x \(height) exceeds the maximum of \(maximum) cells per side"
        case .countMismatch(let name, let expected, let actual):
            return "Heightfield \(name) holds \(actual) values, expected \(expected)"
        case .invalidCellSize(let size):
            return "Heightfield cell size \(size) must be finite and positive"
        }
    }
}

/// How a heightfield's heights are stored on the GPU.
public enum HeightfieldPrecision: Sendable, Hashable {
    /// 32-bit floats (`r32Float`). The default.
    case float32
    /// 16-bit floats (`r16Float`): half the memory and upload size, 11 bits of mantissa.
    case float16
}

/// A grid of cell heights drawn as a displaced surface, with a per-cell attribute that selects a
/// colour from a 256-entry ramp (attribute 0 = untouched, shaded as the body's ordinary material).
///
/// A heightfield is a handle, not a value: attach it to a ``ViewportBody`` with
/// ``ViewportBody/heightfield`` and change it in place with
/// ``replace(region:heights:attributes:ids:)``. Nothing in SwiftUI state has to change for the
/// viewport to pick the edit up: each renderer remembers the version it last drew and uploads only
/// the tiles that changed since. The same handle can be drawn by any number of renderers at once.
///
/// Heights are body-local Z. Cell `(i, j)` occupies `origin + (i, j) * cellSize` to one cell
/// further; the surface passes through the cell centres, so the drawn mesh spans half a cell
/// inside that rectangle on every side.
///
/// A cell whose height is not finite (``emptyHeight``) holds no surface: a quad of the surface is
/// drawn only when all four of its cells hold one, so a footprint that is not a rectangle, or a
/// hole, is a set of cells outside it.
public final class Heightfield: InPlaceBodyContent, @unchecked Sendable {

    /// The height that marks a cell as holding no surface.
    ///
    /// Any height that is not finite (NaN, `+infinity` or `-infinity`) does, and this is the one to
    /// write. Such a cell draws nothing, is not picked or hit by
    /// ``raycast(origin:direction:maxDistance:)``, and takes no part in ``heightRange``. Open and
    /// close holes by writing it, or a finite height, with
    /// ``replace(region:heights:attributes:ids:)``.
    public static let emptyHeight = Float.nan

    /// Entries in the colour ramp (and distinct attribute values).
    public static let rampSize = 256

    /// The default for ``ViewportConfiguration/heightfieldMeshCellPixels``: 4 pixels.
    public static let defaultMeshCellPixels: Float = 4

    /// The values ``ViewportConfiguration/heightfieldMeshCellPixels`` is clamped to when drawn.
    public static let meshCellPixelsRange: ClosedRange<Float> = 1...32

    /// The default for ``ViewportConfiguration/heightfieldLatticePixels``: 16 pixels.
    public static let defaultLatticePixels: Float = 16

    /// The values ``ViewportConfiguration/heightfieldLatticePixels`` is clamped to when drawn.
    public static let latticePixelsRange: ClosedRange<Float> = 1...256

    /// The most cells a field can have along either side.
    ///
    /// The GPU height texture is padded to whole 64-cell tiles plus one, and a Metal texture is at
    /// most 16,384 texels wide, which allows 16,321 cells. Creating a larger field throws
    /// ``HeightfieldError/sizeExceedsMaximum(width:height:maximum:)``.
    public static let maximumDimension = 16_321

    /// Cells along X.
    public let width: Int
    /// Cells along Y.
    public let height: Int
    /// Body-local XY of the corner of cell (0, 0).
    public let origin: SIMD2<Float>
    /// Body-local size of one cell.
    public let cellSize: SIMD2<Float>
    /// GPU storage precision of the heights.
    ///
    /// The CPU mirror is always 32-bit.
    public let precision: HeightfieldPrecision
    /// Whether the field keeps an integer id per cell, returned by picks.
    public let tracksIDs: Bool

    /// Change-log entries retained before a renderer that fell behind re-uploads everything.
    static let logCapacity = 4096

    private struct State {
        var heights: [Float]
        var attributes: [UInt8]
        var ids: [UInt32]
        var version: UInt64 = 1
        var log: [(version: UInt64, region: HeightfieldRegion, changesPresence: Bool)] = []
        /// The version of the newest edit trimmed from `log`: the log holds every later edit.
        var logFloor: UInt64 = 0
        /// The running range of the finite heights: `minHeight > maxHeight` when there are none.
        var minHeight: Float
        var maxHeight: Float
        /// How many cells hold no surface.
        var emptyCount: Int
        /// Bumped when `minHeight`/`maxHeight` change, so cached bounds can be invalidated.
        var boundsVersion: UInt64 = 1
        var ramp: [SIMD4<Float>]
        var rampSpace: AuthoredColorSpace = .sRGB
        var rampVersion: UInt64 = 1
        var skirt: HeightfieldSkirt?

        var runningRange: ClosedRange<Float> {
            minHeight <= maxHeight ? minHeight...maxHeight : 0...0
        }
    }

    private let state: OSAllocatedUnfairLock<State>
    /// Called after every edit, so that a paused view draws it at once (#343).
    let changeWakers: ChangeWakers? = ChangeWakers()

    /// Creates a field with every cell at `initialHeight`, attribute 0 and id 0.
    ///
    /// `skirt` gives the field side walls and a base, so it reads as the top of a solid block; `nil`
    /// (the default) draws the sheet alone. It can be set later with ``skirt``.
    ///
    /// - Throws: ``HeightfieldError`` when a side is under 2 or over ``maximumDimension`` cells,
    ///   or the cell size is not finite and positive.
    public convenience init(
        width: Int, height: Int, origin: SIMD2<Float> = .zero,
        cellSize: SIMD2<Float> = SIMD2(1, 1), initialHeight: Float = 0,
        precision: HeightfieldPrecision = .float32, tracksIDs: Bool = false,
        skirt: HeightfieldSkirt? = nil
    ) throws {
        // Validate before allocating `width * height` values for a size that cannot be drawn.
        try Self.validate(width: width, height: height, cellSize: cellSize)
        try self.init(
            width: width, height: height, origin: origin, cellSize: cellSize,
            heights: [Float](repeating: initialHeight, count: width * height),
            precision: precision, tracksIDs: tracksIDs, skirt: skirt)
    }

    /// Creates a field from row-major `heights` (`width * height` values, row 0 first).
    ///
    /// `attributes` and `ids` are the same shape and default to 0. Passing `ids` implies
    /// `tracksIDs`. `skirt` is as for the other initializer.
    ///
    /// - Throws: ``HeightfieldError`` for a size outside `2...maximumDimension`, a cell size that
    ///   is not finite and positive, or an array that does not hold `width * height` values.
    public init(
        width: Int, height: Int, origin: SIMD2<Float> = .zero,
        cellSize: SIMD2<Float> = SIMD2(1, 1), heights: [Float],
        attributes: [UInt8]? = nil, ids: [UInt32]? = nil,
        precision: HeightfieldPrecision = .float32, tracksIDs: Bool = false,
        skirt: HeightfieldSkirt? = nil
    ) throws {
        try Self.validate(width: width, height: height, cellSize: cellSize)
        let count = width * height
        func check(_ name: String, _ actual: Int?) throws {
            if let actual, actual != count {
                throw HeightfieldError.countMismatch(name: name, expected: count, actual: actual)
            }
        }
        try check("heights", heights.count)
        try check("attributes", attributes?.count)
        try check("ids", ids?.count)
        self.width = width
        self.height = height
        self.origin = origin
        self.cellSize = cellSize
        self.precision = precision
        let tracks = tracksIDs || ids != nil
        self.tracksIDs = tracks
        var lo = Float.infinity
        var hi = -Float.infinity
        var empty = 0
        for value in heights {
            if value.isFinite {
                lo = min(lo, value)
                hi = max(hi, value)
            } else {
                empty += 1
            }
        }
        var ramp = [SIMD4<Float>](repeating: SIMD4(1, 1, 1, 1), count: Self.rampSize)
        for i in 1..<Self.rampSize {
            // A neutral default ramp so a freshly attributed cell is visible before the caller
            // supplies its own.
            let t = Float(i) / Float(Self.rampSize - 1)
            ramp[i] = SIMD4(t, 0.35 + 0.4 * (1 - t), 1 - t, 1)
        }
        self.state = OSAllocatedUnfairLock(
            initialState: State(
                heights: heights,
                attributes: attributes ?? [UInt8](repeating: 0, count: count),
                ids: tracks ? (ids ?? [UInt32](repeating: 0, count: count)) : [],
                minHeight: lo, maxHeight: hi, emptyCount: empty, ramp: ramp, skirt: skirt))
    }

    private static func validate(width: Int, height: Int, cellSize: SIMD2<Float>) throws {
        guard width >= 2, height >= 2 else {
            throw HeightfieldError.sizeTooSmall(width: width, height: height)
        }
        guard width <= maximumDimension, height <= maximumDimension else {
            throw HeightfieldError.sizeExceedsMaximum(
                width: width, height: height, maximum: maximumDimension)
        }
        guard cellSize.x.isFinite, cellSize.y.isFinite, cellSize.x > 0, cellSize.y > 0 else {
            throw HeightfieldError.invalidCellSize(cellSize)
        }
    }

    // MARK: - Reading

    /// Incremented by every ``replace(region:heights:attributes:ids:)``, ramp change and ``skirt``
    /// change.
    public var version: UInt64 { state.withLock { $0.version } }

    /// The lowest and highest height the field has held since it was created or
    /// ``recomputeHeightRange()`` last ran.
    ///
    /// Only finite heights count, so empty cells do not widen it; a field that has never held a
    /// surface reports `0...0`.
    ///
    /// A running range: it grows with every edit and never shrinks, so after an edit that lowers
    /// the surface it can exceed the true extremes. That only loosens ``localBounds`` (a larger
    /// camera fit, a slightly conservative tile cull), never the picture or a pick. Call
    /// ``recomputeHeightRange()`` to make it exact when the slack matters.
    public var heightRange: ClosedRange<Float> {
        state.withLock { $0.runningRange }
    }

    /// Bumped whenever ``localBounds`` changes, so a cached bounding box is stale when it changes.
    ///
    /// That is when ``heightRange`` changes, when a ``skirt`` is added, removed or given a new
    /// ``HeightfieldSkirt/baseHeight``, and when the last cell with a surface is emptied or the
    /// first one is filled.
    public var boundsVersion: UInt64 { state.withLock { $0.boundsVersion } }

    /// The body-local box of the surface: the field's footprint by ``heightRange``.
    ///
    /// With a ``skirt`` the box reaches down to its base height. The footprint is the whole grid,
    /// empty cells included; the height is that of ``heightRange``.
    public var localBounds: BoundingBox {
        let (range, skirt) = state.withLock { ($0.runningRange, $0.skirt) }
        let lower = skirt.map { min(range.lowerBound, $0.baseHeight) } ?? range.lowerBound
        let upper = skirt.map { max(range.upperBound, $0.baseHeight) } ?? range.upperBound
        return BoundingBox(
            min: SIMD3(origin.x, origin.y, lower),
            max: SIMD3(
                origin.x + Float(width) * cellSize.x, origin.y + Float(height) * cellSize.y,
                upper))
    }

    /// The side walls and base drawn around the field, or `nil` for the sheet alone (the default).
    ///
    /// Settable at any time, from any thread. A change redraws and re-measures the bounds
    /// (``boundsVersion`` changes when the base height does) but uploads nothing and takes no
    /// rebuild of the body: ``ViewportBody/generation`` is unchanged.
    public var skirt: HeightfieldSkirt? {
        get { state.withLock { $0.skirt } }
        set {
            state.withLock { s in
                guard s.skirt != newValue else { return }
                if s.skirt?.baseHeight != newValue?.baseHeight { s.boundsVersion &+= 1 }
                s.skirt = newValue
                s.version &+= 1
            }
            changeWakers?.wakeAll()
        }
    }

    /// The cell at `(x, y)`: its height, its attribute, and its id when ``tracksIDs``.
    public func sample(x: Int, y: Int) -> (height: Float, attribute: UInt8, id: UInt32?)? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        return state.withLock { s in
            let i = y * width + x
            return (s.heights[i], s.attributes[i], s.ids.isEmpty ? nil : s.ids[i])
        }
    }

    /// The pick payload for cell index `cellIndex` (`y * width + x`) of `part`, or `nil` outside the
    /// field.
    func hit(cellIndex: Int, part: HeightfieldPart = .top) -> HeightfieldHit? {
        guard cellIndex >= 0, cellIndex < width * height else { return nil }
        let x = cellIndex % width
        let y = cellIndex / width
        guard let cell = sample(x: x, y: y) else { return nil }
        return HeightfieldHit(
            cell: SIMD2(x, y), cellIndex: cellIndex, height: cell.height, attribute: cell.attribute,
            id: cell.id, part: part)
    }

    /// The cell containing the body-local point `(x, y)`, or `nil` outside the field.
    public func cell(atLocal point: SIMD2<Float>) -> SIMD2<Int>? {
        let c = (point - origin) / cellSize
        let ix = Int(c.x.rounded(.down))
        let iy = Int(c.y.rounded(.down))
        guard c.x >= 0, c.y >= 0, ix < width, iy < height else { return nil }
        return SIMD2(ix, iy)
    }

    // MARK: - Ramp

    /// The 256-entry colour ramp attributes index into, in ``rampColorSpace``.
    ///
    /// Entry 0 is never used: attribute 0 shades with the body's material.
    public var ramp: [SIMD4<Float>] {
        get { state.withLock { $0.ramp } }
        set {
            state.withLock { s in
                var padded = newValue
                if padded.count < Self.rampSize {
                    padded += [SIMD4<Float>](
                        repeating: padded.last ?? SIMD4(1, 1, 1, 1),
                        count: Self.rampSize - padded.count)
                }
                s.ramp = Array(padded.prefix(Self.rampSize))
                s.rampVersion &+= 1
                s.version &+= 1
            }
            changeWakers?.wakeAll()
        }
    }

    /// The colour space of ``ramp``: sRGB display values (the default) or linear light.
    public var rampColorSpace: AuthoredColorSpace {
        get { state.withLock { $0.rampSpace } }
        set {
            state.withLock { s in
                s.rampSpace = newValue
                s.rampVersion &+= 1
                s.version &+= 1
            }
            changeWakers?.wakeAll()
        }
    }

    // MARK: - Writing

    /// Replaces a rectangle of cells in place.
    ///
    /// `heights` is row-major with `region.width` values per row. `attributes` and `ids` are the
    /// same shape and `nil` leaves that channel as it was; `ids` is ignored unless ``tracksIDs``.
    /// A region that reaches past the field is clipped. The edit is cheap: it copies the rows
    /// into the CPU mirror and logs the rectangle; the GPU upload happens at the next draw, per
    /// 64 x 64 tile, however many edits piled up.
    public func replace(
        region: HeightfieldRegion, heights: [Float], attributes: [UInt8]? = nil,
        ids: [UInt32]? = nil
    ) {
        guard !region.isEmpty else { return }
        precondition(
            heights.count == region.cellCount, "heights must hold region.width * region.height")
        precondition(
            attributes == nil || attributes!.count == region.cellCount,
            "attributes must match the region")
        precondition(ids == nil || ids!.count == region.cellCount, "ids must match the region")
        guard let clipped = region.clamped(toWidth: width, height: height) else { return }
        let stride = region.width
        let fieldWidth = width
        let tracks = tracksIDs
        let cellCount = width * height
        state.withLock { s in
            var lo = s.minHeight
            var hi = s.maxHeight
            // An old height is only read where the new one could change whether the cell holds a
            // surface: when the field had an empty cell, or the new one is empty. With no empty cell
            // every old height is finite, so a finite new one changes nothing.
            let hadEmpty = s.emptyCount > 0
            let wasAllEmpty = s.emptyCount == cellCount
            var emptyChange = 0
            var changesPresence = false
            for row in 0..<clipped.height {
                let src = (clipped.y - region.y + row) * stride + (clipped.x - region.x)
                let dst = (clipped.y + row) * fieldWidth + clipped.x
                heights.withUnsafeBufferPointer { h in
                    s.heights.withUnsafeMutableBufferPointer { m in
                        // The common row: every new height is finite, and so is every old one
                        // (known without a look when the field has no empty cell). Nothing
                        // changes presence, so the row is one scan for its range and one copy,
                        // which is what keeps this loop as fast as it was before #298 (#331).
                        let from = h.baseAddress! + src
                        let to = m.baseAddress! + dst
                        if let range = Self.finiteRange(from, count: clipped.width),
                            !hadEmpty || Self.finiteRange(to, count: clipped.width) != nil
                        {
                            to.update(from: from, count: clipped.width)
                            lo = min(lo, range.lo)
                            hi = max(hi, range.hi)
                            return
                        }
                        for i in 0..<clipped.width {
                            let v = h[src + i]
                            let isFinite = v.isFinite
                            if !isFinite || hadEmpty, isFinite != m[dst + i].isFinite {
                                changesPresence = true
                                emptyChange += isFinite ? -1 : 1
                            }
                            m[dst + i] = v
                            if isFinite {
                                lo = min(lo, v)
                                hi = max(hi, v)
                            }
                        }
                    }
                }
                if let attributes {
                    attributes.withUnsafeBufferPointer { a in
                        s.attributes.withUnsafeMutableBufferPointer { m in
                            (m.baseAddress! + dst).update(
                                from: a.baseAddress! + src, count: clipped.width)
                        }
                    }
                }
                if tracks, let ids {
                    ids.withUnsafeBufferPointer { a in
                        s.ids.withUnsafeMutableBufferPointer { m in
                            (m.baseAddress! + dst).update(
                                from: a.baseAddress! + src, count: clipped.width)
                        }
                    }
                }
            }
            s.emptyCount += emptyChange
            if lo < s.minHeight || hi > s.maxHeight || wasAllEmpty != (s.emptyCount == cellCount) {
                s.boundsVersion &+= 1
            }
            s.minHeight = lo
            s.maxHeight = hi
            s.version &+= 1
            s.log.append((s.version, clipped, changesPresence))
            if s.log.count > Self.logCapacity * 2 {
                s.logFloor = s.log[Self.logCapacity - 1].version
                s.log.removeFirst(Self.logCapacity)
            }
        }
        changeWakers?.wakeAll()
    }

    /// The least and greatest of `count` heights, or `nil` if any of them is not finite.
    ///
    /// Sixteen at a time with no branch per value, so `replace` can clear a whole row of the
    /// per-cell test for emptiness. A value times zero is zero only when the value is finite, and
    /// a NaN stays in a sum, so one sum per row says whether every value was.
    static func finiteRange(
        _ values: UnsafePointer<Float>, count: Int
    ) -> (lo: Float, hi: Float)? {
        var lo = Float.infinity
        var hi = -Float.infinity
        var notFinite: Float = 0
        var i = 0
        if count >= 16 {
            var los = simd_float16(repeating: .infinity)
            var his = simd_float16(repeating: -.infinity)
            var sums = simd_float16()
            let raw = UnsafeRawPointer(values)
            while i + 16 <= count {
                let v = raw.loadUnaligned(
                    fromByteOffset: i * MemoryLayout<Float>.stride, as: simd_float16.self)
                los = simd_min(los, v)
                his = simd_max(his, v)
                sums += v * 0
                i += 16
            }
            lo = simd_reduce_min(los)
            hi = simd_reduce_max(his)
            notFinite = simd_reduce_add(sums)
        }
        while i < count {
            let v = values[i]
            lo = min(lo, v)
            hi = max(hi, v)
            notFinite += v * 0
            i += 1
        }
        return notFinite == 0 ? (lo, hi) : nil
    }

    /// Recomputes ``heightRange`` from the current heights, so it is exact again.
    ///
    /// O(cells), so call it between bursts of edits, not per edit. It bumps ``boundsVersion`` only
    /// if the range changed, which makes cached bounds re-measure.
    public func recomputeHeightRange() {
        state.withLock { s in
            var lo = Float.infinity
            var hi = -Float.infinity
            for v in s.heights where v.isFinite {
                lo = min(lo, v)
                hi = max(hi, v)
            }
            if lo != s.minHeight || hi != s.maxHeight { s.boundsVersion &+= 1 }
            s.minHeight = lo
            s.maxHeight = hi
        }
        changeWakers?.wakeAll()
    }

    // MARK: - Ray casting

    /// The first hit of a body-local ray on the full-resolution surface, by walking the grid.
    ///
    /// Walks the quads the ray's XY projection crosses (Amanatides and Woo), skipping a quad whose
    /// corner heights the ray passes clear of, or one with an empty cell at a corner, and tests the
    /// two triangles the renderer draws per quad. Exact at any level of detail, so it can refine a
    /// GPU pick. `direction` need not be
    /// unit length; the distance is in its units. The cost is one step per quad crossed, so a ray
    /// across a 2000-cell field is a few thousand steps.
    ///
    /// - Returns: The hit's distance and the cell it lies in, or `nil`.
    public func raycast(
        origin o: SIMD3<Float>, direction d: SIMD3<Float>, maxDistance: Float = .infinity
    ) -> (distance: Float, cell: SIMD2<Int>)? {
        let cs = cellSize
        // The surface spans the cell centres.
        let lo = SIMD2(origin.x + 0.5 * cs.x, origin.y + 0.5 * cs.y)
        let quadsX = width - 1
        let quadsY = height - 1
        guard quadsX > 0, quadsY > 0 else { return nil }
        let hi = SIMD2(lo.x + Float(quadsX) * cs.x, lo.y + Float(quadsY) * cs.y)
        let range = heightRange

        // Slab test against the surface's box.
        var tEnter: Float = 0
        var tExit = maxDistance
        let boxLo = SIMD3(lo.x, lo.y, range.lowerBound)
        let boxHi = SIMD3(hi.x, hi.y, range.upperBound)
        for axis in 0..<3 {
            if abs(d[axis]) < 1e-12 {
                if o[axis] < boxLo[axis] || o[axis] > boxHi[axis] { return nil }
            } else {
                var t0 = (boxLo[axis] - o[axis]) / d[axis]
                var t1 = (boxHi[axis] - o[axis]) / d[axis]
                if t0 > t1 { swap(&t0, &t1) }
                tEnter = max(tEnter, t0)
                tExit = min(tExit, t1)
                if tEnter > tExit { return nil }
            }
        }

        let tStart = tEnter
        let tEnd = tExit
        return state.withLock { s in
            func h(_ x: Int, _ y: Int) -> Float { s.heights[y * width + x] }
            let start = o + d * tStart
            var qx = min(max(Int(((start.x - lo.x) / cs.x).rounded(.down)), 0), quadsX - 1)
            var qy = min(max(Int(((start.y - lo.y) / cs.y).rounded(.down)), 0), quadsY - 1)
            let stepX = d.x > 0 ? 1 : -1
            let stepY = d.y > 0 ? 1 : -1
            func nextBoundary(_ q: Int, step: Int, base: Float, size: Float) -> Float {
                base + Float(step > 0 ? q + 1 : q) * size
            }
            var tMaxX =
                abs(d.x) < 1e-12
                ? Float.infinity
                : (nextBoundary(qx, step: stepX, base: lo.x, size: cs.x) - o.x) / d.x
            var tMaxY =
                abs(d.y) < 1e-12
                ? Float.infinity
                : (nextBoundary(qy, step: stepY, base: lo.y, size: cs.y) - o.y) / d.y
            let tDeltaX = abs(d.x) < 1e-12 ? Float.infinity : cs.x / abs(d.x)
            let tDeltaY = abs(d.y) < 1e-12 ? Float.infinity : cs.y / abs(d.y)
            var tIn = tStart

            while qx >= 0, qx < quadsX, qy >= 0, qy < quadsY, tIn <= tEnd {
                let tOut = min(min(tMaxX, tMaxY), tEnd)
                let h00 = h(qx, qy)
                let h10 = h(qx + 1, qy)
                let h01 = h(qx, qy + 1)
                let h11 = h(qx + 1, qy + 1)
                let top = max(max(h00, h10), max(h01, h11))
                let bottom = min(min(h00, h10), min(h01, h11))
                let zIn = o.z + d.z * tIn
                let zOut = o.z + d.z * tOut
                let drawn = h00.isFinite && h10.isFinite && h01.isFinite && h11.isFinite
                if drawn && min(zIn, zOut) <= top + 1e-4 && max(zIn, zOut) >= bottom - 1e-4 {
                    let x0 = lo.x + Float(qx) * cs.x
                    let y0 = lo.y + Float(qy) * cs.y
                    let p00 = SIMD3(x0, y0, h00)
                    let p10 = SIMD3(x0 + cs.x, y0, h10)
                    let p01 = SIMD3(x0, y0 + cs.y, h01)
                    let p11 = SIMD3(x0 + cs.x, y0 + cs.y, h11)
                    let ray = Ray(origin: o, direction: d)
                    var best: Float?
                    for t in [
                        ray.intersectsTriangle(v0: p00, v1: p10, v2: p11),
                        ray.intersectsTriangle(v0: p00, v1: p11, v2: p01),
                    ] {
                        if let t, t >= 0, t <= maxDistance, best == nil || t < best! { best = t }
                    }
                    if let best {
                        let hit = o + d * best
                        let cx = min(
                            max(Int(((hit.x - origin.x) / cs.x).rounded(.down)), 0), width - 1)
                        let cy = min(
                            max(Int(((hit.y - origin.y) / cs.y).rounded(.down)), 0), height - 1)
                        return (best, SIMD2(cx, cy))
                    }
                }
                tIn = tOut
                if tMaxX < tMaxY {
                    qx += stepX
                    tMaxX += tDeltaX
                } else {
                    qy += stepY
                    tMaxY += tDeltaY
                }
            }
            return nil
        }
    }

    // MARK: - Body content

    /// `nil` when no cell holds a surface.
    var contentBounds: BoundingBox? {
        let cellCount = width * height
        return state.withLock { $0.emptyCount == cellCount } ? nil : localBounds
    }

    // MARK: - Renderer access

    /// What a renderer that last drew version `seen` must upload.
    enum Changes {
        case none
        case regions([HeightfieldRegion])
        case full
    }

    /// The edits since a version, and what a renderer needs to know to apply them.
    struct PendingChanges {
        var version: UInt64
        var changes: Changes
        var rampVersion: UInt64
        /// The regions of `changes` in which a cell gained or lost its surface.
        var presenceRegions: [HeightfieldRegion]
        /// How many cells hold no surface now.
        var emptyCount: Int
    }

    /// The edits after version `seen`, or `.full` when the log no longer reaches back to it.
    func changes(since seen: UInt64) -> PendingChanges {
        state.withLock { Self.pending(since: seen, in: $0) }
    }

    private static func pending(since seen: UInt64, in s: State) -> PendingChanges {
        var result = PendingChanges(
            version: s.version, changes: .none, rampVersion: s.rampVersion, presenceRegions: [],
            emptyCount: s.emptyCount)
        if seen == s.version { return result }
        // Never drawn, or the edits since `seen` were trimmed from the log.
        guard seen > 0, seen >= s.logFloor else {
            result.changes = .full
            return result
        }
        var regions: [HeightfieldRegion] = []
        for entry in s.log where entry.version > seen {
            regions.append(entry.region)
            if entry.changesPresence { result.presenceRegions.append(entry.region) }
        }
        if !regions.isEmpty { result.changes = .regions(regions) }
        return result
    }

    /// Runs `body` over the edits after `seen` and the CPU mirrors, under one lock, so the data
    /// `body` reads is the data those edits left.
    func withChanges<R>(
        since seen: UInt64,
        _ body: (PendingChanges, UnsafeBufferPointer<Float>, UnsafeBufferPointer<UInt8>) -> R
    ) -> R {
        state.withLockUnchecked { s in
            let pending = Self.pending(since: seen, in: s)
            return s.heights.withUnsafeBufferPointer { h in
                s.attributes.withUnsafeBufferPointer { a in body(pending, h, a) }
            }
        }
    }

    /// Runs `body` over the CPU mirrors under the lock.
    func withMirrors<R>(
        _ body: (UnsafeBufferPointer<Float>, UnsafeBufferPointer<UInt8>) -> R
    ) -> R {
        state.withLockUnchecked { s in
            s.heights.withUnsafeBufferPointer { h in
                s.attributes.withUnsafeBufferPointer { a in body(h, a) }
            }
        }
    }

    /// Whether any cell holds no surface.
    var hasEmptyCells: Bool { state.withLock { $0.emptyCount > 0 } }

    /// The ramp, its colour space and its version, as the renderer uploads them.
    func rampSnapshot() -> (ramp: [SIMD4<Float>], space: AuthoredColorSpace, version: UInt64) {
        state.withLock { ($0.ramp, $0.rampSpace, $0.rampVersion) }
    }
}
