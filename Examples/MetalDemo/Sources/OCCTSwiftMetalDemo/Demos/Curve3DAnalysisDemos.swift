// Curve3DAnalysisDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Curve3D-Analysis.md and CurveAdaptors.md: local properties, extrema,
// projection, continuity, discretisation and the wire and edge adaptors.

import Foundation
import OCCTSwift
import simd

@MainActor
enum Curve3DAnalysisDemos {
    static let all: [Demo] = [
        Demo(.curve3DAnalysis, "frames", "Curvature and Frames", frames),
        Demo(.curve3DAnalysis, "extrema", "Extrema Between Curves", extrema),
        Demo(.curve3DAnalysis, "surfaces", "Curves and Surfaces", surfaces),
        Demo(.curve3DAnalysis, "continuity", "Continuity at Joins", continuity),
        Demo(.curve3DAnalysis, "sampling", "Discretisation and Arc Length", sampling),
        Demo(.curve3DAnalysis, "adaptors", "Wire and Edge Adaptors", adaptors),
        Demo(.curve3DAnalysis, "construction", "Constructed Curves", construction),
    ]

    private static func wave(_ s: DemoScene, offset: SIMD3<Double> = .zero) throws -> Curve3D {
        try s.require(
            Curve3D.interpolate(
                points: [
                    SIMD3(0, 0, 0), SIMD3(2, 3, 1), SIMD3(4, 0, 2), SIMD3(6, -3, 1),
                    SIMD3(8, 0, 0),
                ].map { $0 + offset }), "wave")
    }

    private static func frames(_ s: DemoScene) throws {
        let curve = try wave(s)
        try s.add(curve, Paint.white, "curve")
        let domain = curve.domain
        var samples = 0
        for i in 1...10 {
            let u = domain.lowerBound + (domain.upperBound - domain.lowerBound) * Double(i) / 11
            guard let t = curve.tangentDirection(at: u), let n = curve.normal(at: u),
                let k = curve.curvature(at: u)
            else { continue }
            let p = curve.point(at: u)
            try s.arrow(p, p + t, Paint.red)
            try s.arrow(p, p + n * k, Paint.green)
            samples += 1
        }
        let u = domain.lowerBound + (domain.upperBound - domain.lowerBound) * 0.2
        let centre = try s.require(curve.centerOfCurvature(at: u), "centre of curvature")
        s.marker(centre, Paint.yellow, radius: 0.2)
        let torsion = try s.require(curve.torsion(at: u), "torsion")
        let d1 = curve.d1(at: u)
        let d2 = curve.d2(at: u)
        let box = try s.require(curve.boundingBox, "bounding box")
        let flat = try s.require(
            Curve3D.circle(center: SIMD3(4, 0, -3), normal: SIMD3(0, 1, 1), radius: 2), "circle")
        try s.add(flat, Paint.blue, "planar circle")
        let normal = try s.require(flat.planeNormal(), "plane normal")
        try s.arrow(SIMD3(4, 0, -3), SIMD3(4, 0, -3) + normal * 2, Paint.blue)
        s.expect(samples > 5 && curve.planeNormal(tolerance: 1e-6) == nil, "a twisted curve")
        s.note(
            "\(samples) frames, torsion \(s.num(torsion, "torsion")), speed "
                + "\(s.num(simd_length(d1.tangent), "speed")), acceleration "
                + "\(s.num(simd_length(d2.d2), "acceleration")), height "
                + s.num(box.max.z - box.min.z, "height"))
    }

