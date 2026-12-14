// ShapeHealingDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Shape-Healing.md (and the healing calls on Shape-Features.md): conversion and
// simplification, sewing and solids, classification, feature operations, projection onto
// shapes, and operations with full history.

import OCCTSwift

@MainActor
enum ShapeHealingDemos {
    static let all: [Demo] = [
        Demo(.shapeHealing, "analysis", "Analyse and Fix", analysis),
        Demo(.shapeHealing, "conversion", "Surface Conversion", conversion),
        Demo(.shapeHealing, "division", "Divide and Split Faces", division),
        Demo(.shapeHealing, "faces", "Faces From Surfaces", faces),
        Demo(.shapeHealing, "booleans", "Multi-argument Booleans", booleans),
        Demo(.shapeHealing, "history", "Operations With History", history),
        Demo(.shapeHealing, "features", "Rib and Revolved Features", features),
        Demo(.shapeHealing, "projection", "Projection Onto Shapes", projection),
        Demo(.shapeHealing, "offsets", "Offsets and Wedges", offsets),
        Demo(.shapeHealing, "classify", "Point Classification", classify),
    ]

    /// Health analysis, fixing, unifying split faces and dropping small geometry.
    private static func analysis(_ s: DemoScene) throws {
        let left = try s.require(Shape.box(width: 2, height: 2, depth: 2), "left")
        let right = try s.require(left.translated(by: SIMD3(2, 0, 0)), "right")
        let joined = try s.require(left.union(right), "union")
        let report = try s.require(joined.analyze(), "analysis")
        s.expect(!report.hasInvalidTopology, "valid topology")
        try s.add(joined, Paint.orange)

        let unified = try s.require(joined.unified(), "unified")
        s.expect(unified.faces().count < joined.faces().count, "fewer faces after unifying")
        try s.add(unified, Paint.green, at: SIMD3(6, 0, 0))
        let fixed = try s.require(unified.fixed(), "fixed")
        try s.add(fixed, Paint.blue, at: SIMD3(12, 0, 0))
        let simplified = try s.require(joined.simplified(), "simplified")
        try s.add(simplified, Paint.purple, at: SIMD3(0, 5, 0))
        let dropped = try s.require(joined.droppingSmallEdges(tolerance: 1e-3), "small edges")
        try s.add(dropped, Paint.cyan, at: SIMD3(6, 5, 0))
        let fused = try s.require(joined.fusedEdges(), "fused edges")
        try s.add(fused, Paint.magenta, at: SIMD3(12, 5, 0))
        let large = try s.require(joined.withoutSmallFaces(minArea: 0.1), "small faces")
        try s.add(large, Paint.brass, at: SIMD3(18, 0, 0))
        let small = try s.require(joined.fixingSmallFaces(), "fixed small faces")
        try s.add(small, Paint.grey, at: SIMD3(18, 5, 0))

        let wire = try s.require(Wire.rectangle(width: 2, height: 2)?.fixed(), "fixed wire")
        try s.add(wire, Paint.yellow, at: SIMD3(0, -4, 0), "wire")
        let face = try s.require(joined.faces().first?.fixed(tolerance: 1e-6), "fixed face")
        try s.add(face, Paint.white, at: SIMD3(6, -4, 0), "face")
        let contents = joined.contents
        s.note(
            "union \(contents.faces) faces, unified \(unified.faces().count); problems "
                + "\(report.totalProblems), healthy \(report.isHealthy); \(contents.edges) edges, "
                + "\(joined.contiguousEdgeCount()) contiguous")
    }

