// DocumentBuilderDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Document-Builders-Fillet.md, Document-Analysis-Builders.md,
// Document-Mesh-Fixing.md and Document-Completions.md: fillet and chamfer builders, bounding
// volumes and transforms, shape fixing, projection and distance queries, mass properties and
// the file and host services.

import Foundation
import OCCTSwift
import simd

@MainActor
enum DocumentBuilderDemos {
    static let all: [Demo] = [
        Demo(.documentBuilders, "fillets", "Fillet and Chamfer Builders", fillets),
        Demo(.documentBuilders, "bounds", "Bounds and Transforms", bounds),
        Demo(.documentBuilders, "constructors", "Curve, Law and Face Constructors", constructors),
        Demo(.documentBuilders, "fixing", "Wire and Face Fixing", fixing),
        Demo(.documentBuilders, "projection", "Projection, Distance and Helices", projection),
        Demo(.documentBuilders, "properties", "Properties and Axes", properties),
        Demo(.documentBuilders, "services", "Files, Resources and Explorer", services),
    ]

    private static func fillets(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 6, height: 5, depth: 4), "box")
        let fillet = try s.require(FilletBuilder(shape: box), "fillet builder")
        let first = try s.require(box.edge(at: 0), "first edge")
        let second = try s.require(box.edge(at: 6), "second edge")
        s.expect(fillet.addEdge(first, radius: 0.8), "a filleted edge")
        s.expect(fillet.addEdge(second, radius1: 0.3, radius2: 1.2), "a variable fillet")
        fillet.setParams(tang: 1e-2, tesp: 1e-4, t2d: 1e-5, tApp3d: 1e-4, tApp2d: 1e-5, fleche: 1e-4)
        fillet.setContinuity(1, angularTolerance: 0.01)
        fillet.setFilletShape(0)
        let contour = fillet.contour(for: first)
        _ = fillet.setRadius(1, contour: contour, edge: first)
        let before =
            "contour \(contour) of \(fillet.contourCount): \(fillet.edgeCount(contour: contour)) "
            + "edge, radius \(s.num(fillet.radius(contour: contour), "radius")), length "
            + "\(s.num(fillet.length(contour: contour), "length")), constant "
            + "\(fillet.isConstant(contour: contour)), closed \(fillet.isClosed(contour: contour)) "
            + "\(fillet.isClosedAndTangent(contour: contour))"
        let filleted = try s.require(fillet.build(), "filleted box")
        try s.add(filleted, Paint.blue, "filleted box")
        let history =
            "surfaces \(fillet.surfaceCount), generated \(fillet.generated(from: box).count), "
            + "modified \(fillet.modified(from: box).count), deleted \(fillet.isDeleted(box)), "
            + "has result \(fillet.hasResult), faults \(fillet.faultyContourCount) "
            + "\(fillet.faultyVertexCount), bad shape \(fillet.badShape != nil), filletShape "
            + "\(fillet.filletShape), bounds "
            + "\(fillet.getBounds(contour: contour, edge: first) != nil), law "
            + "\(fillet.getLaw(contour: contour, edge: first) != nil), computed "
            + "\(fillet.computedSurfaceCount(contour: contour)), status "
            + "\(fillet.stripeStatus(contour: contour))"
        _ = fillet.removeEdge(second)
        fillet.reset()
        // resetContour() before a build: after one, resetContour() then reset() crashes.
        let unbuilt = try s.require(FilletBuilder(shape: box), "unbuilt builder")
        _ = unbuilt.addEdge(first, radius: 0.5)
        unbuilt.resetContour(1)

        let simulated = try s.require(FilletBuilder(shape: box), "simulated builder")
        _ = simulated.addEdge(first, radius: 0.5)
        let start = try s.require(simulated.firstVertex(contour: 1), "first vertex")
        let end = try s.require(simulated.lastVertex(contour: 1), "last vertex")
        _ = simulated.setRadius(0.7, contour: 1, vertex: start)
        _ = simulated.setTwoRadii(0.4, 0.6, contour: 1, edgeInContour: 1)
        _ = simulated.setLaw(
            contour: 1, edge: first,
            law: try s.require(LawFunction.linear(from: 0.4, to: 0.9), "law"))
        simulated.simulate(contour: 1)
        let span =
            "abscissas \(s.num(simulated.abscissa(contour: 1, vertex: end), "abscissa")) "
            + "\(s.num(simulated.relativeAbscissa(contour: 1, vertex: end), "relative")), "
            + "\(simulated.simulatedSurfaceCount(contour: 1)) simulated, first edge "
            + "\(simulated.edge(contour: 1, index: 1) != nil), faulty "
            + "\(simulated.faultyContour(index: 1)) \(simulated.faultyVertex(index: 1) != nil)"

        let chamfer = try s.require(ChamferBuilder(shape: box), "chamfer builder")
        let face = try s.require(box.face(at: 0), "face")
        let onFace = try s.require(box.edgesInFace(at: 0).first, "edge of the face")
        chamfer.setMode(.classic)
        s.expect(chamfer.addEdge(onFace, distance: 0.6), "a chamfered edge")
        let other = try s.require(box.edge(at: 6), "other edge")
        _ = chamfer.addEdge(other, distance: 0.8)
        let index = chamfer.contour(for: onFace)
        _ = chamfer.setDistance(0.7, contour: index, face: face)
        _ = chamfer.setDistances(0.6, 0.9, contour: index, face: face)
        _ = chamfer.setDistAngle(distance: 0.6, angle: 0.6, contour: index, face: face)
        let start2 = try s.require(chamfer.firstVertex(contour: index), "first vertex")
        let kinds =
            "symmetric \(chamfer.isSymmetric(contour: index)), two distances "
            + "\(chamfer.isTwoDistances(contour: index)), distance-angle "
            + "\(chamfer.isDistanceAngle(contour: index)) "
            + "(\(s.num(chamfer.getDistAngle(contour: index).distance, "distance"))), distance "
            + "\(s.num(chamfer.getDistance(contour: index), "distance")) "
            + "\(chamfer.getDistances(contour: index)), \(chamfer.edgeCount(contour: index)) "
            + "edge, length \(s.num(chamfer.length(contour: index), "length")), closed "
            + "\(chamfer.isClosed(contour: index)) \(chamfer.isClosedAndTangent(contour: index)), "
            + "abscissa \(s.num(chamfer.abscissa(contour: index, vertex: start2), "abscissa")) "
            + "\(s.num(chamfer.relativeAbscissa(contour: index, vertex: start2), "relative")), "
            + "last \(chamfer.lastVertex(contour: index) != nil), edge "
            + "\(chamfer.edge(contour: index, index: 1) != nil), simulate "
            + "\(chamfer.simulate(contour: index)) \(chamfer.simulatedSurfaceCount(contour: index))"
        let chamfered = try s.require(chamfer.build(), "chamfered box")
        try s.add(chamfered, Paint.orange, at: SIMD3(9, 0, 0), "chamfered box")
        let kept =
            "generated \(chamfer.generated(from: box).count), modified "
            + "\(chamfer.modified(from: box).count), deleted \(chamfer.isDeleted(box))"
        _ = chamfer.removeEdge(other)
        chamfer.reset()

        let angled = try s.require(ChamferBuilder(shape: box), "angled chamfer")
        _ = angled.addEdge(onFace, face: face, distance: 0.8, angle: 0.5)
        _ = angled.addEdge(other, face: face, distance1: 0.4, distance2: 0.8)
        try s.add(angled.build(), Paint.green, at: SIMD3(18, 0, 0), "distance-angle chamfer")
        s.note("\(before); \(history); \(span); \(kinds); \(kept)")
    }

    private static func bounds(_ s: DemoScene) throws {
        let z = SIMD3<Double>(0, 0, 1)
        func frame(
            _ a: SIMD3<Double>, _ b: SIMD3<Double>, _ color: SIMD4<Float>, _ what: String
        ) throws {
            var lines: [[SIMD3<Double>]] = []
            for x in [a.x, b.x] {
                for y in [a.y, b.y] { lines.append([SIMD3(x, y, a.z), SIMD3(x, y, b.z)]) }
                for k in [a.z, b.z] { lines.append([SIMD3(x, a.y, k), SIMD3(x, b.y, k)]) }
            }
            for y in [a.y, b.y] {
                for k in [a.z, b.z] { lines.append([SIMD3(a.x, y, k), SIMD3(b.x, y, k)]) }
            }
            try s.lines(lines, color, what)
        }
        let x = SIMD3<Double>(1, 0, 0)
        let block = try s.require(Shape.box(width: 2, height: 2, depth: 2), "box")
        let boxes: [(String, AnalyticBounds)] = [
            ("line", BndLib.line(origin: .zero, direction: x, p1: 0, p2: 3)),
            ("circle", BndLib.circle(center: .zero, normal: z, radius: 1.5)),
            ("sphere", BndLib.sphere(center: .zero, radius: 1.5)),
            ("cylinder", BndLib.cylinder(center: .zero, axis: z, radius: 1, vmin: 0, vmax: 3)),
            ("torus", BndLib.torus(center: .zero, axis: z, majorRadius: 1.5, minorRadius: 0.5)),
            (
                "ellipse",
                BndLib.ellipse(
                    center: .zero, normal: z, xDirection: x, majorRadius: 2, minorRadius: 1)
            ),
            (
                "cone",
                BndLib.cone(
                    center: .zero, axis: z, semiAngle: 0.4, refRadius: 0.5, vmin: 0, vmax: 3)
            ),
            ("circle arc", BndLib.circleArc(center: .zero, normal: z, radius: 1.5, u1: 0, u2: 2)),
            (
                "ellipse arc",
                BndLib.ellipseArc(
                    center: .zero, normal: z, xDirection: x, majorRadius: 2, minorRadius: 1, u1: 0,
                    u2: 2)
            ),
            (
                "parabola arc",
                BndLib.parabolaArc(
                    center: .zero, normal: z, xDirection: x, focalDistance: 0.5, u1: -2, u2: 2)
            ),
            (
                "hyperbola arc",
                BndLib.hyperbolaArc(
                    center: .zero, normal: z, xDirection: x, majorRadius: 1, minorRadius: 1,
                    u1: -1, u2: 1)
            ),
            ("edge", BndLib.edge(try s.require(block.subShapes(ofType: .edge).first, "edge"))),
            ("face", BndLib.face(try s.require(block.subShapes(ofType: .face).first, "face"))),
        ]
        for (i, entry) in boxes.enumerated() {
            let shift = SIMD3(Double(i % 7) * 5, Double(i / 7) * 5, 0)
            try frame(
                entry.1.min + shift, entry.1.max + shift, Paint.series(i), "\(entry.0) bounds")
        }

        let ball = BoundingSphere(center: SIMD3(2, 12, 0), radius: 2)
        let near = BoundingSphere(center: SIMD3(7, 12, 0), radius: 1)
        let outside = "\(ball.isOutside(SIMD3(9, 12, 0))) \(ball.isOutside(near))"
        let distance = ball.distance(to: SIMD3(9, 12, 0))
        for sphere in [ball, near] {
            try s.add(
                Surface.sphere(center: sphere.center, radius: sphere.radius),
                Paint.translucent(Paint.blue), "bounding sphere")
        }
        ball.add(near)
        try s.add(
            Surface.sphere(center: ball.center, radius: ball.radius), Paint.yellow,
            "merged sphere")

        let marker = SIMD3<Double>(14, 12, 0)
        let pivot = SIMD3<Double>(16, 12, 0)
        let transforms: [(String, TransformMatrix3D)] = [
            ("mirror point", TransformFactory3D.mirrorPoint(pivot)),
            ("mirror axis", TransformFactory3D.mirrorAxis(point: pivot, direction: SIMD3(0, 1, 0))),
            ("mirror plane", TransformFactory3D.mirrorPlane(point: pivot, normal: SIMD3(1, 1, 0))),
            (
                "rotation",
                TransformFactory3D.rotation(point: pivot, direction: z, angle: .pi / 2)
            ),
            ("scale", TransformFactory3D.scale(center: pivot, factor: 2)),
            ("translation", TransformFactory3D.translation(SIMD3(0, 3, 0))),
            ("between points", TransformFactory3D.translation(from: marker, to: pivot + z * 3)),
        ]
        s.marker(marker, Paint.white, radius: 0.3)
        s.marker(pivot, Paint.grey, radius: 0.2)
        for (i, entry) in transforms.enumerated() {
            let image = entry.1.apply(to: marker)
            try s.arrow(marker, image, Paint.series(i))
        }
        let p = SIMD2<Double>(22, 12), c = SIMD2<Double>(24, 12)
        let flat: [TransformMatrix2D] = [
            TransformFactory2D.mirrorPoint(c),
            TransformFactory2D.mirrorAxis(point: c, direction: SIMD2(1, 1)),
            TransformFactory2D.rotation(center: c, angle: 1),
            TransformFactory2D.scale(center: c, factor: 2),
            TransformFactory2D.translation(SIMD2(1, 3)),
            TransformFactory2D.translation(from: p, to: c + SIMD2(0, -3)),
        ]
        s.marker(p, Paint.white, radius: 0.3)
        for (i, transform) in flat.enumerated() {
            let image = transform.apply(to: p)
            try s.outline([p, image], Paint.series(i), closed: false)
            s.marker(image, Paint.series(i), radius: 0.2)
        }
        let unit = try s.require(TransformFactory2D.direction(x: 3, y: 4), "direction")
        let toward = try s.require(TransformFactory2D.direction(from: p, to: c), "direction")
        let matrix = transforms[3].1
        let rebuilt = try s.require(TransformMatrix3D(matrix.values), "matrix from values")

        let checks =
            "\(Shape.dirIsNormal(x, z, tolerance: 1e-10)) "
            + "\(Shape.dirIsOpposite(x, -x, tolerance: 1e-10))"
        let crossed = Shape.vecCrossMagnitude(SIMD3(2, 0, 0), SIMD3(0, 3, 0))
        let cylinders = QuadricIntersection.cylinderSphere(
            cylinderRadius: 1, sphereCenter: .zero, sphereRadius: 2)
        let identical = QuadricIntersection.cylinderSphereIdentical(
            cylinderRadius: 1, sphereCenter: .zero, sphereRadius: 1)
        let cone = QuadricIntersection.coneSphere(
            semiAngle: 0.5, refRadius: 1, sphereCenter: .zero, sphereRadius: 3)
        var traced = 0
        if let count = cone, count > 0 {
            let samples = QuadricIntersection.coneSpherePoints(
                semiAngle: 0.5, refRadius: 1, sphereCenter: .zero, sphereRadius: 3, curveIndex: 1,
                sampleCount: 48)
            traced = samples.count
            try s.line(samples.map { $0 + SIMD3(30, 12, 0) }, Paint.red, "cone and sphere")
        }
        let open = QuadricIntersection.coneSphereIsOpen(
            semiAngle: 0.5, refRadius: 1, sphereCenter: .zero, sphereRadius: 3, curveIndex: 1)
        let domain = QuadricIntersection.coneSphereDomain(
            semiAngle: 0.5, refRadius: 1, sphereCenter: .zero, sphereRadius: 3, curveIndex: 1)

        let segment = GeometryProperties.lineSegment(from: .zero, to: SIMD3(3, 4, 0))
        let arc = GeometryProperties.circularArc(
            center: .zero, normal: z, radius: 2, u1: 0, u2: .pi)
        let points: [SIMD3<Double>] = [.zero, SIMD3(3, 0, 0), SIMD3(0, 3, 0)]
        let centroid = GeometryProperties.pointSetCentroid(points)
        let weighted = GeometryProperties.weightedCentroid(points: points, weights: [1, 2, 3])
        let centre = GeometryProperties.barycentre(points)
        let measures = [
            GeometryProperties.cylinderSurfaceArea(radius: 1, height: 2),
            GeometryProperties.cylinderVolume(radius: 1, height: 2),
            GeometryProperties.coneSurfaceArea(semiAngle: 0.4, refRadius: 1, height: 2),
            GeometryProperties.coneVolume(semiAngle: 0.4, refRadius: 1, height: 2),
            GeometryProperties.sphereSurfaceArea(radius: 1),
            GeometryProperties.sphereVolume(radius: 1),
            GeometryProperties.torusSurfaceArea(majorRadius: 2, minorRadius: 0.5),
            GeometryProperties.torusVolume(majorRadius: 2, minorRadius: 0.5),
        ]
        try s.bars(measures, Paint.cyan, at: SIMD3(0, 17, 0), "areas and volumes")
        let parts: [String] = [
            "outside \(outside) at \(s.num(distance, "distance"))",
            "direction \(unit) \(toward), matrix \(rebuilt.grouped)",
            "normal and opposite \(checks), cross \(s.num(crossed, "cross"))",
            "cylinder-sphere \(String(describing: cylinders)) curves, identical \(identical)",
            "cone-sphere \(String(describing: cone)) (\(traced) samples, open \(open))",
            "domain \(String(describing: domain))",
            "segment \(s.num(segment?.length, "length")), arc \(s.num(arc?.arcLength, "arc"))",
            "centroid \(String(describing: centroid.centroid)) of \(centroid.count)",
            "weighted mass \(weighted.mass), barycentre \(String(describing: centre))",
        ]
        s.note(parts.joined(separator: "; "))
    }

    private static func constructors(_ s: DemoScene) throws {
        let z = SIMD3<Double>(0, 0, 1)
        // Each law is drawn as a graph of value against parameter.
        let constant = try s.require(LawFunction.constant(1.5, from: 0, to: 1), "constant law")
        let linear = try s.require(LawFunction.linear(from: 0.5, to: 2.5), "linear law")
        let curved = try s.require(LawFunction.sCurve(from: 0.5, to: 2.5), "s-curve law")
        let fitted = try s.require(
            LawFunction.interpolate(points: [(0, 0.5), (0.4, 2), (1, 1)]), "interpolated law")
        let through = try s.require(
            LawFunction.interpolated(values: [1, 2.5, 0.5, 2]), "law through values")
        let spline = try s.require(
            LawFunction.bspline(
                poles: [0.5, 3, 0, 2], knots: [0, 1], multiplicities: [4, 4], degree: 3),
            "B-spline law")
        // A composite takes sub-laws on adjacent parameter ranges.
        let rise = try s.require(
            LawFunction.linear(from: 0.5, to: 2, parameterRange: 0...0.5), "first piece")
        let fall = try s.require(
            LawFunction.sCurve(from: 2, to: 1, parameterRange: 0.5...1), "second piece")
        let joined = try s.require(LawFunction.composite(laws: [rise, fall]), "composite law")
        // The B-spline law's knots, by index, where it falls short of C3.
        let splits = spline.knotSplitting(continuityOrder: .c3)
        s.expect(splits.count >= 2, "the end knots at least")
        s.note("B-spline law splits at knots \(splits)")
        let laws = [constant, linear, curved, fitted, through, spline, joined]
        for (i, law) in laws.enumerated() {
            // A composite law reports unbounded bounds, so it is drawn on the range it was given.
            let range = law.bounds.upperBound > 1e6 ? 0...1 : law.bounds
            try s.outline(
                (0...40).map {
                    let t = Double($0) / 40
                    let u = range.lowerBound + (range.upperBound - range.lowerBound) * t
                    return SIMD2(t * 4 + Double(i) * 5, law.value(at: u))
                }, Paint.series(i), closed: false)
        }

        let curves: [(String, Curve3D?)] = [
            ("circle", Curve3D.gcCircle(center: SIMD3(2, 7, 0), normal: z, radius: 2)),
            (
                "three points",
                Curve3D.gcCircle(p1: SIMD3(6, 7, 0), p2: SIMD3(8, 9, 0), p3: SIMD3(10, 7, 0))
            ),
            (
                "center and normal",
                Curve3D.gcCircleCenterNormal(center: SIMD3(13, 7, 0), normal: z, radius: 1.5)
            ),
            (
                "parallel",
                Curve3D.gcCircleParallel(center: SIMD3(13, 7, 0), normal: z, radius: 1.5, distance: 0.5)
            ),
            (
                "ellipse",
                Curve3D.gcEllipse(center: SIMD3(18, 7, 0), normal: z, majorRadius: 2, minorRadius: 1)
            ),
            (
                "ellipse from points",
                Curve3D.gcEllipse(s1: SIMD3(25, 7, 0), s2: SIMD3(23, 8, 0), center: SIMD3(23, 7, 0))
            ),
            (
                "ellipse with x direction",
                Curve3D.gcEllipse(
                    center: SIMD3(29, 7, 0), normal: z, xDirection: SIMD3(1, 1, 0), majorRadius: 2,
                    minorRadius: 0.8)
            ),
        ]
        for (i, curve) in curves.enumerated() { try s.add(curve.1, Paint.series(i), curve.0) }
        let planar: [(String, Curve2D?)] = [
            ("radius", Curve2D.gceCircle(center: SIMD2(2, 13), radius: 2)),
            (
                "three points",
                Curve2D.gceCircle(p1: SIMD2(6, 13), p2: SIMD2(8, 15), p3: SIMD2(10, 13))
            ),
            ("point on", Curve2D.gceCircle(center: SIMD2(13, 13), pointOn: SIMD2(14, 14))),
            (
                "parallel",
                Curve2D.gceCircleParallel(
                    center: SIMD2(18, 13), direction: SIMD2(1, 0), radius: 1.5, distance: 0.5)
            ),
            (
                "axis",
                Curve2D.gceCircle(
                    axisCenter: SIMD2(23, 13), axisDirection: SIMD2(1, 0), radius: 1.5)
            ),
        ]
        for (i, curve) in planar.enumerated() { try s.add(curve.1, Paint.series(i), curve.0) }

        let cylinder = try s.require(Surface.cylinder(origin: .zero, axis: z, radius: 2), "surface")
        let faces: [(String, Shape?)] = [
            (
                "surface bounds",
                Shape.face(from: cylinder, uRange: 0...4, vRange: 0...3, tolerance: 1e-6)
            ),
            (
                "cylinder face",
                Shape.faceFromCylinder(
                    origin: .zero, axis: z, radius: 2, uRange: 0...5, vRange: 0...2, tolerance: 1e-6)
            ),
            (
                "plane face",
                Shape.faceFromPlane(
                    origin: .zero, normal: z, uRange: -2...2, vRange: -2...2, tolerance: 1e-6)
            ),
            (
                "wire face",
                Wire.circle(radius: 2).flatMap { Shape.face(from: $0, planar: true) }
            ),
            (
                "ellipse edge",
                Shape.edgeFromEllipse(center: .zero, normal: z, majorRadius: 2.5, minorRadius: 1)
            ),
        ]
        for (i, face) in faces.enumerated() {
            try s.add(face.1, Paint.series(i), at: SIMD3(Double(i) * 6, 20, 0), face.0)
        }
        let box = try s.require(Shape.box(width: 3, height: 3, depth: 3), "box")
        let loop = try s.require(box.subShapes(ofType: .wire).first, "wire")
        let edges = loop.subShapes(ofType: .edge)
        let wired = try s.require(Shape.wireFromEdges(edges), "wire from edges")
        let builder = WireBuilder()
        for edge in edges { builder.addEdge(edge) }
        s.expect(builder.isDone, "a built wire")
        let built = try s.require(builder.wire, "built wire")
        builder.addWire(wired)
        try s.add(wired, Paint.yellow, at: SIMD3(32, 20, 0), "wire from edges")
        try s.add(built, Paint.cyan, at: SIMD3(36, 20, 0), "wire builder")
        let compound = try s.require(Shape.builderMakeCompound(), "compound")
        s.expect(compound.builderAdd(box), "a child")
        _ = compound.builderAdd(wired.translated(by: SIMD3(5, 0, 0)) ?? wired)
        try s.add(compound, Paint.steel, at: SIMD3(40, 20, 0), "built compound")
        s.note(
            "law values at 0.5: \(laws.map { s.num($0.value(at: 0.5), "law value") }); "
                + "wire builder \(builder.error), compound \(compound.isCompound), solid "
                + "\(box.isSolid), face \(compound.isFace)")
    }

    private static func fixing(_ s: DemoScene) throws {
        let outline = try s.require(Wire.rectangle(width: 6, height: 4), "rectangle")
        let face = try s.require(Shape.face(from: outline, planar: true), "face")
        let analyzer = try s.require(WireAnalyzer(wire: outline, face: face), "analyzer")
        s.expect(analyzer.isLoaded && analyzer.isReady, "a loaded analyzer")
        _ = analyzer.perform()
        let flags = [
            analyzer.checkOrder(), analyzer.checkClosed(), analyzer.checkSelfIntersection(),
            analyzer.checkConnected(edgeNum: 1), analyzer.checkSmall(edgeNum: 1),
            analyzer.checkDegenerated(edgeNum: 1), analyzer.checkGap3d(), analyzer.checkGap2d(),
            analyzer.checkSeam(edgeNum: 1), analyzer.checkLacking(edgeNum: 1),
        ]
        try s.add(face, Paint.translucent(Paint.blue), "rectangle face")

        let loop = try s.require(face.subShapes(ofType: .wire).first, "wire of the face")
        let wires = try s.require(WireFixer(wire: loop, face: face), "wire fixer")
        wires.setMaxTailAngle(0.1)
        wires.setMaxTailWidth(0.1)
        let passes = [
            wires.fixReorder(), wires.fixConnected(), wires.fixSmall(), wires.fixDegenerated(),
            wires.fixSelfIntersection(), wires.fixLacking(), wires.fixClosed(), wires.fixGaps3d(),
            wires.fixGaps2d(), wires.fixEdgeCurves(), wires.fixSeam(edgeIndex: 1),
            wires.fixShifted(), wires.fixNotchedEdges(), wires.fixTails(),
        ]
        try s.add(wires.wire, Paint.yellow, "fixed wire")

        let faces = try s.require(FaceFixer(face: face), "face fixer")
        faces.setMaxTolerance(1e-3)
        faces.setMinTolerance(1e-7)
        faces.setMode(.orientation, .on)
        let repaired = [
            faces.perform(), faces.fixOrientation(), faces.fixAddNaturalBound(),
            faces.fixMissingSeam(), faces.fixSmallAreaWire(), faces.fixIntersectingWires(),
            faces.fixPeriodicDegenerated(), faces.fixWiresTwoCoincEdges(), faces.fixLoopWire(),
        ]
        try s.add(faces.face, Paint.green, at: SIMD3(8, 0, 0), "fixed face")
        let changed = "\(faces.status(.done)) \(faces.result != nil)"

        let cube = try s.require(Shape.box(width: 3, height: 3, depth: 3), "cube")
        let beside = try s.require(cube.translated(by: SIMD3(3, 0, 0)), "neighbour")
        let fused = try s.require(cube.union(beside), "fused boxes")
        let unify = UnifySameDomainBuilder(shape: fused)
        unify.allowInternalEdges(false)
        unify.keepShape(try s.require(fused.subShapes(ofType: .edge).first, "kept edge"))
        unify.setSafeInputMode(true)
        unify.setLinearTolerance(1e-6)
        unify.setAngularTolerance(1e-6)
        unify.build()
        let merged = try s.require(unify.shape, "unified shape")
        try s.add(fused, Paint.orange, at: SIMD3(0, 7, 0), "fused")
        try s.add(merged, Paint.purple, at: SIMD3(9, 7, 0), "unified")

        let open = try s.require(
            Shape.compound(Array(cube.subShapes(ofType: .face).dropLast())), "open faces")
        let sewing = try s.require(SewingBuilder(tolerance: 1e-6), "sewing")
        for piece in open.subShapes(ofType: .face) { sewing.add(piece) }
        sewing.perform()
        let shell = try s.require(sewing.result, "open shell")
        let free = try s.require(FreeBoundsProperties(shape: shell), "free bounds")
        s.expect(free.perform(), "measured bounds")
        s.expect(free.totalCount > 0, "a free boundary")
        try s.add(shell, Paint.translucent(Paint.steel), at: SIMD3(18, 7, 0), "open shell")
        let kind: FreeBoundsProperties.BoundKind = free.closedCount > 0 ? .closed : .open
        let bound = try s.require(
            kind == .closed ? free.closedWire(at: 0) : free.openWire(at: 0), "boundary wire")
        try s.add(bound, Paint.red, at: SIMD3(18, 7, 0.05), "free boundary")
        let measured =
            kind == .closed
            ? "area \(s.num(free.closedArea(at: 0), "area")), perimeter "
                + "\(s.num(free.closedPerimeter(at: 0), "perimeter")), ratio "
                + "\(s.num(free.closedRatio(at: 0), "ratio")), width "
                + "\(s.num(free.closedWidth(at: 0), "width"))"
            : "area \(s.num(free.openArea(at: 0), "area")), perimeter "
                + "\(s.num(free.openPerimeter(at: 0), "perimeter"))"
        let info = free.info(kind, at: 0)
        let picked = free.wire(kind, at: 0) != nil
        let closedCount = shell.freeBoundsClosedCount()

        let sphere = try s.require(Shape.sphere(radius: 2.5), "sphere")
        _ = sphere.mesh(linearDeflection: 0.2)
        let iterator = try s.require(MeshFaceIterator(shape: sphere), "mesh iterator")
        var wireframe: [[SIMD3<Double>]] = []
        var normals = 0
        var nodes = 0
        while iterator.hasMore {
            nodes += iterator.nodeCount
            for t in 1...max(1, iterator.triangleCount) {
                let triangle = iterator.triangle(at: t)
                let corners = [triangle.n1, triangle.n2, triangle.n3].map { iterator.node(at: $0) }
                wireframe.append(corners + [corners[0]])
            }
            if iterator.hasNormals {
                for i in stride(from: 1, through: iterator.nodeCount, by: 7) {
                    wireframe.append([iterator.node(at: i), iterator.node(at: i) + iterator.normal(at: i)])
                    normals += 1
                }
            }
            iterator.next()
        }
        try s.lines(wireframe.map { $0.map { $0 + SIMD3(2.5, 16, 0) } }, Paint.cyan, "mesh triangles")
        let adjacency = sphere.meshTriangleAdjacency(faceIndex: 1, triangleIndex: 1)
        let around = sphere.meshNodeTriangleCount(faceIndex: 1, nodeIndex: 1)

        let ascii = s.temporaryURL("stl"), binary = s.temporaryURL("stl"), plain = s.temporaryURL("stl")
        s.expect(cube.writeSTLAscii(to: ascii.path, deflection: 0.1), "ASCII STL")
        s.expect(cube.writeSTLBinary(to: binary.path, deflection: 0.1), "binary STL")
        try cube.writeSTL(to: plain, deflection: 0.1)
        let read = try s.require(Shape.readSTL(from: binary.path), "STL read back")
        try s.add(read, Paint.grey, at: SIMD3(12, 16, 0), "STL read back")
        let sizes = [s.fileSize(ascii, "ASCII"), s.fileSize(binary, "binary")]

        let history = try s.require(Shape.History(), "history")
        let source = try s.require(cube.subShapes(ofType: .face).first, "face")
        let target = try s.require(beside.subShapes(ofType: .face).first, "replacement face")
        history.addModified(initial: source, modified: target)
        history.addGenerated(initial: source, generated: cube)
        history.remove(beside)
        let tracked =
            "\(history.hasModified) \(history.hasGenerated) \(history.hasRemoved), "
            + "\(history.modifiedCount(of: source)) modified, "
            + "\(history.generatedCount(of: source)) generated, removed \(history.isRemoved(beside))"
        s.note(
            "analyzer flags \(flags.filter { $0 }.count) of \(flags.count), \(analyzer.edgeCount) "
                + "edges, distances \(s.num(analyzer.minDistance3d, "min")) "
                + "\(s.num(analyzer.maxDistance3d, "max")); wire passes \(passes.filter { $0 }.count) "
                + "changed, face passes \(repaired.filter { $0 }.count), status \(changed); unify "
                + "\(fused.faceCount) to \(merged.faceCount) faces; bounds \(free.closedCount) closed "
                + "\(free.openCount) open (\(closedCount)), \(measured), info \(info != nil) "
                + "wire \(picked); \(nodes) nodes, \(normals) normals, adjacency "
                + "\(adjacency.map { "\($0)" } ?? "?"), \(around) triangles at node 1; STL "
                + "\(sizes) bytes; history \(tracked)")
    }

    private static func projection(_ s: DemoScene) throws {
        let curve = try s.require(
            Curve3D.interpolate(points: [
                SIMD3(0, 0, 0), SIMD3(3, 4, 1), SIMD3(6, -2, 2), SIMD3(9, 2, 0),
            ]), "curve")
        try s.add(curve, Paint.white, "curve")
        let point = SIMD3<Double>(4, 0, 3)
        s.marker(point, Paint.white, radius: 0.3)
        let onCurve = try s.require(ProjectionOnCurve(curve: curve, point: point), "projection")
        for i in 1...onCurve.count {
            try s.line([point, onCurve.point(at: i)], Paint.yellow, "projection on the curve")
            s.marker(onCurve.point(at: i), Paint.yellow, radius: 0.18)
        }
        let nearest = try s.require(curve.nearestParameter(to: point), "nearest parameter")
        let derivative = curve.dn(at: nearest, order: 2)

        let ball = try s.require(Surface.sphere(center: SIMD3(14, 0, 0), radius: 2), "sphere")
        try s.add(ball, Paint.translucent(Paint.blue), "sphere")
        let onSurface = try s.require(
            ProjectionOnSurface(surface: ball, point: SIMD3(18, 2, 2)), "surface projection")
        s.marker(SIMD3(18, 2, 2), Paint.white, radius: 0.3)
        for i in 1...onSurface.count {
            try s.line([SIMD3(18, 2, 2), onSurface.point(at: i)], Paint.magenta, "projection")
            s.marker(onSurface.point(at: i), Paint.magenta, radius: 0.18)
        }
        let line = try s.require(
            Curve3D.segment(from: SIMD3(10, -1, 1), to: SIMD3(18, -1, 1)), "segment")
        try s.add(line, Paint.grey, "piercing line")
        let hits = try s.require(IntCSResult(curve: line, surface: ball), "intersection")
        for i in 1...hits.pointCount {
            s.marker(hits.point(at: i).point, Paint.red, radius: 0.25)
        }

        let cube = try s.require(Shape.box(width: 3, height: 3, depth: 3), "cube")
        let other = try s.require(
            Shape.sphere(radius: 1.5)?.translated(by: SIMD3(6, 2, 1)), "other shape")
        try s.add(cube, Paint.green, at: SIMD3(0, 8, 0), "cube")
        try s.add(other, Paint.orange, at: SIMD3(0, 8, 0), "ball")
        let distance = try s.require(ShapeDistance(shape1: cube, shape2: other), "distance")
        s.expect(distance.isDone && distance.solutionCount > 0, "a distance solution")
        try s.line(
            [distance.pointOnShape1(at: 1), distance.pointOnShape2(at: 1)].map {
                $0 + SIMD3(0, 8, 0)
            }, Paint.red, "shortest distance")
        let support =
            "\(distance.supportType1(at: 1).map { "\($0)" } ?? "?") to "
            + "\(distance.supportType2(at: 1).map { "\($0)" } ?? "?") "
            + "\(distance.supportShape1(at: 1) != nil) \(distance.supportShape2(at: 1) != nil)"

        let radius = 2.0, pitch = 1.5, turns = 0.0...(6 * .pi)
        let samples = (0...200).map { i -> SIMD3<Double> in
            let u = turns.upperBound * Double(i) / 200
            return Helix.evaluate(parameterRange: turns, pitch: pitch, radius: radius, at: u)
                + SIMD3(2, 17, 0)
        }
        try s.line(samples, Paint.cyan, "helix samples")
        let first = Helix.evaluateD1(parameterRange: turns, pitch: pitch, radius: radius, at: 1)
        let second = Helix.evaluateD2(parameterRange: turns, pitch: pitch, radius: radius, at: 1)
        try s.arrow(first.point + SIMD3(2, 17, 0), first.point + first.tangent + SIMD3(2, 17, 0), Paint.red)
        let approximated = try s.require(
            Helix.approximateToBSpline(
                parameterRange: turns, pitch: pitch, radius: radius, taperAngle: 0.1,
                isClockwise: true), "approximated helix")
        try s.add(
            approximated.curve.translated(by: SIMD3(9, 17, 0)), Paint.yellow, "B-spline helix")
        let coil = try s.require(
            Helix.buildCoil(parameterRange: turns, pitch: pitch, radius: radius), "coil")
        try s.add(
            coil.curve.translated(by: SIMD3(16, 17, 0)), Paint.orange, "coil")

        var spiral: [SIMD2<Double>] = []
        var involute: [SIMD2<Double>] = []
        var logarithmic: [SIMD2<Double>] = []
        var wave: [SIMD2<Double>] = []
        var coilPoints: [SIMD3<Double>] = []
        var waves: [SIMD3<Double>] = []
        var surfacePoints: [SIMD3<Double>] = []
        for i in 0...90 {
            let u = Double(i) / 10
            if let p = Geom2dEval.archimedeanSpiralD0(initialRadius: 0.2, growthRate: 0.2, u: u) {
                spiral.append(p + SIMD2(2, 25))
            }
            if let p = Geom2dEval.circleInvoluteD0(radius: 0.3, u: u) {
                involute.append(p + SIMD2(9, 25))
            }
            if let p = Geom2dEval.logarithmicSpiralD0(scale: 0.2, growthExponent: 0.25, u: u) {
                logarithmic.append(p + SIMD2(16, 25))
            }
            if let p = Geom2dEval.sineWaveD0(amplitude: 1, omega: 2, phase: 0, u: u) {
                wave.append(p + SIMD2(20, 25))
            }
            if let p = GeomEval.circularHelixD0(radius: 1, pitch: 1, u: u) {
                coilPoints.append(p + SIMD3(32, 25, 0))
            }
            if let p = GeomEval.sineWaveD0(amplitude: 1, omega: 2, phase: 0, u: u) {
                waves.append(p + SIMD3(20, 29, 0))
            }
        }
        for (i, outline) in [spiral, involute, logarithmic, wave].enumerated() {
            try s.outline(outline, Paint.series(i), closed: false)
        }
        try s.line(coilPoints, Paint.green, "circular helix")
        try s.line(waves, Paint.purple, "3D sine wave")
        for i in 0..<12 {
            for j in 0..<8 {
                let u = Double(i) / 11, v = Double(j) / 7
                let shapes = [
                    GeomEval.ellipsoidD0(a: 2, b: 1.5, c: 1, u: u * 2 * .pi, v: v * .pi - .pi / 2),
                    GeomEval.hyperboloidD0(r1: 1, r2: 1, twoSheets: false, u: u * 2 * .pi, v: v * 2 - 1),
                    GeomEval.paraboloidD0(focal: 0.5, u: u * 2 * .pi, v: v * 2),
                    GeomEval.circularHelicoidD0(pitch: 2, u: u * 2 * .pi, v: v * 2),
                    GeomEval.hyperbolicParaboloidD0(a: 1, b: 1, u: u * 3 - 1.5, v: v * 3 - 1.5),
                ]
                for (k, p) in shapes.enumerated() {
                    if let p { surfacePoints.append(p + SIMD3(Double(k) * 7 + 2, 34, 0)) }
                }
            }
        }
        try s.points(surfacePoints, Paint.magenta, radius: 0.1, "analytic surface points")
        let tangents = [
            Geom2dEval.archimedeanSpiralD1(initialRadius: 0.2, growthRate: 0.2, u: 1)?.d1,
            Geom2dEval.logarithmicSpiralD1(scale: 0.2, growthExponent: 0.25, u: 1)?.d1,
            Geom2dEval.circleInvoluteD1(radius: 0.3, u: 1)?.d1,
            Geom2dEval.sineWaveD1(amplitude: 1, omega: 2, phase: 0, u: 1)?.d1,
            Geom2dEval.circleInvoluteD1(origin: .zero, direction: SIMD2(0, 1), radius: 0.3, u: 1)?.d1,
        ].compactMap { $0 }
        let shifted = Geom2dEval.circleInvoluteD0(
            origin: SIMD2(9, 25), direction: SIMD2(0, 1), radius: 0.3, u: 4)
        if let shifted { s.marker(shifted, Paint.white, radius: 0.2) }
        let spatial = [
            GeomEval.circularHelixD1(radius: 1, pitch: 1, u: 1)?.d1,
            GeomEval.circularHelixD2(radius: 1, pitch: 1, u: 1)?.d2,
            GeomEval.sineWaveD1(amplitude: 1, omega: 2, phase: 0, u: 1)?.d1,
        ].compactMap { $0 }
        let parts: [String] = [
            "\(onCurve.count) curve projections, lower \(s.num(onCurve.lowerDistance, "distance"))",
            "at \(s.num(onCurve.lowerParameter, "parameter"))",
            "parameter 1 is \(s.num(onCurve.parameter(at: 1), "parameter"))",
            "distance \(s.num(onCurve.distance(at: 1), "distance")), second derivative \(derivative)",
            "surface \(s.num(onSurface.lowerDistance, "distance")) at \(onSurface.lowerParameters)",
            "\(onSurface.parameters(at: 1)) \(s.num(onSurface.distance(at: 1), "distance"))",
            "\(hits.pointCount) points and \(hits.segmentCount) segments",
            "shape distance \(s.num(distance.value, "distance")) \(support)",
            "helix d2 \(second.d2), error \(s.num(approximated.maxError, "error", digits: 6))",
            "coil tolerance \(s.num(coil.toleranceReached, "tolerance", digits: 6))",
            "\(tangents.count) 2D and \(spatial.count) 3D derivatives",
            "type \(curve.typeName ?? "?") (\(curve.curveType))",
            "max degree \(Curve3D.bsplineMaxDegree)",
        ]
        s.note(parts.joined(separator: "; "))
    }

    private static func properties(_ s: DemoScene) throws {
        let part = try s.require(
            Shape.box(width: 6, height: 4, depth: 2)?.subtracting(
                try s.require(Shape.cylinder(radius: 1, height: 6), "tool")), "drilled block")
        try s.add(part, Paint.translucent(Paint.steel, 0.5), "drilled block")
        let inertia = try s.require(part.momentOfInertia(), "inertia")
        let principal = try s.require(part.principalAxes(), "principal axes")
        for (axis, color) in [
            (principal.axis1, Paint.red), (principal.axis2, Paint.green),
            (principal.axis3, Paint.blue),
        ] {
            try s.arrow(SIMD3(0, 0, 0), axis * 5, color)
        }
        let edge = try s.require(part.subShapes(ofType: .edge).first, "edge")
        let linear = try s.require(edge.linearProperties(), "linear properties")
        s.marker(linear.centerOfMass, Paint.yellow, radius: 0.25)

        let vase = try s.require(
            Shape.revolve(
                profile: try s.require(
                    Wire.polygon3D(
                        [
                            SIMD3(0, 0, 0), SIMD3(2, 0, 0), SIMD3(1, 0, 2), SIMD3(2, 0, 4),
                            SIMD3(0, 0, 4),
                        ], closed: true), "profile"),
                axisOrigin: .zero, axisDirection: SIMD3(0, 0, 1)), "vase")
        try s.add(vase, Paint.orange, at: SIMD3(9, 0, 0), "vase")
        let revolution = vase.revolutionAxes()
        let pin = try s.require(Shape.cylinder(radius: 1, height: 5), "pin")
        try s.add(pin, Paint.cyan, at: SIMD3(-8, 0, 0), "pin")
        let symmetry = pin.symmetryAxes()
        s.expect(!revolution.isEmpty, "a revolution axis on the vase")
        s.expect(!symmetry.isEmpty, "a symmetry axis on the pin")
        for axis in revolution.prefix(1) {
            try s.line(
                [axis.origin - axis.direction * 6, axis.origin + axis.direction * 6].map {
                    $0 + SIMD3(9, 0, 0)
                }, Paint.cyan, "revolution axis")
        }
        for axis in symmetry {
            try s.line(
                [axis.origin - axis.direction * 5, axis.origin + axis.direction * 5].map {
                    $0 + SIMD3(-8, 0, 0)
                }, Paint.magenta, "symmetry axis")
        }

        let contents = part.contentsExtended()
        let single = try s.require(part.subShapes(ofType: .face).first, "face")
        try s.add(single.offsetFace(distance: 0.5), Paint.green, at: SIMD3(0, 8, 0), "offset face")
        try s.add(
            single.offsetFace(distance: 1.5, joinType: .arc), Paint.purple, at: SIMD3(0, 8, 0),
            "rounded offset face")
        let moved = try s.require(
            part.located(matrix: [1, 0, 0, 9, 0, 1, 0, 8, 0, 0, 1, 0]), "located copy")
        try s.add(moved, Paint.blue, "located copy")
        let fuzzy = try s.require(
            part.subtracted(
                try s.require(Shape.box(width: 2, height: 2, depth: 4), "tool"), tolerance: 1e-4),
            "tolerant cut")
        try s.add(fuzzy, Paint.red, at: SIMD3(18, 0, 0), "tolerant cut")
        let glued = part.subtracted(
            try s.require(Shape.box(width: 1, height: 1, depth: 1), "tool"), glue: .off)
        try s.add(glued, Paint.yellow, at: SIMD3(18, 8, 0), "glued cut")
        let sectioned = try s.require(
            Shape.sectionWithOptions(part, vase, approximation: true, computePCurve1: true),
            "section")
        try s.add(sectioned, Paint.white, at: SIMD3(0, 0, 0.02), "section curves")

        let closedness = part.detectClosedness()
        let tolerances = [
            part.maxTolerance(type: .edge), part.minTolerance(type: .edge),
            part.maxTolerance(type: 6), part.minTolerance(type: 6),
            part.maxTolerance(subShapeType: 7),
        ]
        let rebuilt = part.buildCurves3d(tolerance: 1e-5)
        let repaired = Shape.fixEdgeAddCurve3d(edge)
        let concavity = part.analyseEdgeConcavity()
        let onFace = part.analyseEdgesOnFace(single, type: .convex)
        let adjacency = [part.edgeFaceAdjacency().count, part.vertexEdgeAdjacency().count]
        let loop = try s.require(single.subShapes(ofType: .wire).first, "wire")
        let orientations = loop.wireEdgeOrientations(face: single)
        let walked = loop.wireExplorerVertices(face: single)
        try s.points(walked, Paint.white, radius: 0.18, "wire explorer vertices")
        let ends = try s.require(edge.edgeVertices(), "edge ends")
        let fixes = [
            part.fixWireGaps() != nil, part.fixSmallEdges() != nil,
        ]
        let found = single.findSurface()
        let existing = single.findSurfaceExisted()
        let flat = single.findSurface(onlyPlane: true)
        let extended = single.findSurfaceEx(onlyPlane: false)
        let fit = single.findSurfaceTolerance()
        let overlaps = part.selfIntersectionPairs()
        let moments = [inertia.ixx, inertia.iyy, inertia.izz].map { s.num($0, "moment") }
        let products = [inertia.ixy, inertia.ixz, inertia.iyz].map { s.num($0, "product") }
        let parts: [String] = [
            "inertia \(moments) products \(products)",
            "edge length \(s.num(linear.length, "length"))",
            "revolution axes \(revolution.count) (\(String(describing: revolution.first?.kind)))",
            "symmetry \(symmetry.count)",
            "contents \(contents.nbSolids) solid \(contents.nbFaces) faces \(contents.nbEdges) edges",
            "\(contents.nbFreeEdges) free edges",
            "unique \(part.uniqueFaceCount) \(part.uniqueEdgeCount) \(part.uniqueVertexCount)",
            "type \(part.typeName ?? "?"), closed \(closedness)",
            "tolerances \(tolerances.map { s.num($0, "tolerance", digits: 8) })",
            "curves rebuilt \(rebuilt) \(repaired)",
            "concavity \(concavity.count) edges, \(onFace) convex on face",
            "adjacency \(adjacency), orientations \(orientations.count)",
            "ends \(ends.first) \(ends.last), gap fixes \(fixes)",
            "surface \(found != nil) \(existing) \(flat != nil) \(extended != nil)",
            "tolerance \(String(describing: fit))",
            "\(overlaps.count) self-intersections",
        ]
        s.note(parts.joined(separator: "; "))
    }

    private static func services(_ s: DemoScene) throws {
        let url = s.temporaryURL("txt")
        let file = OSDFile(url: url)
        s.expect(file.open(), "a new file")
        s.expect(file.write("first line\nsecond line\n"), "written text")
        _ = file.write([UInt8]("third\n".utf8))
        file.close()
        s.expect(file.openReadOnly() && file.isOpen, "a readable file")
        let head = file.readLine()
        file.rewind()
        let text = try s.require(file.readAll(), "contents")
        let size = try s.require(file.fileSize, "size")
        let ended = file.isAtEnd
        file.close()
        let named = OSDFile(path: url.path)
        _ = named.openReadOnly()
        named.close()
        let scratch = OSDFile()
        _ = scratch.isOpen

        let meter = PerfMeter(name: "boxes")
        meter.start()
        for i in 1...50 { _ = Shape.box(width: Double(i), height: 1, depth: 1) }
        meter.stop()

        let resources = ResourceManager()
        resources.setString("name", value: "bracket")
        resources.setInt("count", value: 4)
        resources.setReal("size", value: 2.5)

        let exported = s.temporaryURL("step")
        let cube = try s.require(Shape.box(width: 3, height: 3, depth: 3), "cube")
        try cube.writeSTEP(to: exported)
        let header = try s.require(StepHeader(filename: exported.path), "STEP header")
        s.expect(header.isDone, "a read header")

        let (document, assembly, _, _) = try DocumentAssemblyDemos.build(s)
        let count = document.explorerNodeCount
        var shapes = 0
        for i in 0..<count {
            if let shape = document.explorerShape(at: i), !document.explorerIsAssembly(at: i) {
                try s.add(shape, Paint.series(i), "explorer node \(i)")
                shapes += 1
            }
        }
        s.expect(shapes > 0, "shapes from the explorer")
        let path = try s.require(document.explorerPathId(at: count - 1), "path id")
        let found = document.explorerFindShape(pathId: path) != nil
        let depth = document.explorerDepth(at: count - 1)
        let location = document.explorerLocation(at: count - 1)

        let red = document.colorToolAddColor(r: 1, g: 0, b: 0)
        let blue = document.colorToolAddColor(r: 0, g: 0, b: 1)
        _ = document.colorToolSetVisibility(labelId: red, visible: true)
        _ = document.colorToolSetColorByLayer(labelId: red, isByLayer: true)
        let instance = try s.require(document.explorerShape(at: count - 1), "instance")
        _ = document.colorToolSetInstanceColor(shape: instance, colorType: 0, r: 0, g: 1, b: 0)
        let colors = document.colorToolGetAllColors().count
        let colorState =
            "\(colors) colors (\(document.colorToolColorCount)), red at "
            + "\(document.colorToolFindColor(r: 1, g: 0, b: 0) == red), visible "
            + "\(document.colorToolIsVisible(labelId: red)), by layer "
            + "\(document.colorToolIsColorByLayer(labelId: red)), instance "
            + "\(document.colorToolGetInstanceColor(shape: instance, colorType: 0).map { "\($0.g)" } ?? "none")"
        _ = document.colorToolUnSetColor(labelId: red, colorType: 0)
        _ = document.colorToolRemoveColor(labelId: blue)
        let kinds =
            "free \(document.shapeToolIsFree(labelId: assembly)), simple "
            + "\(document.shapeToolIsSimpleShape(labelId: assembly)), component "
            + "\(document.shapeToolIsComponent(labelId: assembly)), compound "
            + "\(document.shapeToolIsCompound(labelId: assembly)), subshape "
            + "\(document.shapeToolIsSubShape(labelId: assembly)), external "
            + "\(document.shapeToolIsExternRef(labelId: assembly))"

        try s.bars(
            [Double(size), Double(header.name?.count ?? 0), meter.elapsed * 1000 + 1],
            Paint.cyan, at: SIMD3(0, -10, 0), "file size, header name and elapsed time")
        s.note(
            "file \(size) bytes, first line \(head?.trimmingCharacters(in: .newlines) ?? "?"), "
                + "\(text.split(separator: "\n").count) lines, at end \(ended); meter "
                + "\(s.num(meter.elapsed, "seconds", digits: 6)) s; resources "
                + "\(resources.find("name")) \(resources.string("name") ?? "?") "
                + "\(resources.integer("count")) \(s.num(resources.real("size"), "size")); STEP "
                + "author \(header.author ?? "?"), organization \(header.organization ?? "?"), "
                + "system \(header.originatingSystem ?? "?"), preprocessor "
                + "\(header.preprocessorVersion ?? "?"), stamp \(header.timeStamp ?? "?"); host "
                + "\(HostInfo.hostName != nil) \(HostInfo.systemVersion ?? "?") "
                + "\(HostInfo.internetAddress != nil); explorer \(count) nodes, depth \(depth), "
                + "found \(found), location of \(location.count); \(colorState); \(kinds)")
    }
}
