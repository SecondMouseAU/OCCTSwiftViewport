// SheetMetalThreadDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/SheetMetal.md and ThreadFeatures.md: flanges joined by bends, and threads
// cut from a thread specification.

import Foundation
import OCCTSwift
import simd

@MainActor
enum SheetMetalThreadDemos {
    static let all: [Demo] = [
        Demo(.sheetMetalThreads, "bracket", "Sheet Metal Bracket", bracket),
        Demo(.sheetMetalThreads, "threads", "Threaded Shaft and Hole", threads),
        Demo(.sheetMetalThreads, "profiles", "Thread Profiles", view: .top, profiles),
    ]

    private static func bracket(_ s: DemoScene) throws {
        let foot = SheetMetal.Flange(
            id: "foot", profile: [SIMD2(10, 0), SIMD2(35, 0), SIMD2(35, 30), SIMD2(10, 30)],
            origin: .zero, normal: SIMD3(0, 0, -1), uAxis: SIMD3(0, 1, 0), vAxis: SIMD3(1, 0, 0))
        let web = SheetMetal.Flange(
            id: "web", profile: [SIMD2(0, 0), SIMD2(20, 0), SIMD2(20, 45), SIMD2(0, 45)],
            origin: SIMD3(30, 0, 0), normal: SIMD3(-1, 0, 0), uAxis: SIMD3(0, 0, 1),
            vAxis: SIMD3(0, 1, 0))
        let part = try SheetMetal.Builder(thickness: 2).build(
            flanges: [foot, web], bends: [SheetMetal.Bend(from: "web", to: "foot", radius: 3)])
        s.expect(part.isValid, "a valid bracket")
        try s.add(part, Paint.steel, "bracket")
        // The flat flanges the bracket was described by.
        for flange in [foot, web] {
            let corners = flange.profile.map {
                flange.origin + flange.uAxis * $0.x + flange.vAxis * $0.y
            }
            try s.line(
                (corners + [corners[0]]).map { $0 + SIMD3(0, 55, 0) }, Paint.yellow,
                "flange \(flange.id)")
        }
        // A description that cannot be built says why.
        var refusal = "none"
        do {
            _ = try SheetMetal.Builder(thickness: 2).build(flanges: [foot, foot])
        } catch let error as SheetMetal.BuildError {
            refusal = error.description
        }
        s.expect(refusal != "none", "duplicate flange identifiers refused")
        s.note(
            "volume \(s.num(part.volume, "volume")), \(part.faces().count) faces; refused: "
                + refusal)
    }

    private static func threads(_ s: DemoScene) throws {
        let spec = try s.require(ThreadSpec.parse("M10x1.5"), "parsed specification")
        let rod = try s.require(Shape.cylinder(radius: 5, height: 16), "rod")
        let shaft = try s.require(
            rod.threadedShaft(
                axisOrigin: .zero, axisDirection: SIMD3(0, 0, 1), spec: spec, length: 14),
            "threaded shaft")
        try s.add(shaft, Paint.brass, deflection: 0.02, "threaded shaft")

        let plate = try s.require(
            Shape.box(origin: SIMD3(-8, -8, 0), width: 16, height: 16, depth: 8), "plate")
        let bore = try s.require(
            Shape.cylinder(radius: spec.minorDiameter / 2, height: 24)?.translated(
                by: SIMD3(0, 0, -8)), "bore")
        let drilled = try s.require(plate.subtracting(bore), "drilled plate")
        let tapped = try s.require(
            drilled.threadedHole(
                axisOrigin: SIMD3(0, 0, 8), axisDirection: SIMD3(0, 0, -1), spec: spec, depth: 8),
            "tapped hole")
        // Halved, so the thread inside shows.
        let half = try s.require(
            tapped.subtracting(
                try s.require(
                    Shape.box(origin: SIMD3(-20, -20, -2), width: 40, height: 20, depth: 14),
                    "cutting block")), "sectioned plate")
        try s.add(half, Paint.steel, at: SIMD3(20, 0, 0), deflection: 0.02, "tapped hole")

        // How the groove leaves the rod at the end of the threaded length.
        let runouts: [RunoutStyle] = [.none, .filleted(radius: 0.4), .tapered(turns: 1)]
        for (i, runout) in runouts.enumerated() {
            try s.add(
                rod.threadedShaft(
                    axisOrigin: .zero, axisDirection: SIMD3(0, 0, 1), spec: spec, length: 9,
                    runout: runout),
                Paint.series(i), at: SIMD3(Double(i) * 13, -18, 0), deflection: 0.02,
                "runout \(i)")
        }

        s.note(
            "\(spec.form) \(spec.nominalDiameter) x \(spec.pitch): minor "
                + "\(s.num(spec.minorDiameter, "minor")), depth \(s.num(spec.cutDepth, "cut")) of "
                + "\(s.num(spec.theoreticalDepth, "theoretical")), crest flat "
                + "\(s.num(spec.crestFlat, "crest")), root flat \(s.num(spec.rootFlat, "root"))")
    }

    private static func profiles(_ s: DemoScene) throws {
        let custom = try s.require(
            ThreadProfile(vertices: [
                .init(axial: 0, depth: 0), .init(axial: 0.2, depth: 1), .init(axial: 0.4, depth: 1),
                .init(axial: 0.7, depth: 0), .init(axial: 1, depth: 0),
            ]), "custom profile")
        let named: [(String, ThreadProfile)] = [
            ("ISO", ThreadProfile.iso60V()), ("Whitworth", .whitworth55), ("ACME", .acme29),
            ("trapezoidal", .trapezoidalMetric30), ("square", .square),
            ("buttress", .buttress), ("knuckle", .knuckle), ("custom", custom),
        ]
        for (i, entry) in named.enumerated() {
            // Three pitches of the profile, depth drawn downwards.
            var points: [SIMD2<Double>] = []
            for turn in 0..<3 {
                points += entry.1.vertices.map {
                    SIMD2(($0.axial + Double(turn)) * 2, -$0.depth * 1.2 - Double(i) * 2.2)
                }
            }
            try s.outline(points, Paint.series(i), closed: false)
        }
        let own = ThreadSpec(
            customProfile: custom, nominalDiameter: 12, pitch: 2, cutDepth: 0.8)
        let form = ThreadSpec(form: .acme, nominalDiameter: 20, pitch: 4)
        let forms: [ThreadForm] = [.iso68, .whitworth, .trapezoidal, .square, .buttress]
        let minors = forms.map {
            let spec = ThreadSpec(form: $0, nominalDiameter: 20, pitch: 4)
            return "\($0) \(s.num(spec.minorDiameter, "minor"))"
        }
        s.note(
            "\(named.map(\.0).joined(separator: ", ")); custom spec minor "
                + "\(s.num(own.minorDiameter, "minor")), ACME minor "
                + "\(s.num(form.minorDiameter, "minor")) with a half flank of "
                + "\(s.num(form.halfFlankAngle, "flank")); minor diameters "
                + minors.joined(separator: ", "))
    }
}
