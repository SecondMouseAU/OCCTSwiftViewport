// DemoScene.swift
// OCCTSwiftMetalDemo
//
// The canvas a demo draws into. Everything a demo adds goes through here, so a result that came
// out empty (a nil shape, a curve with no points, a number that is not one) is a recorded failure
// instead of a blank viewport.

import Foundation
import OCCTSwift
import OCCTSwiftTools
import OCCTSwiftViewport
import simd

/// Body colours.
enum Paint {
    static let steel = SIMD4<Float>(0.60, 0.68, 0.78, 1)
    static let blue = SIMD4<Float>(0.25, 0.55, 1.00, 1)
    static let red = SIMD4<Float>(0.95, 0.28, 0.25, 1)
    static let green = SIMD4<Float>(0.30, 0.85, 0.40, 1)
    static let orange = SIMD4<Float>(1.00, 0.58, 0.12, 1)
    static let yellow = SIMD4<Float>(0.95, 0.85, 0.20, 1)
    static let purple = SIMD4<Float>(0.70, 0.40, 0.95, 1)
    static let cyan = SIMD4<Float>(0.15, 0.85, 0.90, 1)
    static let magenta = SIMD4<Float>(0.95, 0.30, 0.75, 1)
    static let grey = SIMD4<Float>(0.55, 0.55, 0.58, 1)
    static let white = SIMD4<Float>(0.92, 0.92, 0.92, 1)
    static let brass = SIMD4<Float>(0.85, 0.68, 0.30, 1)

    static let cycle = [blue, orange, green, red, purple, cyan, yellow, magenta, brass, steel]

    /// A colour from the cycle, for the `index`-th of a series.
    static func series(_ index: Int) -> SIMD4<Float> { cycle[abs(index) % cycle.count] }

    static func translucent(_ color: SIMD4<Float>, _ alpha: Float = 0.35) -> SIMD4<Float> {
        SIMD4(color.x, color.y, color.z, alpha)
    }
}

/// Collects what one demo draws and reports.
@MainActor
final class DemoScene {
    /// Thrown by ``require(_:_:)`` when the kernel returned nothing.
    struct Missing: Error {
        let what: String
    }

    private(set) var bodies: [ViewportBody] = []
    private(set) var notes: [String] = []
    private(set) var failures: [String] = []

    private let prefix: String
    private var nextBody = 0
    private var directory: URL?

    init(prefix: String) {
        self.prefix = prefix
    }

    // MARK: - Checks and reporting

    /// Unwraps a kernel result, failing the demo when it is nil.
    func require<T>(_ value: T?, _ what: String) throws -> T {
        guard let value else { throw Missing(what: what) }
        return value
    }

    /// Records a failure when `condition` is false. The demo keeps running.
    func expect(_ condition: Bool, _ what: String) {
        if !condition { failures.append("expected \(what)") }
    }

    /// Adds a line to the summary shown under the viewport.
    func note(_ text: String) {
        notes.append(text)
    }

    /// Formats a kernel number for a note, failing the demo if it is not a usable one.
    ///
    /// Not a number, infinity and OCCT's large sentinels (1e100, 2e100, `Precision::Infinite()`)
    /// are failures, so an operation that found nothing cannot report a distance of 1e10.
    func num(_ value: Double?, _ what: String, digits: Int = 2) -> String {
        guard let value else {
            failures.append("expected a value for \(what)")
            return "none"
        }
        guard value.isFinite, abs(value) < 1e9 else {
            failures.append("expected a usable \(what), got \(value)")
            return "\(value)"
        }
        return String(format: "%.\(digits)f", value)
    }

