import Foundation
import Testing

@testable import OCCTSwiftViewport

/// Holds the rows `replace` copies whole to the per-cell rule they stand in for.
///
/// `replace` copies a row whole when every height in it is finite (#331).
@Suite("Heightfield.replace: rows copied whole (#331)")
struct HeightfieldReplaceFastPathTests {

    /// What the per-cell loop of #298 leaves behind, kept beside the field.
    private struct Model {
        let width: Int
        let height: Int
        var heights: [Float]
        var lo: Float
        var hi: Float
        var emptyCount: Int
        var boundsBumps = 0
        var presenceRegions: [HeightfieldRegion] = []

        init(width: Int, height: Int, heights: [Float]) {
            self.width = width
            self.height = height
            self.heights = heights
            let finite = heights.filter(\.isFinite)
            lo = finite.min() ?? .infinity
            hi = finite.max() ?? -.infinity
            emptyCount = heights.count - finite.count
        }

        mutating func replace(_ region: HeightfieldRegion, _ values: [Float]) {
            guard let clipped = region.clamped(toWidth: width, height: height) else { return }
            let wasAllEmpty = emptyCount == heights.count
            var newLo = lo
            var newHi = hi
            var changesPresence = false
            for row in 0..<clipped.height {
                for column in 0..<clipped.width {
                    let v =
                        values[
                            (clipped.y - region.y + row) * region.width
                                + (clipped.x - region.x + column)]
                    let index = (clipped.y + row) * width + clipped.x + column
                    if v.isFinite != heights[index].isFinite {
                        changesPresence = true
                        emptyCount += v.isFinite ? -1 : 1
                    }
                    heights[index] = v
                    if v.isFinite {
                        newLo = min(newLo, v)
                        newHi = max(newHi, v)
                    }
                }
            }
            if newLo < lo || newHi > hi || wasAllEmpty != (emptyCount == heights.count) {
                boundsBumps += 1
            }
            lo = newLo
            hi = newHi
            if changesPresence { presenceRegions.append(clipped) }
        }
    }

    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    private static let notFinite: [Float] = [
        Heightfield.emptyHeight, .infinity, -.infinity, .nan, .signalingNaN,
    ]

    @Test("The range of a run of heights, and nil when one is not finite")
    func finiteRange() {
        var generator = Generator(state: 7)
        for count in [0, 1, 2, 15, 16, 17, 31, 32, 33, 130] {
            let values = (0..<count).map { _ in Float.random(in: -50...50, using: &generator) }
            let range = values.withUnsafeBufferPointer {
                Heightfield.finiteRange(
                    $0.baseAddress ?? UnsafePointer(bitPattern: 16)!, count: count)
            }
            #expect(range?.lo == (values.min() ?? .infinity), "lo of \(count)")
            #expect(range?.hi == (values.max() ?? -.infinity), "hi of \(count)")
            for index in 0..<count {
                for bad in Self.notFinite {
                    var holed = values
                    holed[index] = bad
                    let found = holed.withUnsafeBufferPointer {
                        Heightfield.finiteRange($0.baseAddress!, count: count)
                    }
                    #expect(found == nil, "\(bad) at \(index) of \(count)")
                }
            }
        }
    }

    @Test("A zero of either sign and the largest heights count as finite")
    func finiteRangeEdgeValues() {
        let values: [Float] = [
            -0.0, 0, .greatestFiniteMagnitude, -.greatestFiniteMagnitude, .leastNonzeroMagnitude,
            -0.0, -0.0, -0.0, -0.0, -0.0, -0.0, -0.0, -0.0, -0.0, -0.0, -0.0, -0.0, 3,
        ]
        let range = values.withUnsafeBufferPointer {
            Heightfield.finiteRange($0.baseAddress!, count: values.count)
        }
        #expect(range?.lo == -.greatestFiniteMagnitude)
        #expect(range?.hi == .greatestFiniteMagnitude)
    }

