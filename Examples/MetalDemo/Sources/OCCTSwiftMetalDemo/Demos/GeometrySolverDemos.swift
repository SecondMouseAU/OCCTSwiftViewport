// GeometrySolverDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/GeometrySolvers.md: B-spline fitting with exact points, constrained filling
// surfaces, a k-d tree and polynomial roots.

import Foundation
import OCCTSwift
import simd

@MainActor
enum GeometrySolverDemos {
    static let all: [Demo] = [
        Demo(.geometrySolvers, "approximation", "B-spline Approximation", view: .top, approximation),
        Demo(.geometrySolvers, "filling", "Filling Surface", filling),
        Demo(.geometrySolvers, "nearest", "k-d Tree Queries", nearest),
        Demo(.geometrySolvers, "polynomials", "Polynomials", view: .top, polynomials),
    ]

    private static func approximation(_ s: DemoScene) throws {
        let points = (0..<30).map { i -> SIMD3<Double> in
            let x = Double(i) * 0.5
            return SIMD3(x, 3 * abs(sin((x - 7) * 0.45)), 0)
        }
        let fit = try s.require(
            BSplineApproxInterp(points: points, nbControlPoints: 12, degree: 3), "approximator")
        // The end points are interpolated, with a kink asked for at the corner.
        fit.interpolatePoint(0)
        fit.interpolatePoint(points.count - 1)
        fit.interpolatePoint(14, withKink: true)
        fit.setParametrizationAlpha(0.5)
        fit.setConvergenceTolerance(1e-6)
        fit.perform()
        s.expect(fit.isDone, "a fitted curve")
        try s.add(fit.curve, Paint.blue, "fitted curve")
        let first = fit.maxError
        fit.performOptimal(maxIterations: 8)
        let curve = try s.require(fit.curve, "optimised curve")
        for point in points {
            s.marker(point, Paint.grey, radius: 0.12)
        }
        // The poles, which show how many the fit really used.
        let poles = try s.require(curve.poles, "poles")
        try s.line(poles.map { $0 + SIMD3(0, -5, 0) }, Paint.orange, "control polygon")
        s.note(
            "30 points, 12 poles asked for, \(poles.count) used: max error "
                + "\(s.num(first, "error", digits: 3)), optimised "
                + "\(s.num(fit.maxError, "error", digits: 3))")
    }

    private static func filling(_ s: DemoScene) throws {
        // Four sides of a saddle, and a point the surface must pass through.
        let corners = [
            SIMD3(0.0, 0, 0), SIMD3(10, 0, 3), SIMD3(10, 10, 0), SIMD3(0, 10, 3),
        ]
        let filler = FillingSurface(
            degree: 3, pointsOnCurve: 15, maxDegree: 8, maxSegments: 9, tolerance: 1e-4)
        for i in 0..<4 {
            let edge = try s.require(
                Edge(
                    try s.require(
                        Shape.edgeFromPoints(corners[i], corners[(i + 1) % 4]), "side")),
                "typed edge")
            s.expect(filler.add(edge: edge, continuity: .g0), "a boundary constraint")
            try s.line([corners[i], corners[(i + 1) % 4]], Paint.yellow, "side")
        }
        let target = SIMD3(5.0, 5, 4)
        s.expect(filler.add(point: target), "a point constraint")
        let surface = try s.require(filler.build(), "filled surface")
        s.expect(filler.isDone && !filler.hasRefusedConstraint, "every constraint used")
        try s.add(surface, Paint.translucent(Paint.blue, 0.8), "filled surface")
        s.marker(target, Paint.red, radius: 0.35)
        s.note(
            "G0 error \(s.num(filler.g0Error, "g0", digits: 5)), G1 "
                + "\(filler.g1Error.map { String(format: "%.3f", $0) } ?? "-"), G2 "
                + "\(filler.g2Error.map { String(format: "%.3f", $0) } ?? "-"); refused "
                + "\(filler.refusedConstraintCount)")
    }

