// Curve2DDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Curve2D.md: construction of lines, conics and splines, evaluation and
// discretisation, offsets and transforms. Curves lie in XY, seen from the top.

import Foundation
import OCCTSwift
import simd

@MainActor
enum Curve2DDemos {
    static let all: [Demo] = [
        Demo(.curve2D, "lines", "Lines, Segments and Arcs", view: .top, lines),
        Demo(.curve2D, "conics", "Conics and Their Arcs", view: .top, conics),
        Demo(.curve2D, "splines", "Bezier, B-Spline and Interpolation", view: .top, splines),
        Demo(.curve2D, "sampling", "Discretisation and Arc Length", view: .top, sampling),
        Demo(.curve2D, "operations", "Trim, Offset and Join", view: .top, operations),
        Demo(.curve2D, "transforms", "Transforms and Points", view: .top, transforms),
    ]

    private static func lines(_ s: DemoScene) throws {
        let line = try s.require(
            Curve2D.line(through: SIMD2(0, 0), direction: SIMD2(1, 0.3)), "line")
        try s.add(line.trimmed(from: -2, to: 8), Paint.grey, "line")
        let parallel = try s.require(
            Curve2D.lineParallel(point: .zero, direction: SIMD2(1, 0.3), distance: 1.5),
            "parallel line")
        try s.add(parallel.trimmed(from: -2, to: 8), Paint.grey, "parallel")
        let through = try s.require(
            Curve2D.lineThroughPoints(SIMD2(0, 4), SIMD2(6, 5)), "line through points")
        try s.add(through.trimmed(from: -1, to: 7), Paint.blue, "through points")
        let segment = try s.require(
            Curve2D.segment(from: SIMD2(0, 6), to: SIMD2(6, 6)), "segment")
        try s.add(segment, Paint.green, "segment")
        let p1 = try s.require(Point2D(x: 0, y: 7), "p1")
        let p2 = try s.require(Point2D(x: 6, y: 8), "p2")
        let between = try s.require(Curve2D.segment(from: p1, to: p2), "segment from points")
        try s.add(between, Paint.yellow, "segment from points")

        let circle = try s.require(Curve2D.circle(center: SIMD2(11, 2), radius: 2), "circle")
        let arc = try s.require(
            Curve2D.arcOfCircle(
                center: SIMD2(11, 7), radius: 2, startAngle: 0, endAngle: .pi * 1.4), "arc")
        let three = try s.require(
            Curve2D.arcThrough(SIMD2(14, 0), SIMD2(16, 3), SIMD2(18, 0)), "arc through 3")
        for (i, curve) in [circle, arc, three].enumerated() {
            try s.add(curve, Paint.series(i), "curve \(i)")
        }
        let end = segment.endPoint
        s.marker(end, Paint.red)
        s.note(
            "segment length \(s.num(segment.length, "segment")), circle closed "
                + "\(circle.isClosed), periodic \(circle.isPeriodic) with period "
                + "\(s.num(circle.period, "period")), starts at \(arc.startPoint)")
    }

    private static func conics(_ s: DemoScene) throws {
        let curves: [(String, Curve2D?)] = [
            ("ellipse", Curve2D.ellipse(center: SIMD2(0, 0), majorRadius: 3, minorRadius: 1.5)),
            (
                "arc of ellipse",
                Curve2D.arcOfEllipse(
                    center: SIMD2(8, 0), majorRadius: 3, minorRadius: 1.5, rotation: 0.5,
                    startAngle: 0, endAngle: 4)
            ),
            (
                "parabola",
                Curve2D.parabola(focus: SIMD2(0, 7), direction: SIMD2(1, 0), focalLength: 1)?
                    .trimmed(from: -4, to: 4)
            ),
            (
                "arc of parabola",
                Curve2D.arcOfParabola(
                    focus: SIMD2(8, 7), direction: SIMD2(1, 0), focalLength: 0.5,
                    startParam: -3, endParam: 3)
            ),
            (
                "hyperbola",
                Curve2D.hyperbola(center: SIMD2(0, 13), majorRadius: 1.5, minorRadius: 1)?
                    .trimmed(from: -2, to: 2)
            ),
            (
                "arc of hyperbola",
                Curve2D.arcOfHyperbola(
                    center: SIMD2(8, 13), majorRadius: 1, minorRadius: 1.5, startAngle: -1.5,
                    endAngle: 1.5)
            ),
        ]
        for (i, entry) in curves.enumerated() {
            try s.add(s.require(entry.1, entry.0), Paint.series(i), entry.0)
        }
        s.note("\(curves.count) conic curves and arcs")
    }

