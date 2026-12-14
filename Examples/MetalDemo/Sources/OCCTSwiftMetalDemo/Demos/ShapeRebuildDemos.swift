// ShapeRebuildDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Shape-Builders-2.md and Shape-Healing.md: shapes rebuilt, filled and projected,
// and the analyses of their wires and free boundaries.

import Foundation
import OCCTSwift
import simd

@MainActor
enum ShapeRebuildDemos {
    static let all: [Demo] = [
        Demo(.shapeBuilders, "corners", "Pipe Corners and Projected Wires", corners),
        Demo(.shapeHealing, "rebuild", "Restriction, Filling and Free Bounds", rebuild),
        Demo(.shapeHLR, "section", "Section View and Contours", section),
    ]

    private static func corners(_ s: DemoScene) throws {
        let spine = try s.require(
            Wire.polygon3D([SIMD3(0, 0, 0), SIMD3(8, 0, 0), SIMD3(8, 8, 0)], closed: false),
            "spine")
        let profile = try s.require(
            Wire.circle(origin: .zero, normal: SIMD3(1, 0, 0), radius: 1), "profile")
        let transitions: [(PipeTransitionMode, String)] = [
            (.transformed, "transformed"), (.rightCorner, "right corner"),
            (.roundCorner, "round corner"),
        ]
        for (i, entry) in transitions.enumerated() {
            try s.add(
                Shape.pipeShell(spine: spine, profile: profile, transition: entry.0),
                Paint.series(i), at: SIMD3(Double(i) * 12, 0, 0), entry.1)
        }

        // A square wire thrown onto a sphere along a direction, and from an eye.
        let ball = try s.require(
            Shape.sphere(radius: 5)?.translated(by: SIMD3(6, -12, 0)), "ball")
        try s.add(ball, Paint.translucent(Paint.steel, 0.4), "ball")
        let square = try s.require(
            Wire.polygon3D(
                [SIMD3(4, -14, 9), SIMD3(8, -14, 9), SIMD3(8, -10, 9), SIMD3(4, -10, 9)],
                closed: true), "square")
        try s.add(square, Paint.white, "square")
        let along = try s.require(
            Shape.projectWire(square, onto: ball, direction: SIMD3(0, 0, -1)), "projection")
        // The same wire handed over as a shape.
        let squareShape = try s.require(Shape.fromWire(square), "square shape")
        let sideways = try s.require(
            Shape.projectWire(squareShape, onto: ball, direction: SIMD3(0.3, 0, -1)),
            "slanted projection")
        try s.add(sideways, Paint.cyan, "slanted projection")
        let fromAbove = try s.require(
            Shape.projectWireConical(squareShape, onto: ball, eye: SIMD3(3, -12, 14)),
            "second conical projection")
        try s.add(fromAbove, Paint.magenta, "second conical projection")
        try s.add(along, Paint.red, "parallel projection")
        let conical = try s.require(
            Shape.projectWireConical(square, onto: ball, eye: SIMD3(6, -12, 16)),
            "conical projection")
        try s.add(conical, Paint.yellow, "conical projection")

        let loft = ThruSectionsBuilder(isSolid: true, isRuled: false)
        loft.checkCompatibility(true)
        for (z, radius) in [(0.0, 3.0), (5, 1.5), (9, 2.5)] {
            let ring = try s.require(
                Wire.circle(origin: SIMD3(24, -12, z), normal: SIMD3(0, 0, 1), radius: radius),
                "ring")
            loft.addWire(try s.require(Shape.fromWire(ring), "ring shape"))
        }
        s.expect(loft.build(), "a loft")
        try s.add(loft.shape, Paint.purple, "loft through rings")

        let box = try s.require(Shape.box(width: 6, height: 6, depth: 4), "box")
        let chamfer = try s.require(ChamferBuilder(shape: box), "chamfer builder")
        s.expect(chamfer.addEdge(box.edges()[0], distance: 1), "a chamfered edge")
        let contours = chamfer.contourCount
        try s.add(chamfer.build(), Paint.brass, at: SIMD3(34, -12, 0), "chamfered box")
        s.note("\(transitions.count) corner transitions; \(contours) chamfer contour")
    }

