// ShapeBuilderDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Shape-Builders-1.md: history, planar fillets, ruled and drafted shells,
// splitting, ray and line queries, local properties, silhouette contours and Coons patches.

import OCCTSwift

@MainActor
enum ShapeBuilderDemos {
    static let all: [Demo] = [
        Demo(.shapeBuilders, "split", "Splitter and Feature Builder", split),
        Demo(.shapeBuilders, "history", "History and Sewing", history),
        Demo(.shapeBuilders, "transforms", "Point and Axis Transforms", transforms),
        Demo(.shapeBuilders, "planarFillets", "Planar Fillets", view: .top, planarFillets),
        Demo(.shapeBuilders, "shells", "Ruled, Draft and Offset", shells),
        Demo(.shapeBuilders, "rays", "Rays, Lines and Distances", rays),
        Demo(.shapeBuilders, "localProperties", "Local Properties", localProperties),
        Demo(.shapeBuilders, "contours", "Silhouette Contours", contours),
        Demo(.shapeBuilders, "coons", "Coons and Intersections", coons),
    ]

    /// The general splitter, and BRepFeat fuse and cut.
    private static func split(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 3, height: 3, depth: 3), "box")
        let knife = try s.require(
            Shape.faceFromPlane(
                origin: .zero, normal: SIMD3(1, 1, 0), uRange: -4...4, vRange: -4...4),
            "knife face")
        let pieces = try s.require(Shape.split(objects: [box], by: [knife]), "split")
        for (i, solid) in pieces.subShapes(ofType: .solid).enumerated() {
            try s.add(solid, Paint.series(i), at: SIMD3(Double(i) * 1.5, Double(i) * -1.5, 0))
        }
        let ball = try s.require(Shape.sphere(center: SIMD3(1.5, 1.5, 1.5), radius: 1.2), "ball")
        let fused = try s.require(box.featFuse(with: ball), "feature fuse")
        try s.add(fused, Paint.green, at: SIMD3(8, 0, 0))
        let carved = try s.require(box.featCut(with: ball), "feature cut")
        try s.add(carved, Paint.purple, at: SIMD3(14, 0, 0))
        let checked = Shape.analyzeBoolean(box, ball, operation: .fuse)
        s.expect(checked, "the arguments to pass the boolean check")
        s.note(
            "\(pieces.subShapes(ofType: .solid).count) solids after splitting; BRepFeat fuse "
                + "\(s.num(fused.volume, "fuse")), cut \(s.num(carved.volume, "cut"))")
    }

    /// A history of modifications, and a shell sewn and closed into a solid.
    private static func history(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 2, height: 2, depth: 2), "box")
        let filleted = try s.require(box.filleted(radius: 0.4), "fillet")
        // BRepTools_History tracks vertices, edges and faces, not whole solids.
        let before = try s.require(
            box.faces().first.flatMap(Shape.fromFace), "face before")
        let after = try s.require(
            filleted.faces().first.flatMap(Shape.fromFace), "face after")
        let edge = try s.require(box.edges().first.flatMap(Shape.fromEdge), "edge")
        let history = try s.require(Shape.History(), "history")
        history.addModified(initial: before, modified: after)
        history.addGenerated(initial: edge, generated: after)
        history.remove(edge)
        s.expect(history.hasModified && history.hasGenerated && history.hasRemoved,
            "all three kinds recorded")
        try s.add(box, Paint.translucent(Paint.grey, 0.4))
        try s.add(filleted, Paint.blue, at: SIMD3(3.5, 0, 0))

        // The box's own shell, resewn and closed into a new solid.
        let outer = try s.require(box.subShapes(ofType: .shell).first, "box shell")
        let sewn = try s.require(outer.shellSewing(tolerance: 1e-6), "sewn shell")
        let shell = try s.require(sewn.subShapes(ofType: .shell).first, "shell")
        let solid = try s.require(Shape.solidFromShell(shell), "solid")
        try s.add(solid, Paint.green, at: SIMD3(7, 0, 0))
        let rebuilt = try s.require(box.builtFromFaces(), "shape built from faces")
        try s.add(rebuilt, Paint.orange, at: SIMD3(10.5, 0, 0))
        s.note(
            "modified \(history.modifiedCount(of: before)), generated "
                + "\(history.generatedCount(of: edge)), removed \(history.isRemoved(edge)); solid of "
                + "volume \(s.num(solid.volume, "solid"))")
    }

    /// Mirror through a point and an axis, and scale about a point.
    private static func transforms(_ s: DemoScene) throws {
        let wedge = try s.require(
            Wire.polygon([SIMD2(0.5, 0.5), SIMD2(3, 0.5), SIMD2(0.5, 1.8)]).flatMap {
                Shape.extrude(profile: $0, direction: SIMD3(0, 0, 1), length: 0.8)
            }, "wedge")
        try s.add(wedge, Paint.grey)
        try s.add(wedge.mirroredAboutPoint(.zero), Paint.blue, "point mirror")
        try s.add(
            wedge.mirroredAboutAxis(origin: .zero, direction: SIMD3(0, 1, 0)), Paint.orange,
            "axis mirror")
        try s.add(wedge.scaledAboutPoint(SIMD3(0, 4, 0), factor: 0.5), Paint.green, "scale")
        s.marker(SIMD3<Double>(0, 4, 0), Paint.red)
        s.marker(SIMD3<Double>.zero, Paint.white)
        s.note("original (grey), mirrored in the origin, in the Y axis, scaled 0.5 about (0, 4, 0)")
    }

    /// Analytic and iterative 2D fillets between two edges of a wire.
    private static func planarFillets(_ s: DemoScene) throws {
        let corner = try s.require(
            Wire.polygon3D([SIMD3(0, 3, 0), SIMD3(0, 0, 0), SIMD3(4, 0, 0)], closed: false),
            "corner wire")
        let analytic = try s.require(
            Shape.anaFillet(wire: corner, edgeIndex: 0, radius: 1), "analytic fillet")
        for part in [analytic.edge1, analytic.edge2] { try s.add(part, Paint.blue, "trimmed") }
        try s.add(analytic.fillet, Paint.yellow, "analytic fillet arc")

        let shift = SIMD3<Double>(6, 0, 0)
        let iterative = try s.require(
            Shape.filletAlgo(wire: corner, edgeIndex: 0, radius: 1.5), "iterative fillet")
        for part in [iterative.edge1, iterative.edge2] {
            try s.add(part, Paint.green, at: shift, "trimmed")
        }
        try s.add(iterative.fillet, Paint.magenta, at: shift, "iterative fillet arc")
        s.note(
            "radius 1 by ChFi2d_AnaFilletAlgo, radius 1.5 by ChFi2d_FilletAlgo "
                + "(\(iterative.resultCount) solution)")
    }

    /// Ruled shell, draft, face offset, pipe with an error figure and compatible wires.
    private static func shells(_ s: DemoScene) throws {
        let low = try s.require(Wire.circle(radius: 1.5), "low circle")
        let high = try s.require(
            Wire.circle(origin: SIMD3(0, 0, 2.5), radius: 0.7), "high circle")
        let ruled = try s.require(Shape.ruledShell(from: [low, high]), "ruled shell")
        try s.add(ruled, Paint.blue)

        let square = try s.require(Wire.rectangle(width: 2.5, height: 2.5), "square")
        let draft = try s.require(
            Shape.draft(wire: square, direction: SIMD3(0, 0, 1), angle: .pi / 12, length: 2),
            "draft")
        try s.add(draft, Paint.orange, at: SIMD3(5, 0, 0))

        let box = try s.require(Shape.box(width: 3, height: 3, depth: 1), "box")
        let top = try s.require(box.faces().first { $0.isUpwardFacing() }, "top face")
        let offset = try s.require(Shape.offsetWire(face: top, offset: 0.5), "offset wire")
        try s.add(box, Paint.grey, at: SIMD3(10, 0, 0))
        try s.add(offset, Paint.yellow, at: SIMD3(10, 0, 0.01), "offset outline")

        let spine = try s.require(
            Wire.bspline([SIMD3(0, 4, 0), SIMD3(2, 4, 1), SIMD3(4, 5, 1), SIMD3(6, 5, 2)]),
            "spine")
        let tangent = try s.require(spine.tangent(at: 0), "spine tangent")
        let ring = try s.require(
            Wire.circle(origin: SIMD3(0, 4, 0), normal: tangent, radius: 0.5), "ring")
        let pipe = try s.require(Shape.pipeSweep(spine: spine, profile: ring), "pipe sweep")
        try s.add(pipe.shape, Paint.green)

        let wires = try s.require(Shape.compatibleWires([square, high]), "compatible wires")
        for wire in wires { try s.add(wire, Paint.cyan, at: SIMD3(10, 5, 0), "compatible wire") }
        s.note(
            "ruled shell, 15 deg draft, face offset 0.5, pipe with surface error "
                + "\(s.num(pipe.errorOnSurface, "pipe error", digits: 4)); square and circle made "
                + "compatible: \(wires.count) wires")
    }

    /// Ray casts, line intersections, mesh-based distance and a point cloud.
    private static func rays(_ s: DemoScene) throws {
        let torus = try s.require(Shape.torus(majorRadius: 3, minorRadius: 1), "torus")
        try s.add(torus, Paint.translucent(Paint.blue, 0.35))
        let origin = SIMD3<Double>(-6, 0, 0.3)
        let direction = SIMD3<Double>(1, 0, 0)
        let hits = try s.require(
            torus.rayIntersect(origin: origin, direction: direction), "ray hits")
        s.expect(hits.count == 4, "the ray to cross the torus four times")
        try s.line([origin, origin + direction * 12], Paint.yellow, "ray")
        for hit in hits { s.marker(hit.point, Paint.red, radius: 0.18) }
        let nearest = try s.require(
            torus.rayIntersectNearest(origin: origin, direction: direction), "nearest hit")
        s.marker(nearest.point, Paint.white, radius: 0.25)

        let crossing = SIMD3<Double>(0, -6, 0)
        let lineHits: [Shape.CSIntersection] = torus.intersectLine(
            origin: crossing, direction: SIMD3(0, 1, 0))
        s.expect(!lineHits.isEmpty, "line intersections")
        try s.line([crossing, crossing + SIMD3(0, 12, 0)], Paint.cyan, "line")
        for hit in lineHits { s.marker(hit.point, Paint.green, radius: 0.18) }

        let cloud = try s.require(torus.pointCloudByTriangulation(), "point cloud")
        try s.points(cloud.points.map { $0 + SIMD3(9, 0, 0) }, Paint.grey, "point cloud")

        let ball = try s.require(Shape.sphere(center: SIMD3(-9, 0, 0), radius: 1), "ball")
        try s.add(ball, Paint.orange)
        _ = torus.mesh(linearDeflection: 0.05)
        _ = ball.mesh(linearDeflection: 0.05)
        let gap = try s.require(ball.polyhedralDistance(to: torus), "polyhedral distance")
        try s.line([gap.point1, gap.point2], Paint.white, "shortest gap")
        s.note(
            "\(hits.count) ray hits, \(lineHits.count) line hits, \(cloud.points.count) cloud "
                + "points, mesh distance \(s.num(gap.distance, "mesh distance"))")
    }

    /// Surface normals and curvature, the nearest plane, a trihedron and wire vertex checks.
    private static func localProperties(_ s: DemoScene) throws {
        let ball = try s.require(Shape.sphere(radius: 2), "sphere")
        try s.add(ball, Paint.translucent(Paint.blue, 0.5))
        let skin = try s.require(ball.faces().first.flatMap(Shape.fromFace), "sphere face")
        var curvature = 0.0
        for u in stride(from: 0.0, to: Double.pi * 2, by: .pi / 3) {
            for v in [-0.6, 0.0, 0.6] {
                let local = skin.surfaceLocalProps(u: u, v: v)
                let normal = try s.require(local.normal, "normal")
                try s.arrow(local.point, local.point + normal * 0.8, Paint.yellow)
                curvature = local.meanCurvature
            }
        }
        let offset = try s.require(ball.simpleOffsetShape(distance: 0.4), "simple offset")
        try s.add(offset, Paint.translucent(Paint.green, 0.2))

        let cloud: [SIMD3<Double>] = [
            SIMD3(4, -2, 0), SIMD3(8, -2, 0.4), SIMD3(8, 2, 0.9), SIMD3(4, 2, 0.3),
            SIMD3(6, 0, 0.6),
        ]
        let plane = try s.require(Shape.nearestPlane(to: cloud), "nearest plane")
        try s.points(cloud, Paint.red, radius: 0.12, "cloud")
        try s.arrow(plane.origin, plane.origin + plane.normal * 1.5, Paint.white)

        let arc = try s.require(
            Wire.arc(center: SIMD3(0, 6, 0), radius: 3, startAngle: 0, endAngle: .pi), "arc")
        let edge = try s.require(Shape.fromWire(arc)?.subShapes(ofType: .edge).first, "arc edge")
        try s.add(arc, Paint.cyan, "arc")
        let domain = edge.edgeAdaptorDomain
        let parameter = (domain.lowerBound + domain.upperBound) / 2
        let frame = try s.require(edge.correctedFrenet(at: parameter), "trihedron")
        let at = edge.edgeAdaptorValue(at: parameter)
        try s.arrow(at, at + frame.tangent, Paint.red)
        try s.arrow(at, at + frame.normal, Paint.green)
        try s.arrow(at, at + frame.binormal, Paint.blue)

        let square = try s.require(
            Wire.rectangle(width: 2, height: 2).flatMap(Shape.fromWire), "square")
        let analysis = square.wireVertexAnalysis()
        let status = square.wireVertexStatus(index: 0)
        try s.add(square, Paint.magenta, at: SIMD3(8, 6, 0), "square")
        s.expect(analysis.isDone, "the vertex analysis to finish")
        s.note(
            "sphere mean curvature \(s.num(curvature, "curvature")), plane deviation "
                + "\(s.num(plane.maxDeviation, "deviation", digits: 3)), square vertex status "
                + "\(status) over \(analysis.edgeCount) edges")
    }

    /// The silhouette of a sphere computed analytically and by the contour algorithm.
    private static func contours(_ s: DemoScene) throws {
        let direction = SIMD3<Double>(1, 1, 0.5)
        let analytic = try s.require(
            Shape.contourSphereDir(center: .zero, radius: 2, direction: direction),
            "sphere contour")
        s.expect(analytic.type == .circle, "a circular silhouette")
        let ball = try s.require(Shape.sphere(radius: 2), "sphere")
        try s.add(ball, Paint.translucent(Paint.blue, 0.4))
        let axis = direction / (direction * direction).sum().squareRoot()
        let ring = try s.require(
            Wire.circle(
                origin: SIMD3(analytic.data[0], analytic.data[1], analytic.data[2]),
                normal: axis, radius: analytic.data[3]),
            "contour circle")
        try s.add(ring, Paint.yellow, "analytic contour")

        let torus = try s.require(
            Shape.torus(majorRadius: 2, minorRadius: 0.7)?.translated(by: SIMD3(7, 0, 0)),
            "torus")
        try s.add(torus, Paint.translucent(Paint.green, 0.4))
        var drawn = 0
        let skinned = try s.require(torus.faces().first.flatMap(Shape.fromFace), "torus face")
        let parallel = try s.require(
            skinned.contapContourDirection(SIMD3(0.3, 0.3, 1)), "contour along a direction")
        for line in 0..<parallel.lineCount {
            let points = parallel.points(line: line)
            if points.count > 1 {
                try s.line(points, Paint.red, "torus contour")
                drawn += 1
            }
        }
        let perspective = try s.require(
            skinned.contapContourEye(SIMD3(7, -8, 6)), "contour from an eye point")
        for line in 0..<perspective.lineCount {
            let points = perspective.points(line: line)
            if points.count > 1 {
                try s.line(points, Paint.white, "torus contour from eye")
                drawn += 1
            }
        }
        s.expect(drawn > 0, "at least one contour line with points")
        s.note("sphere silhouette circle of radius \(s.num(analytic.data[3], "radius")); "
            + "\(drawn) contour lines on the torus")
    }

    /// A Coons patch from four boundaries, and the curve where two faces meet.
    private static func coons(_ s: DemoScene) throws {
        func boundary(_ a: SIMD3<Double>, _ b: SIMD3<Double>, lift: Double) -> [SIMD3<Double>] {
            (0...3).map { i in
                let t = Double(i) / 3
                return a + (b - a) * t + SIMD3(0, 0, (i == 1 || i == 2) ? lift : 0)
            }
        }
        let a = SIMD3<Double>(0, 0, 0), b = SIMD3<Double>(4, 0, 0)
        let c = SIMD3<Double>(4, 4, 0), d = SIMD3<Double>(0, 4, 0)
        let patch = try s.require(
            Shape.coonsFilling(
                boundary1: boundary(a, b, lift: 1.2), boundary2: boundary(b, c, lift: -1),
                boundary3: boundary(c, d, lift: 1.2), boundary4: boundary(d, a, lift: -1)),
            "Coons poles")
        let grid = stride(from: 0, to: patch.poles.count, by: patch.nbV).map {
            Array(patch.poles[$0..<$0 + patch.nbV])
        }
        try s.add(Shape.surface(poles: grid), Paint.blue, "Coons surface")
        try s.points(patch.poles, Paint.white, radius: 0.1, "Coons poles")

        let box = try s.require(Shape.box(width: 3, height: 3, depth: 3), "box")
        let cylinder = try s.require(
            Shape.cylinder(at: SIMD3(0, 0, -2), direction: SIMD3(1, 0, 1), radius: 1, height: 6),
            "cylinder")
        let top = try s.require(
            box.faces().first { $0.isUpwardFacing() }.flatMap(Shape.fromFace), "top face")
        let side = try s.require(
            cylinder.faces().first { !$0.isPlanar }.flatMap(Shape.fromFace), "cylinder face")
        let shift = SIMD3<Double>(8, 2, 0)
        try s.add(top, Paint.translucent(Paint.green, 0.45), at: shift)
        try s.add(side, Paint.translucent(Paint.orange, 0.45), at: shift)
        let meet = try s.require(
            Shape.surfaceSurfaceIntersection(face1: top, face2: side), "intersection")
        s.expect(meet.curveCount > 0, "an intersection curve")
        // SurfaceIntersectionResult numbers its curves from 1.
        for i in 1...max(meet.curveCount, 1) {
            try s.add(meet.curve(i), Paint.yellow, at: shift, "intersection curve")
        }
        s.note(
            "\(patch.nbU) x \(patch.nbV) Coons poles; \(meet.curveCount) curve where a cylinder "
                + "meets a box face")
    }
}