    private static func extrema(_ s: DemoScene) throws {
        let first = try wave(s)
        let second = try wave(s, offset: SIMD3(0, 0, 5))
        let tilted = try s.require(
            second.rotated(around: SIMD3(4, 0, 5), direction: SIMD3(0, 0, 1), angle: 1.2),
            "tilted copy")
        try s.add(first, Paint.white, "first")
        try s.add(tilted, Paint.blue, "second")
        let results = first.extrema(with: tilted)
        for result in results {
            try s.line([result.point1, result.point2], Paint.yellow, "extremum")
        }
        let distance = try s.require(first.minDistance(to: tilted), "minimum distance")
        let report = first.extremaCC(other: tilted)
        var pairs = 0
        for index in 1...max(report.count, 1) where report.count > 0 {
            let pair = first.extremaCCPoint(other: tilted, index: index)
            s.marker(pair.point1, Paint.red, radius: 0.12)
            s.marker(pair.point2, Paint.red, radius: 0.12)
            pairs += 1
        }
        // A local search from a seed, on a circle and a skew line beside it.
        let ring = try s.require(
            Curve3D.circle(center: SIMD3(14, 0, 0), normal: SIMD3(0, 0, 1), radius: 2), "ring")
        let rail = try s.require(
            Curve3D.line(through: SIMD3(18, 0, 2), direction: SIMD3(0, 1, 0)), "rail")
        try s.add(ring, Paint.white, "ring")
        try s.add(rail.trimmed(from: -4, to: 4), Paint.blue, "rail")
        let local = ring.locateExtremaCC(
            range1: 0...(2 * .pi), other: rail, range2: -10...10, seedU: 0, seedV: 0)
        try s.line([local.point1, local.point2], Paint.magenta, "local extremum")
        let probe = SIMD3<Double>(3, 6, 0)
        s.marker(probe, Paint.green, radius: 0.2)
        let projection = first.projectPoint(probe)
        try s.line([probe, projection.point], Paint.green, "projection")
        let all = first.extrema(from: probe)
        for hit in all { s.marker(hit.point, Paint.green, radius: 0.12) }
        let ranged = first.extrema(
            from: probe, uMin: first.domain.lowerBound, uMax: first.domain.upperBound)
        let nearest = try s.require(first.minimumDistance(from: probe), "distance from probe")
        let parameter = try s.require(first.nearestParameter(to: probe), "nearest parameter")
        s.marker(first.point(at: parameter), Paint.cyan, radius: 0.18)
        let square = first.extremaCCPoint(other: tilted, index: 1).squareDistance
        s.note(
            "first pair squared distance \(s.num(square, "square")), parallel \(report.isParallel);"
                + " probe projects at \(s.num(projection.parameter, "parameter")), "
                + "\(s.num(projection.distance, "distance")) away")
        s.expect(report.isDone, "the curve to curve search")
        s.expect(local.isDone, "the local search")
        s.note(
            "curves \(s.num(distance, "distance")) apart, \(results.count) extrema, \(pairs) "
                + "pairs; point \(s.num(nearest, "nearest")) away (distance "
                + "\(s.num(first.distance(to: probe), "distance to"))), \(all.count) and "
                + "\(ranged.count) point extrema")
    }

    private static func surfaces(_ s: DemoScene) throws {
        let curve = try wave(s)
        let ball = try s.require(
            Surface.sphere(center: SIMD3(4, 0, 0), radius: 2.5), "sphere")
        try s.add(curve, Paint.white, "curve")
        try s.add(ball, Paint.translucent(Paint.blue, 0.4), "sphere")
        let hits = curve.intersections(with: ball)
        for hit in hits { s.marker(hit.point, Paint.yellow, radius: 0.2) }
        let plane = try s.require(
            Surface.plane(origin: SIMD3(0, 0, -4), normal: SIMD3(0, 0, 1)), "plane")
        try s.add(
            plane.trimmed(u1: -1, u2: 9, v1: -4, v2: 4), Paint.translucent(Paint.grey, 0.4),
            "plane")
        let onPlane = try s.require(
            curve.projectedOnPlane(
                origin: SIMD3(0, 0, -4), normal: SIMD3(0, 0, 1), direction: SIMD3(0, 0, 1)),
            "projected on a plane")
        try s.add(onPlane, Paint.green, "projection on the plane")
        let onBall: Curve3D = try s.require(
            curve.projectOnSurface(ball, range: curve.domain), "projected on the sphere")
        try s.add(onBall, Paint.orange, "projection on the sphere")
        let distance = try s.require(curve.minDistance(to: plane), "distance to the plane")
        let report = curve.extremaCS(surface: plane)
        let line = try s.require(
            Curve3D.segment(from: SIMD3(12, 0, 2), to: SIMD3(16, 0, 3)), "line")
        try s.add(line, Paint.white, "line")
        let other = try s.require(
            Surface.sphere(center: SIMD3(14, 0, -2), radius: 1.5), "second sphere")
        try s.add(other, Paint.translucent(Paint.purple, 0.4), "second sphere")
        let found = line.extremaCS(surface: other)
        var drawn = 0
        for index in 1...max(found.count, 1) where found.count > 0 {
            let pair = line.extremaCSPoint(surface: other, index: index)
            try s.line([pair.point1, pair.point2], Paint.red, "curve to surface")
            drawn += 1
        }
        s.expect(!hits.isEmpty && report.isDone && drawn > 0, "hits and extrema")
        s.note(
            "\(hits.count) sphere hits, \(s.num(distance, "distance")) above the plane, "
                + "\(drawn) curve-surface extrema")
    }

