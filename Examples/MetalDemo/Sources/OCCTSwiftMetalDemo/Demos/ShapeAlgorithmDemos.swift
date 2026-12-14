// ShapeAlgorithmDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Shape-Builders-2.md: intersections, face and wire builders, cylindrical holes,
// planar fillets and chamfers, fillet surfaces, sweep trihedra, 2D vectors, polygon and circle
// solvers, and topological transitions.

import OCCTSwift

@MainActor
enum ShapeAlgorithmDemos {
    static let all: [Demo] = [
        Demo(.shapeBuilders, "intersections", "Edge and Face Intersections", intersections),
        Demo(.shapeBuilders, "builders", "Face and Wire Builders", builders),
        Demo(.shapeBuilders, "holes", "Cylindrical Holes", holes),
        Demo(.shapeBuilders, "faceCorners", "Fillet and Chamfer a Face", view: .top, faceCorners),
        Demo(.shapeBuilders, "filletSurfaces", "Fillet Surfaces", filletSurfaces),
        Demo(.shapeBuilders, "trihedra", "Sweeps and Trihedra", trihedra),
        Demo(.shapeBuilders, "vectors2D", "2D Vectors", view: .top, vectors2D),
        Demo(.shapeBuilders, "polygons", "Polygon Interference", view: .top, polygons),
        Demo(.shapeBuilders, "circles", "Circle Solvers", view: .top, circles),
        Demo(.shapeBuilders, "transitions", "Topological Transitions", transitions),
    ]

    /// Where edges cross edges and faces, and faces cross faces.
    private static func intersections(_ s: DemoScene) throws {
        let horizontal = try s.require(
            Shape.edgeFromPoints(SIMD3(-3, 0, 0), SIMD3(3, 0, 0)), "horizontal edge")
        let diagonal = try s.require(
            Shape.edgeFromPoints(SIMD3(-2, -2, 0), SIMD3(2, 2, 0)), "diagonal edge")
        try s.add(horizontal, Paint.blue)
        try s.add(diagonal, Paint.orange)
        let crossings = try s.require(
            horizontal.edgeEdgeIntersection(with: diagonal), "edge-edge result")
        for part in crossings {
            s.marker(try s.require(part.point, "crossing point"), Paint.red, radius: 0.15)
        }

        let face = try s.require(
            Shape.faceFromPlane(
                origin: SIMD3(0, 0, 0), normal: SIMD3(1, 0, 0), uRange: -2...2, vRange: -2...2),
            "cutting face")
        try s.add(face, Paint.translucent(Paint.green, 0.35))
        let pierces = try s.require(
            horizontal.edgeFaceIntersection(with: face), "edge-face result")
        for part in pierces {
            s.marker(try s.require(part.point, "piercing point"), Paint.white, radius: 0.18)
        }
        let bean = try s.require(
            Shape.beanFaceIntersect(edge: horizontal, face: face), "bean intersection")

        let other = try s.require(
            Shape.faceFromPlane(
                origin: SIMD3(0, 0, 0), normal: SIMD3(0, 1, 1), uRange: -2...2, vRange: -2...2),
            "second face")
        try s.add(other, Paint.translucent(Paint.purple, 0.35))
        let meet = try s.require(face.faceFaceIntersection(with: other), "face-face result")
        for curve in meet.curves {
            let start = try s.require(curve.start, "curve start")
            let end = try s.require(curve.end, "curve end")
            try s.line([start, end], Paint.yellow, "face-face curve")
        }
        let box = try s.require(Shape.box(width: 2, height: 2, depth: 2), "box")
        let ball = try s.require(Shape.sphere(radius: 1.3), "ball")
        let section = try s.require(box.section(with: [ball]), "section")
        try s.add(section, Paint.cyan, at: SIMD3(6, 0, 0))
        try s.add(box, Paint.translucent(Paint.grey, 0.25), at: SIMD3(6, 0, 0))
        s.expect(!crossings.isEmpty && !pierces.isEmpty && !meet.curves.isEmpty, "intersections")
        s.note(
            "\(crossings.count) crossing, \(pierces.count) piercing, \(bean.ranges.count) bean "
                + "range, \(meet.curves.count) face-face curve, box-sphere section")
    }

