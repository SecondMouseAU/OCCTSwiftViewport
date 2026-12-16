// BenchScenes.swift
// The scenes: curved CAD-like bodies (framed whole and zoomed in), a large heightfield with a
// skirt, many small bodies, about a million triangles in a dozen bodies, and, when a mesh file is
// given, that file. All procedural but the file, so the app needs no CAD kernel. The world is Z-up.

import Foundation
import OCCTSwiftViewport
import simd

enum BenchScene: String, CaseIterable, Sendable {
    case cad
    /// The `cad` parts with the camera on six of them, where tessellation has most to do.
    case cadClose = "cad-close"
    case terrain
    case many
    /// Twelve spheres of 90,000 triangles each, 1.08 million in all.
    case dense
    /// A mesh file given with `--mesh`, loaded by `MeshFile`. Not in any plan unless asked for.
    case mesh

    /// The scenes of the power plans (`idle`, `full`), which the baseline's extra ones are not in.
    static let power: [BenchScene] = [.cad, .cadClose, .terrain, .many]

    /// The scenes of the `baseline` plan, in the order a heat cut-off should lose them: the ones
    /// that tell most and cost least first.
    static let baseline: [BenchScene] = [.cad, .many, .cadClose, .dense, .terrain]

    /// The body of `--mesh`, set before the first run.
    @MainActor static var meshBodies: [ViewportBody] = []

    @MainActor func bodies() -> [ViewportBody] {
        if let cached = Self.cache[self] { return cached }
        let built =
            switch self {
            case .cad: SceneBuilder.cadParts(columns: 12, rows: 10)
            case .cadClose: BenchScene.cad.bodies()
            case .terrain: SceneBuilder.terrain(size: 2048)
            case .many: SceneBuilder.manyParts(columns: 40, rows: 25)
            case .dense: SceneBuilder.denseParts(count: 12, segments: 300, rings: 150)
            case .mesh: Self.meshBodies
            }
        if self != .mesh { Self.cache[self] = built }
        return built
    }

    @MainActor private static var cache: [BenchScene: [ViewportBody]] = [:]

    /// Triangles in the meshes, or cells of the heightfield.
    @MainActor var size: String {
        let bodies = bodies()
        if let field = bodies.first?.heightfield { return "\(field.width * field.height) cells" }
        let triangles = bodies.reduce(0) { $0 + $1.indices.count / 3 }
        return "\(bodies.count) bodies, \(triangles) triangles"
    }

    /// The default isometric view, framed on the scene for the target's shape.
    @MainActor func camera(aspectRatio: Float) -> CameraState {
        let base = ViewportConfiguration.cad.initialCameraState
        var framed = bodies()
        if self == .cadClose {
            // Two rows of three neighbouring parts from the middle of the grid.
            framed = [52, 53, 54, 64, 65, 66].map { framed[$0] }
        }
        return base.fit(to: framed, aspectRatio: aspectRatio, padding: 0.82) ?? base
    }
}

enum SceneBuilder {

    private static let palette: [SIMD4<Float>] = [
        SIMD4(0.62, 0.66, 0.72, 1), SIMD4(0.72, 0.55, 0.30, 1), SIMD4(0.35, 0.55, 0.75, 1),
        SIMD4(0.55, 0.65, 0.45, 1), SIMD4(0.75, 0.45, 0.40, 1),
    ]

    // MARK: CAD-like parts

    static func cadParts(columns: Int, rows: Int) -> [ViewportBody] {
        var bodies: [ViewportBody] = []
        for row in 0..<rows {
            for column in 0..<columns {
                let index = row * columns + column
                let color = palette[index % palette.count]
                let id = "part-\(index)"
                var body =
                    switch index % 5 {
                    case 0: torus(id: id, major: 0.8, minor: 0.32, around: 40, across: 20, color)
                    case 1: tube(id: id, outer: 0.9, inner: 0.55, height: 1.4, around: 32, color)
                    case 2: roundedBox(id: id, half: SIMD3(0.8, 0.8, 0.6), radius: 0.3, color)
                    case 3:
                        ViewportBody.sphere(
                            id: id, radius: 0.85, segments: 32, rings: 20, color: color, up: .z)
                    default:
                        ViewportBody.cylinder(
                            id: id, radius: 0.7, height: 1.6, segments: 32, color: color, up: .z)
                    }
                body.transform = translation(
                    SIMD3(
                        (Float(column) - Float(columns - 1) / 2) * 2.4,
                        (Float(row) - Float(rows - 1) / 2) * 2.4, 0.9))
                bodies.append(body)
            }
        }
        return bodies
    }

