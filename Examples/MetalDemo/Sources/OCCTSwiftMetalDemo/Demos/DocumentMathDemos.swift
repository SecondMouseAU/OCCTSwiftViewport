// DocumentMathDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Document-Math-Bounds.md and Document-Math-Solvers.md: linear algebra and
// polynomial roots, analytic intersections, quaternions, face-local queries, bounding
// volumes, curve conversions, the plate solver and the system utilities.

import Foundation
import OCCTSwift
import simd

@MainActor
enum DocumentMathDemos {
    static let all: [Demo] = [
        Demo(.documentMath, "linear", "Linear Algebra and Roots", view: .top, linear),
        Demo(.documentMath, "intersections", "Analytic Intersections", intersections),
        Demo(.documentMath, "rotations", "Quaternions", rotations),
        Demo(.documentMath, "faces", "Face and Edge Queries", faces),
        Demo(.documentMath, "volumes", "Bounding Volumes and Labels", volumes),
        Demo(.documentMath, "conversions", "Curve and Surface Conversions", conversions),
        Demo(.documentMath, "system", "System Utilities", system),
    ]

    private static func linear(_ s: DemoScene) throws {
        // Two lines, as a 2 x 2 system, solved four ways.
        let matrix = [2.0, 1.0, 1.0, -1.0]
        let rhs = [5.0, 1.0]
        for (row, x) in [(0, 0.0), (1, 0.0)] {
            let a = matrix[row * 2], b = matrix[row * 2 + 1]
            try s.outline(
                [SIMD2(x, (rhs[row] - a * x) / b), SIMD2(x + 4, (rhs[row] - a * (x + 4)) / b)],
                Paint.series(row), closed: false)
        }
        let solutions = [
            try s.require(MathGauss.solve(matrix: matrix, rhs: rhs), "Gauss"),
            try s.require(MathCrout.solve(matrix: matrix, rhs: rhs), "Crout"),
            try s.require(MathSVD.solve(matrix: matrix, rows: 2, cols: 2, rhs: rhs), "SVD"),
            try s.require(
                MathHouseholder.solve(matrix: matrix, rows: 2, cols: 2, rhs: rhs), "Householder"),
        ]
        s.marker(SIMD2(solutions[0][0], solutions[0][1]), Paint.yellow, radius: 0.15)
        let determinants = [
            try s.require(MathGauss.determinant(matrix: matrix, n: 2), "Gauss determinant"),
            try s.require(MathCrout.determinant(matrix: matrix, n: 2), "Crout determinant"),
        ]
        s.expect(
            solutions.allSatisfy { abs($0[0] - 2) < 1e-9 && abs($0[1] - 1) < 1e-9 },
            "x = 2, y = 1 from all four")

        // The ellipse x' M x = 1 has its axes set by the eigenvalues of M.
        let symmetric = [2.0, 1.0, 1.0, 2.0]
        let values = try s.require(
            MathJacobi.eigenvalues(matrix: symmetric, n: 2), "Jacobi eigenvalues")
        let axes = values.map { 2 / $0.squareRoot() }
        try s.outline(
            (0..<72).map {
                let t = Double($0) / 72 * 2 * .pi
                let a = SIMD2(1.0, 1.0) / 2.0.squareRoot(), b = SIMD2(-1.0, 1.0) / 2.0.squareRoot()
                return SIMD2(8, 1) + a * (axes[1] * cos(t)) + b * (axes[0] * sin(t))
            }, Paint.green)

        let stored = MathMatrix(rows: 2, cols: 2)
        for row in 0..<2 {
            for col in 0..<2 {
                _ = stored.setValue(row: row + 1, col: col + 1, value: symmetric[row * 2 + col])
            }
        }
        let before = try s.require(stored.determinant, "matrix determinant")
        stored.multiply(by: 2)
        _ = stored.transpose()
        _ = stored.invert()
        let entry = stored.value(row: 1, col: 1)

        // x^3 - 2x^2 - x + 2 = (x - 2)(x - 1)(x + 1)
        let coefficients = [1.0, -2.0, -1.0, 2.0]
        let roots = try s.require(
            MathPolynomialRoots.solve(coefficients: coefficients), "polynomial roots")
        let other = PolynomialSolver.laguerreRoots(coefficients: coefficients)
        let poly = { (x: Double) in x * x * x - 2 * x * x - x + 2 }
        try s.outline(
            (0...80).map {
                let x = -1.4 + 4.0 * Double($0) / 80
                return SIMD2(x + 2, poly(x) - 5)
            }, Paint.purple, closed: false)
        try s.outline([SIMD2(0, -5), SIMD2(5, -5)], Paint.grey, closed: false)
        for root in roots { s.marker(SIMD2(root + 2, -5), Paint.red, radius: 0.12) }
        s.note(
            "solution \(solutions[0].map { s.num($0, "x") }), determinants "
                + "\(determinants.map { s.num($0, "det") }), eigenvalues "
                + "\(values.map { s.num($0, "eigen") }); matrix \(stored.rows) x \(stored.cols) "
                + "square \(stored.isSquare), determinant \(s.num(before, "determinant")), "
                + "inverse entry \(s.num(entry, "entry")); roots \(roots.map { s.num($0, "root") }), "
                + "Laguerre \(other.count)")
    }

