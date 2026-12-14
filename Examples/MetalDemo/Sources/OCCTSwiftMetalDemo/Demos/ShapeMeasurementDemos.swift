// ShapeMeasurementDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Shape-Measurement.md: sub-shape counts, blends and features, free
// boundaries, inertia, distances and extrema, validity checks, conversion and surgery.

import Foundation
import OCCTSwift

@MainActor
enum ShapeMeasurementDemos {
    static let all: [Demo] = [
        Demo(.shapeMeasurement, "contents", "Shells and Wires", contents),
        Demo(.shapeMeasurement, "blends", "Fuse, Cut and Fillet Blends", blends),
        Demo(.shapeMeasurement, "freeBounds", "Free Boundaries", freeBounds),
        Demo(.shapeMeasurement, "features", "Local Features", features),
        Demo(.shapeMeasurement, "inertia", "Inertia and Principal Axes", inertia),
        Demo(.shapeMeasurement, "extrema", "Distances and Extrema", extrema),
        Demo(.shapeMeasurement, "validity", "Validity and Concavity", validity),
        Demo(.shapeMeasurement, "conversion", "Conversion and Division", conversion),
        Demo(.shapeMeasurement, "surgery", "Shape Surgery", surgery),
    ]

    /// Solids, shells and wires of a hollow block.
    private static func contents(_ s: DemoScene) throws {
        let block = try s.require(Shape.box(width: 4, height: 4, depth: 4), "block")
        let void = try s.require(Shape.sphere(radius: 1.2), "void")
        let hollow = try s.require(block.subtracting(void), "hollow block")
        try s.add(hollow, Paint.translucent(Paint.blue, 0.35), "hollow block")
        let outer = try s.require(hollow.outerShell, "outer shell")
        try s.add(outer, Paint.steel, at: SIMD3(6, 0, 0), "outer shell")
        for (i, shell) in hollow.innerShells.enumerated() {
            try s.add(shell, Paint.series(i + 1), at: SIMD3(11, 0, 0), "inner shell")
        }
        let wire = try s.require(hollow.wires.first, "wire")
        try s.add(wire, Paint.yellow, at: SIMD3(15, 0, 0), "first wire")
        s.expect(hollow.shellCount == 2, "an outer shell and a void")
        s.note(
            "\(hollow.solidCount) solid, \(hollow.shellCount) shells "
                + "(\(hollow.outerShells.count) outer, \(hollow.innerShells.count) inner, "
                + "\(hollow.shells.count) listed), \(hollow.wireCount) wires, "
                + "\(hollow.solids.count) solids")
    }

    /// Booleans that round their seam, and a fillet whose radius evolves along an edge.
    private static func blends(_ s: DemoScene) throws {
        let block = try s.require(Shape.box(width: 4, height: 4, depth: 2), "block")
        let boss = try s.require(
            Shape.cylinder(radius: 1.2, height: 2)?.translated(by: SIMD3(0, 0, 1)), "boss")
        let fused = try s.require(block.fusedAndBlended(with: boss, radius: 0.3), "fuse")
        let cut = try s.require(block.cutAndBlended(with: boss, radius: 0.2), "cut")
        try s.add(fused, Paint.steel, "fused and blended")
        try s.add(cut, Paint.brass, at: SIMD3(6, 0, 0), "cut and blended")

        let edge = try s.require(block.edges().first, "edge")
        let evolving = [
            EvolvingFilletEdge(
                edge: edge, radiusPoints: [(parameter: 0, radius: 0.2), (parameter: 1, radius: 0.9)])
        ]
        let filleted = try s.require(block.filletEvolving(evolving), "evolving fillet")
        let report = try s.require(block.filletEvolvingWithReport(evolving), "fillet report")
        try s.add(filleted, Paint.green, at: SIMD3(12, 0, 0), "evolving fillet")
        let offset = try s.require(
            block.offsetPerFace(defaultOffset: 0.1, faceOffsets: [0: 0.8]), "per-face offset")
        try s.add(offset, Paint.purple, at: SIMD3(18, 0, 0), "per-face offset")
        s.note(
            "volumes: fused \(s.num(fused.volume, "fused")), cut \(s.num(cut.volume, "cut")), "
                + "filleted \(s.num(report.shape.volume, "filleted")), offset "
                + s.num(offset.volume, "offset"))
    }

