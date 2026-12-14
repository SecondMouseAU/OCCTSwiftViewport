// SurfaceAnalysisDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Surface-Analysis.md: curvature, projection, extrema, intersection,
// continuity and singularities.

import Foundation
import OCCTSwift
import simd

@MainActor
enum SurfaceAnalysisDemos {
    static let all: [Demo] = [
        Demo(.surfaceAnalysis, "curvature", "Curvature Map", curvature),
        Demo(.surfaceAnalysis, "projection", "Projecting Points and Curves", projection),
        Demo(.surfaceAnalysis, "extrema", "Extrema Between Surfaces", extrema),
        Demo(.surfaceAnalysis, "intersection", "Surface Intersection", intersection),
        Demo(.surfaceAnalysis, "continuity", "Continuity and Singularities", continuity),
    ]

    private static let z = SIMD3<Double>(0, 0, 1)

    private static func bump(_ s: DemoScene) throws -> Surface {
        var poles: [[SIMD3<Double>]] = []
        for i in 0..<4 {
            poles.append(
                (0..<4).map { j in
                    let inner = (i == 1 || i == 2) && (j == 1 || j == 2)
                    return SIMD3(Double(i) * 2, Double(j) * 2, inner ? 3 : 0)
                })
        }
        return try s.require(Surface.bezier(poles: poles), "bump")
    }

    private static func curvature(_ s: DemoScene) throws {
        let surface = try bump(s)
        try s.add(surface, Paint.translucent(Paint.steel, 0.4), "surface")
        var gaussian: [Double] = []
        for i in 1..<8 {
            for j in 1..<8 {
                let u = Double(i) / 8, v = Double(j) / 8
                let p = surface.point(atU: u, v: v)
                guard let k = surface.gaussianCurvature(atU: u, v: v) else { continue }
                gaussian.append(k)
                s.marker(p, k > 0 ? Paint.red : Paint.blue, radius: Float(min(0.25, 0.05 + abs(k))))
            }
        }
        let u = 0.3, v = 0.6
        let principal = try s.require(
            surface.principalCurvatures(atU: u, v: v), "principal curvatures")
        let p = surface.point(atU: u, v: v)
        try s.arrow(p, p + principal.dirMin * 2, Paint.green)
        try s.arrow(p, p + principal.dirMax * 2, Paint.yellow)
        let mean = try s.require(surface.meanCurvature(atU: u, v: v), "mean curvature")
        let both = try s.require(surface.curvatures(u: u, v: v), "curvatures")
        try s.arrow(p, p + surface.normal(u: u, v: v) * 2, Paint.white)
        s.expect(gaussian.min() ?? 0 < 0 && gaussian.max() ?? 0 > 0, "both signs of curvature")
        s.note(
            "Gaussian \(s.num(gaussian.min(), "min"))...\(s.num(gaussian.max(), "max")); at "
                + "(0.3, 0.6) k \(s.num(principal.kMin, "kmin")), "
                + "\(s.num(principal.kMax, "kmax")), mean \(s.num(mean, "mean")) "
                + "(\(s.num(both.mean, "mean2")), \(s.num(both.gaussian, "gaussian")))")
    }