    /// A temporary file for a demo that writes one. Removed when the demo ends.
    func temporaryURL(_ name: String) -> URL {
        if directory == nil {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("occt-demo-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            directory = url
        }
        return (directory ?? FileManager.default.temporaryDirectory).appendingPathComponent(name)
    }

    func removeTemporaryFiles() {
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
    }

    /// Size in bytes of a written file, failing the demo when it is missing or empty.
    @discardableResult
    func fileSize(_ url: URL, _ what: String) -> Int {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        expect(size > 0, "a non-empty \(what) file")
        return size
    }

    // MARK: - Shapes

    /// Adds a body built elsewhere.
    func add(_ body: ViewportBody) {
        append(body)
    }

    private func nextID(_ hint: String) -> String {
        nextBody += 1
        return "\(prefix)-\(hint)-\(nextBody)"
    }

    /// Draws a shape, shaded with its edges, moved by `offset`.
    @discardableResult
    func add(
        _ shape: Shape?, _ color: SIMD4<Float>, at offset: SIMD3<Double> = .zero,
        deflection: Double? = nil, _ what: String = "shape"
    ) throws -> ViewportBody {
        let shape = try require(shape, what)
        let (body, _) = CADFileLoader.shapeToBodyAndMetadata(
            shape, id: nextID("shape"), color: color, deflection: deflection)
        var result = try require(body, "a mesh or an edge for \(what)")
        translate(&result, by: offset)
        return append(result)
    }

    /// Draws the triangles of a mesh, with its own normals.
    @discardableResult
    func add(
        _ mesh: Mesh?, _ color: SIMD4<Float>, at offset: SIMD3<Double> = .zero,
        _ what: String = "mesh"
    ) throws -> ViewportBody {
        let mesh = try require(mesh, what)
        var body = ViewportBody.directMesh(
            id: nextID("mesh"), positions: mesh.vertexData, normals: mesh.normalData,
            indices: mesh.indices, color: color)
        // A direct-mesh body is placed by its transform, so it needs no copy of the arrays.
        body.transform.columns.3 = SIMD4(Float(offset.x), Float(offset.y), Float(offset.z), 1)
        return append(body)
    }

    private func translate(_ body: inout ViewportBody, by offset: SIMD3<Double>) {
        guard offset != .zero else { return }
        let d = SIMD3<Float>(Float(offset.x), Float(offset.y), Float(offset.z))
        var vertexData = body.vertexData
        for i in stride(from: 0, to: vertexData.count, by: 6) {
            vertexData[i] += d.x
            vertexData[i + 1] += d.y
            vertexData[i + 2] += d.z
        }
        body.vertexData = vertexData
        body.edges = body.edges.map { $0.map { $0 + d } }
        body.vertices = body.vertices.map { $0 + d }
    }

    @discardableResult
    private func append(_ body: ViewportBody) -> ViewportBody {
        bodies.append(body)
        return body
    }

    // MARK: - Lines and points

    private func float(_ p: SIMD3<Double>) -> SIMD3<Float> {
        SIMD3(Float(p.x), Float(p.y), Float(p.z))
    }

    /// Draws one body made of several polylines.
    @discardableResult
    func lines(
        _ polylines: [[SIMD3<Double>]], _ color: SIMD4<Float>, _ what: String = "lines"
    ) throws -> ViewportBody {
        let drawable = polylines.filter { $0.count >= 2 }.map { $0.map(float) }
        guard !drawable.isEmpty else { throw Missing(what: "a polyline for \(what)") }
        let body = ViewportBody(
            id: nextID("line"), vertexData: [], indices: [], edges: drawable, color: color)
        return append(body)
    }

    @discardableResult
    func line(
        _ points: [SIMD3<Double>], _ color: SIMD4<Float>, _ what: String = "line"
    ) throws -> ViewportBody {
        try lines([points], color, what)
    }

    /// A closed outline through 2D points, on the plane at height `z`.
    @discardableResult
    func outline(
        _ points: [SIMD2<Double>], _ color: SIMD4<Float>, z: Double = 0, closed: Bool = true
    ) throws -> ViewportBody {
        var path = points.map { SIMD3($0.x, $0.y, z) }
        if closed, let first = path.first { path.append(first) }
        return try line(path, color, "outline")
    }

    /// A small solid ball at `point`.
    @discardableResult
    func marker(
        _ point: SIMD3<Double>, _ color: SIMD4<Float>, radius: Float = 0.12
    ) -> ViewportBody {
        var body = ViewportBody.sphere(
            id: nextID("marker"), radius: radius, segments: 12, rings: 8, color: color, up: .z)
        translate(&body, by: point)
        return append(body)
    }

    @discardableResult
    func marker(
        _ point: SIMD2<Double>, _ color: SIMD4<Float>, radius: Float = 0.12, z: Double = 0
    ) -> ViewportBody {
        marker(SIMD3(point.x, point.y, z), color, radius: radius)
    }

    /// A point cloud drawn as sprites.
    @discardableResult
    func points(
        _ points: [SIMD3<Double>], _ color: SIMD4<Float>, radius: Float = 0.06,
        _ what: String = "points"
    ) throws -> ViewportBody {
        guard !points.isEmpty else { throw Missing(what: "points for \(what)") }
        let body = try require(
            PointConverter.pointsToBody(
                points.map(float), id: nextID("points"), color: color, pointRadius: radius),
            what)
        return append(body)
    }

    /// A line with a ball at its far end, for a direction or a vector.
    func arrow(_ from: SIMD3<Double>, _ to: SIMD3<Double>, _ color: SIMD4<Float>) throws {
        try line([from, to], color, "arrow")
        let length = simd_length(to - from)
        marker(to, color, radius: Float(max(0.04, min(0.15, length * 0.05))))
    }

    /// One box per value, its height proportional to the value, for numbers with no geometry.
    func bars(
        _ values: [Double], _ color: SIMD4<Float>? = nil, at origin: SIMD3<Double> = .zero,
        width: Double = 0.8, height: Double = 4, _ what: String = "bars"
    ) throws {
        let peak = values.map(abs).max() ?? 0
        expect(peak > 0 && peak.isFinite, "a non-zero value among \(what)")
        guard peak > 0, peak.isFinite else { return }
        for (i, value) in values.enumerated() {
            let h = max(abs(value) / peak * height, 0.05)
            try add(
                Shape.box(
                    origin: origin + SIMD3(Double(i) * width * 1.4, 0, value < 0 ? -h : 0),
                    width: width, height: width, depth: h),
                color ?? Paint.series(i), what)
        }
    }

    // MARK: - Curves and surfaces

    /// Draws a wire, one polyline per edge.
    @discardableResult
    func add(
        _ wire: Wire?, _ color: SIMD4<Float>, at offset: SIMD3<Double> = .zero,
        _ what: String = "wire"
    ) throws -> ViewportBody {
        let wire = try require(wire, what)
        var body = WireConverter.wireToBody(wire, id: nextID("wire"), color: color)
        guard !body.edges.isEmpty else { throw Missing(what: "edges for \(what)") }
        translate(&body, by: offset)
        return append(body)
    }

    /// Draws a 3D curve.
    @discardableResult
    func add(
        _ curve: Curve3D?, _ color: SIMD4<Float>, at offset: SIMD3<Double> = .zero,
        _ what: String = "curve"
    ) throws -> ViewportBody {
        let curve = try require(curve, what)
        let points = curve.drawAdaptive().map { $0 + offset }
        return try line(points, color, what)
    }

    /// Draws a 2D curve on the XY plane at height `z`.
    @discardableResult
    func add(
        _ curve: Curve2D?, _ color: SIMD4<Float>, z: Double = 0,
        offset: SIMD2<Double> = .zero, _ what: String = "curve"
    ) throws -> ViewportBody {
        let curve = try require(curve, what)
        let points = curve.drawAdaptive().map { SIMD3($0.x + offset.x, $0.y + offset.y, z) }
        return try line(points, color, what)
    }

    /// Draws a surface as its iso-parameter grid. The surface must be bounded.
    @discardableResult
    func add(
        _ surface: Surface?, _ color: SIMD4<Float>, at offset: SIMD3<Double> = .zero,
        uLines: Int = 12, vLines: Int = 12, _ what: String = "surface"
    ) throws -> ViewportBody {
        let surface = try require(surface, what)
        let grid = surface.drawGrid(uLineCount: uLines, vLineCount: vLines, pointsPerLine: 40)
        return try lines(grid.map { $0.map { $0 + offset } }, color, what)
    }
}
