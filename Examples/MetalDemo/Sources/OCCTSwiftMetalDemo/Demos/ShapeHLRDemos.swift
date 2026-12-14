// ShapeHLRDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Shape-HLR-Geom.md: hidden line removal, reflect lines, intervals, ray
// intersection, mesh properties, curve sampling and the Geom_ point and vector types.

import Foundation
import OCCTSwift

@MainActor
enum ShapeHLRDemos {
    static let all: [Demo] = [
        Demo(.shapeHLR, "hiddenLines", "Hidden Line Removal", view: .top, hiddenLines),
        Demo(.shapeHLR, "reflectLines", "Reflect Lines", reflectLines),
        Demo(.shapeHLR, "intervals", "Intervals and Transitions", view: .top, intervals),
        Demo(.shapeHLR, "rayHits", "Ray Intersection", rayHits),
        Demo(.shapeHLR, "meshProperties", "Properties from Meshes", meshProperties),
        Demo(.shapeHLR, "sampling", "Curve Sampling", sampling),
        Demo(.shapeHLR, "blend", "Rolling-Ball Blend and Approximation", blend),
        Demo(.shapeHLR, "geometryTypes", "Points, Vectors and Axes", geometryTypes),
    ]

    private static func bracket(_ s: DemoScene) throws -> Shape {
        let base = try s.require(Shape.box(width: 6, height: 4, depth: 1), "base")
        let upright = try s.require(
            Shape.box(width: 1, height: 4, depth: 3)?.translated(by: SIMD3(-2.5, 0, 2)),
            "upright")
        let joined = try s.require(base.union(upright), "joined")
        let hole = try s.require(
            Shape.cylinder(radius: 1, height: 3)?.translated(by: SIMD3(1, 0, -1.5)), "hole")
        return try s.require(joined.subtracting(hole), "bracket")
    }

    /// Exact and polygonal hidden line removal of a bracket, projected onto a plane.
    private static func hiddenLines(_ s: DemoScene) throws {
        let part = try bracket(s)
        let direction = SIMD3<Double>(1, -1, 1)
        let visible: [Shape.HLREdgeCategory] = [.visibleSharp, .visibleOutline]
        let hidden: [Shape.HLREdgeCategory] = [.hiddenSharp, .hiddenOutline]
        var counts = (visible: 0, hidden: 0)
        for category in visible {
            guard let edges = part.hlrEdges(direction: direction, category: category) else {
                continue
            }
            counts.visible += edges.edges().count
            try s.add(edges, Paint.white, "visible edges")
        }
        for category in hidden {
            guard let edges = part.hlrEdges(direction: direction, category: category) else {
                continue
            }
            counts.hidden += edges.edges().count
            try s.add(edges, Paint.blue, "hidden edges")
        }
        let poly = try s.require(
            part.hlrPolyEdges(direction: direction, category: .visibleSharp), "polygonal HLR")
        try s.add(poly, Paint.green, at: SIMD3(10, 0, 0), "polygonal edges")
        let outline = try s.require(
            part.hlrCompoundOfEdges(
                direction: direction, edgeType: .sharp, visible: true, in3d: false),
            "compound of sharp edges")
        try s.add(outline, Paint.orange, at: SIMD3(0, -9, 0), "sharp edges")
        s.expect(counts.visible > 0 && counts.hidden > 0, "visible and hidden edges")
        s.note("\(counts.visible) visible and \(counts.hidden) hidden edges")
    }

