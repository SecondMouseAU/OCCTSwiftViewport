// NormalSmoothing.swift
// OCCTSwiftViewport
//
// CPU-side crease-aware vertex normal averaging.
// Smooths normals across shared vertices while preserving hard edges.

import simd

/// Crease-aware vertex normal smoothing for tessellated CAD geometry.
///
/// Averages vertex normals across adjacent triangles that share vertex positions,
/// preserving hard creases where face normals differ by more than the crease angle.
/// This eliminates visible faceting on curved surfaces while keeping sharp edges crisp.
public enum NormalSmoothing {

    /// Smooths vertex normals in-place within an interleaved vertex buffer.
    ///
    /// A triangle without area, or with an index past the end of `vertexData`, takes no part, and
    /// a vertex that only such triangles use keeps its normal. Every normal written has unit
    /// length. The result depends only on the arguments: where triangles on both sides of a
    /// crease share one vertex index, that vertex takes the normal of the side holding the
    /// earliest triangle at its position.
    ///
    /// - Parameters:
    ///   - vertexData: Interleaved `[px, py, pz, nx, ny, nz, ...]` with stride 6.
    ///     Normals are modified in-place.
    ///   - indices: Triangle index buffer (3 indices per triangle).
    ///   - creaseAngle: Maximum angle (radians) between face normals before
    ///     treating the edge as a hard crease. Default 0.524 (about 30 degrees).
    public static func smoothNormals(
        vertexData: inout [Float],
        indices: [UInt32],
        creaseAngle: Float = 0.524
    ) {
        let vertexCount = vertexData.count / 6
        let triangleCount = indices.count / 3
        // Vertices and corners are held as `Int32`, which halves the memory the tables touch.
        guard vertexCount > 0, triangleCount > 0, vertexCount <= Int(Int32.max),
            triangleCount <= Int(Int32.max) / 3
        else { return }

        // The input normals are read from a copy, because the average of a crease group is taken
        // over the normals the caller supplied (#81), not over ones this call has already written.
        var positions = [SIMD3<Float>](repeating: .zero, count: vertexCount)
        var normals = positions
        for vertex in 0..<vertexCount {
            let base = vertex * 6
            positions[vertex] = SIMD3(vertexData[base], vertexData[base + 1], vertexData[base + 2])
            normals[vertex] = SIMD3(
                vertexData[base + 3], vertexData[base + 4], vertexData[base + 5])
        }

        let faces = faceNormalsAndAreas(positions: positions, indices: indices)
        let weld = weldedPositions(positions)
        let adjacency = cornersByPosition(weld: weld, indices: indices, faceAreas: faces.areas)
        var groups = CreaseGroups(
            faceNormals: faces.normals, faceAreas: faces.areas, cosCrease: cos(creaseAngle))

        var written = [Bool](repeating: false, count: vertexCount)
        for position in 0..<vertexCount {
            let first = Int(adjacency.starts[position])
            let end = Int(adjacency.starts[position + 1])
            guard end - first > 1 else { continue }
            groups.assign(corners: adjacency.corners[first..<end])
            guard groups.triangleCount > 1 else { continue }
            for group in 0..<groups.count {
                let averaged = groups.normal(of: group, indices: indices, vertexNormals: normals)
                for slot in 0..<(end - first) where groups.groupOfCorner[slot] == group {
                    let vertex = Int(indices[Int(adjacency.corners[first + slot])])
                    guard !written[vertex] else { continue }
                    written[vertex] = true
                    vertexData[vertex * 6 + 3] = averaged.x
                    vertexData[vertex * 6 + 4] = averaged.y
                    vertexData[vertex * 6 + 5] = averaged.z
                }
            }
        }
    }

    // MARK: - Private Helpers

    /// A triangle takes part when the cross product of two of its sides is longer than this.
    private static let minimumCrossLength: Float = 1e-12

