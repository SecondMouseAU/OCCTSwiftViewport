// ShapeCompletionDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Shape-Completions.md: coherent triangulations, sub-shape distances, evolved
// shapes, GeomFill laws and profilers, general transforms, triangulation queries, edge and face
// adaptors, the ThruSections and ShapeFix builders, and BRep_Tool queries.

import OCCTSwift

@MainActor
enum ShapeCompletionDemos {
    static let all: [Demo] = [
        Demo(.shapeCompletions, "distances", "Sub-shape Distance", distances),
        Demo(.shapeCompletions, "triangulation", "Coherent Triangulation", triangulation),
        Demo(.shapeCompletions, "evolved", "Evolved and Offset Ancestors", evolved),
        Demo(.shapeCompletions, "laws", "Profilers and Location Laws", laws),
        Demo(.shapeCompletions, "transforms", "Matrix Transforms and Split", transforms),
        Demo(.shapeCompletions, "nodes", "Triangulation Queries", nodes),
        Demo(.shapeCompletions, "adaptors", "Edge and Face Adaptors", adaptors),
        Demo(.shapeCompletions, "builders", "ThruSections and ShapeFix", builders),
        Demo(.shapeCompletions, "brepTool", "BRep_Tool Queries", brepTool),
    ]

    /// Minimum distance between two edges. The algorithm takes sub-shapes (a vertex, edge or
    /// face), not solids: two solids give no solution and a distance of 1e10.
    private static func distances(_ s: DemoScene) throws {
        func ring(_ center: SIMD3<Double>, _ normal: SIMD3<Double>, _ radius: Double) throws
            -> Shape
        {
            try s.require(
                Shape.edgeFromCircle(
                    center: center, axis: normal, radius: radius, p1: 0, p2: 2 * .pi),
                "circle edge")
        }
        let first = try ring(.zero, SIMD3(0, 0, 1), 2)
        let second = try ring(SIMD3(6, 1, 1), SIMD3(1, 1, 0), 1.5)
        try s.add(first, Paint.blue)
        try s.add(second, Paint.orange)
        let result = first.distanceSS(to: second)
        s.expect(result.isDone && result.solutionCount > 0, "a distance solution")
        try s.line([result.point1, result.point2], Paint.white, "shortest segment")
        s.marker(result.point1, Paint.yellow)
        s.marker(result.point2, Paint.yellow)

        let box = try s.require(Shape.box(width: 2, height: 2, depth: 2), "box")
        let side = try s.require(
            box.subShapes(ofType: .face).first { ($0.center?.z ?? 0) > 0.9 }, "top face")
        let inertia = side.vinertGK(tolerance: 1e-4)
        try s.add(box, Paint.translucent(Paint.green, 0.4), at: SIMD3(0, 5, 0))
        s.note(
            "edge to edge distance \(s.num(result.distance, "distance", digits: 3)) "
                + "(\(result.solutionCount) solution); volume contribution of one box face "
                + s.num(inertia.mass, "mass", digits: 3))
    }

    /// Poly_CoherentTriangulation built by hand and from a meshed shape.
    private static func triangulation(_ s: DemoScene) throws {
        let mesh = CoherentTriangulation.create()
        let corners: [SIMD3<Double>] = [
            SIMD3(0, 0, 0), SIMD3(3, 0, 0), SIMD3(3, 3, 0), SIMD3(0, 3, 0), SIMD3(1.5, 1.5, 2),
        ]
        let ids = corners.map { mesh.setNode(x: $0.x, y: $0.y, z: $0.z) }
        for (a, b) in [(0, 1), (1, 2), (2, 3), (3, 0)] {
            s.expect(mesh.addTriangle(ids[a], ids[b], ids[4]), "triangle \(a)-\(b)-apex")
            try s.line([corners[a], corners[b], corners[4], corners[a]], Paint.yellow, "triangle")
        }
        let links = mesh.computeLinks()
        // getResult builds the triangulation that nodeCoords reads, numbering nodes from 1.
        let built = try s.require(mesh.getResult(), "pyramid result")
        for i in 1...built.nodeCount {
            let node = try s.require(mesh.nodeCoords(at: i), "node \(i)")
            s.marker(SIMD3(node.x, node.y, node.z), Paint.red)
        }

        let ball = try s.require(Shape.sphere(radius: 2), "sphere")
        _ = ball.mesh(linearDeflection: 0.08)
        let copied = try s.require(
            CoherentTriangulation.createFromMesh(ball), "triangulation of a meshed sphere")
        let size = try s.require(copied.getResult(), "result")
        let nodes = (1...size.nodeCount).compactMap { i in
            copied.nodeCoords(at: i).map { SIMD3($0.x + 7, $0.y + 1.5, $0.z) }
        }
        try s.points(nodes, Paint.cyan, radius: 0.05, "sphere nodes")
        s.note(
            "pyramid: \(mesh.triangleCount) triangles, \(links) links; sphere copy: "
                + "\(size.nodeCount) nodes, \(size.triangleCount) triangles")
    }