    /// Faces from edges, shells taken apart, and point-in-face tests.
    private static func builders(_ s: DemoScene) throws {
        let points: [SIMD3<Double>] = [
            SIMD3(0, 0, 0), SIMD3(3, 0, 0), SIMD3(3, 2, 0), SIMD3(1.5, 3, 0), SIMD3(0, 2, 0),
        ]
        let edges = try points.indices.map { i in
            try s.require(
                Shape.edgeFromPoints(points[i], points[(i + 1) % points.count]), "edge \(i)")
        }
        let loose = try s.require(Shape.compound(edges), "loose edges")
        let wire = try s.require(loose.edgesToWires(), "edges to wires")
        let filled = try s.require(wire.wiresToFaces(), "wires to faces")
        try s.add(filled, Paint.blue)
        let face = try s.require(filled.subShapes(ofType: .face).first, "face")
        let inside = try s.require(face.pointInFace(), "point in face")
        s.marker(inside, Paint.yellow, radius: 0.15)
        let uv = try s.require(Face(face)?.project(point: inside), "parameters of the point")
        let classification = face.classifyPoint2d(u: uv.u, v: uv.v)
        s.expect(classification == .inside, "the point in the face to classify inside")

        let box = try s.require(Shape.box(width: 2, height: 2, depth: 2), "box")
        let shell = try s.require(box.subShapes(ofType: .shell).first, "shell")
        let parts = try s.require(shell.splitShell(), "split shell")
        s.expect(parts.count == 1, "one connected block in a closed shell")
        for (i, part) in parts.enumerated() {
            try s.add(part, Paint.series(i + 1), at: SIMD3(5.0 + Double(i) * 3, 0, 0))
        }
        let open = try s.require(
            Shape.sew(shapes: box.faces().dropLast().compactMap { Shape.fromFace($0) }),
            "open shell")
        try s.add(open, Paint.green, at: SIMD3(2, 5, 0))
        s.expect(open.isOpenShell && !shell.isOpenShell, "open and closed shells told apart")
        s.note(
            "pentagon from 5 edges; its interior point is \(classification), isHole "
                + "\(face.isHole()); connected blocks in the box shell: \(parts.count)")
    }

    /// The BRepFeat cylindrical hole in its through, blind and next-face forms.
    private static func holes(_ s: DemoScene) throws {
        let block = try s.require(Shape.box(width: 4, height: 4, depth: 3), "block")
        let axis = SIMD3<Double>(0, 0, -1)
        let top = SIMD3<Double>(0, 0, 4)
        let through = try s.require(
            block.cylindricalHole(axisOrigin: top, axisDirection: axis, radius: 1), "through hole")
        try s.add(through, Paint.blue)
        let blind = try s.require(
            block.cylindricalHoleBlind(
                axisOrigin: top, axisDirection: axis, radius: 1, depth: 4.5),
            "blind hole")
        try s.add(blind, Paint.orange, at: SIMD3(6, 0, 0))
        let next = try s.require(
            block.cylindricalHoleThruNext(axisOrigin: top, axisDirection: axis, radius: 0.6),
            "hole to the next face")
        try s.add(next, Paint.green, at: SIMD3(12, 0, 0))
        let ranged = try s.require(
            block.cylindricalHole(
                axisOrigin: top, axisDirection: axis, radius: 1.4, extent: .throughAll),
            "through-all hole")
        try s.add(ranged, Paint.purple, at: SIMD3(18, 0, 0))
        let status = block.cylindricalHoleStatus(axisOrigin: top, axisDirection: axis, radius: 1)
        s.expect(status == .noError, "a placeable hole, got \(status)")
        s.expect((blind.volume ?? 0) > (through.volume ?? 0), "the blind hole to remove less")
        s.note(
            "through \(s.num(through.volume, "through")), blind \(s.num(blind.volume, "blind")), "
                + "status \(status)")
    }

