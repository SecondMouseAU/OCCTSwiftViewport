// NormalSmoothingRewriteTests.swift
// OCCTSwiftViewport Tests
//
// The flat-array `NormalSmoothing` (#339): same results as the version it replaced, no zero
// normals from zero-area triangles, and one result per input.

import Testing
import simd

@testable import OCCTSwiftViewport

@Suite("Normal smoothing with flat arrays (#339)")
struct NormalSmoothingRewriteTests {

    private struct Mesh {
        var vertexData: [Float] = []
        var indices: [UInt32] = []

        var vertexCount: Int { vertexData.count / 6 }

        @discardableResult
        mutating func add(_ position: SIMD3<Float>, _ normal: SIMD3<Float>) -> UInt32 {
            vertexData += [position.x, position.y, position.z, normal.x, normal.y, normal.z]
            return UInt32(vertexCount - 1)
        }
    }

    private func normal(_ data: [Float], _ vertex: Int) -> SIMD3<Float> {
        SIMD3(data[vertex * 6 + 3], data[vertex * 6 + 4], data[vertex * 6 + 5])
    }

    private func zeroNormalCount(_ data: [Float]) -> Int {
        (0..<data.count / 6).count { normal(data, $0) == .zero }
    }

    private func smoothed(_ mesh: Mesh, creaseAngle: Float = 0.524) -> [Float] {
        var data = mesh.vertexData
        NormalSmoothing.smoothNormals(
            vertexData: &data, indices: mesh.indices, creaseAngle: creaseAngle)
        return data
    }

    private func reference(_ mesh: Mesh, creaseAngle: Float = 0.524) -> [Float] {
        var data = mesh.vertexData
        ReferenceNormalSmoothing.smoothNormals(
            vertexData: &data, indices: mesh.indices, creaseAngle: creaseAngle)
        return data
    }

    private func torusPoint(_ u: Float, _ v: Float) -> (p: SIMD3<Float>, n: SIMD3<Float>) {
        let n = SIMD3<Float>(cos(v) * cos(u), cos(v) * sin(u), sin(v))
        return (SIMD3<Float>(3 * cos(u), 3 * sin(u), 0) + n, n)
    }

