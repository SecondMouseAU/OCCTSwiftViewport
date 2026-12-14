// WireDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Wire.md: profile and path construction, helices, 2D operations on wires,
// evaluation and analysis.

import Foundation
import OCCTSwift
import simd

@MainActor
enum WireDemos {
    static let all: [Demo] = [
        Demo(.wire, "profiles", "Profiles", view: .top, profiles),
        Demo(.wire, "paths", "Paths and Helices", paths),
        Demo(.wire, "splines", "Spline Wires", splines),
        Demo(.wire, "operations", "Offset, Fillet and Chamfer", view: .top, operations),
        Demo(.wire, "evaluation", "Points, Tangents and Curvature", evaluation),
    ]

    private static func profiles(_ s: DemoScene) throws {
        let profiles: [(String, Wire?)] = [
            ("rectangle", Wire.rectangle(width: 3, height: 2)),
            ("circle", Wire.circle(radius: 1.5)),
            (
                "polygon",
                Wire.polygon([SIMD2(-1, -1), SIMD2(1.5, -1), SIMD2(0, 1.5)], closed: true)
            ),
            ("arc", Wire.arc(center: .zero, radius: 1.5, startAngle: 0, endAngle: 4)),
            (
                "arc through three points",
                Wire.arc(start: SIMD3(-1.5, 0, 0), midpoint: SIMD3(0, 1.5, 0), end: SIMD3(1.5, 0, 0))
            ),
            (
                "rail",
                Wire.railProfile(
                    headWidth: 1.4, headHeight: 0.6, webThickness: 0.4, baseWidth: 2.4,
                    baseHeight: 0.4, totalHeight: 2.8)
            ),
        ]
        var lengths: [String] = []
        for (i, entry) in profiles.enumerated() {
            let wire = try s.require(entry.1, entry.0)
            lengths.append(s.num(wire.length, "length of \(entry.0)"))
            let shape = try s.require(Shape.fromWire(wire), entry.0)
            try s.add(
                shape, Paint.series(i), at: SIMD3(Double(i % 3) * 4.5, Double(i / 3) * -4.5, 0),
                entry.0)
        }
        s.note("lengths " + lengths.joined(separator: ", "))
    }

    private static func paths(_ s: DemoScene) throws {
        let line = try s.require(Wire.line(from: .zero, to: SIMD3(3, 0, 2)), "line")
        let path = try s.require(
            Wire.path([SIMD3(0, 2, 0), SIMD3(3, 2, 0), SIMD3(3, 4, 2), SIMD3(0, 4, 2)]), "path")
        let loop = try s.require(
            Wire.polygon3D(
                [SIMD3(0, 6, 0), SIMD3(3, 6, 1), SIMD3(3, 8, 0), SIMD3(0, 8, 1)], closed: true),
            "3D polygon")
        let helix = try s.require(
            Wire.helix(origin: SIMD3(7, 1, 0), radius: 1.5, pitch: 1, turns: 4), "helix")
        let cone = try s.require(
            Wire.helixTapered(
                origin: SIMD3(12, 1, 0), startRadius: 2, endRadius: 0.4, pitch: 0.8, turns: 5),
            "tapered helix")
        for (i, wire) in [line, path, loop, helix, cone].enumerated() {
            try s.add(wire, Paint.series(i))
        }
        let joined = try s.require(
            Wire.join([
                try s.require(Wire.line(from: SIMD3(0, 10, 0), to: SIMD3(2, 10, 0)), "first"),
                try s.require(Wire.line(from: SIMD3(2, 10, 0), to: SIMD3(2, 12, 0)), "second"),
            ]), "joined wire")
        try s.add(joined, Paint.white)
        let fromEdges = try s.require(Wire.wireFromEdges(path.edges()), "wire from edges")
        try s.add(fromEdges, Paint.grey)
        s.expect(joined.orderedEdgeCount == 2, "two joined edges")
        s.note(
            "helix length \(s.num(helix.length, "helix")), tapered "
                + "\(s.num(cone.length, "tapered")), path of \(fromEdges.edges().count) edges")
    }