    private static func splines(_ s: DemoScene) throws {
        let poles: [SIMD2<Double>] = [
            SIMD2(0, 0), SIMD2(1, 3), SIMD2(3, -1), SIMD2(5, 2), SIMD2(7, 0),
        ]
        try s.outline(poles, Paint.grey, closed: false)
        for p in poles { s.marker(p, Paint.grey, radius: 0.08) }
        let bezier = try s.require(Curve2D.bezier(poles: poles), "bezier")
        let weighted = try s.require(
            Curve2D.bezier(poles: poles, weights: [1, 1, 5, 1, 1]), "rational bezier")
        let spline = try s.require(
            Curve2D.bspline(
                poles: poles, knots: [0, 1, 2, 3], multiplicities: [3, 1, 1, 3], degree: 2),
            "bspline")
        for (i, curve) in [bezier, weighted, spline].enumerated() {
            try s.add(curve, Paint.series(i), "curve \(i)")
        }

        let points = poles.map { $0 + SIMD2(0, 5) }
        for p in points { s.marker(p, Paint.white, radius: 0.1) }
        let through = try s.require(Curve2D.interpolate(through: points), "interpolation")
        let pinned = try s.require(
            Curve2D.interpolate(
                through: points, startTangent: SIMD2(0, 1), endTangent: SIMD2(0, -1)),
            "with end tangents")
        let some = try s.require(
            Curve2D.interpolate(through: points, tangents: [2: SIMD2(1, 0)]),
            "with a tangent at one point")
        let fitted = try s.require(Curve2D.fit(through: points), "fit")
        for (i, curve) in [through, pinned, some, fitted].enumerated() {
            try s.add(curve, Paint.series(i + 3), "interpolation \(i)")
        }
        // Here the "poles" are coefficients of the basis functions, not a control polygon.
        // T-Bezier with alpha 1 and 3 poles: p0 + p1 sin t + p2 cos t, a half ellipse.
        let tensioned = try s.require(
            Curve2D.tBezier(poles: [SIMD2(12, 1), SIMD2(0, 2), SIMD2(3, 0)], alpha: 1),
            "trigonometric bezier")
        // AHT with degree 2 and beta pi: p0 + p1 t + p2 t^2 + p3 sin(pi t) + p4 cos(pi t),
        // needing algDegree + 1 + 2 (alpha > 0) + 2 (beta > 0) poles.
        let hyperbolic = try s.require(
            Curve2D.ahtBezier(
                poles: [SIMD2(9, 7), SIMD2(6, 0), SIMD2(0, 1), SIMD2(0, 3), SIMD2(0, 1)],
                algDegree: 2, alpha: 0, beta: .pi),
            "AHT bezier")
        try s.add(tensioned, Paint.cyan, "T-Bezier")
        try s.add(hyperbolic, Paint.magenta, "AHT-Bezier")
        s.note(
            "degree \(spline.degree ?? -1) with \(spline.poleCount ?? 0) poles; the fit has "
                + "\(fitted.poles?.count ?? 0) poles")
    }