    private static func nearest(_ s: DemoScene) throws {
        // A deterministic cloud on a jittered lattice.
        var points: [SIMD3<Double>] = []
        for i in 0..<400 {
            let a = Double(i)
            points.append(
                SIMD3(
                    (a * 0.618).truncatingRemainder(dividingBy: 1) * 20,
                    (a * 0.414).truncatingRemainder(dividingBy: 1) * 20,
                    (a * 0.732).truncatingRemainder(dividingBy: 1) * 4))
        }
        let tree = try s.require(KDTree(points: points), "tree")
        let query = SIMD3(5.0, 5, 2)
        let closest = try s.require(tree.nearest(to: query), "nearest point")
        let several = tree.kNearest(to: query, k: 8)
        let ball = tree.rangeSearch(center: SIMD3(14, 14, 2), radius: 3.5)
        let boxed = tree.boxSearch(min: SIMD3(12, 2, 0), max: SIMD3(18, 8, 4))
        try s.points(points, Paint.grey, radius: 0.12, "cloud")
        s.marker(query, Paint.white, radius: 0.35)
        for entry in several {
            try s.line([query, points[entry.index]], Paint.red, "neighbour")
        }
        try s.points(ball.map { points[$0] }, Paint.blue, radius: 0.22, "range search")
        try s.points(boxed.map { points[$0] }, Paint.green, radius: 0.22, "box search")
        s.note(
            "nearest is point \(closest.index) at \(s.num(closest.distance, "distance")); 8 "
                + "nearest reach \(s.num(several.last.map { sqrt($0.squaredDistance) }, "radius"));"
                + " \(ball.count) in the ball, \(boxed.count) in the box")
    }

    private static func polynomials(_ s: DemoScene) throws {
        func graph(
            _ label: String, _ coefficients: [Double], _ roots: [Double], _ color: SIMD4<Float>,
            _ row: Double
        ) throws {
            let samples = (0...80).map { i -> SIMD3<Double> in
                let x = -4 + Double(i) * 0.1
                let y = coefficients.reduce(0) { $0 * x + $1 }
                return SIMD3(x, row + max(-2.5, min(2.5, y * 0.15)), 0)
            }
            try s.line(samples, color, label)
            try s.line([SIMD3(-4, row, 0), SIMD3(4, row, 0)], Paint.grey, "axis")
            for root in roots {
                s.marker(SIMD3(root, row, 0), Paint.white, radius: 0.18)
            }
        }
        let quadratic = PolynomialSolver.quadratic(a: 1, b: -1, c: -6)
        let cubic = PolynomialSolver.cubic(a: 1, b: 0, c: -7, d: 6)
        let quartic = PolynomialSolver.quartic(a: 1, b: 0, c: -5, d: 0, e: 4)
        try graph("quadratic", [1, -1, -6], quadratic.roots, Paint.blue, 6)
        try graph("cubic", [1, 0, -7, 6], cubic.roots, Paint.orange, 0)
        try graph("quartic", [1, 0, -5, 0, 4], quartic.roots, Paint.green, -6)
        s.expect(
            quadratic.count == 2 && cubic.count == 3 && quartic.count == 4, "every real root")

        // The same kind of polynomial as B-spline poles: y = x^2 - 2x over [0, 3].
        let poles = try s.require(
            PolynomialConvert.polynomialToPoles(
                dimension: 1, maxDegree: 2, degree: 2, coefficients: [0, -2, 1],
                polynomialInterval: 0...3, trueInterval: 0...3), "poles")
        try s.line(
            poles.poles.enumerated().map {
                SIMD3(Double($0.offset) * 2 + 5, $0.element, 0)
            }, Paint.purple, "control polygon")
        let turn = unsignedAngle(between: SIMD3(1, 0, 0), and: SIMD3(1, 1, 0))
        let normal = Vector3DMath.cross(SIMD3(1, 0, 0), SIMD3(0, 1, 0))
        let planar = Vector2DMath.cross(SIMD2(2, 0), SIMD2(0, 3))
        s.note(
            "roots \(quadratic.roots) \(cubic.roots) \(quartic.roots); degree \(poles.degree) "
                + "poles \(poles.poles), knots \(poles.knots); angle \(s.num(turn, "angle")), "
                + "cross \(normal.z) and \(planar)")
    }
}