    /// Walls evolved from a face boundary, and tracing an offset wire back to the face.
    private static func evolved(_ s: DemoScene) throws {
        let face = try s.require(
            Wire.rectangle(width: 6, height: 4).flatMap { Shape.face(from: $0) }, "spine face")
        let line = try s.require(
            Wire.polygon3D([SIMD3(0, 0, 0), SIMD3(0, 0, 2)], closed: false)
                .flatMap(Shape.fromWire), "profile")
        let walls = try s.require(
            Shape.evolved(spineFace: face, profileWire: line), "evolved walls")
        try s.add(walls, Paint.blue)

        let shift = SIMD3<Double>(10, 0, 0)
        let ancestors = try s.require(
            OffsetAncestors.create(face: face, offset: 1), "offset ancestors")
        s.expect(ancestors.isDone, "the offset to build")
        let wire = try s.require(ancestors.offsetWire, "offset wire")
        try s.add(face, Paint.grey, at: shift)
        var traced = 0
        for edge in wire.subShapes(ofType: .edge) {
            let has = ancestors.hasAncestor(edge)
            if has, ancestors.ancestor(of: edge)?.shapeType == .edge { traced += 1 }
            try s.add(edge, has ? Paint.yellow : Paint.red, at: shift, "offset edge")
        }
        s.note(
            "evolved walls of area \(s.num(walls.surfaceArea, "area")); "
                + "\(traced) offset edges traced to face edges")
    }

    /// GeomFill's profiler, approximated surface, section placement and location laws.
    private static func laws(_ s: DemoScene) throws {
        func curve(_ z: Double, _ bulge: Double) throws -> Curve3D {
            try s.require(
                Curve3D.bezier(poles: [
                    SIMD3(0, 0, z), SIMD3(1, bulge, z), SIMD3(3, -bulge, z), SIMD3(4, 0, z),
                ]), "section curve")
        }
        let sections = [try curve(0, 1), try curve(1.5, 2), try curve(3, 0.5)]
        for section in sections { try s.add(section, Paint.yellow, "section") }
        let profiler = CurveProfiler.create()
        sections.forEach { profiler.addCurve($0) }
        s.expect(profiler.perform(), "the profiler to make the sections compatible")
        let knots = profiler.knotsAndMults()
        // Profiler curve indices start at 1.
        try s.points(profiler.poles(curveIndex: 1), Paint.white, "profiled poles")
        let approximated = try s.require(
            Surface.appSurf(curves: sections), "approximated surface data")

        let path = try s.require(
            Curve3D.bezier(poles: [
                SIMD3(7, 0, 0), SIMD3(7, 3, 1), SIMD3(9, 4, 3), SIMD3(9, 6, 4),
            ]), "path")
        try s.add(path, Paint.cyan, "path")
        let across = try s.require(
            Curve3D.segment(from: SIMD3(6, 1, 1), to: SIMD3(9, 1, 1)), "crossing section")
        try s.add(across, Paint.orange, "crossing section")
        let placement = path.sectionPlacement(section: across)
        s.expect(placement.isDone, "the section to be placed")

        let law = LocationDraft.create(direction: SIMD3(0, 0, 1), angle: .pi / 18)
        s.expect(law.setCurve(path), "the draft law to take the path")
        let domain = path.domain
        let middle = (domain.lowerBound + domain.upperBound) / 2
        let location = try s.require(law.evaluate(at: middle), "draft law at the middle")
        let guide = try s.require(
            Curve3D.bezier(poles: [
                SIMD3(8.5, 0, 1), SIMD3(8.5, 3, 2), SIMD3(10.5, 4, 4), SIMD3(10.5, 6, 5),
            ]), "guide")
        try s.add(guide, Paint.magenta, "guide curve")
        let arcLength = GuideTrihedronAC.create(guideCurve: guide)
        let plan = GuideTrihedronPlan.create(guideCurve: guide)
        for (law, fraction) in [(true, 0.3), (false, 0.7)] {
            let t = domain.lowerBound + (domain.upperBound - domain.lowerBound) * fraction
            let origin = path.point(at: t)
            let frame: (tangent: SIMD3<Double>, normal: SIMD3<Double>, binormal: SIMD3<Double>)?
            if law {
                s.expect(arcLength.setCurve(path), "arc-length trihedron path")
                frame = arcLength.evaluate(at: t)
            } else {
                s.expect(plan.setCurve(path), "planar trihedron path")
                frame = plan.evaluate(at: t)
            }
            let axes = try s.require(frame, "guided trihedron")
            try s.arrow(origin, origin + axes.tangent, Paint.red)
            try s.arrow(origin, origin + axes.normal, Paint.green)
            try s.arrow(origin, origin + axes.binormal, Paint.white)
        }
        s.note(
            "sections profiled to degree \(profiler.degree), \(profiler.poleCount) poles, "
                + "\(knots.knots.count) knots; approximation "
                + "\(approximated.nbUPoles) x \(approximated.nbVPoles) poles; section at path "
                + "parameter \(s.num(placement.parameterOnPath, "parameter")); draft law "
                + "translation z \(s.num(location.translation.z, "translation"))")
    }

