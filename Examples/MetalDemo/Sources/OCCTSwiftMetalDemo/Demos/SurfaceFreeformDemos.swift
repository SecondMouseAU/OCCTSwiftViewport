// SurfaceFreeformDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Surface-Advanced.md and Surface-BSpline-Bezier.md: boundary fills, curve
// networks, plate surfaces, point-constrained construction and spline editing.

import Foundation
import OCCTSwift
import simd

@MainActor
enum SurfaceFreeformDemos {
    static let all: [Demo] = [
        Demo(.surfaceFreeform, "fills", "Boundary Fills", fills),
        Demo(.surfaceFreeform, "networks", "Curve Networks and Sections", networks),
        Demo(.surfaceFreeform, "plates", "Plate and NLPlate", plates),
        Demo(.surfaceFreeform, "construction", "Surfaces from Points and Equations", construction),
        Demo(.surfaceFreeform, "patches", "Knot Splitting and Bezier Patches", patches),
        Demo(.surfaceFreeform, "editing", "Bezier and B-Spline Editing", editing),
    ]

    private static let z = SIMD3<Double>(0, 0, 1)

    /// Four curves meeting at the corners of a square, bent out of plane.
    private static func boundary(_ s: DemoScene) throws -> [Curve3D] {
        func arc(_ a: SIMD3<Double>, _ m: SIMD3<Double>, _ b: SIMD3<Double>) throws -> Curve3D {
            try s.require(Curve3D.bezier(poles: [a, m, b]), "boundary curve")
        }
        let p00 = SIMD3<Double>(0, 0, 0), p10 = SIMD3<Double>(4, 0, 0)
        let p11 = SIMD3<Double>(4, 4, 0), p01 = SIMD3<Double>(0, 4, 0)
        return [
            try arc(p00, SIMD3(2, 0, 2), p10), try arc(p10, SIMD3(4, 2, -1), p11),
            try arc(p11, SIMD3(2, 4, 2), p01), try arc(p01, SIMD3(0, 2, -1), p00),
        ]
    }

    private static func fills(_ s: DemoScene) throws {
        let c = try boundary(s)
        func row(_ surface: Surface?, _ i: Int, _ j: Int, _ name: String) throws {
            try s.add(
                s.require(surface, name), Paint.series(i + j * 3),
                at: SIMD3(Double(i) * 6, Double(j) * 6, 0), name)
        }
        try row(Surface.bezierFill(c[0], c[1], c[2], c[3], style: .stretch), 0, 0, "4 stretch")
        try row(Surface.bezierFill(c[0], c[1], c[2], c[3], style: .coons), 1, 0, "4 coons")
        try row(Surface.bezierFill(c[0], c[1], c[2]), 2, 0, "3 curves")
        try row(Surface.bezierFill(c[0], c[2]), 3, 0, "2 curves")
        try row(
            Surface.bsplineFill(curve1: c[0], curve2: c[2], style: .coons), 0, 1, "spline 2")
        try row(
            Surface.bsplineFill(curves: (c[0], c[1], c[2], c[3]), style: .curved), 1, 1,
            "spline 4")
        try row(Surface.bezierFill(c[0], c[1], c[2], c[3], style: .curved), 2, 1, "4 curved")
        try row(
            Surface.bsplineFill(curve1: c[0], curve2: c[2], style: .stretch), 3, 1,
            "spline stretch")
        for curve in c { try s.add(curve, Paint.white, "boundary") }

        // The poles of a stretched patch from four rows of boundary points, as data.
        func side(_ from: SIMD3<Double>, _ to: SIMD3<Double>, lift: Double) -> [SIMD3<Double>] {
            (0..<4).map { i in
                let t = Double(i) / 3
                return from + (to - from) * t + SIMD3(0, 0, i == 1 || i == 2 ? lift : 0)
            }
        }
        let a = SIMD3(0.0, 12, 0), b = SIMD3(4.0, 12, 0)
        let d = SIMD3(0.0, 16, 0), e = SIMD3(4.0, 16, 0)
        let patch = try s.require(
            Surface.stretchFill(
                p1: side(a, b, lift: 1), p2: side(b, e, lift: 1.5), p3: side(d, e, lift: 1),
                p4: side(a, d, lift: 0.5)),
            "stretched poles")
        for v in 0..<patch.nbVPoles {
            let start = v * patch.nbUPoles
            try s.line(
                Array(patch.poles[start..<(start + patch.nbUPoles)]), Paint.yellow, "pole row")
        }
        s.note(
            "Bezier and B-spline fills of two, three and four boundary curves; stretched poles "
                + "\(patch.nbUPoles) x \(patch.nbVPoles), rational \(patch.isRational)")
    }