    /// Free boundaries of an open box: its missing lid.
    private static func freeBounds(_ s: DemoScene) throws {
        let block = try s.require(Shape.box(width: 4, height: 4, depth: 3), "block")
        let top = try s.require(block.faces().last, "face")
        let open = try s.require(
            block.removingSubShapes([try s.require(Shape.fromFace(top), "face shape")]),
            "open box")
        try s.add(open, Paint.translucent(Paint.blue, 0.4), "open box")
        let bounds = try s.require(open.freeBounds(), "free bounds")
        try s.add(bounds.wires, Paint.yellow, "boundary wires")
        let analysis = open.freeBoundsAnalysis(tolerance: 1e-6)
        let info = try s.require(
            open.closedFreeBoundInfo(tolerance: 1e-6, index: 0), "boundary info")
        let loop = try s.require(
            open.closedFreeBoundWire(tolerance: 1e-6, index: 0), "boundary loop")
        try s.add(loop, Paint.red, at: SIMD3(6, 0, 0), "boundary loop")
        let repaired = try s.require(open.fixedFreeBounds(), "fixed free bounds")
        s.expect(bounds.closedCount == 1, "one closed boundary")
        s.note(
            "\(analysis.closedCount) closed and \(analysis.openCount) open boundaries; loop "
                + "area \(s.num(info.area, "area")), perimeter "
                + "\(s.num(info.perimeter, "perimeter")); repair closed "
                + "\(repaired.closedWireCount)")
    }

    /// LocOpe and BRepFeat local operations.
    private static func features(_ s: DemoScene) throws {
        let block = try s.require(Shape.box(width: 4, height: 4, depth: 2), "block")
        let face = try s.require(
            Wire.circle(origin: SIMD3(0, 0, 1), radius: 0.8).flatMap { Shape.face(from: $0) },
            "profile face")
        try s.add(block, Paint.translucent(Paint.blue, 0.4), "base block")

        let prism = try s.require(face.localPrism(direction: SIMD3(0, 0, 1.5)), "local prism")
        try s.add(prism, Paint.steel, "local prism")
        let skew = try s.require(
            face.localPrism(direction: SIMD3(0, 0, 1.5), translation: SIMD3(1, 0, 0)),
            "skewed prism")
        try s.add(skew, Paint.orange, at: SIMD3(6, 0, 0), "skewed prism")

        let ring = try s.require(
            face.localRevolution(
                axisOrigin: SIMD3(2, 0, 1), axisDirection: SIMD3(0, 1, 0), angle: .pi / 2),
            "local revolution")
        try s.add(ring, Paint.green, at: SIMD3(10, 0, 0), "local revolution")
        let turned = try s.require(
            face.localRevolution(
                axisOrigin: SIMD3(2, 0, 1), axisDirection: SIMD3(0, 1, 0), angle: .pi / 2,
                angularOffset: .pi / 8),
            "offset revolution")
        try s.add(turned, Paint.purple, at: SIMD3(14, 0, 0), "offset revolution")

        let spine = try s.require(
            Wire.path([SIMD3(0, 0, 1), SIMD3(0, 0, 2.5), SIMD3(0.8, 0, 3.5)]), "spine")
        let pipe = try s.require(face.localPipe(along: spine), "local pipe")
        try s.add(pipe, Paint.cyan, at: SIMD3(0, 7, 0), "local pipe")
        let linear = try s.require(
            face.localLinearForm(
                direction: SIMD3(0, 0, 1), from: SIMD3(0, 0, 1), to: SIMD3(0, 0, 3)),
            "linear form")
        try s.add(linear, Paint.yellow, at: SIMD3(5, 7, 0), "linear form")

        let raw = try s.require(face.faces().first, "profile")
        let draft = try s.require(raw.draftPrism(height: 1.5, angle: 0.2), "draft prism")
        try s.add(draft, Paint.red, at: SIMD3(10, 7, 0), "draft prism")
        let draft2 = try s.require(
            raw.draftPrism(height1: 2, height2: 1, angle: 0.2), "two-height draft prism")
        try s.add(draft2, Paint.magenta, at: SIMD3(14, 7, 0), "two-height draft prism")
        let semi = try s.require(
            face.extrudedSemiInfinite(direction: SIMD3(0, 0, 1)), "semi-infinite prism")
        s.expect(semi.isValid, "a valid semi-infinite prism")

        let boss = try s.require(
            block.prismUntilFace(
                profile: face, sketchFaceIndex: 5, direction: SIMD3(0, 0, -1), fuse: false),
            "prism until face")
        try s.add(boss, Paint.brass, at: SIMD3(20, 0, 0), "cut through")
        let piped = try s.require(
            block.pipeFeature(profile: face, sketchFaceIndex: 5, spine: spine), "pipe feature")
        try s.add(piped, Paint.grey, at: SIMD3(20, 7, 0), "pipe feature")
        s.note(
            "prism \(s.num(prism.volume, "prism")), pipe feature "
                + "\(s.num(piped.volume, "pipe")), block after cut \(s.num(boss.volume, "cut"))")
    }