    private static func projection(_ s: DemoScene) throws {
        let surface = try bump(s)
        try s.add(surface, Paint.translucent(Paint.blue, 0.4), "surface")
        let point = SIMD3<Double>(1, 5, 5)
        s.marker(point, Paint.red, radius: 0.2)
        let near = try s.require(surface.projectPoint(point), "projection")
        try s.line([point, surface.point(atU: near.u, v: near.v)], Paint.red, "projection")
        let inside = try s.require(
            surface.projectPoint(point, uDomain: 0...1, vDomain: 0...1), "bounded projection")
        let uv = surface.valueOfUV(point: point)
        let next = surface.nextValueOfUV(previousUV: uv.uv, point: point + SIMD3(0.2, 0, 0))
        s.marker(surface.point(atU: next.uv.x, v: next.uv.y), Paint.yellow, radius: 0.2)
        let onIso = try s.require(
            surface.uvFromIso(surface.point(atU: 0.5, v: 0.5)), "from iso lines")
        let count = surface.extremaPS(point: point)
        var found = 0
        for index in 1...max(count.count, 1) where count.count > 0 {
            let extremum = surface.extremaPSPoint(point: point, index: index)
            s.marker(extremum.point, Paint.green, radius: 0.18)
            found += 1
        }

        // A curve lying on the surface, so it can be pulled back to parameter space.
        let onSurface = (0...30).map { i in
            let t = Double(i) / 30
            return surface.point(atU: 0.1 + 0.8 * t, v: 0.2 + 0.6 * t * t)
        }
        let trace = try s.require(Curve3D.interpolate(points: onSurface), "curve on the surface")
        try s.add(trace, Paint.white, "curve on the surface")
        let pcurve = try s.require(surface.projectCurve(trace, tolerance: 1e-2), "pcurve")
        let segments = surface.projectCurveSegments(trace, tolerance: 1e-2)
        let above = try s.require(
            Curve3D.segment(from: SIMD3(0.5, 1, 4), to: SIMD3(5.5, 5, 4)), "line above")
        try s.add(above, Paint.grey, "line above")
        let lifted = try s.require(surface.projectCurve3D(above), "3D projection")
        try s.add(lifted, Paint.yellow, "projected curve")
        try s.add(pcurve, Paint.cyan, offset: SIMD2(8, 0), "parameter curve")
        try s.outline(
            [SIMD2(8, 0), SIMD2(9, 0), SIMD2(9, 1), SIMD2(8, 1)], Paint.grey)
        s.note(
            "distance \(s.num(near.distance, "distance")) (bounded "
                + "\(s.num(inside.gap, "gap"))), \(found) extrema, iso gap "
                + "\(s.num(onIso.gap, "iso gap", digits: 6)), \(segments.count) curve segments, "
                + "UV gap \(s.num(uv.gap, "uv gap"))")
    }

    private static func extrema(_ s: DemoScene) throws {
        let first = try s.require(Surface.sphere(center: .zero, radius: 2), "first")
        let second = try s.require(
            Surface.sphere(center: SIMD3(7, 1, 1), radius: 1.5), "second")
        try s.add(first, Paint.translucent(Paint.blue, 0.4), "first")
        try s.add(second, Paint.translucent(Paint.green, 0.4), "second")
        let result = try s.require(first.extrema(to: second), "extrema")
        try s.line([result.point1, result.point2], Paint.yellow, "closest pair")
        let distance = try s.require(first.minDistance(to: second), "distance")
        let report = first.extremaSS(other: second)
        var pairs = 0
        for index in 1...max(report.count, 1) where report.count > 0 {
            let pair = first.extremaSSPoint(other: second, index: index)
            try s.line([pair.point1, pair.point2], Paint.red, "extremum pair")
            pairs += 1
        }
        s.expect(report.isDone && pairs > 0, "surface extrema")
        let probe = SIMD3<Double>(3, 4, 1)
        let footPoint = first.extremaPSPoint(point: probe, index: 1)
        try s.line([probe, footPoint.point], Paint.cyan, "point to surface")
        s.note(
            "distance \(s.num(distance, "distance")) (\(s.num(result.distance, "distance"))), "
                + "\(pairs) extremum pairs; probe squared distance "
                + "\(s.num(footPoint.squareDistance, "square"))")
    }