    /// Unit face normals and areas; a triangle that takes no part has area 0.
    private static func faceNormalsAndAreas(
        positions: [SIMD3<Float>],
        indices: [UInt32]
    ) -> (normals: [SIMD3<Float>], areas: [Float]) {
        let triangleCount = indices.count / 3
        var normals = [SIMD3<Float>](repeating: .zero, count: triangleCount)
        var areas = [Float](repeating: 0, count: triangleCount)
        for triangle in 0..<triangleCount {
            let i0 = Int(indices[triangle * 3])
            let i1 = Int(indices[triangle * 3 + 1])
            let i2 = Int(indices[triangle * 3 + 2])
            guard i0 < positions.count, i1 < positions.count, i2 < positions.count else { continue }
            let p0 = positions[i0]
            let cross = simd_cross(positions[i1] - p0, positions[i2] - p0)
            let length = simd_length(cross)
            // False for NaN too, so a triangle with a non-finite corner is left out.
            guard length > minimumCrossLength, length.isFinite else { continue }
            normals[triangle] = cross / length
            areas[triangle] = length * 0.5
        }
        return (normals, areas)
    }

    /// For each vertex, the first vertex at the same quantized position (itself if it is the first).
    private static func weldedPositions(_ positions: [SIMD3<Float>]) -> [Int32] {
        let vertexCount = positions.count
        // Open addressing with linear probing, at most half full.
        var capacity = 16
        while capacity < vertexCount * 2 { capacity <<= 1 }
        let mask = capacity - 1
        var table = [Int32](repeating: -1, count: capacity)
        var keys = [SIMD3<Int32>](repeating: .zero, count: vertexCount)
        var weld = [Int32](repeating: 0, count: vertexCount)
        for vertex in 0..<vertexCount {
            let key = quantize(positions[vertex])
            keys[vertex] = key
            var slot = hash(key) & mask
            while true {
                let occupant = table[slot]
                if occupant < 0 {
                    table[slot] = Int32(vertex)
                    weld[vertex] = Int32(vertex)
                    break
                }
                if keys[Int(occupant)] == key {
                    weld[vertex] = occupant
                    break
                }
                slot = (slot + 1) & mask
            }
        }
        return weld
    }

    /// The corners (index into `indices`) of the triangles with area, sorted by welded position.
    ///
    /// The corners of position `p` are `corners[starts[p]..<starts[p + 1]]`, in ascending order.
    private static func cornersByPosition(
        weld: [Int32],
        indices: [UInt32],
        faceAreas: [Float]
    ) -> (starts: [Int32], corners: [Int32]) {
        // A counting sort: count the corners at each position, turn the counts into offsets, then
        // place each corner.
        var starts = [Int32](repeating: 0, count: weld.count + 1)
        var cornerCount = 0
        for triangle in 0..<faceAreas.count where faceAreas[triangle] > 0 {
            for corner in (triangle * 3)..<(triangle * 3 + 3) {
                starts[Int(weld[Int(indices[corner])]) + 1] += 1
            }
            cornerCount += 3
        }
        for position in 0..<weld.count { starts[position + 1] += starts[position] }
        var next = starts
        var corners = [Int32](repeating: 0, count: cornerCount)
        for triangle in 0..<faceAreas.count where faceAreas[triangle] > 0 {
            for corner in (triangle * 3)..<(triangle * 3 + 3) {
                let position = Int(weld[Int(indices[corner])])
                corners[Int(next[position])] = Int32(corner)
                next[position] += 1
            }
        }
        return (starts, corners)
    }

    private static func hash(_ key: SIMD3<Int32>) -> Int {
        var h = UInt64(truncatingIfNeeded: key.x) &* 0x9E37_79B9_7F4A_7C15
        h = (h ^ (h >> 32)) &+ UInt64(truncatingIfNeeded: key.y) &* 0xC2B2_AE3D_27D4_EB4F
        h = (h ^ (h >> 29)) &+ UInt64(truncatingIfNeeded: key.z) &* 0x1656_67B1_9E37_79F9
        return Int(truncatingIfNeeded: (h ^ (h >> 31)) & 0x7FFF_FFFF_FFFF_FFFF)
    }