    /// A torus with analytic normals and a duplicated row and column of vertices at its seams.
    private func seamedTorus(major: Int, minor: Int) -> Mesh {
        var mesh = Mesh()
        for i in 0...major {
            for j in 0...minor {
                let point = torusPoint(
                    Float(i % major) / Float(major) * 2 * .pi,
                    Float(j % minor) / Float(minor) * 2 * .pi)
                mesh.add(point.p, point.n)
            }
        }
        for i in 0..<UInt32(major) {
            for j in 0..<UInt32(minor) {
                let a = i * UInt32(minor + 1) + j
                let b = a + UInt32(minor + 1)
                mesh.indices += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        return mesh
    }

    /// A torus whose triangles share no vertex and carry their own face normals, as an STL does.
    private func facetedTorus(major: Int, minor: Int) -> Mesh {
        var mesh = Mesh()
        func corner(_ i: Int, _ j: Int) -> SIMD3<Float> {
            torusPoint(
                Float(i % major) / Float(major) * 2 * .pi,
                Float(j % minor) / Float(minor) * 2 * .pi
            ).p
        }
        for i in 0..<major {
            for j in 0..<minor {
                let quad = [corner(i, j), corner(i + 1, j), corner(i, j + 1), corner(i + 1, j + 1)]
                for triangle in [[0, 1, 2], [2, 1, 3]] {
                    let p = triangle.map { quad[$0] }
                    let face = simd_normalize(simd_cross(p[1] - p[0], p[2] - p[0]))
                    for position in p { mesh.indices.append(mesh.add(position, face)) }
                }
            }
        }
        return mesh
    }

    /// The UV sphere of the measurements in #339: both poles are rings of welded vertices, with a
    /// zero-area triangle in every quad that touches one.
    private func sphereWithPoleRings(rows: Int, columns: Int) -> Mesh {
        var mesh = Mesh()
        for row in 0...rows {
            // The last row is put on the axis exactly; `sin(Float.pi)` is not 0.
            let ringRadius = row == rows ? 0 : sin(Float(row) / Float(rows) * .pi)
            let z = cos(Float(row) / Float(rows) * .pi)
            for column in 0...columns {
                let phi = Float(column) / Float(columns) * 2 * .pi
                let n = SIMD3<Float>(ringRadius * cos(phi), ringRadius * sin(phi), z)
                mesh.add(n * 10, simd_normalize(n))
            }
        }
        for row in 0..<UInt32(rows) {
            for column in 0..<UInt32(columns) {
                let a = row * UInt32(columns + 1) + column
                let d = a + UInt32(columns + 1)
                mesh.indices += [a, d, a + 1, a + 1, d, d + 1]
            }
        }
        return mesh
    }

    /// A cube of 8 vertices, each shared by three faces that meet at 90 degrees.
    private func sharedCornerCube() -> Mesh {
        var mesh = Mesh()
        for corner in 0..<8 {
            let p = SIMD3<Float>(Float(corner & 1), Float(corner >> 1 & 1), Float(corner >> 2 & 1))
            mesh.add(p, simd_normalize(p - 0.5))
        }
        mesh.indices = [
            0, 2, 1, 1, 2, 3, 4, 5, 6, 5, 7, 6, 0, 1, 4, 1, 5, 4,
            2, 6, 3, 3, 6, 7, 0, 4, 2, 2, 4, 6, 1, 3, 5, 3, 7, 5,
        ]
        return mesh
    }

    // MARK: - Same results as the version it replaced

    @Test(
        "Matches the previous algorithm on meshes without zero-area triangles",
        arguments: [Float(0), 0.524, 1.0, 2.094, .pi])
    func matchesReference(creaseAngle: Float) {
        let meshes = [
            seamedTorus(major: 48, minor: 24),
            facetedTorus(major: 40, minor: 20),
            // 45 degrees between rows and 60 between columns: creases at the default angle.
            facetedTorus(major: 6, minor: 8),
        ]
        for mesh in meshes {
            let expected = reference(mesh, creaseAngle: creaseAngle)
            let actual = smoothed(mesh, creaseAngle: creaseAngle)
            var largest: Float = 0
            for index in 0..<expected.count {
                largest = max(largest, abs(expected[index] - actual[index]))
            }
            #expect(largest <= 1e-6, "largest difference \(largest)")
        }
    }

    @Test("Smoothing changes a faceted mesh, so the comparison is not of two no-ops")
    func facetedMeshIsSmoothed() {
        let mesh = facetedTorus(major: 40, minor: 20)
        #expect(smoothed(mesh) != mesh.vertexData)
    }

    // MARK: - No zero normals

    @Test("The library's own sphere keeps every normal")
    func sphereHasNoZeroNormals() {
        let body = ViewportBody.sphere(id: "sphere")
        var data = body.vertexData
        #expect(zeroNormalCount(data) == 0)
        NormalSmoothing.smoothNormals(vertexData: &data, indices: body.indices)
        #expect(zeroNormalCount(data) == 0)
    }

    @Test("Rings of zero-area triangles at the poles write no zero normal")
    func poleRingsHaveNoZeroNormals() {
        let mesh = sphereWithPoleRings(rows: 24, columns: 48)
        let data = smoothed(mesh)
        #expect(zeroNormalCount(data) == 0)
        for vertex in 0..<mesh.vertexCount {
            #expect(abs(simd_length(normal(data, vertex)) - 1) < 1e-4)
        }
    }

    @Test("A zero-area triangle on a shared vertex does not replace its normal")
    func zeroAreaTriangleDoesNotWin() {
        // Two coplanar triangles share vertices 1 and 2. The third triangle has no area and comes
        // first, so the previous algorithm could give its zero face normal to vertex 1.
        var mesh = Mesh()
        let tilted = simd_normalize(SIMD3<Float>(0.2, 0.1, 1))
        for p in [SIMD3<Float>(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(1, 1, 0)] {
            mesh.add(p, tilted)
        }
        mesh.indices = [1, 1, 2, 0, 1, 2, 1, 3, 2]
        let data = smoothed(mesh)
        for vertex in 0..<4 {
            #expect(simd_length(normal(data, vertex) - tilted) < 1e-5)
        }
    }

    @Test("A vertex used only by zero-area triangles keeps its normal")
    func vertexOfZeroAreaTrianglesIsLeftAlone() {
        var mesh = Mesh()
        let given = SIMD3<Float>(0, 0.6, 0.8)
        for p in [SIMD3<Float>(0, 0, 0), SIMD3(1, 0, 0), SIMD3(2, 0, 0), SIMD3(0, 0, 0)] {
            mesh.add(p, given)
        }
        // Collinear, and one that repeats a vertex.
        mesh.indices = [0, 1, 2, 3, 3, 1]
        #expect(smoothed(mesh) == mesh.vertexData)
    }

    @Test("Input normals that cancel fall back to a unit face normal")
    func cancellingNormalsFallBackToFaceNormal() {
        // Two coplanar triangles of equal area, unshared vertices, opposite input normals.
        var mesh = Mesh()
        let up = SIMD3<Float>(0, 0, 1)
        for p in [SIMD3<Float>(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)] { mesh.add(p, up) }
        for p in [SIMD3<Float>(0, 0, 0), SIMD3(0, 1, 0), SIMD3(-1, 0, 0)] { mesh.add(p, -up) }
        mesh.indices = [0, 1, 2, 3, 4, 5]
        let data = smoothed(mesh)
        for vertex in [0, 2, 3, 4] {
            #expect(normal(data, vertex) == up)
        }
    }

    @Test("A weighted sum too long to measure falls back to the face normal")
    func overflowingSumFallsBackToFaceNormal() {
        // A fan of four triangles in the z = 0 plane, each of area 8e18. The centre's sum is
        // 3.2e19 long, and the square of that is past the largest `Float`. Each rim vertex has
        // two corners, and its sum of 1.6e19 can still be measured.
        var mesh = Mesh()
        let side: Float = 4e9
        let tilted = simd_normalize(SIMD3<Float>(0.3, 0.4, 0.866))
        let rim = [
            SIMD3<Float>(side, 0, 0), SIMD3(0, side, 0), SIMD3(-side, 0, 0), SIMD3(0, -side, 0),
        ]
        mesh.add(.zero, tilted)
        for p in rim { mesh.add(p, tilted) }
        mesh.indices = [0, 1, 2, 0, 2, 3, 0, 3, 4, 0, 4, 1]
        let data = smoothed(mesh)
        #expect(normal(data, 0) == SIMD3(0, 0, 1))
        for vertex in 1...4 {
            #expect(simd_length(normal(data, vertex) - tilted) < 1e-5)
        }
    }

    @Test("An index past the end of the vertices is skipped, not a trap")
    func outOfRangeIndexIsSkipped() {
        var mesh = Mesh()
        let up = SIMD3<Float>(0, 0, 1)
        for p in [SIMD3<Float>(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(1, 1, 0)] {
            mesh.add(p, up)
        }
        mesh.indices = [0, 1, 2, 1, 3, 2, 0, 1, 99]
        #expect(smoothed(mesh) == mesh.vertexData)
    }

    // MARK: - One result per input

    @Test("Repeated calls give identical output")
    func repeatedCallsAreIdentical() {
        let body = ViewportBody.sphere(id: "sphere")
        let meshes = [
            Mesh(vertexData: body.vertexData, indices: body.indices),
            sphereWithPoleRings(rows: 10, columns: 10),
            sharedCornerCube(),
            creaseWithSharedVertex(sharedSideFirst: true),
        ]
        for mesh in meshes {
            let first = smoothed(mesh)
            for _ in 0..<20 {
                #expect(smoothed(mesh) == first)
            }
        }
    }

    /// Two faces at 90 degrees that share vertex 0.
    ///
    /// At the origin, vertex 0 is used by a triangle of each face and vertex 6 by the second face
    /// only, with a different normal.
    private func creaseWithSharedVertex(sharedSideFirst: Bool) -> Mesh {
        var mesh = Mesh()
        mesh.add(SIMD3(0, 0, 0), SIMD3(0, 1, 0))  // 0
        mesh.add(SIMD3(1, 0, 0), SIMD3(0, 0, 1))  // 1, face A (z = 0)
        mesh.add(SIMD3(0, 1, 0), SIMD3(0, 0, 1))  // 2, face A
        mesh.add(SIMD3(0, 1, 0), SIMD3(1, 0, 0))  // 3, face B (x = 0)
        mesh.add(SIMD3(0, 0, 1), SIMD3(1, 0, 0))  // 4, face B
        mesh.add(SIMD3(0, -1, 0), SIMD3(1, 0, 0))  // 5, face B
        mesh.add(SIMD3(0, 0, 0), SIMD3(1, 0, 0))  // 6
        let faceA: [UInt32] = [0, 1, 2]
        let faceB: [UInt32] = [0, 3, 4, 6, 4, 5]
        mesh.indices = sharedSideFirst ? faceA + faceB : faceB + faceA
        return mesh
    }

    @Test("A vertex shared across a crease takes the side with the earliest triangle")
    func sharedVertexTakesEarliestSide() {
        // Face A's group at the origin holds vertex 0 alone, so its average is vertex 0's normal.
        let aFirst = smoothed(creaseWithSharedVertex(sharedSideFirst: true))
        #expect(simd_length(normal(aFirst, 0) - SIMD3(0, 1, 0)) < 1e-6)
        // Face B's group holds vertices 0 and 6 with equal areas.
        let blended = simd_normalize(SIMD3<Float>(1, 1, 0))
        #expect(simd_length(normal(aFirst, 6) - blended) < 1e-6)

        let bFirst = smoothed(creaseWithSharedVertex(sharedSideFirst: false))
        #expect(simd_length(normal(bFirst, 0) - blended) < 1e-6)
        #expect(simd_length(normal(bFirst, 6) - blended) < 1e-6)
    }
}