    private static func continuity(_ s: DemoScene) throws {
        let first = try s.require(
            Curve3D.arcOfCircle(start: SIMD3(0, 0, 0), interior: SIMD3(2, 2, 0),
                end: SIMD3(4, 0, 0)),
            "arc")
        let joins: [(String, Curve3D?)] = [
            (
                "tangent line",
                Curve3D.segment(from: SIMD3(4, 0, 0), to: SIMD3(4, -3, 0))
            ),
            (
                "kinked line",
                Curve3D.segment(from: SIMD3(4, 0, 0), to: SIMD3(7, -2, 0))
            ),
        ]
        try s.add(first, Paint.white, "arc")
        var orders: [String] = []
        for (i, join) in joins.enumerated() {
            let next = try s.require(join.1, join.0)
            try s.add(next, Paint.series(i), join.0)
            let report = try s.require(
                first.continuityWith(
                    next, u1: first.domain.upperBound, u2: next.domain.lowerBound, order: .g1),
                "continuity report")
            let checks = [report.isC0, report.isC1, report.isG1, report.isG2].map {
                $0.map { "\($0)" } ?? "-"
            }
            // A negative angle is one the analysis could not measure, as at the kink.
            func angle(_ value: Double) -> String {
                value < 0 ? "not measured" : s.num(value, "angle", digits: 4)
            }
            orders.append("\(join.0): \(report.order), G1 angle \(angle(report.g1Angle))")
            let smooth = try s.require(
                first.continuityWith(
                    next, u1: first.domain.upperBound, u2: next.domain.lowerBound, order: .c1),
                "first order report")
            orders.append(
                "C0 C1 G1 G2 \(checks.joined(separator: " ")), gap "
                    + "\(s.num(smooth.c0Value, "gap", digits: 4)), C1 angle "
                    + angle(smooth.c1Angle))
        }
        s.marker(SIMD3(4, 0, 0), Paint.yellow, radius: 0.15)
        s.note(orders.joined(separator: "; "))
    }

    private static func sampling(_ s: DemoScene) throws {
        let curve = try wave(s)
        let adaptive = curve.drawAdaptive(angularDeflection: 0.2, chordalDeflection: 0.02)
        let uniform = curve.drawUniform(pointCount: 20)
        let deflected = curve.drawDeflection(deflection: 0.05)
        let quasi = curve.quasiUniformDeflectionPoints(deflection: 0.05)
        let domain = curve.domain
        let ranged = curve.samplePoints(
            first: domain.lowerBound, last: domain.upperBound, maxPoints: 30)
        for (i, points) in [adaptive, uniform, deflected, quasi, ranged].enumerated() {
            let shifted = points.map { $0 + SIMD3(0, Double(i) * 7, 0) }
            try s.line(shifted, Paint.series(i), "polyline \(i)")
            for p in shifted { s.marker(p, Paint.white, radius: 0.07) }
        }
        let parameters = curve.quasiUniformParameters(count: 12)
        for u in parameters { s.marker(curve.point(at: u), Paint.yellow, radius: 0.15) }
        let total = curve.totalArcLength
        let half = curve.parameterAtLength(total / 2)
        s.marker(curve.point(at: half), Paint.red, radius: 0.25)
        let between = curve.arcLengthBetween(domain.lowerBound, half)
        let grid = curve.evaluateGrid(parameters)
        let tangents = curve.evaluateGridD1(parameters)
        let checked = curve.validateRange(
            first: domain.lowerBound - 1, last: domain.upperBound + 1)
        s.expect(abs(between - total / 2) < 1e-6, "half the length at the half parameter")
        s.note(
            "length \(s.num(total, "length")) (\(s.num(curve.arcLength(from: domain.lowerBound, to: domain.upperBound), "arc"))), "
                + "\(adaptive.count)/\(uniform.count)/\(deflected.count)/\(quasi.count) points, "
                + "\(grid.count) grid points, \(tangents.count) tangents, range adjusted "
                + "\(checked.wasAdjusted)")
    }

