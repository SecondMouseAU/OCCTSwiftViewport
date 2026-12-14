// DocumentTransformDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Document-Transforms.md: coordinate frames, planar transforms and
// quaternions, the numeric solvers, local curve and surface properties, and bounding boxes.

import Foundation
import OCCTSwift
import simd

@MainActor
enum DocumentTransformDemos {
    static let all: [Demo] = [
        Demo(.documentTransforms, "frames", "Frames and Quaternions", frames),
        Demo(.documentTransforms, "planar", "Planar Transforms", view: .top, planar),
        Demo(.documentTransforms, "solvers", "Roots, Minima and Integrals", view: .top, solvers),
        Demo(.documentTransforms, "local", "Local Properties and Projections", local),
        Demo(.documentTransforms, "bounds", "Bounding Boxes and Checks", bounds),
    ]

    private static func triad(_ s: DemoScene, _ frame: CoordinateSystem3D) throws {
        let o = frame.origin
        try s.arrow(o, o + frame.xDirection, Paint.red)
        try s.arrow(o, o + frame.yDirection, Paint.green)
        try s.arrow(o, o + frame.direction, Paint.blue)
    }

    private static func frames(_ s: DemoScene) throws {
        let base = CoordinateSystem3D(
            origin: .zero, direction: SIMD3(0, 0, 1), xDirection: SIMD3(1, 0, 0))
        let shifted = base.translated(by: SIMD3(3, 0, 0))
        let turned = base.rotated(about: .zero, axisDirection: SIMD3(0, 1, 0), angle: .pi / 4)
            .translated(by: SIMD3(6, 0, 0))
        let mirrored = base.mirrored(about: SIMD3(-1.5, 0, 0))
        let other = CoordinateSystem3D(origin: SIMD3(9, 0, 0), direction: SIMD3(1, 1, 1))
        for frame in [base, shifted, turned, mirrored, other] { try triad(s, frame) }

        // Orientations between two quaternions (x, y, z, w), both ways of blending them.
        let start = SIMD4<Double>(0, 0, 0, 1)
        let end = SIMD4<Double>(0, 0, sin(.pi / 3), cos(.pi / 3))
        for i in 0...6 {
            let t = Double(i) / 6
            for (row, q) in [
                MathSolver.quaternionSlerp(from: start, to: end, t: t),
                MathSolver.quaternionNlerp(from: start, to: end, t: t),
            ].enumerated() {
                let rotation = simd_quatd(ix: q.x, iy: q.y, iz: q.z, r: q.w)
                let origin = SIMD3(Double(i) * 1.8, Double(row + 1) * 2.5, 0)
                try s.arrow(origin, origin + rotation.act(SIMD3(1.5, 0, 0)), Paint.series(row))
                try s.arrow(origin, origin + rotation.act(SIMD3(0, 1.5, 0)), Paint.series(row + 2))
            }
        }
        let blended = MathSolver.transformInterpolate(
            from: (.zero, start), to: (SIMD3(9, 0, 4), end), t: 0.5)
        s.marker(blended.translation, Paint.yellow, radius: 0.25)
        let angle = s.num(base.angle(to: turned), "angle")
        let flat = base.isCoplanar(with: shifted)
        let tilted = base.isCoplanar(with: other)
        let lengths = [Vector2DMath.modulus(SIMD2(3, 4)), Vector3DMath.modulus(SIMD3(2, 3, 6))]
        s.note(
            "frames direct \(base.isDirect), mirrored direct \(mirrored.isDirect); angle to the "
                + "turned one \(angle), coplanar \(flat) and \(tilted); halfway translation "
                + "\(blended.translation), lengths \(lengths)")
    }