    /// The silhouette-like lines where the view direction is tangent to the surface.
    private static func reflectLines(_ s: DemoScene) throws {
        let torus = try s.require(Shape.torus(majorRadius: 3, minorRadius: 1), "torus")
        try s.add(torus, Paint.translucent(Paint.steel, 0.35), "torus")
        let normal = SIMD3<Double>(1, 1, 1)
        let lines = try s.require(
            torus.reflectLines(normal: normal, viewPoint: SIMD3(10, 10, 10), up: SIMD3(0, 0, 1)),
            "reflect lines")
        try s.add(lines, Paint.yellow, "reflect lines")
        let filtered = try s.require(
            torus.reflectLinesFiltered(
                normal: normal, viewPoint: SIMD3(10, 10, 10), up: SIMD3(0, 0, 1),
                edgeType: .outLine, visible: true, in3d: true),
            "filtered reflect lines")
        try s.add(filtered, Paint.red, at: SIMD3(9, 0, 0), "visible outline")
        s.note(
            "\(lines.edges().count) reflect lines, \(filtered.edges().count) visible outlines")
    }

    /// Interval arithmetic drawn as bars, and the transition of an edge across faces.
    private static func intervals(_ s: DemoScene) throws {
        func bar(_ start: Double, _ end: Double, row: Double, _ color: SIMD4<Float>) throws {
            try s.line([SIMD3(start, row, 0), SIMD3(end, row, 0)], color, "interval bar")
            for x in [start, end] {
                try s.line([SIMD3(x, row - 0.2, 0), SIMD3(x, row + 0.2, 0)], color, "bar end")
            }
        }
        let first = Interval(start: 1, end: 6)
        let second = Interval(start: 4, end: 9, tolStart: 0.001, tolEnd: 0.001)
        try bar(first.bounds.start, first.bounds.end, row: 0, Paint.blue)
        try bar(second.bounds.start, second.bounds.end, row: 1, Paint.green)
        let position = first.position(relativeTo: second)
        first.setStart(0.5)
        first.fuseAtEnd(7)
        first.cutAtStart(1.5)
        first.cutAtEnd(6.5)
        second.setEnd(10)
        second.fuseAtStart(3.5)
        try bar(first.bounds.start, first.bounds.end, row: 2, Paint.cyan)
        s.expect(
            !first.isBefore(second) && !first.isAfter(second) && !first.isInside(second)
                && !first.isEnclosing(second) && !first.isSimilar(to: second)
                && !first.isProbablyEmpty,
            "two overlapping intervals")

        let set = IntervalSet(start: 0, end: 4)
        func draw(row: Double, _ color: SIMD4<Float>) throws {
            for i in 0..<set.count {
                let b = set.bounds(at: i)
                try bar(b.start, b.end, row: row, color)
            }
        }
        set.unite(start: 6, end: 10)
        try draw(row: 4, Paint.yellow)
        set.subtract(start: 2, end: 8)
        try draw(row: 5, Paint.orange)
        set.xUnite(start: 1, end: 3)
        try draw(row: 6, Paint.purple)
        set.intersect(start: 0, end: 2.5)
        try draw(row: 7, Paint.red)
        let empty = IntervalSet()

        let face = Shape.FaceInterference(
            tangent: SIMD3(1, 0, 0), normal: SIMD3(0, 0, 1), curvature: 0, orientation: 0,
            transition: 0, boundaryTransition: 0, tolerance: 1e-6)
        let result = Shape.edgeFaceTransition(
            edgeTangent: SIMD3(0, 1, 0), edgeNormal: SIMD3(1, 0, 0), edgeCurvature: 0,
            faces: [face])
        s.note(
            "interval position \(position), set of \(set.count) after intersection, empty set "
                + "\(empty.count), edge-face transition \(result.transition)/"
                + "\(result.boundaryTransition)")
    }

