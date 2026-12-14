// ShapeRecognitionDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Shape-Recognition.md: axis systems, curve and surface recognition and
// splitting, 2D circle and line solvers, the Poly_ mesh containers and whole-shape
// modifications.

import Foundation
import OCCTSwift

@MainActor
enum ShapeRecognitionDemos {
    static let all: [Demo] = [
        Demo(.shapeRecognition, "canonical", "Canonical Recognition", canonical),
        Demo(.shapeRecognition, "analytical", "Back to Analytic Form", analytical),
        Demo(.shapeRecognition, "splitting", "Curve and Surface Splitting", splitting),
        Demo(.shapeRecognition, "solvers", "Circle and Line Solvers", view: .top, solvers),
        Demo(.shapeRecognition, "meshData", "Mesh Containers", meshData),
        Demo(.shapeRecognition, "modifications", "Shape Modifications", modifications),
        Demo(.shapeRecognition, "parameters", "Parameters of Points", parameters),
    ]

    /// Recognising which analytic form each face and edge of a converted part has.
    private static func canonical(_ s: DemoScene) throws {
        let parts: [(String, Shape?)] = [
            ("cylinder", Shape.cylinder(radius: 1, height: 2)),
            ("sphere", Shape.sphere(radius: 1.2)),
            ("cone", Shape.cone(bottomRadius: 1.2, topRadius: 0.4, height: 2)),
            ("box", Shape.box(width: 2, height: 2, depth: 2)),
        ]
        var found: [String] = []
        for (i, part) in parts.enumerated() {
            let spline = try s.require(part.1?.convertedToBSpline(), part.0)
            try s.add(spline, Paint.series(i), at: SIMD3(Double(i) * 4, 0, 0))
            let face = try s.require(
                spline.subShapes(ofType: .face).first, "\(part.0) face")
            let form = try s.require(
                face.recognizeCanonical(tolerance: 1e-3), "\(part.0) form")
            found.append("\(form.type)")
            let base = SIMD3(Double(i) * 4, 0, 0) + form.origin
            try s.arrow(base, base + form.direction * 2, Paint.white)
        }
        let circle = try s.require(Wire.circle(radius: 2).flatMap(Shape.fromWire), "circle")
        let edge = try s.require(circle.subShapes(ofType: .edge).first, "circle edge")
        let round = try s.require(edge.recognizeCanonical(), "edge form")
        try s.add(edge, Paint.yellow, at: SIMD3(0, 4, 0))
        s.note(
            "faces of B-spline solids read back as \(found.joined(separator: ", ")); "
                + "the circle edge as the \(round.type) it lies in, gap "
                + s.num(round.gap, "gap", digits: 6))
    }

    /// B-spline copies of a circle and a sphere turned back into analytic geometry.
    private static func analytical(_ s: DemoScene) throws {
        let circle = try s.require(
            Curve3D.circle(center: .zero, normal: SIMD3(0, 0, 1), radius: 2), "circle")
        let spline = try s.require(circle.toBSpline(), "circle as a spline")
        let back = try s.require(spline.toAnalytical(), "analytic circle")
        let gap = try s.require(spline.toAnalyticalWithGap(), "gap")
        let domain = spline.domain
        let ranged = try s.require(
            spline.toAnalytical(
                tolerance: 1e-4, first: domain.lowerBound, last: domain.upperBound),
            "ranged recognition")
        try s.add(spline, Paint.blue, "spline")
        try s.add(back, Paint.yellow, at: SIMD3(5, 0, 0), "recognised curve")
        try s.add(ranged.curve, Paint.orange, at: SIMD3(10, 0, 0), "ranged curve")

        let sphere = try s.require(
            Surface.sphere(center: .zero, radius: 1.5), "sphere surface")
        let patch = try s.require(sphere.toBSpline(), "sphere as a spline")
        let surface = try s.require(patch.toAnalyticalWithGap(tolerance: 1e-3), "surface back")
        try s.add(patch, Paint.green, at: SIMD3(0, 5, 0), "spline sphere")
        try s.add(surface.surface, Paint.purple, at: SIMD3(5, 5, 0), "recognised sphere")
        let uv = patch.domain
        let bounded = try s.require(
            patch.toAnalyticalWithGap(
                tolerance: 1e-3, uMin: uv.uMin, uMax: uv.uMax, vMin: uv.vMin, vMax: uv.vMax),
            "bounded surface recognition")
        try s.add(bounded.surface, Paint.cyan, at: SIMD3(10, 5, 0), "bounded recognition")

        let line: [SIMD3<Double>] = [SIMD3(0, 9, 0), SIMD3(3, 9.001, 0), SIMD3(6, 9, 0)]
        let linear = Curve3D.arePointsLinear(line, tolerance: 0.01)
        try s.line(line, Paint.white, "nearly straight points")
        s.expect(linear.isLinear && sphere.isCanonical, "a line and a canonical surface")
        s.note(
            "circle recovered with gap \(s.num(gap.gap, "gap", digits: 6)), sphere with "
                + "\(s.num(surface.gap, "surface gap", digits: 6)); points linear to "
                + s.num(linear.deviation, "deviation", digits: 4))
    }

