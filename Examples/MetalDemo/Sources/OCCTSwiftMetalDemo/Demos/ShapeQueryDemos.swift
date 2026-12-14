// ShapeQueryDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Shape-Measurement.md and Shape-Recognition.md: what a shape says about itself,
// from the distance between two of them to the concavity of each edge.

import Foundation
import OCCTSwift
import simd

@MainActor
enum ShapeQueryDemos {
    static let all: [Demo] = [
        Demo(.shapeMeasurement, "queries", "Closest Pairs and Properties", distances),
        Demo(.shapeRecognition, "concavity", "Edge Concavity and Contents", concavity),
    ]

    private static func distances(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 6, height: 6, depth: 6), "box")
        let ball = try s.require(Shape.sphere(radius: 2)?.translated(by: SIMD3(10, 2, 1)), "ball")
        try s.add(box, Paint.translucent(Paint.steel, 0.5), "box")
        try s.add(ball, Paint.translucent(Paint.blue, 0.5), "ball")
        let nearest = try s.require(box.distance(to: ball), "distance")
        try s.line(
            [nearest.pointOnShape1, nearest.pointOnShape2], Paint.red, "closest pair")

        let low = try s.require(
            Shape.edgeFromPoints(SIMD3(-2, -6, 0), SIMD3(4, -6, 0)), "low edge")
        let high = try s.require(
            Shape.edgeFromPoints(SIMD3(0, -8, 2), SIMD3(0, -4, 3)), "high edge")
        try s.add(low, Paint.white, "low edge")
        try s.add(high, Paint.white, "high edge")
        let skew = try s.require(Shape.edgeEdgeExtrema(edge1: low, edge2: high), "edge extrema")
        try s.line([skew.pointOnEdge1, skew.pointOnEdge2], Paint.yellow, "edge to edge")
        let probe = SIMD3<Double>(-4, -4, 4)
        let onEdge = try s.require(low.pointEdgeExtrema(point: probe, edgeIndex: 0), "point edge")
        try s.line([probe, onEdge.pointOnEdge], Paint.green, "point to edge")
        let toFace = try s.require(
            box.edgeFaceExtrema(edgeIndex: 0, other: ball, faceIndex: 0), "edge face")
        try s.line([toFace.pointOnEdge, toFace.pointOnFace], Paint.cyan, "edge to face")

        let hit = try s.require(
            box.rayIntersectNearest(origin: SIMD3(-10, 0, 0), direction: SIMD3(1, 0, 0)), "ray")
        s.marker(hit.point, Paint.red, radius: 0.3)
        let cutter = try s.require(
            Shape.sphere(radius: 4)?.translated(by: SIMD3(0, 0, 3)), "cutting ball")
        let top = try s.require(box.faces().max { $0.zLevel ?? -1e9 < $1.zLevel ?? -1e9 }, "top")
        let cut = try s.require(
            try s.require(Shape.fromFace(top), "top face").faceFaceIntersection(
                with: try s.require(Shape.fromFace(cutter.faces()[0]), "sphere face")),
            "face intersection")
        for curve in cut.curves {
            if let start = curve.start { s.marker(start, Paint.orange, radius: 0.3) }
            if let end = curve.end { s.marker(end, Paint.orange, radius: 0.3) }
        }

        let inertia = try s.require(box.volumeInertia, "inertia")
        s.marker(inertia.centerOfMass, Paint.magenta, radius: 0.3)
        try s.arrow(
            inertia.centerOfMass, inertia.centerOfMass + inertia.principalAxes.0 * 5,
            Paint.magenta)
        let oriented = try s.require(ball.orientedBoundingBoxDetailed(optimal: true), "box")
        let plane = try s.require(
            Shape.fromFace(box.faces()[0])?.findPlane(), "plane of a face")
        let round = try s.require(
            Shape.fromFace(ball.faces()[0])?.recognizeCanonical(), "canonical sphere")
        let extent = try s.require(box.bounds, "bounds")
        s.note(
            "distance \(s.num(nearest.distance, "distance")); edges "
                + "\(s.num(skew.distance, "distance")) apart, parallel \(skew.isParallel); point "
                + "\(s.num(onEdge.distance, "distance")) at \(s.num(onEdge.parameter, "u")); edge "
                + "to face \(s.num(toFace.distance, "distance")) at uv "
                + "(\(s.num(toFace.faceUV.x, "u")), \(s.num(toFace.faceUV.y, "v"))), parallel "
                + "\(toFace.isParallel)")
        s.note(
            "ray at \(s.num(hit.parameter, "t")); face pairs: \(cut.curves.count) curves, "
                + "\(cut.points.count) points, tangent \(cut.isTangent); principal moments "
                + "\(s.num(inertia.principalMoments.x, "moment")); oriented half sizes "
                + "\(s.num(oriented.yHalfSize, "y")) \(s.num(oriented.zHalfSize, "z")); plane "
                + "normal \(plane.normal); \(round.type) radius \(s.num(round.radius, "radius"));"
                + " box from \(extent.min) to \(extent.max)")
    }

    private static func concavity(_ s: DemoScene) throws {
        let block = try s.require(Shape.box(width: 10, height: 8, depth: 4), "block")
        let pocket = try s.require(
            Shape.box(origin: SIMD3(-3, -2, -1), width: 6, height: 4, depth: 5), "pocket")
        let part = try s.require(block.subtracting(pocket), "pocketed block")
        try s.add(part, Paint.translucent(Paint.steel, 0.4), "part")

        let edges = try s.require(part.edgeConcavities(), "concavities")
        for (edge, kind) in edges {
            let color: SIMD4<Float> =
                kind == .concave ? Paint.red : kind == .convex ? Paint.green : Paint.yellow
            try s.line(edge.points(), color, "edge")
        }
        let types = part.analyseEdgeConcavity()
        let concave = types.filter { $0 == .concave }.count
        let tangent = types.filter { $0 == .tangent }.count
        let inner = try s.require(part.edgeConcavityCount(.concave), "concave count")
        let outer = try s.require(part.edgeConcavityCount(.convex), "convex count")
        let edge = try s.require(Shape.fromEdge(part.edges()[0]), "edge shape")
        let beside = part.adjacentFaces(forEdge: edge)

        let states = [SIMD3<Double>(4, 3, 0), SIMD3(0, 0, 0), SIMD3(5, 0, 0)].map {
            (point: $0, state: part.classifyPoint($0))
        }
        for entry in states {
            let color: SIMD4<Float> =
                entry.state == .inside
                ? Paint.green : entry.state == .on ? Paint.yellow : Paint.red
            s.marker(entry.point, color, radius: 0.35)
        }
        s.expect(
            states.map(\.state) == [.inside, .outside, .on],
            "one point inside, one outside and one on the part")

        let contents = part.contents
        let extended = part.contentsExtended()
        let check = part.checkResult
        let shell = part.analyzeShell()
        let small = part.checkSmallFaces(tolerance: 20)
        for info in small {
            if let spot = info.spotLocation { s.marker(spot, Paint.magenta, radius: 0.2) }
        }
        let reversed = try s.require(part.reversed, "reversed part")
        let moved = try s.require(
            part.translated(from: .zero, to: SIMD3(0, 12, 0)), "moved part")
        try s.add(moved, Paint.blue, "moved copy")
        s.note(
            "\(concave) concave and \(tangent) tangent by analysis, \(inner) concave and "
                + "\(outer) convex by count; edge 0 lies between faces \(beside); "
                + "\(part.shapeType), empty \(part.isEmpty)")
        let expected: ShapeType = .solid
        s.note("first solid is \(part.subShapes(ofType: .solid).first?.shapeType ?? expected)")
        s.note(
            "\(contents.solids) solid, \(contents.shells) shell, \(contents.vertices) vertices "
                + "(\(extended.nbVertices) counted again); \(check.errorCount) errors; "
                + "orientation problems \(shell.hasOrientationProblems); \(small.count) small "
                + "faces; reversed \(reversed.shapeType)")
    }
}
