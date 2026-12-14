// Curve2DSolverDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Curve2D-Constraint-Solvers.md: GccAna and Geom2dGcc tangency solvers,
// bisectors and hatching.

import Foundation
import OCCTSwift
import simd

@MainActor
enum Curve2DSolverDemos {
    static let all: [Demo] = [
        Demo(.curve2DSolvers, "circleSolvers", "Tangent Circles", view: .top, circles),
        Demo(.curve2DSolvers, "lineSolvers", "Tangent Lines", view: .top, lines),
        Demo(.curve2DSolvers, "onCurve", "Centres on Lines and Curves", view: .top, onCurve),
        Demo(.curve2DSolvers, "bisectors", "Bisectors", view: .top, bisectors),
        Demo(.curve2DSolvers, "hatch", "Hatching", view: .top, hatch),
    ]

    private static func draw(
        _ solutions: [Curve2DCircleSolution], _ color: SIMD4<Float>, offset: SIMD2<Double>,
        in s: DemoScene
    ) throws {
        for solution in solutions where solution.radius < 40 {
            try s.add(
                Curve2D.circle(center: solution.center + offset, radius: solution.radius),
                color, "solution circle")
        }
    }

    private static func circle(_ center: SIMD2<Double>, _ radius: Double) -> Curve2D? {
        Curve2D.circle(center: center, radius: radius)
    }

    private static func circles(_ s: DemoScene) throws {
        let a = try s.require(circle(SIMD2(0, 0), 2), "a")
        let b = try s.require(circle(SIMD2(8, 0), 2), "b")
        let c = try s.require(circle(SIMD2(4, 7), 2), "c")
        for given in [a, b, c] { try s.add(given, Paint.white, "given circle") }
        let three = Curve2DGcc.circlesTangentTo(a, .outside, b, .outside, c, .outside)
        try draw(three, Paint.red, offset: .zero, in: s)
        let pointed = Curve2DGcc.circlesTangentToTwoCurvesAndPoint(
            a, .outside, b, .outside, point: SIMD2(4, -4))
        try draw(pointed, Paint.blue, offset: .zero, in: s)
        s.marker(SIMD2(4, -4), Paint.blue)

        let shift = SIMD2<Double>(22, 0)
        let base = try s.require(circle(shift, 3), "base")
        try s.add(base, Paint.white, "given circle")
        let centred = Curve2DGcc.circlesTangentWithCenter(base, center: shift + SIMD2(7, 0))
        try draw(centred, Paint.green, offset: .zero, in: s)
        let other = try s.require(circle(shift + SIMD2(0, 10), 2), "other")
        try s.add(other, Paint.white, "given circle")
        let radius = Curve2DGcc.circlesTangentToTwoCurves(
            base, .outside, other, .outside, radius: 3)
        try draw(radius, Paint.yellow, offset: .zero, in: s)
        let touching = Curve2DGcc.circlesTangentToPointWithRadius(
            base, .outside, point: shift + SIMD2(-6, 0), radius: 2)
        try draw(touching, Paint.orange, offset: .zero, in: s)
        let two = Curve2DGcc.circlesThroughTwoPoints(SIMD2(0, -10), SIMD2(5, -10), radius: 3)
        try draw(two, Paint.purple, offset: .zero, in: s)
        let through = Curve2DGcc.circleThroughThreePoints(
            SIMD2(10, -10), SIMD2(12, -7), SIMD2(15, -10))
        try draw(through, Paint.cyan, offset: .zero, in: s)
        s.expect(
            !three.isEmpty && !centred.isEmpty && !radius.isEmpty && through.count == 1,
            "solutions from every solver")
        s.note(
            "\(three.count) touch three circles, \(pointed.count) two and a point, "
                + "\(centred.count) have the centre, \(radius.count) the radius, "
                + "\(touching.count) a point and radius, \(two.count) two points")
    }