    private static func intersection(_ s: DemoScene) throws {
        let ball = try s.require(Surface.sphere(center: .zero, radius: 2.5), "sphere")
        let tube = try s.require(
            Surface.cylinder(origin: SIMD3(1, 0, 0), axis: z, radius: 1.2)?
                .trimmed(u1: 0, u2: 2 * .pi, v1: -4, v2: 4),
            "cylinder")
        try s.add(ball, Paint.translucent(Paint.blue, 0.35), "sphere")
        try s.add(tube, Paint.translucent(Paint.green, 0.35), "cylinder")
        let curves = ball.intersections(with: tube)
        for curve in curves { try s.add(curve, Paint.yellow, "intersection") }
        let again = ball.intersectionCurves(with: tube)
        let line = try s.require(
            Curve3D.segment(from: SIMD3(-4, 0.5, 0.5), to: SIMD3(4, 0.5, 0.5)), "line")
        try s.add(line, Paint.white, "line")
        let hits: [CurveSurfaceIntersection] = line.intersections(with: ball)
        for hit in hits { s.marker(hit.point, Paint.red, radius: 0.18) }
        let slab = try s.require(
            Shape.box(origin: SIMD3(-4, -4, -1), width: 8, height: 8, depth: 2), "slab")
        let ballShape = try s.require(Shape.sphere(radius: 2.5), "ball")
        let crossing = try s.require(
            Shape.surfaceSurfaceIntersection(
                face1: try s.require(Shape.fromFace(slab.faces()[4]), "slab face"),
                face2: try s.require(Shape.fromFace(ballShape.faces()[0]), "ball face")),
            "face intersection")
        s.note("\(crossing.curveCount) face curves and \(crossing.pointCount) points")
        s.expect(!curves.isEmpty && hits.count == 2, "an intersection curve and two hits")
        s.note(
            "\(curves.count) intersection curves (\(again.count) again), \(hits.count) line hits")
    }

    private static func continuity(_ s: DemoScene) throws {
        let ball = try s.require(Surface.sphere(center: .zero, radius: 2), "sphere")
        let other = try s.require(Surface.sphere(center: .zero, radius: 2), "same sphere")
        try s.add(ball, Paint.translucent(Paint.steel, 0.4), "sphere")
        let report = try s.require(
            ball.continuityWith(other, u1: 0.5, v1: 0.5, u2: 0.5, v2: 0.5, order: .g2),
            "continuity")
        let poles = ball.singularityCount()
        for i in 0..<poles {
            let v = i == 0 ? -Double.pi / 2 : .pi / 2
            s.marker(ball.point(atU: 0, v: v), Paint.red, radius: 0.2)
        }
        let north = SIMD3<Double>(0, 0, 2)
        let degenerate = ball.isDegenerated(at: north)
        let projected = try s.require(
            ball.projectDegenerated(north, neighbour: SIMD2(1, 1.5)), "degenerate projection")
        s.marker(ball.point(atU: projected.x, v: projected.y), Paint.yellow, radius: 0.12)
        let value = Surface.degeneratedBoundaryValue(point: north, parameter: 0.5)
        let point = Surface.isDegeneratedBoundary(point: north)
        let plane = try s.require(
            Surface.plane(origin: SIMD3(6, 0, 0), normal: z), "plane")
        try s.add(plane.trimmed(u1: -2, u2: 2, v1: -2, v2: 2), Paint.grey, "plane")
        let circle = try s.require(Curve2D.circle(center: .zero, radius: 1.5), "2D circle")
        for i in 0..<12 {
            let t = Double(i) / 12 * 2 * .pi
            let at = try s.require(
                plane.boundaryWithSurfaceEvaluate(
                    curve2d: circle, first: 0, last: 2 * .pi, parameter: t),
                "boundary evaluation")
            try s.arrow(at.point, at.point + at.normal, Paint.cyan)
        }
        let found = ball.projectPointUV(SIMD3(3, 0, 0))
        let partials = ball.evalD1(u: found.u, v: found.v)
        try s.arrow(partials.point, partials.point + partials.d1u * 0.5, Paint.magenta)
        try s.arrow(partials.point, partials.point + partials.d1v * 0.5, Paint.green)
        let solid = try s.require(Shape.sphere(radius: 2), "solid sphere")
        let local = try s.require(Shape.fromFace(solid.faces()[0]), "sphere face")
            .surfaceLocalProps(u: 0.5, v: 0.5)
        s.expect(local.curvatureDefined, "a curvature on the sphere")
        s.note(
            "gap \(s.num(found.gap, "gap")), Gaussian curvature "
                + "\(s.num(local.gaussianCurvature, "curvature")); singular "
                + "\(ball.hasSingularitiesSA()), u closed \(ball.isUClosedSA()), C2 "
                + "\(ball.isCNu(2)) \(ball.isCNv(2))")
        s.expect(poles == 2 && degenerate && ball.hasSingularities(), "the two poles")
        s.note(
            "G2 \(report.holds(.g2) ?? false), \(poles) singularities, degenerate value "
                + "\(value), is a point \(point)")
    }
}
