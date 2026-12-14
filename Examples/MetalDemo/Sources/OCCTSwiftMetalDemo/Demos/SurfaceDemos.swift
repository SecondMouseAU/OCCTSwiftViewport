// SurfaceDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Surface.md and Surface-Analytic-Types.md: analytic, swept, spline and
// evaluator surfaces, iso curves, transforms and the analytic property views.

import Foundation
import OCCTSwift
import simd

@MainActor
enum SurfaceDemos {
    static let all: [Demo] = [
        Demo(.surface, "analytic", "Analytic Surfaces", analytic),
        Demo(.surface, "swept", "Extrusion, Revolution and Pipes", swept),
        Demo(.surface, "spline", "Bezier and B-Spline Surfaces", spline),
        Demo(.surface, "evaluator", "Quadrics and Helicoid", evaluator),
        Demo(.surface, "evaluation", "Grids, Derivatives and Iso Curves", evaluation),
        Demo(.surface, "transforms", "Transforms, Offset and Trim", transforms),
        Demo(.surface, "properties", "Analytic Property Views", properties),
    ]

    private static let z = SIMD3<Double>(0, 0, 1)

    private static func analytic(_ s: DemoScene) throws {
        let surfaces: [(String, Surface?)] = [
            (
                "plane",
                Surface.plane(origin: .zero, normal: SIMD3(0.3, 0.3, 1))?
                    .trimmed(u1: -2, u2: 2, v1: -2, v2: 2)
            ),
            (
                "cylinder",
                Surface.cylinder(origin: .zero, axis: z, radius: 1.5)?
                    .trimmed(u1: 0, u2: 2 * .pi, v1: -2, v2: 2)
            ),
            (
                "cone",
                Surface.cone(origin: .zero, axis: z, radius: 1.5, semiAngle: 0.4)?
                    .trimmed(u1: 0, u2: 2 * .pi, v1: -2, v2: 2)
            ),
            ("sphere", Surface.sphere(center: .zero, radius: 2)),
            ("torus", Surface.torus(origin: .zero, axis: z, majorRadius: 2, minorRadius: 0.6)),
        ]
        var kinds: [String] = []
        for (i, entry) in surfaces.enumerated() {
            let surface = try s.require(entry.1, entry.0)
            kinds.append("\(surface.surfaceKind)")
            try s.add(surface, Paint.series(i), at: SIMD3(Double(i) * 6, 0, 0), entry.0)
        }
        let cylinder = try s.require(surfaces[1].1, "cylinder")
        s.note(
            "\(kinds.joined(separator: ", ")); cylinder closed in u \(cylinder.isUClosed), "
                + "v \(cylinder.isVClosed), continuity \(cylinder.continuityClass)")
    }

    private static func swept(_ s: DemoScene) throws {
        let profile = try s.require(
            Curve3D.interpolate(points: [
                SIMD3(2, 0, 0), SIMD3(2.8, 0, 1), SIMD3(1.5, 0, 2), SIMD3(2, 0, 3),
            ]), "profile")
        let turned = try s.require(
            Surface.revolution(meridian: profile, axisOrigin: .zero, axisDirection: z),
            "surface of revolution")
        try s.add(turned, Paint.blue, "revolution")
        let drawn = try s.require(
            Surface.extrusion(profile: profile, direction: SIMD3(0, 1, 0))?
                .trimmed(
                    u1: profile.domain.lowerBound, u2: profile.domain.upperBound, v1: 0, v2: 4),
            "extrusion")
        try s.add(drawn, Paint.green, at: SIMD3(5, 0, 0), "extrusion")
        let path = try s.require(
            Curve3D.interpolate(points: [
                SIMD3(12, 0, 0), SIMD3(12, 3, 1), SIMD3(15, 4, 3), SIMD3(17, 2, 3),
            ]), "path")
        let tube = try s.require(Surface.pipe(path: path, radius: 0.5), "round pipe")
        try s.add(tube, Paint.orange, "pipe")
        let section = try s.require(
            Curve3D.circle(center: SIMD3(12, 0, 0), normal: SIMD3(0, 1, 0), radius: 0.8),
            "section")
        let swept = try s.require(Surface.pipe(path: path, section: section), "section pipe")
        try s.add(swept, Paint.purple, at: SIMD3(0, -7, 0), "pipe with a section")
        s.expect(turned.isSurfaceOfRevolution && drawn.boundingBox != nil, "swept surfaces")
        s.note("revolution, extrusion, round pipe and a pipe with a circular section")
    }

