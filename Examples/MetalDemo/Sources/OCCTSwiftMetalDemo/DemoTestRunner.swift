// DemoTestRunner.swift
// OCCTSwiftMetalDemo
//
// Runs every demo headlessly and fails the ones that show nothing.
//
// Launch flags:
//   --test-all-demos       Run every demo once.
//   --render               Also render each demo offscreen and require visible pixels.
//   --only TEXT            Run only the demos whose id contains TEXT.
//   --snapshots DIR        Also write each demo's picture to DIR as a PNG, to look at.
//   --list-demos           Print each demo's area and title, then exit.
//   --iterations N         Run the set N times, logging RSS between runs. N >= 3 surfaces leaks.
//   --baseline-check PATH  Fail a demo that takes more than 2x its time in the JSON at PATH.
//   --write-baseline PATH  Write the current timings to PATH.

import CoreGraphics
import Darwin
import Foundation
import ImageIO
import OCCTSwiftViewport
import UniformTypeIdentifiers
import simd

/// What makes one demo run a failure.
@MainActor
enum DemoValidator {
    /// A coordinate further from the origin than this is a sentinel, not geometry.
    private static let coordinateLimit: Float = 1e5

    /// Every problem with a run; empty when the demo drew something sensible and said what.
    static func problems(in run: DemoRun) -> [String] {
        var problems = run.failures
        if run.bodies.isEmpty { problems.append("no bodies") }

        var seen: Set<String> = []
        var low = SIMD3<Float>(repeating: .infinity)
        var high = SIMD3<Float>(repeating: -.infinity)
        for body in run.bodies {
            if !seen.insert(body.id).inserted { problems.append("duplicate body id \(body.id)") }
            guard hasGeometry(body) else {
                problems.append("\(body.id) has no geometry")
                continue
            }
            if !hasUsableCoordinates(body) {
                problems.append("\(body.id) has a coordinate that is not finite or is beyond 1e5")
            }
            if let box = body.boundingBox?.transformed(by: body.transform) {
                low = simd_min(low, box.min)
                high = simd_max(high, box.max)
            }
        }
        if !run.bodies.isEmpty && !(simd_length(high - low) > 1e-3) {
            problems.append("the scene has no extent")
        }

        if run.notes.isEmpty { problems.append("no summary") }
        if let bad = run.summary.range(
            of: #"(?i)(?<![a-z])(nan|inf)(?![a-z])|e\+[1-9][0-9]|10000000000"#,
            options: .regularExpression)
        {
            problems.append("summary reports \(run.summary[bad])")
        }
        return problems
    }

    private static func hasGeometry(_ body: ViewportBody) -> Bool {
        if !body.indices.isEmpty && (!body.vertexData.isEmpty || body.usesDirectMesh) {
            return true
        }
        if body.edges.contains(where: { $0.count >= 2 }) || !body.arcs.isEmpty { return true }
        return body.primitiveKind == .point && !body.vertices.isEmpty
    }

    private static func hasUsableCoordinates(_ body: ViewportBody) -> Bool {
        func usable(_ value: Float) -> Bool { value.isFinite && abs(value) <= coordinateLimit }
        func usable(_ point: SIMD3<Float>) -> Bool {
            usable(point.x) && usable(point.y) && usable(point.z)
        }
        let columns = body.transform.columns
        return body.vertexData.allSatisfy(usable) && body.meshPositions.allSatisfy(usable)
            && body.edges.allSatisfy { $0.allSatisfy(usable) }
            && body.vertices.allSatisfy(usable)
            && body.arcs.allSatisfy {
                usable($0.center) && usable($0.radius) && usable($0.xAxis) && usable($0.yAxis)
                    && usable($0.startAngle) && usable($0.endAngle)
            }
            && [columns.0, columns.1, columns.2, columns.3].allSatisfy {
                usable($0.x) && usable($0.y) && usable($0.z) && usable($0.w)
            }
    }

    // MARK: - Render check