    private static func adaptors(_ s: DemoScene) throws {
        let wire = try s.require(
            Wire.path([
                SIMD3(0, 0, 0), SIMD3(4, 0, 0), SIMD3(4, 3, 0), SIMD3(8, 3, 2),
            ]), "path")
        let curve = try s.require(WireCurve(wire), "wire curve")
        try s.line(curve.points(count: 60), Paint.white, "wire")
        for p in curve.points(spacing: 1) { s.marker(p, Paint.yellow, radius: 0.1) }
        let length = curve.length
        let range = curve.parameterRange
        let middle = try s.require(curve.point(atAbscissa: length / 2), "middle")
        let tangent = try s.require(curve.tangent(atAbscissa: length / 2), "tangent")
        let parameter = try s.require(curve.parameter(atAbscissa: length / 2), "parameter")
        let at = try s.require(curve.point(atParameter: parameter), "point at parameter")
        let forward = try s.require(curve.tangent(atParameter: parameter), "tangent")
        s.marker(middle, Paint.red, radius: 0.25)
        try s.arrow(at, at + tangent * 2, Paint.green)

        let rim = try s.require(
            Shape.cylinder(radius: 2, height: 2)?.translated(by: SIMD3(12, 0, 0))?
                .edges().first { $0.isCircle }, "rim")
        let edge = try s.require(EdgeCurve(rim), "edge curve")
        try s.line(edge.points(count: 60), Paint.cyan, "edge")
        for p in edge.points(spacing: 1.5) { s.marker(p, Paint.yellow, radius: 0.1) }
        let edgeMiddle = try s.require(edge.point(atAbscissa: edge.length / 4), "quarter")
        s.marker(edgeMiddle, Paint.red, radius: 0.25)

        let scrambled: [(start: SIMD3<Double>, end: SIMD3<Double>)] = [
            (SIMD3(0, -6, 0), SIMD3(3, -6, 0)),
            (SIMD3(6, -4, 0), SIMD3(3, -6, 0)),
            (SIMD3(6, -4, 0), SIMD3(8, -6, 0)),
        ]
        let order = try s.require(WireOrder.analyze(edges: scrambled), "wire order")
        let fromWire = try s.require(WireOrder.analyze(wire: wire), "wire order of a wire")
        for (position, ordered) in order.orderedEdges.enumerated() {
            let edge = scrambled[ordered.originalIndex]
            try s.line([edge.start, edge.end], Paint.series(position), "ordered edge")
        }
        s.note(
            "length \(s.num(length, "length")), range \(s.num(range.first, "a"))..."
                + "\(s.num(range.last, "b")), tangent \(s.num(simd_length(forward), "unit")); "
                + "3 edges \(order.status), path \(fromWire.status)")
    }