    /// Converting a cylinder's surfaces to B-splines and back.
    private static func conversion(_ s: DemoScene) throws {
        let part = try s.require(Shape.cylinder(radius: 1.5, height: 3), "cylinder")
        let steps: [(String, Shape?)] = [
            ("B-spline", part.convertedToBSpline()),
            ("NURBS", part.convertedToNURBS()),
            ("restricted", part.bsplineRestriction()),
            ("direct faces", part.directFaces()),
            ("upgraded", part.upgraded()),
            ("sewn", part.sewn()),
            // Fast sewing takes only naturally bounded surfaces; a box face gives nil.
            ("fast sewn", Shape.torus(majorRadius: 1.2, minorRadius: 0.4)?.fastSewn()),
            ("same parameter", part.sameParameter()),
            ("regularity", part.encodingRegularity()),
            ("tolerances", part.updatingTolerances()),
            ("locations removed", part.removingLocations()),
        ]
        for (i, step) in steps.enumerated() {
            let shape = try s.require(step.1, step.0)
            try s.add(
                shape, Paint.series(i), at: SIMD3(Double(i % 4) * 4, Double(i / 4) * -4, 0))
        }
        let spline = try s.require(part.convertedToBSpline(), "spline")
        let elementary = try s.require(spline.sweptToElementary(), "swept to elementary")
        try s.add(elementary, Paint.white, at: SIMD3(12, -8, 0))
        s.note("\(steps.count + 1) conversions of one cylinder")
    }

    /// Splitting faces by number, continuity, angle and by a wire.
    private static func division(_ s: DemoScene) throws {
        let cylinder = try s.require(Shape.cylinder(radius: 1.5, height: 3), "cylinder")
        let byAngle = try s.require(cylinder.splitByAngle(60), "split by angle")
        s.expect(byAngle.faces().count > cylinder.faces().count, "more faces after splitting")
        for (i, face) in byAngle.faces().enumerated() {
            try s.add(Shape.fromFace(face), Paint.series(i), "face \(i)")
        }
        let byNumber = try s.require(cylinder.dividedByNumber(3), "divided by number")
        for (i, face) in byNumber.faces().enumerated() {
            try s.add(Shape.fromFace(face), Paint.series(i), at: SIMD3(5, 0, 0), "part \(i)")
        }
        let byContinuity = try s.require(cylinder.divided(at: .c1), "divided at C1")
        try s.add(byContinuity, Paint.blue, at: SIMD3(10, 0, 0))

        let box = try s.require(Shape.box(width: 3, height: 3, depth: 1), "box")
        let topIndex = try s.require(
            box.faces().firstIndex { $0.isUpwardFacing() }, "top face index")
        let circle = try s.require(
            Wire.circle(origin: SIMD3(0, 0, 0.5), radius: 0.9), "circle")
        let imprinted = try s.require(
            box.splittingFace(with: circle, faceIndex: topIndex), "face split by a wire")
        for (i, face) in imprinted.faces().enumerated() {
            try s.add(Shape.fromFace(face), Paint.series(i), at: SIMD3(0, 6, 0), "piece \(i)")
        }
        s.note(
            "60 deg split: \(byAngle.faces().count) faces; by 3: \(byNumber.faces().count); "
                + "circle imprinted: \(imprinted.faces().count) faces")
    }