    private static func lines(_ s: DemoScene) throws {
        let a = try s.require(circle(SIMD2(0, 0), 2), "a")
        let b = try s.require(circle(SIMD2(9, 0), 3), "b")
        try s.add(a, Paint.white, "given circle")
        try s.add(b, Paint.white, "given circle")
        func draw(_ solutions: [Curve2DLineSolution], _ color: SIMD4<Float>) throws {
            for line in solutions {
                let d = simd_normalize(line.direction)
                try s.outline(
                    [line.point - d * 7, line.point + d * 9], color, closed: false)
            }
        }
        let common = Curve2DGcc.linesTangentTo(a, .unqualified, b, .unqualified)
        try draw(common, Paint.yellow)
        let point = SIMD2<Double>(4, 8)
        s.marker(point, Paint.red)
        let fromPoint = Curve2DGcc.linesTangentToPoint(a, point: point)
        try draw(fromPoint, Paint.red)
        let parallel = Curve2DGcc.linesTangentParallel(
            circleCenter: SIMD2(9, 0), circleRadius: 3, parallelTo: .zero, lineDir: SIMD2(1, 1))
        try draw(parallel, Paint.green)
        let square = Curve2DGcc.linesTangentPerpendicular(
            circleCenter: .zero, circleRadius: 2, perpendicularTo: .zero, lineDir: SIMD2(1, 2))
        try draw(square, Paint.blue)
        let through = Curve2DGcc.lineParallelThrough(
            point: SIMD2(0, -7), parallelTo: .zero, lineDir: SIMD2(1, 0.2))
        try draw(through, Paint.cyan)
        let upright = Curve2DGcc.linePerpendicularThrough(
            point: SIMD2(-6, 0), perpendicularTo: .zero, lineDir: SIMD2(1, 0.2))
        try draw(upright, Paint.magenta)
        let angled = Curve2DGcc.lineAtAngleThrough(
            point: SIMD2(15, 0), referenceLine: .zero, lineDir: SIMD2(1, 0), angle: .pi / 3)
        try draw(angled, Paint.orange)
        let slanted = Curve2DGcc.linesTangentAtAngle(
            b, .unqualified, referenceLine: .zero, lineDir: SIMD2(1, 0), angle: .pi / 4)
        try draw(slanted, Paint.purple)
        s.expect(common.count == 4 && fromPoint.count == 2, "4 common and 2 point tangents")
        s.note(
            "\(common.count) common tangents, \(fromPoint.count) through a point, "
                + "\(parallel.count) parallel, \(square.count) perpendicular, "
                + "\(angled.count) at an angle through a point, \(slanted.count) at an angle")
    }

    private static func onCurve(_ s: DemoScene) throws {
        func line(_ from: SIMD2<Double>, _ to: SIMD2<Double>) throws {
            try s.outline([from, to], Paint.white, closed: false)
        }
        try line(SIMD2(-2, 0), SIMD2(12, 0))
        try line(SIMD2(-2, -1.5), SIMD2(12, 9))
        try line(SIMD2(3, -3), SIMD2(3, 9))
        let onLine = Curve2DGcc.circlesTangentToTwoLinesOnLine(
            line1Point: .zero, line1Dir: SIMD2(1, 0), line2Point: .zero,
            line2Dir: SIMD2(4, 3), centerOnPoint: SIMD2(3, 0), centerOnDir: SIMD2(0, 1))
        try draw(onLine, Paint.red, offset: .zero, in: s)
        let sized = Curve2DGcc.circlesTangentToLineOnLineWithRadius(
            linePoint: .zero, lineDir: SIMD2(1, 0), centerOnPoint: SIMD2(9, 0),
            centerOnDir: SIMD2(0, 1), radius: 1.5)
        try draw(sized, Paint.blue, offset: .zero, in: s)
        try line(SIMD2(9, -3), SIMD2(9, 3))

        let shift = SIMD2<Double>(22, 0)
        let a = try s.require(circle(shift, 1.5), "a")
        let b = try s.require(circle(shift + SIMD2(8, 0), 1.5), "b")
        let guide = try s.require(
            Curve2D.segment(from: shift + SIMD2(4, -8), to: shift + SIMD2(4, 8)), "guide")
        for given in [a, b, guide] { try s.add(given, Paint.white, "given curve") }
        let guided = Curve2DGcc.circlesTangentToTwoCurvesOnCurve(
            a, .outside, b, .outside, centerOn: guide)
        try draw(guided, Paint.green, offset: .zero, in: s)
        let fixed = Curve2DGcc.circlesTangentOnCurveWithRadius(
            a, .outside, centerOn: guide, radius: 4)
        try draw(fixed, Paint.yellow, offset: .zero, in: s)
        s.expect(!onLine.isEmpty && !sized.isEmpty && !fixed.isEmpty, "solutions")
        s.note(
            "\(onLine.count) between two lines, \(sized.count) of a given radius on a line, "
                + "\(guided.count) on a curve, \(fixed.count) on a curve with a radius")
    }

