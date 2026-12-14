// Curve2DAnalysisDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Curve2D-Analysis.md: curvature, special points, intersections, extrema,
// projection, fair curves and analytic intersections.

import Foundation
import OCCTSwift
import simd

@MainActor
enum Curve2DAnalysisDemos {
    static let all: [Demo] = [
        Demo(.curve2DAnalysis, "curvature", "Curvature and Special Points", view: .top, curvature),
        Demo(.curve2DAnalysis, "intersections", "Intersections", view: .top, intersections),
        Demo(.curve2DAnalysis, "extrema", "Extrema and Projection", view: .top, extrema),
        Demo(.curve2DAnalysis, "fairCurves", "Fair Curves", view: .top, fairCurves),
        Demo(.curve2DAnalysis, "fitting", "Fitting and Construction", view: .top, fitting),
    ]

    private static func wave(_ s: DemoScene) throws -> Curve2D {
        try s.require(
            Curve2D.interpolate(through: [
                SIMD2(0, 0), SIMD2(2, 3), SIMD2(4, 0), SIMD2(6, -3), SIMD2(8, 0), SIMD2(10, 1),
            ]), "wave")
    }

    private static func curvature(_ s: DemoScene) throws {
        let curve = try wave(s)
        try s.add(curve, Paint.white, "curve")
        let domain = curve.domain
        for i in 0...40 {
            let u = domain.lowerBound + (domain.upperBound - domain.lowerBound) * Double(i) / 40
            guard let k = curve.curvature(at: u), let n = curve.normal(at: u) else { continue }
            let p = curve.point(at: u)
            try s.outline([p, p + n * k * 0.8], Paint.blue, closed: false)
        }
        let inflections = curve.inflectionPoints()
        for u in inflections { s.marker(curve.point(at: u), Paint.yellow, radius: 0.2) }
        let extrema = curve.curvatureExtrema()
        let all = curve.allSpecialPoints()
        let detailed = curve.curvatureExtremaDetailed()
        for special in detailed {
            let color = special.type == .curvatureMaximum ? Paint.red : Paint.orange
            s.marker(curve.point(at: special.parameter), color, radius: 0.15)
        }
        let turning = curve.inflectionPointsDetailed()
        let u = domain.lowerBound + (domain.upperBound - domain.lowerBound) * 0.2
        let centre = try s.require(curve.centerOfCurvature(at: u), "centre of curvature")
        let tangent = try s.require(curve.tangentDirection(at: u), "tangent")
        s.marker(centre, Paint.green, radius: 0.2)
        try s.outline([curve.point(at: u), curve.point(at: u) + tangent], Paint.green)
        let box = try s.require(curve.boundingBox, "bounding box")
        try s.outline(
            [box.min, SIMD2(box.max.x, box.min.y), box.max, SIMD2(box.min.x, box.max.y)],
            Paint.grey)
        s.expect(!inflections.isEmpty && !extrema.isEmpty, "inflections and curvature extrema")
        s.note(
            "\(inflections.count) inflections, \(extrema.count) curvature extrema, \(all.count) "
                + "special points (\(detailed.count) detailed extrema, \(turning.count) "
                + "detailed inflections); \(curve.continuityClass)")
        let kinds = detailed.map {
            "\($0.type) at \(s.num($0.parameter, "parameter"))"
        }
        s.note("extrema: \(kinds.joined(separator: ", "))")
    }

    private static func intersections(_ s: DemoScene) throws {
        let curve = try wave(s)
        let line = try s.require(
            Curve2D.segment(from: SIMD2(0, 0.5), to: SIMD2(10, 0.5)), "line")
        try s.add(curve, Paint.white, "curve")
        try s.add(line, Paint.blue, "line")
        let hits = curve.intersections(with: line)
        for hit in hits { s.marker(hit.point, Paint.yellow, radius: 0.18) }
        let loop = try s.require(
            Curve2D.interpolate(through: [
                SIMD2(0, -9), SIMD2(5, -6), SIMD2(3, -4), SIMD2(1, -6), SIMD2(6, -9),
            ]), "self-crossing curve")
        try s.add(loop, Paint.green, "loop")
        let crossings = loop.selfIntersections()
        for hit in crossings { s.marker(hit.point, Paint.red, radius: 0.18) }

        let centre = SIMD2<Double>(15, 0)
        try s.add(Curve2D.circle(center: centre, radius: 2), Paint.grey, "circle")
        try s.add(
            Curve2D.circle(center: centre + SIMD2(2.5, 0), radius: 1.5), Paint.grey, "circle 2")
        let circles = IntAna2d.intersectCircles(
            center1: centre, radius1: 2, center2: centre + SIMD2(2.5, 0), radius2: 1.5)
        let lineCircle = IntAna2d.intersectLineCircle(
            linePoint: centre, lineDir: SIMD2(1, 1), circleCenter: centre, circleRadius: 2)
        let lines = IntAna2d.intersectLines(
            line1Point: centre + SIMD2(0, -5), line1Dir: SIMD2(1, 1),
            line2Point: centre + SIMD2(0, -3), line2Dir: SIMD2(1, -1))
        try s.outline(
            [centre + SIMD2(-3, -3), centre + SIMD2(3, 3)], Paint.grey, closed: false)
        try s.outline(
            [centre + SIMD2(-1, -6), centre + SIMD2(3, -2)], Paint.grey, closed: false)
        try s.outline(
            [centre + SIMD2(-1, -2), centre + SIMD2(3, -6)], Paint.grey, closed: false)
        for hit in circles + lineCircle + lines {
            s.marker(hit.point, Paint.magenta, radius: 0.15)
        }
        s.expect(
            hits.count >= 2 && circles.count == 2 && lineCircle.count == 2 && lines.count == 1,
            "intersections of every pair")
        s.note(
            "\(hits.count) curve-line hits, \(crossings.count) self-intersections, "
                + "\(circles.count) circle-circle, \(lineCircle.count) line-circle, "
                + "\(lines.count) line-line")
    }