    /// Splitting curves at continuity breaks, into Bezier arcs, and surfaces into patches.
    private static func splitting(_ s: DemoScene) throws {
        let poles: [SIMD3<Double>] = [
            SIMD3(0, 0, 0), SIMD3(1, 3, 0), SIMD3(3, -1, 0), SIMD3(5, 2, 0), SIMD3(7, 0, 0),
        ]
        let kinked = try s.require(
            Curve3D.bspline(
                poles: poles, knots: [0, 1, 2], multiplicities: [3, 2, 3], degree: 2),
            "curve with a kink")
        let pieces = kinked.splitByContinuity(criterion: 2)
        s.expect(pieces.count >= 2, "the curve to split at the kink")
        for (i, piece) in pieces.enumerated() {
            try s.add(piece, Paint.series(i), "piece \(i)")
        }
        let segment = try s.require(
            kinked.convertSegmentToBSpline(first: 0.25, last: 1.5), "segment")
        try s.add(segment, Paint.white, at: SIMD3(0, -3, 0), "segment")
        // A first leg that doubles back on a straight control polygon is a reversed tangent.
        let folded = try s.require(
            Curve3D.bspline(
                poles: [SIMD3(2, -6, 0), SIMD3(0, -6, 0), SIMD3(4, -6, 0), SIMD3(8, -6, 0)],
                knots: [0, 1], multiplicities: [4, 4], degree: 3),
            "folded curve")
        let tangents = try s.require(folded.checkBSplineTangents(), "tangent check")
        s.expect(tangents.fixFirst, "the folded start to be flagged")
        let fixed = try s.require(
            folded.fixBSplineTangents(fixFirst: tangents.fixFirst, fixLast: tangents.fixLast),
            "fixed tangents")
        try s.add(fixed, Paint.grey, "fixed curve")

        let flat = try s.require(
            Curve2D.interpolate(through: [
                SIMD2(0, 4), SIMD2(2, 6), SIMD2(4, 4), SIMD2(6, 6), SIMD2(8, 4),
            ]), "2D spline")
        for (i, piece) in flat.convertToBezierSegments().enumerated() {
            try s.add(piece, Paint.series(i + 2), "Bezier segment \(i)")
        }
        for (i, piece) in flat.approxArcsAndSegments(tolerance: 0.05, angleTolerance: 0.1)
            .enumerated()
        {
            try s.add(piece, Paint.series(i), offset: SIMD2(0, 4), "arc or segment \(i)")
        }
        let parts2D = flat.splitByContinuity(criterion: 2)

        let drum = try s.require(
            Surface.cylinder(origin: .zero, axis: SIMD3(0, 0, 1), radius: 2)?
                .trimmed(u1: 0, u2: 2 * .pi, v1: 0, v2: 3),
            "trimmed cylinder")
        try s.add(drum, Paint.translucent(Paint.blue, 0.6), at: SIMD3(12, 2, 0), "drum")
        let byContinuity = try s.require(
            drum.splitSurfaceByContinuity(criterion: 2, tolerance: 1e-6), "continuity split")
        let byAngle = try s.require(drum.splitByAngle(.pi / 3), "angle split")
        let byArea = try s.require(drum.splitByArea(parts: 8), "area split")
        for i in 0..<byAngle.uSplitCount {
            let u = 2 * .pi * Double(i) / Double(byAngle.uSplitCount)
            try s.line(
                [SIMD3(12 + 2.02 * cos(u), 2 + 2.02 * sin(u), 0),
                    SIMD3(12 + 2.02 * cos(u), 2 + 2.02 * sin(u), 3)],
                Paint.yellow, "patch boundary")
        }
        s.note(
            "\(pieces.count) pieces at the kink, \(parts2D.count) 2D parts, tangents to fix "
                + "\(tangents.fixFirst) \(tangents.fixLast); surface splits "
                + "\(byContinuity.uSplitCount) x \(byContinuity.vSplitCount), "
                + "\(byAngle.uSplitCount) x \(byAngle.vSplitCount), "
                + "\(byArea.uSplitCount) x \(byArea.vSplitCount)")
    }

