// Heightfield+EmptyCells.swift
// OCCTSwiftViewport
//
// The CPU side of a heightfield's empty cells (#298): the ray test of the walls round them and of the
// base under the drawn surface, so that the pivot, the tap refinement and tap-to-measure hit what the
// renderer draws. The sheet's own test is `Heightfield.raycast`.

import simd

extension Heightfield {

    /// The skirt half of `raycastWithSkirt` for a field with empty cells: lowers `nearest` to the
    /// first wall or base the ray meets.
    ///
    /// A wall stands on every one-cell edge of the drawn surface, its field edge included, and the
    /// base lies under its drawn quads only. The walls are found by the grid lines the ray crosses,
    /// so a ray costs on the order of `width + height` steps.
    func raycastSkirtAroundEmptyCells(
        _ skirt: HeightfieldSkirt, origin o: SIMD3<Float>, direction d: SIMD3<Float>,
        maxDistance: Float,
        nearest best: inout (distance: Float, cell: SIMD2<Int>, part: HeightfieldPart)?
    ) {
        let cs = cellSize
        let cells = SIMD2(width, height)
        let quads = SIMD2(width - 1, height - 1)
        guard quads.x > 0, quads.y > 0 else { return }
        let lo = SIMD2(origin.x + 0.5 * cs.x, origin.y + 0.5 * cs.y)
        let hi = SIMD2(lo.x + Float(quads.x) * cs.x, lo.y + Float(quads.y) * cs.y)

        /// The cell of body-local coordinate `v` along `axis`, clamped to the field.
        func cellIndex(_ v: Float, axis: Int) -> Int {
            min(max(Int(((v - origin[axis]) / cs[axis]).rounded(.down)), 0), cells[axis] - 1)
        }
        /// The quad of body-local coordinate `v` along `axis`, clamped to the surface.
        func quadIndex(_ v: Float, axis: Int) -> Int {
            min(max(Int(((v - lo[axis]) / cs[axis]).rounded(.down)), 0), quads[axis] - 1)
        }

        withMirrors { heights, _ in
            func drawn(_ x: Int, _ y: Int) -> Bool {
                guard x >= 0, y >= 0, x < quads.x, y < quads.y else { return false }
                let k = y * width + x
                return heights[k].isFinite && heights[k + 1].isFinite && heights[k + width].isFinite
                    && heights[k + width + 1].isFinite
            }
            // `a` is the axis the wall's plane is across, `b` the axis along the edge.
            for a in 0..<2 {
                let b = 1 - a
                guard abs(d[a]) > 1e-12 else { continue }
                // The grid lines in the order the ray crosses them.
                for step in 0..<cells[a] {
                    let line = d[a] > 0 ? step : cells[a] - 1 - step
                    let t = (lo[a] + Float(line) * cs[a] - o[a]) / d[a]
                    if t < 0 { continue }
                    if t > maxDistance || t >= (best?.distance ?? .infinity) { break }
                    let point = o + d * t
                    guard point[b] >= lo[b], point[b] <= hi[b] else { continue }
                    let q = quadIndex(point[b], axis: b)
                    let before = a == 0 ? drawn(line - 1, q) : drawn(q, line - 1)
                    let after = a == 0 ? drawn(line, q) : drawn(q, line)
                    guard before != after else { continue }
                    func edgeHeight(_ k: Int) -> Float {
                        a == 0 ? heights[k * width + line] : heights[line * width + k]
                    }
                    func bottomHeight(_ k: Int) -> Float { min(skirt.baseHeight, edgeHeight(k)) }
                    let fraction = (point[b] - (lo[b] + Float(q) * cs[b])) / cs[b]
                    let topZ = edgeHeight(q) + (edgeHeight(q + 1) - edgeHeight(q)) * fraction
                    let bottomZ =
                        bottomHeight(q) + (bottomHeight(q + 1) - bottomHeight(q)) * fraction
                    let slack = 16 * Float.ulpOfOne * max(abs(topZ), abs(bottomZ), abs(point.z))
                    guard point.z <= topZ + slack, point.z >= bottomZ - slack else { continue }
                    let along = cellIndex(point[b], axis: b)
                    best = (t, a == 0 ? SIMD2(line, along) : SIMD2(along, line), .wall)
                }
            }
            guard skirt.drawsBase, abs(d.z) > 1e-12 else { return }
            let t = (skirt.baseHeight - o.z) / d.z
            guard t >= 0, t <= maxDistance, t < (best?.distance ?? .infinity) else { return }
            let point = o + d * t
            guard point.x >= lo.x, point.x <= hi.x, point.y >= lo.y, point.y <= hi.y,
                drawn(quadIndex(point.x, axis: 0), quadIndex(point.y, axis: 1))
            else { return }
            best = (
                t, SIMD2(cellIndex(point.x, axis: 0), cellIndex(point.y, axis: 1)), .base
            )
        }
    }
}
