// Heightfield+Skirt.swift
// OCCTSwiftViewport
//
// The CPU side of a heightfield's skirt: the ray test the pivot, the tap refinement and tap-to-measure
// use, so that they hit what the renderer draws (#277).

import simd

extension Heightfield {

    /// The first hit of a body-local ray on the sheet and, when the field has a ``skirt``, on its
    /// walls and base.
    ///
    /// The sheet is ``raycast(origin:direction:maxDistance:)``. A wall is the vertical strip from an
    /// edge's polyline of cell heights down to the base height, and the base is the footprint of the
    /// sheet at the base height; the nearest of them all is the hit. For a wall the cell is the edge
    /// cell beside the hit, and for the base the cell above it, which is what the GPU pick stamps.
    /// Without a skirt this is the sheet's own result, and so it is with `includesSkirt` `false`,
    /// for a caller that is refining a pick that did not land on the skirt (the pick pass stamps
    /// the skirt only in the display modes that draw it, and this test knows no display mode).
    func raycastWithSkirt(
        origin o: SIMD3<Float>, direction d: SIMD3<Float>, maxDistance: Float = .infinity,
        includesSkirt: Bool = true
    ) -> (distance: Float, cell: SIMD2<Int>, part: HeightfieldPart)? {
        let top = raycast(origin: o, direction: d, maxDistance: maxDistance)
        var best: (distance: Float, cell: SIMD2<Int>, part: HeightfieldPart)? = top.map {
            ($0.distance, $0.cell, .top)
        }
        guard includesSkirt, let skirt else { return best }
        if hasEmptyCells {
            raycastSkirtAroundEmptyCells(
                skirt, origin: o, direction: d, maxDistance: maxDistance, nearest: &best)
            return best
        }
        let cs = cellSize
        let quads = SIMD2(width - 1, height - 1)
        let lo = SIMD2(origin.x + 0.5 * cs.x, origin.y + 0.5 * cs.y)
        let hi = SIMD2(lo.x + Float(quads.x) * cs.x, lo.y + Float(quads.y) * cs.y)
        let cells = SIMD2(width, height)

        func consider(_ t: Float, _ cell: SIMD2<Int>, _ part: HeightfieldPart) {
            guard t >= 0, t <= maxDistance, t < (best?.distance ?? .infinity) else { return }
            best = (t, cell, part)
        }
        /// The cell of body-local coordinate `v` along `axis`, clamped to the field.
        func cellIndex(_ v: Float, axis: Int) -> Int {
            min(max(Int(((v - origin[axis]) / cs[axis]).rounded(.down)), 0), cells[axis] - 1)
        }

        withMirrors { heights, _ in
            // Walls: `a` is the axis the wall's plane is across, `b` the axis along the edge.
            for a in 0..<2 {
                let b = 1 - a
                guard abs(d[a]) > 1e-12, quads[b] > 0 else { continue }
                for high in [false, true] {
                    let plane = high ? hi[a] : lo[a]
                    let edge = high ? cells[a] - 1 : 0
                    let t = (plane - o[a]) / d[a]
                    guard t >= 0, t <= maxDistance, t < (best?.distance ?? .infinity) else {
                        continue
                    }
                    let point = o + d * t
                    guard point[b] >= lo[b], point[b] <= hi[b] else { continue }
                    // The edge's polyline of heights, between cell centres, at the hit.
                    let q = min(
                        max(Int(((point[b] - lo[b]) / cs[b]).rounded(.down)), 0), quads[b] - 1)
                    let fraction = (point[b] - (lo[b] + Float(q) * cs[b])) / cs[b]
                    func edgeHeight(_ k: Int) -> Float {
                        a == 0 ? heights[k * width + edge] : heights[edge * width + k]
                    }
                    // The wall's top and bottom are lines between its vertices, a vertex's bottom
                    // being the base height or its top where that is lower, as the GPU draws it.
                    func bottomHeight(_ k: Int) -> Float { min(skirt.baseHeight, edgeHeight(k)) }
                    let topZ = edgeHeight(q) + (edgeHeight(q + 1) - edgeHeight(q)) * fraction
                    let bottomZ =
                        bottomHeight(q) + (bottomHeight(q + 1) - bottomHeight(q)) * fraction
                    // A few units in the last place of the heights involved: the slack scales with
                    // the model, as a fixed one is a fraction of a small wall and nothing on a tall
                    // one.
                    let slack = 16 * Float.ulpOfOne * max(abs(topZ), abs(bottomZ), abs(point.z))
                    guard point.z <= topZ + slack, point.z >= bottomZ - slack else { continue }
                    let along = cellIndex(point[b], axis: b)
                    consider(t, a == 0 ? SIMD2(edge, along) : SIMD2(along, edge), .wall)
                }
            }
        }
        if skirt.drawsBase, abs(d.z) > 1e-12 {
            let t = (skirt.baseHeight - o.z) / d.z
            let point = o + d * t
            if point.x >= lo.x, point.x <= hi.x, point.y >= lo.y, point.y <= hi.y {
                consider(
                    t, SIMD2(cellIndex(point.x, axis: 0), cellIndex(point.y, axis: 1)), .base)
            }
        }
        return best
    }
}
