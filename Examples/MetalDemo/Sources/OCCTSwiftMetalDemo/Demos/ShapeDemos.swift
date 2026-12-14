// ShapeDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Shape.md: primitives, sweeps, booleans, modifications, transforms, conversion,
// meshing and edge discretisation. The file imports on that page are in ExchangeDemos.

import OCCTSwift

@MainActor
enum ShapeDemos {
    static let all: [Demo] = [
        Demo(.shape, "primitives", "Primitives", primitives),
        Demo(.shape, "partialPrimitives", "Partial Primitives", partialPrimitives),
        Demo(.shape, "sweeps", "Sweep, Extrude, Revolve", sweeps),
        Demo(.shape, "loft", "Loft Through Profiles", loft),
        Demo(.shape, "booleans", "Booleans", booleans),
        Demo(.shape, "booleanOptions", "Boolean Glue and Fuzzy", booleanOptions),
        Demo(.shape, "filletChamfer", "Fillet and Chamfer", filletChamfer),
        Demo(.shape, "shellOffset", "Shell, Hollow, Offset", shellOffset),
        Demo(.shape, "transforms", "Transforms", transforms),
        Demo(.shape, "conversion", "Compound and Conversion", conversion),
        Demo(.shape, "meshing", "Meshing", meshing),
        Demo(.shape, "edges", "Edge Discretisation", edges),
    ]

    /// Every primitive factory on the page, in a row per kind.
    private static func primitives(_ s: DemoScene) throws {
        let z = SIMD3<Double>(0, 0, 1)
        let tilted = SIMD3<Double>(1, 0, 1)
        let boxes = [
            Shape.box(width: 2, height: 2, depth: 2),
            Shape.box(origin: SIMD3(3, -1, -1), width: 2, height: 2, depth: 2),
            Shape.box(at: SIMD3(7, -1, -1), direction: tilted, width: 2, height: 2, depth: 2),
        ]
        let cylinders = [
            Shape.cylinder(radius: 1, height: 2),
            Shape.cylinder(at: SIMD2(4, 0), bottomZ: 0, radius: 1, height: 2),
            Shape.cylinder(at: SIMD3(8, 0, 0), direction: tilted, radius: 1, height: 2),
        ]
        let spheres = [
            Shape.sphere(radius: 1),
            Shape.sphere(center: SIMD3(4, 0, 0), radius: 1),
            Shape.sphere(at: SIMD3(8, 0, 0), direction: tilted, radius: 1),
        ]
        let cones = [
            Shape.cone(bottomRadius: 1, topRadius: 0.3, height: 2),
            Shape.cone(at: SIMD3(4, 0, 0), direction: z, bottomRadius: 1, topRadius: 0, height: 2),
        ]
        let tori = [
            Shape.torus(majorRadius: 1, minorRadius: 0.3),
            Shape.torus(at: SIMD3(4, 0, 0), direction: tilted, majorRadius: 1, minorRadius: 0.3),
        ]
        var total = 0.0
        var count = 0
        for (row, shapes) in [boxes, cylinders, spheres, cones + tori].enumerated() {
            for (i, shape) in shapes.enumerated() {
                let solid = try s.require(shape, "primitive \(row).\(i)")
                total += try s.require(solid.volume, "volume of primitive \(row).\(i)")
                // The last row holds cones then tori; the tori go to the right of the cones.
                let shift = row == 3 && i >= cones.count ? 8.0 : 0
                try s.add(solid, Paint.series(count), at: SIMD3(shift, Double(row) * -4, 0))
                count += 1
            }
        }
        s.note("\(count) primitives, total volume \(s.num(total, "total volume"))")
    }

    /// The angular and latitude-limited forms of the round primitives.
    private static func partialPrimitives(_ s: DemoScene) throws {
        let z = SIMD3<Double>(0, 0, 1)
        let shapes: [Shape?] = [
            Shape.cylinder(radius: 1.2, height: 2, angle: .pi * 1.5),
            Shape.cylinder(
                at: SIMD3(3.5, 0, 0), direction: z, radius: 1.2, height: 2, angle: .pi / 2),
            Shape.sphere(radius: 1.2, angle: .pi * 1.5)?.translated(by: SIMD3(7, 0, 0)),
            Shape.sphere(at: SIMD3(10.5, 0, 0), direction: z, radius: 1.2, angle: .pi),
            Shape.sphere(
                at: SIMD3(14, 0, 0), direction: z, radius: 1.2, angle1: -.pi / 6, angle2: .pi / 3),
            Shape.cone(
                at: SIMD3(0, 4, 0), direction: z, bottomRadius: 1.2, topRadius: 0.4, height: 2,
                angle: .pi * 1.5),
            Shape.torus(
                at: SIMD3(3.5, 4, 0), direction: z, majorRadius: 1.2, minorRadius: 0.35,
                angle: .pi * 1.5),
            Shape.torus(
                at: SIMD3(7, 4, 0), direction: z, majorRadius: 1.2, minorRadius: 0.35,
                angle1: 0, angle2: .pi),
            Shape.toolSweep(
                radius: 0.5, height: 1.5, from: SIMD3(10, 4, 0), to: SIMD3(13, 5, 0)),
        ]
        for (i, shape) in shapes.enumerated() {
            try s.add(shape, Paint.series(i), "partial primitive \(i)")
        }
        s.note("Angular segments of cylinder, sphere, cone and torus, and a tool sweep")
    }