    /// Circles of a radius or centre touching lines and points, and tangent lines.
    private static func solvers(_ s: DemoScene) throws {
        func circle(_ center: SIMD2<Double>, _ radius: Double, _ color: SIMD4<Float>) throws {
            try s.add(
                Wire.circle(origin: SIMD3(center.x, center.y, 0), radius: radius), color,
                "circle")
        }
        try s.outline([SIMD2(-4, 0), SIMD2(4, 0)], Paint.grey, closed: false)
        try s.outline([SIMD2(0, -4), SIMD2(0, 4)], Paint.grey, closed: false)
        let touching = circlesTangentToLines(
            .zero, SIMD2(1, 0), .zero, SIMD2(0, 1), radius: 1.5)
        for solution in touching { try circle(solution.center, solution.radius, Paint.blue) }

        let p1 = SIMD2<Double>(8, 0), p2 = SIMD2<Double>(11, 0)
        let through = circlesThroughPointsWithRadius(p1, p2, radius: 2)
        for solution in through { try circle(solution.center, solution.radius, Paint.orange) }
        for p in [p1, p2] { s.marker(p, Paint.red) }

        let centre = SIMD2<Double>(16, 0)
        let byPoint = try s.require(
            circleThroughPointCentered(point: SIMD2(18, 1), center: centre), "by point")
        try circle(byPoint.center, byPoint.radius, Paint.green)
        let byLine = try s.require(
            circleTangentToLineCentered(
                lineOrigin: SIMD2(14, -2), lineDirection: SIMD2(1, 0), center: centre),
            "tangent to a line")
        try circle(byLine.center, byLine.radius, Paint.purple)
        try s.outline([SIMD2(13, -2), SIMD2(19, -2)], Paint.grey, closed: false)

        let line = try s.require(
            lineThroughPoints(SIMD2(-4, -6), SIMD2(4, -5)), "line through two points")
        try s.outline(
            [line.origin, line.origin + line.direction * 8], Paint.white, closed: false)
        let hub = SIMD2<Double>(12, -8), point = SIMD2<Double>(18, -8)
        try circle(hub, 2, Paint.cyan)
        s.marker(point, Paint.red)
        let tangents = linesTangentToCircleThroughPoint(
            circleCenter: hub, circleRadius: 2, point: point)
        for tangent in tangents {
            try s.outline(
                [point - tangent.direction * 7, point + tangent.direction * 2], Paint.yellow,
                closed: false)
        }
        let crossings = bisectorIntersections(a: (0, -12), b: (4, -12), c: (4, -12), d: (4, -9))
        for hit in crossings { s.marker(SIMD2(hit.x, hit.y), Paint.magenta, radius: 0.25) }
        try s.outline([SIMD2(0, -12), SIMD2(4, -12), SIMD2(4, -9)], Paint.grey, closed: false)
        s.expect(touching.count == 4 && tangents.count == 2, "4 circles and 2 tangent lines")
        s.note(
            "\(touching.count) circles touch both axes, \(through.count) pass through two "
                + "points, \(tangents.count) tangent lines, \(crossings.count) bisector points")
    }

