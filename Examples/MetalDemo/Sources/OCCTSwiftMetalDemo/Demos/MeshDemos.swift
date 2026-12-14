// MeshDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Mesh.md: tessellating shapes, building meshes from triangles, mesh
// booleans, sewing a mesh back into a shape and coherent triangulations.

import Foundation
import OCCTSwift
import simd

@MainActor
enum MeshDemos {
    static let all: [Demo] = [
        Demo(.mesh, "parameters", "Meshing Parameters", parameters),
        Demo(.mesh, "fromTriangles", "Meshes from Triangles", fromTriangles),
        Demo(.mesh, "booleans", "Mesh Booleans", booleans),
        Demo(.mesh, "coherent", "Coherent Triangulation", coherent),
    ]

    private static func wireframe(
        _ s: DemoScene, _ mesh: Mesh, _ color: SIMD4<Float>, at offset: SIMD3<Double>
    ) throws {
        let vertices = mesh.vertices.map { SIMD3<Double>($0) + offset }
        let indices = mesh.indices
        let lines = stride(from: 0, to: indices.count, by: 3).map { i in
            [i, i + 1, i + 2, i].map { vertices[Int(indices[$0])] }
        }
        try s.lines(lines, color, "triangle edges")
    }

    /// One sphere at three deflections, and the faces each triangle came from.
    private static func parameters(_ s: DemoScene) throws {
        var counts: [Int] = []
        for (i, deflection) in [0.4, 0.1, 0.02].enumerated() {
            let ball = try s.require(Shape.sphere(radius: 2), "ball")
            var settings = MeshParameters.default
            settings.deflection = deflection
            settings.angle = 1.0
            settings.allowQualityDecrease = true
            let mesh = try s.require(ball.mesh(parameters: settings), "mesh")
            counts.append(mesh.triangleCount)
            try wireframe(s, mesh, Paint.series(i), at: SIMD3(Double(i) * 5, 0, 0))
        }
        let block = try s.require(Shape.box(width: 3, height: 3, depth: 3), "block")
        let mesh = try s.require(block.mesh(linearDeflection: 0.1), "block mesh")
        var faces: Set<Int32> = []
        for triangle in mesh.trianglesWithFaces() {
            faces.insert(triangle.faceIndex)
            let corners = [triangle.v1, triangle.v2, triangle.v3].map {
                SIMD3<Double>(mesh.vertices[Int($0)]) + SIMD3(0, 6, 0)
            }
            try s.line(corners + [corners[0]], Paint.series(Int(triangle.faceIndex)), "triangle")
        }
        s.expect(counts == counts.sorted() && faces.count == 6, "finer meshes and 6 faces")
        s.note(
            "triangles at three deflections: \(counts.map(String.init).joined(separator: ", ")); "
                + "block triangles come from \(faces.count) faces")
    }

    private static func octahedron(_ s: DemoScene) throws -> Mesh {
        let points: [SIMD3<Float>] = [
            SIMD3(2, 0, 0), SIMD3(-2, 0, 0), SIMD3(0, 2, 0), SIMD3(0, -2, 0), SIMD3(0, 0, 2),
            SIMD3(0, 0, -2),
        ]
        let indices: [UInt32] = [
            0, 2, 4, 2, 1, 4, 1, 3, 4, 3, 0, 4, 2, 0, 5, 1, 2, 5, 3, 1, 5, 0, 3, 5,
        ]
        return try s.require(Mesh(vertices: points, indices: indices), "octahedron")
    }

    private static func fromTriangles(_ s: DemoScene) throws {
        let mesh = try octahedron(s)
        try s.add(mesh, Paint.blue, "mesh from triangles")
        try wireframe(s, mesh, Paint.white, at: .zero)
        let solid = try s.require(mesh.toShape(weldTolerance: 1e-5), "shape from the mesh")
        try s.add(solid, Paint.green, at: SIMD3(6, 0, 0), "sewn shape")
        let buffers = mesh.metalBufferData()
        let normals = mesh.normals
        for (i, vertex) in mesh.vertices.enumerated() where i < normals.count {
            let p = SIMD3<Double>(vertex) + SIMD3(0, 6, 0)
            try s.arrow(p, p + SIMD3<Double>(normals[i]), Paint.yellow)
        }
        try wireframe(s, mesh, Paint.grey, at: SIMD3(0, 6, 0))
        let box = mesh.boundingBox
        s.expect(solid.faces().count == mesh.triangleCount, "a face per triangle")
        s.note(
            "\(mesh.vertexCount) vertices, \(mesh.triangleCount) triangles, sewn into "
                + "\(solid.faces().count) faces; buffers of \(buffers.positions.count), "
                + "\(buffers.normals.count), \(buffers.indices.count) bytes; \(mesh.vertexData.count) "
                + "vertex and \(mesh.normalData.count) normal floats; size \(mesh.size), centre "
                + "\(mesh.center), top \(box.max.z)")
    }