    private static func spline(_ s: DemoScene) throws {
        var poles: [[SIMD3<Double>]] = []
        for i in 0..<4 {
            poles.append(
                (0..<4).map { j in
                    SIMD3(Double(i) * 2, Double(j) * 2, sin(Double(i)) + cos(Double(j)))
                })
        }
        let bezier = try s.require(Surface.bezier(poles: poles), "bezier surface")
        try s.add(bezier, Paint.blue, "bezier")
        var weights = [[Double]](repeating: [Double](repeating: 1, count: 4), count: 4)
        weights[1][1] = 6
        let rational = try s.require(
            Surface.bezier(poles: poles, weights: weights), "rational bezier")
        try s.add(rational, Paint.green, at: SIMD3(8, 0, 0), "rational bezier")
        let spline = try s.require(
            Surface.bspline(
                poles: poles, knotsU: [0, 1, 2], multiplicitiesU: [3, 1, 3], knotsV: [0, 1, 2],
                multiplicitiesV: [3, 1, 3], degreeU: 2, degreeV: 2),
            "bspline surface")
        try s.add(spline, Paint.orange, at: SIMD3(16, 0, 0), "bspline")
        let fitted = try s.require(
            Surface.fromPointGrid(points: poles.flatMap { $0 }, uCount: 4, vCount: 4),
            "surface through a point grid")
        try s.add(fitted, Paint.purple, at: SIMD3(0, 8, 0), "fitted")
        try s.points(poles.flatMap { $0 }.map { $0 + SIMD3(0, 8, 0) }, Paint.white, "grid")
        let approximated = try s.require(spline.approximated(tolerance: 1e-3), "approximation")
        try s.add(approximated, Paint.cyan, at: SIMD3(8, 8, 0), "approximation")
        let detail = spline.approxWithDetails(tolerance: 1e-3)
        let again = try s.require(bezier.toBSpline(), "bezier as a B-spline")
        s.expect(bezier.isBezier && again.isBSpline && detail.isDone, "surface kinds")
        s.note(
            "degree \(spline.uDegree) x \(spline.vDegree), \(spline.uPoleCount) x "
                + "\(spline.vPoleCount) poles; approximation error "
                + s.num(detail.maxError, "error", digits: 6))
    }

    private static func evaluator(_ s: DemoScene) throws {
        let surfaces: [(String, Surface?, Double)] = [
            ("ellipsoid", Surface.ellipsoid(a: 2.5, b: 1.5, c: 1), 10),
            ("one-sheet hyperboloid", Surface.hyperboloid(r1: 1, r2: 1), 2),
            ("two-sheet hyperboloid", Surface.hyperboloid(r1: 1, r2: 1, twoSheets: true), 2),
            ("paraboloid", Surface.paraboloid(focal: 0.6), 3),
            ("helicoid", Surface.circularHelicoid(pitch: 2), 6),
            ("hyperbolic paraboloid", Surface.hyperbolicParaboloid(a: 1.5, b: 1.5), 2),
        ]
        for (i, entry) in surfaces.enumerated() {
            let surface = try s.require(entry.1, entry.0)
            let d = surface.domain
            let span = entry.2
            let patch = try s.require(
                surface.trimmed(
                    u1: max(d.uMin, -span), u2: min(d.uMax, span), v1: max(d.vMin, -2),
                    v2: min(d.vMax, 2)),
                "\(entry.0) patch")
            try s.add(
                patch, Paint.series(i), at: SIMD3(Double(i % 3) * 8, Double(i / 3) * 8, 0),
                entry.0)
        }
        // Here the "poles" are coefficients of the basis functions, not a control net.
        let wave = try s.require(
            Surface.tBezier(
                poles: [
                    SIMD3(24, 0, 0), SIMD3(2, 0, 0), SIMD3(0, 0, 1),
                    SIMD3(0, 2, 0), SIMD3(0, 0, 1), SIMD3(0, 0, 0),
                    SIMD3(0, 0, 2), SIMD3(0, 0, 0), SIMD3(0, 0, 0),
                ], uCount: 3, vCount: 3, alphaU: 1, alphaV: 1),
            "T-Bezier surface")
        try s.add(wave, Paint.cyan, "T-Bezier surface")
        // With alpha and beta 0 the basis is 1, t, t^2, so these are polynomial coefficients.
        var mixed = [SIMD3<Double>](repeating: .zero, count: 9)
        mixed[1] = SIMD3(0, 4, 0)
        mixed[3] = SIMD3(4, 0, 0)
        mixed[4] = SIMD3(0, 0, 3)
        let algebraic = try s.require(
            Surface.ahtBezier(
                poles: mixed, uCount: 3, vCount: 3, algDegreeU: 2, algDegreeV: 2, alphaU: 0,
                alphaV: 0, betaU: 0, betaV: 0),
            "AHT surface")
        try s.add(algebraic, Paint.magenta, at: SIMD3(24, 8, 0), "AHT surface")
        s.note("six evaluator quadrics, a T-Bezier and an AHT Bezier surface")
    }

