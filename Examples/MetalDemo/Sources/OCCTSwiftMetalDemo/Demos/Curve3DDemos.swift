// Curve3DDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Curve3D.md, Curve3D-Construction.md and Curve3D-Analytic-Types.md:
// construction, splines, operations, transforms and analytic property views.

import Foundation
import OCCTSwift
import simd

@MainActor
enum Curve3DDemos {
    static let all: [Demo] = [
        Demo(.curve3D, "conics", "Lines, Conics and Arcs", conics),
        Demo(.curve3D, "splines", "Bezier, B-Spline and Interpolation", splines),
        Demo(.curve3D, "special", "Helix, Sine Wave and Eval Bezier", special),
        Demo(.curve3D, "operations", "Trim, Split, Join and Approximate", operations),
        Demo(.curve3D, "transforms", "Transforms", transforms),
        Demo(.curve3D, "analytic", "Analytic Property Views", analytic),
        Demo(.curve3D, "bezierEdits", "Bezier and B-Spline Editing", bezierEdits),
    ]

    private static func conics(_ s: DemoScene) throws {
        let z = SIMD3<Double>(0, 0, 1)
        let curves: [(String, Curve3D?)] = [
            ("segment", Curve3D.segment(from: SIMD3(-2, -5, 0), to: SIMD3(12, -5, 2))),
            (
                "line",
                Curve3D.line(through: SIMD3(0, -7, 0), direction: SIMD3(1, 0, 0))?
                    .trimmed(from: -2, to: 12)
            ),
            ("circle", Curve3D.circle(center: .zero, normal: z, radius: 2)),
            (
                "arc through",
                Curve3D.arcOfCircle(
                    start: SIMD3(4, 0, 0), interior: SIMD3(6, 2, 1), end: SIMD3(8, 0, 0))
            ),
            (
                "arc",
                Curve3D.arc(through: SIMD3(4, -2, 0), SIMD3(6, -3, 0), SIMD3(8, -2, 0))
            ),
            (
                "ellipse",
                Curve3D.ellipse(center: SIMD3(12, 0, 0), normal: z, majorRadius: 3, minorRadius: 1)
            ),
            (
                "parabola",
                Curve3D.parabola(center: SIMD3(0, 8, 0), normal: z, focal: 1)?
                    .trimmed(from: -3, to: 3)
            ),
            (
                "hyperbola",
                Curve3D.hyperbola(center: SIMD3(8, 8, 0), normal: z, majorRadius: 1, minorRadius: 1)?
                    .trimmed(from: -2, to: 2)
            ),
            (
                "arc of ellipse",
                Curve3D.arcOfEllipse(
                    center: SIMD3(0, 14, 0), normal: z, majorRadius: 3, minorRadius: 1.5,
                    startAngle: 0, endAngle: 4)
            ),
            (
                "arc of ellipse by points",
                Curve3D.arcOfEllipse(
                    center: SIMD3(8, 14, 0), normal: z, majorRadius: 3, minorRadius: 1.5,
                    from: SIMD3(11, 14, 0), to: SIMD3(5, 14, 0))
            ),
            (
                "arc of hyperbola",
                Curve3D.arcOfHyperbola(
                    center: SIMD3(16, 14, 0), majorRadius: 1, minorRadius: 1, alpha1: -1.5,
                    alpha2: 1.5)
            ),
            (
                "arc of parabola",
                Curve3D.arcOfParabola(
                    center: SIMD3(16, 8, 0), focalDistance: 1, alpha1: -3, alpha2: 3)
            ),
            (
                "ellipse through points",
                Curve3D.ellipseThreePoints(
                    s1: SIMD3(21, 0, 0), s2: SIMD3(18, 1.5, 0), center: SIMD3(18, 0, 0))
            ),
            (
                "hyperbola through points",
                Curve3D.hyperbolaThreePoints(
                    s1: SIMD3(23, 8, 0), s2: SIMD3(24, 9, 0), center: SIMD3(22, 8, 0))?
                    .trimmed(from: -1.5, to: 1.5)
            ),
        ]
        for (i, entry) in curves.enumerated() {
            try s.add(s.require(entry.1, entry.0), Paint.series(i), entry.0)
        }
        let circle = try s.require(curves[2].1, "circle")
        s.marker(circle.startPoint, Paint.white)
        s.note(
            "\(curves.count) curves; circle length \(s.num(circle.length, "length")), periodic "
                + "\(circle.isPeriodic), period \(s.num(circle.period, "period"))")
    }

