// DocumentGeometryDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Document-Geometry-Constructors.md and Document-BSpline-Extrema.md: analytic
// extrema, surface constructors, the sweep, reshape and sewing builders, edge and wire
// analysis, and spline editing.

import Foundation
import OCCTSwift
import simd

@MainActor
enum DocumentGeometryDemos {
    static let all: [Demo] = [
        Demo(.documentGeometry, "extrema", "Analytic Extrema", extrema),
        Demo(.documentGeometry, "constructors", "Surface Constructors", constructors),
        Demo(.documentGeometry, "builders", "Sweep, Reshape and Sewing Builders", builders),
        Demo(.documentGeometry, "analysis", "Edge and Wire Analysis", analysis),
        Demo(.documentGeometry, "splines", "Spline Editing", splines),
    ]

    private static func show(
        _ s: DemoScene, _ results: [ExtremaResult], _ color: SIMD4<Float>, _ what: String
    ) throws {
        s.expect(!results.isEmpty, "an extremum for \(what)")
        for result in results {
            guard let a = result.point1, let b = result.point2 else {
                if let p = result.point2 ?? result.point1 { s.marker(p, color, radius: 0.15) }
                continue
            }
            try s.line([a, b], color, what)
            s.marker(a, color, radius: 0.12)
            s.marker(b, color, radius: 0.12)
        }
    }

    private static func extrema(_ s: DemoScene) throws {
        let z = SIMD3<Double>(0, 0, 1)
        func segment(_ p: SIMD3<Double>, _ d: SIMD3<Double>) throws {
            try s.line([p - d * 4, p + d * 4], Paint.white, "line")
        }
        func circle(_ c: SIMD3<Double>, _ n: SIMD3<Double>, _ r: Double) throws {
            try s.add(Curve3D.circle(center: c, normal: n, radius: r), Paint.white, "circle")
        }
        try segment(.zero, SIMD3(1, 0, 0))
        try segment(SIMD3(0, 0, 2), SIMD3(0, 1, 0))
        let lines = ExtremaElC.lineToLine(
            line1Point: .zero, line1Dir: SIMD3(1, 0, 0), line2Point: SIMD3(0, 0, 2),
            line2Dir: SIMD3(0, 1, 0))
        try show(s, lines.results, Paint.red, "line to line")

        try circle(SIMD3(10, 0, 0), z, 2)
        try segment(SIMD3(10, 4, 1), SIMD3(1, 0, 0))
        try show(
            s,
            ExtremaElC.lineToCircle(
                linePoint: SIMD3(10, 4, 1), lineDir: SIMD3(1, 0, 0), circleCenter: SIMD3(10, 0, 0),
                circleNormal: z, radius: 2), Paint.orange, "line to circle")
        // Extrema_ExtElC solves circle pairs that are coplanar or coaxial.
        try circle(SIMD3(17, 0, 0), z, 2)
        try circle(SIMD3(22, 0, 0), z, 1)
        try show(
            s,
            ExtremaElC.circleToCircle(
                center1: SIMD3(17, 0, 0), normal1: z, radius1: 2, center2: SIMD3(22, 0, 0),
                normal2: z, radius2: 1), Paint.yellow, "circle to circle")
        try show(
            s,
            ExtremaElC.lineToEllipse(
                linePoint: SIMD3(0, 9, 0), lineDir: SIMD3(1, 0, 0), center: SIMD3(0, 6, 0),
                normal: z, xDir: SIMD3(1, 0, 0), majorRadius: 3, minorRadius: 1),
            Paint.green, "line to ellipse")
        try segment(SIMD3(0, 9, 0), SIMD3(1, 0, 0))
        try s.add(
            Curve3D.ellipse(center: SIMD3(0, 6, 0), normal: z, majorRadius: 3, minorRadius: 1),
            Paint.white, "ellipse")

        let point = SIMD3<Double>(9, 9, 3)
        s.marker(point, Paint.white, radius: 0.3)
        let toCurves = [
            ExtremaPointCurve.pointToLine(point: point, lineOrigin: SIMD3(9, 7, 0), lineDir: SIMD3(1, 0, 0)),
            ExtremaPointCurve.pointToCircle(point: point, center: SIMD3(8, 9, 0), normal: z, radius: 2),
            ExtremaPointCurve.pointToEllipse(
                point: point, center: SIMD3(9, 9, 0), normal: z, xDir: SIMD3(1, 0, 0),
                majorRadius: 4, minorRadius: 3),
            ExtremaPointCurve.pointToParabola(
                point: point, center: SIMD3(9, 12, 0), normal: z, xDir: SIMD3(0, 1, 0), focal: 1),
        ]
        for results in toCurves {
            for r in results {
                let target = r.point2 ?? r.point1 ?? point
                try s.line([point, target], Paint.cyan, "point to curve")
            }
        }
        let toSurfaces = [
            ExtremaPointSurface.pointToPlane(
                point: point, planePoint: SIMD3(9, 9, -2), planeNormal: z),
            ExtremaPointSurface.pointToSphere(point: point, center: SIMD3(17, 9, 0), radius: 2),
            ExtremaPointSurface.pointToCylinder(
                point: point, center: SIMD3(17, 14, 0), axis: z, radius: 1),
            ExtremaPointSurface.pointToCone(
                point: point, apex: SIMD3(9, 15, 0), axis: z, semiAngle: 0.5, refRadius: 1),
            ExtremaPointSurface.pointToTorus(
                point: point, center: SIMD3(3, 12, 0), axis: z, majorRadius: 2, minorRadius: 0.5),
        ]
        try s.add(
            Surface.sphere(center: SIMD3(17, 9, 0), radius: 2), Paint.translucent(Paint.purple),
            "sphere")
        for results in toSurfaces {
            for r in results {
                let target = r.point2 ?? r.point1 ?? point
                try s.line([point, target], Paint.magenta, "point to surface")
                s.marker(target, Paint.magenta, radius: 0.15)
            }
        }
        let planes = ExtremaElSS.planeToPlane(
            plane1Point: .zero, plane1Normal: z, plane2Point: SIMD3(0, 0, 5), plane2Normal: z)
        s.note(
            "line pair \(lines.results.first.map { s.num($0.squareDistance, "distance") } ?? "?") "
                + "apart squared, parallel \(lines.isParallel); planes parallel "
                + "\(planes.isParallel) at \(s.num(planes.squareDistance, "planes")); "
                + "\(toCurves.map(\.count)) point-curve, \(toSurfaces.map(\.count)) point-surface "
                + "extrema")
    }