    private static func networks(_ s: DemoScene) throws {
        func curve(_ points: [SIMD3<Double>]) throws -> Curve3D {
            try s.require(Curve3D.interpolate(points: points), "network curve")
        }
        let profiles = try [0.0, 4, 8].map { y in
            try curve([SIMD3(0, y, 0), SIMD3(3, y, 2), SIMD3(6, y, 0)])
        }
        let guides = try [(0.0, 0.0), (3, 2), (6, 0)].map { x, h in
            try curve([SIMD3(x, 0, h), SIMD3(x, 4, h), SIMD3(x, 8, h)])
        }
        for c in profiles + guides { try s.add(c, Paint.white, "curve") }
        let gordon = try s.require(
            Surface.gordon(profiles: profiles, guides: guides), "Gordon surface")
        try s.add(gordon, Paint.blue, "Gordon surface")
        let report = Surface.gordonReport(profiles: profiles, guides: guides)
        let network = Surface.networkSurface(profiles: profiles, guides: guides)
        try s.add(network.surface, Paint.green, at: SIMD3(8, 0, 0), "network surface")

        let sections = try [1.0, 2.5, 1.5].enumerated().map { i, radius in
            try s.require(
                Curve3D.circle(center: SIMD3(20, 0, Double(i) * 3), normal: z, radius: radius),
                "section")
        }
        for c in sections { try s.add(c, Paint.white, "section") }
        let lofted = try s.require(
            Surface.nSections(curves: sections, params: [0, 1, 2]), "n-sections surface")
        try s.add(lofted, Paint.translucent(Paint.orange, 0.6), "n-sections")
        let info = try s.require(
            Surface.nSectionsInfo(curves: sections, params: [0, 1, 2]), "n-sections info")
        let generated = try s.require(
            Surface.generatedFromSections(curves: sections), "generated surface")
        try s.add(generated, Paint.purple, at: SIMD3(8, 0, 0), "generated")
        s.expect(report.surface != nil && network.status == .done, "both network builds")
        s.note(
            "Gordon \(report.status) (approximate \(report.isApproximate)), network "
                + "\(network.status); n-sections \(info.poleCount) poles, \(info.knotCount) "
                + "knots, degree \(info.degree)")
    }