    /// Poly_Polygon2D, Polygon3D, Triangulation and merged mesh nodes.
    private static func meshData(_ s: DemoScene) throws {
        let flat = try s.require(
            Polygon2D.create(points: [
                SIMD2(0, 0), SIMD2(2, 0), SIMD2(3, 1.5), SIMD2(1, 3), SIMD2(0, 0),
            ]), "2D polygon")
        flat.deflection = 0.01
        try s.outline(flat.nodes(), Paint.yellow, closed: false)
        let helix = (0...40).map { i in
            let t = Double(i) / 4
            return SIMD3(6 + cos(t), sin(t), t / 4)
        }
        let spatial = try s.require(Polygon3D.create(points: helix), "3D polygon")
        try s.line(spatial.nodes(), Paint.cyan, "helix polygon")

        let apex = SIMD3<Double>(11, 1, 2)
        let triangulation = try s.require(
            Triangulation.create(
                nodes: [
                    SIMD3(10, 0, 0), SIMD3(12, 0, 0), SIMD3(12, 2, 0), SIMD3(10, 2, 0), apex,
                ],
                triangles: [0, 1, 4, 1, 2, 4, 2, 3, 4, 3, 0, 4]),
            "triangulation")
        for i in 0..<triangulation.triangleCount {
            let t = try s.require(triangulation.triangle(at: i), "triangle \(i)")
            let corners = try [t.0, t.1, t.2].map {
                try s.require(triangulation.node(at: $0), "node \($0)")
            }
            try s.line(corners + [corners[0]], Paint.white, "triangle")
        }
        let ball = try s.require(
            Shape.sphere(radius: 1.5)?.translated(by: SIMD3(15, 1, 0)), "ball")
        _ = ball.mesh(linearDeflection: 0.1)
        let merged = try s.require(
            mergedMeshNodes(from: ball, smoothAngle: 0.5, mergeTolerance: 1e-6),
            "merged nodes")
        try s.points(
            merged.vertices.map { SIMD3<Double>($0) }, Paint.green, radius: 0.04, "merged nodes")
        s.note(
            "\(flat.nodeCount)-node 2D polygon, \(spatial.nodeCount)-node 3D polygon, "
                + "\(triangulation.nodeCount) nodes and \(triangulation.triangleCount) triangles, "
                + "\(merged.vertexCount) merged sphere nodes")
    }

    /// trsf and gtrsf modifications, deep copy, restriction to B-splines.
    private static func modifications(_ s: DemoScene) throws {
        let drum = try s.require(Shape.cylinder(radius: 1, height: 2), "cylinder")
        let moved = try s.require(
            Shape.trsfModification(
                drum, a11: 1, a12: 0, a13: 0, a14: 3, a21: 0, a22: 1, a23: 0, a24: 0,
                a31: 0, a32: 0, a33: 1, a34: 0),
            "rigid modification")
        // gtrsfModification needs NURBS geometry.
        let block = try s.require(
            Shape.box(width: 2, height: 2, depth: 2)?.convertedToNURBS(), "NURBS block")
        let sheared = try s.require(
            Shape.gtrsfModification(
                block, a11: 1, a12: 0, a13: 0.5, a14: 6, a21: 0, a22: 1.5, a23: 0, a24: 0,
                a31: 0, a32: 0, a33: 1, a34: 0),
            "general modification")
        let copy = try s.require(Shape.deepCopy(drum), "deep copy")
        let second = try s.require(drum.deepCopy(), "instance deep copy")
        let restricted = try s.require(
            Shape.bsplineRestrictionAdvanced(drum, maxDegree: 8, maxSegments: 30),
            "restricted")
        let converted = try s.require(Shape.convertToBSplineAdvanced(drum), "converted")
        for (i, shape) in [drum, moved, sheared, copy, second, restricted, converted]
            .enumerated()
        {
            let row = i < 3 ? 0.0 : 4
            try s.add(shape, Paint.series(i), at: SIMD3(i < 3 ? 0 : Double(i - 3) * 3, row, 0))
        }
        s.note(
            "moved, sheared (volume \(s.num(sheared.volume, "sheared"))), copied and "
                + "converted to B-splines")
    }