    /// Faces and shells made from unbounded analytic surfaces.
    private static func faces(_ s: DemoScene) throws {
        let sphere = try s.require(Surface.sphere(center: .zero, radius: 2), "sphere surface")
        let patch = try s.require(
            Shape.face(from: sphere, uRange: 0...Double.pi * 1.5, vRange: -0.5...1.2),
            "patch of a sphere")
        try s.add(patch, Paint.blue)
        let shell = try s.require(Shape.shell(from: sphere), "shell of a sphere")
        try s.add(shell, Paint.green, at: SIMD3(5, 0, 0))

        let plane = try s.require(
            Surface.plane(origin: .zero, normal: SIMD3(0, 0, 1)), "plane surface")
        let outer = try s.require(Wire.rectangle(width: 3, height: 3), "outer")
        let inner = try s.require(Wire.circle(radius: 0.8), "inner")
        let bounded = try s.require(
            Shape.face(from: plane, boundary: outer), "face with a boundary")
        try s.add(bounded, Paint.orange, at: SIMD3(10, 0, 0))
        let holed = try s.require(
            Shape.face(from: plane, outer: outer, innerWires: [inner]), "face with a hole")
        try s.add(holed, Paint.purple, at: SIMD3(14, 0, 0))

        let half = try s.require(
            Shape.halfSpace(face: bounded, referencePoint: SIMD3(0, 0, -1)), "half space")
        let ball = try s.require(Shape.sphere(center: SIMD3(0, 0, 0), radius: 1.2), "ball")
        let clipped = try s.require(ball.intersection(half), "ball cut by the half space")
        try s.add(clipped, Paint.cyan, at: SIMD3(18, 0, 0))
        let point = try s.require(Shape.vertex(at: SIMD3(1, 2, 3)), "vertex shape")
        s.expect(point.shapeType == .vertex, "a vertex")
        let found = try s.require(holed.findSurface(), "surface found under the face")
        let area = try s.require(patch.surfaceArea, "patch area")
        s.note(
            "patch area \(s.num(area, "area")), hemisphere by half space "
                + "\(s.num(clipped.volume, "volume")); plane found: \(found.isPlanar())")
    }

    /// Fusing and intersecting many shapes at once, and building volumes from faces.
    private static func booleans(_ s: DemoScene) throws {
        let balls = try [SIMD3<Double>(0, 0, 0), SIMD3(1.2, 0, 0), SIMD3(0.6, 1, 0)].map {
            try s.require(Shape.sphere(center: $0, radius: 1), "ball")
        }
        let fused = try s.require(Shape.fuseAll(balls), "fuse all")
        try s.add(fused, Paint.blue)
        let common = try s.require(Shape.commonAll(balls), "common to all")
        try s.add(common, Paint.orange, at: SIMD3(5, 0, 0))
        let connected = try s.require(Shape.makeConnected(balls), "connected")
        try s.add(connected, Paint.green, at: SIMD3(9, 0, 0))

        let box = try s.require(Shape.box(width: 2, height: 2, depth: 2), "box")
        let faces = box.faces().compactMap { Shape.fromFace($0) }
        let volume = try s.require(Shape.makeVolume(from: faces), "volume from faces")
        try s.add(volume, Paint.purple, at: SIMD3(14, 0, 0))
        let quilt = try s.require(Shape.quilt(faces), "quilt")
        try s.add(quilt, Paint.cyan, at: SIMD3(18, 0, 0))
        let outline = try s.require(box.faces().first?.outerWire, "one face's wire")
        let edges = try s.require(
            Shape.compound(outline.edges().compactMap(Shape.fromEdge)), "edge compound")
        let fromEdges = try s.require(Shape.facesFromEdges(edges), "faces from edges")
        try s.add(fromEdges, Paint.magenta, at: SIMD3(22, 0, 0))

        let section = try s.require(balls[0].section(balls[1]), "section of two balls")
        try s.add(section, Paint.white, at: SIMD3(5, 4, 0), "section circle")
        s.expect(box.isValidForBoolean && box.isValidForBoolean(with: balls[0]),
            "valid boolean arguments")
        s.note(
            "fused \(s.num(fused.volume, "fused")), common \(s.num(common.volume, "common")), "
                + "from faces \(s.num(volume.volume, "volume"))")
    }