    private static func plates(_ s: DemoScene) throws {
        var points: [SIMD3<Double>] = []
        for i in 0..<4 {
            for j in 0..<4 {
                points.append(
                    SIMD3(Double(i) * 2, Double(j) * 2, sin(Double(i)) * cos(Double(j))))
            }
        }
        let plate = try s.require(Surface.plateThrough(points), "plate surface")
        try s.add(plate, Paint.blue, "plate")
        try s.points(points, Paint.yellow, "plate points")

        let base = try s.require(
            Surface.plane(origin: SIMD3(10, 3, 0), normal: z)?
                .trimmed(u1: -3, u2: 3, v1: -3, v2: 3),
            "plane patch")
        let targets: [(uv: SIMD2<Double>, target: SIMD3<Double>)] = [
            (SIMD2(0, 0), SIMD3(10, 3, 2)), (SIMD2(-2, -2), SIMD3(8, 1, 0)),
            (SIMD2(2, 2), SIMD3(12, 5, 0)), (SIMD2(2, -2), SIMD3(12, 1, -1)),
        ]
        for target in targets { s.marker(target.target, Paint.red, radius: 0.18) }
        let pushed = try s.require(base.nlPlateDeformed(constraints: targets), "NLPlate G0")
        try s.add(pushed, Paint.green, "NLPlate G0")
        let stepped = try s.require(
            base.nlPlateDeformedIncremental(constraints: targets), "incremental NLPlate")
        try s.add(stepped, Paint.orange, at: SIMD3(8, 0, 0), "incremental")
        let slope = try s.require(
            base.nlPlateDerivative(constraints: targets, u: 0, v: 0), "derivative")

        // Higher orders pin derivatives too. Outside the constrained region such a plate
        // runs away, so each result is trimmed to the region the points span.
        let tangent = targets.map {
            (uv: $0.uv, target: $0.target, tangentU: SIMD3<Double>(1, 0, 0),
                tangentV: SIMD3<Double>(0, 1, 0))
        }
        let first = try s.require(
            base.nlPlateDeformedG1(constraints: tangent), "NLPlate G1")
        func within(_ surface: Surface) -> Surface? {
            surface.trimmed(u1: -2, u2: 2, v1: -2, v2: 2)
        }
        try s.add(within(first), Paint.purple, at: SIMD3(0, 8, 0), "NLPlate G1")
        let curved = tangent.map {
            (uv: $0.uv, target: $0.target, tangentU: $0.tangentU, tangentV: $0.tangentV,
                curvatureUU: SIMD3<Double>.zero, curvatureUV: SIMD3<Double>.zero,
                curvatureVV: SIMD3<Double>.zero)
        }
        let second = try s.require(base.nlPlateDeformedG2(constraints: curved), "NLPlate G2")
        try s.add(within(second), Paint.cyan, at: SIMD3(8, 8, 0), "NLPlate G2")
        let thirds = curved.map {
            (uv: $0.uv, target: $0.target, tangentU: $0.tangentU, tangentV: $0.tangentV,
                curvatureUU: $0.curvatureUU, curvatureUV: $0.curvatureUV,
                curvatureVV: $0.curvatureVV, d3UUU: SIMD3<Double>.zero,
                d3UUV: SIMD3<Double>.zero, d3UVV: SIMD3<Double>.zero, d3VVV: SIMD3<Double>.zero)
        }
        let third = try s.require(base.nlPlateDeformedG3(constraints: thirds), "NLPlate G3")
        for (name, deformed) in [("G1", first), ("G2", second), ("G3", third)] {
            let gap = simd_length(deformed.point(atU: 0, v: 0) - targets[0].target)
            s.expect(gap < 0.5, "\(name) to reach the centre target, \(s.num(gap, "gap")) off")
        }
        try s.add(within(third), Paint.magenta, at: SIMD3(16, 8, 0), "NLPlate G3")
        s.note(
            "a plate through \(points.count) points and NLPlate deformations of orders 0 to 3; "
                + "du at the centre \(s.num(simd_length(slope), "slope"))")
    }

    private static func construction(_ s: DemoScene) throws {
        let patch = (u1: -2.0, u2: 2.0, v1: -2.0, v2: 2.0)
        let planes: [(String, Surface?)] = [
            (
                "three points",
                Surface.planeFrom3Points(
                    p1: SIMD3(0, 0, 0), p2: SIMD3(2, 0, 1), p3: SIMD3(0, 2, 0))
            ),
            (
                "points",
                Surface.planeFromPoints(SIMD3(5, 0, 0), SIMD3(7, 0, 0), SIMD3(5, 2, 1))
            ),
            (
                "point and normal",
                Surface.planeFromPointNormal(point: SIMD3(10, 0, 0), normal: SIMD3(1, 0, 1))
            ),
            ("equation", Surface.planeFromEquation(a: 1, b: 1, c: 1, d: -15)),
        ]
        for (i, entry) in planes.enumerated() {
            let surface = try s.require(entry.1, "plane from \(entry.0)")
            try s.add(
                surface.trimmed(u1: patch.u1, u2: patch.u2, v1: patch.v1, v2: patch.v2),
                Paint.series(i), entry.0)
        }
        let cones: [(String, Surface?)] = [
            (
                "cone",
                Surface.conicalSurface(origin: SIMD3(0, 7, 0), semiAngle: 0.4, radius: 1)?
                    .trimmed(u1: 0, u2: 2 * .pi, v1: 0, v2: 3)
            ),
            (
                "cone by points",
                Surface.conicalSurface(
                    point1: SIMD3(5, 7, 0), point2: SIMD3(5, 7, 3), r1: 1.5, r2: 0.5)?
                    .trimmed(u1: 0, u2: 2 * .pi, v1: 0, v2: 3.2)
            ),
            (
                "cylinder",
                Surface.cylindricalSurface(origin: SIMD3(10, 7, 0), radius: 1)?
                    .trimmed(u1: 0, u2: 2 * .pi, v1: 0, v2: 3)
            ),
            (
                "cylinder by points",
                Surface.cylindricalSurface(
                    point1: SIMD3(15, 7, 0), point2: SIMD3(15, 7, 3), point3: SIMD3(16, 7, 0))?
                    .trimmed(u1: 0, u2: 2 * .pi, v1: 0, v2: 3)
            ),
            (
                "trimmed cone",
                Surface.trimmedCone(
                    point1: SIMD3(0, 13, 0), point2: SIMD3(0, 13, 3), r1: 1.5, r2: 0.5)
            ),
            (
                "trimmed cylinder",
                Surface.trimmedCylinder(origin: SIMD3(5, 13, 0), radius: 1, height: 3)
            ),
            (
                "cone from radii",
                Surface.coneFrom2PointsRadii(
                    p1: SIMD3(10, 13, 0), p2: SIMD3(10, 13, 3), radius1: 1.5, radius2: 0.3)?
                    .trimmed(u1: 0, u2: 2 * .pi, v1: 0, v2: 3.2)
            ),
            (
                "cylinder from 3",
                Surface.cylinderFrom3Points(
                    p1: SIMD3(15, 13, 0), p2: SIMD3(15, 13, 3), p3: SIMD3(16, 13, 0))?
                    .trimmed(u1: 0, u2: 2 * .pi, v1: 0, v2: 3)
            ),
        ]
        for (i, entry) in cones.enumerated() {
            try s.add(s.require(entry.1, entry.0), Paint.series(i + 4), entry.0)
        }
        let cloud: [SIMD3<Double>] = [
            SIMD3(20, 0, 0), SIMD3(23, 0, 0.2), SIMD3(23, 3, 0.1), SIMD3(20, 3, -0.2),
            SIMD3(21.5, 1.5, 0),
        ]
        try s.points(cloud, Paint.white, "cloud")
        let average = try s.require(Surface.averagePlane(points: cloud), "average plane")
        let text = try s.require(
            Surface.serializeSurfaces(try planes.map { try s.require($0.1, $0.0) }), "text")
        let restored = try s.require(Surface.deserializeSurfaces(text), "surfaces back")
        s.expect(average.isPlane && restored.count == planes.count, "a plane and a round trip")
        s.note(
            "\(planes.count) planes, \(cones.count) cones and cylinders, average plane normal "
                + "\(average.normal), \(restored.count) surfaces round-tripped")
    }