    /// Parameters of points on a curve and a surface, the plane of a face and axis systems.
    private static func parameters(_ s: DemoScene) throws {
        let curve = try s.require(
            Curve3D.interpolate(points: [
                SIMD3(0, 0, 0), SIMD3(2, 2, 0), SIMD3(4, 0, 1), SIMD3(6, 2, 1),
            ]), "curve")
        try s.add(curve, Paint.blue, "curve")
        let onCurve = curve.point(at: curve.domain.lowerBound + 2)
        let parameter = try s.require(curve.parameterOf(point: onCurve), "curve parameter")
        s.marker(curve.point(at: parameter), Paint.yellow, radius: 0.16)

        let flat = try s.require(
            Curve2D.segment(from: SIMD2(0, 4), to: SIMD2(6, 4)), "2D line")
        try s.add(flat, Paint.green, "2D line")
        let half = try s.require(flat.parameterOf(point: SIMD2(3, 4)), "2D parameter")
        s.marker(flat.point(at: half), Paint.white, radius: 0.16)

        let plane = try s.require(
            Surface.plane(origin: SIMD3(8, 0, 0), normal: SIMD3(1, 1, 3)), "plane")
        let uv = try s.require(plane.parametersOf(point: plane.point(atU: 1, v: 2)), "uv")
        s.expect(plane.isPlanar(), "a planar surface")
        let frame = try s.require(plane.planarPlane(), "plane of the surface")
        try s.add(
            plane.trimmed(u1: -2, u2: 2, v1: -2, v2: 2), Paint.translucent(Paint.purple, 0.4),
            "plane patch")
        s.marker(plane.point(atU: uv.u, v: uv.v), Paint.red, radius: 0.16)

        let axes = Axis2Placement(
            origin: frame.origin, normal: frame.normal, xDirection: frame.xDirection)
        axes.setXDirection(SIMD3(1, -1, 0))
        axes.setDirection(axes.mainDirection)
        try s.arrow(axes.location, axes.location + axes.xDirection * 1.5, Paint.red)
        try s.arrow(axes.location, axes.location + axes.yDirection * 1.5, Paint.green)
        try s.arrow(axes.location, axes.location + axes.mainDirection * 1.5, Paint.blue)

        let line = try s.require(
            Curve3D.polynomialInterpolation(
                degree: 3,
                points: [SIMD3(0, 8, 0), SIMD3(1, 10, 0), SIMD3(3, 7, 0), SIMD3(4, 9, 0)],
                parameters: [0, 0.3, 0.7, 1]),
            "polynomial through four points")
        try s.add(line, Paint.orange, "polynomial")
        let along = try s.require(
            Curve3D.segment(from: SIMD3(0, 4, 0), to: SIMD3(6, 4, 0)), "3D line")
        let same = try s.require(
            along.checkSameParameter(
                curve2D: flat,
                surface: try s.require(
                    Surface.plane(origin: .zero, normal: SIMD3(0, 0, 1)), "support")),
            "same parameter check")
        s.expect(same.isSameParameter, "the 2D and 3D lines to share a parameterisation")
        s.note(
            "curve parameter \(s.num(parameter, "t")), 2D \(s.num(half, "t2")), surface "
                + "(\(s.num(uv.u, "u")), \(s.num(uv.v, "v"))); same parameter "
                + "\(same.isSameParameter) within \(s.num(same.toleranceReached, "tolerance"))")
    }
}
