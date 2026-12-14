// DXFReadBack.swift
// OCCTSwiftMetalDemo
//
// OCCTSwift writes DXF but does not read it, so the demos read the entities back here to
// show what is really in the file.

import Foundation
import simd

struct DXFReadBack {
    /// Lines, polylines, circles and arcs as point runs, in drawing units.
    var paths: [[SIMD2<Double>]] = []
    var texts: [(position: SIMD2<Double>, height: Double, text: String)] = []

    init(url: URL) throws {
        // Empty value lines are kept, or every later code and value would swap.
        let rows = try String(contentsOf: url, encoding: .utf8)
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var pairs: [(code: Int, value: String)] = []
        var index = 0
        while index + 1 < rows.count {
            if let code = Int(rows[index]) { pairs.append((code, rows[index + 1])) }
            index += 2
        }
        var start = 0
        while start < pairs.count {
            var end = start + 1
            while end < pairs.count, pairs[end].code != 0 { end += 1 }
            if pairs[start].code == 0 {
                add(pairs[start].value, Array(pairs[(start + 1)..<end]))
            }
            start = end
        }
    }

    private mutating func add(_ type: String, _ fields: [(code: Int, value: String)]) {
        func number(_ code: Int) -> Double {
            fields.first { $0.code == code }.flatMap { Double($0.value) } ?? 0
        }
        func arc(_ from: Double, _ to: Double) -> [SIMD2<Double>] {
            let centre = SIMD2(number(10), number(20))
            let radius = number(40)
            return (0...48).map { i in
                let angle = from + (to - from) * Double(i) / 48
                return centre + SIMD2(cos(angle), sin(angle)) * radius
            }
        }
        switch type {
        case "LINE":
            paths.append([SIMD2(number(10), number(20)), SIMD2(number(11), number(21))])
        case "LWPOLYLINE":
            let xs = fields.filter { $0.code == 10 }.compactMap { Double($0.value) }
            let ys = fields.filter { $0.code == 20 }.compactMap { Double($0.value) }
            var points = zip(xs, ys).map { SIMD2($0, $1) }
            if number(70) == 1, let first = points.first { points.append(first) }
            if points.count > 1 { paths.append(points) }
        case "CIRCLE":
            paths.append(arc(0, 2 * .pi))
        case "ARC":
            let from = number(50) * .pi / 180
            var to = number(51) * .pi / 180
            if to <= from { to += 2 * .pi }
            paths.append(arc(from, to))
        case "TEXT":
            texts.append(
                (
                    SIMD2(number(10), number(20)), number(40),
                    fields.first { $0.code == 1 }?.value ?? ""
                ))
        default:
            break
        }
    }
}