    private static func planar(_ s: DemoScene) throws {
        let shape: [SIMD2<Double>] = [
            SIMD2(1, 1), SIMD2(3, 1), SIMD2(3, 2), SIMD2(2, 2), SIMD2(2, 3), SIMD2(1, 3),
        ]
        try s.outline(shape, Paint.white)
        let stretch = try s.require(
            GeneralTransform2D.affinity(axisOrigin: .zero, axisDirection: SIMD2(1, 0), ratio: 2),
            "affinity about x")
        let squash = try s.require(
            GeneralTransform2D.affinity(axisOrigin: .zero, axisDirection: SIMD2(0, 1), ratio: -1.5),
            "affinity about y")
        let both = stretch.multiplied(by: squash)
        let back = try s.require(both.inverted(), "inverse")
        for (i, transform) in [stretch, squash, both].enumerated() {
            try s.outline(shape.map(transform.transformPoint), Paint.series(i))
        }
        let error = shape.map { Vector2DMath.modulus(back.transformPoint(both.transformPoint($0)) - $0) }
        s.expect((error.max() ?? 1) < 1e-9, "the inverse to undo the transform")

        let rotation = Matrix2D.rotation(angle: .pi / 3)
        let m = Matrix2D.multiply(rotation, Matrix2D.scale(1.5))
        let inverse = try s.require(Matrix2D.invert(m), "inverse matrix")
        let identity = Matrix2D.multiply(m, inverse)
        try s.outline(
            shape.map { SIMD2(m[0] * $0.x + m[1] * $0.y, m[2] * $0.x + m[3] * $0.y) },
            Paint.yellow)
        s.note(
            "determinant \(s.num(Matrix2D.determinant(m), "determinant")), identity "
                + "\(identity.map { s.num($0, "entry") }.joined(separator: " ")) (of "
                + "\(Matrix2D.identity().count)), transpose "
                + "\(Matrix2D.transpose(rotation).count) entries; translation \(both.translation), "
                + "matrix \(both.matrix)")
    }

    private static func graph(
        _ s: DemoScene, _ f: (Double) -> Double, over range: ClosedRange<Double>,
        _ color: SIMD4<Float>, at offset: SIMD2<Double>, scale: Double = 1
    ) throws {
        let points = (0...120).map { i in
            let x = range.lowerBound + (range.upperBound - range.lowerBound) * Double(i) / 120
            return SIMD2(x, f(x) * scale) + offset
        }
        try s.outline(points, color, closed: false)
        try s.outline(
            [SIMD2(range.lowerBound, 0) + offset, SIMD2(range.upperBound, 0) + offset], Paint.grey,
            closed: false)
    }