    private static func bisectors(_ s: DemoScene) throws {
        func show(_ line: Curve2DLineSolution, _ color: SIMD4<Float>, _ offset: SIMD2<Double>)
            throws
        {
            let d = simd_normalize(line.direction)
            try s.outline(
                [line.point - d * 4 + offset, line.point + d * 4 + offset], color,
                closed: false)
        }
        s.marker(SIMD2(0, 0), Paint.white)
        s.marker(SIMD2(4, 2), Paint.white)
        let points = try s.require(
            GccAnaBisector.ofPoints(SIMD2(0, 0), SIMD2(4, 2)), "bisector of points")
        try show(points, Paint.yellow, .zero)
        let shift = SIMD2<Double>(12, 0)
        try s.outline([shift, shift + SIMD2(5, 0)], Paint.white, closed: false)
        try s.outline([shift, shift + SIMD2(3, 4)], Paint.white, closed: false)
        let lines = GccAnaBisector.ofLines(
            line1Point: .zero, line1Dir: SIMD2(1, 0), line2Point: .zero, line2Dir: SIMD2(3, 4))
        for line in lines { try show(line, Paint.green, shift) }

        let solutions: [BisecSolution] =
            [
                GccAnaBisector.ofLineAndPoint(
                    linePoint: SIMD2(0, -12), lineDir: SIMD2(1, 0), point: SIMD2(2, -9))
            ].compactMap { $0 }
            + GccAnaBisector.ofCircles(
                center1: SIMD2(12, -10), radius1: 3, center2: SIMD2(15, -10), radius2: 1)
            + GccAnaBisector.ofCircleAndLine(
                center: SIMD2(0, -20), radius: 2, linePoint: SIMD2(0, -26), lineDir: SIMD2(1, 0))
            + GccAnaBisector.ofCircleAndPoint(
                center: SIMD2(14, -22), radius: 4, point: SIMD2(15, -22))
            // Concentric circles are bisected by a circle.
            + GccAnaBisector.ofCircles(
                center1: SIMD2(24, -22), radius1: 3, center2: SIMD2(24, -22), radius2: 1)
        for solution in solutions { s.marker(solution.position, Paint.red, radius: 0.3) }
        try s.add(circle(SIMD2(12, -10), 3), Paint.white, "circle")
        try s.add(circle(SIMD2(15, -10), 1), Paint.white, "circle")
        try s.add(circle(SIMD2(0, -20), 2), Paint.white, "circle")
        try s.add(circle(SIMD2(14, -22), 4), Paint.white, "circle")
        try s.add(circle(SIMD2(24, -22), 3), Paint.white, "circle")
        try s.add(circle(SIMD2(24, -22), 1), Paint.white, "circle")
        for solution in solutions where solution.type == .circle {
            try s.add(circle(solution.position, solution.radius), Paint.red, "circular bisector")
        }
        s.marker(SIMD2(2, -9), Paint.white)
        try s.outline([SIMD2(-4, -12), SIMD2(8, -12)], Paint.white, closed: false)
        try s.outline([SIMD2(-4, -26), SIMD2(8, -26)], Paint.white, closed: false)

        // The curve forms: bisectors as trimmed curves.
        let curve = try s.require(
            Curve2D.bisectorBetweenPoints(
                SIMD2(22, 0), SIMD2(26, 0), referencePoint: SIMD2(24, 0),
                direction1: SIMD2(0, 1), direction2: SIMD2(0, 1)),
            "bisector curve")
        try s.add(
            curve.trimmed(from: 0, to: 5), Paint.cyan, "bisector between points")
        s.marker(SIMD2(22, 0), Paint.white)
        s.marker(SIMD2(26, 0), Paint.white)
        let base = try s.require(
            Curve2D.segment(from: SIMD2(22, -14), to: SIMD2(32, -14)), "base segment")
        try s.add(base, Paint.white, "segment")
        s.marker(SIMD2(27, -11), Paint.white)
        let parabola = try s.require(
            base.bisector(withPoint: SIMD2(27, -11), maxDistance: 100),
            "bisector of a point and a segment")
        try s.add(parabola, Paint.magenta, "bisector of a point and a curve")
        let round = solutions.filter { $0.type == .circle }
        s.expect(lines.count == 2 && !solutions.isEmpty, "bisectors")
        s.note(
            "\(round.count) circular, the first of radius "
                + "\(s.num(round.first?.radius, "radius"))")
        s.note(
            "\(lines.count) line bisectors, \(solutions.count) conic bisectors "
                + "(\(solutions.map { "\($0.type)" }.joined(separator: ", ")))")
    }

    private static func hatch(_ s: DemoScene) throws {
        let outline = try s.require(circle(.zero, 5), "outline")
        let hole = try s.require(circle(SIMD2(1, 0), 2), "hole")
        try s.add(outline, Paint.white, "outline")
        try s.add(hole, Paint.white, "hole")
        let segments = Curve2DGcc.hatch(
            boundaries: [outline, hole], direction: SIMD2(1, 1), spacing: 0.6)
        for segment in segments {
            try s.outline([segment.start, segment.end], Paint.blue, closed: false)
        }
        s.expect(segments.count > 10, "hatch segments")
        s.note("\(segments.count) hatch segments between a circle and a hole")
    }
}