    /// Every hit of rays and a curve through a ball, a block and a torus.
    private static func rayHits(_ s: DemoScene) throws {
        let ball = try s.require(Shape.sphere(radius: 2), "ball")
        let ring = try s.require(Shape.torus(majorRadius: 4, minorRadius: 0.8), "ring")
        let target = try s.require(Shape.compound([ball, ring]), "targets")
        try s.add(target, Paint.translucent(Paint.steel, 0.4), "targets")
        let ray = try s.require(
            ShapeRayIntersection(
                shape: target, originX: -7, originY: 0, originZ: 0, dirX: 1, dirY: 0, dirZ: 0),
            "ray")
        var hits = 0
        var faces = 0
        while ray.hasMore {
            let hit = ray.currentHit
            s.marker(SIMD3(hit.x, hit.y, hit.z), Paint.yellow, radius: 0.18)
            if ray.currentFace != nil { faces += 1 }
            hits += 1
            ray.next()
        }
        try s.line([SIMD3(-7, 0, 0), SIMD3(7, 0, 0)], Paint.white, "ray")
        let arc = try s.require(
            Curve3D.arcOfCircle(
                start: SIMD3(-5, 0, -1), interior: SIMD3(0, 0, 1.5), end: SIMD3(5, 0, -1)), "arc")
        let along = try s.require(
            ShapeRayIntersection(shape: target, curve: arc), "curve intersection")
        let curveHits = along.allHits()
        for hit in curveHits { s.marker(SIMD3(hit.x, hit.y, hit.z), Paint.red, radius: 0.18) }
        try s.add(arc, Paint.green, "curve")
        s.expect(hits == 6 && faces == hits && curveHits.count > 0, "6 ray hits, each on a face")
        s.note("\(hits) ray hits, \(curveHits.count) curve hits")
    }

    /// Area, volume and edge properties computed from triangulations.
    private static func meshProperties(_ s: DemoScene) throws {
        let ball = try s.require(Shape.sphere(radius: 2), "ball")
        _ = ball.mesh(linearDeflection: 0.05)
        try s.add(ball, Paint.translucent(Paint.steel, 0.5), deflection: 0.05, "ball")
        let face = try s.require(ball.faces().first, "face")
        let volume = face.meshProps(type: .volume)
        let surface = face.meshProps(type: .surface)
        let tolerance = face.maxMeshTolerance
        let edges = ball.edges()
        let edge = try s.require(edges.first, "edge")
        let uv = face.uvPoints(edge: edge)
        let size = ball.meshMaxDimension

        let block = try s.require(
            Shape.box(width: 2, height: 3, depth: 4)?.translated(by: SIMD3(5, 0, 0)), "block")
        _ = block.mesh(linearDeflection: 0.1)
        try s.add(block, Paint.green, "block")
        let side = try s.require(block.faces().first, "block face")
        let inertia = side.surfaceInertia
        let tighter = side.surfaceInertia(epsilon: 1e-8)
        let slab = side.volumeInertia
        let cone = side.volumeInertia(planeNormal: SIMD3(1, 0, 0), planeDistance: 0)
        for centre in [inertia.centerOfMass, slab.centerOfMass].compactMap({ $0 }) {
            s.marker(centre, Paint.yellow, radius: 0.15)
        }
        let line = try s.require(block.edges().first, "block edge")
        let curve = line.curveInertia
        let polygon = line.meshPolygonPoints()
        let cinert = meshCinertCompute(points: polygon)
        s.expect(curve.length > 0 && cinert.mass > 0, "edge properties")
        s.note(
            "sphere face: surface \(s.num(surface.mass, "area")), volume "
                + "\(s.num(volume.mass, "volume")), tolerance "
                + "\(s.num(tolerance, "tolerance", digits: 5)), size "
                + "\(s.num(size, "size")), uv \(uv == nil ? "none" : "found"); box face area "
                + "\(s.num(inertia.area, "area")), \(s.num(tighter.area, "tighter")), prism "
                + "\(s.num(slab.volume, "slab")), \(s.num(cone.volume, "cone")); edge "
                + "\(s.num(curve.length, "length")) from \(polygon.count) points")
    }