    private static func sampling(_ s: DemoScene) throws {
        let curve = try s.require(
            Curve2D.interpolate(through: [
                SIMD2(0, 0), SIMD2(2, 3), SIMD2(3, -2), SIMD2(6, 0), SIMD2(9, 2),
            ]), "curve")
        let adaptive = curve.drawAdaptive(angularDeflection: 0.2, chordalDeflection: 0.02)
        let uniform = curve.drawUniform(pointCount: 20)
        let deflected = curve.drawDeflection(deflection: 0.05)
        for (i, points) in [adaptive, uniform, deflected].enumerated() {
            let lifted = points.map { $0 + SIMD2(0, Double(i) * 6) }
            try s.outline(lifted, Paint.series(i), closed: false)
            for p in lifted { s.marker(p, Paint.white, radius: 0.06) }
        }
        let length = try s.require(curve.length, "length")
        let half = try s.require(curve.parameterAtLength(length / 2), "half length")
        s.marker(curve.point(at: half), Paint.red, radius: 0.2)
        let domain = curve.domain
        let firstHalf = try s.require(
            curve.length(from: domain.lowerBound, to: half), "first half")
        let d1 = curve.d1(at: half)
        let d2 = curve.d2(at: half)
        try s.arrow(
            SIMD3(d1.point.x, d1.point.y, 0),
            SIMD3(d1.point.x, d1.point.y, 0)
                + SIMD3(d1.tangent.x, d1.tangent.y, 0) / simd_length(d1.tangent) * 1.5,
            Paint.green)
        s.expect(abs(firstHalf - length / 2) < 1e-6, "half the length at the half parameter")
        s.note(
            "length \(s.num(length, "length")); \(adaptive.count) adaptive, \(uniform.count) "
                + "uniform, \(deflected.count) deflection points; second derivative "
                + s.num(simd_length(d2.d2), "d2"))
    }

    private static func operations(_ s: DemoScene) throws {
        let base = try s.require(
            Curve2D.interpolate(through: [
                SIMD2(0, 0), SIMD2(2, 2), SIMD2(4, 0), SIMD2(6, 2), SIMD2(8, 0),
            ]), "curve")
        try s.add(base, Paint.white, "base")
        let domain = base.domain
        let middle = (domain.lowerBound + domain.upperBound) / 2
        let first = try s.require(base.trimmed(from: domain.lowerBound, to: middle), "first")
        let second = try s.require(base.trimmed(from: middle, to: domain.upperBound), "second")
        try s.add(first, Paint.blue, offset: SIMD2(0, -4), "first half")
        try s.add(second, Paint.green, offset: SIMD2(0, -5), "second half")
        let joined = try s.require(Curve2D.join([first, second]), "joined")
        try s.add(joined, Paint.yellow, offset: SIMD2(0, -9), "joined")
        let offset = try s.require(base.offset(by: 0.6), "offset")
        try s.add(offset, Paint.orange, "offset")
        let reversed = try s.require(base.reversed(), "reversed")
        s.marker(reversed.startPoint, Paint.red)

        let spline = try s.require(base.toBSpline(), "as a spline")
        let poles = spline.bspline.poleCount
        s.expect(poles > 1, "poles on the spline form")
        s.note("\(poles) poles as a B-spline")
        let segments = try s.require(spline.toBezierSegments(), "bezier segments")
        for (i, piece) in segments.enumerated() {
            try s.add(piece, Paint.series(i), offset: SIMD2(10, 0), "bezier piece")
        }
        let arcs = try s.require(base.toArcsAndSegments(tolerance: 0.05), "arcs and segments")
        for (i, piece) in arcs.enumerated() {
            try s.add(piece, Paint.series(i), offset: SIMD2(10, -5), "arc or segment")
        }
        let approximated = try s.require(base.approximated(tolerance: 0.05), "approximation")
        try s.add(approximated, Paint.purple, offset: SIMD2(10, -9), "approximation")
        let detail = base.approxWithDetails(tolerance: 0.05)
        let breaks = base.splitIndicesAtDiscontinuities() ?? []
        s.expect(detail.isDone, "a finished approximation")
        s.note(
            "\(segments.count) Bezier pieces, \(arcs.count) arcs and segments, "
                + "\(breaks.count) split indices, approximation error "
                + s.num(detail.maxError, "error", digits: 4))
    }