    /// Grouped and interleaved matrices, splitting with tools and a boolean with history.
    private static func transforms(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 2, height: 2, depth: 2), "box")
        let c = 0.7071067811865476
        let turn = try s.require(
            Matrix12Grouped([c, -c, 0, c, c, 0, 0, 0, 1, 4, 0, 0]), "grouped matrix")
        try s.add(box, Paint.grey)
        try s.add(box.transformed(matrix: turn), Paint.blue, "rigid transform")
        let shear = try s.require(
            TransformMatrix3D([1, 0, 0.6, 8, 0, 1, 0, 0, 0, 0, 1.5, 0]), "shear matrix")
        try s.add(box.gTransformed(matrix: shear), Paint.orange, "general transform")

        let knife = try s.require(
            Shape.faceFromPlane(
                origin: SIMD3(0, 5, 0), normal: SIMD3(1, 1, 1), uRange: -4...4, vRange: -4...4),
            "knife")
        let target = try s.require(box.translated(by: SIMD3(0, 5, 0)), "target")
        let split = try s.require(target.split(tools: [knife]), "split with a tool")
        for (i, part) in split.subShapes(ofType: .solid).enumerated() {
            try s.add(part, Paint.series(i + 2), at: SIMD3(Double(i) * 1.5, 0, 0))
        }
        let ball = try s.require(Shape.sphere(center: SIMD3(8, 6, 1), radius: 1.2), "ball")
        let block = try s.require(box.translated(by: SIMD3(7, 5, 0)), "block")
        let history = try s.require(block.subtractedWithHistory(ball), "cut with history")
        try s.add(history.shape, Paint.purple)
        let cut = try s.require(
            block.section(with: ball, tolerance: 1e-4), "section with a tolerance")
        try s.add(cut, Paint.yellow, "section curves")
        s.note(
            "rotated (grouped matrix), sheared (general matrix), split into "
                + "\(split.subShapes(ofType: .solid).count), cut history: modified "
                + "\(history.hasModified), generated \(history.hasGenerated), deleted "
                + "\(history.hasDeleted)")
    }

    /// Reading the nodes, triangles and normals stored on a meshed face.
    private static func nodes(_ s: DemoScene) throws {
        let torus = try s.require(Shape.torus(majorRadius: 3, minorRadius: 1), "torus")
        _ = torus.mesh(linearDeflection: 0.15)
        let face = try s.require(torus.subShapes(ofType: .face).first, "torus face")
        let count = face.triangulationNodeCount
        s.expect(count > 0, "a stored triangulation")
        var lines: [[SIMD3<Double>]] = []
        for i in 0..<face.triangulationTriangleCount {
            let t = face.triangulationTriangle(at: i)
            let a = face.triangulationNode(at: t.0)
            let b = face.triangulationNode(at: t.1)
            let c = face.triangulationNode(at: t.2)
            lines.append([a, b, c, a])
        }
        try s.lines(lines, Paint.blue, "triangles")
        var uv = SIMD2<Double>(0, 0)
        if face.triangulationHasNormals {
            for i in stride(from: Int32(0), to: count, by: 9) {
                let p = face.triangulationNode(at: i)
                try s.arrow(p, p + face.triangulationNormal(at: i) * 0.5, Paint.yellow)
            }
        }
        if face.triangulationHasUVNodes { uv = face.triangulationUVNode(at: count - 1) }
        s.note(
            "\(count) nodes, \(face.triangulationTriangleCount) triangles, deflection "
                + "\(s.num(face.triangulationDeflection, "deflection", digits: 3)), normals "
                + "\(face.triangulationHasNormals), last node at u \(s.num(uv.x, "u")) v "
                + s.num(uv.y, "v"))
    }

    /// Evenly spaced points by arc length, a UV grid on a face, and whole-shape figures.
    private static func adaptors(_ s: DemoScene) throws {
        let arc = try s.require(
            Wire.bspline([
                SIMD3(0, 0, 0), SIMD3(1, 4, 0), SIMD3(2, -2, 2), SIMD3(8, 2, 1),
                SIMD3(9, 0, 0),
            ]).flatMap(Shape.fromWire)?.subShapes(ofType: .edge).first, "spline edge")
        try s.add(arc, Paint.cyan)
        let domain = arc.edgeAdaptorDomain
        let length = arc.edgeArcLength
        for i in 0...10 {
            let t = arc.edgeParameterAtFraction(Double(i) / 10)
            s.marker(arc.edgeAdaptorValue(at: t), Paint.yellow)
        }
        let third = arc.edgeParameterAtArcLength(length / 3, from: domain.lowerBound)
        s.marker(arc.edgeAdaptorValue(at: third), Paint.red, radius: 0.2)
        let head = arc.edgeArcLength(from: domain.lowerBound, to: third)
        s.expect(abs(head - length / 3) < 1e-4, "a third of the length at a third of the length")

        let torus = try s.require(
            Shape.torus(majorRadius: 2.5, minorRadius: 0.8)?.translated(by: SIMD3(4, 8, 0)),
            "torus")
        let face = try s.require(torus.subShapes(ofType: .face).first, "face")
        let bounds = face.faceAdaptorBounds
        var grid: [SIMD3<Double>] = []
        for i in 0..<24 {
            for j in 0..<8 {
                grid.append(face.faceAdaptorValue(
                    u: bounds.uMin + (bounds.uMax - bounds.uMin) * Double(i) / 24,
                    v: bounds.vMin + (bounds.vMax - bounds.vMin) * Double(j) / 8))
            }
        }
        try s.points(grid, Paint.green, "UV grid")
        let centroid = try s.require(torus.centroid, "centroid")
        s.marker(centroid, Paint.white, radius: 0.2)
        s.note(
            "edge length \(s.num(length, "length")) (curve type \(arc.edgeAdaptorCurveType)), "
                + "face surface type \(face.faceAdaptorSurfaceType); torus OBB volume "
                + "\(s.num(torus.obbVolume, "obb")), diagonal "
                + "\(s.num(torus.boundingDiagonal, "diagonal")), edge total "
                + "\(s.num(torus.totalEdgeLength, "edges")), free edges \(torus.hasFreeEdges), "
                + "max tolerances \(torus.maxFaceTolerance) \(torus.maxEdgeTolerance) "
                + "\(torus.maxVertexTolerance)")
    }

    /// The ThruSections builder, and ShapeFix run on its result.
    private static func builders(_ s: DemoScene) throws {
        let loft = ThruSectionsBuilder(isSolid: true, isRuled: false)
        for (radius, z) in [(2.0, 0.0), (0.8, 2.0), (1.6, 4.0)] {
            let wire = try s.require(
                Wire.circle(origin: SIMD3(0, 0, z), radius: radius).flatMap(Shape.fromWire),
                "section")
            loft.addWire(wire)
        }
        loft.setSmoothing(true)
        loft.setMaxDegree(8)
        s.expect(loft.build(), "the loft to build")
        let solid = try s.require(loft.shape, "lofted solid")
        try s.add(solid, Paint.blue)

        let fixer = ShapeFixer(shape: solid)
        fixer.setPrecision(1e-6)
        fixer.setMinTolerance(1e-7)
        fixer.setMaxTolerance(1e-3)
        _ = fixer.perform()
        let fixed = try s.require(fixer.shape, "fixed shape")
        try s.add(fixed, Paint.green, at: SIMD3(6, 0, 0))
        let skin = try s.require(solid.subShapes(ofType: .face).first, "lofted face")
        let composed = try s.require(skin.composeShell(uPatches: 2), "composed shell")
        try s.add(composed, Paint.orange, at: SIMD3(12, 0, 0))
        s.note(
            "loft volume \(s.num(solid.volume, "loft volume")); ShapeFix changed something: "
                + "\(fixer.status(.done))")
    }

    /// Curves on surfaces, continuity between faces, and sections by plane and surface.
    private static func brepTool(_ s: DemoScene) throws {
        let cylinder = try s.require(Shape.cylinder(radius: 2, height: 4), "cylinder")
        let faces = cylinder.subShapes(ofType: .face)
        let side = try s.require(faces.first { ($0.center?.z ?? 0) > 1 && ($0.center?.z ?? 0) < 3 },
            "side face")
        let rim = try s.require(
            side.subShapes(ofType: .edge).first { ($0.center?.z ?? 0) > 3 }, "top rim")
        let cap = try s.require(faces.first { ($0.center?.z ?? 0) > 3.9 }, "top cap")
        try s.add(cylinder, Paint.translucent(Paint.blue, 0.4))

        let onSurface = try s.require(
            Shape.curveOnSurface(edge: rim, face: side), "curve on the side face")
        let smooth = Shape.hasContinuity(edge: rim, face1: side, face2: cap)
        let order = Shape.continuity(edge: rim, face1: side, face2: cap)
        let highest = Shape.maxContinuity(edge: rim)
        let degenerate = Shape.isDegenerated(edge: rim)
        let natural = Shape.naturalRestriction(face: side)
        let range = try s.require(Shape.rangeOnFace(edge: rim, face: side), "range on face")
        let ends = try s.require(Shape.uvPoints(edge: rim, face: side), "UV end points")
        let points = try s.require(Shape.polygon3D(edge: rim) ?? rim.edgeSamples(),
            "rim points")
        try s.line(points, Paint.yellow, "rim")

        let section = try s.require(
            cylinder.sectionWithPlane(normal: SIMD3(0.3, 0, 1), origin: SIMD3(0, 0, 2)),
            "plane section")
        try s.add(section, Paint.white, "plane section")
        let ball = try s.require(Surface.sphere(center: SIMD3(0, 0, 0), radius: 3), "sphere")
        let onBall = try s.require(cylinder.sectionWithSurface(ball), "surface section")
        try s.add(onBall, Paint.red, "sphere section")
        s.expect(!degenerate, "a real edge")
        s.note(
            "rim on side face: pcurve \(s.num(onSurface.first, "first")) to "
                + "\(s.num(onSurface.last, "last")), range \(s.num(range.last - range.first, "span")), "
                + "u \(s.num(ends.firstU, "u0")) to \(s.num(ends.lastU, "u1")); continuity recorded "
                + "\(smooth) (\(order), highest \(highest)), natural restriction \(natural)")
    }
}

extension Shape {
    /// Points along an edge shape by its adaptor, for edges with no stored 3D polygon.
    fileprivate func edgeSamples(_ count: Int = 48) -> [SIMD3<Double>] {
        let domain = edgeAdaptorDomain
        return (0...count).map { i in
            let span = domain.upperBound - domain.lowerBound
            return edgeAdaptorValue(at: domain.lowerBound + span * Double(i) / Double(count))
        }
    }
}
