// RecognitionDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/FeatureRecognition.md and FeatureReconstructor.md: pockets and holes found
// on a solid through its face adjacency graph, and a part rebuilt from a list of features.

import Foundation
import OCCTSwift
import simd

@MainActor
enum RecognitionDemos {
    static let all: [Demo] = [
        Demo(.recognition, "pockets", "Pockets and Holes", recognition),
        Demo(.recognition, "rebuild", "Feature Reconstruction", rebuild),
    ]

    private static func machined(_ s: DemoScene) throws -> Shape {
        var part = try s.require(Shape.box(width: 20, height: 14, depth: 6), "block")
        for (x, y) in [(-5.0, 0.0), (4.0, 2.0)] {
            let pocket = try s.require(
                Shape.box(origin: SIMD3(x - 3, y - 3, 0), width: 6, height: 6, depth: 6), "pocket")
            part = try s.require(part.subtracting(pocket), "pocketed block")
        }
        let drill = try s.require(
            Shape.cylinder(radius: 1.5, height: 20)?.translated(by: SIMD3(7, -4, -10)), "drill")
        return try s.require(part.subtracting(drill), "drilled block")
    }

    private static func recognition(_ s: DemoScene) throws {
        let part = try machined(s)
        let graph = AAG(shape: part)
        let pockets = graph.detectPockets()
        let holes = graph.detectHoles()
        s.expect(!pockets.isEmpty, "pockets on the part")
        let faces = part.faces()
        var floors = Set<Int>()
        var walls = Set<Int>()
        for pocket in pockets {
            floors.insert(pocket.floorFaceIndex)
            walls.formUnion(pocket.wallFaceIndices)
        }
        let drilled = Set(holes.map(\.faceIndex))
        for (i, face) in faces.enumerated() {
            let color =
                floors.contains(i)
                ? Paint.red
                : drilled.contains(i)
                    ? Paint.green
                    : walls.contains(i) ? Paint.orange : Paint.translucent(Paint.steel, 0.45)
            try s.add(Shape.fromFace(face), color, "face \(i)")
        }
        let first = try s.require(pockets.first, "first pocket")
        let neighbours = graph.neighbors(of: first.floorFaceIndex)
        let concave = graph.concaveNeighbors(of: first.floorFaceIndex)
        let convex = graph.convexNeighbors(of: first.floorFaceIndex)
        let shared = graph.edge(between: first.floorFaceIndex, and: neighbours[0])
        let byShape = part.detectPocketsAAG()
        s.note(
            "\(pockets.count) pockets (\(byShape.count) from the shape), depth "
                + "\(s.num(first.depth, "depth")), open \(first.isOpen); \(holes.count) holes"
                + (holes.first.map { " of radius \(s.num($0.radius, "radius"))" } ?? "")
                + "; floor neighbours \(neighbours.count) (\(concave.count) concave, "
                + "\(convex.count) convex), first edge "
                + "\(shared.map { "\($0.convexity)" } ?? "?")")
    }

    private static func rebuild(_ s: DemoScene) throws {
        let square: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(20, 0), SIMD2(20, 14), SIMD2(0, 14)]
        let specs: [FeatureSpec] = [
            .extrude(
                .init(
                    profilePoints2D: square, planeOrigin: .zero, planeNormal: SIMD3(0, 0, 1),
                    length: 6, id: "base")),
            // Revolve profile points are (x, z) in the world's XZ plane, not offsets from the axis.
            .revolve(
                .init(
                    profilePoints2D: [SIMD2(26, 0), SIMD2(29, 0), SIMD2(29, 4), SIMD2(26, 4)],
                    axisOrigin: SIMD3(26, 0, 0), axisDirection: SIMD3(0, 0, 1), id: "boss")),
            .hole(
                .init(
                    axisPoint: SIMD3(5, 7, 6), axisDirection: SIMD3(0, 0, -1), diameter: 5,
                    depth: 6, id: "bore")),
            .hole(
                .init(
                    axisPoint: SIMD3(14, 7, 6), axisDirection: SIMD3(0, 0, -1), diameter: 4,
                    depth: 5, id: "tapped")),
            .thread(.init(holeRef: "tapped", spec: "M5x0.8", length: 4, id: "thread")),
            .fillet(
                .init(
                    edgeSelector: .nearPoint(SIMD3(0, 0, 3), tolerance: 0.5), radius: 2, id: "round")),
        ]
        let result = FeatureReconstructor.build(from: specs)
        s.expect(result.skipped.isEmpty, "every feature built")
        let part = try s.require(result.shape, "rebuilt part")
        try s.add(part, Paint.blue, "rebuilt from specifications")

        // Two bodies named by their feature id, joined and then cut, with every edge rounded.
        func column(_ id: String, x: Double, size: Double, height: Double) -> FeatureSpec {
            .extrude(
                .init(
                    profilePoints2D: [
                        SIMD2(x, 0), SIMD2(x + size, 0), SIMD2(x + size, size), SIMD2(x, size),
                    ], planeOrigin: .zero, planeNormal: SIMD3(0, 0, 1), length: height, id: id))
        }
        let combined = FeatureReconstructor.build(from: [
            column("low", x: 0, size: 8, height: 4), column("tall", x: 5, size: 6, height: 7),
            .boolean(.init(op: .union, leftID: "low", rightID: "tall", id: "both")),
            column("notch", x: -2, size: 4, height: 10),
            .boolean(.init(op: .subtract, leftID: "both", rightID: "notch", id: "notched")),
            .fillet(.init(edgeSelector: .all, radius: 0.4, id: "softened")),
        ])
        s.expect(combined.skipped.isEmpty, "both booleans and the fillet built")
        try s.add(
            try s.require(combined.shape, "combined part"), Paint.green, at: SIMD3(36, 0, 0),
            "joined, cut and rounded")

        let json = Data(
            """
            {"features": [
              {"kind": "extrude", "id": "slot",
               "profile_points_2d": [[4, 4], [16, 4], [16, 10], [4, 10]],
               "plane_origin": [0, 0, 0], "plane_normal": [0, 0, 1], "length": 10},
              {"kind": "boolean", "id": "cut", "op": "subtract",
               "left": "\(FeatureReconstructor.inputBodySentinel)", "right": "slot"}
            ]}
            """.utf8)
        let block = try s.require(Shape.box(origin: .zero, width: 20, height: 14, depth: 6), "block")
        let cut = try FeatureReconstructor.buildJSON(json, inputBody: block)
        try s.add(cut.shape, Paint.orange, at: SIMD3(0, 20, 0), "cut from JSON")

        let skipped = result.skipped.map { "\($0.featureID) \($0.reason) at \($0.stage)" }
        let notes = result.annotations.map { "\($0.featureID) \($0.kind)" }
        s.note(
            "fulfilled \(result.fulfilled) and \(cut.fulfilled); skipped \(skipped); "
                + "annotations \(notes); volume \(s.num(part.volume, "volume")) and "
                + "\(s.num(cut.shape?.volume, "volume")); histories \(result.histories.count)")
    }
}