    private static func intersections(_ s: DemoScene) throws {
        let z = SIMD3<Double>(0, 0, 1)
        func line(_ origin: SIMD3<Double>, _ direction: SIMD3<Double>) throws {
            try s.line(
                [origin - direction * 5, origin + direction * 5], Paint.white, "intersecting line")
        }
        let sphere = try s.require(Surface.sphere(center: .zero, radius: 2), "sphere")
        try s.add(sphere, Paint.translucent(Paint.blue), "sphere")

        try line(SIMD3(0, 0, 0.5), SIMD3(1, 0, 0))
        let onSphere = IntAna.lineSphere(
            lineOrigin: SIMD3(0, 0, 0.5), lineDir: SIMD3(1, 0, 0), sphereCenter: .zero,
            sphereAxis: z, radius: 2)
        let onPlane = IntAna.linePlane(
            lineOrigin: SIMD3(0, 0, 0.5), lineDir: SIMD3(1, 0, 0), planeOrigin: SIMD3(4, 0, 0),
            planeNormal: SIMD3(1, 0, 0))
        try s.points(onSphere.points + onPlane.points, Paint.red, radius: 0.18, "line hits")
        let torusHits = IntAna.lineTorus(
            lineOrigin: SIMD3(8, 0, 0), lineDir: SIMD3(1, 0, 0), torusCenter: SIMD3(8, 0, 0),
            torusAxis: z, majorRadius: 2.5, minorRadius: 0.6)
        try line(SIMD3(8, 0, 0), SIMD3(1, 0, 0))
        try s.add(
            Surface.torus(origin: SIMD3(8, 0, 0), axis: z, majorRadius: 2.5, minorRadius: 0.6),
            Paint.translucent(Paint.purple), "torus")
        try s.points(torusHits, Paint.red, radius: 0.18, "torus hits")

        let slice = IntAna.planeSphere(
            planeOrigin: SIMD3(0, 0, -1), planeNormal: z, sphereCenter: .zero, sphereAxis: z,
            radius: 2)
        for circle in slice.circles {
            try s.add(
                Curve3D.circle(center: circle.center, normal: circle.axis, radius: circle.radius),
                Paint.yellow, "intersection circle")
        }
        let cross = IntAna.planePlane(
            p1Origin: SIMD3(0, 0, -1), p1Normal: z, p2Origin: SIMD3(0, 4, 0),
            p2Normal: SIMD3(0, 1, 0))
        for found in cross.lines { try line(found.origin, found.direction) }
        let corner = try s.require(
            IntAna.threePlanes(
                p1Origin: SIMD3(1, 0, 0), p1Normal: SIMD3(1, 0, 0), p2Origin: SIMD3(0, 2, 0),
                p2Normal: SIMD3(0, 1, 0), p3Origin: SIMD3(0, 0, 3), p3Normal: z), "corner")
        s.marker(corner, Paint.green, radius: 0.25)
        let flat = Conic2D.lineCircleIntersection(
            linePoint: SIMD2(-3, -6), lineDir: SIMD2(1, 0), circleCenter: SIMD2(0, -5),
            circleDir: SIMD2(1, 0), radius: 2)
        try s.outline([SIMD2(-3, -6), SIMD2(3, -6)], Paint.cyan, closed: false)
        try s.add(
            Curve2D.circle(center: SIMD2(0, -5), radius: 2), Paint.cyan, "circle")
        for p in flat { s.marker(p, Paint.red, radius: 0.18) }
        let conics = [
            Conic2D.circle(center: .zero, direction: SIMD2(1, 0), radius: 2),
            Conic2D.line(point: .zero, direction: SIMD2(1, 1)),
            Conic2D.ellipse(center: .zero, direction: SIMD2(1, 0), majorRadius: 3, minorRadius: 1),
        ].compactMap { $0 }
        s.expect(corner == SIMD3(1, 2, 3) && flat.count == 2, "the corner at 1, 2, 3")
        s.note(
            "line: \(onSphere.points.count) sphere, \(onPlane.points.count) plane, "
                + "\(torusHits.count) torus hits (parallel \(onPlane.isParallel), inside "
                + "\(onPlane.isInQuadric)); plane-sphere \(slice.resultType) with \(slice.count), "
                + "plane-plane \(cross.resultType); conic coefficients of the circle "
                + "\(conics.first.map { "\($0.a) \($0.c) \($0.f)" } ?? "?") (\(conics.count) conics)")
    }