    private static let side = 256
    /// Fewer lit pixels than this (of 65,536) counts as showing nothing.
    static let minimumPixels = 120

    /// A run framed as the app frames it, on black, with no grid and no axes.
    static func picture(_ run: DemoRun, side: Int, renderer: OffscreenRenderer) -> CGImage? {
        guard
            let camera = run.view.cameraState().fit(to: run.bodies, aspectRatio: 1)
        else { return nil }
        let options = OffscreenRenderOptions(
            width: side, height: side, cameraState: camera,
            backgroundColor: SIMD4<Float>(0, 0, 0, 1), darkModeBackgroundColor: nil,
            showGrid: false, showAxes: false)
        return renderer.render(bodies: run.bodies, options: options)
    }

    /// Writes the run's picture as a PNG, and returns whether it did.
    static func snapshot(_ run: DemoRun, to url: URL, renderer: OffscreenRenderer) -> Bool {
        guard let image = picture(run, side: 800, renderer: renderer),
            let file = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(file, image, nil)
        return CGImageDestinationFinalize(file)
    }

    /// The number of pixels a run lights, or nil when the render failed.
    static func litPixels(_ run: DemoRun, renderer: OffscreenRenderer) -> Int? {
        guard let image = picture(run, side: side, renderer: renderer) else { return nil }

        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                    bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }

        var lit = 0
        for i in stride(from: 0, to: pixels.count, by: 4)
        where pixels[i] > 16 || pixels[i + 1] > 16 || pixels[i + 2] > 16 {
            lit += 1
        }
        return lit
    }
}

/// Runs all demos and reports results.
@MainActor
enum DemoTestRunner {
    /// Per-run configuration parsed from the command line.
    struct RunOptions {
        var render = false
        var iterations = 1
        var only: String?
        /// Directory to write one PNG per demo into.
        var snapshotsURL: URL?
        /// Multiplier on baseline timings before a demo counts as regressed.
        var regressionThreshold = 2.0
        var baselineURL: URL?
        var writeBaselineURL: URL?

        static func fromCommandLine() -> RunOptions {
            let args = ProcessInfo.processInfo.arguments
            func value(after flag: String) -> String? {
                guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
                return args[i + 1]
            }
            var options = RunOptions()
            options.render = args.contains("--render")
            options.only = value(after: "--only")
            options.snapshotsURL = value(after: "--snapshots").map(URL.init(fileURLWithPath:))
            if let n = value(after: "--iterations").flatMap(Int.init), n >= 1 {
                options.iterations = n
            }
            options.baselineURL = value(after: "--baseline-check").map(URL.init(fileURLWithPath:))
            options.writeBaselineURL =
                value(after: "--write-baseline").map(URL.init(fileURLWithPath:))
            return options
        }
    }

    /// Prints every demo grouped by area, in sidebar order.
    static func list() {
        for area in DemoArea.allCases {
            let demos = DemoCatalog.demos(in: area)
            guard !demos.isEmpty else { continue }
            print("\(area.title): \(demos.map(\.title).joined(separator: "; "))")
        }
        print("\(DemoCatalog.all.count) demos")
    }

