// RegionPickHit.swift
// OCCTSwiftViewport
//
// One primitive of a nearest-first region pick (issue #275): the pick result, the pixel of the
// rectangle it is nearest to a chosen point at, and how far that is. Also the one place the
// ordering is decided, shared by the live renderer's readback and OffscreenPickMap.

import CoreGraphics
import Foundation

/// A primitive found under a rectangle by a nearest-first region pick, with the pixel where it was
/// nearest to the point the pick was ordered around.
///
/// `ViewportController.performRegionPick(pixelRect:around:completion:)`,
/// `ViewportRenderer.performRegionPick(rect:around:completion:)` and
/// `OffscreenPickMap.pickRegion(_:around:)` return these, nearest first. `pixel` and
/// `distanceSquared` let the caller re-sort (by kind first, say) or mark where the primitive was
/// found.
///
/// The rules, all measured in pixels of the pick texture (drawable pixels live, render pixels
/// offscreen, origin top left):
///
/// - **Metric.** Euclidean, from the centre of the `around` pixel to the centre of the primitive's
///   nearest pixel. Both are whole pixels, so `distanceSquared` is exact and the order has no
///   floating-point ties.
/// - **Nearest visible pixel.** Only pixels of the rectangle where the primitive is the one the
///   pick pass left in the pick texture count. A primitive hidden at every pixel of the rectangle
///   is not returned, and one hidden at the pixel nearest `around` reports the nearest pixel where
///   it shows.
/// - **Ties.** Equal distances order the nearer-the-top pixel first, then the nearer-the-left.
///   Two primitives never share a pixel, so the order is total. The same rule picks `pixel` when
///   one primitive is equally near at several pixels.
/// - **Any point.** `around` may lie outside the rectangle and the texture and is never clamped to
///   them. It is accepted whatever its value: a coordinate beyond ±2^30 is treated as exactly
///   ±2^30, which orders the same as the real point for any drawable Metal can make.
/// - **Same set as the plain region pick.** Each primitive appears once, and exactly the
///   primitives `performRegionPick(pixelRect:completion:)` returns for the same rectangle; only
///   the order differs.
///
/// ```swift
/// // The faces under a fingertip, nearest the tap first.
/// let tap = SIMD2(412, 733)  // drawable pixels
/// let square = CGRect(x: tap.x - 66, y: tap.y - 66, width: 2 * 66 + 1, height: 2 * 66 + 1)
/// controller.performRegionPick(pixelRect: square, around: tap) { hits in
///     let faces = hits.filter { $0.result.kind == .face }
///     print(faces.map { "\($0.result.bodyID)#\($0.result.triangleIndex) at \($0.distance) px" })
/// }
/// ```
public struct RegionPickHit: Sendable, Equatable {

    /// The primitive: the same `PickResult` the plain region pick returns for it.
    public let result: PickResult

    /// The pixel of the rectangle where `result` is visible and nearest to the point the pick was
    /// ordered around, in the pick texture's pixels (not relative to the rectangle).
    public let pixel: SIMD2<Int>

    /// The squared distance in pixels from the `around` pixel to `pixel`.
    ///
    /// An integer, so exact: the order is decided on it, never on a rounded square root.
    public let distanceSquared: Int

    /// The Euclidean distance, in pixels, from the `around` pixel to `pixel`.
    public var distance: Float { Float(distanceSquared).squareRoot() }

    public init(result: PickResult, pixel: SIMD2<Int>, distanceSquared: Int) {
        self.result = result
        self.pixel = pixel
        self.distanceSquared = distanceSquared
    }
}

// MARK: - Decoding

extension RegionPickHit {

    /// The nearest pixel found so far for one distinct texel value.
    private struct Nearest {
        let value: UInt64
        var distanceSquared: Int
        /// Row-major index within the region: the tie-break, unique per pixel.
        var index: Int
    }