    private static func splines(_ s: DemoScene) throws {
        let poles: [SIMD3<Double>] = [
            SIMD3(0, 0, 0), SIMD3(1, 3, 0), SIMD3(3, -1, 1), SIMD3(5, 2, 0), SIMD3(7, 0, 0),
        ]
        try s.line(poles, Paint.grey, "control polygon")
        let wires: [(String, Wire?)] = [
            ("bspline", Wire.bspline(poles)),
            ("uniform", Wire.nurbsUniform(poles: poles, degree: 2)),
            ("cubic", Wire.cubicBSpline(poles: poles)),
            (
                "nurbs",
                Wire.nurbs(
                    poles: poles, weights: [1, 1, 4, 1, 1], knots: [0, 1, 2, 3],
                    multiplicities: [3, 1, 1, 3], degree: 2)
            ),
            ("interpolated", Wire.interpolate(through: poles)),
            (
                "with end tangents",
                Wire.interpolate(
                    through: poles, startTangent: SIMD3(0, 1, 0), endTangent: SIMD3(0, -1, 0))
            ),
        ]
        for (i, entry) in wires.enumerated() {
            let wire = try s.require(entry.1, entry.0)
            try s.add(wire, Paint.series(i))
        }
        let flat = try s.require(Curve2D.circle(center: .zero, radius: 1.5), "2D circle")
        let placed = try s.require(
            Wire.fromCurve2D(flat, origin: SIMD3(10, 0, 0), normal: SIMD3(1, 0, 1)),
            "wire on a tilted plane")
        try s.add(placed, Paint.white)
        s.note("\(wires.count) splines through or near \(poles.count) points")
    }

    private static func operations(_ s: DemoScene) throws {
        let base = try s.require(Wire.rectangle(width: 4, height: 3), "rectangle")
        try s.add(base, Paint.white)
        let outward = try s.require(base.offset(by: 0.6), "arc offset")
        let sharp = try s.require(base.offset(by: 1.2, joinType: .intersection), "sharp offset")
        try s.add(outward, Paint.blue)
        try s.add(sharp, Paint.green)
        let raised = try s.require(
            base.offset3D(distance: 1, direction: SIMD3(0, 0, 1)), "3D offset")
        try s.add(raised, Paint.grey)

        let steps: [(String, Wire?)] = [
            ("one fillet", base.filleted2D(vertexIndex: 0, radius: 0.8)),
            ("all fillets", base.filletedAll2D(radius: 0.8)),
            ("one chamfer", base.chamfered2D(vertexIndex: 0, distance1: 1, distance2: 0.5)),
            ("all chamfers", base.chamferedAll2D(distance: 0.7)),
        ]
        for (i, step) in steps.enumerated() {
            let wire = try s.require(step.1, step.0)
            let shape = try s.require(Shape.fromWire(wire), step.0)
            try s.add(
                shape, Paint.series(i + 2),
                at: SIMD3(Double(i % 2) * 5.5 + 8, Double(i / 2) * 4.5 - 2.5, 0), step.0)
        }
        s.note("offsets of a rectangle, then 2D fillets and chamfers")
    }

    private static func evaluation(_ s: DemoScene) throws {
        let wire = try s.require(
            Wire.interpolate(through: [
                SIMD3(0, 0, 0), SIMD3(2, 3, 0), SIMD3(5, -1, 1), SIMD3(8, 2, 0),
            ]), "spline")
        try s.add(wire, Paint.blue)
        var peak = 0.0
        for i in 0...12 {
            let t = Double(i) / 12
            let point = try s.require(wire.point(at: t), "point")
            let tangent = try s.require(wire.tangent(at: t), "tangent")
            let curvature = try s.require(wire.curvature(at: t), "curvature")
            peak = max(peak, curvature)
            s.marker(point, Paint.yellow, radius: 0.08)
            try s.arrow(point, point + tangent / simd_length(tangent), Paint.green)
        }
        let middle = try s.require(wire.curvePoint(at: 0.5), "curve point")
        s.marker(middle.position, Paint.red, radius: 0.18)
        let info = try s.require(wire.curveInfo, "curve info")
        let analysis = try s.require(wire.analyze(), "analysis")
        let count = wire.orderedEdgeCount
        let samples = try s.require(wire.orderedEdgePoints(at: 0, maxPoints: 50), "edge points")
        try s.line(samples.map { $0 + SIMD3(0, -5, 0) }, Paint.orange, "edge points")
        let polyline = try s.require(wire.edgePolyline(at: 0, deflection: 0.02), "polyline")
        let all = wire.allEdgePolylines(deflection: 0.02)
        let bounds = try s.require(wire.bounds, "bounds")
        s.expect(info.isClosed == analysis.isClosed && !analysis.isClosed, "an open wire")
        s.note(
            "length \(s.num(info.length, "length")), peak curvature \(s.num(peak, "curvature")), "
                + "\(count) edge, \(samples.count) samples, \(polyline.count) polyline points, "
                + "\(all.count) polylines, height \(s.num(bounds.max.z - bounds.min.z, "height"))")
    }
}
