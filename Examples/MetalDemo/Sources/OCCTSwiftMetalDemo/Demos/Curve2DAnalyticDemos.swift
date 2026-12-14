// Curve2DAnalyticDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Curve2D-Analytic-Types.md: the property views of circles, ellipses,
// hyperbolas, parabolas, lines and offset curves, and B-spline and Bezier editing.

import Foundation
import OCCTSwift
import simd

@MainActor
enum Curve2DAnalyticDemos {
    static let all: [Demo] = [
        Demo(.curve2DAnalytic, "conicProperties", "Conic Properties", view: .top, conics),
        Demo(.curve2DAnalytic, "bsplineData", "B-Spline Knots and Local Values", view: .top, bspline),
        Demo(.curve2DAnalytic, "bezierEdits", "Bezier Editing", view: .top, bezier),
    ]

    /// Each conic with its focus and axis, then the same conic after a setter.
    private static func conics(_ s: DemoScene) throws {
        let circle = try s.require(Curve2D.circle(center: .zero, radius: 2), "circle")
        try s.add(circle, Paint.grey, "circle")
        let round = circle.circleProperties
        s.marker(round.center, Paint.yellow)
        try s.outline(
            [round.center, round.center + round.xAxis.direction * round.radius], Paint.yellow,
            closed: false)
        s.expect(round.setRadius(3), "a new radius")
        try s.add(circle, Paint.blue, "wider circle")

        let ellipse = try s.require(
            Curve2D.ellipse(center: SIMD2(9, 0), majorRadius: 3, minorRadius: 2), "ellipse")
        try s.add(ellipse, Paint.grey, "ellipse")
        let oval = ellipse.ellipseProperties
        s.marker(oval.focus1, Paint.yellow)
        s.expect(oval.setMajorRadius(4) && oval.setMinorRadius(1.5), "new radii")
        try s.add(ellipse, Paint.green, "flatter ellipse")

        let hyperbola = try s.require(
            Curve2D.hyperbola(center: SIMD2(0, 9), majorRadius: 2, minorRadius: 1), "hyperbola")
        try s.add(hyperbola.trimmed(from: -1.5, to: 1.5), Paint.orange, "hyperbola")
        let split = hyperbola.hyperbolaProperties
        s.marker(split.focus1, Paint.yellow)

        let parabola = try s.require(
            Curve2D.parabola(focus: SIMD2(9, 9), direction: SIMD2(1, 0), focalLength: 1),
            "parabola")
        try s.add(parabola.trimmed(from: -4, to: 4), Paint.grey, "parabola")
        let bowl = parabola.parabolaProperties
        s.marker(bowl.focus, Paint.yellow)
        s.expect(bowl.setFocal(2), "a new focal length")
        try s.add(parabola.trimmed(from: -4, to: 4), Paint.purple, "wider parabola")

        let line = try s.require(
            Curve2D.line(through: SIMD2(15, 0), direction: SIMD2(0, 1)), "line")
        let straight = line.lineProperties
        s.expect(
            straight.setLocation(SIMD2(16, 0)) && straight.setDirection(SIMD2(1, 2)),
            "a moved line")
        try s.add(line.trimmed(from: -2, to: 6), Paint.red, "line")
        let probe = SIMD2<Double>(19, 1)
        s.marker(probe, Paint.white)
        let raw = straight.lin2d

        let shifted = try s.require(circle.offset(by: 1), "offset circle")
        let offset = shifted.offsetProperties
        s.expect(offset.basisCurve != nil, "a basis curve")
        try s.add(shifted, Paint.cyan, "offset circle")
        s.expect(offset.setOffset(1.8), "a new offset")
        try s.add(shifted, Paint.magenta, "wider offset")
        s.note(
            "eccentricities: circle \(s.num(round.eccentricity, "circle")), ellipse "
                + "\(s.num(oval.eccentricity, "ellipse")), hyperbola "
                + "\(s.num(split.eccentricity, "hyperbola")), parabola "
                + "\(s.num(bowl.eccentricity, "parabola")); focal \(s.num(oval.focal, "focal")), "
                + "\(s.num(split.focal, "focal")), parameter \(s.num(bowl.parameter, "p")); "
                + "radii \(s.num(split.majorRadius, "a")) x \(s.num(split.minorRadius, "b")), "
                + "\(s.num(oval.majorRadius, "a2")) x \(s.num(oval.minorRadius, "b2")); line at "
                + "\(raw.location) along \(straight.direction) from \(straight.location), "
                + "\(s.num(straight.distance(to: probe), "distance")) from the probe; offset "
                + s.num(offset.offset, "offset"))
    }