    private static func evaluation(_ s: DemoScene) throws {
        let ball = try s.require(Surface.sphere(center: .zero, radius: 3), "sphere")
        try s.add(ball, Paint.translucent(Paint.steel, 0.3), "sphere")
        let u = 0.6, v = 0.4
        let d1 = ball.d1(atU: u, v: v)
        let d2 = ball.d2(atU: u, v: v)
        let normal = try s.require(ball.normal(atU: u, v: v), "normal")
        s.marker(d1.point, Paint.yellow, radius: 0.15)
        try s.arrow(d1.point, d1.point + d1.du / 2, Paint.red)
        try s.arrow(d1.point, d1.point + d1.dv / 2, Paint.green)
        try s.arrow(d1.point, d1.point + normal * 1.5, Paint.white)
        try s.arrow(d1.point, d1.point + d2.d2u / 3, Paint.magenta)
        try s.add(ball.uIso(at: u), Paint.red, "u iso")
        try s.add(ball.vIso(at: v), Paint.green, "v iso")

        let grid = ball.drawGrid(uLineCount: 8, vLineCount: 8, pointsPerLine: 30)
        try s.lines(grid.map { $0.map { $0 + SIMD3(8, 0, 0) } }, Paint.blue, "grid")
        let mesh = ball.drawMesh(uCount: 12, vCount: 12)
        var points: [SIMD3<Double>] = []
        for i in 0..<mesh.uCount {
            for j in 0..<mesh.vCount { points.append(mesh.at(u: i, v: j) + SIMD3(16, 0, 0)) }
        }
        try s.points(points, Paint.orange, radius: 0.08, "mesh points")
        let us = (0..<6).map { Double($0) }
        let vs = (-3...3).map { Double($0) / 3 }
        let sampled = ball.evaluateGrid(uParameters: us, vParameters: vs)
        let slopes = ball.evaluateGridD1(uParameters: us, vParameters: vs)
        for i in 0..<slopes.uCount {
            for j in 0..<slopes.vCount {
                let at = slopes.at(u: i, v: j)
                let base = at.point + SIMD3(0, 8, 0)
                try s.line([base, base + at.d1u / 6], Paint.red, "du")
            }
        }
        s.expect(!sampled.isEmpty, "a sampled grid")
        s.note(
            "\(grid.count) grid lines, \(mesh.uCount) x \(mesh.vCount) mesh, "
                + "\(sampled.uCount) x \(sampled.vCount) evaluated grid")
    }

    private static func transforms(_ s: DemoScene) throws {
        let base = try s.require(
            Surface.torus(origin: .zero, axis: z, majorRadius: 1.5, minorRadius: 0.4)?
                .trimmed(u1: 0, u2: 4, v1: 0, v2: 2 * .pi),
            "torus patch")
        try s.add(base, Paint.white, "original")
        let copies: [(String, Surface?)] = [
            ("translated", base.translated(by: SIMD3(5, 0, 0))),
            ("rotated", base.rotated(axisOrigin: .zero, axisDirection: z, angle: .pi)),
            ("scaled", base.scaled(center: .zero, factor: 1.6)),
            ("mirrored", base.mirrored(planeOrigin: SIMD3(0, -3, 0), planeNormal: SIMD3(0, 1, 0))),
            ("through a point", base.mirrored(acrossPoint: SIMD3(-3, 0, 0))),
            ("across an axis", base.mirrored(acrossAxis: SIMD3(0, 3, 0), direction: SIMD3(1, 0, 0))),
            ("offset", base.offset(distance: 0.4)),
        ]
        for (i, entry) in copies.enumerated() {
            try s.add(s.require(entry.1, entry.0), Paint.series(i), entry.0)
        }
        let moving = try s.require(base.translated(by: SIMD3(10, 0, 0)), "moving copy")
        var results: [Bool] = []
        results.append(moving.translate(dx: 0, dy: 0, dz: 1))
        results.append(moving.rotate(axisOrigin: SIMD3(10, 0, 0), axisDirection: z, angle: 0.5))
        results.append(moving.scale(center: SIMD3(10, 0, 1), factor: 1.2))
        results.append(moving.mirrorPoint(SIMD3(10, 0, 1)))
        results.append(moving.mirrorAxis(origin: SIMD3(10, 0, 1), direction: z))
        results.append(moving.mirrorPlane(origin: SIMD3(10, 0, 1), normal: z))
        try s.add(moving, Paint.yellow, "moved in place")
        s.expect(results.allSatisfy { $0 }, "every in-place transform")
        s.note("\(copies.count) copies and \(results.count) in-place transforms")
    }