    private static func constructors(_ s: DemoScene) throws {
        let z = SIMD3<Double>(0, 0, 1)
        // The four point forms take two points on the axis, then two points on the cone.
        let surfaces: [(String, Surface?)] = [
            (
                "conical",
                Surface.gcConicalSurface(center: .zero, normal: z, semiAngle: 0.5, radius: 1)
            ),
            (
                "conical from 2 points",
                Surface.gcConicalSurface2Pts(p1: .zero, p2: SIMD3(0, 0, 2), r1: 1.5, r2: 0.5)
            ),
            (
                "conical from 4 points",
                Surface.gcConicalSurface4Pts(
                    p1: .zero, p2: SIMD3(0, 0, 2), p3: SIMD3(1.5, 0, 0), p4: SIMD3(0.5, 0, 2))
            ),
            (
                "cylindrical", Surface.gcCylindricalSurface(center: .zero, normal: z, radius: 1.2)
            ),
            (
                "cylindrical from 3 points",
                Surface.gcCylindricalSurface3Pts(
                    p1: SIMD3(0, 0, 0), p2: SIMD3(0, 0, 2), p3: SIMD3(1.2, 0.5, 0))
            ),
            (
                "from a circle",
                Surface.gcCylindricalSurfaceFromCircle(center: .zero, normal: z, radius: 0.9)
            ),
            (
                "parallel",
                Surface.gcCylindricalSurfaceParallel(
                    center: .zero, normal: z, radius: 1, distance: 0.6)
            ),
            (
                "from an axis",
                Surface.gcCylindricalSurfaceAxis(point: .zero, direction: SIMD3(1, 0, 1), radius: 0.8)
            ),
            (
                "trimmed cone",
                Surface.gcTrimmedCone2Pts(p1: .zero, p2: SIMD3(0, 0, 3), r1: 1.5, r2: 0.3)
            ),
            (
                "trimmed cone from 4 points",
                Surface.gcTrimmedCone4Pts(
                    p1: .zero, p2: SIMD3(0, 0, 2), p3: SIMD3(1.5, 0, 0), p4: SIMD3(0.5, 0, 2))
            ),
            (
                "trimmed cylinder",
                Surface.gcTrimmedCylinderCircle(center: .zero, normal: z, radius: 1, height: 3)
            ),
            (
                "trimmed cylinder on an axis",
                Surface.gcTrimmedCylinderAxis(
                    point: .zero, direction: SIMD3(0, 1, 1), radius: 0.7, height: 3)
            ),
            (
                "trimmed cylinder from 3 points",
                Surface.gcTrimmedCylinder3Pts(
                    p1: SIMD3(0, 0, 0), p2: SIMD3(0, 0, 3), p3: SIMD3(1, 0.3, 0))
            ),
        ]
        for (i, surface) in surfaces.enumerated() {
            // Infinite surfaces are cut to a band before drawing.
            let made = try s.require(surface.1, surface.0)
            let range = made.domain
            let band =
                range.vMax - range.vMin > 20
                ? Surface.trimmedInV(basis: made, param1: 0, param2: 3) : made
            try s.add(
                band, Paint.series(i), at: SIMD3(Double(i % 5) * 5, Double(i / 5) * 5, 0),
                surface.0)
        }
        s.note("\(surfaces.count) analytic constructors")
    }