    /// The history-tracking forms, colouring the faces each operation created or changed.
    private static func history(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 3, height: 3, depth: 3), "box")
        let tool = try s.require(
            Shape.cylinder(at: SIMD2(1.5, 1.5), bottomZ: -2, radius: 1, height: 4), "tool")
        let cut = try s.require(box.subtractedWithFullHistory(tool), "cut with history")
        try s.add(cut.result, Paint.blue)
        let union = try s.require(box.unionWithFullHistory(tool), "union with history")
        try s.add(union.result, Paint.green, at: SIMD3(5, 0, 0))
        let common = try s.require(box.intersectionWithFullHistory(tool), "common with history")
        try s.add(common.result, Paint.orange, at: SIMD3(10, 0, 0))
        let split = try s.require(box.splitWithFullHistory(by: tool), "split with history")
        for (i, piece) in split.pieces.enumerated() {
            try s.add(piece, Paint.series(i), at: SIMD3(14, Double(i) * 2, 0))
        }
        let plane = try s.require(
            box.splitWithFullHistory(atPlane: .zero, normal: SIMD3(1, 0, 1)), "plane split")
        for (i, piece) in plane.pieces.enumerated() {
            try s.add(piece, Paint.series(i + 3), at: SIMD3(22, 0, Double(i)))
        }
        s.expect(plane.cuttingFace.shapeType == .face, "the cutting face of the plane split")
        let fused = try s.require(box.fuseWithHistory(tool), "fuse with history")
        let all = try s.require(Shape.fuseAllWithFullHistory([box, tool]), "fuse all history")
        s.expect(all.result.isValid && fused.shape.isValid, "valid results")

        let second = SIMD3<Double>(0, 9, 0)
        let steps: [(String, Shape?)] = [
            ("fillet", box.filletedWithFullHistory(radius: 0.5, edges: [0, 1])?.result),
            ("variable fillet",
                box.filletedWithFullHistory(edge: 0, startRadius: 0.2, endRadius: 1)?.result),
            ("chamfer", box.chamferedWithFullHistory(distance: 0.6, edges: [0])?.result),
            ("shell", box.shelledWithFullHistory(facesToRemove: [5], thickness: -0.3)?.result),
            ("translate", box.translatedWithFullHistory(by: SIMD3(0, 0, 1))?.result),
            ("rotate", box.rotatedWithFullHistory(axis: SIMD3(0, 0, 1), angle: 0.6)?.result),
            ("scale", box.scaledWithFullHistory(by: 0.6)?.result),
            ("mirror", box.mirroredWithFullHistory(planeNormal: SIMD3(1, 0, 0))?.result),
            ("linear pattern", tool.linearPatternWithFullHistory(
                direction: SIMD3(0, 1, 0), spacing: 2.5, count: 2)?.result),
            ("circular pattern", tool.circularPatternWithFullHistory(
                axisPoint: .zero, axisDirection: SIMD3(0, 0, 1), count: 4)?.result),
            ("heal", box.healedWithFullHistory()?.result),
        ]
        for (i, step) in steps.enumerated() {
            let shape = try s.require(step.1, step.0)
            try s.add(
                shape, Paint.series(i),
                at: second + SIMD3(Double(i % 4) * 7, Double(i / 4) * 7, 0))
        }
        let faces = box.faces().compactMap { Shape.fromFace($0) }
        let sewn = try s.require(Shape.sewWithFullHistory(shapes: faces), "sew history")
        let quilted = try s.require(Shape.quiltWithFullHistory(faces), "quilt history")
        let resewn = try s.require(sewn.result.sewnWithFullHistory(), "resew history")
        let pair = try s.require(
            faces[0].sewnWithFullHistory(with: faces[2]), "sew pair history")
        let shell = try s.require(box.subShapes(ofType: .shell).first, "shell")
        let solid = try s.require(Shape.solidWithFullHistory(from: shell), "solid history")
        let removed = try s.require(
            box.filletedWithFullHistory(radius: 0.5, edges: [0]).flatMap { filleted in
                let blend = filleted.result.faces().firstIndex { !$0.isPlanar }
                return blend.flatMap { filleted.result.defeaturedWithFullHistory(faces: [$0]) }
            }, "defeature history")
        for (i, shape) in [sewn.result, quilted.result, resewn.result, pair.result,
            solid.result, removed.result].enumerated()
        {
            try s.add(shape, Paint.series(i), at: second + SIMD3(Double(i) * 6, 22, 0))
        }
        s.note(
            "\(steps.count + 12) operations with history; plane split gave "
                + "\(plane.pieces.count) pieces, defeatured back to "
                + "\(removed.result.faces().count) faces")
    }

    /// Features built on a sketch face: ribs, revolved bosses, draft prisms.
    private static func features(_ s: DemoScene) throws {
        let plate = try s.require(Shape.box(width: 6, height: 6, depth: 1), "plate")
        let top = try s.require(
            plate.faces().firstIndex { $0.isUpwardFacing() }, "top face index")
        let square = try s.require(
            Wire.polygon3D([
                SIMD3(-1, -1, 0.5), SIMD3(1, -1, 0.5), SIMD3(1, 1, 0.5), SIMD3(-1, 1, 0.5),
            ]), "sketch square")
        let prism = try s.require(
            plate.addingDraftPrism(
                profile: square, sketchFaceIndex: top, draftAngle: 10, height: 2),
            "draft prism")
        try s.add(prism, Paint.blue)
        let through = try s.require(
            plate.addingDraftPrismThruAll(
                profile: square, sketchFaceIndex: top, draftAngle: 5, fuse: false),
            "draft cut through all")
        try s.add(through, Paint.orange, at: SIMD3(8, 0, 0))

        let section = try s.require(
            Wire.polygon3D([
                SIMD3(1.5, 0, 0.5), SIMD3(2.5, 0, 0.5), SIMD3(2.5, 0, 1.5), SIMD3(1.5, 0, 1.5),
            ]), "revolved sketch")
        let revolved = try s.require(
            Shape.revolution(
                meridian: try s.require(
                    Curve3D.segment(from: SIMD3(1, 0, 0), to: SIMD3(2, 0, 2)), "meridian"),
                angle: .pi * 1.5),
            "surface of revolution from a curve")
        try s.add(revolved, Paint.green, at: SIMD3(0, 8, 0))

        // The sketch face is the base's top; the profile turns about an axis through it.
        let base = try s.require(Shape.box(width: 8, height: 8, depth: 1), "base")
        let sketch = try s.require(
            base.faces().firstIndex { $0.isUpwardFacing() }, "sketch face")
        let turned = try s.require(
            base.addingRevolvedFeature(
                profile: section, sketchFaceIndex: sketch, axisOrigin: SIMD3(0, 0, 0.5),
                axisDirection: SIMD3(0, 0, 1), angle: 270),
            "revolved feature")
        try s.add(turned, Paint.purple, at: SIMD3(8, 8, 0))

        // A rib is the region between an open profile, ending on the body, and the body. It is
        // thickened by `direction` one way and `draftDirection` the opposite way.
        let slab = try s.require(Shape.box(width: 8, height: 6, depth: 1), "slab")
        let arch = try s.require(
            Wire.polygon3D(
                [SIMD3(-3, 0, 0.5), SIMD3(-3, 0, 3), SIMD3(3, 0, 2), SIMD3(3, 0, 0.5)],
                closed: false), "rib profile")
        let ribbed = try s.require(
            slab.addingLinearRib(
                profile: arch, direction: SIMD3(0, 0.5, 0), draftDirection: SIMD3(0, -0.5, 0)),
            "ribbed slab")
        try s.add(ribbed, Paint.brass, at: SIMD3(0, -9, 0), "linear rib")
        let gained = (ribbed.volume ?? 0) - (slab.volume ?? 0)
        s.note("the rib adds \(s.num(gained, "rib volume"))")
        let complete = try s.require(
            base.addingRevolvedFeatureThruAll(
                profile: section, sketchFaceIndex: sketch, axisOrigin: SIMD3(0, 0, 0.5),
                axisDirection: SIMD3(0, 0, 1)),
            "revolved feature thru all")
        try s.add(complete, Paint.cyan, at: SIMD3(18, 8, 0))
        s.note(
            "draft prism \(s.num(prism.volume, "prism")), cut \(s.num(through.volume, "cut")), "
                + "revolved \(s.num(turned.volume, "revolved"))")
    }

    /// Projecting a wire onto a surface: normal, cylindrical and conical.
    private static func projection(_ s: DemoScene) throws {
        let ball = try s.require(Shape.sphere(radius: 3), "sphere")
        try s.add(ball, Paint.translucent(Paint.blue, 0.4))
        let square = try s.require(
            Wire.polygon3D([
                SIMD3(-1.2, -1.2, 5), SIMD3(1.2, -1.2, 5), SIMD3(1.2, 1.2, 5),
                SIMD3(-1.2, 1.2, 5),
            ]), "square")
        try s.add(square, Paint.white, "wire to project")
        let shadow = try s.require(
            Shape.projectWire(square, onto: ball, direction: SIMD3(0, 0, -1)),
            "cylindrical projection")
        try s.add(shadow, Paint.yellow, "cylindrical projection")
        let cone = try s.require(
            Shape.projectWireConical(square, onto: ball, eye: SIMD3(0, 0, 9)),
            "conical projection")
        try s.add(cone, Paint.red, "conical projection")

        let drum = try s.require(Shape.cylinder(radius: 2, height: 4), "drum")
        let ring = try s.require(
            Wire.circle(origin: SIMD3(3, 0, 2), normal: SIMD3(1, 0, 0), radius: 0.8)
                .flatMap(Shape.fromWire), "ring")
        let shift = SIMD3<Double>(9, 0, -2)
        try s.add(drum, Paint.translucent(Paint.green, 0.4), at: shift)
        try s.add(ring, Paint.white, at: shift, "ring")
        let normal = try s.require(drum.normalProjection(of: ring), "normal projection")
        try s.add(normal, Paint.magenta, at: shift, "normal projection")
        s.note("cylindrical, conical and normal projections of a wire")
    }

    /// Wedges, multiple and simple offsets, non-uniform scale and periodic repetition.
    private static func offsets(_ s: DemoScene) throws {
        try s.add(Shape.wedge(dx: 2, dy: 2, dz: 2, ltx: 0.6), Paint.blue, "wedge")
        try s.add(
            Shape.wedge(dx: 2, dy: 2, dz: 2, xmin: 0.5, zmin: 0.5, xmax: 1.5, zmax: 1.5),
            Paint.orange, at: SIMD3(3, 0, 0), "truncated wedge")
        try s.add(
            Shape.wedge(
                at: .zero, direction: SIMD3(0, 1, 1), dx: 2, dy: 2, dz: 2, ltx: 1),
            Paint.green, at: SIMD3(6, 0, 0), "tilted wedge")
        let box = try s.require(Shape.box(width: 2, height: 2, depth: 2), "box")
        try s.add(box.nonUniformScaled(sx: 1.5, sy: 0.5, sz: 1), Paint.purple,
            at: SIMD3(10, 0, 0), "non-uniform scale")
        let sheet = try s.require(
            Shape.cylinder(radius: 1, height: 2)?.faces().first { !$0.isPlanar }
                .flatMap(Shape.fromFace), "curved sheet")
        try s.add(
            sheet.simpleOffset(by: 0.3), Paint.cyan, at: SIMD3(14, 1, 0), "simple offset")
        try s.add(box.scaledGeometry(factor: 0.7), Paint.magenta, at: SIMD3(17, 0, 0), "scaled")

        let square = try s.require(
            Wire.rectangle(width: 3, height: 3).flatMap { Shape.face(from: $0) }, "face")
        let offsets = square.multiOffsetWires(offsets: [0.4, 0.8, 1.2])
        s.expect(offsets.count == 3, "three offset wires")
        try s.add(square, Paint.grey, at: SIMD3(0, 6, 0))
        for wire in offsets { try s.add(wire, Paint.yellow, at: SIMD3(0, 6, 0), "offset") }

        let cell = try s.require(Shape.box(width: 1, height: 1, depth: 1), "cell")
        let periodic = try s.require(cell.makePeriodic(xPeriod: 2), "periodic")
        let repeated = try s.require(periodic.repeated(xPeriod: 2, xCount: 3), "repeated")
        try s.add(repeated, Paint.brass, at: SIMD3(8, 6, 0))
        let draft = try s.require(
            Wire.circle(radius: 1).flatMap(Shape.fromWire)?
                .draft(direction: SIMD3(0, 0, 1), angle: 0.25, length: 2),
            "draft from a shape")
        try s.add(draft, Paint.red, at: SIMD3(18, 6, 0))

        let low = try s.require(box.faces().first { $0.isDownwardFacing() }, "bottom face")
        let high = try s.require(box.faces().first { $0.isUpwardFacing() }, "top face")
        let middle = try s.require(
            box.middlePath(
                start: try s.require(Shape.fromFace(low), "start"),
                end: try s.require(Shape.fromFace(high), "end")),
            "middle path")
        try s.add(middle, Paint.white, at: SIMD3(22, 0, 0), "middle path")
        let removed = try s.require(box.removingSubShape(
            try s.require(box.subShape(type: .face, index: 0), "face")), "without a face")
        try s.add(removed, Paint.blue, at: SIMD3(22, 6, 0))
        let wireframe = try s.require(box.fixedWireframe(), "fixed wireframe")
        try s.add(wireframe, Paint.green, at: SIMD3(26, 0, 0))
        let holed = try s.require(
            Shape.face(
                outer: try s.require(Wire.rectangle(width: 3, height: 3), "outer"),
                holes: [try s.require(Wire.circle(radius: 0.5), "hole")]),
            "holed face")
        let filled = try s.require(holed.removingInternalWires(minArea: 10), "hole removed")
        try s.add(filled, Paint.orange, at: SIMD3(26, 6, 0))
        s.note(
            "3 wedges, offsets of a square, periodic repeat; hole filled, faces "
                + "\(filled.faces().count)")
    }

    /// Points classified against a solid and against a face.
    private static func classify(_ s: DemoScene) throws {
        let ball = try s.require(Shape.sphere(radius: 2), "sphere")
        try s.add(ball, Paint.translucent(Paint.blue, 0.3))
        var counts: [PointClassification: Int] = [:]
        for x in stride(from: -3.0, through: 3, by: 1) {
            for y in stride(from: -3.0, through: 3, by: 1) {
                let point = SIMD3(x, y, 0)
                let state = ball.classify(point: point)
                counts[state, default: 0] += 1
                let color: SIMD4<Float> =
                    state == .inside ? Paint.green : state == .outside ? Paint.red : Paint.yellow
                s.marker(point, color)
            }
        }
        let face = try s.require(
            Shape.box(width: 2, height: 2, depth: 2)?.faces().first { $0.isUpwardFacing() },
            "face")
        let inUV = face.classify(u: 1, v: 1)
        let near = face.classify(point: SIMD3(0, 0, 1))
        let faceHits = try s.require(
            Shape.box(width: 2, height: 2, depth: 2)?
                .proximityFaces(
                    with: try s.require(
                        Shape.box(origin: SIMD3(1.05, -1, -1), width: 2, height: 2, depth: 2),
                        "neighbour"),
                    tolerance: 0.2),
            "proximity faces")
        s.expect((counts[.inside] ?? 0) > 0 && (counts[.outside] ?? 0) > 0, "both sides")
        s.note(
            "inside \(counts[.inside] ?? 0), outside \(counts[.outside] ?? 0), on "
                + "\(counts[.onBoundary] ?? 0); face (1, 1) \(inUV), centre \(near); "
                + "\(faceHits.count) face pairs within 0.2")
    }
}
