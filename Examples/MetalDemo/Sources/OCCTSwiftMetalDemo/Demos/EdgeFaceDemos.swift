// EdgeFaceDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Edge.md and Face.md: the B-Rep edge and face wrappers.

import Foundation
import OCCTSwift

@MainActor
enum EdgeFaceDemos {
    static let all: [Demo] = [
        Demo(.edgeFace, "edges", "Edge Types and Evaluation", edges),
        Demo(.edgeFace, "adjacency", "Adjacency and Dihedral Angles", adjacency),
        Demo(.edgeFace, "faces", "Face Types and Orientation", faces),
        Demo(.edgeFace, "curvature", "Face Curvature", curvature),
        Demo(.edgeFace, "projection", "Projection and Intersection", projection),
    ]

    private static func edges(_ s: DemoScene) throws {
        let drum = try s.require(Shape.cylinder(radius: 2, height: 3), "drum")
        let block = try s.require(
            Shape.box(width: 3, height: 3, depth: 3)?.translated(by: SIMD3(6, 0, 1.5)), "block")
        try s.add(drum, Paint.translucent(Paint.blue, 0.3), "drum")
        try s.add(block, Paint.translucent(Paint.green, 0.3), "block")
        var lines = 0
        var circles = 0
        var total = 0.0
        for shape in [drum, block] {
            for edge in shape.edges() {
                if edge.isLine { lines += 1 }
                if edge.isCircle { circles += 1 }
                total += edge.length
                let color = edge.isCircle ? Paint.yellow : Paint.white
                let points = edge.points(count: 40)
                try s.line(points, color, "edge")
                s.marker(edge.endpoints.start, Paint.red, radius: 0.07)
            }
        }
        let rim = try s.require(drum.edges().first { $0.isCircle }, "rim")
        let range = try s.require(rim.parameterBounds, "range")
        let t = (range.first + range.last) / 3
        let at = try s.require(rim.point(at: t), "point")
        let tangent = try s.require(rim.tangent(at: t), "tangent")
        let normal = try s.require(rim.normal(at: t), "normal")
        let centre = try s.require(rim.centerOfCurvature(at: t), "centre of curvature")
        try s.arrow(at, at + tangent * 2, Paint.green)
        try s.arrow(at, at + normal, Paint.magenta)
        s.marker(centre, Paint.cyan, radius: 0.15)
        let curve = try s.require(rim.curve3D, "curve")
        try s.add(curve, Paint.orange, at: SIMD3(0, 0, 2), "rim curve")
        let approximated = try s.require(rim.approximatedCurve(), "approximated curve")
        let report = try s.require(rim.curveApproximationInfo(), "approximation report")
        try s.add(approximated, Paint.purple, at: SIMD3(0, 0, 3), "approximation")
        let near = try s.require(rim.project(point: SIMD3(4, 4, 0)), "projection")
        try s.line([SIMD3(4, 4, 0), near.point], Paint.white, "projection")
        let distance = try s.require(rim.distance(to: SIMD3(4, 4, 0)), "distance")
        let straight = try s.require(block.edge(at: 0), "block edge")
        let pieces = try s.require(
            straight.split(
                at: (straight.parameterBounds.map { ($0.first + $0.last) / 2 }) ?? 0,
                vertex: try s.require(
                    straight.parameterBounds.flatMap { straight.point(at: ($0.first + $0.last) / 2) },
                    "midpoint")),
            "split edge")
        s.expect(rim.curveType == .circle && straight.curveType == .line, "a circle and a line")
        s.note(
            "\(lines) lines, \(circles) circles, total \(s.num(total, "length")); curvature "
                + "\(s.num(rim.curvature(at: t), "curvature")), torsion "
                + "\(s.num(rim.torsion(at: t), "torsion")), distance "
                + "\(s.num(distance, "distance")), approximation degree \(report.degree), split "
                + "into \(s.num(pieces.0.length, "first")) + \(s.num(pieces.1.length, "second")) "
                + "of \(block.edgeCount)")
    }

    private static func adjacency(_ s: DemoScene) throws {
        let base = try s.require(Shape.box(width: 4, height: 4, depth: 2), "base")
        let boss = try s.require(
            Shape.cylinder(radius: 1, height: 2)?.translated(by: SIMD3(0, 0, 1)), "boss")
        let part = try s.require(base.union(boss), "part")
        try s.add(part, Paint.translucent(Paint.steel, 0.5), "part")
        var convex = 0
        var concave = 0
        var seams = 0
        for edge in part.edges() {
            guard let neighbours = edge.adjacentFaces(in: part), let first = neighbours.first
            else { continue }
            if edge.isSeam(on: first) { seams += 1 }
            guard neighbours.count == 2,
                let angle = edge.dihedralAngle(between: first, and: neighbours[1])
            else { continue }
            let isConcave = angle > .pi + 0.01
            if isConcave { concave += 1 } else { convex += 1 }
            try s.line(
                edge.points(count: 40), isConcave ? Paint.red : Paint.green, "dihedral edge")
        }
        let top = try s.require(part.faces().first { $0.isUpwardFacing() }, "upward face")
        let rim = try s.require(top.outerWire, "outer wire")
        try s.add(rim, Paint.yellow)
        let edge = try s.require(rim.edges().first, "rim edge")
        let range = try s.require(edge.pcurveParams(on: top), "pcurve range")
        let uv = try s.require(edge.pcurveValue(at: range.first, on: top), "pcurve value")
        let onFace = try s.require(edge.approxCurveOnSurface(face: top), "curve on surface")
        try s.add(onFace, Paint.cyan, at: SIMD3(0, 0, 2), "curve on the surface")
        s.expect(edge.hasCurve3D && edge.isClosed3D == rim.edges()[0].isClosed3D, "3D curve")
        s.note(
            "\(convex) convex and \(concave) concave edges, \(seams) seams; pcurve at "
                + "(\(s.num(uv.x, "u")), \(s.num(uv.y, "v")))")
    }