    private static func splines(_ s: DemoScene) throws {
        let poles: [SIMD3<Double>] = [
            SIMD3(0, 0, 0), SIMD3(1, 3, 1), SIMD3(3, -1, 2), SIMD3(5, 2, 0), SIMD3(7, 0, 1),
        ]
        try s.line(poles, Paint.grey, "control polygon")
        let bezier = try s.require(Curve3D.bezier(poles: poles), "bezier")
        let rational = try s.require(
            Curve3D.bezier(poles: poles, weights: [1, 1, 4, 1, 1]), "rational bezier")
        let spline = try s.require(
            Curve3D.bspline(
                poles: poles, knots: [0, 1, 2, 3], multiplicities: [3, 1, 1, 3], degree: 2),
            "bspline")
        for (i, curve) in [bezier, rational, spline].enumerated() {
            try s.add(curve, Paint.series(i), "curve \(i)")
        }
        let points = poles.map { $0 + SIMD3(0, 6, 0) }
        for p in points { s.marker(p, Paint.white, radius: 0.1) }
        let through = try s.require(Curve3D.interpolate(points: points), "interpolation")
        let pinned = try s.require(
            Curve3D.interpolate(
                points: points, startTangent: SIMD3(0, 1, 0), endTangent: SIMD3(0, -1, 0)),
            "with end tangents")
        let flagged = try s.require(
            Curve3D.interpolate(
                points: points,
                tangents: [.zero, .zero, SIMD3(1, 0, 0), .zero, .zero],
                tangentFlags: [false, false, true, false, false]),
            "with a tangent at one point")
        let parameterised = try s.require(
            Curve3D.interpolate(points: points, parameters: [0, 1, 2, 4, 8]),
            "at given parameters")
        let fitted = try s.require(Curve3D.fit(points: points), "fit")
        let approximate = try s.require(Curve3D.approximate(points: points), "approximation")
        let timed = try s.require(
            Curve3D.approximate(points: points, parameters: [0, 1, 2, 4, 8]),
            "approximation at parameters")
        for (i, curve) in [through, pinned, flagged, parameterised, fitted, approximate, timed]
            .enumerated()
        {
            try s.add(curve, Paint.series(i), "fit \(i)")
        }
        let ring = try s.require(
            Curve3D.interpolatePeriodic(points: [
                SIMD3(10, 0, 0), SIMD3(12, 2, 1), SIMD3(14, 0, 0), SIMD3(12, -2, -1),
            ]), "periodic")
        try s.add(ring, Paint.yellow, "periodic")
        let closed = try s.require(
            Curve3D.interpolate(
                points: [SIMD3(10, 6, 0), SIMD3(12, 8, 0), SIMD3(14, 6, 0)], closed: true),
            "closed")
        try s.add(closed, Paint.cyan, "closed")
        s.expect(ring.isPeriodic && closed.isClosed, "a periodic and a closed curve")
        s.note(
            "degree \(spline.degree), \(spline.poleCount ?? 0) poles; the fit has "
                + "\(fitted.poles?.count ?? 0)")
    }