    /// Sweep a profile along a path, extrude, and revolve.
    private static func sweeps(_ s: DemoScene) throws {
        // The section sits at the start of the path, facing along its tangent.
        let profile = try s.require(
            Wire.circle(origin: SIMD3(3, 0, 0), normal: SIMD3(0, 1, 0), radius: 0.3),
            "circle profile")
        let path = try s.require(
            Wire.arc(center: .zero, radius: 3, startAngle: 0, endAngle: .pi * 0.75),
            "arc path")
        let pipe = try s.require(Shape.sweep(profile: profile, along: path), "sweep")
        try s.add(pipe, Paint.blue)
        try s.add(path, Paint.yellow, "path")

        let outline = try s.require(
            Wire.polygon([SIMD2(0, 0), SIMD2(2, 0), SIMD2(2, 1), SIMD2(1, 2), SIMD2(0, 2)]),
            "outline")
        let prism = try s.require(
            Shape.extrude(profile: outline, direction: SIMD3(0, 0, 1), length: 2), "extrude")
        try s.add(prism, Paint.orange, at: SIMD3(6, 0, 0))

        let section = try s.require(
            Wire.polygon3D([SIMD3(1, 0, 0), SIMD3(2, 0, 0), SIMD3(2, 0, 2), SIMD3(1.4, 0, 2)]),
            "revolve section")
        let turned = try s.require(
            Shape.revolve(
                profile: section, axisOrigin: .zero, axisDirection: SIMD3(0, 0, 1),
                angle: .pi * 1.5),
            "revolve")
        try s.add(turned, Paint.green, at: SIMD3(12, 0, 0))

        // The instance forms: extrude or revolve any shape, not only a wire profile.
        let disc = try s.require(
            Wire.circle(radius: 0.4).flatMap(Shape.fromWire), "disc")
        try s.add(disc.extruded(by: SIMD3(0.5, 0.5, 1.5)), Paint.purple, at: SIMD3(0, 4, 0))
        let ring = try s.require(disc.translated(by: SIMD3(1.5, 0, 0)), "offset circle")
        try s.add(
            ring.revolved(axisOrigin: .zero, axisDirection: SIMD3(0, 1, 0)), Paint.cyan,
            at: SIMD3(6, 4, 0))
        try s.add(
            ring.revolved(axisOrigin: .zero, axisDirection: SIMD3(0, 1, 0), angle: .pi),
            Paint.magenta, at: SIMD3(12, 4, 0))
        let infinite = disc.extrudedInfinite(direction: SIMD3(0, 0, 1), infinite: false)
        s.expect(infinite != nil, "a semi-infinite extrusion")
        // A wire profile sweeps to an open shell (no end caps), so it has an area and no volume.
        s.expect(pipe.shapeType == .shell, "the swept wire to be a shell")
        s.note(
            "sweep, extrude, revolve, extruded(by:), revolved; pipe shell area "
                + s.num(pipe.surfaceArea, "pipe area"))
    }

    /// Smooth and ruled lofts, with point ends.
    private static func loft(_ s: DemoScene) throws {
        let profiles = try [(1.5, 0.0), (0.6, 2.0), (1.2, 4.0)].map { radius, z in
            try s.require(Wire.circle(origin: SIMD3(0, 0, z), radius: radius), "profile")
        }
        let smooth = try s.require(Shape.loft(profiles: profiles), "smooth loft")
        try s.add(smooth, Paint.blue)
        let ruled = try s.require(
            Shape.loft(profiles: profiles, solid: true, ruled: true), "ruled loft")
        try s.add(ruled, Paint.orange, at: SIMD3(5, 0, 0))
        let pointed = try s.require(
            Shape.loft(
                profiles: Array(profiles.prefix(2)), solid: true, ruled: false,
                firstVertex: SIMD3(0, 0, -1.5), lastVertex: SIMD3(0, 0, 3.5)),
            "loft with end vertices")
        try s.add(pointed, Paint.green, at: SIMD3(10, 0, 0))
        for wire in profiles { try s.add(wire, Paint.yellow) }
        s.note(
            "Smooth \(s.num(smooth.volume, "smooth volume")), ruled "
                + "\(s.num(ruled.volume, "ruled volume")), pointed "
                + "\(s.num(pointed.volume, "pointed volume"))")
    }

