// DrawingRender.swift
// OCCTSwiftMetalDemo
//
// Draws an OCCTSwift Drawing into the XY plane: its projected edges, dimensions and
// annotations. Labels are not drawn, the headless renderer has no text.

import Foundation
import OCCTSwift
import simd

extension DemoScene {
    /// The visible edges solid, the hidden ones grey, the outlines in the same colour.
    func add(
        drawing: Drawing, _ color: SIMD4<Float>, at offset: SIMD2<Double> = .zero,
        scale: Double = 1, _ what: String
    ) throws {
        let move = SIMD3(offset.x, offset.y, 0)
        var drawn = 0
        for (type, paint) in [
            (Drawing.EdgeType.visible, color), (.outline, color), (.hidden, Paint.grey),
        ] {
            guard let edges = drawing.edges(ofType: type) else { continue }
            let lines = edges.allEdgePolylines(deflection: 0.02).map { polyline in
                polyline.map { $0 * scale + move }
            }
            if lines.isEmpty { continue }
            try self.lines(lines, paint, what)
            drawn += lines.count
        }
        expect(drawn > 0, "projected edges of \(what)")
        for dimension in drawing.dimensions {
            try add(dimension: dimension, at: offset, scale: scale)
        }
        for annotation in drawing.annotations {
            try add(annotation: annotation, at: offset, scale: scale)
        }
    }

    func add(
        dimension: DrawingDimension, _ color: SIMD4<Float> = Paint.yellow,
        at offset: SIMD2<Double> = .zero, scale: Double = 1
    ) throws {
        func draw(_ points: [SIMD2<Double>]) throws {
            try outline(
                points.map { $0 * scale + offset }, color, z: 0, closed: false)
        }
        switch dimension {
        case .linear(let d):
            let along = simd_normalize(d.to - d.from)
            let across = SIMD2(-along.y, along.x) * d.offset
            try draw([d.from, d.from + across * 1.1])
            try draw([d.to, d.to + across * 1.1])
            try draw([d.from + across, d.to + across])
            let head = min(2, simd_length(d.to - d.from) * 0.15)
            let side = SIMD2(-along.y, along.x) * (head * 0.35)
            try draw([
                d.from + across + along * head + side, d.from + across,
                d.from + across + along * head - side,
            ])
            try draw([
                d.to + across - along * head + side, d.to + across,
                d.to + across - along * head - side,
            ])
        case .radial(let d), .diameter(let d):
            let direction = SIMD2(cos(d.leaderAngle), sin(d.leaderAngle))
            let start: SIMD2<Double>
            if case .diameter = dimension {
                start = d.centre - direction * d.radius
            } else {
                start = d.centre
            }
            let end = d.centre + direction * d.radius
            try draw([start, end, end + direction * 4, end + direction * 4 + SIMD2(4, 0)])
        case .angular(let d):
            let first = atan2(d.ray1.y - d.vertex.y, d.ray1.x - d.vertex.x)
            var sweep = atan2(d.ray2.y - d.vertex.y, d.ray2.x - d.vertex.x) - first
            if sweep > .pi { sweep -= 2 * .pi }
            if sweep < -.pi { sweep += 2 * .pi }
            try draw([d.ray1, d.vertex, d.ray2])
            try draw(
                (0...24).map { i in
                    let angle = first + sweep * Double(i) / 24
                    return d.vertex + SIMD2(cos(angle), sin(angle)) * d.arcRadius
                })
        case .ordinate(let d):
            for feature in d.features {
                try draw([d.origin, SIMD2(feature.position.x, d.origin.y), feature.position])
            }
        }
    }

    func add(
        annotation: DrawingAnnotation, _ color: SIMD4<Float> = Paint.cyan,
        at offset: SIMD2<Double> = .zero, scale: Double = 1
    ) throws {
        func draw(_ points: [SIMD2<Double>], closed: Bool = false) throws {
            try outline(
                points.map { $0 * scale + offset }, color, z: 0, closed: closed)
        }
        func circle(_ centre: SIMD2<Double>, _ radius: Double, from: Double, to: Double) throws {
            try draw(
                (0...32).map { i in
                    let angle = from + (to - from) * Double(i) / 32
                    return centre + SIMD2(cos(angle), sin(angle)) * radius
                })
        }
        switch annotation {
        case .centreline(let line):
            try draw([line.from, line.to])
        case .centermark(let mark):
            try draw([mark.centre - SIMD2(mark.extent, 0), mark.centre + SIMD2(mark.extent, 0)])
            try draw([mark.centre - SIMD2(0, mark.extent), mark.centre + SIMD2(0, mark.extent)])
        case .textLabel(let label):
            // A box the size the text would take.
            let size = SIMD2(Double(label.text.count) * label.height * 0.6, label.height)
            try draw(
                [
                    label.position, label.position + SIMD2(size.x, 0), label.position + size,
                    label.position + SIMD2(0, size.y),
                ], closed: true)
        case .hatch(let hatch):
            try draw(hatch.boundary, closed: true)
            let segments = HatchPattern.generate(
                boundary: hatch.boundary,
                direction: SIMD2(cos(hatch.angle), sin(hatch.angle)), spacing: hatch.spacing,
                islands: hatch.islands)
            for segment in segments { try draw([segment.start, segment.end]) }
        case .cuttingPlaneLine(let plane):
            try draw([plane.traceStart, plane.traceEnd])
            for end in [plane.traceStart, plane.traceEnd] {
                try draw([end, end + plane.arrowDirection * 6])
            }
        case .balloon(let balloon):
            try circle(balloon.centre, balloon.radius, from: 0, to: 2 * .pi)
            if let target = balloon.leaderTo { try draw([balloon.centre, target]) }
        case .arc(let arc):
            try circle(arc.centre, arc.radius, from: arc.startAngle, to: arc.endAngle)
        }
    }
}
