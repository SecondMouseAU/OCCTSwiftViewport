// ShapeFeatureDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Shape-Features.md: faces and solids from wires, prism features, splitting,
// patterns, selective fillets, draft, advanced pipe sweeps, filling and plate surfaces.
// The healing calls on that page are in ShapeHealingDemos.

import OCCTSwift

@MainActor
enum ShapeFeatureDemos {
    static let all: [Demo] = [
        Demo(.shapeFeatures, "faces", "Faces, Sewing, Solids", faces),
        Demo(.shapeFeatures, "prisms", "Boss, Pocket, Drill", prisms),
        Demo(.shapeFeatures, "splitting", "Splitting", splitting),
        Demo(.shapeFeatures, "evolved", "Glue and Evolved", evolved),
        Demo(.shapeFeatures, "patterns", "Patterns", patterns),
        Demo(.shapeFeatures, "subShapes", "Sub-shapes and Operators", subShapes),
        Demo(.shapeFeatures, "slicing", "Slicing", slicing),
        Demo(.shapeFeatures, "selectiveFillets", "Selective Fillets", selectiveFillets),
        Demo(.shapeFeatures, "draft", "Draft and Defeaturing", draft),
        Demo(.shapeFeatures, "pipeShells", "Pipe Shells", pipeShells),
        Demo(.shapeFeatures, "helicalSweep", "Helical Sweep", helicalSweep),
        Demo(.shapeFeatures, "surfaces", "Surfaces From Wires", surfaces),
        Demo(.shapeFeatures, "filling", "Filled and Plate Surfaces", filling),
    ]

    /// Faces from wires, a face with a hole, and six loose faces sewn into a solid.
    private static func faces(_ s: DemoScene) throws {
        let outer = try s.require(Wire.rectangle(width: 4, height: 3), "outer wire")
        let hole = try s.require(Wire.circle(radius: 0.8), "hole wire")
        try s.add(Shape.face(from: outer), Paint.blue, "planar face")
        try s.add(
            Shape.face(outer: outer, holes: [hole]), Paint.orange, at: SIMD3(5, 0, 0),
            "face with a hole")

        let box = try s.require(Shape.box(width: 2, height: 2, depth: 2), "box")
        let loose = box.faces().compactMap { Shape.fromFace($0) }
        let sewn = try s.require(Shape.sew(shapes: loose), "sewn shell")
        let solid = try s.require(
            sewn.shapeType == .solid ? sewn : Shape.solid(from: sewn), "solid from the shell")
        try s.add(solid, Paint.green, at: SIMD3(0, 4, 0))

        let two = try s.require(Shape.sew(loose[0], with: loose[2]), "two faces sewn")
        try s.add(two, Paint.purple, at: SIMD3(4, 4, 0))
        let three = try s.require(two.sewn(with: loose[4]), "a third face sewn on")
        try s.add(three, Paint.cyan, at: SIMD3(8, 4, 0))
        s.note(
            "face, face with hole, \(loose.count) faces sewn to a solid of volume "
                + s.num(solid.volume, "sewn volume"))
    }

    /// Prismatic features on a plate: a boss, a pocket, a drilled hole.
    private static func prisms(_ s: DemoScene) throws {
        let plate = try s.require(Shape.box(width: 6, height: 6, depth: 1), "plate")
        let base = try s.require(plate.volume, "plate volume")
        let top = 0.5
        func circle(_ x: Double, _ y: Double, _ r: Double) throws -> Wire {
            try s.require(Wire.circle(origin: SIMD3(x, y, top), radius: r), "circle")
        }
        let up = SIMD3<Double>(0, 0, 1)
        let boss = try s.require(
            plate.withBoss(profile: circle(0, 0, 1), direction: up, height: 1.5), "boss")
        try s.add(boss, Paint.blue)
        let pocket = try s.require(
            plate.withPocket(profile: circle(0, 0, 1.5), direction: -up, depth: 0.6), "pocket")
        try s.add(pocket, Paint.orange, at: SIMD3(8, 0, 0))
        let prism = try s.require(
            plate.withPrism(profile: circle(1.5, 1.5, 0.6), direction: up, height: 2, fuse: true),
            "prism")
        try s.add(prism, Paint.green, at: SIMD3(0, 8, 0))
        let drilled = try s.require(
            plate.drilled(at: SIMD3(0, 0, top), direction: -up, radius: 1.2), "drilled hole")
        try s.add(drilled, Paint.purple, at: SIMD3(8, 8, 0))
        s.expect((boss.volume ?? 0) > base, "the boss to add volume")
        s.expect((pocket.volume ?? base) < base, "the pocket to remove volume")
        s.note(
            "boss \(s.num(boss.volume, "boss")), pocket \(s.num(pocket.volume, "pocket")), "
                + "prism \(s.num(prism.volume, "prism")), drilled "
                + s.num(drilled.volume, "drilled"))
    }