    private static func patches(_ s: DemoScene) throws {
        var poles: [[SIMD3<Double>]] = []
        for i in 0..<5 {
            poles.append(
                (0..<5).map { j in
                    SIMD3(Double(i) * 1.5, Double(j) * 1.5, sin(Double(i + j)) * 0.8)
                })
        }
        let surface = try s.require(
            Surface.bspline(
                poles: poles, knotsU: [0, 1, 2, 3], multiplicitiesU: [3, 1, 1, 3],
                knotsV: [0, 1, 2, 3], multiplicitiesV: [3, 1, 1, 3], degreeU: 2, degreeV: 2),
            "bspline")
        try s.add(surface, Paint.translucent(Paint.steel, 0.5), "surface")
        let split = surface.knotSplitting(uContinuity: .c2, vContinuity: .c2)
        let continuity = surface.splitByContinuity(criterion: 2)
        let bezier = surface.toBezierPatches()
        for (i, patch) in bezier.enumerated() {
            let lift = SIMD3(9, 0, Double(i % 2) * 0.4)
            try s.add(patch, Paint.series(i), at: lift, "Bezier patch")
        }
        let grid = try s.require(surface.toBezierPatchGrid(), "patch grid")
        let joined = try s.require(
            Surface.joinBezierPatches(grid.patches, rows: grid.uCount, cols: grid.vCount),
            "joined patches")
        try s.add(joined, Paint.green, at: SIMD3(18, 0, 0), "joined")
        let analytic = try s.require(
            Surface.plane(origin: SIMD3(0, 10, 0), normal: z)?
                .trimmed(u1: 0, u2: 3, v1: 0, v2: 3)?.toBSpline(),
            "a flat B-spline")
        let back = try s.require(analytic.convertToAnalytical(), "plane back")
        try s.add(back.surface.trimmed(u1: 0, u2: 3, v1: 0, v2: 3), Paint.yellow, "plane")
        s.note(
            "\(split.uSplitCount) x \(split.vSplitCount) knot splits, "
                + "\(continuity.uSplitCount) x \(continuity.vSplitCount) by continuity, "
                + "\(bezier.count) Bezier patches (\(grid.uCount) x \(grid.vCount)), analytic "
                + "gap \(s.num(back.gap, "gap", digits: 6))")
    }