    private static func special(_ s: DemoScene) throws {
        let helix = try s.require(Curve3D.circularHelix(radius: 2, pitch: 1.5), "helix")
        try s.add(helix.trimmed(from: 0, to: 6 * .pi), Paint.yellow, "helix")
        let wave = try s.require(Curve3D.sineWave(amplitude: 1.5, omega: 2), "sine wave")
        let bounded = try s.require(wave.trimmed(from: 0, to: 9), "bounded sine wave")
        try s.line(
            bounded.drawUniform(pointCount: 160).map { $0 + SIMD3(5, 0, 0) }, Paint.cyan,
            "sine wave")
        // Here the "poles" are coefficients of the basis functions, not a control polygon.
        let half = try s.require(
            Curve3D.tBezier(poles: [SIMD3(0, 8, 0), SIMD3(0, 2, 0), SIMD3(3, 0, 0)], alpha: 1),
            "T-Bezier")
        // The rational forms divide by the weighted sum of the basis, so it must not reach 0.
        let weighted = try s.require(
            Curve3D.tBezierRational(
                poles: [SIMD3(8, 8, 0), SIMD3(0, 2, 0), SIMD3(3, 0, 0)], weights: [2, 1, 1],
                alpha: 1),
            "rational T-Bezier")
        let mixed: [SIMD3<Double>] = [
            SIMD3(0, 14, 0), SIMD3(6, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 2, 0), SIMD3(0, 1, 1),
        ]
        let aht = try s.require(
            Curve3D.ahtBezier(poles: mixed, algDegree: 2, alpha: 0, beta: .pi), "AHT")
        let rational = try s.require(
            Curve3D.ahtBezierRational(
                poles: mixed, weights: [2, 1, 1, 1, 1], algDegree: 2, alpha: 0, beta: .pi),
            "rational AHT")
        for (i, curve) in [half, weighted, aht].enumerated() {
            try s.add(curve, Paint.series(i), "curve \(i)")
        }
        try s.line(
            rational.drawUniform(pointCount: 80).map { $0 + SIMD3(9, 0, 0) }, Paint.magenta,
            "rational AHT")
        s.note("helix, sine wave, two trigonometric and two AHT Bezier curves")
    }

    private static func operations(_ s: DemoScene) throws {
        let base = try s.require(
            Curve3D.interpolate(points: [
                SIMD3(0, 0, 0), SIMD3(2, 2, 1), SIMD3(4, 0, 0), SIMD3(6, 2, 1), SIMD3(8, 0, 0),
            ]), "curve")
        try s.add(base, Paint.white, "base")
        let domain = base.domain
        let middle = (domain.lowerBound + domain.upperBound) / 2
        let first = try s.require(base.trimmed(from: domain.lowerBound, to: middle), "first")
        let second = try s.require(base.trimmed(from: middle, to: domain.upperBound), "second")
        try s.add(first.translated(by: SIMD3(0, -4, 0)), Paint.blue, "first half")
        try s.add(second.translated(by: SIMD3(0, -4.5, 0)), Paint.green, "second half")
        let joined = try s.require(Curve3D.join([first, second]), "joined")
        try s.add(joined.translated(by: SIMD3(0, -8, 0)), Paint.yellow, "joined")
        let also = try s.require(Curve3D.joined(curves: [first, second]), "joined curves")
        let smooth = try s.require(Curve3D.concatenateG1(curves: [first, second]), "G1 join")
        let split = try s.require(base.splitAt(parameter: middle), "split")
        try s.add(split.first.translated(by: SIMD3(10, 0, 0)), Paint.red, "split first")
        try s.add(split.second.translated(by: SIMD3(10, -0.6, 0)), Paint.purple, "split second")
        let reversed = try s.require(base.reversed(), "reversed")
        s.marker(reversed.startPoint, Paint.red)
        let spline = try s.require(base.toBSpline(), "spline")
        let pieces = try s.require(spline.toBezierSegments(), "bezier segments")
        for (i, piece) in pieces.enumerated() {
            try s.add(piece.translated(by: SIMD3(10, -4, 0)), Paint.series(i), "piece")
        }
        let approximated = try s.require(base.approximated(tolerance: 0.05), "approximation")
        try s.add(approximated.translated(by: SIMD3(10, -8, 0)), Paint.cyan, "approximation")
        let c1 = base.splitAtContinuity(continuity: 2)
        // A closed spline with clamped knots, so there is something to make periodic.
        let closed = try s.require(
            Curve3D.bspline(
                poles: [
                    SIMD3(4, -10, 0), SIMD3(6, -12, 0), SIMD3(4, -14, 0), SIMD3(2, -12, 0),
                    SIMD3(4, -10, 0),
                ], knots: [0, 1, 2], multiplicities: [4, 1, 4], degree: 3),
            "closed spline")
        let periodic = try s.require(closed.convertToPeriodic(), "periodic")
        try s.add(periodic, Paint.magenta, "periodic spline")
        let normalised = periodic.bsplinePeriodicNormalization(100)
        let breaks = spline.continuityBreaks(minContinuity: .c2) ?? []
        s.expect(smooth.length != nil && also.length != nil, "joined curves with a length")
        s.note(
            "\(pieces.count) Bezier pieces, \(c1.count) C2 pieces, \(breaks.count) breaks, "
                + "G1 \(spline.bsplineIsG1(tFirst: domain.lowerBound, tLast: domain.upperBound)), "
                + "normalised parameter \(s.num(normalised, "normalised"))")
    }