    private static func extrema(_ s: DemoScene) throws {
        let curve = try wave(s)
        let circle = try s.require(Curve2D.circle(center: SIMD2(5, 6), radius: 1.5), "circle")
        try s.add(curve, Paint.white, "curve")
        try s.add(circle, Paint.blue, "circle")
        let nearest = try s.require(curve.minDistance(to: circle), "minimum distance")
        try s.outline([nearest.pointOnCurve1, nearest.pointOnCurve2], Paint.red, closed: false)
        let all = curve.allExtrema(with: circle)
        let probe = SIMD2<Double>(3, -4)
        s.marker(probe, Paint.yellow, radius: 0.18)
        let projection = try s.require(curve.project(point: probe), "projection")
        try s.outline([probe, projection.point], Paint.yellow, closed: false)
        let every = curve.allProjections(of: probe)
        for p in every { s.marker(p.point, Paint.yellow, radius: 0.1) }
        let point = try s.require(Point2D(x: 9, y: 4), "point")
        let onCurve = try s.require(curve.project(point), "point projection")
        s.marker(point.position, Paint.green, radius: 0.18)
        try s.outline(
            [point.position, curve.point(at: onCurve.parameter)], Paint.green, closed: false)
        let at = try s.require(curve.pointAt(curve.domain.lowerBound), "point at parameter")
        s.marker(at.position, Paint.cyan, radius: 0.18)

        let lines = Extrema2d.distanceBetweenLines(
            line1Point: .zero, line1Dir: SIMD2(1, 0), line2Point: SIMD2(0, 2),
            line2Dir: SIMD2(1, 0))
        let lineCircle = Extrema2d.distanceBetweenLineAndCircle(
            linePoint: SIMD2(0, 10), lineDir: SIMD2(1, 0), circleCenter: SIMD2(5, 6),
            circleRadius: 1.5)
        let toCircle = Extrema2d.distanceFromPointToCircle(
            point: probe, circleCenter: SIMD2(5, 6), circleRadius: 1.5)
        let toLine = Extrema2d.distanceFromPointToLine(
            point: probe, linePoint: SIMD2(0, 10), lineDir: SIMD2(1, 0))
        let curves = Extrema2d.distanceBetweenCurves(
            curve, first1: curve.domain.lowerBound, last1: curve.domain.upperBound, circle,
            first2: circle.domain.lowerBound, last2: circle.domain.upperBound)
        for result in lineCircle + toCircle + toLine + curves {
            try s.outline([result.point1, result.point2], Paint.grey, closed: false)
        }
        let local = curve.locateExtremaCC(
            other: circle, seedU: nearest.parameter1, seedV: nearest.parameter2)
        let grid = curve.evaluateGrid([0, 1, 2, 3])
        let tangents = curve.evaluateGridD1([0, 1, 2, 3])
        for p in grid { s.marker(p, Paint.magenta, radius: 0.1) }
        s.expect(local.isDone && lines.isParallel && !curves.isEmpty, "the local extremum")
        s.note(
            "nearest \(s.num(nearest.distance, "distance")) of \(all.count) extrema, projection "
                + "\(s.num(projection.distance, "projection")) of \(every.count); parallel lines "
                + "\(s.num(lines.results.first?.distance, "lines")) apart; "
                + "\(tangents.count) grid tangents")
    }