    /// Resident-set size in bytes, or 0 when it cannot be read.
    private static func processRSS() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer -> kern_return_t in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.resident_size : 0
    }

    private static func formatRSS(_ bytes: UInt64) -> String {
        String(format: "%.1f MB", Double(bytes) / 1_048_576)
    }

    /// Runs the demos and returns the number of passing and failing runs.
    static func runAll() -> (passed: Int, failed: Int) {
        let options = RunOptions.fromCommandLine()
        var demos = DemoCatalog.all
        if let only = options.only { demos = demos.filter { $0.id.contains(only) } }

        var passed = 0
        var failed = 0

        let ids = DemoCatalog.all.map(\.id)
        if Set(ids).count != ids.count {
            print("❌ the catalog has two demos with the same id")
            failed += 1
        }
        if demos.isEmpty {
            print("❌ no demo matches")
            failed += 1
        }

        let wantsPictures = options.render || options.snapshotsURL != nil
        let renderer: OffscreenRenderer? = wantsPictures ? OffscreenRenderer() : nil
        if wantsPictures && renderer == nil {
            print("❌ pictures requested but OffscreenRenderer could not be created")
            failed += 1
        }
        if let directory = options.snapshotsURL {
            try? FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
        }

        var baseline: [String: Double] = [:]
        if let url = options.baselineURL {
            if let data = try? Data(contentsOf: url),
                let decoded = try? JSONDecoder().decode([String: Double].self, from: data)
            {
                baseline = decoded
            } else {
                print("⚠️  baseline file is missing or unreadable; timing checks skipped")
            }
        }

        var timings: [String: Double] = [:]
        var renderFailures = 0
        var regressions = 0
        let initialRSS = processRSS()
        print("\(demos.count) demos x \(options.iterations)")

        for iteration in 1...options.iterations {
            for (index, demo) in demos.enumerated() {
                autoreleasepool {
                    let start = CFAbsoluteTimeGetCurrent()
                    let run = demo.run()
                    let elapsed = CFAbsoluteTimeGetCurrent() - start
                    timings[demo.id, default: 0] += elapsed

                    var problems = DemoValidator.problems(in: run)
                    var lit = ""
                    if let renderer, let directory = options.snapshotsURL {
                        let file = directory.appendingPathComponent(
                            demo.id.replacingOccurrences(of: "/", with: "-") + ".png")
                        if !DemoValidator.snapshot(run, to: file, renderer: renderer) {
                            problems.append("snapshot failed")
                        }
                    }
                    if options.render, let renderer, !run.bodies.isEmpty {
                        let count = DemoValidator.litPixels(run, renderer: renderer)
                        lit = count.map { ", \($0) px" } ?? ""
                        if (count ?? 0) < DemoValidator.minimumPixels {
                            problems.append(
                                count.map { "only \($0) pixels drawn" } ?? "render failed")
                            renderFailures += 1
                        }
                    }
                    if let expected = baseline[demo.id], expected > 0.05,
                        elapsed > expected * options.regressionThreshold
                    {
                        problems.append(
                            String(format: "took %.2fs, baseline %.2fs", elapsed, expected))
                        regressions += 1
                    }

                    if problems.isEmpty { passed += 1 } else { failed += 1 }
                    let time = String(format: "%.2fs", elapsed)
                    print(
                        "\(problems.isEmpty ? "✅" : "❌") [\(index + 1)/\(demos.count)] \(demo.id)"
                            + ", \(run.bodies.count) bodies, \(time)\(lit)")
                    if !run.summary.isEmpty { print("   └─ \(run.summary.prefix(200))") }
                    for problem in problems { print("   !! \(problem)") }
                    fflush(stdout)
                }
            }
            if options.iterations > 1 {
                print("── iteration \(iteration): RSS \(formatRSS(processRSS()))")
            }
        }

        if let url = options.writeBaselineURL {
            let averaged = timings.mapValues { $0 / Double(options.iterations) }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            do {
                try encoder.encode(averaged).write(to: url)
                print("Wrote baseline (\(averaged.count) entries) to \(url.path)")
            } catch {
                print("⚠️  Failed to write baseline to \(url.path): \(error)")
            }
        }

        print("════════════════════════════════════════════════════════════════")
        print("  RESULTS: \(passed) passed, \(failed) failed")
        if options.render { print("  Render failures: \(renderFailures)") }
        if !baseline.isEmpty {
            print("  Timing regressions: \(regressions)")
            // A baseline of other ids checks nothing, so say how much of the run it covers.
            let missing = demos.filter { baseline[$0.id] == nil }.count
            if missing > 0 { print("  Demos not in the baseline: \(missing)") }
        }
        if options.iterations > 1 {
            print("  RSS: \(formatRSS(initialRSS)) at start, \(formatRSS(processRSS())) at end")
        }
        print("════════════════════════════════════════════════════════════════")
        fflush(stdout)
        return (passed, failed)
    }
}