    private static func transforms(_ s: DemoScene) throws {
        let flag = try s.require(
            Curve3D.interpolate(points: [
                SIMD3(1, 0, 0), SIMD3(1, 2, 0), SIMD3(3, 2, 1), SIMD3(2, 1, 0),
            ]), "flag")
        try s.add(flag, Paint.white, "original")
        let z = SIMD3<Double>(0, 0, 1)
        let copies: [(String, Curve3D?)] = [
            ("translated", flag.translated(by: SIMD3(4, 0, 0))),
            ("translated by components", flag.translated(tx: 0, ty: 4, tz: 0)),
            ("rotated", flag.rotated(around: .zero, direction: z, angle: .pi / 2)),
            ("scaled", flag.scaled(from: .zero, factor: 1.8)),
            ("through a point", flag.mirrored(acrossPoint: .zero)),
            ("across an axis", flag.mirrored(acrossAxis: .zero, direction: SIMD3(1, 0, 0))),
            ("across a plane", flag.mirrored(acrossPlane: SIMD3(0, 0, 0), normal: SIMD3(1, 0, 0))),
        ]
        for (i, entry) in copies.enumerated() {
            try s.add(s.require(entry.1, entry.0), Paint.series(i), entry.0)
        }
        let moving = try s.require(flag.translated(by: SIMD3(0, -7, 0)), "moving copy")
        var results: [Bool] = []
        results.append(moving.translate(dx: 1, dy: 0, dz: 0))
        results.append(moving.rotate(axisOrigin: .zero, axisDirection: z, angle: 0.3))
        results.append(moving.scale(center: moving.startPoint, factor: 1.4))
        results.append(moving.mirrorPoint(moving.startPoint))
        results.append(moving.mirrorAxis(origin: moving.startPoint, direction: z))
        results.append(moving.mirrorPlane(origin: moving.startPoint, normal: z))
        try s.add(moving, Paint.yellow, "moved in place")
        s.expect(results.allSatisfy { $0 }, "every in-place transform")
        s.note("\(copies.count) transformed copies and \(results.count) in-place transforms")
    }