    private static func builders(_ s: DemoScene) throws {
        let spine = try s.require(
            Wire.interpolate(through: [
                SIMD3(0, 0, 0), SIMD3(0, 0, 3), SIMD3(2, 0, 6), SIMD3(5, 0, 7),
            ]), "spine")
        let path = try s.require(Shape.fromWire(spine), "spine shape")
        let profile = try s.require(
            Wire.circle(radius: 0.6).flatMap(Shape.fromWire), "profile")

        var reports: [String] = []
        for (i, mode) in ["frenet", "discrete", "fixed"].enumerated() {
            let pipe = try s.require(PipeShellBuilder(spine: path), "builder")
            switch mode {
            case "frenet": pipe.setFrenet()
            case "discrete": pipe.setDiscrete()
            default: pipe.setFixed(binormal: SIMD3(0, 1, 0))
            }
            pipe.setTolerance(tol3d: 1e-5, boundTol: 1e-5, tolAngular: 1e-3)
            pipe.setTransition(.modified)
            pipe.setMaxDegree(8)
            pipe.setMaxSegments(20)
            pipe.setForceApproxC1(true)
            pipe.setBuildHistory(true)
            pipe.add(profile: profile)
            s.expect(pipe.isReady, "a ready \(mode) builder")
            s.expect(pipe.build(), "a built \(mode) sweep")
            let shape = try s.require(pipe.shape, "\(mode) sweep")
            try s.add(shape, Paint.series(i), at: SIMD3(Double(i) * 7, 0, 0), "\(mode) sweep")
            reports.append(
                "\(mode) error \(s.num(pipe.error, "error", digits: 6)) "
                    + "\(pipe.status) solid \(pipe.makeSolid()) ends "
                    + "\(pipe.firstShape != nil && pipe.lastShape != nil), on surface "
                    + "\(s.num(pipe.errorOnSurface, "surface error", digits: 6))")
        }
        let law = try s.require(PipeShellBuilder(spine: path), "law builder")
        law.setLaw(profile: profile, law: try s.require(LawFunction.linear(from: 1, to: 2), "law"))
        let sections = law.simulate(numberOfSections: 8)
        for section in sections {
            try s.add(section, Paint.white, at: SIMD3(21, 0, 0), "simulated section")
        }
        let atVertex = try s.require(PipeShellBuilder(spine: path), "vertex builder")
        let vertex = try s.require(path.subShapes(ofType: .vertex).first, "spine start")
        atVertex.add(profile: profile, atVertex: vertex)
        _ = atVertex.build()

        let box = try s.require(Shape.box(width: 3, height: 3, depth: 3), "box")
        let faces = box.subShapes(ofType: .face)
        let context = ReShapeContext()
        context.remove(faces[5])
        let recorded = context.isRecorded(faces[5])
        let open = try s.require(context.apply(to: box), "box without a face")
        try s.add(open, Paint.orange, at: SIMD3(0, 8, 0), "face removed")
        context.clear()
        let ball = try s.require(Shape.sphere(radius: 1.5), "ball")
        context.replace(box, with: ball)
        let swapped = try s.require(context.value(for: box), "replacement")
        try s.add(swapped, Paint.green, at: SIMD3(6, 8, 0), "replaced shape")

        let sewing = try s.require(SewingBuilder(tolerance: 1e-4), "sewing")
        sewing.setFaceMode(true)
        sewing.setFloatingEdgesMode(false)
        sewing.setNonManifoldMode(false)
        sewing.setMinTolerance(1e-6)
        sewing.setMaxTolerance(1e-2)
        for face in faces.dropLast() { sewing.add(face) }
        sewing.load(faces[0])
        for face in faces { sewing.add(face) }
        sewing.perform()
        let sewn = try s.require(sewing.result, "sewn shell")
        try s.add(sewn, Paint.purple, at: SIMD3(12, 8, 0), "sewn faces")
        let edge = try s.require(faces[0].subShapes(ofType: .edge).first, "edge")
        let history =
            "modified \(sewing.isModified(faces[0])) \(sewing.modified(faces[0]) != nil), "
            + "degenerated \(sewing.isDegenerated(edge)), section \(sewing.isSectionBound(edge)), "
            + "face of an edge \(sewing.whichFace(edge) != nil)"
        s.note(
            reports.joined(separator: "; ")
                + "; \(sections.count) simulated sections; reshape recorded \(recorded); sewing "
                + "\(sewing.nbContigousEdges) contiguous, \(sewing.nbFreeEdges) free, "
                + "\(sewing.nbDegeneratedShapes) degenerated, \(sewing.nbDeletedFaces) deleted "
                + "faces (\(sewing.deletedFace(at: 0) != nil)); \(history)")
    }