    private static func faces(_ s: DemoScene) throws {
        let part = try s.require(
            Shape.cone(bottomRadius: 2.5, topRadius: 1, height: 3), "cone")
        let block = try s.require(
            Shape.box(width: 3, height: 3, depth: 3)?.translated(by: SIMD3(6, 0, 1.5)), "block")
        var types: Set<String> = []
        var area = 0.0
        for shape in [part, block] {
            for face in shape.faces() {
                types.insert("\(face.surfaceType)")
                area += face.area()
                let color =
                    face.isUpwardFacing()
                    ? Paint.green
                    : face.isDownwardFacing()
                        ? Paint.red : face.isVertical() ? Paint.blue : Paint.yellow
                try s.add(Shape.fromFace(face), color, "face")
                if let normal = face.normal, let bounds = face.bounds {
                    let middle = (bounds.min + bounds.max) / 2
                    try s.arrow(middle, middle + normal * 1.2, Paint.white)
                }
            }
        }
        let horizontal = block.horizontalFaces()
        let upward = block.upwardFaces()
        let levels = block.facesByZLevel()
        let oriented = block.orientedFaces()
        let planes = block.faces().filter { $0.isPlanar && $0.isHorizontal() }
        let lid = try s.require(upward.first, "top face")
        s.expect(horizontal.count == 2 && upward.count == 1, "two horizontal faces")
        s.note(
            "surface types \(types.sorted().joined(separator: ", ")); area "
                + "\(s.num(area, "area")); \(levels.count) z levels, \(oriented.count) oriented "
                + "faces, \(planes.count) horizontal planes, top at z "
                + "\(s.num(lid.zLevel, "z")), \(lid.orientation)")
    }

    private static func curvature(_ s: DemoScene) throws {
        let parts: [(String, Shape?)] = [
            ("sphere", Shape.sphere(radius: 2)),
            ("torus", Shape.torus(majorRadius: 2.2, minorRadius: 0.8)),
            ("cylinder", Shape.cylinder(radius: 1.5, height: 3)),
        ]
        var summary: [String] = []
        for (i, part) in parts.enumerated() {
            let shape = try s.require(part.1, part.0)
            let offset = SIMD3(Double(i) * 7, 0, 0)
            try s.add(shape, Paint.translucent(Paint.series(i), 0.6), at: offset, part.0)
            let face = try s.require(shape.faces().first, "face")
            let uv = try s.require(face.uvBounds, "uv bounds")
            let u = uv.uMin + (uv.uMax - uv.uMin) * 0.2
            let v = uv.vMin + (uv.vMax - uv.vMin) * 0.6
            let point = try s.require(face.point(atU: u, v: v), "point") + offset
            let normal = try s.require(face.normal(atU: u, v: v), "normal")
            let principal = try s.require(face.principalCurvatures(atU: u, v: v), "curvatures")
            s.marker(point, Paint.yellow, radius: 0.12)
            try s.arrow(point, point + normal * 1.5, Paint.white)
            try s.arrow(point, point + principal.dirMin, Paint.red)
            try s.arrow(point, point + principal.dirMax, Paint.green)
            summary.append(
                "\(part.0) K \(s.num(face.gaussianCurvature(atU: u, v: v), "gaussian")), H "
                    + s.num(face.meanCurvature(atU: u, v: v), "mean"))
        }
        s.note(summary.joined(separator: "; "))
    }

    private static func projection(_ s: DemoScene) throws {
        let ball = try s.require(Shape.sphere(radius: 2), "ball")
        try s.add(ball, Paint.translucent(Paint.blue, 0.4), "ball")
        let face = try s.require(ball.faces().first, "face")
        let point = SIMD3<Double>(3, 3, 2)
        s.marker(point, Paint.red, radius: 0.15)
        let near = try s.require(face.project(point: point), "projection")
        try s.line([point, near.point], Paint.yellow, "projection")
        let all = face.allProjections(of: point)
        for projection in all { s.marker(projection.point, Paint.yellow, radius: 0.12) }
        let plate = try s.require(
            Wire.rectangle(width: 7, height: 7).flatMap { Shape.face(from: $0) }, "plate")
        try s.add(plate, Paint.translucent(Paint.grey, 0.4), "plate")
        let flat = try s.require(plate.faces().first, "plate face")
        let section = try s.require(face.intersection(with: flat), "face intersection")
        try s.add(section, Paint.white, "intersection")
        let natural = try s.require(face.naturalBounds, "natural bounds")
        let gprop = try s.require(
            face.evaluateGProp(u: natural.uMin + 1, v: 0.5), "GProp evaluation")
        try s.arrow(gprop.point, gprop.point + gprop.normal, Paint.green)
        s.note(
            "projection distance \(s.num(near.distance, "distance")), \(all.count) extrema, "
                + "intersection of \(section.edges().count) edges")
    }
}
