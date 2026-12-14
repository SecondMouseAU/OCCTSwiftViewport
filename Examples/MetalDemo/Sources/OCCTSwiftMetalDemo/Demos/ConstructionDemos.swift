// ConstructionDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Construction.md: construction planes, axes and points that follow the
// topology they are attached to, sketches built into profiles, and the medial axis.

import Foundation
import OCCTSwift
import simd

@MainActor
enum ConstructionDemos {
    static let all: [Demo] = [
        Demo(.construction, "entities", "Planes, Axes and Points", entities),
        Demo(.construction, "sketch", "Sketch to Profile", sketch),
        Demo(.construction, "medial", "Medial Axis", view: .top, medial),
    ]

    private static func draw(
        _ s: DemoScene, plane: Placement, _ color: SIMD4<Float>, size: Double = 3
    ) throws {
        let corners = [SIMD2(-size, -size), SIMD2(size, -size), SIMD2(size, size), SIMD2(-size, size)]
            .map { plane.lift($0) }
        try s.line(corners + [corners[0]], color, "construction plane")
        try s.arrow(plane.origin, plane.origin + plane.zAxis * 2, color)
    }

    private static func entities(_ s: DemoScene) throws {
        let block = try s.require(Shape.box(width: 6, height: 4, depth: 3), "block")
        let graph = try s.require(BRepGraph(shape: block, parallel: false), "graph")
        try s.add(block, Paint.translucent(Paint.steel, 0.5), "block")
        let face = TopologyRef.literal(BRepGraph.NodeRef(kind: .face, index: 0))
        let edge = TopologyRef.literal(BRepGraph.NodeRef(kind: .edge, index: 0))
        let vertex = TopologyRef.literal(BRepGraph.NodeRef(kind: .vertex, index: 0))

        let context = ConstructionContext()
        let planes = [
            context.add(
                .absolute(origin: SIMD3(0, 0, 5), normal: SIMD3(0, 0, 1)), name: "above"),
            context.add(.offsetFromFace(face: face, distance: 2), name: "off a face"),
        ]
        let axes = [
            context.add(
                .absolute(origin: SIMD3(6, 0, 0), direction: SIMD3(0, 0, 1)), name: "vertical"),
            context.add(.alongEdge(edge), name: "along an edge"),
        ]
        let definitions: [(ConstructionPoint, String)] = [
            (.absolute(SIMD3(0, 0, 8)), "apex"), (.midpointOfEdge(edge), "edge middle"),
            (.atVertex(vertex), "corner"), (.centroidOfFace(face), "face centre"),
            (.atEdgeParameter(edge: edge, t: 0.25), "quarter"),
        ]
        let points = definitions.map { context.add($0.0, name: $0.1) }
        var normals: [SIMD3<Double>] = []
        for (i, id) in planes.enumerated() {
            let placement = try context.resolve(id, in: graph).get()
            try draw(s, plane: placement, Paint.series(i))
            normals.append(placement.zAxis)
        }
        for (i, id) in axes.enumerated() {
            let axis = try context.resolve(id, in: graph).get()
            try s.line(
                [axis.origin - axis.direction * 4, axis.origin + axis.direction * 4],
                Paint.series(i + 2), "construction axis")
        }
        for (i, id) in points.enumerated() {
            s.marker(try context.resolve(id, in: graph).get(), Paint.series(i + 4), radius: 0.3)
        }
        let angle = try s.require(context.plane(planes[0]), "plane").angle(
            to: try s.require(context.plane(planes[1]), "plane"), in: graph)
        let between = try s.require(context.axis(axes[0]), "axis").angle(
            to: try s.require(context.axis(axes[1]), "axis"), in: graph)

        // A reference to a node that does not exist is reported, not invented.
        let noEdge = TopologyRef.literal(BRepGraph.NodeRef(kind: .edge, index: 999))
        let noFace = TopologyRef.literal(BRepGraph.NodeRef(kind: .face, index: 999))
        let missing = context.add(.midpointOfEdge(noEdge), name: "gone")
        _ = context.add(.alongEdge(noEdge), name: "gone axis")
        _ = context.add(.offsetFromFace(face: noFace, distance: 1), name: "gone plane")
        let broken = context.allBroken(in: graph)
        s.expect(broken.totalCount == 3 && !broken.isEmpty, "three broken entities")
        let reasons = [
            broken.planes.map { "\($0.error)" }, broken.axes.map { "\($0.error)" },
            broken.points.map { "\($0.error)" },
        ].compactMap(\.first)
        let counts = context.count
        let listing =
            "\(context.allPlanes.count) planes (\(context.name(planes[1]) ?? "?")), "
            + "\(context.allAxes.count) axes (\(context.name(axes[1]) ?? "?")), "
            + "\(context.allPoints.count) points (\(context.name(points[1]) ?? "?"))"
        let found = context.point(points[0]) != nil
        context.remove(point: missing)
        context.remove(plane: planes[0])
        context.remove(axis: axes[0])
        let after = context.count
        context.removeAll()
        s.note(
            "\(counts.planes)/\(counts.axes)/\(counts.points) entities: \(listing); plane angle "
                + "\(s.num(angle, "angle")), axis angle \(s.num(between, "angle")); broken "
                + "\(reasons), found \(found); after removal \(after.planes)/"
                + "\(after.axes)/\(after.points), then \(context.count.points)")
    }