    /// Union, subtraction and intersection of a box and a sphere.
    private static func booleans(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 2, height: 2, depth: 2), "box")
        let ball = try s.require(Shape.sphere(center: SIMD3(1, 1, 1), radius: 1.2), "sphere")
        let union = try s.require(box.union(ball), "union")
        let difference = try s.require(box.subtracting(ball), "subtraction")
        let common = try s.require(box.intersection(ball), "intersection")
        try s.add(union, Paint.blue)
        try s.add(difference, Paint.orange, at: SIMD3(5, 0, 0))
        try s.add(common, Paint.green, at: SIMD3(10, 0, 0))
        let a = try s.require(box.volume, "box volume")
        let u = try s.require(union.volume, "union volume")
        let d = try s.require(difference.volume, "difference volume")
        let c = try s.require(common.volume, "common volume")
        s.expect(abs(d + c - a) < 1e-3, "difference plus intersection to equal the box")
        s.expect(u > a, "the union to be larger than the box")
        s.note("union \(s.num(u, "union")), box - sphere \(s.num(d, "cut")), common "
            + s.num(c, "common"))
    }

    /// The glue and fuzzy options, and the outcome form that says why nothing came back.
    private static func booleanOptions(_ s: DemoScene) throws {
        let left = try s.require(Shape.box(width: 2, height: 2, depth: 2), "left box")
        let right = try s.require(left.translated(by: SIMD3(2, 0, 0)), "right box")
        let glued = try s.require(left.union(right, glue: .full), "glued union")
        try s.add(glued, Paint.blue)

        let nearly = try s.require(left.translated(by: SIMD3(2 + 1e-4, 0, 0)), "gapped box")
        let fuzzy = try s.require(left.union(nearly, fuzzyValue: 1e-3), "fuzzy union")
        try s.add(fuzzy, Paint.green, at: SIMD3(0, 4, 0))

        let ball = try s.require(Shape.sphere(radius: 1.25), "sphere")
        var outcomes: [String] = []
        for (i, outcome) in [
            left.unionOutcome(ball), left.subtractionOutcome(ball),
            left.intersectionOutcome(ball),
        ].enumerated() {
            guard case .success(let shape) = outcome else {
                s.expect(false, "boolean outcome \(i) to succeed, got \(outcome)")
                continue
            }
            try s.add(shape, Paint.series(i + 3), at: SIMD3(Double(i) * 4, 8, 0))
            outcomes.append(s.num(shape.volume, "outcome volume"))
        }
        s.note(
            "glue=.full, fuzzyValue=1e-3 across a 1e-4 gap, outcome volumes "
                + outcomes.joined(separator: ", ")
                + "; default timeout \(s.num(Shape.defaultBooleanTimeout, "timeout", digits: 0)) s")
    }

    /// Constant fillet, equal chamfer, and the two asymmetric chamfers.
    private static func filletChamfer(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 3, height: 3, depth: 3), "box")
        try s.add(box.filleted(radius: 0.5), Paint.blue)
        try s.add(box.chamfered(distance: 0.5), Paint.orange, at: SIMD3(5, 0, 0))
        let twoDistances = try s.require(
            box.chamferedTwoDistances([(edgeIndex: 0, faceIndex: 0, dist1: 0.4, dist2: 1.2)]),
            "two-distance chamfer")
        try s.add(twoDistances, Paint.green, at: SIMD3(10, 0, 0))
        let angled = try s.require(
            box.chamferedDistAngle(
                [(edgeIndex: 0, faceIndex: 0, distance: 0.8, angleDegrees: 30)]),
            "distance-angle chamfer")
        try s.add(angled, Paint.purple, at: SIMD3(15, 0, 0))
        s.note(
            "fillet r0.5, chamfer 0.5, chamfer 0.4 x 1.2 (volume "
                + "\(s.num(twoDistances.volume, "chamfer volume"))), chamfer 0.8 at 30 deg "
                + "(volume \(s.num(angled.volume, "chamfer volume")))")
    }

    /// Thickening, hollowing with openings, and offsets.
    private static func shellOffset(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 3, height: 3, depth: 3), "box")
        let hollow = try s.require(
            box.hollowed(removingFaces: [5], thickness: 0.25), "hollowed box")
        try s.add(hollow, Paint.blue)

        let face = try s.require(box.faces().first.flatMap(Shape.fromFace), "one face")
        // A positive thickness gives a reversed solid, which has no volume.
        let thick = try s.require(face.shelled(thickness: -0.4), "thickened face")
        try s.add(thick, Paint.orange, at: SIMD3(5, 0, 0))

        try s.add(box.offset(by: 0.4), Paint.green, at: SIMD3(11, 0, 0))
        let sharp = try s.require(
            box.offset(by: 0.4, joinType: .intersection), "intersection-join offset")
        try s.add(sharp, Paint.purple, at: SIMD3(17, 0, 0))
        s.note(
            "hollowed \(s.num(hollow.volume, "hollow volume")), thickened face "
                + "\(s.num(thick.volume, "thickened volume")), sharp offset "
                + s.num(sharp.volume, "offset volume"))
    }

    /// Translate, rotate, scale and mirror one L-shaped part.
    private static func transforms(_ s: DemoScene) throws {
        let outline = try s.require(
            Wire.polygon([
                SIMD2(0, 0), SIMD2(2, 0), SIMD2(2, 0.6), SIMD2(0.6, 0.6), SIMD2(0.6, 2),
                SIMD2(0, 2),
            ]), "L outline")
        let part = try s.require(
            Shape.extrude(profile: outline, direction: SIMD3(0, 0, 1), length: 0.6), "L part")
        try s.add(part, Paint.grey)
        try s.add(part.translated(by: SIMD3(4, 0, 0)), Paint.blue)
        try s.add(part.rotated(axis: SIMD3(0, 0, 1), angle: .pi / 2), Paint.orange)
        try s.add(part.scaled(by: 1.5), Paint.green, at: SIMD3(8, 0, 0))
        try s.add(
            part.mirrored(planeNormal: SIMD3(0, 1, 0), planeOrigin: SIMD3(0, -1, 0)),
            Paint.purple)
        s.note("original (grey), translated, rotated 90 deg, scaled 1.5, mirrored in y = -1")
    }

    /// A compound, and wrapping a wire, an edge and a face as shapes.
    private static func conversion(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 2, height: 2, depth: 2), "box")
        let ball = try s.require(Shape.sphere(center: SIMD3(3, 0, 0), radius: 1), "sphere")
        let compound = try s.require(Shape.compound([box, ball]), "compound")
        try s.add(compound, Paint.blue)

        let wire = try s.require(Wire.circle(radius: 1.5), "circle")
        try s.add(Shape.fromWire(wire), Paint.yellow, at: SIMD3(0, 4, 0), "wire shape")
        let edge = try s.require(box.edges().first, "edge")
        try s.add(Shape.fromEdge(edge), Paint.red, at: SIMD3(4, 4, 0), "edge shape")
        let face = try s.require(box.faces().first, "face")
        try s.add(Shape.fromFace(face), Paint.green, at: SIMD3(7, 4, 0), "face shape")

        let healed = try s.require(compound.healed(), "healed compound")
        s.expect(compound.isValid && healed.isValid, "the compound to be valid before and after")
        s.note("compound of 2 solids; wire, edge and face wrapped as shapes; healed and valid")
    }

    /// The same torus at three tessellations, drawn as triangles.
    private static func meshing(_ s: DemoScene) throws {
        let torus = try s.require(Shape.torus(majorRadius: 2, minorRadius: 0.7), "torus")
        let coarse = try s.require(
            torus.mesh(linearDeflection: 0.4, angularDeflection: 1.0), "coarse mesh")
        try s.add(coarse, Paint.orange)

        var parameters = MeshParameters.default
        parameters.deflection = 0.01
        parameters.angle = 0.2
        let fine = try s.require(torus.mesh(parameters: parameters), "fine mesh")
        try s.add(fine, Paint.blue, at: SIMD3(6, 0, 0))

        // meshWithProgress attaches the triangulation to the shape and returns it.
        let meshed = try torus.meshWithProgress(linearDeflection: 0.1, angularDeflection: 0.5)
        try s.add(meshed, Paint.green, at: SIMD3(12, 0, 0))
        s.expect(fine.triangleCount > coarse.triangleCount, "the finer mesh to have more triangles")
        s.note("\(coarse.triangleCount) triangles coarse, \(fine.triangleCount) fine")
    }

    /// Edge polylines of a filleted part, one colour per edge.
    private static func edges(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 4, height: 4, depth: 2), "box")
        let part = try s.require(box.filleted(radius: 0.7), "fillet")
        let indexed = part.allEdgePolylinesIndexed(deflection: 0.01)
        s.expect(!indexed.isEmpty, "indexed polylines")
        for (i, entry) in indexed.enumerated() {
            try s.line(entry.points, Paint.series(i), "edge \(entry.edgeIndex)")
        }
        let first = try s.require(part.edgePolyline(at: 0, deflection: 0.01), "first edge")
        try s.points(first, Paint.white, "first edge points")
        let all = part.allEdgePolylines(deflection: 0.01)
        s.expect(all.count == indexed.count, "both polyline lists to have one entry per edge")
        s.note("\(all.count) edge polylines; edge 0 sampled at \(first.count) points")
    }
}