    /// Corners of a planar face rounded and cut, and two edges filleted or chamfered.
    private static func faceCorners(_ s: DemoScene) throws {
        let square = try s.require(
            Wire.rectangle(width: 3, height: 3).flatMap { Shape.face(from: $0) }, "square face")
        let rounded = try s.require(square.addFillet2d(vertexIndex: 0, radius: 0.9), "2D fillet")
        try s.add(rounded, Paint.blue)
        let cut = try s.require(
            square.addChamfer2d(edge1Index: 0, edge2Index: 1, d1: 1, d2: 0.6), "2D chamfer")
        try s.add(cut, Paint.orange, at: SIMD3(4, 0, 0))

        let base = try s.require(
            Shape.edgeFromPoints(SIMD3(0, 0, 0), SIMD3(3, 0, 0)), "first edge")
        let side = try s.require(
            Shape.edgeFromPoints(SIMD3(0, 0, 0), SIMD3(0, 3, 0)), "second edge")
        let fillet = try s.require(
            Shape.fillet2dEdges(
                edge1: base, edge2: side, planeNormal: SIMD3(0, 0, 1), radius: 1,
                nearPoint: SIMD3(0.5, 0.5, 0)),
            "edge fillet")
        let shift = SIMD3<Double>(8, -1.5, 0)
        for part in [fillet.modifiedEdge1, fillet.modifiedEdge2] {
            try s.add(part, Paint.green, at: shift, "trimmed edge")
        }
        try s.add(fillet.filletEdge, Paint.yellow, at: shift, "fillet edge")
        let chamfer = try s.require(
            Shape.chamfer2dEdges(edge1: base, edge2: side, d1: 1, d2: 1.5), "edge chamfer")
        let second = SIMD3<Double>(12, -1.5, 0)
        for part in [chamfer.modifiedEdge1, chamfer.modifiedEdge2] {
            try s.add(part, Paint.purple, at: second, "trimmed edge")
        }
        try s.add(chamfer.chamferEdge, Paint.white, at: second, "chamfer edge")
        s.note("one corner filleted r0.9, one chamfered 1 x 0.6; then the same on two edges")
    }