    private static func rotations(_ s: DemoScene) throws {
        let turn = Quaternion.fromAxisAngle(axis: SIMD3(0, 0, 1), angle: .pi / 8)
        var accumulated = Quaternion.fromAxisAngle(axis: SIMD3(0, 0, 1), angle: 0)
        for i in 0..<12 {
            let tip = accumulated.rotate(SIMD3(3, 0, 0))
            try s.arrow(SIMD3(0, 0, Double(i) * 0.3), tip + SIMD3(0, 0, Double(i) * 0.3), Paint.series(i))
            accumulated = accumulated.multiplied(by: turn)
        }
        accumulated.normalize()
        let aim = Quaternion.fromVectors(from: SIMD3(1, 0, 0), to: SIMD3(1, 1, 1))
        try s.arrow(SIMD3(8, 0, 0), SIMD3(8, 0, 0) + aim.rotate(SIMD3(4, 0, 0)), Paint.white)
        let euler = aim.getEulerAngles(order: 2)
        let rebuilt = Quaternion.fromAxisAngle(axis: SIMD3(1, 0, 0), angle: 0)
        rebuilt.setEulerAngles(order: 2, alpha: euler.alpha, beta: euler.beta, gamma: euler.gamma)
        let p = SIMD3(8, 0, 0) + rebuilt.rotate(SIMD3(4, 0, 0))
        s.marker(p, Paint.yellow, radius: 0.3)
        let axis = turn.axisAngle
        let components = aim.components
        s.expect(
            simd_distance(rebuilt.rotate(SIMD3(1, 0, 0)), aim.rotate(SIMD3(1, 0, 0))) < 1e-9,
            "the Euler angles to rebuild the rotation")
        s.note(
            "axis \(axis.axis) angle \(s.num(axis.angle, "angle")), accumulated "
                + "\(s.num(accumulated.rotationAngle, "angle")); Euler "
                + "\(s.num(euler.alpha, "alpha")) \(s.num(euler.beta, "beta")) "
                + "\(s.num(euler.gamma, "gamma")); w \(s.num(components.w, "w")), matrix of "
                + "\(aim.matrix.count)")
    }