    private static func construction(_ s: DemoScene) throws {
        let p1 = SIMD3<Double>(0, 0, 0), p2 = SIMD3<Double>(3, 2, 1), p3 = SIMD3<Double>(6, 0, 0)
        for p in [p1, p2, p3] { s.marker(p, Paint.white, radius: 0.15) }
        let z = SIMD3<Double>(0, 0, 1)
        let circle = try s.require(Curve3D.circleThrough3Points(p1, p2, p3), "circle")
        try s.add(circle, Paint.blue, "circle through 3")
        let direction = try s.require(Curve3D.directionFrom2Points(p1, p2), "direction")
        try s.arrow(p1, p1 + direction * 3, Paint.red)
        let built: [(String, Curve3D?)] = [
            (
                "circle",
                Curve3D.circleFromCenterNormal(center: SIMD3(12, 0, 0), normal: z, radius: 2)
            ),
            ("line", Curve3D.lineFrom2Points(p1, p3)?.trimmed(from: 0, to: 6)),
            (
                "ellipse",
                Curve3D.ellipseFromCenterNormal(
                    center: SIMD3(12, 6, 0), normal: z, majorRadius: 3, minorRadius: 1.5)
            ),
            (
                "hyperbola",
                Curve3D.hyperbolaFromCenterNormal(
                    center: SIMD3(0, 8, 0), normal: z, majorRadius: 1, minorRadius: 1)?
                    .trimmed(from: -1.5, to: 1.5)
            ),
            (
                "parabola",
                Curve3D.parabolaFromCenterNormal(center: SIMD3(6, 8, 0), normal: z, focal: 1)?
                    .trimmed(from: -3, to: 3)
            ),
        ]
        var curves: [Curve3D] = [circle]
        for (i, entry) in built.enumerated() {
            let curve = try s.require(entry.1, entry.0)
            curves.append(curve)
            try s.add(curve, Paint.series(i + 1), entry.0)
        }
        let text = try s.require(Curve3D.serializeCurves(curves), "serialised curves")
        let restored = try s.require(Curve3D.deserializeCurves(text), "curves back")
        for curve in restored.prefix(2) {
            try s.add(curve.translated(by: SIMD3(0, -8, 0)), Paint.grey, "restored curve")
        }
        try edits(s)
        let analytic = try s.require(circle.toAnalytical(), "analytic circle")
        s.expect(restored.count == curves.count, "every curve to come back")
        s.note(
            "\(curves.count) curves, \(text.count) characters, \(restored.count) restored, "
                + "analytic circle length \(s.num(analytic.length, "length"))")
    }

    /// Reversing, trimming and copying, with what a curve says about itself.
    private static func edits(_ s: DemoScene) throws {
        let segment = try s.require(
            Curve3D.segment(from: SIMD3(0, -16, 0), to: SIMD3(6, -16, 0)), "segment")
        let offsetCurve = try s.require(
            Curve3D.offset(basis: segment, offset: 1.5, dirX: 0, dirY: 0, dirZ: 1), "offset")
        let basis = try s.require(offsetCurve.offsetBasisCurve, "basis curve")
        try s.add(offsetCurve, Paint.orange, "offset curve")
        try s.add(basis, Paint.grey, "basis curve")

        let ring = try s.require(
            Curve3D.circle(center: SIMD3(10, -16, 0), normal: SIMD3(0, 0, 1), radius: 2), "ring")
        let arc = try s.require(ring.trimmed(u1: 0, u2: 4), "trimmed arc")
        let whole = try s.require(arc.trimmedBasis, "untrimmed curve")
        s.expect(arc.setTrim(u1: 1, u2: 5), "a new trim")
        let copy = try s.require(arc.copy(), "copy")
        s.expect(copy.reverse(), "a reversal")
        try s.add(arc, Paint.green, "arc")
        try s.add(whole, Paint.translucent(Paint.grey, 0.5), at: SIMD3(0, 0, -1), "whole circle")
        let start = copy.evalD0(at: copy.domain.lowerBound)
        s.marker(start, Paint.red, radius: 0.3)
        let tangent = copy.evalD1(at: copy.domain.lowerBound)
        try s.arrow(tangent.point, tangent.point + tangent.d1, Paint.red)

        let spline = try s.require(
            Curve3D.interpolate(
                points: [SIMD3(14, -16, 0), SIMD3(16, -14, 0), SIMD3(18, -17, 0),
                    SIMD3(20, -15, 0)]),
            "spline")
        s.expect(spline.bsplineReverse(), "a reversed spline")
        try s.add(spline, Paint.purple, "reversed spline")
        let range = spline.validateRange(first: -5, last: 500)
        let line = try s.require(
            Curve3D.line(through: SIMD3(0, -16, 0), direction: SIMD3(1, 0, 0)), "line")
        s.note(
            "segment closed \(segment.isClosedWithPrecision(0.01)), ring periodic "
                + "\(ring.isPeriodicSA), C2 \(spline.isCN(2)); range "
                + "\(s.num(range.first, "first"))...\(s.num(range.last, "last")) adjusted "
                + "\(range.wasAdjusted); parameter 1 reversed is "
                + "\(s.num(ring.reversedParameter(1), "parameter")); radius "
                + "\(s.num(ring.circleProperties.radius, "radius")), line along "
                + "\(line.lineProperties.direction) from \(line.lineProperties.location); "
                + "Bezier degree limit \(Curve3D.bezierMaxDegree)")
    }
}
