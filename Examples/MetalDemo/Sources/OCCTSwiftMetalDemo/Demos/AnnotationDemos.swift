// AnnotationDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Annotation.md and DrawingAnnotation.md: 3D dimensions, text labels, point
// clouds and the GD&T data a document holds.

import Foundation
import OCCTSwift
import simd

@MainActor
enum AnnotationDemos {
    static let all: [Demo] = [
        Demo(.annotation, "dimensions", "3D Dimensions", dimensions),
        Demo(.annotation, "cloud", "Labels and Point Clouds", cloud),
        Demo(.annotation, "gdt", "GD&T in a Document", gdt),
    ]

    /// Draws a dimension from the geometry OCCT computed for it.
    private static func show(
        _ s: DemoScene, _ geometry: DimensionGeometry?, _ color: SIMD4<Float>, _ what: String
    ) throws -> Double {
        let g = try s.require(geometry, "geometry of \(what)")
        s.expect(g.isValid, "a valid \(what)")
        try s.line([g.firstPoint, g.textPosition, g.secondPoint], color, what)
        s.marker(g.firstPoint, color, radius: 0.15)
        s.marker(g.secondPoint, color, radius: 0.15)
        s.marker(g.textPosition, Paint.white, radius: 0.2)
        if g.circleRadius > 0 {
            try s.add(
                Curve3D.circle(
                    center: g.centerPoint, normal: g.circleNormal, radius: g.circleRadius),
                color, "circle of \(what)")
        } else if simd_distance(g.centerPoint, g.textPosition) > 0 {
            s.marker(g.centerPoint, color, radius: 0.1)
        }
        return g.value
    }

    /// The first pair that makes an angle other than 0 or 180 degrees.
    private static func angle(
        _ shapes: [Shape], _ make: (Shape, Shape) -> AngleDimension?
    ) -> AngleDimension? {
        for (i, first) in shapes.enumerated() {
            for second in shapes.dropFirst(i + 1) {
                if let made = make(first, second), made.isValid, made.degrees > 1,
                    made.degrees < 179
                {
                    return made
                }
            }
        }
        return nil
    }

    private static func dimensions(_ s: DemoScene) throws {
        let block = try s.require(Shape.box(width: 6, height: 4, depth: 3), "block")
        try s.add(block, Paint.translucent(Paint.steel, 0.5), "block")
        let edges = block.subShapes(ofType: .edge)
        let faces = block.subShapes(ofType: .face)
        var values: [String] = []
        func record(_ name: String, _ value: Double) { values.append("\(name) \(s.num(value, name))") }

        let points = try s.require(
            LengthDimension(from: SIMD3(-3, -3, 2), to: SIMD3(3, -3, 2)), "point length")
        points.setCustomValue(6)
        record("points", try show(s, points.geometry, Paint.yellow, "length between points"))
        record("custom", points.value)
        let edge = try s.require(LengthDimension(edge: edges[0]), "edge length")
        record("edge", try show(s, edge.geometry, Paint.green, "length of an edge"))
        let between = try s.require(
            LengthDimension(face1: faces[0], face2: faces[1]), "face distance")
        record("faces", try show(s, between.geometry, Paint.cyan, "distance between faces"))

        let pin = try s.require(
            Shape.cylinder(radius: 2, height: 3)?.translated(by: SIMD3(10, 0, -1.5)), "pin")
        try s.add(pin, Paint.translucent(Paint.blue, 0.5), "pin")
        // Radius and diameter take the circular geometry itself, not the solid around it.
        let pinRim = try s.require(
            pin.subShapes(ofType: .edge).first { $0.recognizeCanonicalCurve().type == .circle },
            "circular edge")
        let radius = try s.require(RadiusDimension(shape: pinRim), "radius")
        record("radius", try show(s, radius.geometry, Paint.red, "radius"))
        let ring = try s.require(
            Shape.cylinder(radius: 1.5, height: 3)?.translated(by: SIMD3(16, 0, -1.5)), "ring")
        try s.add(ring, Paint.translucent(Paint.purple, 0.5), "ring")
        let ringSide = try s.require(
            ring.subShapes(ofType: .face).first {
                $0.recognizeCanonicalSurface().type == .cylinder
            }, "cylindrical face")
        let diameter = try s.require(DiameterDimension(shape: ringSide), "diameter")
        record("diameter", try show(s, diameter.geometry, Paint.magenta, "diameter"))

        let corner = try s.require(
            AngleDimension(
                first: SIMD3(4, 6, 0), vertex: SIMD3(0, 6, 0), second: SIMD3(2.5, 9, 0)),
            "angle from points")
        record("degrees", corner.degrees)
        _ = try show(s, corner.geometry, Paint.orange, "angle from points")
        try s.line([SIMD3(4, 6, 0), SIMD3(0, 6, 0), SIMD3(2.5, 9, 0)], Paint.grey, "angle arms")
        let wedge = try s.require(
            Shape.wedge(dx: 4, dy: 3, dz: 2, ltx: 1)?.translated(by: SIMD3(8, 6, 0)), "wedge")
        try s.add(wedge, Paint.translucent(Paint.grey, 0.5), "wedge")
        let faceAngle = try s.require(
            angle(wedge.subShapes(ofType: .face)) { AngleDimension(face1: $0, face2: $1) },
            "angle between faces")
        record("faces degrees", faceAngle.degrees)
        let edgeAngle = try s.require(
            angle(wedge.subShapes(ofType: .edge)) { AngleDimension(edge1: $0, edge2: $1) },
            "angle between edges")
        record("edge degrees", edgeAngle.degrees)
        s.note(values.joined(separator: ", "))
    }