    private static func faces(_ s: DemoScene) throws {
        let cylinder = try s.require(Shape.cylinder(radius: 2, height: 4), "cylinder")
        try s.add(cylinder, Paint.translucent(Paint.steel, 0.4), "cylinder")
        let side = try s.require(
            cylinder.subShapes(ofType: .face).first {
                $0.recognizeCanonicalSurface().type == .cylinder
            }, "side face")
        var rows: [String] = []
        for (u, v) in [(0.0, 1.0), (1.5, 2.0), (3.0, 3.0)] {
            let p = try s.require(side.faceLPropValue(u: u, v: v), "point")
            let n = try s.require(side.faceLPropNormal(u: u, v: v), "normal")
            let du = try s.require(side.faceLPropTangentU(u: u, v: v), "tangent U")
            let dv = try s.require(side.faceLPropTangentV(u: u, v: v), "tangent V")
            try s.arrow(p, p + n, Paint.red)
            try s.arrow(p, p + du, Paint.green)
            try s.arrow(p, p + dv, Paint.blue)
            rows.append(
                "K \(s.num(side.faceLPropGaussianCurvature(u: u, v: v), "gaussian")) H "
                    + "\(s.num(side.faceLPropMeanCurvature(u: u, v: v), "mean")) "
                    + "(\(s.num(side.faceLPropMinCurvature(u: u, v: v), "min")), "
                    + "\(s.num(side.faceLPropMaxCurvature(u: u, v: v), "max"))) umbilic "
                    + "\(side.faceLPropIsUmbilic(u: u, v: v) == true)")
        }
        let rim = try s.require(
            cylinder.subShapes(ofType: .edge).first { $0.recognizeCanonicalCurve().type == .circle },
            "rim edge")
        let tangent = try s.require(rim.edgeTangent(at: 1), "edge tangent")
        let curvature = try s.require(rim.edgeCurvatureLP(at: 1), "edge curvature")

        let block = try s.require(Shape.box(width: 3, height: 3, depth: 3), "block")
        let states = [SIMD3<Double>(0, 0, 0), SIMD3(9, 0, 0), SIMD3(1.5, 0, 0)].map {
            block.classifyPoint($0)
        }
        let inside = block.classifyPoint2D(faceIndex: 1, u: 0, v: 0)
        let drafted = try s.require(
            block.draftModification(
                faceIndex: 1, direction: SIMD3(0, 0, 1), angle: 0.15,
                neutralPlaneOrigin: SIMD3(0, 0, -1.5), neutralPlaneNormal: SIMD3(0, 0, 1)),
            "drafted block")
        try s.add(drafted, Paint.orange, at: SIMD3(7, 0, 0), "drafted face")

        let ball = try s.require(Shape.sphere(radius: 2), "ball")
        let projection = try s.require(NormalProjection(target: ball), "normal projection")
        let above = try s.require(
            Wire.line(from: SIMD3(-1.5, 0.3, 4), to: SIMD3(1.5, 0.3, 4)).flatMap(Shape.fromWire),
            "line above")
        projection.add(above)
        s.expect(projection.build(), "a normal projection")
        try s.add(ball, Paint.translucent(Paint.blue, 0.4), at: SIMD3(0, 8, 0), "ball")
        try s.add(above, Paint.white, at: SIMD3(0, 8, 0), "line above")
        try s.add(projection.result, Paint.yellow, at: SIMD3(0, 8, 0), "projected line")

        let domain = block.faceDomainEdgeCount(faceIndex: 1)
        let restrict = block.faceRestrictAlgo(faceIndex: 1)
        let loops = block.buildLoops(faceIndex: 1)
        let span = block.edgeProjAux(faceIndex: 1, edgeIndex: 1)
        let fixed = block.fixIntersectingWires(faceIndex: 1)
        s.note(
            rows.joined(separator: "; ")
                + "; rim tangent \(tangent), curvature \(s.num(curvature, "curvature")); "
                + "\(side.shapeTypeString); points are \(states), uv \(inside); face edges \(domain), "
                + "restrictions \(restrict), loops \(loops), edge span "
                + "\(span.map { "\(s.num($0.first, "first")) to \(s.num($0.last, "last"))" } ?? "?"), "
                + "wires fixed \(fixed)")
    }

