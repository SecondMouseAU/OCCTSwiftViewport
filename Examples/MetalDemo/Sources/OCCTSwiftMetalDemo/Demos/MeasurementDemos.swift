// MeasurementDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Measurement.md and Geometry2D.md's ShapeAxis: angles between edges, faces
// and construction entities, circle and revolution properties, and the axes of a shape.

import Foundation
import OCCTSwift
import simd

@MainActor
enum MeasurementDemos {
    static let all: [Demo] = [
        Demo(.geometrySolvers, "angles", "Angles and Parallels", angles),
        Demo(.geometrySolvers, "axes", "Axes and Circle Properties", axes),
    ]

    private static func angles(_ s: DemoScene) throws {
        let wedge = try s.require(
            Shape.wedge(dx: 8, dy: 6, dz: 6, ltx: 4), "wedge")
        try s.add(wedge, Paint.translucent(Paint.steel, 0.5), "wedge")
        let faces = wedge.faces()
        let edges = wedge.edges()
        let base = try s.require(faces.first, "first face")
        var parallel = 0
        var square = 0
        var coplanar = 0
        var slanted: [(Face, Double)] = []
        for face in faces.dropFirst() {
            if base.isParallel(to: face) == true { parallel += 1 }
            if base.isPerpendicular(to: face) == true { square += 1 }
            if base.isCoplanar(with: face) == true { coplanar += 1 }
            let angle = try s.require(base.angle(to: face), "face angle")
            if base.isParallel(to: face) != true, base.isPerpendicular(to: face) != true {
                slanted.append((face, angle))
            }
        }
        for (face, _) in slanted {
            try s.add(Shape.fromFace(face), Paint.orange, "slanted face")
        }
        let first = try s.require(edges.first, "first edge")
        let parallels = edges.dropFirst().filter { first.isParallel(to: $0) == true }
        let squares = edges.dropFirst().filter { first.isPerpendicular(to: $0) == true }
        for edge in parallels {
            try s.line(edge.points(), Paint.green, "parallel edge")
        }
        try s.line(first.points(), Paint.red, "reference edge")
        let other = try s.require(squares.first, "perpendicular edge")

        // Construction entities are compared through the graph they are resolved in.
        let graph = try s.require(BRepGraph(shape: wedge, parallel: false), "graph")
        let zAxis = ConstructionAxis.absolute(origin: .zero, direction: SIMD3(0, 0, 1))
        let tilted = ConstructionAxis.absolute(origin: .zero, direction: SIMD3(0, 1, 1))
        let ground = ConstructionPlane.absolute(origin: .zero, normal: SIMD3(0, 0, 1))
        let wall = ConstructionPlane.absolute(origin: .zero, normal: SIMD3(1, 0, 0))
        s.note(
            "faces against the first: \(parallel) parallel, \(square) perpendicular, "
                + "\(coplanar) coplanar, slant "
                + "\(s.num(slanted.first?.1, "angle")) rad; edges: \(parallels.count) parallel, "
                + "\(squares.count) perpendicular at \(s.num(first.angle(to: other), "angle"))")
        s.note(
            "axes \(s.num(zAxis.angle(to: tilted, in: graph), "angle")) rad, planes "
                + "\(s.num(ground.angle(to: wall, in: graph), "angle")) rad; face index "
                + "\(base.index)")
    }

    private static func axes(_ s: DemoScene) throws {
        let profile = try s.require(
            Wire.polygon3D(
                [SIMD3(2, 0, 0), SIMD3(3, 0, 0), SIMD3(3, 0, 3), SIMD3(2, 0, 4)], closed: true),
            "profile")
        let turned = try s.require(
            Shape.revolve(profile: profile, axisOrigin: .zero, axisDirection: SIMD3(0, 0, 1)),
            "turned part")
        let solids: [(Shape?, String)] = [
            (Shape.cylinder(radius: 2, height: 4), "cylinder"),
            (Shape.cone(bottomRadius: 2, topRadius: 0.5, height: 4), "cone"),
            (Shape.sphere(radius: 2), "sphere"),
            (Shape.torus(majorRadius: 2, minorRadius: 0.6), "torus"),
            (turned, "revolution"),
            (Shape.box(width: 4, height: 3, depth: 2), "box"),
        ]
        var kinds: [String] = []
        var radii: [Double] = []
        var rims: [Double] = []
        var circles = 0
        for (i, entry) in solids.enumerated() {
            let shape = try s.require(entry.0, entry.1)
            let offset = SIMD3(Double(i % 3) * 8, Double(i / 3) * 8, 0)
            try s.add(shape, Paint.translucent(Paint.series(i), 0.6), at: offset, entry.1)
            var found = shape.revolutionAxes()
            if found.isEmpty { found = shape.symmetryAxes() }
            for axis in found.prefix(3) {
                kinds.append("\(axis.kind)")
                let start = offset + axis.origin - axis.direction * 3
                try s.line(
                    [start, start + axis.direction * 8], Paint.white, "axis of \(entry.1)")
            }
            for face in shape.faces() {
                if let primary = face.primaryAxis, primary.kind == .extrusion {
                    kinds.append("\(primary.kind)")
                }
                if let revolution = face.revolutionProperties {
                    radii.append(revolution.radius)
                    kinds.append("\(revolution.axis.kind)")
                }
            }
            for edge in shape.edges() {
                guard let circle = edge.circleProperties else { continue }
                circles += 1
                rims.append(circle.radius)
                s.marker(offset + circle.center, Paint.yellow, radius: 0.15)
                if circle.isFullCircle {
                    let end = offset + circle.center + circle.axis * 0.8
                    try s.line([offset + circle.center, end], Paint.yellow, "circle axis")
                }
            }
        }
        s.expect(circles > 0 && !radii.isEmpty, "circles and surfaces of revolution")
        // One reading of each kind of axis.
        let all = solids.compactMap(\.0).flatMap { $0.revolutionAxes() + $0.symmetryAxes() }
        let surfaces = all.map { axis in
            switch axis.kind {
            case .cylinder: return "round"
            case .cone: return "tapered"
            case .sphere: return "central"
            case .torus: return "ring"
            case .revolution: return "turned"
            case .symmetry: return "inertial"
            case .extrusion: return "swept"
            }
        }
        s.note(
            "kinds \(Set(kinds).sorted()) read as \(Set(surfaces).sorted()); \(circles) circular "
                + "edges of radius up to \(s.num(rims.max(), "rim")), largest surface radius "
                + "\(s.num(radii.max(), "radius"))")
    }
}