    private static func fairCurves(_ s: DemoScene) throws {
        let p1 = SIMD2<Double>(0, 0), p2 = SIMD2<Double>(10, 0)
        for (i, angle) in [0.3, 0.8, 1.3].enumerated() {
            let batten = try s.require(
                Curve2D.fairCurveBatten(
                    p1: p1, p2: p2, height: 0.1, angle1: angle, angle2: angle), "batten")
            try s.add(batten.curve, Paint.series(i), "batten \(i)")
            let fair = try s.require(
                Curve2D.fairCurveMinimalVariation(
                    p1: p1, p2: p2, height: 0.1, angle1: angle, angle2: -angle),
                "minimal variation")
            try s.add(fair.curve, Paint.series(i), offset: SIMD2(12, 0), "minimal variation \(i)")
        }
        s.marker(p1, Paint.white)
        s.marker(p2, Paint.white)
        s.note("3 battens and 3 minimal-variation curves between two points")
    }

    private static func fitting(_ s: DemoScene) throws {
        let points: [SIMD2<Double>] = (0...8).map { SIMD2(Double($0), sin(Double($0))) }
        for p in points { s.marker(p, Paint.white, radius: 0.08) }
        let approx = try s.require(Curve2D.approximate(points: points), "approximation")
        try s.add(approx, Paint.blue, "approximation")
        let pinned = try s.require(
            Curve2D.interpolate(
                points: points, startTangent: SIMD2(1, 1), endTangent: SIMD2(1, 1)),
            "interpolation")
        try s.add(pinned, Paint.green, offset: SIMD2(0, 3), "interpolation")
        let ring: [SIMD2<Double>] = [SIMD2(12, 0), SIMD2(14, 2), SIMD2(16, 0), SIMD2(14, -2)]
        let periodic = try s.require(Curve2D.interpolatePeriodic(points: ring), "periodic")
        try s.add(periodic, Paint.yellow, "periodic")

        let built: [(String, Curve2D?)] = [
            ("circle", Curve2D.circleFromCenterRadius(center: SIMD2(2, -5), radius: 1.5)),
            (
                "circle through 3",
                Curve2D.circleThrough3Points(SIMD2(5, -5), SIMD2(7, -3.5), SIMD2(9, -5))
            ),
            (
                "line",
                Curve2D.lineFrom2Points(SIMD2(10, -6), SIMD2(12, -4))?.trimmed(from: 0, to: 3)
            ),
            (
                "line by equation",
                Curve2D.lineFromEquation(a: 0, b: 1, c: 7)?.trimmed(from: -10, to: 0)
            ),
            (
                "ellipse",
                Curve2D.ellipseFromCenterDir(
                    center: SIMD2(2, -10), direction: SIMD2(1, 1), majorRadius: 2,
                    minorRadius: 1)
            ),
            (
                "hyperbola",
                Curve2D.hyperbolaFromCenterDir(
                    center: SIMD2(7, -10), direction: SIMD2(1, 0), majorRadius: 1,
                    minorRadius: 1)?.trimmed(from: -1.5, to: 1.5)
            ),
            (
                "parabola",
                Curve2D.parabolaFromCenterDir(
                    center: SIMD2(12, -10), direction: SIMD2(0, 1), focal: 0.5)?
                    .trimmed(from: -2, to: 2)
            ),
        ]
        for (i, entry) in built.enumerated() {
            try s.add(s.require(entry.1, entry.0), Paint.series(i), entry.0)
        }
        let serialized = try s.require(Curve2D.serializeCurves([approx, periodic]), "text")
        let restored = try s.require(Curve2D.deserializeCurves(serialized), "curves back")
        let pieces = approx.splitAtContinuity(continuity: 2)
        s.expect(restored.count == 2, "two curves back from text")

        // A spline that is nearly straight is recognised as a line and rebuilt as one.
        let nearly = try s.require(
            Curve2D.interpolate(through: (0...4).map { SIMD2(Double($0) * 2, -14) }), "straight")
        let linear = try s.require(nearly.isLinear(tolerance: 1e-4), "linearity")
        let domain = nearly.domain
        let line = try s.require(
            nearly.convertToLine(first: domain.lowerBound, last: domain.upperBound), "line")
        try s.add(
            line.line.trimmed(from: line.newFirst, to: line.newLast), Paint.red, "line found")
        let part = try s.require(
            approx.approximatedInRange(
                first: approx.domain.lowerBound, last: approx.domain.upperBound / 2), "half")
        try s.add(part, Paint.orange, offset: SIMD2(0, -2), "approximated half")
        let poles = part.poleCount ?? 0
        let simplified = part.simplifyBSpline(tolerance: 0.01)
        s.note(
            "linear \(linear.isLinear) to \(s.num(linear.deviation, "deviation", digits: 6)); "
                + "half has \(poles) poles, simplified \(simplified) to \(part.poleCount ?? 0)")
        s.note(
            "arc length \(s.num(approx.arcLength(from: 0, to: approx.domain.upperBound), "arc")), "
                + "\(restored.count) curves round-tripped, \(pieces.count) C2 pieces")
    }
}