    private static func sketch(_ s: DemoScene) throws {
        let base = try s.require(Shape.box(width: 2, height: 2, depth: 2), "box")
        let graph = try s.require(BRepGraph(shape: base, parallel: false), "graph")
        let context = ConstructionContext()
        let host = context.add(.absolute(origin: .zero, normal: SIMD3(0, 0, 1)), name: "host")
        let outline: [SketchElement.CurveKind] = [
            .line(from: SIMD2(0, 0), to: SIMD2(8, 0)),
            .arc(center: SIMD2(8, 3), radius: 3, startAngle: -.pi / 2, endAngle: .pi / 2),
            .polyline([SIMD2(8, 6), SIMD2(4, 8), SIMD2(0, 6)]),
            .line(from: SIMD2(0, 6), to: SIMD2(0, 0)),
        ]
        var sketch = Sketch(
            hostPlane: host, elements: outline.map { SketchElement(curve: $0) }, name: "profile")
        let helper = SketchElement(curve: .circle(center: SIMD2(4, 3), radius: 1.5), isConstruction: true)
        sketch.add(helper)
        let placement = try context.resolve(host, in: graph).get()
        for element in sketch.elements {
            try s.line(
                element.curve.tessellate2D(segmentsPerRadian: 12).map { placement.lift($0) },
                element.isConstruction ? Paint.grey : Paint.yellow, "sketch element")
        }
        let wire = try s.require(
            sketch.buildProfile(in: context, graph: graph), "profile from the sketch")
        let solid = try s.require(
            Shape.extrude(profile: wire, direction: SIMD3(0, 0, 1), length: 3), "extrusion")
        try s.add(solid, Paint.blue, at: SIMD3(14, 0, 0), "extruded profile")
        s.note(
            "\(sketch.elements.count) elements, \(sketch.profileElementCount) in the profile, "
                + "volume \(s.num(solid.volume, "volume"))")
    }

    private static func medial(_ s: DemoScene) throws {
        let outline = try s.require(
            Wire.polygon([
                SIMD2(0, 0), SIMD2(12, 0), SIMD2(12, 3), SIMD2(5, 3), SIMD2(5, 9), SIMD2(0, 9),
            ], closed: true), "L outline")
        let face = try s.require(Shape.face(from: outline), "face")
        try s.add(face, Paint.translucent(Paint.steel, 0.5), "L face")
        let axis = try s.require(MedialAxis(of: face), "medial axis")
        s.expect(axis.arcCount > 0 && axis.nodeCount > 0, "arcs and nodes")
        // The axis is reported in the face's parameter plane, so map it onto the surface.
        let surface = try s.require(face.extractFaceSurface(), "surface of the face")
        func world(_ p: SIMD2<Double>) -> SIMD3<Double> {
            surface.point(atU: p.x, v: p.y) + SIMD3(0, 0, 0.05)
        }
        for (i, arc) in axis.drawAll(maxPointsPerArc: 24).enumerated() {
            try s.line(arc.map(world), Paint.series(i), "medial arc")
        }
        // At each node the circle that fits there.
        for node in axis.nodes {
            s.marker(world(node.position), Paint.white, radius: 0.15)
            if node.distance > 0.3 {
                let circle = (0...48).map { step in
                    let angle = Double(step) / 48 * 2 * .pi
                    return world(node.position + SIMD2(cos(angle), sin(angle)) * node.distance)
                }
                try s.line(circle, Paint.grey, "inscribed circle")
            }
        }
        let first = try s.require(axis.arc(at: 1), "first arc")
        let node = try s.require(axis.node(at: 1), "first node")
        s.note(
            "\(axis.arcCount) arcs, \(axis.nodeCount) nodes, \(axis.basicElementCount) boundary "
                + "elements, minimum thickness \(s.num(axis.minThickness, "thickness")); arc "
                + "\(first.index) joins \(first.firstNodeIndex) to \(first.secondNodeIndex), "
                + "distance at its middle "
                + "\(s.num(axis.distanceToBoundary(arcIndex: 1, parameter: 0.5), "distance")), node "
                + "\(node.index) on boundary \(node.isOnBoundary), \(axis.drawArc(at: 1).count) "
                + "points, \(axis.arcs.count) arcs listed")
    }
}