    private static func bspline(_ s: DemoScene) throws {
        let poles: [SIMD2<Double>] = [
            SIMD2(0, 0), SIMD2(1, 3), SIMD2(3, -1), SIMD2(5, 3), SIMD2(7, 0), SIMD2(9, 2),
        ]
        let curve = try s.require(
            Curve2D.bspline(
                poles: poles, knots: [0, 1, 2, 3], multiplicities: [4, 1, 1, 4], degree: 3),
            "bspline")
        try s.add(curve, Paint.blue, "curve")
        try s.outline(curve.bsplinePoles, Paint.grey, closed: false)
        for i in curve.bsplineFirstUKnotIndex...curve.bsplineLastUKnotIndex {
            s.marker(curve.point(at: curve.bsplineKnot(index: i)), Paint.yellow, radius: 0.12)
        }
        let span = curve.bsplineLocateU(u: 1.5, paramTol: 1e-9)
        let value = curve.bsplineLocalD0(u: 1.5, fromK1: span.i1, toK2: span.i2)
        let d1 = curve.bsplineLocalD1(u: 1.5, fromK1: span.i1, toK2: span.i2)
        let d2 = curve.bsplineLocalD2(u: 1.5, fromK1: span.i1, toK2: span.i2)
        let d3 = curve.bsplineLocalD3(u: 1.5, fromK1: span.i1, toK2: span.i2)
        let dn = curve.bsplineLocalDN(u: 1.5, fromK1: span.i1, toK2: span.i2, n: 1)
        let local = curve.bsplineLocalValue(u: 1.5, fromK1: span.i1, toK2: span.i2)
        s.marker(value, Paint.red, radius: 0.18)
        try s.outline([d1.point, d1.point + d1.v1 * 0.3], Paint.red, closed: false)
        try s.outline([d2.point, d2.point + d2.v2 * 0.2], Paint.green, closed: false)
        s.marker(curve.bsplineStartPoint, Paint.green, radius: 0.15)
        s.marker(curve.bsplineEndPoint, Paint.green, radius: 0.15)
        s.expect(
            simd_length(value - local) < 1e-9 && simd_length(dn - d1.v1) < 1e-9
                && simd_length(d3.point - value) < 1e-9,
            "the local evaluations to agree")
        s.note(
            "span \(span.i1)...\(span.i2), multiplicities \(curve.bsplineMultiplicities) "
                + "(first \(curve.bsplineMultiplicity(index: curve.bsplineFirstUKnotIndex))), "
                + "knot distribution \(curve.bsplineKnotDistribution), closed "
                + "\(curve.bsplineIsClosed), periodic \(curve.bsplineIsPeriodic), continuity "
                + "\(curve.bsplineContinuity), C2 \(curve.bsplineIsCN(2))")
    }

    private static func bezier(_ s: DemoScene) throws {
        let curve = try s.require(
            Curve2D.bezier(poles: [SIMD2(0, 0), SIMD2(2, 4), SIMD2(6, 4), SIMD2(8, 0)]),
            "bezier")
        try s.add(curve, Paint.blue, "original")
        try s.outline(curve.bezierPoles, Paint.grey, closed: false)
        s.expect(curve.bezierIncreaseDegree(5), "a higher degree")
        let raised = curve.bezierPoles
        for p in raised { s.marker(p, Paint.yellow, radius: 0.12) }
        s.expect(curve.bezierInsertPoleAfter(2, point: SIMD2(4, -3)), "a new pole")
        try s.add(curve, Paint.green, "with a new pole")
        s.expect(curve.bezierRemovePole(3), "the pole removed again")
        let part = try s.require(
            Curve2D.bezier(poles: [SIMD2(10, 0), SIMD2(12, 4), SIMD2(16, 4), SIMD2(18, 0)]),
            "second bezier")
        try s.add(part, Paint.grey, "before segmenting")
        s.expect(part.bezierSegment(u1: 0.2, u2: 0.6), "a segment")
        try s.add(part, Paint.red, "segment")
        s.expect(part.bezierReverse(), "a reversed curve")
        s.marker(part.bezierStartPoint, Paint.white)
        s.marker(part.bezierEndPoint, Paint.cyan)
        s.note("degree raised to \(raised.count - 1), then edited; a segment of 0.2...0.6")
    }
}