    private static func volumes(_ s: DemoScene) throws {
        let part = try s.require(
            Shape.box(width: 4, height: 1, depth: 1)?.rotated(axis: SIMD3(0, 0, 1), angle: 0.7),
            "part")
        try s.add(part, Paint.blue, "part")
        let box = try s.require(OBB.fromShape(part), "oriented box")
        // OBB exposes its centre and half sizes, not its axes, so membership is sampled.
        var inside: [SIMD3<Double>] = []
        for i in -10...10 {
            for j in -10...10 {
                let p = box.center + SIMD3(Double(i) * 0.25, Double(j) * 0.25, 0)
                if !box.isOut(point: p) { inside.append(p) }
            }
        }
        try s.points(inside, Paint.white, radius: 0.05, "points inside the oriented box")
        let far = OBB(
            center: SIMD3(8, 0, 0), xDir: SIMD3(1, 0, 0), yDir: SIMD3(0, 1, 0),
            zDir: SIMD3(0, 0, 1), hx: 1, hy: 1, hz: 1)
        let before = far.isOut(box)
        far.enlarge(by: 0.5)
        let after = far.isOut(box)
        try s.add(
            Shape.box(width: 3, height: 3, depth: 3), Paint.translucent(Paint.orange),
            at: SIMD3(8, 0, 0), "far box")
        let outside = box.isOut(point: SIMD3(9, 9, 9))

        let boxes = (0..<5).map { i in
            let x = Double(i) * 2
            return [x, 5, 0, x + 1.5, 6.5, 1.5]
        }
        let sorted = BoundSortBox(boxes: boxes)
        let hits = sorted.compare(xmin: 1, ymin: 5, zmin: 0, xmax: 5, ymax: 6, zmax: 1)
        for (i, b) in boxes.enumerated() {
            try s.add(
                Shape.box(origin: SIMD3(b[0], b[1], b[2]), width: 1.5, height: 1.5, depth: 1.5),
                hits.contains(i) ? Paint.green : Paint.grey, "sorted box \(i)")
        }

        let range = Range(min: 1, max: 5)
        let second = Range(min: 3, max: 9)
        range.common(second)
        range.enlarge(by: 0.5)
        range.add(8)
        range.trimFrom(3)
        range.trimTo(6)
        let empty = Range()
        empty.add(second)
        let image = ShapeImage()
        let replacement = try s.require(part.translated(by: SIMD3(0, 0, 3)), "replacement")
        image.setRoot(part)
        image.bind(old: part, new: replacement)
        let tracked = "\(image.hasImage(part)) \(image.isImage(replacement))"
        image.clear()

        let document = try s.require(Document.create(), "document")
        let label = try s.require(document.createLabel(), "label").labelId
        s.expect(document.setConstraint(labelId: label), "a constraint")
        _ = document.constraintSetType(labelId: label, type: .parallel)
        _ = document.constraintSetVerified(labelId: label, verified: true)
        let constraint =
            "\(document.constraintGetType(labelId: label).map { "\($0)" } ?? "?") verified "
            + "\(document.constraintGetVerified(labelId: label)) planar "
            + "\(document.constraintIsPlanar(labelId: label)) dimension "
            + "\(document.constraintIsDimension(labelId: label)) over "
            + "\(document.constraintNbGeometries(labelId: label))"
        _ = document.constraintClearGeometries(labelId: label)
        let other = try s.require(document.createLabel(), "reference label").labelId
        _ = document.setPattern(labelId: other)
        _ = document.setAssemblyItemRef(labelId: other, itemPath: "0:1:1:1")
        _ = document.assemblyItemRefSetSubshape(labelId: other, index: 2)
        let reference =
            "\(document.assemblyItemRefPath(labelId: other) ?? "?") sub "
            + "\(document.assemblyItemRefGetSubshape(labelId: other) ?? -1) extra "
            + "\(document.assemblyItemRefHasExtra(labelId: other)) orphan "
            + "\(document.assemblyItemRefIsOrphan(labelId: other)) pattern "
            + "\(document.hasPattern(labelId: other))"
        _ = document.assemblyItemRefClearExtra(labelId: other)
        _ = document.insertNaming(labelId: label)
        let defined = document.namingIsDefined(labelId: label)

        s.note(
            "half sizes \(box.halfSizes), square extent \(s.num(box.squareExtent, "extent")), "
                + "void \(box.isVoid), far out \(before) then \(after), point out \(outside); "
                + "boxes hit \(hits); range \(range.bounds.map { "\($0.first)...\($0.last)" } ?? "?") "
                + "delta \(s.num(range.delta, "delta")) holds 4 \(range.contains(4)), void "
                + "\(range.isVoid), second \(empty.isVoid); image \(tracked); constraint "
                + "\(constraint); reference \(reference); naming defined \(defined)")
    }