    private static func solvers(_ s: DemoScene) throws {
        let cubic: (Double) -> (value: Double, derivative: Double) = {
            ($0 * $0 * $0 - 3 * $0 + 1, 3 * $0 * $0 - 3)
        }
        try graph(s, { cubic($0).value }, over: -2.2...2.2, Paint.blue, at: .zero, scale: 0.4)
        let roots = MathSolver.findAllRoots(in: -2.5...2.5, samples: 50, function: cubic)
        for root in roots { s.marker(SIMD2(root, 0), Paint.red, radius: 0.09) }
        let bracketed = try s.require(
            MathSolver.bracketedRoot(in: 1...2, function: cubic), "bracketed root")
        let newton = try s.require(MathSolver.newtonRoot(guess: 2, function: cubic), "Newton")
        let near = try s.require(
            MathSolver.findRoot(near: -2, tolerance: 1e-10, maxIterations: 100, function: cubic),
            "root near -2")

        let bowl: (Double) -> Double = { pow($0 - 1, 2) * 0.5 - 1 }
        try graph(s, bowl, over: -1.5...3.5, Paint.orange, at: SIMD2(7, 0))
        let bracket = try s.require(
            MathSolver.bracketMinimum(a: -1, b: 0, function: bowl), "bracket")
        s.marker(SIMD2(bracket.b + 7, bracket.fb), Paint.yellow, radius: 0.09)
        let valley: ([Double]) -> (value: Double, gradient: [Double]) = { p in
            (pow(p[0] - 1, 2) + pow(p[1] + 2, 2), [2 * (p[0] - 1), 2 * (p[1] + 2)])
        }
        let frpr = try s.require(
            MathSolver.minimizeFRPR(startPoint: [4, 4], function: valley), "FRPR")
        let bfgs = try s.require(
            MathSolver.minimize(
                variables: 2, startPoint: [4, 4], tolerance: 1e-8, maxIterations: 100,
                function: valley), "minimum")
        let swarm = try s.require(
            MathSolver.particleSwarm(
                variables: 2, lower: [-5, -5], upper: [5, 5], steps: [0.1, 0.1], particles: 30,
                iterations: 80, function: { valley($0).value }), "particle swarm")

        let wave: (Double) -> Double = { sin($0) * exp(-$0 / 6) }
        try graph(s, wave, over: 0...10, Paint.green, at: SIMD2(-2, -4), scale: 1.5)
        let areas = [
            MathSolver.integrate(from: 0, to: 10, order: 30, function: wave),
            try s.require(MathSolver.integGauss(over: 0...10, function: wave), "Gauss").value,
            try s.require(MathSolver.integGaussAdaptive(over: 0...10, function: wave), "adaptive")
                .value,
            try s.require(MathSolver.integKronrod(over: 0...10, function: wave), "Kronrod").value,
            try s.require(
                MathSolver.integKronrodAdaptive(over: 0...10, function: wave), "adaptive Kronrod")
                .value,
            try s.require(MathSolver.integTanhSinh(over: 0...10, function: wave), "tanh-sinh").value,
            try s.require(MathSolver.kronrodIntegrate(over: 0...10, function: wave), "Kronrod 15")
                .value,
            try s.require(
                MathSolver.kronrodIntegrateAdaptive(over: 0...10, function: wave), "adaptive")
                .value,
        ]
        let square = try s.require(
            MathSolver.gaussMultipleIntegration(
                lower: [0, 0], upper: [1, 1], order: [8, 8], function: { $0[0] * $0[1] }),
            "double integral")
        let pair = try s.require(
            MathSolver.gaussSetIntegration(
                nEquations: 2, lower: [0], upper: [1], order: [8],
                function: { [$0[0], $0[0] * $0[0]] }), "set of integrals")

        // A line fitted by least squares through scattered points.
        let xs = (0..<10).map { Double($0) * 0.5 }
        let ys = xs.map { 0.6 * $0 + 1 + 0.25 * sin($0 * 7) }
        let fit = try s.require(
            MathSolver.leastSquares(
                matrix: xs.flatMap { [$0, 1] }, rows: xs.count, cols: 2, rhs: ys), "fit")
        for (x, y) in zip(xs, ys) { s.marker(SIMD2(x + 7, y - 5), Paint.cyan, radius: 0.09) }
        try s.outline(
            [SIMD2(7, fit[1] - 5), SIMD2(11.5, fit[0] * 4.5 + fit[1] - 5)], Paint.white,
            closed: false)
        let constrained = try s.require(
            MathSolver.uzawa(
                constraintMatrix: [1, 1], nConstraints: 1, nVars: 2, constraintRHS: [2],
                startPoint: [0, 0]), "Uzawa")
        let eigen = try s.require(
            MathSolver.eigenvalues(diagonal: [2, 2, 2], offDiagonal: [-1, -1]), "eigenvalues")
        let vectors = try s.require(
            MathSolver.eigenvaluesAndVectors(diagonal: [2, 2, 2], offDiagonal: [-1, -1]),
            "eigenvectors")

        let linear = try s.require(PolynomialSolver.linearRc4(a: 2, b: -4), "linear")
        let quadratic = try s.require(
            PolynomialSolver.quadraticRc4(a: 1, b: -3, c: 2), "quadratic")
        let third = try s.require(
            PolynomialSolver.cubicRc4(a: 1, b: -6, c: 11, d: -6), "cubic")
        let fourth = try s.require(
            PolynomialSolver.quarticRc4(a: 1, b: 0, c: -5, d: 0, e: 4), "quartic")

        s.expect(roots.count == 3 && fourth.count == 4, "3 and 4 roots")
        s.expect((areas.max() ?? 0) - (areas.min() ?? 0) < 1e-6, "the integrators to agree")
        s.note(
            "roots \(roots.map { s.num($0, "root") }.joined(separator: " ")), bracketed "
                + "\(s.num(bracketed.root, "root")) in \(bracketed.iterations), Newton "
                + "\(s.num(newton.root, "root")), near -2 \(s.num(near, "root")); minima "
                + "\(s.num(frpr.minimum, "FRPR")) \(s.num(bfgs.minimum, "BFGS")) "
                + "\(s.num(swarm.minimum, "swarm")); integral \(s.num(areas[0], "area", digits: 4)), "
                + "double \(s.num(square, "square")), set \(pair.map { s.num($0, "set") }); "
                + "fit \(s.num(fit[0], "slope")) x + \(s.num(fit[1], "intercept")); Uzawa "
                + "\(constrained.result); eigenvalues \(eigen.map { s.num($0, "eigen") }) "
                + "(\(vectors.eigenvectors.count) vectors); polynomial roots \(linear) "
                + "\(quadratic) \(third.count) \(fourth)")
    }