    private static func rebuild(_ s: DemoScene) throws {
        let rounded = try s.require(
            Shape.cylinder(radius: 3, height: 6)?.filleted(radius: 1), "rounded cylinder")
        let restricted = try s.require(
            rounded.bsplineRestriction(
                tol3d: 0.01, tol2d: 0.01, maxDegree: 8, maxSegments: 100, continuity3d: .c1,
                continuity2d: .c1), "restricted shape")
        try s.add(restricted, Paint.blue, "restricted to B-splines")
        let divided = try s.require(rounded.divided(at: .c2), "divided shape")
        try s.add(divided, Paint.orange, at: SIMD3(8, 0, 0), "divided at C2")
        let average = rounded.toleranceValue(mode: .average)

        // Four boundary edges filled into a face.
        let points = [SIMD3(0.0, 8, 0), SIMD3(8, 8, 2), SIMD3(8, 16, 0), SIMD3(0, 16, 2)]
        let sides = try (0..<4).map { i in
            try s.require(
                Edge(
                    try s.require(
                        Shape.edgeFromPoints(points[i], points[(i + 1) % 4]), "side")),
                "edge")
        }
        let filled = try s.require(
            Shape.constrainedFill(
                edge1: sides[0], edge2: sides[1], edge3: sides[2], edge4: sides[3]),
            "constrained fill")
        try s.add(filled, Paint.green, "constrained fill")
        let info = try s.require(filled.constrainedFillInfo, "fill information")

        // A box with its lid off has one free boundary.
        let box = try s.require(Shape.box(width: 6, height: 6, depth: 6), "box")
        let faces = box.faces().dropLast().compactMap { Shape.fromFace($0) }
        let open = try s.require(Shape.sew(shapes: faces), "open shell")
        try s.add(open, Paint.translucent(Paint.steel, 0.5), at: SIMD3(16, 0, 0), "open shell")
        let bounds = try s.require(open.freeBounds(), "free bounds")
        try s.add(bounds.wires, Paint.red, at: SIMD3(16, 0, 0), "free boundary")
        let analysis = open.freeBoundsAnalysis(tolerance: 1e-3)
        let detail = try s.require(
            open.closedFreeBoundInfo(tolerance: 1e-3, index: 0), "boundary detail")
        let wire = try s.require(
            Wire(try s.require(Shape.fromWire(try s.require(
                Wire.rectangle(width: 4, height: 3), "rectangle")), "wire shape")),
            "typed wire")
        let report = try s.require(wire.analyze(), "wire analysis")
        let order = try s.require(
            WireOrder.analyze(edges: [
                (SIMD3(0, 0, 0), SIMD3(1, 0, 0)), (SIMD3(1, 1, 0), SIMD3(1, 0, 0)),
                (SIMD3(1, 1, 0), SIMD3(0, 0, 0)),
            ]), "edge order")
        s.note(
            "tolerance \(s.num(average, "tolerance", digits: 7)); fill degree \(info.uDegree) x "
                + "\(info.vDegree), poles \(info.uPoles) x \(info.vPoles)")
        s.note(
            "free bounds: \(bounds.closedCount) closed, \(bounds.openCount) open, "
                + "\(analysis.totalCount) in all, \(detail.notchCount) notches; wire of "
                + "\(report.edgeCount) edges; ordered "
                + order.orderedEdges.map { "\($0.originalIndex)\($0.isReversed ? "r" : "")" }
                    .joined(separator: " "))
    }

    private static func section(_ s: DemoScene) throws {
        let block = try s.require(Shape.box(width: 10, height: 8, depth: 6), "block")
        let drill = try s.require(
            Shape.cylinder(radius: 2, height: 20)?.translated(by: SIMD3(0, 0, -10)), "drill")
        let part = try s.require(block.subtracting(drill), "drilled block")
        try s.add(part, Paint.translucent(Paint.steel, 0.5), "part")
        let view = try s.require(
            part.section2DView(
                planeOrigin: .zero, planeNormal: SIMD3(0, 1, 0), label: "A-A",
                hatchSpacing: 1), "section view")
        try s.add(drawing: view.drawing, Paint.white, at: SIMD2(0, -12), "section view")

        let torus = try s.require(Shape.torus(majorRadius: 4, minorRadius: 1.5), "torus")
        try s.add(torus, Paint.translucent(Paint.blue, 0.3), at: SIMD3(16, 0, 0), "torus")
        let hidden = try s.require(
            torus.hlrEdges(direction: SIMD3(0, -1, 0.3), category: .hiddenSmooth)
                ?? torus.hlrEdges(direction: SIMD3(0, -1, 0.3), category: .hiddenOutline),
            "hidden edges")
        try s.add(hidden, Paint.yellow, at: SIMD3(16, 0, 0), "hidden lines")

        let contour = try s.require(
            Shape.contourSphereDir(center: .zero, radius: 3, direction: SIMD3(1, 0, 1)),
            "contour of a sphere")
        // Curve type 2 is an ellipse, the only analytic curve with curvature extrema.
        let special = Shape.analyticCurvaturePoints(curveType: 2, first: 0, last: 2 * .pi)
        let tightest = special.filter { $0.type == .minimumCurvature }
        let flattest = special.filter { $0.type == .maximumCurvature }
        s.expect(tightest.count >= 2 && flattest.count >= 2, "the four vertices of an ellipse")
        let shapes: [[SIMD3<Double>]] = [
            Array(repeating: SIMD3(1, 1, 1), count: 3),
            (0..<4).map { SIMD3(Double($0), 0, 0) },
            (0..<9).map { SIMD3(Double($0 % 3), Double($0 / 3), 0) },
            [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)],
        ]
        let spreads = try shapes.map { cloud in
            switch try s.require(Shape.analyzePointCloud(cloud), "point cloud shape") {
            case .point: return "point"
            case .linear: return "line"
            case .planar: return "plane"
            case .space: return "space"
            }
        }
        s.expect(spreads == ["point", "line", "plane", "space"], "the four spreads, \(spreads)")
        s.note(
            "section \(view.label ?? "?"); sphere contour \(contour.type) with \(contour.count); "
                + "ellipse curvature points "
                + special.map {
                    "\($0.type) \(s.num($0.parameter, "parameter"))"
                }.joined(separator: ", ")
                + "; clouds \(spreads.joined(separator: ", "))")
    }
}