    private static func analytic(_ s: DemoScene) throws {
        let z = SIMD3<Double>(0, 0, 1)
        let circle = try s.require(
            Curve3D.circle(center: .zero, normal: z, radius: 2), "circle")
        try s.add(circle, Paint.grey, "circle")
        let round = circle.circleProperties
        try s.arrow(round.center, round.center + round.xAxis.direction * 2, Paint.red)
        try s.arrow(round.center, round.center + round.yAxis.direction * 2, Paint.green)
        s.expect(round.setRadius(3), "a new radius")
        try s.add(circle, Paint.blue, "wider circle")

        let ellipse = try s.require(
            Curve3D.ellipse(center: SIMD3(9, 0, 0), normal: z, majorRadius: 3, minorRadius: 2),
            "ellipse")
        let oval = ellipse.ellipseProperties
        try s.add(ellipse, Paint.grey, "ellipse")
        s.marker(oval.focus1, Paint.yellow)
        s.marker(oval.focus2, Paint.yellow)
        try s.outline(
            [
                SIMD2(oval.directrix1.position.x, -3), SIMD2(oval.directrix1.position.x, 3),
            ], Paint.yellow, closed: false)
        s.expect(oval.setMajorRadius(4) && oval.setMinorRadius(1.5), "new radii")
        try s.add(ellipse, Paint.green, "flatter ellipse")

        let hyperbola = try s.require(
            Curve3D.hyperbola(center: SIMD3(0, 10, 0), normal: z, majorRadius: 2, minorRadius: 1),
            "hyperbola")
        let split = hyperbola.hyperbolaProperties
        try s.add(hyperbola.trimmed(from: -1.5, to: 1.5), Paint.orange, "hyperbola")
        s.marker(split.focus1, Paint.yellow)
        let slope = split.asymptote1
        try s.line(
            [slope.position - slope.direction * 4, slope.position + slope.direction * 4],
            Paint.grey, "asymptote")
        s.expect(split.setMajorRadius(2.5) && split.setMinorRadius(1.5), "new radii")

        let parabola = try s.require(
            Curve3D.parabola(center: SIMD3(10, 10, 0), normal: z, focal: 1), "parabola")
        let bowl = parabola.parabolaProperties
        s.marker(bowl.focus, Paint.yellow)
        try s.line(
            [
                bowl.directrix.position - bowl.directrix.direction * 4,
                bowl.directrix.position + bowl.directrix.direction * 4,
            ], Paint.grey, "directrix")
        s.expect(bowl.setFocal(1.5), "a new focal length")
        try s.add(parabola.trimmed(from: -4, to: 4), Paint.purple, "parabola")

        let line = try s.require(
            Curve3D.line(through: SIMD3(16, 0, 0), direction: SIMD3(0, 1, 0)), "line")
        let straight = line.lineProperties
        s.expect(
            straight.setLocation(SIMD3(17, 0, 0)) && straight.setDirection(SIMD3(0, 1, 1)),
            "a moved line")
        try s.add(line.trimmed(from: -2, to: 6), Paint.red, "line")
        s.note(
            "eccentricities: circle \(s.num(round.eccentricity, "circle")), ellipse "
                + "\(s.num(oval.eccentricity, "ellipse")), hyperbola "
                + "\(s.num(split.eccentricity, "hyperbola")), parabola "
                + "\(s.num(bowl.eccentricity, "parabola")); focal \(s.num(oval.focal, "f1")), "
                + "\(s.num(split.focal, "f2")), \(s.num(bowl.focal, "f3")), parameters "
                + "\(s.num(oval.parameter, "p1")), \(s.num(bowl.parameter, "p2")); line "
                + "\(straight.position.location) \(straight.lin.direction)")
    }

    private static func bezierEdits(_ s: DemoScene) throws {
        let curve = try s.require(
            Curve3D.bezier(poles: [
                SIMD3(0, 0, 0), SIMD3(2, 4, 0), SIMD3(6, 4, 2), SIMD3(8, 0, 0),
            ]), "bezier")
        try s.add(curve, Paint.blue, "original")
        try s.line(curve.bezierPoles, Paint.grey, "control polygon")
        s.expect(curve.bezierInsertPoleBefore(2, point: SIMD3(4, 7, 1)), "a new pole")
        try s.add(curve, Paint.green, "with a new pole")
        s.expect(
            curve.bezierSetPoleWithWeight(index: 2, point: SIMD3(4, -3, 1), weight: 3),
            "a weighted pole")
        try s.add(curve, Paint.orange, "weighted")
        s.expect(curve.bezierReverse(), "a reversed curve")
        s.marker(curve.bezierStartPoint, Paint.white)
        s.marker(curve.bezierEndPoint, Paint.cyan)
        let weights = curve.bezierWeights ?? []
        s.note(
            "\(curve.bezierPoles.count) poles, weights \(weights.count), closed "
                + "\(curve.bezierIsClosed), periodic \(curve.bezierIsPeriodic), continuity "
                + "\(curve.bezierContinuity), C3 \(curve.bezierIsCN(3))")
    }
}