    /// A parametric surface: `point(u, v)` returns a position and an outward normal.
    private static func surface(
        columns: Int, rows: Int, vertices: inout [Float], indices: inout [UInt32],
        point: (Float, Float) -> (SIMD3<Float>, SIMD3<Float>)
    ) {
        let first = UInt32(vertices.count / 6)
        for row in 0...rows {
            for column in 0...columns {
                let (p, n) = point(Float(column) / Float(columns), Float(row) / Float(rows))
                vertices.append(contentsOf: [p.x, p.y, p.z, n.x, n.y, n.z])
            }
        }
        let stride = UInt32(columns + 1)
        for row in 0..<UInt32(rows) {
            for column in 0..<UInt32(columns) {
                let a = first + row * stride + column
                indices.append(contentsOf: [
                    a, a + 1, a + stride + 1, a, a + stride + 1, a + stride,
                ])
            }
        }
    }

    private static func circle(radius: Float, z: Float, segments: Int) -> [SIMD3<Float>] {
        (0...segments).map { i in
            let a = Float(i) / Float(segments) * 2 * .pi
            return SIMD3(cos(a) * radius, sin(a) * radius, z)
        }
    }

    static func torus(
        id: String, major: Float, minor: Float, around: Int, across: Int, _ color: SIMD4<Float>
    ) -> ViewportBody {
        var vertices: [Float] = []
        var indices: [UInt32] = []
        surface(columns: around, rows: across, vertices: &vertices, indices: &indices) { u, v in
            let a = u * 2 * .pi
            let b = v * 2 * .pi
            let radial = SIMD3<Float>(cos(a), sin(a), 0)
            let normal = radial * cos(b) + SIMD3(0, 0, sin(b))
            return (radial * major + normal * minor, normal)
        }
        return ViewportBody(
            id: id, vertexData: vertices, indices: indices,
            edges: [circle(radius: major + minor, z: 0, segments: around)], color: color)
    }

    static func tube(
        id: String, outer: Float, inner: Float, height: Float, around: Int, _ color: SIMD4<Float>
    ) -> ViewportBody {
        var vertices: [Float] = []
        var indices: [UInt32] = []
        let half = height / 2
        func direction(_ u: Float) -> SIMD3<Float> {
            SIMD3(cos(u * 2 * .pi), sin(u * 2 * .pi), 0)
        }
        surface(columns: around, rows: 1, vertices: &vertices, indices: &indices) { u, v in
            let d = direction(u)
            return (d * outer + SIMD3(0, 0, -half + v * height), d)
        }
        surface(columns: around, rows: 1, vertices: &vertices, indices: &indices) { u, v in
            let d = direction(u)
            return (d * inner + SIMD3(0, 0, half - v * height), -d)
        }
        surface(columns: around, rows: 1, vertices: &vertices, indices: &indices) { u, v in
            (direction(u) * (outer + (inner - outer) * v) + SIMD3(0, 0, half), SIMD3(0, 0, 1))
        }
        surface(columns: around, rows: 1, vertices: &vertices, indices: &indices) { u, v in
            (direction(u) * (inner + (outer - inner) * v) + SIMD3(0, 0, -half), SIMD3(0, 0, -1))
        }
        let edges = [(outer, half), (inner, half), (outer, -half), (inner, -half)].map {
            circle(radius: $0.0, z: $0.1, segments: around)
        }
        return ViewportBody(
            id: id, vertexData: vertices, indices: indices, edges: edges, color: color)
    }

    /// A box with filleted edges: flat faces and 45 degrees of each fillet per face.
    static func roundedBox(
        id: String, half: SIMD3<Float>, radius: Float, _ color: SIMD4<Float>
    ) -> ViewportBody {
        let steps = 4
        func samples(_ extent: Float) -> [Float] {
            let flat = extent - radius
            let bend = (0...steps).map { radius * tan(.pi / 4 * Float($0) / Float(steps)) }
            return bend.reversed().map { -flat - $0 } + bend.map { flat + $0 }
        }
        var vertices: [Float] = []
        var indices: [UInt32] = []
        let inner = half - SIMD3<Float>(repeating: radius)
        for axis in 0..<3 {
            for sign: Float in [-1, 1] {
                let u = (axis + 1) % 3
                let v = (axis + 2) % 3
                let us = samples(half[u])
                let vs = samples(half[v])
                let first = UInt32(vertices.count / 6)
                for b in vs {
                    for a in us {
                        var p = SIMD3<Float>.zero
                        p[axis] = sign * half[axis]
                        p[u] = a
                        p[v] = b
                        let core = simd_clamp(p, -inner, inner)
                        let n = simd_normalize(p - core)
                        let q = core + n * radius
                        vertices.append(contentsOf: [q.x, q.y, q.z, n.x, n.y, n.z])
                    }
                }
                let stride = UInt32(us.count)
                for row in 0..<UInt32(vs.count - 1) {
                    for column in 0..<UInt32(us.count - 1) {
                        let a = first + row * stride + column
                        let quad = [a, a + 1, a + stride + 1, a, a + stride + 1, a + stride]
                        indices.append(
                            contentsOf: sign > 0
                                ? quad : [quad[0], quad[2], quad[1], quad[3], quad[5], quad[4]])
                    }
                }
            }
        }
        return ViewportBody(id: id, vertexData: vertices, indices: indices, edges: [], color: color)
    }

