// GPropsDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/GProps.md and Matrix.md: mass properties of part of an analytic surface, and
// of the solid it sweeps, with the matrix of inertia they come with.

import Foundation
import OCCTSwift
import simd

@MainActor
enum GPropsDemos {
    static let all: [Demo] = [
        Demo(.shapeMeasurement, "patches", "Properties of Surface Patches", patches)
    ]

    private static func patches(_ s: DemoScene) throws {
        let z = SIMD3<Double>(0, 0, 1)
        let x = SIMD3<Double>(1, 0, 0)
        func frame(_ i: Int) -> GProps.Frame {
            GProps.Frame(
                origin: SIMD3(Double(i % 2) * 9, Double(i / 2) * 9, 0), axis: z, xDirection: x)
        }
        // Each patch twice: the surface to draw, and OCCT's closed form over the same ranges.
        let turn = 1.5 * Double.pi
        let patches: [(String, Surface?, ClosedRange<Double>, ClosedRange<Double>, GProps?)] = [
            (
                "cylinder", Surface.cylinder(origin: frame(0).origin, axis: z, radius: 3),
                0...turn, 0...5,
                GProps.cylinder(
                    .surface, frame: frame(0), radius: 3, alpha1: 0, alpha2: turn, z1: 0, z2: 5)
            ),
            (
                "cone",
                Surface.cone(origin: frame(1).origin, axis: z, radius: 3, semiAngle: -.pi / 8),
                0...turn, 0...5,
                GProps.cone(
                    .surface, frame: frame(1), semiAngle: -.pi / 8, refRadius: 3, alpha1: 0,
                    alpha2: turn, z1: 0, z2: 5)
            ),
            (
                "sphere", Surface.sphere(center: frame(2).origin, radius: 3), 0...turn,
                -.pi / 6 ... .pi / 3,
                GProps.sphere(
                    .surface, frame: frame(2), radius: 3, teta1: 0, teta2: turn, alpha1: -.pi / 6,
                    alpha2: .pi / 3)
            ),
            (
                "torus",
                Surface.torus(
                    origin: frame(3).origin, axis: z, majorRadius: 3, minorRadius: 1),
                0...turn, 0 ... .pi,
                GProps.torus(
                    .surface, frame: frame(3), majorRadius: 3, minorRadius: 1, teta1: 0,
                    teta2: turn, alpha1: 0, alpha2: .pi)
            ),
        ]

        var lines: [String] = []
        for (i, patch) in patches.enumerated() {
            let surface = try s.require(patch.1, patch.0)
            let face = try s.require(
                Shape.face(from: surface, uRange: patch.2, vRange: patch.3), "\(patch.0) face")
            try s.add(face, Paint.translucent(Paint.series(i), 0.6), patch.0)
            let props = try s.require(patch.4, "\(patch.0) properties")
            let area = try s.require(face.surfaceArea, "area of the \(patch.0)")
            s.expect(abs(props.mass - area) < 1e-2 * area, "the \(patch.0) mass to be its area")
            let centre = props.centreOfMass
            s.marker(centre, Paint.white, radius: 0.35)
            let principal = try s.require(props.principalProperties, "principal properties")
            for axis in [principal.firstAxis, principal.secondAxis, principal.thirdAxis] {
                try s.arrow(centre, centre + axis * 2.5, Paint.yellow)
            }
            lines.append(
                "\(patch.0) area \(s.num(props.mass, "mass")), symmetry axis "
                    + "\(principal.hasSymmetryAxis)")
        }

        // The quarter cylinder wall and the wedge it bounds, composed into one system.
        let wall = try s.require(patches[0].4, "wall")
        let wedge = try s.require(
            GProps.cylinder(
                .volume, frame: frame(0), radius: 3, alpha1: 0, alpha2: turn, z1: 0, z2: 5),
            "wedge")
        let inertia: Matrix3x3D = wall.matrixOfInertia
        let origin = frame(0).origin
        let moment = try s.require(wall.momentOfInertia(about: origin, direction: z), "moment")
        let gyration = try s.require(wall.radiusOfGyration(about: origin, direction: z), "radius")
        let symmetry = try s.require(wall.symmetry(tolerance: 1e-6), "symmetry")
        let moments = wall.staticMoments
        let alone = wall.mass
        s.expect(wall.add(wedge, density: 2), "the wedge added")
        s.note(
            lines.joined(separator: ", ")
                + "; cylinder wall moment \(s.num(moment, "moment")), radius of gyration "
                + "\(s.num(gyration, "gyration")), inertia determinant "
                + "\(s.num(inertia.determinant, "determinant")), static moment z "
                + "\(s.num(moments.z, "static moment")), symmetry point \(symmetry.hasPoint); "
                + "mass \(s.num(alone, "mass")) becomes \(s.num(wall.mass, "mass")) with the "
                + "wedge at density 2")
    }
}