    private static func cloud(_ s: DemoScene) throws {
        let surface = try s.require(
            Surface.torus(origin: .zero, axis: SIMD3(0, 0, 1), majorRadius: 5, minorRadius: 1.5),
            "torus")
        var points: [SIMD3<Double>] = []
        var colors: [SIMD3<Float>] = []
        for i in 0..<40 {
            for j in 0..<16 {
                let p = surface.point(
                    atU: Double(i) / 40 * 2 * .pi, v: Double(j) / 16 * 2 * .pi)
                points.append(p)
                colors.append(SIMD3(Float(p.z / 3 + 0.5), 0.4, Float(0.5 - p.z / 3)))
            }
        }
        let cloud = try s.require(PointCloud(points: points, colors: colors), "point cloud")
        s.expect(cloud.count == points.count, "every point kept")
        let stored = cloud.points
        let tints = cloud.colors
        let groups = Dictionary(grouping: stored.indices) { Int(tints[$0].x * 6) }
        for (band, members) in groups.sorted(by: { $0.key < $1.key }) {
            let tint = tints[members[0]]
            try s.points(
                members.map { stored[$0] }, SIMD4(tint.x, tint.y, tint.z, 1), radius: 0.12,
                "point cloud band \(band)")
        }
        let bounds = try s.require(cloud.bounds, "bounds")
        let plain = try s.require(PointCloud(points: points), "uncoloured cloud")

        let label = try s.require(TextLabel(text: "torus", position: SIMD3(0, 0, 3)), "label")
        label.setHeight(2)
        label.text = "torus r 5 / 1.5"
        label.position = SIMD3(0, 0, 4)
        s.marker(label.position, Paint.white, radius: 0.35)
        try s.line([label.position, SIMD3(5, 0, 1.5)], Paint.white, "label leader")
        s.note(
            "\(cloud.count) points, \(plain.colors.count) colours on the uncoloured one, bounds "
                + "\(bounds.min) to \(bounds.max), label '\(label.text)'")
    }

    private static func gdt(_ s: DemoScene) throws {
        let document = try s.require(Document.create(), "document")
        let part = try s.require(Shape.box(width: 40, height: 30, depth: 10), "part")
        let id = document.addShape(part)
        s.expect(id >= 0, "a labelled shape")
        _ = try s.require(
            document.createDimension(
                on: id, type: .sizeDiameter, value: 40, lowerTolerance: 0.1, upperTolerance: 0.2),
            "dimension")
        _ = try s.require(
            document.createDimension(on: id, type: .locationLinearDistance, value: 30),
            "second dimension")
        s.expect(document.setDimensionTolerance(at: 1, lower: 0.05, upper: 0.05), "a tolerance")
        _ = try s.require(
            document.createGeomTolerance(on: id, type: .flatness, value: 0.02), "flatness")
        _ = try s.require(
            document.createGeomTolerance(on: id, type: .position, value: 0.1), "position")
        _ = try s.require(document.createDatum(name: "A"), "datum A")
        _ = try s.require(document.createDatum(name: "B"), "datum B")

        let measures: [Document.DimensionType] = [.sizeAngular, .sizeThickness]
        for type in measures {
            _ = try s.require(
                document.createDimension(on: id, type: type, value: 10), "\(type) dimension")
        }
        _ = try s.require(
            document.createGeomTolerance(on: id, type: .perpendicularity, value: 0.05),
            "perpendicularity")

        let dimensions = document.dimensions
        let tolerances = document.geomTolerances
        let datums = document.datums
        s.expect(
            dimensions.count == 4 && tolerances.count == 3 && datums.count == 2,
            "what was written, read back")
        let drawing = try s.require(Drawing.topView(of: part), "top view")
        drawing.addLinearDimension(
            from: SIMD2(-20, -15), to: SIMD2(20, -15), offset: -8,
            label: "\(dimensions[0].value ?? 0)")
        let symbols: [GDTSymbol] = [.flatness, .position, .perpendicularity]
        for (i, tolerance) in tolerances.enumerated() {
            let symbol = symbols[i % symbols.count]
            drawing.append(
                contentsOf: DrawingAnnotation.featureControlFrame(
                    at: SIMD2(26, 8 - Double(i) * 12), symbol: symbol,
                    tolerance: "\(tolerance.value)", datums: datums.map(\.name),
                    leaderTo: SIMD2(20, 8 - Double(i) * 12)))
        }
        for (i, datum) in datums.enumerated() {
            drawing.append(
                contentsOf: DrawingAnnotation.datumFeature(
                    label: datum.name, at: SIMD2(-32, 8 - Double(i) * 16),
                    pointingTo: SIMD2(-20, 8 - Double(i) * 16)))
        }
        try s.add(drawing: drawing, Paint.white, "annotated top view")
        try s.add(part, Paint.translucent(Paint.steel, 0.35), at: SIMD3(0, 0, -12), "part")

        let first = try s.require(document.dimension(at: 0), "first dimension")
        let tolerance = try s.require(document.geomTolerance(at: 0), "first tolerance")
        let datum = try s.require(document.datum(at: 0), "first datum")
        let lower = first.lowerTolerance ?? 0
        let upper = first.upperTolerance ?? 0
        let glyphs = [
            GDTSymbol.flatness, .position, .perpendicularity, .circularRunout,
        ].map(\.glyph)
        let parts: [String] = [
            "\(document.dimensionCount) dimensions: \(first.type) \(first.value ?? 0)",
            "encoded as \(first.bounds), tolerances \(lower)/\(upper)",
            "\(document.geomToleranceCount) geometric: \(tolerance.type) \(tolerance.value)",
            "\(document.datumCount) datums, first \(datum.name)",
            "symbols \(glyphs)",
        ]
        s.note(parts.joined(separator: "; "))
    }
}