    private static func translation(_ t: SIMD3<Float>) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4(t, 1)
        return m
    }

    // MARK: Many small parts

    static func manyParts(columns: Int, rows: Int) -> [ViewportBody] {
        var bodies: [ViewportBody] = []
        for row in 0..<rows {
            for column in 0..<columns {
                let index = row * columns + column
                let color = palette[index % palette.count]
                let id = "small-\(index)"
                var body =
                    index % 2 == 0
                    ? ViewportBody.box(
                        id: id, width: 0.7, height: 0.7, depth: 0.7, color: color, up: .z)
                    : ViewportBody.cylinder(
                        id: id, radius: 0.38, height: 0.8, segments: 16, color: color, up: .z)
                body.transform = translation(
                    SIMD3(
                        (Float(column) - Float(columns - 1) / 2) * 1.2,
                        (Float(row) - Float(rows - 1) / 2) * 1.2, 0.4))
                bodies.append(body)
            }
        }
        return bodies
    }

    // MARK: Many triangles

    /// Spheres on a 4 x 3 grid, each of `segments * rings * 2` triangles.
    static func denseParts(count: Int, segments: Int, rings: Int) -> [ViewportBody] {
        (0..<count).map { index in
            var body = ViewportBody.sphere(
                id: "dense-\(index)", radius: 0.6, segments: segments, rings: rings,
                color: palette[index % palette.count], up: .z)
            body.transform = translation(
                SIMD3(Float(index % 4) * 1.3, Float(index / 4) * 1.3, Float(index % 2) * 0.5))
            return body
        }
    }

    /// One sphere of `segments * rings * 2` triangles, for the load measurements.
    static func loadMesh(segments: Int = 1000, rings: Int = 500) -> ViewportBody {
        ViewportBody.sphere(
            id: "load", radius: 1, segments: segments, rings: rings, color: palette[0], up: .z)
    }

    // MARK: Heightfield with a skirt

    private static func noise(_ x: Int, _ y: Int) -> Float {
        var h =
            UInt32(truncatingIfNeeded: x) &* 374_761_393 &+ UInt32(truncatingIfNeeded: y)
            &* 668_265_263
        h = (h ^ (h >> 13)) &* 1_274_126_177
        h ^= h >> 16
        return Float(h & 0xFFFF) / 32_767.5 - 1
    }

    static func terrain(size: Int) -> [ViewportBody] {
        // Machined-looking: hills, rectangular pockets, ball-mill scallops and a little noise.
        var heights = [Float](repeating: 0, count: size * size)
        for y in 0..<size {
            for x in 0..<size {
                let pocket = (x / 256 + y / 256) % 3 == 0 && x % 256 > 48 && y % 256 > 48
                heights[y * size + x] =
                    40 * sin(Float(x) * 0.004) * cos(Float(y) * 0.005)
                    + 15 * sin(Float(x) * 0.02 + Float(y) * 0.015)
                    + 1.5 * abs(sin(Float(y) * 0.2)) + 0.4 * noise(x, y) - (pocket ? 30 : 0)
            }
        }
        let attributes = heights.map { UInt8(clamping: Int(($0 + 90) / 150 * 253) + 1) }
        guard
            let field = try? Heightfield(
                width: size, height: size, heights: heights, attributes: attributes,
                skirt: HeightfieldSkirt(baseHeight: -160))
        else { fatalError("PowerBench: heightfield rejected") }
        field.ramp = (0..<Heightfield.rampSize).map { i in
            let t = Float(i) / Float(Heightfield.rampSize - 1)
            return SIMD4(0.25 + 0.6 * t, 0.55 + 0.2 * (1 - t), 0.75 - 0.55 * t, 1)
        }
        return [
            ViewportBody(
                id: "field", vertexData: [], indices: [], edges: [],
                color: SIMD4(0.6, 0.6, 0.55, 1), heightfield: field)
        ]
    }
}