    /// The mesh booleans work on the sewn surfaces (first row): they split faces but remove no
    /// volume. The volume results (second row) go through solids, as their documentation says.
    private static func booleans(_ s: DemoScene) throws {
        let ball = try s.require(
            Shape.sphere(radius: 1.6)?.mesh(linearDeflection: 0.05), "ball mesh")
        let block = try s.require(
            Shape.box(width: 2.4, height: 2.4, depth: 2.4)?.mesh(linearDeflection: 0.1),
            "block mesh")
        let joined = try s.require(ball.union(with: block), "surface union")
        let cut = try s.require(ball.subtracting(block), "surface difference")
        let met = try s.require(ball.intersection(with: block), "surface intersection")
        try wireframe(s, joined, Paint.blue, at: .zero)
        try wireframe(s, cut, Paint.orange, at: SIMD3(5, 0, 0))

        let first = try s.require(
            ball.toShape().flatMap { Shape.solid(from: $0) }, "ball solid")
        let second = try s.require(
            block.toShape().flatMap { Shape.solid(from: $0) }, "block solid")
        let volumes: [(String, Shape?)] = [
            ("union", first.union(second)),
            ("difference", first.subtracting(second)),
            ("intersection", first.intersection(second)),
        ]
        var amounts: [String] = []
        for (i, entry) in volumes.enumerated() {
            let shape = try s.require(entry.1, "volume \(entry.0)")
            try s.add(shape, Paint.series(i), at: SIMD3(Double(i) * 5, 6, 0), "volume \(entry.0)")
            amounts.append("\(entry.0) \(s.num(shape.volume, "volume of the \(entry.0)"))")
        }
        s.expect(met.triangleCount == 0, "an empty surface intersection")
        s.note(
            "surface triangles: union \(joined.triangleCount), difference \(cut.triangleCount), "
                + "intersection \(met.triangleCount); volumes of the solids: "
                + amounts.joined(separator: ", "))
    }

    private static func coherent(_ s: DemoScene) throws {
        let triangulation = CoherentTriangulation.create()
        let apex = triangulation.setNode(x: 0, y: 0, z: 2)
        let ring = (0..<8).map { i in
            let t = Double(i) / 8 * 2 * .pi
            return triangulation.setNode(x: 2 * cos(t), y: 2 * sin(t), z: 0)
        }
        var added = 0
        for i in 0..<8 where triangulation.addTriangle(apex, ring[i], ring[(i + 1) % 8]) {
            added += 1
        }
        s.expect(triangulation.removeTriangle(at: 0), "a removed triangle")
        let links = triangulation.computeLinks()
        triangulation.setDeflection(0.1)
        let cleaned = triangulation.removeDegenerated(tolerance: 1e-6)
        let result = try s.require(triangulation.getResult(), "result")
        var nodes: [SIMD3<Double>] = []
        for i in 1...result.nodeCount {
            let p = try s.require(triangulation.nodeCoords(at: i), "node \(i)")
            nodes.append(SIMD3(p.x, p.y, p.z))
        }
        try s.points(nodes, Paint.yellow, radius: 0.12, "nodes")
        try s.lines(
            (0..<8).dropFirst().map { i in
                let a = 2 * .pi * Double(i) / 8, b = 2 * .pi * Double(i + 1) / 8
                return [
                    SIMD3(0, 0, 2), SIMD3(2 * cos(a), 2 * sin(a), 0),
                    SIMD3(2 * cos(b), 2 * sin(b), 0), SIMD3(0, 0, 2),
                ]
            }, Paint.white, "remaining triangles")

        let ball = try s.require(
            Shape.sphere(radius: 1.5)?.translated(by: SIMD3(6, 0, 0)), "ball")
        _ = ball.mesh(linearDeflection: 0.1)
        let meshed = try s.require(
            CoherentTriangulation.createFromMesh(ball, deflection: 0.1), "from a mesh")
        let fromBall = try s.require(meshed.getResult(), "sphere result")
        var spots: [SIMD3<Double>] = []
        for i in 1...fromBall.nodeCount {
            if let p = meshed.nodeCoords(at: i) { spots.append(SIMD3(p.x, p.y, p.z)) }
        }
        try s.points(spots, Paint.green, radius: 0.05, "sphere nodes")
        s.note(
            "\(added) triangles added, \(triangulation.triangleCount) left with \(links) links "
                + "(\(triangulation.linkCount)), deflection "
                + "\(s.num(triangulation.deflection, "deflection")), degenerate removed "
                + "\(cleaned); sphere \(fromBall.nodeCount) nodes")
    }
}