    private static func editing(_ s: DemoScene) throws {
        var poles: [[SIMD3<Double>]] = []
        for i in 0..<3 {
            poles.append(
                (0..<3).map { j in
                    SIMD3(Double(i) * 2, Double(j) * 2, i == 1 && j == 1 ? 2 : 0)
                })
        }
        let bezier = try s.require(Surface.bezier(poles: poles), "bezier")
        try s.add(bezier, Paint.grey, "original")
        let column = (0..<bezier.bezierNbUPoles).map { SIMD3(Double($0) * 2, 6, 1) }
        let row = (0..<3).map { SIMD3(6, Double($0) * 2, 1) }
        var steps: [Bool] = []
        steps.append(bezier.bezierInsertPoleColAfter(3, poles: column))
        steps.append(bezier.bezierRemovePoleCol(4))
        // Index 1 is refused by OCCT's own InsertPole*Before, so these insert before 2.
        steps.append(bezier.bezierInsertPoleColBefore(2, poles: column))
        steps.append(bezier.bezierRemovePoleCol(2))
        steps.append(bezier.bezierInsertPoleRowAfter(3, poles: row))
        steps.append(bezier.bezierRemovePoleRow(4))
        steps.append(bezier.bezierInsertPoleRowBefore(2, poles: row))
        steps.append(bezier.bezierRemovePoleRow(2))
        steps.append(bezier.bezierIncreaseDegree(uDeg: 3, vDeg: 3))
        let moved = (0..<bezier.bezierNbUPoles).map { SIMD3(Double($0) * 4 / 3, 4, 2) }
        steps.append(bezier.bezierSetPoleCol(vIndex: 4, poles: moved))
        steps.append(
            bezier.bezierSetPoleColWeights(
                vIndex: 4, poles: moved, weights: [1, 2, 2, 1]))
        steps.append(bezier.bezierSetWeightCol(vIndex: 1, weights: [1, 1, 1, 1]))
        let first = (0..<bezier.bezierNbVPoles).map { SIMD3(0, Double($0) * 4 / 3, -1) }
        steps.append(bezier.bezierSetPoleRow(uIndex: 1, poles: first))
        steps.append(
            bezier.bezierSetPoleRowWeights(uIndex: 1, poles: first, weights: [1, 1, 1, 1]))
        steps.append(bezier.bezierSetWeightRow(uIndex: 2, weights: [1, 2, 2, 1]))
        try s.add(bezier, Paint.blue, at: SIMD3(8, 0, 0), "edited")
        steps.append(bezier.bezierUReverse())
        steps.append(bezier.bezierVReverse())
        try s.points(bezier.bezierPoles.map { $0 + SIMD3(8, 0, 0) }, Paint.yellow, "poles")
        try s.add(bezier.bezierUIso(u: 0.5), Paint.red, "u iso")
        try s.add(bezier.bezierVIso(v: 0.5), Paint.green, "v iso")

        let properties = bezier.bezierProperties
        s.expect(
            properties.setPole(uIndex: 1, vIndex: 1, point: SIMD3(-1, -1, 0)),
            "a pole moved through the properties")
        s.note(
            "properties: \(properties.nbUPoles) x \(properties.nbVPoles) poles, degree "
                + "\(properties.uDegree) x \(properties.vDegree)")
        try offsets(s, of: bezier)

        var net: [[SIMD3<Double>]] = []
        for i in 0..<5 {
            net.append(
                (0..<4).map { j in
                    SIMD3(Double(i) * 1.5, 10 + Double(j) * 2, cos(Double(i)) * 0.8)
                })
        }
        let spline = try s.require(
            Surface.bspline(
                poles: net, knotsU: [0, 1, 2, 3], multiplicitiesU: [3, 1, 1, 3],
                knotsV: [0, 1, 2], multiplicitiesV: [3, 1, 3], degreeU: 2, degreeV: 2),
            "bspline")
        try s.add(spline, Paint.translucent(Paint.orange, 0.6), "B-spline")
        try s.points(spline.bsplinePoles, Paint.white, radius: 0.06, "control points")
        let u = spline.bsplineLocateU(u: 1.5, paramTol: 1e-9)
        let v = spline.bsplineLocateV(v: 0.5, paramTol: 1e-9)
        let at = spline.bsplineLocalD0(
            u: 1.5, v: 0.5, fromUK1: u.i1, toUK2: u.i2, fromVK1: v.i1, toVK2: v.i2)
        let d1 = spline.bsplineLocalD1(
            u: 1.5, v: 0.5, fromUK1: u.i1, toUK2: u.i2, fromVK1: v.i1, toVK2: v.i2)
        let d2 = spline.bsplineLocalD2(
            u: 1.5, v: 0.5, fromUK1: u.i1, toUK2: u.i2, fromVK1: v.i1, toVK2: v.i2)
        let d3 = spline.bsplineLocalD3(
            u: 1.5, v: 0.5, fromUK1: u.i1, toUK2: u.i2, fromVK1: v.i1, toVK2: v.i2)
        let dn = spline.bsplineLocalDN(
            u: 1.5, v: 0.5, fromUK1: u.i1, toUK2: u.i2, fromVK1: v.i1, toVK2: v.i2, nu: 1, nv: 0)
        let local = spline.bsplineLocalValue(
            u: 1.5, v: 0.5, fromUK1: u.i1, toUK2: u.i2, fromVK1: v.i1, toVK2: v.i2)
        s.marker(at, Paint.red, radius: 0.18)
        try s.arrow(at, at + d1.d1u, Paint.red)
        try s.arrow(at, at + d1.d1v, Paint.green)
        try s.arrow(at, at + d2.d2u, Paint.magenta)
        try s.add(spline.bsplineUIso(u: 1.5), Paint.red, "u iso")
        try s.add(spline.bsplineVIso(v: 0.5), Paint.green, "v iso")
        let bounds = spline.bsplineBounds
        var pu = 7.5, pv = -3.0
        let normalised = spline.bsplinePeriodicNormalization(u: &pu, v: &pv)
        let reversed = spline.bsplineUReverse() && spline.bsplineVReverse()
        let failed = steps.indices.filter { !steps[$0] }
        s.expect(failed.isEmpty, "every edit, not \(failed)")
        s.expect(
            steps.allSatisfy { $0 } && simd_length(at - local) < 1e-9
                && simd_length(dn - d1.d1u) < 1e-9 && simd_length(d3.point - at) < 1e-9 && reversed,
            "every edit and local evaluation")
        let knots =
            "knots \(spline.bsplineUKnot(index: 1)) \(spline.bsplineVKnot(index: 1)), "
            + "multiplicities \(spline.bsplineUMultiplicities) \(spline.bsplineVMultiplicities) "
            + "(\(spline.bsplineUMultiplicity(index: 1)), \(spline.bsplineVMultiplicity(index: 1)))"
        let shape =
            "distributions \(spline.bsplineUKnotDistribution) \(spline.bsplineVKnotDistribution), "
            + "closed \(spline.bsplineIsUClosed) \(spline.bsplineIsVClosed), bounds "
            + "\(bounds.u1)...\(bounds.u2) \(bounds.v1)...\(bounds.v2), normalised \(normalised)"
        let kind =
            "bezier \(bezier.bezierUDegree) x \(bezier.bezierVDegree), closed "
            + "\(bezier.bezierIsUClosed) \(bezier.bezierIsVClosed), periodic "
            + "\(bezier.bezierIsUPeriodic) \(bezier.bezierIsVPeriodic), continuity "
            + "\(bezier.bezierContinuity), C2 \(bezier.bezierIsCNu(2)) \(bezier.bezierIsCNv(2)), "
            + "weights \(bezier.bezierWeights?.count ?? 0), bounds \(bezier.bezierBounds.u2)"
        s.note("\(steps.count) edits; \(knots); \(shape); \(kind)")
    }

    /// An offset surface, a reversed one and the faces they bound.
    private static func offsets(_ s: DemoScene, of base: Surface) throws {
        let offset = try s.require(base.offset(distance: 1), "offset surface")
        let basis = try s.require(offset.offsetBasis, "basis surface")
        offset.setOffsetValue(1.5)
        let face = try s.require(offset.toFace(), "face of the offset")
        try s.add(face, Paint.translucent(Paint.purple, 0.6), at: SIMD3(8, -8, 0), "offset face")
        let bounds = basis.domain
        let quarter = try s.require(
            basis.toFace(
                uRange: bounds.uMin...(bounds.uMin + bounds.uMax) / 2,
                vRange: bounds.vMin...(bounds.vMin + bounds.vMax) / 2),
            "quarter face")
        try s.add(quarter, Paint.orange, at: SIMD3(8, -8, 0), "quarter face")
        let flipped = try s.require(basis.uReversed(), "reversed surface")
        try s.add(flipped, Paint.cyan, at: SIMD3(0, -8, 0), uLines: 6, vLines: 6, "reversed")
        s.note(
            "offset \(s.num(offset.offsetValue, "offset")); u 0.25 reversed is "
                + "\(s.num(basis.uReversedParameter(0.25), "parameter"))")
    }
}