    /// Quantizes a position to a grid for spatial hashing (tolerance about 1e-5).
    ///
    /// A non-finite coordinate maps to 0 and one beyond the `Int32` range is clamped, so neither
    /// can trap the `Int32(_: Float)` initializer.
    private static func quantize(_ p: SIMD3<Float>) -> SIMD3<Int32> {
        let scale: Float = 1e5
        // Inside the Int32 range and exactly representable as Float. Clamping to
        // Float(Int32.max) would itself trap, since that rounds up to 2^31.
        let limit: Float = 2_000_000_000
        func q(_ v: Float) -> Int32 {
            let s = (v * scale).rounded()
            guard s.isFinite else { return 0 }
            return Int32(min(max(s, -limit), limit))
        }
        return SIMD3<Int32>(q(p.x), q(p.y), q(p.z))
    }
}

/// The crease groups of the corners at one position, in arrays reused from position to position.
///
/// Two corners are in one group when a chain of corners joins them in which each face normal is
/// within the crease angle of the next. Groups are numbered by their lowest corner.
private struct CreaseGroups {
    let faceNormals: [SIMD3<Float>]
    let faceAreas: [Float]
    let cosCrease: Float

    /// The group of each corner passed to `assign(corners:)`, by its place in that slice.
    private(set) var groupOfCorner: [Int] = []
    private(set) var count = 0
    /// How many triangles the corners belong to.
    private(set) var triangleCount = 0
    private var corners: [Int32] = []
    private var pending: [Int] = []

    init(faceNormals: [SIMD3<Float>], faceAreas: [Float], cosCrease: Float) {
        self.faceNormals = faceNormals
        self.faceAreas = faceAreas
        self.cosCrease = cosCrease
    }

    /// Groups `corners`, which must be in ascending order.
    mutating func assign(corners slice: ArraySlice<Int32>) {
        corners.removeAll(keepingCapacity: true)
        corners.append(contentsOf: slice)
        groupOfCorner.removeAll(keepingCapacity: true)
        groupOfCorner.append(contentsOf: repeatElement(-1, count: corners.count))
        count = 0
        triangleCount = 0
        var previousTriangle: Int32 = -1
        for corner in corners where corner / 3 != previousTriangle {
            previousTriangle = corner / 3
            triangleCount += 1
        }
        guard triangleCount > 1 else { return }

        for seed in 0..<corners.count where groupOfCorner[seed] < 0 {
            groupOfCorner[seed] = count
            pending.append(seed)
            while let current = pending.popLast() {
                let triangle = Int(corners[current]) / 3
                let normal = faceNormals[triangle]
                for other in (seed + 1)..<corners.count where groupOfCorner[other] < 0 {
                    let otherTriangle = Int(corners[other]) / 3
                    if otherTriangle == triangle
                        || simd_dot(normal, faceNormals[otherTriangle]) >= cosCrease
                    {
                        groupOfCorner[other] = count
                        pending.append(other)
                    }
                }
            }
            count += 1
        }
    }

    /// The area-weighted average of the input normals of a group's corners, or the face normal of
    /// its lowest corner when they cancel or overflow.
    func normal(of group: Int, indices: [UInt32], vertexNormals: [SIMD3<Float>]) -> SIMD3<Float> {
        var sum = SIMD3<Float>.zero
        var fallback = SIMD3<Float>.zero
        var hasFallback = false
        for slot in 0..<corners.count where groupOfCorner[slot] == group {
            let corner = Int(corners[slot])
            if !hasFallback {
                fallback = faceNormals[corner / 3]
                hasFallback = true
            }
            sum += faceAreas[corner / 3] * vertexNormals[Int(indices[corner])]
        }
        let length = simd_length(sum)
        return length > 1e-12 && length.isFinite ? simd_normalize(sum) : fallback
    }
}