    private static func conversions(_ s: DemoScene) throws {
        let segments: [[SIMD3<Double>]] = [
            [SIMD3(0, 0, 0), SIMD3(1, 3, 0), SIMD3(2, 0, 0)],
            [SIMD3(2, 0, 0), SIMD3(3, -3, 0), SIMD3(4, 0, 0)],
            [SIMD3(4, 0, 0), SIMD3(5, 3, 0), SIMD3(6, 0, 0)],
        ]
        for poles in segments { try s.line(poles, Paint.grey, "control polygon") }
        let joined = try s.require(CompBezierConverter.toBSpline(segments: segments), "B-spline")
        let curve = try s.require(
            Curve3D.bspline(
                poles: joined.poles, knots: joined.knots,
                multiplicities: joined.multiplicities.map { Int32($0) }, degree: joined.degree),
            "B-spline curve")
        try s.add(curve, Paint.yellow, "joined curve")
        let planar = try s.require(
            CompBezierConverter.toBSpline2d(
                segments: segments.map { $0.map { SIMD2($0.x, $0.y - 6) } }), "2D B-spline")
        try s.add(
            Curve2D.bspline(
                poles: planar.poles, knots: planar.knots,
                multiplicities: planar.multiplicities.map { Int32($0) }, degree: planar.degree),
            Paint.cyan, "joined 2D curve")

        let arcs: [(String, Curve2D?)] = [
            ("circle", Curve2D.fromCircleArc(centerX: 9, centerY: 0, radius: 2, u1: 0, u2: 4)),
            (
                "ellipse",
                Curve2D.fromEllipseArc(
                    centerX: 14, centerY: 0, majorRadius: 2.5, minorRadius: 1, u1: 0, u2: 5)
            ),
            (
                "hyperbola",
                Curve2D.fromHyperbolaArc(
                    centerX: 9, centerY: -6, majorRadius: 1, minorRadius: 1, u1: -1.5, u2: 1.5)
            ),
            (
                "parabola",
                Curve2D.fromParabolaArc(centerX: 14, centerY: -6, focal: 0.5, u1: -2, u2: 2)
            ),
        ]
        for (i, arc) in arcs.enumerated() { try s.add(arc.1, Paint.series(i), "\(arc.0) arc") }
        let through = [(0.0, -10.0), (2.0, -9.0), (4.0, -11.0), (6.0, -10.0)]
        let exact = try s.require(Curve2D.interpolate2D(points: through), "interpolation")
        let close = try s.require(Curve2D.approximate2D(points: through), "approximation")
        try s.add(exact, Paint.green, "interpolated")
        try s.add(close, Paint.magenta, offset: SIMD2(8, 0), "approximated")

        let z = SIMD3<Double>(0, 0, 1)
        let surfaces: [(String, Surface?)] = [
            ("sphere", Surface.fromSphere(origin: SIMD3(0, 9, 0), axis: z, radius: 2)),
            (
                "cylinder",
                Surface.fromCylinder(
                    origin: SIMD3(5, 9, 0), axis: z, radius: 1.5, u1: 0, u2: 4, v1: 0, v2: 3)
            ),
            (
                "cone",
                Surface.fromCone(
                    origin: SIMD3(10, 9, 0), axis: z, semiAngle: 0.4, refRadius: 1, u1: 0, u2: 5,
                    v1: 0, v2: 3)
            ),
            (
                "torus",
                Surface.fromTorus(origin: SIMD3(16, 9, 0), axis: z, majorRadius: 2, minorRadius: 0.6)
            ),
        ]
        for (i, surface) in surfaces.enumerated() {
            try s.add(surface.1, Paint.series(i), "\(surface.0) surface")
        }

        let solver = PlateSolver()
        for u in [0.0, 1.0] {
            for v in [0.0, 1.0] { solver.loadPinpoint(u: u, v: v, position: .zero) }
        }
        solver.loadPinpoint(u: 0.5, v: 0.5, position: SIMD3(0, 0, 2))
        solver.loadDerivativeConstraint(
            u: 0.5, v: 0.5, value: SIMD3(0, 0, 0), derivativeOrderU: 1, derivativeOrderV: 0)
        s.expect(solver.solve(order: 4), "a solved plate")
        let grid = (0...10).map { i in
            (0...10).map { j in
                let u = Double(i) / 10, v = Double(j) / 10
                return SIMD3(u * 4, v * 4, 0) + solver.evaluate(u: u, v: v) + SIMD3(20, -4, 0)
            }
        }
        try s.lines(
            grid + (0...10).map { j in grid.map { $0[j] } }, Paint.orange, "plate deflection")
        let box = solver.uvBox
        let slope = solver.evaluateDerivative(u: 0.5, v: 0.25, derivativeOrderU: 0, derivativeOrderV: 1)
        s.note(
            "degree \(joined.degree) with \(joined.poles.count) poles; plate done \(solver.isDone), "
                + "continuity \(solver.continuity), uv \(box.umin)...\(box.umax), slope "
                + "\(s.num(slope.z, "slope"))")
    }