    /// Quasi-uniform and tangential-deflection sampling of a curve.
    private static func sampling(_ s: DemoScene) throws {
        let curve = try s.require(
            Curve3D.interpolate(points: [
                SIMD3(0, 0, 0), SIMD3(2, 3, 0), SIMD3(4, -2, 1), SIMD3(6, 0, 0),
                SIMD3(6.5, 3, 0),
            ]), "curve")
        let edge = try s.require(Shape.edgeFromCurve(curve)?.edges().first, "edge")
        try s.add(curve, Paint.grey, "curve")
        let uniform = edge.quasiUniformParameters(count: 20)
        for t in uniform { s.marker(curve.point(at: t), Paint.blue, radius: 0.08) }
        let adaptive = edge.tangentialDeflectionPoints(
            angularDeflection: 0.15, curvatureDeflection: 0.05)
        let lifted = adaptive.map { SIMD3($0.x, $0.y - 4, $0.z) }
        try s.line(lifted, Paint.green, "adaptive polyline")
        for p in lifted { s.marker(p, Paint.orange, radius: 0.08) }

        let plane = try s.require(
            Surface.plane(origin: .zero, normal: SIMD3(0, 0, 1)), "plane")
        let chord = try s.require(
            Curve3D.segment(from: SIMD3(0, 5, 0), to: SIMD3(6, 6, 0)), "chord")
        try s.add(chord, Paint.white, "chord")
        let onPlane: Curve2D = try s.require(
            chord.projectOnSurface(plane), "projected 2D curve")
        // A pcurve can be an unbounded line, so it is trimmed to the chord's range to draw it.
        let span = chord.domain
        try s.add(
            onPlane.trimmed(from: span.lowerBound, to: span.upperBound), Paint.cyan,
            offset: SIMD2(0, 2), "projected curve")
        let square = try s.require(
            Wire.rectangle(width: 4, height: 4).flatMap { Shape.face(from: $0) }, "square")
        let face = try s.require(square.faces().first, "face")
        let check = try s.require(square.edges().first, "face edge").validate(on: face)
        s.expect(uniform.count == 20 && check.isDone, "20 samples and a finished validation")
        s.note(
            "\(uniform.count) quasi-uniform and \(adaptive.count) adaptive points; edge on its "
                + "face within \(s.num(check.maxDistance, "distance", digits: 6))")
    }

    /// BiTgte_Blend on two box edges, and approximation reports for a curve and a surface.
    private static func blend(_ s: DemoScene) throws {
        let block = try s.require(Shape.box(width: 4, height: 4, depth: 3), "block")
        let blended = try s.require(
            block.biTgteBlend(edgeIndices: [0, 2], radius: 0.6), "blend")
        try s.add(blended, Paint.steel, "blend")

        let circle = try s.require(
            Curve3D.circle(center: SIMD3(8, 0, 0), normal: SIMD3(0, 0, 1), radius: 2), "circle")
        let curve = circle.approxWithDetails(tolerance: 1e-4)
        try s.add(try s.require(curve.curve, "approximated curve"), Paint.yellow, "curve")
        let ball = try s.require(
            Surface.sphere(center: SIMD3(14, 0, 0), radius: 2), "sphere")
        let surface = ball.approxWithDetails(tolerance: 1e-4)
        try s.add(
            try s.require(surface.surface, "approximated surface"), Paint.green, "surface")
        s.expect(curve.isDone && surface.hasResult, "both approximations")
        s.note(
            "curve error \(s.num(curve.maxError, "curve error", digits: 6)), surface error "
                + s.num(surface.maxError, "surface error", digits: 6))
    }