    /// Mass properties of a solid, with its principal axes drawn at the centroid.
    private static func inertia(_ s: DemoScene) throws {
        let base = try s.require(Shape.box(width: 6, height: 2, depth: 1), "base")
        let post = try s.require(Shape.cylinder(radius: 1, height: 3), "post")
        let part = try s.require(base.union(post), "part")
        try s.add(part, Paint.translucent(Paint.steel, 0.5), "part")
        let mass = try s.require(part.inertiaProperties(), "inertia")
        let surface = try s.require(part.surfaceInertiaProperties(), "surface inertia")
        let volume = try s.require(part.volumeInertia, "volume inertia")
        let shell = try s.require(part.surfaceInertia, "surface inertia property")
        let (a, b, c) = mass.principalAxes
        let origin = mass.centerOfMass
        s.marker(origin, Paint.yellow, radius: 0.2)
        try s.arrow(origin, origin + a * 4, Paint.red)
        try s.arrow(origin, origin + b * 3, Paint.green)
        try s.arrow(origin, origin + c * 3, Paint.blue)
        let moments = mass.principalMoments
        let principal = "\(s.num(moments.x, "I1")), \(s.num(moments.y, "I2")), "
            + s.num(moments.z, "I3")
        let size = "volume \(s.num(volume.volume, "volume")), area \(s.num(shell.area, "area"))"
        let other = "gyration \(s.num(volume.gyrationRadii.x, "k")), surface mass "
            + s.num(surface.mass, "surface mass")
        s.note("\(size), moments \(principal), \(other)")
    }

    /// Every closest pair between two solids, and the extrema of single sub-shapes.
    private static func extrema(_ s: DemoScene) throws {
        let block = try s.require(Shape.box(width: 2, height: 2, depth: 2), "block")
        let other = try s.require(block.translated(by: SIMD3(4, 0.5, 0)), "other block")
        let ball = try s.require(
            Shape.sphere(radius: 1)?.translated(by: SIMD3(0, 5, 0)), "ball")
        try s.add(block, Paint.blue, "block")
        try s.add(other, Paint.green, "other block")
        try s.add(ball, Paint.orange, "ball")

        let pairs = try s.require(block.allDistanceSolutions(to: other), "solutions")
        for pair in pairs { try s.line([pair.point1, pair.point2], Paint.yellow, "solution") }
        let detail = try s.require(
            block.distanceSolutionDetail(to: other, solutionIndex: 0), "solution detail")
        let toBall = try s.require(
            block.allDistanceSolutions(to: ball)?.first, "distance to the ball")
        try s.line([toBall.point1, toBall.point2], Paint.white, "to the ball")

        let probe = SIMD3<Double>(-4, 0, 0)
        s.marker(probe, Paint.red, radius: 0.15)
        let toFace = try s.require(block.pointFaceExtrema(point: probe, faceIndex: 0), "face")
        try s.line([probe, toFace.pointOnFace], Paint.red, "point to face")
        let toEdge = try s.require(block.pointEdgeExtrema(point: probe, edgeIndex: 0), "edge")
        try s.line([probe, toEdge.pointOnEdge], Paint.magenta, "point to edge")
        // Two skew segments, so the closest points are inside both.
        let low = try s.require(
            Wire.line(from: SIMD3(0, -7, 0), to: SIMD3(0, -3, 0)).flatMap(Shape.fromWire), "low")
        let high = try s.require(
            Wire.line(from: SIMD3(-2, -5, 1.5), to: SIMD3(2, -5, 1.5)).flatMap(Shape.fromWire),
            "high")
        try s.add(low, Paint.white, "low segment")
        try s.add(high, Paint.white, "high segment")
        let edges = try s.require(
            low.edgeEdgeExtrema(edgeIndex1: 0, other: high, edgeIndex2: 0), "edge pair")
        try s.line([edges.pointOnEdge1, edges.pointOnEdge2], Paint.cyan, "edge to edge")
        let edgeFace = try s.require(
            block.edgeFaceExtrema(edgeIndex: 0, other: ball, faceIndex: 0), "edge to face")
        try s.line([edgeFace.pointOnEdge, edgeFace.pointOnFace], Paint.green, "edge to face")
        let faces = try s.require(
            block.faceFaceExtrema(faceIndex1: 0, other: other, faceIndex2: 0), "face pair")
        let inside = try s.require(
            Shape.sphere(radius: 0.5)?.isInside(block), "containment")
        s.expect(inside, "the small sphere to be inside the block")
        s.note(
            "\(pairs.count) closest pairs at \(s.num(pairs.first?.distance, "distance")) "
                + "(\(detail.supportType1) to \(detail.supportType2)); point to face "
                + "\(s.num(toFace.distance, "face")), to edge \(s.num(toEdge.distance, "edge")), "
                + "faces \(s.num(faces.distance, "faces"))")
    }