    /// The rolling-ball surfaces a fillet would use, without rebuilding the solid.
    private static func filletSurfaces(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 4, height: 4, depth: 3), "box")
        let edges = box.subShapes(ofType: .edge)
        let chosen = Array(edges.prefix(1))
        let result = try s.require(box.filletSurfaces(edges: chosen, radius: 1), "surfaces")
        s.expect(!result.surfaces.isEmpty, "at least one fillet surface")
        for info in result.surfaces {
            let bounds = info.surface.domain
            let trimmed = info.surface.trimmed(
                u1: info.firstParameter, u2: info.lastParameter,
                v1: bounds.vMin, v2: bounds.vMax)
            try s.add(trimmed ?? info.surface, Paint.yellow, "fillet surface")
        }
        try s.add(box, Paint.translucent(Paint.blue, 0.3))
        s.note("\(result.surfaces.count) surface for a radius 1 rolling ball, status "
            + "\(result.status)")
    }

    /// GeomFill's sweep of a section along a path, and the frames it can use.
    private static func trihedra(_ s: DemoScene) throws {
        let arc = try s.require(
            Wire.arc(center: .zero, radius: 4, startAngle: 0, endAngle: .pi * 0.75), "path")
        let path = try s.require(
            Shape.fromWire(arc)?.subShapes(ofType: .edge).first, "path edge")
        // The section is given in the moving frame: around the origin, not on the path.
        let ring = try s.require(
            Shape.edgeFromCircle(
                center: .zero, axis: SIMD3(0, 0, 1), radius: 0.6, p1: 0, p2: 2 * .pi),
            "section edge")
        let swept = try s.require(Shape.geomFillSweep(path: path, section: ring), "swept face")
        try s.add(swept, Paint.translucent(Paint.blue, 0.6))

        let domain = path.edgeAdaptorDomain
        let face = try s.require(
            Shape.faceFromPlane(
                origin: .zero, normal: SIMD3(0, 0, 1), uRange: -5...5, vRange: -5...5),
            "support plane")
        for (i, fraction) in [0.1, 0.5, 0.9].enumerated() {
            let t = domain.lowerBound + (domain.upperBound - domain.lowerBound) * fraction
            let at = path.edgeAdaptorValue(at: t)
            let frame: (tangent: SIMD3<Double>, normal: SIMD3<Double>, binormal: SIMD3<Double>)?
            switch i {
            case 0: frame = path.frenetTrihedron(at: t)
            case 1: frame = path.constantBiNormalTrihedron(at: t, biNormal: SIMD3(0, 0, 1))
            default: frame = path.darbouxTrihedron(onFace: face, at: t)
            }
            let axes = try s.require(frame, "trihedron \(i)")
            try s.arrow(at, at + axes.tangent * 1.2, Paint.red)
            try s.arrow(at, at + axes.normal * 1.2, Paint.green)
            try s.arrow(at, at + axes.binormal * 1.2, Paint.white)
        }
        let fixed = Shape.fixedTrihedron(tangent: SIMD3(1, 0, 0), normal: SIMD3(0, 0, 1))
        try s.arrow(.zero, fixed.tangent, Paint.red)
        try s.arrow(.zero, fixed.normal, Paint.green)
        try s.arrow(.zero, fixed.binormal, Paint.white)
        s.note("swept face; Frenet, constant-binormal, Darboux and fixed frames drawn")
    }

    /// The 2D vector and direction helpers, drawn as the vectors they describe.
    private static func vectors2D(_ s: DemoScene) throws {
        let a = SIMD2<Double>(3, 1)
        let b = SIMD2<Double>(1, 2.5)
        let an = Shape.vector2DNormalized(a)
        let bn = Shape.direction2DNormalized(b)
        func up(_ v: SIMD2<Double>) -> SIMD3<Double> { SIMD3(v.x, v.y, 0) }
        try s.arrow(.zero, up(a), Paint.blue)
        try s.arrow(.zero, up(b), Paint.orange)
        try s.arrow(.zero, up(an), Paint.cyan)
        try s.arrow(.zero, up(bn), Paint.yellow)
        let dot = Shape.vector2DDot(a: a, b: b)
        let cross = Shape.vector2DCross(a: a, b: b)
        try s.outline([.zero, a, a + b, b], Paint.grey)
        s.expect(abs(Shape.direction2DCross(a: an, b: bn) * Shape.vector2DMagnitude(a)
            * Shape.vector2DMagnitude(b) - cross) < 1e-9, "the two cross products to agree")
        s.note(
            "|a| \(s.num(Shape.vector2DMagnitude(a), "magnitude")), a.b \(s.num(dot, "dot")), "
                + "a x b \(s.num(cross, "cross")) (parallelogram), angle "
                + "\(s.num(Shape.vector2DAngle(a: a, b: b), "angle", digits: 3)) = "
                + s.num(Shape.direction2DAngle(a: an, b: bn), "angle", digits: 3))
    }

    /// Where two polygons cross each other, and where one crosses itself.
    private static func polygons(_ s: DemoScene) throws {
        let square: [SIMD2<Double>] = [
            SIMD2(0, 0), SIMD2(4, 0), SIMD2(4, 4), SIMD2(0, 4), SIMD2(0, 0),
        ]
        let triangle: [SIMD2<Double>] = [
            SIMD2(2, -1), SIMD2(5.5, 2.5), SIMD2(1, 5), SIMD2(2, -1),
        ]
        try s.outline(square, Paint.blue, closed: false)
        try s.outline(triangle, Paint.orange, closed: false)
        let mutual = Shape.polygonInterference(poly1: square, poly2: triangle)
        for point in mutual.points { s.marker(point, Paint.red, radius: 0.14) }

        let bowTie: [SIMD2<Double>] = [
            SIMD2(8, 0), SIMD2(12, 4), SIMD2(12, 0), SIMD2(8, 4), SIMD2(8, 0),
        ]
        try s.outline(bowTie, Paint.green, closed: false)
        let own = Shape.polygonSelfInterference(polygon: bowTie)
        for point in own.points { s.marker(point, Paint.white, radius: 0.18) }
        s.expect(!mutual.points.isEmpty && !own.points.isEmpty, "both interferences")
        s.note("\(mutual.points.count) crossings between square and triangle, "
            + "\(own.points.count) self-crossing")
    }

    /// GccAna circles through three points and tangent to lines, circles and points.
    private static func circles(_ s: DemoScene) throws {
        let p1 = SIMD2<Double>(0, 0), p2 = SIMD2<Double>(4, 0), p3 = SIMD2<Double>(1, 3)
        let through = Shape.circleThrough3Points(p1: p1, p2: p2, p3: p3)
        for p in [p1, p2, p3] { s.marker(p, Paint.red, radius: 0.14) }
        func draw(_ solutions: [Shape.Circle2DSolution], _ color: SIMD4<Float>, at: Double) throws {
            for solution in solutions {
                let circle = Wire.circle(
                    origin: SIMD3(solution.centerX + at, solution.centerY, 0),
                    radius: solution.radius)
                try s.add(circle, color, "solution circle")
            }
        }
        try draw(through, Paint.blue, at: 0)

        // Three lines forming a triangle: the incircle and the three excircles.
        let offset = 16.0
        let corners = [SIMD2<Double>(0, 0), SIMD2(4, 0), SIMD2(1, 3)]
        for i in 0..<3 {
            let a = corners[i], b = corners[(i + 1) % 3]
            let along = (b - a) / Shape.vector2DMagnitude(b - a)
            try s.outline(
                [a - along * 4 + SIMD2(offset, 0), b + along * 4 + SIMD2(offset, 0)],
                Paint.grey, closed: false)
        }
        let tangent = Shape.circleTangent3Lines(
            l1Point: corners[0], l1Dir: corners[1] - corners[0],
            l2Point: corners[1], l2Dir: corners[2] - corners[1],
            l3Point: corners[2], l3Dir: corners[0] - corners[2])
        try draw(tangent, Paint.orange, at: offset)

        let c1 = SIMD2<Double>(0, -10), c2 = SIMD2<Double>(5, -10), c3 = SIMD2<Double>(2.5, -6)
        for c in [c1, c2, c3] {
            try s.add(
                Wire.circle(origin: SIMD3(c.x, c.y, 0), radius: 1), Paint.white, "given circle")
        }
        let three = Shape.circleTangent3Circles(
            c1Center: c1, c1Radius: 1, c2Center: c2, c2Radius: 1, c3Center: c3, c3Radius: 1)
        try draw(Array(three.prefix(2)), Paint.green, at: 0)
        let twoAndPoint = Shape.circleTangent2CirclesPoint(
            c1Center: c1, c1Radius: 1, c2Center: c2, c2Radius: 1, point: SIMD2(2.5, -12))
        try draw(Array(twoAndPoint.prefix(1)), Paint.cyan, at: 0)
        let oneAndTwo = Shape.circleTangentCircle2Points(
            circleCenter: c3, circleRadius: 1, p1: SIMD2(7, -5), p2: SIMD2(9, -8))
        try draw(Array(oneAndTwo.prefix(1)), Paint.magenta, at: 0)
        let linesAndPoint = Shape.circleTangent2LinesPoint(
            l1Point: .zero, l1Dir: SIMD2(1, 0), l2Point: .zero, l2Dir: SIMD2(0, 1),
            point: SIMD2(2, 1))
        try draw(Array(linesAndPoint.prefix(1)), Paint.purple, at: 0)
        s.expect(through.count == 1 && tangent.count == 4, "1 circumcircle and 4 tritangents")
        s.note(
            "\(through.count) through 3 points, \(tangent.count) tangent to 3 lines, "
                + "\(three.count) to 3 circles, \(twoAndPoint.count) to 2 circles and a point")
    }

    /// Whether a curve goes in or out as it crosses a boundary.
    private static func transitions(_ s: DemoScene) throws {
        let tangent = SIMD3<Double>(1, 0, -1)
        let normal = SIMD3<Double>(1, 0, 0)
        let surfaceNormal = SIMD3<Double>(0, 0, 1)
        let plain = Shape.surfaceTransition(
            tangent: tangent, normal: normal, surfaceNormal: surfaceNormal)
        let curved = Shape.surfaceTransitionWithCurvature(
            tangent: tangent, normal: normal, maxDirection: SIMD3(1, 0, 0),
            minDirection: SIMD3(0, 1, 0), maxCurvature: 0.5, minCurvature: 0.2,
            surfaceNormal: surfaceNormal, surfaceMaxDirection: SIMD3(1, 0, 0),
            surfaceMinDirection: SIMD3(0, 1, 0), surfaceMaxCurvature: 0.1,
            surfaceMinCurvature: 0.05)
        let curve = Shape.curveTransition(
            tangent: SIMD3(1, -1, 0), boundaryTangent: SIMD3(1, 0, 0),
            boundaryNormal: SIMD3(0, 1, 0))
        let curveBent = Shape.curveTransitionWithCurvature(
            tangent: SIMD3(1, -1, 0), curveNormal: SIMD3(1, 1, 0), curveCurvature: 0.3,
            boundaryTangent: SIMD3(1, 0, 0), boundaryNormal: SIMD3(0, 1, 0), surfaceCurvature: 0.1)

        let plane = try s.require(
            Shape.faceFromPlane(
                origin: .zero, normal: surfaceNormal, uRange: -2...2, vRange: -2...2), "plane")
        try s.add(plane, Paint.translucent(Paint.blue, 0.4))
        try s.arrow(SIMD3(-1.5, 0, 1.5), SIMD3(1.5, 0, -1.5), Paint.yellow)
        try s.arrow(.zero, surfaceNormal * 1.5, Paint.green)
        try s.arrow(.zero, normal * 1.5, Paint.red)
        s.expect(plain.stateBefore != plain.stateAfter, "the crossing to change state")
        s.note(
            "surface: \(plain.stateBefore) then \(plain.stateAfter) (curved: "
                + "\(curved.stateBefore) then \(curved.stateAfter)); curve: \(curve.stateBefore) "
                + "then \(curve.stateAfter) (bent: \(curveBent.stateBefore) then "
                + "\(curveBent.stateAfter))")
    }
}