    private static func analysis(_ s: DemoScene) throws {
        let disc = try s.require(
            Shape.edge2dFullCircle(center: .zero, direction: SIMD2(1, 0), radius: 2), "2D circle")
        let oval = try s.require(
            Shape.edge2dEllipse(
                center: SIMD2(6, 0), direction: SIMD2(1, 0), majorRadius: 2.5, minorRadius: 1),
            "2D ellipse")
        let arc = try s.require(
            Shape.edge2dEllipseArc(
                center: SIMD2(12, 0), direction: SIMD2(1, 0), majorRadius: 2, minorRadius: 1,
                u1: 0, u2: 4), "2D arc")
        for (i, edge) in [disc, oval, arc].enumerated() {
            try s.add(edge, Paint.series(i), "2D edge")
            let extracted = try s.require(edge.extractEdgeCurve3D(), "curve of the edge")
            let byCount = try s.require(edge.uniformAbscissa(pointCount: 9), "abscissas by count")
            let byLength = try s.require(edge.uniformAbscissa(distance: 1), "abscissas by distance")
            let part = try s.require(
                edge.uniformAbscissa(
                    pointCount: 4, u1: extracted.first, u2: extracted.last * 0.5), "part by count")
            _ = edge.uniformAbscissa(distance: 0.5, u1: extracted.first, u2: extracted.last * 0.5)
            try s.points(
                byCount.map { extracted.curve.point(at: $0) }, Paint.white, radius: 0.1,
                "equal spacing")
            for u in part { s.marker(extracted.curve.point(at: u), Paint.yellow, radius: 0.16) }
            s.note("edge \(i): \(byLength.count) points at spacing 1")
        }

        let box = try s.require(Shape.box(width: 3, height: 3, depth: 3), "box")
        try s.add(box, Paint.translucent(Paint.steel), at: SIMD3(0, 6, 0), "box")
        let face = try s.require(box.subShapes(ofType: .face).first, "face")
        let wire = try s.require(face.subShapes(ofType: .wire).first, "wire")
        let edge = try s.require(wire.subShapes(ofType: .edge).first, "edge")
        let surface = try s.require(face.extractFaceSurface(), "surface of the face")
        try s.add(
            Shape.faceFromSphere(center: SIMD3(7, 6, 0), radius: 2, uMin: 0, uMax: 4, vMin: -1, vMax: 1),
            Paint.blue, "spherical face")

        let checks: [(String, Bool)] = [
            ("has curve", EdgeAnalysis.hasCurve3d(edge)),
            ("closed", EdgeAnalysis.isClosed3d(edge)),
            ("has pcurve", EdgeAnalysis.hasPCurve(edge, face: face)),
            ("seam", EdgeAnalysis.isSeam(edge, face: face)),
            ("vertex and curve", EdgeAnalysis.checkVerticesWithCurve3d(edge)),
            ("vertex and pcurve", EdgeAnalysis.checkVerticesWithPCurve(edge, face: face)),
            ("curve and pcurve", EdgeAnalysis.checkCurve3dWithPCurve(edge, face: face)),
            ("same range", Shape.checkSameRange(edge: edge)),
            ("order", SAWireAnalysis.checkOrder(wire: wire, face: face)),
            ("connected", SAWireAnalysis.checkConnected(wire: wire, face: face)),
            ("small", SAWireAnalysis.checkSmall(wire: wire, face: face)),
            ("degenerated", SAWireAnalysis.checkDegenerated(wire: wire, face: face)),
            ("closed wire", SAWireAnalysis.checkClosed(wire: wire, face: face)),
            ("self intersecting", SAWireAnalysis.checkSelfIntersection(wire: wire, face: face)),
            ("3D gaps", SAWireAnalysis.checkGaps3d(wire: wire, face: face)),
            ("2D gaps", SAWireAnalysis.checkGaps2d(wire: wire, face: face)),
            ("edge curves", SAWireAnalysis.checkEdgeCurves(wire: wire, face: face)),
            ("lacking", SAWireAnalysis.checkLacking(wire: wire, face: face)),
            ("connected edge", SAWireAnalysis.checkConnectedEdge(wire: wire, face: face, edgeIndex: 1)),
            ("small edge", SAWireAnalysis.checkSmallEdge(wire: wire, face: face, edgeIndex: 1)),
            (
                "degenerated edge",
                SAWireAnalysis.checkDegeneratedEdge(wire: wire, face: face, edgeIndex: 1)
            ),
            ("edge gap", SAWireAnalysis.checkGap3dEdge(wire: wire, face: face, edgeIndex: 1)),
        ]
        let flagged = checks.filter(\.1).map(\.0)
        let same = EdgeAnalysis.checkSameParameter(edge)
        let tolerance = EdgeAnalysis.checkVertexTolerance(edge, face: face)
        let overlap = EdgeAnalysis.checkOverlapping(edge, edge)
        let uv = try s.require(EdgeAnalysis.boundUV(edge, face: face), "UV ends")
        let end = try s.require(EdgeAnalysis.endTangent2d(edge, face: face, atEnd: false), "tangent")
        let range = EdgeAnalysis.checkPCurveRange(edge, face: face, first: 0, last: 1)
        try s.line(
            [EdgeAnalysis.firstVertex(edge), EdgeAnalysis.lastVertex(edge)].map {
                $0 + SIMD3(0, 6, 0)
            }, Paint.red, "first and last vertex")
        let vertex = try s.require(edge.subShapes(ofType: .vertex).first, "vertex")
        s.marker(vertex.vertexPoint + SIMD3(0, 6, 0), Paint.yellow, radius: 0.25)

        let messy = try s.require(Shape.sphere(radius: 1), "sphere")
        _ = messy.mesh(linearDeflection: 0.2)
        messy.cleanTriangulation()
        messy.cleanGeometry()
        messy.clean()
        messy.updateTolerances()
        s.note(
            "flagged: \(flagged.joined(separator: ", ")); same parameter deviation "
                + "\(s.num(same.maxDeviation, "deviation", digits: 9)) (problem \(same.problemFound)), "
                + "tolerance increase \(tolerance.needsIncrease), overlapping \(overlap.overlapping), "
                + "UV \(s.num(uv.uFirst, "u")),\(s.num(uv.vFirst, "v")), tangent \(end.tangent), "
                + "pcurve range ok \(range), outer bound "
                + "\(SAWireAnalysis.checkOuterBound(wire: wire, face: face).map { "\($0)" } ?? "?"), "
                + "\(SAWireAnalysis.edgeCount(wire: wire, face: face)) edges, distances "
                + "\(s.num(SAWireAnalysis.minDistance3d(wire: wire, face: face), "d")) "
                + "\(s.num(SAWireAnalysis.maxDistance3d(wire: wire, face: face), "d")) "
                + "\(s.num(SAWireAnalysis.minDistance2d(wire: wire, face: face), "d")) "
                + "\(s.num(SAWireAnalysis.maxDistance2d(wire: wire, face: face), "d")); face wires "
                + "\(face.faceWireCount), surface continuity \(surface.continuity), edge tolerance "
                + "\(edge.edgeTolerance), degenerate \(edge.isEdgeDegenerated), children "
                + "\(face.nbChildren), orientation \(face.orientation), hash \(face.hashCode != 0)")
    }