    private static func local(_ s: DemoScene) throws {
        let curve = try s.require(
            Curve3D.interpolate(points: [
                SIMD3(0, 0, 0), SIMD3(2, 2, 1), SIMD3(4, -1, 2), SIMD3(6, 1, 0),
            ]), "curve")
        try s.add(curve, Paint.white, "curve")
        let range = curve.domain
        for i in 1..<6 {
            let u = range.lowerBound + (range.upperBound - range.lowerBound) * Double(i) / 6
            let p = curve.point(at: u)
            let tangent = try s.require(curve.localTangent(at: u), "tangent")
            let normal = try s.require(curve.localNormal(at: u), "normal")
            try s.arrow(p, p + tangent, Paint.red)
            try s.arrow(p, p + normal, Paint.green)
            if let centre = curve.localCentreOfCurvature(at: u), simd_distance(centre, p) < 6 {
                try s.line([p, centre], Paint.grey, "radius of curvature")
                s.marker(centre, Paint.yellow, radius: 0.1)
            }
        }

        let torus = try s.require(
            Surface.torus(
                origin: SIMD3(11, 0, 0), axis: SIMD3(0, 0, 1), majorRadius: 3, minorRadius: 1),
            "torus")
        try s.add(torus, Paint.translucent(Paint.blue), "torus")
        var values: [String] = []
        for (u, v) in [(0.0, 0.0), (2.0, .pi / 2), (4.0, .pi)] {
            let curvature = try s.require(torus.localCurvatures(u: u, v: v), "curvatures")
            let directions = try s.require(
                torus.localCurvatureDirections(u: u, v: v), "curvature directions")
            let p = torus.point(atU: u, v: v)
            try s.arrow(p, p + directions.maxDirection * 1.5, Paint.red)
            try s.arrow(p, p + directions.minDirection * 1.5, Paint.green)
            values.append(
                "K \(s.num(curvature.gaussian, "gaussian")) H \(s.num(curvature.mean, "mean")) "
                    + "(\(s.num(curvature.minCurvature, "min")), "
                    + "\(s.num(curvature.maxCurvature, "max")))")
        }
        let onPlane = try s.require(
            ProjLib.projectLineOnPlane(
                planePoint: .zero, planeNormal: SIMD3(0, 0, 1), linePoint: SIMD3(0, -4, 3),
                lineDirection: SIMD3(1, 0, 0)), "line on a plane")
        try s.outline(
            [
                SIMD2(onPlane.locationX, onPlane.locationY),
                SIMD2(
                    onPlane.locationX + onPlane.directionX * 6,
                    onPlane.locationY + onPlane.directionY * 6),
            ], Paint.cyan, closed: false)
        let wrapped = try s.require(
            ProjLib.projectLineOnCylinder(
                cylinderPoint: .zero, cylinderAxis: SIMD3(0, 0, 1), cylinderRadius: 2,
                linePoint: SIMD3(2, 0, 0), lineDirection: SIMD3(0, 0, 1)), "line on a cylinder")
        let disc = try s.require(
            ProjLib.projectCircleOnPlane(
                planePoint: .zero, planeNormal: SIMD3(0, 0, 1), circleCenter: SIMD3(3, -7, 2),
                circleNormal: SIMD3(0, 0, 1), circleRadius: 1.5), "circle on a plane")
        try s.outline(
            (0..<48).map {
                let a = Double($0) / 48 * 2 * .pi
                return SIMD2(disc.centerX, disc.centerY) + SIMD2(cos(a), sin(a)) * disc.radius
            }, Paint.magenta)
        s.note(
            values.joined(separator: "; ")
                + "; on the cylinder at (\(s.num(wrapped.locationX, "u")), "
                + "\(s.num(wrapped.locationY, "v"))), circle radius \(s.num(disc.radius, "radius"))")
    }

    private static func boxEdges(_ corners: [SIMD3<Double>]) -> [[SIMD3<Double>]] {
        // Corners differing along one axis only are joined.
        var edges: [[SIMD3<Double>]] = []
        let lengths = corners.dropFirst().map { simd_distance($0, corners[0]) }.sorted()
        guard lengths.count == 7 else { return edges }
        for (i, a) in corners.enumerated() {
            let near = corners.enumerated().filter { $0.offset != i }
                .sorted { simd_distance($0.element, a) < simd_distance($1.element, a) }
                .prefix(3)
            for b in near where b.offset > i { edges.append([a, b.element]) }
        }
        return edges
    }