    /// Geom_ points, directions, vectors and axes, and shapes built from point sets.
    private static func geometryTypes(_ s: DemoScene) throws {
        let p = GeomPoint3D(x: 1, y: 1, z: 0)
        let q = GeomPoint3D(simd: SIMD3(4, 2, 0))
        let distance = p.distance(to: q)
        s.expect(abs(p.squareDistance(to: q) - distance * distance) < 1e-9, "squared distance")
        p.translate(dx: 0, dy: 0, dz: 1)
        q.setCoordinates(x: 4, y: 2, z: 1)
        s.marker(p.coordinates, Paint.yellow, radius: 0.15)
        s.marker(SIMD3(q.x, q.y, q.z), Paint.yellow, radius: 0.15)

        let x = try s.require(GeomDirection(x: 1, y: 0, z: 0), "x")
        let y = try s.require(GeomDirection(simd: SIMD3(0, 1, 0)), "y")
        y.setCoordinates(x: 0, y: 1, z: 0)
        let z = try s.require(x.crossed(with: y), "z")
        for (direction, color) in [(x, Paint.red), (y, Paint.green), (z, Paint.blue)] {
            try s.arrow(.zero, direction.coordinates * 2, color)
        }

        let a = GeomVector3D(x: 3, y: 0, z: 0)
        let b = GeomVector3D(from: .zero, to: SIMD3(0, 2, 2))
        let sum = a.added(b)
        let scaled = sum.multiplied(by: 0.5)
        let unit = try s.require(sum.normalized(), "unit vector")
        let cross = a.crossed(GeomVector3D(simd: SIMD3(0, 2, 0)))
        let origin = SIMD3<Double>(6, 0, 0)
        try s.arrow(origin, origin + a.coordinates, Paint.red)
        try s.arrow(origin, origin + b.coordinates, Paint.green)
        try s.arrow(origin, origin + sum.coordinates, Paint.white)
        try s.arrow(origin, origin + scaled.coordinates + SIMD3(0, -1, 0), Paint.grey)

        let axis = Axis1Placement(origin: SIMD3(12, 0, 0), direction: SIMD3(0, 0, 1))
        axis.setLocation(SIMD3(11, 1, 0))
        axis.setDirection(SIMD3(0, 1, 1))
        try s.arrow(axis.location, axis.location + axis.direction * 3, Paint.purple)
        axis.reverse()
        let back = axis.reversed()
        try s.arrow(axis.location, axis.location + axis.direction * 1.5, Paint.magenta)

        let cloud = try s.require(
            Shape.triangulationFromPoints([(0, -5, 0), (3, -5, 0), (3, -3, 0), (0, -3, 0)]),
            "triangulation of points")
        try s.add(cloud, Paint.cyan, "triangulated points")
        let wire = try s.require(
            Wire.polygon3D(
                [SIMD3(6, -5, 0), SIMD3(9, -5, 0), SIMD3(8, -3, 0), SIMD3(6, -3, 0)],
                closed: true),
            "outline")
        let filled = try s.require(Shape.triangulationFromWire(wire), "triangulation of a wire")
        try s.add(filled, Paint.orange, "triangulated wire")
        let preview = try s.require(
            Shape.previewBox(width: 2, height: 2, depth: 2)?.translated(by: SIMD3(12, -4, 0)),
            "preview box")
        try s.add(preview, Paint.brass, "preview box")
        let clamped = try s.require(
            Surface.bspline(
                poles: [[SIMD3(0, 6, 0), SIMD3(0, 8, 1)], [SIMD3(4, 6, 1), SIMD3(4, 8, 0)]],
                knotsU: [0, 1], multiplicitiesU: [2, 2], knotsV: [0, 1],
                multiplicitiesV: [2, 2], degreeU: 1, degreeV: 1),
            "patch")
        try s.add(clamped, Paint.purple, "patch")
        let periodic = clamped.convertToPeriodic()
        s.note(
            "points \(s.num(distance, "distance")) apart, |sum| \(s.num(sum.magnitude, "sum")), "
                + "dot \(s.num(a.dot(b), "dot")), cross \(s.num(cross.magnitude, "cross")), "
                + "unit \(s.num(unit.magnitude, "unit")), axis reversed to "
                + "\(s.num(back.direction.z, "z")), periodic "
                + (periodic == nil ? "refused" : "made"))
    }
}