    private static func properties(_ s: DemoScene) throws {
        let plane = try s.require(Surface.plane(origin: SIMD3(0, 0, 1), normal: z), "plane")
        let flat = plane.planeProperties
        let (a, b, c, d) = flat.coefficients
        try s.add(plane.trimmed(u1: -2, u2: 2, v1: -2, v2: 2), Paint.grey, "plane")
        try s.add(flat.uIso(1)?.trimmed(from: -2, to: 2), Paint.red, "iso of a plane")
        try s.arrow(flat.pln.origin, flat.pln.origin + flat.pln.normal * 2, Paint.white)

        let ball = try s.require(
            Surface.sphere(center: SIMD3(7, 0, 0), radius: 1.5), "sphere")
        let round = ball.sphereProperties
        s.expect(round.setRadius(2), "a new radius")
        try s.add(ball, Paint.translucent(Paint.blue, 0.4), "sphere")
        try s.add(round.uIso(0.5), Paint.yellow, "sphere u iso")
        try s.add(round.vIso(0.5), Paint.yellow, "sphere v iso")
        s.marker(round.center, Paint.white)

        let donut = try s.require(
            Surface.torus(origin: SIMD3(14, 0, 0), axis: z, majorRadius: 2, minorRadius: 0.5),
            "torus")
        let ring = donut.torusProperties
        s.expect(ring.setMajorRadius(2.5) && ring.setMinorRadius(0.7), "new radii")
        try s.add(donut, Paint.green, "torus")

        let pipe = try s.require(
            Surface.cylinder(origin: SIMD3(0, 7, 0), axis: z, radius: 1), "cylinder")
        let tube = pipe.cylinderProperties
        s.expect(tube.setRadius(1.5), "a new radius")
        try s.add(
            pipe.trimmed(u1: 0, u2: 2 * .pi, v1: 0, v2: 3), Paint.translucent(Paint.orange, 0.5),
            "cylinder")
        try s.add(tube.uIso(0)?.trimmed(from: 0, to: 4), Paint.white, "cylinder iso")
        try s.arrow(tube.axis.position, tube.axis.position + tube.axis.direction * 4, Paint.white)

        let cone = try s.require(
            Surface.cone(origin: SIMD3(7, 7, 0), axis: z, radius: 1.5, semiAngle: 0.5), "cone")
        let point = cone.coneProperties
        try s.add(
            cone.trimmed(u1: 0, u2: 2 * .pi, v1: -2, v2: 2), Paint.translucent(Paint.purple, 0.5),
            "cone")
        s.marker(point.apex, Paint.red, radius: 0.2)

        let line = try s.require(
            Curve3D.segment(from: SIMD3(14, 7, 0), to: SIMD3(16, 7, 2)), "segment")
        let sweep = try s.require(
            Surface.extrusion(profile: line, direction: SIMD3(0, 1, 0)), "extrusion")
        let swept = sweep.sweptProperties
        try s.add(
            sweep.trimmed(u1: 0, u2: line.domain.upperBound, v1: 0, v2: 3), Paint.cyan,
            "extrusion")
        try s.add(swept.basisCurve, Paint.white, "basis curve")
        s.note(
            "plane \(s.num(a, "a")),\(s.num(b, "b")),\(s.num(c, "c")),\(s.num(d, "d")); sphere "
                + "area \(s.num(round.area, "area")), volume \(s.num(round.volume, "volume")), "
                + "torus area \(s.num(ring.area, "torus area")), volume "
                + "\(s.num(ring.volume, "torus volume")); cone angle "
                + "\(s.num(point.semiAngle, "angle")), radius \(s.num(point.refRadius, "radius")), "
                + "axis \(point.axis.direction), extrusion along \(swept.direction), radius "
                + "\(s.num(round.radius, "sphere radius")) \(s.num(tube.radius, "cylinder radius"))")
    }
}