    private static func bounds(_ s: DemoScene) throws {
        let bar = try s.require(
            Shape.box(width: 6, height: 1.5, depth: 1)?.rotated(
                axis: SIMD3(0, 0, 1), angle: 0.6), "tilted bar")
        try s.add(bar, Paint.blue, "bar")
        func box(_ low: SIMD3<Double>, _ high: SIMD3<Double>) -> [[SIMD3<Double>]] {
            let z = [low.z, high.z]
            var lines: [[SIMD3<Double>]] = []
            for h in z {
                lines.append([
                    SIMD3(low.x, low.y, h), SIMD3(high.x, low.y, h), SIMD3(high.x, high.y, h),
                    SIMD3(low.x, high.y, h), SIMD3(low.x, low.y, h),
                ])
            }
            for x in [low.x, high.x] {
                for y in [low.y, high.y] { lines.append([SIMD3(x, y, low.z), SIMD3(x, y, high.z)]) }
            }
            return lines
        }
        let loose = try s.require(bar.boundingBox, "bounding box")
        try s.lines(box(loose.min, loose.max), Paint.grey, "bounding box")
        let tight = try s.require(bar.boundingBoxOptimal(), "optimal bounding box")
        try s.lines(box(tight.min, tight.max), Paint.white, "optimal box")
        let corners = try s.require(
            bar.orientedBoundingBoxCorners(optimal: true), "oriented box corners")
        try s.lines(boxEdges(corners), Paint.yellow, "oriented box")
        let oriented = try s.require(bar.orientedBoundingBox(optimal: true), "oriented box")
        let detailed = try s.require(bar.orientedBoundingBoxDetailed(), "detailed box")
        s.marker(oriented.center, Paint.red, radius: 0.2)

        let other = try s.require(
            Shape.cylinder(radius: 0.5, height: 3)?.translated(by: SIMD3(0, 0, -1)), "tool")
        let valid = bar.isBooleanValid() && bar.isBooleanValidWith(other)
        let drilled = try s.require(bar.subtracting(other), "drilled bar")
        let bore = drilled.subShapes(ofType: .face).filter {
            $0.recognizeCanonicalSurface().type == .cylinder
        }
        let healed = try s.require(drilled.defeature(faces: bore), "defeatured")
        try s.add(drilled, Paint.orange, at: SIMD3(8, 0, 0), "drilled")
        try s.add(healed, Paint.green, at: SIMD3(16, 0, 0), "hole removed")

        let matrix = try s.require(
            TransformMatrix3D([1, 0, 0, 0, 0, 1, 0, 7, 0, 0, 1, 0]), "matrix")
        let moved = try s.require(bar.transformed(byMatrix: matrix), "moved by a matrix")
        try s.add(moved, Paint.purple, "moved by a matrix")
        let text = try s.require(bar.toBREPString(), "BREP string")
        let parsed = try s.require(Shape.fromBREPString(text), "parsed BREP")
        try s.add(parsed, Paint.cyan, at: SIMD3(8, 7, 0), "read from a string")

        let edges = bar.subShapes(ofType: .edge)
        let shared = try s.require(edges.first, "edge").commonVertex(with: edges[1])
        let same = Shape.commonVertex(edge1: edges[0], edge2: edges[1])
        if let shared { s.marker(shared, Paint.magenta, radius: 0.25) }
        let face = try s.require(bar.subShapes(ofType: .face).first, "face")
        let flags =
            "\(edges[0].edgeSameParameter) \(edges[0].edgeSameRange) \(edges[0].edgeIsGeometric) "
            + "\(face.faceNaturalRestriction) \(face.faceIsGeometric)"
        let sewing = try s.require(SewingBuilder(), "sewing")
        for f in bar.subShapes(ofType: .face) { sewing.add(f) }
        sewing.perform()
        let multiple = sewing.multipleEdgeCount
        _ = sewing.multipleEdge(at: 0)

        s.note(
            "half sizes \(oriented.halfSizes), detailed \(s.num(detailed.xHalfSize, "half size")); "
                + "boolean valid \(valid), removed \(bore.count) face(s); tolerance "
                + "\(bar.toleranceValue(mode: .maximum)), over count "
                + "\(bar.toleranceOverCount(value: 1e-8)), in range "
                + "\(bar.toleranceInRangeCount(min: 0, max: 1)); negative "
                + "\(moved.isTransformNegative); shared vertex \(shared != nil && same != nil); "
                + "flags \(flags); \(multiple) multiple edges; distances "
                + "\(PlaneGeometry.distanceToPoint(planeOrigin: .zero, planeNormal: SIMD3(0, 0, 1), point: SIMD3(1, 1, 5))) and "
                + "\(LineGeometry.distanceToPoint(linePoint: .zero, lineDirection: SIMD3(0, 0, 1), point: SIMD3(3, 4, 5))); "
                + "length factor \(UnitsConversion.lengthFactor(igesUnit: 2)), inch in mm "
                + "\(UnitsConversion.lengthUnitScale(from: .inch, to: .millimeter)), "
                + "\(UnitsConversion.dumpLengthUnit(.inch) ?? "?")")
    }
}