    /// Splitting a solid by a tool shape and by a plane.
    private static func splitting(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 3, height: 3, depth: 3), "box")
        let tool = try s.require(
            Shape.faceFromPlane(
                origin: .zero, normal: SIMD3(1, 0, 1), uRange: -5...5, vRange: -5...5),
            "splitting face")
        let pieces = try s.require(box.split(by: tool), "split by face")
        for (i, piece) in pieces.enumerated() {
            try s.add(piece, Paint.series(i), at: SIMD3(0, 0, Double(i) * 1.2))
        }
        let halves = try s.require(
            box.split(atPlane: .zero, normal: SIMD3(0, 1, 0.3)), "split at plane")
        for (i, half) in halves.enumerated() {
            try s.add(half, Paint.series(i + 3), at: SIMD3(6, Double(i) * 1.5, 0))
        }
        s.expect(pieces.count >= 2 && halves.count >= 2, "both splits to give two pieces")
        s.note("split by a face into \(pieces.count), by a plane into \(halves.count)")
    }

    /// Glueing two solids on a shared face, and evolved solids along a planar spine.
    private static func evolved(_ s: DemoScene) throws {
        let base = try s.require(Shape.box(width: 3, height: 3, depth: 1), "base")
        let block = try s.require(
            Shape.box(origin: SIMD3(-0.5, -0.5, 0.5), width: 1, height: 1, depth: 1), "block")
        let glued = try s.require(Shape.glue(base, block), "glued solid")
        try s.add(glued, Paint.blue)

        let spine = try s.require(Wire.rectangle(width: 6, height: 4), "spine")
        let profile = try s.require(
            Wire.polygon3D([SIMD3(0, 0, 0), SIMD3(0, 0.6, 0), SIMD3(0, 0, 1)], closed: true),
            "profile")
        let frame = try s.require(
            Shape.evolvedAdvanced(
                spine: try s.require(Shape.fromWire(spine), "spine shape"), profile: profile,
                joinType: .arc, axeProf: true, solid: true),
            "evolved solid")
        try s.add(frame, Paint.orange, at: SIMD3(8, 0, 0))

        let simple = try s.require(Shape.evolved(spine: spine, profile: profile), "evolved")
        try s.add(simple, Paint.green, at: SIMD3(16, 0, 0))
        s.note(
            "glued \(s.num(glued.volume, "glued")), evolved solid "
                + s.num(frame.signedVolume, "evolved volume"))
    }

    /// Linear and circular patterns, and a circular pattern used as a cutting tool.
    private static func patterns(_ s: DemoScene) throws {
        let peg = try s.require(Shape.cylinder(radius: 0.4, height: 1), "peg")
        try s.add(
            peg.linearPattern(direction: SIMD3(1, 0, 0), spacing: 1.5, count: 6), Paint.blue,
            "linear pattern")
        let offset = try s.require(peg.translated(by: SIMD3(3, 0, 0)), "offset peg")
        try s.add(
            offset.circularPattern(axisPoint: .zero, axisDirection: SIMD3(0, 0, 1), count: 8),
            Paint.orange, at: SIMD3(3, 7, 0), "circular pattern")

        let flange = try s.require(Shape.cylinder(radius: 4, height: 0.8), "flange")
        let bolt = try s.require(
            Shape.cylinder(at: SIMD2(2.8, 0), bottomZ: -1, radius: 0.45, height: 3), "bolt hole")
        let drilled = try s.require(
            flange.circularPatternCut(
                tool: bolt, axisPoint: .zero, axisDirection: SIMD3(0, 0, 1), count: 6),
            "bolt circle")
        try s.add(drilled, Paint.grey, at: SIMD3(14, 7, 0))
        s.expect(drilled.faces().count == 9, "six holes in the flange")
        s.note("linear x6, circular x8, bolt circle of 6 cut: \(drilled.faces().count) faces")
    }

    /// Taking a solid apart into sub-shapes, and the + - & operators.
    private static func subShapes(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 2, height: 2, depth: 2), "box")
        let ball = try s.require(Shape.sphere(center: SIMD3(1, 1, 1), radius: 1.2), "ball")
        let union = try s.require(box + ball, "+ operator")
        let cut = try s.require(box - ball, "- operator")
        let common = try s.require(box & ball, "& operator")
        try s.add(union, Paint.blue)
        try s.add(cut, Paint.orange, at: SIMD3(4, 0, 0))
        try s.add(common, Paint.green, at: SIMD3(8, 0, 0))

        let faces = box.subShapes(ofType: .face)
        s.expect(faces.count == box.subShapeCount(ofType: .face), "both face counts to agree")
        for (i, face) in faces.enumerated() {
            // Push each face outwards, an exploded view of the box.
            let outward = try s.require(face.center, "face centre")
            try s.add(face, Paint.series(i), at: SIMD3(0, 5, 0) + outward * 0.4)
        }
        let first = try s.require(box.subShape(type: .face, index: 0), "first face")
        let size = try s.require(box.size, "size")
        let selfIntersecting = try s.require(
            box.isSelfIntersecting(timeout: 30), "self-intersection check")
        s.expect(box.isValidSolid && !selfIntersecting, "a valid, clean solid")
        s.note(
            "\(box.shapeType) with \(faces.count) faces (first is a \(first.shapeType)), size "
                + "\(s.num(size.x, "size x")) x \(s.num(size.y, "size y"))")
    }

    /// Horizontal sections through a filleted part.
    private static func slicing(_ s: DemoScene) throws {
        let ring = try s.require(Shape.torus(majorRadius: 3, minorRadius: 1), "torus")
        let post = try s.require(Shape.cylinder(radius: 1, height: 3), "post")
        let part = try s.require(ring.union(post), "part")
        var wires = 0
        for (i, z) in [-0.5, 0.0, 0.5].enumerated() {
            let sections = part.sectionWiresAtZ(z)
            s.expect(!sections.isEmpty, "a section at z = \(z)")
            wires += sections.count
            for wire in sections { try s.add(wire, Paint.series(i), "section wire") }
        }
        let slice = try s.require(part.sliceAtZ(0.25), "slice")
        try s.add(slice, Paint.white, "slice edges")
        let along = slice.edgePoints(at: 0, maxPoints: 40)
        try s.points(along, Paint.yellow, "points along the first slice edge")
        let contour = slice.contourPoints(maxPoints: 200)
        s.expect(!contour.isEmpty, "contour points")
        try s.add(part, Paint.translucent(Paint.steel, 0.25), at: SIMD3(9, 0, 0))
        s.note("\(wires) section wires at three heights, \(contour.count) contour points")
    }

    /// Fillets on chosen edges: constant, linear, profiled and multi-radius.
    private static func selectiveFillets(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 4, height: 4, depth: 2), "box")
        let edges = box.edges()
        let upright = edges.filter { abs($0.endpoints.start.z - $0.endpoints.end.z) > 1 }
        s.expect(upright.count == 4, "four upright edges")
        try s.add(box.filleted(edges: upright, radius: 0.8), Paint.blue, "constant fillet")

        let report = try s.require(
            box.filletedWithReport(edges: upright, radius: 0.5), "fillet report")
        try s.add(report.shape, Paint.orange, at: SIMD3(6, 0, 0))
        let linear = try s.require(
            box.filleted(edges: [upright[0]], startRadius: 0.2, endRadius: 1.4),
            "linear fillet")
        try s.add(linear, Paint.green, at: SIMD3(12, 0, 0))
        let linearReport = try s.require(
            box.filletedWithReport(edges: [upright[1]], startRadius: 1.4, endRadius: 0.2),
            "linear fillet report")
        try s.add(linearReport.shape, Paint.cyan, at: SIMD3(18, 0, 0))

        let profiled = try s.require(
            box.filletedVariable(
                edgeIndex: upright[0].index,
                radiusProfile: [(0, 0.2), (0.5, 1.2), (1, 0.2)]),
            "profiled fillet")
        try s.add(profiled, Paint.purple, at: SIMD3(0, 6, 0))
        let radii = upright.enumerated().map { (i, edge) in
            (edgeIndex: edge.index, radius: 0.25 * Double(i + 1))
        }
        try s.add(
            box.blendedEdges(radii), Paint.magenta, at: SIMD3(6, 6, 0), "blended edges")
        let blendReport = try s.require(box.blendedEdgesWithReport(radii), "blend report")
        try s.add(blendReport.shape, Paint.brass, at: SIMD3(12, 6, 0))
        s.note(
            "4 upright edges; declined by the reports: "
                + "\(report.declinedEdgeIndices.count + blendReport.declinedEdgeIndices.count)")
    }

    /// Draft angles on the side faces, and removing a fillet again.
    private static func draft(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 3, height: 3, depth: 3), "box")
        let sides = box.faces().filter { $0.isVertical() }
        s.expect(sides.count == 4, "four side faces")
        let drafted = try s.require(
            box.drafted(
                faces: sides, direction: SIMD3(0, 0, 1), angle: .pi / 18,
                neutralPlane: (point: SIMD3(0, 0, -1.5), normal: SIMD3(0, 0, 1))),
            "drafted box")
        try s.add(drafted, Paint.blue)

        let filleted = try s.require(
            box.filleted(edges: Array(box.edges().prefix(1)), radius: 0.8), "fillet")
        try s.add(filleted, Paint.orange, at: SIMD3(6, 0, 0))
        let blend = filleted.faces().filter { !$0.isPlanar }
        let removed = try s.require(filleted.withoutFeatures(faces: blend), "defeatured box")
        try s.add(removed, Paint.green, at: SIMD3(12, 0, 0))
        s.expect(removed.faces().count == 6, "the box to have six faces again")
        s.note(
            "drafted 10 deg: volume \(s.num(drafted.volume, "drafted")); removing the fillet "
                + "restores \(s.num(removed.volume, "defeatured"))")
    }

    /// Pipe shells with each frame mode, several sections, and a scaling law.
    private static func pipeShells(_ s: DemoScene) throws {
        let spine = try s.require(
            Wire.bspline([SIMD3(0, 0, 0), SIMD3(0, 3, 1), SIMD3(3, 5, 3), SIMD3(3, 8, 5)]),
            "spine")
        // Wire parameters are normalised, 0 at the start and 1 at the end.
        let start = try s.require(spine.point(at: 0), "spine start")
        let tangent = try s.require(spine.tangent(at: 0), "start tangent")
        let square = try s.require(
            Wire.polygon3D(
                [(-0.4, -0.4), (0.4, -0.4), (0.4, 0.4), (-0.4, 0.4)].map {
                    start + SIMD3($0.0, 0, $0.1)
                }), "square section")
        let modes: [(String, PipeSweepMode)] = [
            ("frenet", .frenet), ("correctedFrenet", .correctedFrenet),
            ("fixed binormal", .fixed(binormal: SIMD3(0, 0, 1))),
        ]
        for (i, mode) in modes.enumerated() {
            let pipe = try s.require(
                Shape.pipeShell(spine: spine, profile: square, mode: mode.1), mode.0)
            try s.add(pipe, Paint.series(i), at: SIMD3(Double(i) * 4, 0, 0))
        }
        let round = try s.require(
            Wire.circle(origin: start, normal: tangent, radius: 0.4), "round section")
        let law = try s.require(LawFunction.linear(from: 1, to: 2.5), "linear law")
        let flared = try s.require(
            Shape.pipeShellWithLaw(spine: spine, profile: round, law: law), "pipe with a law")
        try s.add(flared, Paint.purple, at: SIMD3(12, 0, 0))

        let end = try s.require(spine.point(at: 1), "spine end")
        let endTangent = try s.require(spine.tangent(at: 1), "end tangent")
        let big = try s.require(
            Wire.circle(origin: end, normal: endTangent, radius: 1), "end section")
        let multi = try s.require(
            Shape.pipeShellMultiSection(spine: spine, profiles: [round, big]),
            "multi-section pipe")
        try s.add(multi, Paint.cyan, at: SIMD3(16, 0, 0))
        try s.add(spine, Paint.yellow, at: SIMD3(20, 0, 0), "spine")
        s.note("three frame modes, a linear law from 1 to 2.5, and two sections of radius 0.4, 1")
    }

    /// A square profile swept along a helix.
    private static func helicalSweep(_ s: DemoScene) throws {
        let section = try s.require(
            Wire.polygon3D([
                SIMD3(2.8, 0, -0.2), SIMD3(3.2, 0, -0.2), SIMD3(3.2, 0, 0.2), SIMD3(2.8, 0, 0.2),
            ]), "section")
        let spring = try s.require(
            Shape.helicalSweep(
                profile: section, axisOrigin: .zero, axisDirection: SIMD3(0, 0, 1), radius: 3,
                pitch: 1.2, turns: 4),
            "helical sweep")
        try s.add(spring, Paint.brass)
        let left = try s.require(
            Shape.helicalSweep(
                profile: section, axisOrigin: .zero, axisDirection: SIMD3(0, 0, 1), radius: 3,
                pitch: 2, turns: 3, clockwise: true),
            "left-handed helical sweep")
        try s.add(left, Paint.blue, at: SIMD3(9, 0, 0))
        s.note(
            "right hand, 4 turns, volume \(s.num(spring.volume, "spring volume")); left hand, "
                + "3 turns, volume \(s.num(left.volume, "left volume"))")
    }

    /// Ruled surfaces, a surface from a pole grid, and hollowing through an open face.
    private static func surfaces(_ s: DemoScene) throws {
        let bottom = try s.require(Wire.circle(radius: 2), "bottom circle")
        let top = try s.require(
            Wire.polygon3D([SIMD3(-1, -1, 3), SIMD3(1, -1, 3), SIMD3(1, 1, 3), SIMD3(-1, 1, 3)]),
            "top square")
        try s.add(Shape.ruled(profile1: bottom, profile2: top), Paint.blue, "ruled surface")

        let poles = (0..<4).map { u in
            (0..<4).map { v in
                SIMD3(Double(u), Double(v), (u + v) % 2 == 0 ? 0.0 : 1.2)
            }
        }
        try s.add(Shape.surface(poles: poles), Paint.orange, at: SIMD3(5, -1.5, 0), "pole grid")

        let box = try s.require(Shape.box(width: 3, height: 3, depth: 3), "box")
        let open = box.faces().filter { $0.isUpwardFacing() }
        let cup = try s.require(
            box.shelled(thickness: -0.3, openFaces: open), "box open at the top")
        try s.add(cup, Paint.green, at: SIMD3(12, 0, 1.5))
        s.note("ruled circle to square, a 4 x 4 pole surface, a cup of volume "
            + s.num(cup.volume, "cup volume"))
    }

    /// Surfaces fitted to boundaries and points.
    private static func filling(_ s: DemoScene) throws {
        let boundary = try s.require(
            Wire.polygon3D([SIMD3(0, 0, 0), SIMD3(3, 0, 1), SIMD3(3, 3, 0), SIMD3(0, 3, 1)]),
            "skew boundary")
        let parameters = FillingParameters(continuity: .g0)
        try s.add(
            Shape.fill(boundaries: [boundary], parameters: parameters), Paint.blue, "filled")

        let box = try s.require(Shape.box(width: 3, height: 3, depth: 3), "box")
        let lid = try s.require(box.faces().first { $0.isUpwardFacing() }, "top face")
        let rim = try s.require(lid.outerWire, "top rim")
        let supported = try s.require(
            Shape.fill(boundaries: [rim], supportedBy: box, parameters: parameters),
            "filled against a support")
        try s.add(supported, Paint.orange, at: SIMD3(6, 1.5, -1.5))

        let cap = try s.require(Shape.cylinder(radius: 1.5, height: 2), "cylinder")
        let circle = try s.require(
            cap.edges().first { $0.isCircle && $0.endpoints.start.z > 1 }, "top circle")
        let dome = try s.require(
            Shape.fill(constraints: [
                FillConstraint(edge: circle, continuity: .g0, isBoundary: true)
            ]), "filled circle")
        try s.add(dome, Paint.green, at: SIMD3(12, 1.5, -2))

        let points: [SIMD3<Double>] = [
            SIMD3(0, 0, 0), SIMD3(3, 0, 0), SIMD3(3, 3, 0), SIMD3(0, 3, 0), SIMD3(1.5, 1.5, 1.2),
        ]
        try s.add(
            Shape.plateSurface(through: points), Paint.purple, at: SIMD3(0, 5, 0),
            "plate through points")
        try s.points(points.map { $0 + SIMD3(0, 5, 0) }, Paint.white, "plate points")
        try s.add(
            Shape.plateSurface(through: points, orders: points.map { _ in .g0 }), Paint.cyan,
            at: SIMD3(6, 5, 0), "plate with orders")
        try s.add(
            Shape.plateSurface(constrainedBy: [boundary], continuity: .g0), Paint.magenta,
            at: SIMD3(12, 5, 0), "plate on a curve")
        try s.add(
            Shape.plateSurface(
                pointConstraints: [(point: SIMD3(1.5, 1.5, 2), order: .g0)],
                curveConstraints: [(wire: boundary, order: .g0)]),
            Paint.brass, at: SIMD3(18, 5, 0), "plate on points and curve")
        s.note("fill on a boundary, a support and a constraint; four plate surfaces")
    }
}