    private static func transforms(_ s: DemoScene) throws {
        let flag = try s.require(
            Curve2D.interpolate(through: [SIMD2(1, 0), SIMD2(1, 2), SIMD2(3, 2), SIMD2(2, 1)]),
            "flag")
        try s.add(flag, Paint.white, "original")
        let copies: [(String, Curve2D?)] = [
            ("translated", flag.translated(by: SIMD2(4, 0))),
            ("rotated", flag.rotated(around: .zero, angle: .pi / 2)),
            ("scaled", flag.scaled(from: .zero, factor: 1.8)),
            ("mirrored across a line", flag.mirrored(acrossLine: .zero, direction: SIMD2(0, 1))),
            ("mirrored through a point", flag.mirrored(acrossPoint: .zero)),
        ]
        for (i, entry) in copies.enumerated() {
            try s.add(s.require(entry.1, entry.0), Paint.series(i), entry.0)
        }
        let turn = try s.require(Transform2D.rotation(center: .zero, angle: 0.6), "rotation")
        let shift = try s.require(Transform2D.translation(dx: 6, dy: -4), "translation")
        let grow = try s.require(Transform2D.scale(center: .zero, factor: 0.5), "scale")
        let flip = try s.require(
            Transform2D.mirrorAxis(origin: .zero, direction: SIMD2(1, 0)), "mirror")
        let spot = try s.require(Transform2D.mirrorPoint(SIMD2(1, 1)), "point mirror")
        let identity = try s.require(Transform2D.identity(), "identity")
        let composed = try s.require(shift.composed(with: turn), "composed")
        let moved = try s.require(composed.apply(to: flag), "applied")
        try s.add(moved, Paint.cyan, "composed transform")
        let back = try s.require(composed.inverted(), "inverse")
        let powered = try s.require(turn.powered(3), "power")
        s.marker(powered.apply(to: SIMD2(3, 0)), Paint.red, radius: 0.15)
        for transform in [grow, flip, spot, identity, back] {
            s.marker(transform.apply(to: SIMD2(5, 3)), Paint.yellow, radius: 0.12)
        }

        let point = try s.require(Point2D(position: SIMD2(5, 5)), "point")
        let images: [Point2D?] = [
            point.translated(dx: 1, dy: 0), point.rotated(center: .zero, angle: 1),
            point.scaled(center: .zero, factor: 0.5), point.mirrored(point: .zero),
            point.mirrored(axisOrigin: .zero, axisDirection: SIMD2(1, 0)),
            point.translated(by: SIMD2(0, 1)), point.transformed(by: turn),
            Point2D(SIMD2(2, 6)),
        ]
        for image in images.compactMap({ $0 }) {
            s.marker(image.position, Paint.magenta, radius: 0.12)
        }
        point.setCoords(x: 6, y: 6)
        let axis = try s.require(
            AxisPlacement2D(origin: SIMD2(-6, -6), direction: SIMD2(1, 0)), "axis")
        let other = try s.require(
            AxisPlacement2D(origin: SIMD2(-6, -6), direction: SIMD2(1, 1)), "other axis")
        let reversed = try s.require(axis.reversed(), "reversed axis")
        for direction in [axis.direction, other.direction, reversed.direction] {
            try s.outline(
                [axis.origin, axis.origin + direction * 2], Paint.green, closed: false)
        }
        let foot = try s.require(Point2D(x: point.x, y: 0), "foot")
        try s.outline([point.position, foot.position], Paint.grey, closed: false)
        s.note(
            "point (\(s.num(point.x, "x")), \(s.num(point.y, "y"))) stands "
                + "\(s.num(point.distance(to: foot), "distance")) over its foot")
        s.expect(images.allSatisfy { $0 != nil }, "every point image")
        s.note(
            "scale factor \(s.num(grow.scaleFactor, "factor")), mirror negative "
                + "\(flip.isNegative), axis angle \(s.num(axis.angle(to: other), "angle")), "
                + "distance \(s.num(point.distance(to: flag), "distance"))")
    }
}