    /// BRepCheck statuses, concave and convex edges and point cloud classification.
    private static func validity(_ s: DemoScene) throws {
        let block = try s.require(Shape.box(width: 4, height: 4, depth: 2), "block")
        let notch = try s.require(
            Shape.box(width: 2, height: 4, depth: 1)?.translated(by: SIMD3(1, 0, 0.5)), "notch")
        let part = try s.require(block.subtracting(notch), "notched part")
        try s.add(part, Paint.translucent(Paint.steel, 0.5), "part")
        let concave = part.concaveEdges()
        let convex = part.convexEdges()
        for edge in concave {
            try s.add(Shape.fromEdge(edge), Paint.red, "concave edge")
        }
        for edge in convex.prefix(4) {
            try s.add(Shape.fromEdge(edge), Paint.green, at: SIMD3(6, 0, 0), "convex edge")
        }
        let all = try s.require(part.edgeConcavities(), "concavities")
        let tangentCount = try s.require(part.edgeConcavityCount(.tangent), "tangent count")
        let along = part.edges(parallelTo: SIMD3(0, 1, 0))
        let inBox = part.edges(inBounds: SIMD3(-3, -3, -2), SIMD3(3, 3, 0))
        let long = part.edges { $0.length > 3 }
        let check = part.checkResult
        let statuses = part.detailedCheckStatuses
        let firstFace = try s.require(part.faces().first, "face")
        s.expect(check.isValid && firstFace.faceCheckResult.isValid, "a valid part")
        let small = part.checkSmallFaces()
        let onSurface = try s.require(part.curveOnSurfaceCheck, "curve on surface")
        let crossing = try s.require(part.selfIntersection(), "self intersection")
        let cloud = try s.require(
            Shape.analyzePointCloud([SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)]),
            "point cloud")
        let plane = try s.require(
            Shape.face(from: try s.require(Wire.rectangle(width: 3, height: 3), "rectangle"))?
                .findPlane(),
            "detected plane")
        try s.arrow(plane.origin + SIMD3(12, 0, 0), plane.origin + SIMD3(12, 0, 2), Paint.blue)
        try s.add(Wire.rectangle(width: 3, height: 3), Paint.blue, "plane outline")
        s.note(
            "\(concave.count) concave, \(convex.count) convex, \(tangentCount) tangent of "
                + "\(all.count) edges; \(along.count) along Y, \(inBox.count) low, "
                + "\(long.count) longer than 3; \(statuses.count) statuses, "
                + "\(small.count) small faces, deviation "
                + "\(s.num(onSurface.maxDistance, "deviation", digits: 6)), "
                + "\(crossing.overlapCount) overlaps, points are \(cloud)")
    }

    /// Surfaces as B-splines or revolutions, faces divided by area and count.
    private static func conversion(_ s: DemoScene) throws {
        let drum = try s.require(Shape.cylinder(radius: 1.5, height: 2), "drum")
        let block = try s.require(Shape.box(width: 3, height: 3, depth: 2), "block")
        let results: [(String, Shape?)] = [
            ("B-spline surfaces", block.withSurfacesAsBSpline(plane: true)),
            ("surfaces of revolution", drum.withSurfacesAsRevolution()),
            ("divided by area", block.dividedByArea(maxArea: 2)),
            ("divided by parts", block.dividedByParts(12)),
            ("closed edges split", drum.dividedClosedEdges(splitPoints: 3)),
            ("closed faces split", drum.dividedClosedFaces(splitPoints: 3)),
            ("Bezier patches", drum.convertedToBezier),
            ("locations purged", block.translated(by: SIMD3(1, 0, 0))?.purgedLocations),
        ]
        var faces: [String] = []
        for (i, result) in results.enumerated() {
            let shape = try s.require(result.1, result.0)
            faces.append("\(shape.faces().count)")
            try s.add(
                shape, Paint.series(i), at: SIMD3(Double(i % 4) * 5, Double(i / 4) * 5, 0),
                result.0)
        }
        s.note("face counts " + faces.joined(separator: ", "))
    }

    /// Removing, replacing and splitting sub-shapes; 2D fillet and chamfer.
    private static func surgery(_ s: DemoScene) throws {
        let plate = try s.require(
            Wire.rectangle(width: 4, height: 4).flatMap { Shape.face(from: $0) }, "plate")
        let rounded = try s.require(
            plate.fillet2D(vertexIndices: [0, 1], radii: [0.8, 0.8]), "2D fillet")
        let chamfered = try s.require(
            plate.chamfer2D(edgePairs: [(0, 1)], distances: [1]), "2D chamfer")
        try s.add(rounded, Paint.blue, "filleted plate")
        try s.add(chamfered, Paint.green, at: SIMD3(5, 0, 0), "chamfered plate")

        let block = try s.require(Shape.box(width: 3, height: 3, depth: 3), "block")
        let ring = try s.require(
            Wire.circle(origin: SIMD3(0, 0, 1.5), radius: 1), "ring on the top face")
        let split = try s.require(block.splitFace(at: 5, with: ring), "split face")
        let cutEdge = try s.require(block.splitEdge(at: 0, parameter: 0.5), "split edge")
        try s.add(split, Paint.orange, at: SIMD3(10, 0, 0), "split face")
        try s.add(cutEdge, Paint.purple, at: SIMD3(15, 0, 0), "split edge")

        let holes = [
            try s.require(Wire.circle(radius: 1.5), "outer circle"),
        ]
        let restricted = try s.require(plate.faceRestricted(by: holes), "restricted faces")
        for face in restricted {
            try s.add(face, Paint.cyan, at: SIMD3(0, 6, 0), "restricted face")
        }
        let shell = try s.require(block.shells.first, "shell")
        let solid = try s.require(Shape.solidFromShells([shell]), "solid from shells")
        try s.add(solid, Paint.steel, at: SIMD3(5, 6, 0), "solid")

        let face = try s.require(block.subShapes(ofType: .face).first, "face")
        let patch = try s.require(
            face.translated(by: SIMD3(0, 0, 0)), "replacement")
        let replaced = try s.require(
            block.replacingSubShapes([(old: face, new: patch)]), "replaced")
        let speck = try s.require(
            Shape.box(width: 0.2, height: 0.2, depth: 0.2)?.translated(by: SIMD3(4, 0, 0)),
            "speck")
        let pair = try s.require(Shape.compound([block, speck]), "block and speck")
        let cleaned = try s.require(
            pair.removeSmallSolids(volumeThreshold: 0.1), "small solids removed")
        let merged = try s.require(
            pair.mergeSmallSolids(widthFactorThreshold: 0.1), "small solids merged")
        try s.add(cleaned, Paint.brass, at: SIMD3(10, 6, 0), "cleaned")
        s.note(
            "split face: \(split.faces().count) faces; \(cleaned.solidCount) of "
                + "\(pair.solidCount) solids kept, merged \(merged.solidCount), replaced "
                + "\(replaced.faces().count) faces, \(block.commonEdges(with: replaced).count) "
                + "common edges, \(block.edgesInFace(at: 0).count) edges in face 0")
    }
}