    /// Decodes a region of RG32Uint pick texels into one hit per distinct primitive, nearest to
    /// `around` first.
    ///
    /// A pure function over the readback, like `ViewportRenderer.decodeRegionPickResults`, and the
    /// one both the live and the headless region pick call, so they cannot order differently. One
    /// pass over `pickValues` finds each primitive's nearest pixel; only the distinct primitives
    /// are then sorted and decoded.
    ///
    /// - Parameters:
    ///   - pickValues: The region's texels, flat and row-major, `width` per row.
    ///   - width: The region's width in pixels.
    ///   - origin: The region's top-left pixel in the pick texture, which a clamped rectangle
    ///     moves off the rectangle's own origin. `around` and the reported pixels are in the
    ///     texture's coordinates, so the clamp never shifts them.
    ///   - around: The pixel to measure from. It may lie outside the region and the texture.
    ///   - indexMap: Body ID by draw-order index, as for `PickResult.init(pickValue:...)`.
    ///   - layerMap: Pick layer by body ID.
    ///   - heightfields: The heightfield handle of each heightfield body, by body ID.
    /// - Returns: One hit per distinct primitive, nearest first.
    nonisolated static func nearestFirst(
        _ pickValues: [UInt64],
        width: Int,
        origin: SIMD2<Int>,
        around: SIMD2<Int>,
        indexMap: [Int: String],
        layerMap: [String: PickLayer],
        heightfields: [String: Heightfield] = [:]
    ) -> [RegionPickHit] {
        guard width > 0, !pickValues.isEmpty else { return [] }
        // A point absurdly far off would overflow the squared distance; this moves nothing a
        // real drawable can show, since no pixel is within 2^30 of it.
        let limit = 1 << 30
        let around = SIMD2(min(max(around.x, -limit), limit), min(max(around.y, -limit), limit))

        var slotOfValue: [UInt64: Int] = [:]
        var nearest: [Nearest] = []
        // A run of one primitive is the common case (a face covers many pixels in a row), so the
        // previous texel's slot is reused without hashing.
        var previousValue = PickEncoding.noHit
        var previousSlot = -1

        pickValues.withUnsafeBufferPointer { texels in
            var index = 0
            let height = texels.count / width
            for row in 0..<height {
                let dy = origin.y + row - around.y
                let dySquared = dy * dy
                for column in 0..<width {
                    defer { index += 1 }
                    let value = texels[index]
                    guard PickEncoding.isHit(value) else { continue }
                    let dx = origin.x + column - around.x
                    let distanceSquared = dx * dx + dySquared
                    let slot: Int
                    if value == previousValue {
                        slot = previousSlot
                    } else if let known = slotOfValue[value] {
                        slot = known
                    } else {
                        slot = nearest.count
                        slotOfValue[value] = slot
                        nearest.append(
                            Nearest(value: value, distanceSquared: .max, index: index))
                    }
                    previousValue = value
                    previousSlot = slot
                    // Strictly nearer only: the scan is row-major, so among equally near pixels
                    // of one primitive the first (top, then left) stays.
                    if distanceSquared < nearest[slot].distanceSquared {
                        nearest[slot].distanceSquared = distanceSquared
                        nearest[slot].index = index
                    }
                }
            }
        }

        nearest.sort {
            $0.distanceSquared != $1.distanceSquared
                ? $0.distanceSquared < $1.distanceSquared : $0.index < $1.index
        }

        var hits: [RegionPickHit] = []
        hits.reserveCapacity(nearest.count)
        for entry in nearest {
            guard
                let result = PickResult(
                    pickValue: entry.value, indexMap: indexMap, layerMap: layerMap,
                    heightfields: heightfields)
            else { continue }
            hits.append(
                RegionPickHit(
                    result: result,
                    pixel: SIMD2(origin.x + entry.index % width, origin.y + entry.index / width),
                    distanceSquared: entry.distanceSquared))
        }
        return hits
    }

    /// `hits` with the results `filter` rejects removed, a widget-layer result bypassing it, as
    /// `ViewportController.applySelectionFilter(_:filter:)` routes every region pick.
    nonisolated static func filtered(
        _ hits: [RegionPickHit], by filter: PickResultFilter?
    ) -> [RegionPickHit] {
        guard filter != nil else { return hits }
        return hits.filter {
            ViewportController.applySelectionFilter($0.result, filter: filter) != nil
        }
    }
}