    @Test("A row copied whole takes its attributes and ids with it, clipped as the heights are")
    func attributesAndIDsFollow() throws {
        let field = try Heightfield(
            width: 40, height: 4, heights: [Float](repeating: 1, count: 160),
            ids: [UInt32](repeating: 0, count: 160))
        let region = HeightfieldRegion(x: 30, y: 1, width: 20, height: 2)
        field.replace(
            region: region, heights: (0..<40).map { Float($0) },
            attributes: (0..<40).map { UInt8($0) }, ids: (0..<40).map { UInt32($0 + 100) })
        for row in 0..<2 {
            for column in 0..<10 {
                let cell = try #require(field.sample(x: 30 + column, y: 1 + row))
                let index = row * 20 + column
                #expect(cell.height == Float(index))
                #expect(cell.attribute == UInt8(index))
                #expect(cell.id == UInt32(index + 100))
            }
        }
        #expect(try #require(field.sample(x: 29, y: 1)).height == 1)
        #expect(field.heightRange == 0...29)
    }

    @Test(
        "Random edits leave the heights, range, empty count, bounds and presence log of the per-cell rule",
        arguments: [false, true])
    func matchesThePerCellRule(startsWithEmptyCells: Bool) throws {
        var generator = Generator(state: startsWithEmptyCells ? 11 : 3)
        let width = 70
        let height = 40
        var initial = (0..<(width * height)).map { _ in
            Float.random(in: 0...10, using: &generator)
        }
        if startsWithEmptyCells {
            for _ in 0..<40 {
                initial[Int.random(in: 0..<initial.count, using: &generator)] =
                    Self.notFinite.randomElement(using: &generator)!
            }
        }
        let field = try Heightfield(width: width, height: height, heights: initial)
        var model = Model(width: width, height: height, heights: initial)
        var seen = field.version
        var bounds = field.boundsVersion

        for step in 0..<400 {
            // Widths on both sides of the 16-value stride, and regions that reach past the field.
            let regionWidth = [1, 5, 15, 16, 17, 32, 33, 50, 70].randomElement(using: &generator)!
            let regionHeight = Int.random(in: 1...6, using: &generator)
            let region = HeightfieldRegion(
                x: Int.random(in: -8..<width, using: &generator),
                y: Int.random(in: -2..<height, using: &generator),
                width: regionWidth, height: regionHeight)
            var values = (0..<region.cellCount).map { _ in
                Float.random(in: -20...30, using: &generator)
            }
            // A third of the edits are all finite, a third empty a few cells, a third a whole row.
            // A field that starts whole stays whole for its first 150 edits, so the path that
            // never reads the old heights is run many times, not once.
            switch !startsWithEmptyCells && step < 150 ? 0 : step % 3 {
            case 1:
                for _ in 0..<3 {
                    values[Int.random(in: 0..<values.count, using: &generator)] =
                        Self.notFinite.randomElement(using: &generator)!
                }
            case 2:
                let row = Int.random(in: 0..<regionHeight, using: &generator)
                for column in 0..<regionWidth {
                    values[row * regionWidth + column] = Heightfield.emptyHeight
                }
            default: break
            }

            let presenceBefore = model.presenceRegions.count
            let bumpsBefore = model.boundsBumps
            field.replace(region: region, heights: values)
            model.replace(region, values)

            let changes = field.changes(since: seen)
            seen = changes.version
            #expect(changes.emptyCount == model.emptyCount, "empty count at step \(step)")
            #expect(
                changes.presenceRegions == Array(model.presenceRegions[presenceBefore...]),
                "presence log at step \(step)")
            #expect(
                (field.boundsVersion != bounds) == (model.boundsBumps != bumpsBefore),
                "bounds version at step \(step)")
            bounds = field.boundsVersion
            if model.lo <= model.hi {
                #expect(field.heightRange == model.lo...model.hi, "range at step \(step)")
            }
        }

        for y in 0..<height {
            for x in 0..<width {
                let expected = model.heights[y * width + x]
                let found = try #require(field.sample(x: x, y: y)).height
                #expect(
                    found.bitPattern == expected.bitPattern
                        || (found.isNaN && expected.isNaN), "height at \(x), \(y)")
            }
        }
    }
}