    private static func splines(_ s: DemoScene) throws {
        let spline = try s.require(
            Curve3D.interpolate(points: [
                SIMD3(0, 0, 0), SIMD3(2, 3, 0), SIMD3(5, -1, 0), SIMD3(8, 2, 0),
            ]), "spline")
        try s.add(spline, Paint.grey, "original spline")
        let edit = spline.bspline
        let poles = edit.poleCount
        let middle = edit.pole(at: 2)
        s.expect(edit.setPole(at: 2, to: middle + SIMD3(0, 3, 0)), "a moved pole")
        _ = edit.setWeight(at: 2, to: 1.5)
        let range = spline.domain
        _ = edit.insertKnot(u: (range.lowerBound + range.upperBound) / 2, multiplicity: 1)
        _ = edit.increaseDegree(to: 4)
        try s.add(spline, Paint.blue, "edited spline")
        try s.points((1...edit.poleCount).map { edit.pole(at: $0) }, Paint.yellow, radius: 0.15, "poles")
        let knots = "\(edit.knotCount) knots \(edit.knots.count), multiplicities \(edit.multiplicities)"
        let resolution = edit.resolution(tolerance3d: 1e-3)
        _ = edit.removeKnot(at: 2, multiplicity: 0, tolerance: 10)
        _ = edit.segment(u1: range.lowerBound, u2: range.upperBound * 0.9)
        _ = edit.setPeriodic(false)

        let curve = try s.require(
            Curve3D.bezier(poles: [SIMD3(10, 0, 0), SIMD3(11, 3, 0), SIMD3(13, 0, 0)]), "Bezier")
        let bezier = curve.bezier
        s.expect(bezier.insertPoleAfter(index: 2, point: SIMD3(12, -2, 0)), "an inserted pole")
        _ = bezier.setPole(at: 1, to: SIMD3(10, 0, 0))
        _ = bezier.setWeight(at: 2, to: 2)
        _ = bezier.increaseDegree(to: 5)
        try s.add(curve, Paint.orange, "edited Bezier")
        try s.points(
            (1...bezier.poleCount).map { bezier.pole(at: $0) }, Paint.red, radius: 0.15,
            "Bezier poles")
        _ = bezier.removePole(at: 3)
        _ = bezier.segment(u1: 0, u2: 0.8)

        let planar = try s.require(
            Curve2D.interpolate(through: [SIMD2(0, -5), SIMD2(3, -3), SIMD2(6, -6)]), "2D spline")
        let flat = planar.bspline
        _ = flat.setPole(at: 2, to: flat.pole(at: 2) + SIMD2(0, 1))
        _ = flat.setWeight(at: 2, to: 1.2)
        _ = flat.insertKnot(u: (planar.domain.lowerBound + planar.domain.upperBound) / 2)
        _ = flat.increaseDegree(to: 4)
        let flatKnots = flat.knotCount
        try s.add(planar, Paint.green, "edited 2D spline")
        let turn = try s.require(Transform2D.rotation(center: SIMD2(3, -5), angle: 0.4), "rotation")
        let move = try s.require(Transform2D.translation(dx: 9, dy: 0), "translation")
        let flip = try s.require(
            Transform2D.mirrorAxis(origin: SIMD2(0, -5), direction: SIMD2(1, 0)), "mirror")
        let grow = try s.require(Transform2D.scale(center: SIMD2(3, -5), factor: 0.5), "scale")
        let point = try s.require(Transform2D.mirrorPoint(SIMD2(3, -8)), "point mirror")
        let chain = try s.require(move.composed(with: turn), "composition")
        let twice = try s.require(turn.powered(3), "power")
        let undo = try s.require(chain.inverted(), "inverse")
        let unit = try s.require(Transform2D.identity(), "identity")
        for (i, transform) in [chain, flip, grow, point, twice].enumerated() {
            try s.add(transform.apply(to: planar), Paint.series(i), "transformed 2D spline")
        }

        let first = try s.require(
            Curve3D.segment(from: SIMD3(0, 6, 0), to: SIMD3(3, 6, 0)), "first piece")
        let second = try s.require(
            Curve3D.segment(from: SIMD3(3, 6, 0), to: SIMD3(6, 8, 0)), "second piece")
        let whole = try s.require(Curve3D.concatenate([first, second]), "concatenation")
        try s.add(whole, Paint.cyan, "concatenated")
        let smooth = Curve3D.concatenateG1(curves: [first, second])

        let roots = TrigRoots.solve(c: 1, e: -0.3, from: 0, to: 2 * .pi)
        let trig = { (x: Double) in cos(x) - 0.3 }
        try s.outline(
            (0...60).map {
                let x = Double($0) / 60 * 2 * .pi
                return SIMD2(x + 10, trig(x) * 2 + 7)
            }, Paint.magenta, closed: false)
        try s.outline([SIMD2(10, 7), SIMD2(16.3, 7)], Paint.grey, closed: false)
        for root in roots { s.marker(SIMD2(root + 10, 7), Paint.red, radius: 0.18) }
        let infinite = TrigRoots.hasInfiniteRoots(from: 0, to: 1)

        let folder = s.temporaryURL("listing")
        try Data("x".utf8).write(to: folder)
        let directory = folder.deletingLastPathComponent().path
        let listed = FileIterator.list(path: directory, mask: "*")
        s.note(
            "3D spline \(poles) then \(edit.poleCount) poles of degree \(edit.degree), \(knots), "
                + "resolution \(s.num(resolution, "resolution", digits: 6)), weight "
                + "\(s.num(edit.weight(at: 1), "weight")), rational \(edit.isRational); Bezier degree "
                + "\(bezier.degree), rational \(bezier.isRational); 2D \(flatKnots) knots, degree "
                + "\(flat.degree), rational \(flat.isRational), resolution "
                + "\(s.num(flat.resolution(tolerance: 1e-3), "resolution", digits: 6)); transform "
                + "scale \(grow.scaleFactor) negative \(flip.isNegative), inverse of the origin "
                + "\(undo.apply(to: chain.apply(to: .zero))), identity \(unit.matrixValues.a11); "
                + "continuity \(whole.continuity) (\(whole.continuityClass)), G1 join "
                + "\(smooth != nil); trig roots \(roots.map { s.num($0, "root") }), infinite "
                + "\(infinite); \(FileIterator.count(path: directory)) file(s), first "
                + "\(FileIterator.name(path: directory, index: 0) ?? "?") of \(listed.count)")
    }
}