    private static func system(_ s: DemoScene) throws {
        let precision = [
            OCCTPrecision.confusion, OCCTPrecision.angular, OCCTPrecision.intersection,
            OCCTPrecision.approximation, OCCTPrecision.pConfusion,
        ]
        // Bar heights are orders of magnitude above 1e-13.
        try s.bars(precision.map { log10($0) + 13 }, at: .zero, "precision values")
        let timer = Timer()
        timer.start()
        let wall = Timer.wallClockTime
        var shapes = 0
        for i in 1...40 {
            if Shape.sphere(radius: Double(i)) != nil { shapes += 1 }
        }
        timer.stop()
        let elapsed = timer.elapsedTime
        timer.reset()

        let name = "OCCT_DEMO_VARIABLE"
        s.expect(Environment.set(name, value: "42"), "a set variable")
        let value = Environment.get(name)
        Environment.remove(name)
        let removed = Environment.get(name) == nil

        let path = "/tmp/parts/bracket.step"
        let parsed =
            "name \(OSDPath.name(path) ?? "?"), extension \(OSDPath.fileExtension(path) ?? "?"), "
            + "folder \(OSDPath.folder(path) ?? "?"), trek \(OSDPath.trek(path) ?? "?"), system "
            + "\(OSDPath.systemName(path) ?? "?"), split "
            + "\(OSDPath.folderAndFile(path).map { "\($0.folder) + \($0.file)" } ?? "?"), valid "
            + "\(OSDPath.isValid(path)), unix \(OSDPath.isUnixPath(path)), absolute "
            + "\(OSDPath.isAbsolute(path)), relative \(OSDPath.isRelative(path))"
        let cpu = CPUTime.processCPU()
        let thread = CPUTime.threadCPU()
        let memory = [
            Double(MemInfo.heapUsage), Double(MemInfo.workingSet), MemInfo.heapUsageMiB,
        ]
        let disk = [Double(DiskInfo.size()), Double(DiskInfo.freeSpace())]
        try s.bars(disk, Paint.cyan, at: SIMD3(0, 4, 0), "disk size and free space")
        s.expect(value == "42" && removed, "the variable read and removed")
        s.note(
            "\(shapes) shapes in \(s.num(elapsed, "seconds", digits: 4)) s (wall "
                + "\(wall > 0)); CPU \(s.num(cpu.user, "user")) user, "
                + "\(s.num(thread.user, "thread")) thread; heap \(s.num(memory[2], "MiB")) MiB "
                + "(\(Int(memory[0])) bytes, working set \(Int(memory[1])), info "
                + "\(MemInfo.infoString?.count ?? 0) characters); process \(ProcessInfo.processId > 0), "
                + "user \(ProcessInfo.userName != nil), executable "
                + "\(ProcessInfo.executablePath != nil && ProcessInfo.executableFolder != nil); disk "
                + "valid \(DiskInfo.isValid(path: "/")) name \(DiskInfo.name() ?? "?"); "
                + "infinite \(OCCTPrecision.isInfinite(OCCTPrecision.infinite)); \(parsed)")
    }
}
