// BundleLookupTests.swift
// OCCTSwiftViewport Tests
//
// #276: `OffscreenRenderer()` and `ViewportRenderer.init(controller:bodies:)` are failable, but
// they reached the module's resource bundle through SwiftPM's generated `Bundle.module`, whose
// accessor ends in `fatalError` when the bundle is missing. A host copied away from its build
// directory died on its first renderer instead of getting `nil`. These tests run a real host,
// `BundleLookupProbe`, from directories with and without the bundle, because the failure ends the
// process and cannot be observed in the test's own.

import Foundation
import Metal
import Testing

@testable import OCCTSwiftViewport

/// Runs `body` in a fresh directory, which is removed when it returns.
private func withTemporaryDirectory<T>(_ body: (URL) throws -> T) throws -> T {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("BundleLookupTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    return try body(directory)
}

// MARK: - The lookup

@Suite("Module resource bundle lookup")
struct ModuleResourceBundleTests {

    private func makeBundleDirectory(named name: String, in directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent(name + ".bundle"),
            withIntermediateDirectories: true)
    }

    /// `url` with symlinks resolved, so `/var` and `/private/var` compare equal.
    private func resolved(_ url: URL) -> String {
        url.resolvingSymlinksInPath().path
    }

    @Test("A directory that holds the bundle yields it")
    func findsBundle() throws {
        try withTemporaryDirectory { directory in
            try makeBundleDirectory(named: "Demo", in: directory)
            let bundle = ModuleResourceBundle.locate(in: [directory], name: "Demo")
            #expect(bundle.map { resolved($0.bundleURL) } == resolved(directory) + "/Demo.bundle")
        }
    }

    @Test("Empty entries and directories without the bundle are skipped; the first hit wins")
    func skipsToFirstHit() throws {
        try withTemporaryDirectory { root in
            let empty = root.appendingPathComponent("empty")
            let first = root.appendingPathComponent("first")
            let second = root.appendingPathComponent("second")
            for directory in [empty, first, second] {
                try FileManager.default.createDirectory(
                    at: directory, withIntermediateDirectories: true)
            }
            try makeBundleDirectory(named: "Demo", in: first)
            try makeBundleDirectory(named: "Demo", in: second)
            let missing = root.appendingPathComponent("does-not-exist")

            let bundle = ModuleResourceBundle.locate(
                in: [nil, missing, empty, first, second], name: "Demo")
            #expect(bundle.map { resolved($0.bundleURL) } == resolved(first) + "/Demo.bundle")
        }
    }

    @Test("No directory holding the bundle gives nil, not a crash")
    func missingBundleIsNil() throws {
        try withTemporaryDirectory { directory in
            #expect(ModuleResourceBundle.locate(in: [], name: "Demo") == nil)
            #expect(ModuleResourceBundle.locate(in: [nil], name: "Demo") == nil)
            #expect(ModuleResourceBundle.locate(in: [directory], name: "Demo") == nil)
        }
    }

    @Test("A bundle of another name is not taken for the module's")
    func otherNameIsNotMatched() throws {
        try withTemporaryDirectory { directory in
            try makeBundleDirectory(named: "Other", in: directory)
            #expect(ModuleResourceBundle.locate(in: [directory], name: "Demo") == nil)
        }
    }

    /// A macOS bundle shaped like an app: `resourceURL` is `Contents/Resources`.
    private func makeAppShapedBundle(named name: String, in directory: URL) throws -> Bundle {
        let url = directory.appendingPathComponent(name)
        try FileManager.default.createDirectory(
            at: url.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": "com.occtswift.bundle-lookup-test.\(UUID().uuidString)",
            "CFBundlePackageType": "APPL",
        ]
        try (info as NSDictionary).write(to: url.appendingPathComponent("Contents/Info.plist"))
        return try #require(Bundle(url: url))
    }

    @Test("The search is the accessor's: app resources, this image, the main bundle, then beside")
    func searchOrder() throws {
        try withTemporaryDirectory { directory in
            let main = try makeAppShapedBundle(named: "Main.app", in: directory)
            let own = try makeAppShapedBundle(named: "Own.framework", in: directory)

            let directories = ModuleResourceBundle.searchDirectories(
                environment: [:], main: main, own: own
            ).map { $0.map(resolved) }
            #expect(
                directories == [
                    resolved(main.bundleURL) + "/Contents/Resources",
                    resolved(own.bundleURL) + "/Contents/Resources",
                    resolved(main.bundleURL),
                    resolved(directory),
                ])
        }
    }

    @Test("A module linked into the host adds no directory beside its own bundle")
    func linkedModuleSearchOrder() throws {
        try withTemporaryDirectory { directory in
            let main = try makeAppShapedBundle(named: "Main.app", in: directory)
            let directories = ModuleResourceBundle.searchDirectories(
                environment: [:], main: main, own: main)
            #expect(directories.count == 3)
            #expect(directories.last.flatMap { $0 }.map(resolved) == resolved(main.bundleURL))
        }
    }

    @Test("In a debug build the PACKAGE_RESOURCE_BUNDLE_PATH directory is searched first")
    func environmentOverride() throws {
        let main = Bundle.main
        #if DEBUG
            let withPath = ModuleResourceBundle.searchDirectories(
                environment: ["PACKAGE_RESOURCE_BUNDLE_PATH": "/tmp/path-dir"], main: main,
                own: main)
            #expect(withPath.count == 4)
            #expect(withPath.first??.path == "/tmp/path-dir")

            let withURL = ModuleResourceBundle.searchDirectories(
                environment: ["PACKAGE_RESOURCE_BUNDLE_URL": "/tmp/url-dir"], main: main,
                own: main)
            #expect(withURL.first??.path == "/tmp/url-dir")

            let both = ModuleResourceBundle.searchDirectories(
                environment: [
                    "PACKAGE_RESOURCE_BUNDLE_PATH": "/tmp/path-dir",
                    "PACKAGE_RESOURCE_BUNDLE_URL": "/tmp/url-dir",
                ], main: main, own: main)
            #expect(both.first??.path == "/tmp/path-dir")
        #else
            let directories = ModuleResourceBundle.searchDirectories(
                environment: ["PACKAGE_RESOURCE_BUNDLE_PATH": "/tmp/path-dir"], main: main,
                own: main)
            #expect(directories.count == 3, "A release build does not read the override")
        #endif
    }

    @Test("The bundle SwiftPM built is found under the name the generated accessor uses")
    func findsTheBuiltBundle() throws {
        let bundle = try #require(
            ModuleResourceBundle.locate(),
            "The module's resource bundle is beside the test, so the lookup must find it")
        #expect(bundle.bundleURL.lastPathComponent == ModuleResourceBundle.name + ".bundle")
        // The accessor is only safe to touch now that the bundle is known to exist.
        #expect(
            resolved(bundle.bundleURL) == resolved(Bundle.module.bundleURL),
            "The lookup and SwiftPM's accessor must agree on the bundle")
    }
}

// MARK: - A host without the bundle

/// Runs `BundleLookupProbe`, the executable in `Tests/BundleLookupProbe`, from controlled layouts.
private enum ProbeHost {

    struct Run {
        /// Whether the process exited normally; `false` when a signal ended it, as a `fatalError`
        /// trap does.
        let exitedNormally: Bool
        /// The exit code, or the signal number when a signal ended it.
        let status: Int32
        let standardOutput: String
        let standardError: String

        /// The probe's `key: value` lines.
        var reported: [String: String] {
            var result: [String: String] = [:]
            for line in standardOutput.split(separator: "\n") {
                let parts = line.split(separator: ":", maxSplits: 1).map {
                    $0.trimmingCharacters(in: .whitespaces)
                }
                if parts.count == 2 { result[parts[0]] = parts[1] }
            }
            return result
        }

        /// A description for a failure message.
        var summary: String {
            "exited normally: \(exitedNormally), status \(status)\n"
                + "stdout: \(standardOutput)\nstderr: \(standardError)"
        }
    }

    /// Lives in this test bundle's image, so `Bundle(for:)` names the bundle the build wrote.
    private final class TestBundleAnchor {}

    /// The directory the build writes products to: beside the test bundle.
    static var productsDirectory: URL {
        Bundle(for: TestBundleAnchor.self).bundleURL.deletingLastPathComponent()
    }

    static var probeURL: URL {
        productsDirectory.appendingPathComponent("BundleLookupProbe")
    }

    /// Runs `executable` with `environment` as the whole environment (so a
    /// `PACKAGE_RESOURCE_BUNDLE_PATH` the test runner set does not leak in) and a working
    /// directory of `workingDirectory`.
    static func run(
        _ executable: URL, environment: [String: String] = [:], workingDirectory: URL
    ) throws -> Run {
        var fullEnvironment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()]
        // Keep Metal's API validation on in the child when the suite is run under it.
        for (key, value) in ProcessInfo.processInfo.environment
        where key.hasPrefix("MTL_") || key.hasPrefix("METAL_") {
            fullEnvironment[key] = value
        }
        fullEnvironment.merge(environment) { _, new in new }

        let outputURL = workingDirectory.appendingPathComponent("probe.stdout")
        let errorURL = workingDirectory.appendingPathComponent("probe.stderr")
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        FileManager.default.createFile(atPath: errorURL.path, contents: nil)
        let output = try FileHandle(forWritingTo: outputURL)
        let error = try FileHandle(forWritingTo: errorURL)
        defer {
            try? output.close()
            try? error.close()
        }

        let process = Process()
        process.executableURL = executable
        process.environment = fullEnvironment
        process.currentDirectoryURL = workingDirectory
        process.standardOutput = output
        process.standardError = error
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        // The first compile of Shaders.metal at run time takes about 12 s on a cold shader cache.
        if finished.wait(timeout: .now() + 180) == .timedOut {
            process.terminate()
            _ = finished.wait(timeout: .now() + 10)
        }
        return Run(
            exitedNormally: process.terminationReason == .exit,
            status: process.terminationStatus,
            standardOutput: (try? String(contentsOf: outputURL, encoding: .utf8)) ?? "",
            standardError: (try? String(contentsOf: errorURL, encoding: .utf8)) ?? "")
    }
}

@Suite("A host run without the resource bundle (#276)", .serialized)
struct BundleLookupTests {

    /// The built probe, found beside the test bundle, and the module's resource bundle.
    private func builtProducts() throws -> (probe: URL, bundle: URL) {
        let probe = ProbeHost.probeURL
        try #require(
            FileManager.default.isExecutableFile(atPath: probe.path),
            "BundleLookupProbe was not built beside the tests: \(probe.path)")
        let bundle = try #require(ModuleResourceBundle.locate()).bundleURL
        return (probe, bundle)
    }

    private func copy(_ source: URL, to directory: URL, as name: String? = nil) throws -> URL {
        let destination = directory.appendingPathComponent(name ?? source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }

    /// Asserts that the host ran to its end and that both renderer inits returned what they
    /// should: a renderer when the host has a Metal device and can reach the bundle, `nil`
    /// otherwise.
    private func check(
        _ run: ProbeHost.Run, bundleReachable: Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let reported = run.reported
        let summary = run.summary
        #expect(
            run.exitedNormally, "The host was ended: \(summary)", sourceLocation: sourceLocation)
        #expect(run.status == 0, "\(summary)", sourceLocation: sourceLocation)
        #expect(
            reported["done"] != nil, "The host did not finish: \(summary)",
            sourceLocation: sourceLocation)
        let expected = reported["device"] == "yes" && bundleReachable ? "renderer" : "nil"
        #expect(reported["offscreen"] == expected, "\(summary)", sourceLocation: sourceLocation)
        #expect(reported["viewport"] == expected, "\(summary)", sourceLocation: sourceLocation)
    }

    @Test("Away from the bundle, both renderer inits return nil and the host keeps running")
    func hostWithoutBundle() throws {
        let (probe, _) = try builtProducts()
        try withTemporaryDirectory { directory in
            let host = try copy(probe, to: directory)
            let run = try ProbeHost.run(host, workingDirectory: directory)
            check(run, bundleReachable: false)
            if run.reported["device"] == "yes" {
                #expect(
                    run.standardError.contains("\(ModuleResourceBundle.name).bundle not found"),
                    "The miss is logged: \(run.summary)")
            }
            #expect(!run.standardError.contains("Fatal error"), "\(run.summary)")
        }
    }

    @Test("Beside its bundle, the same host gets both renderers")
    func hostBesideBundle() throws {
        let (probe, bundle) = try builtProducts()
        try withTemporaryDirectory { directory in
            let host = try copy(probe, to: directory)
            _ = try copy(bundle, to: directory)
            check(try ProbeHost.run(host, workingDirectory: directory), bundleReachable: true)
        }
    }

    /// Copies `probe` into a macOS app shape under `directory`, with `bundle` in
    /// `Contents/Resources` when given, and returns the executable inside it.
    private func makeApp(
        in directory: URL, probe: URL, installing bundle: URL?
    ) throws -> URL {
        let contents = directory.appendingPathComponent("Probe.app/Contents")
        try FileManager.default.createDirectory(
            at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": "com.occtswift.bundle-lookup-probe",
            "CFBundleExecutable": "BundleLookupProbe",
            "CFBundlePackageType": "APPL",
        ]
        try (info as NSDictionary).write(to: contents.appendingPathComponent("Info.plist"))
        if let bundle { _ = try copy(bundle, to: contents.appendingPathComponent("Resources")) }
        return try copy(probe, to: contents.appendingPathComponent("MacOS"))
    }

    @Test("The bundle is found where an app keeps it, in Contents/Resources")
    func hostInAppBundle() throws {
        let (probe, bundle) = try builtProducts()
        try withTemporaryDirectory { directory in
            let host = try makeApp(in: directory, probe: probe, installing: bundle)
            check(try ProbeHost.run(host, workingDirectory: directory), bundleReachable: true)
        }
    }

    @Test("An app without the bundle in Contents/Resources gets nil, not a crash")
    func appWithoutBundle() throws {
        let (probe, _) = try builtProducts()
        try withTemporaryDirectory { directory in
            let host = try makeApp(in: directory, probe: probe, installing: nil)
            check(try ProbeHost.run(host, workingDirectory: directory), bundleReachable: false)
        }
    }

    @Test("A host started through a symbolic link finds the bundle beside the real executable")
    func hostThroughSymbolicLink() throws {
        let (probe, bundle) = try builtProducts()
        try withTemporaryDirectory { directory in
            let installed = directory.appendingPathComponent("installed")
            let bin = directory.appendingPathComponent("bin")
            for subdirectory in [installed, bin] {
                try FileManager.default.createDirectory(
                    at: subdirectory, withIntermediateDirectories: true)
            }
            let real = try copy(probe, to: installed)
            _ = try copy(bundle, to: installed)
            let link = bin.appendingPathComponent(probe.lastPathComponent)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
            check(try ProbeHost.run(link, workingDirectory: directory), bundleReachable: true)
        }
    }

    #if DEBUG
        @Test("In a debug build PACKAGE_RESOURCE_BUNDLE_PATH points a copied host at the bundle")
        func hostWithEnvironmentOverride() throws {
            let (probe, bundle) = try builtProducts()
            try withTemporaryDirectory { directory in
                let host = try copy(probe, to: directory)
                let run = try ProbeHost.run(
                    host,
                    environment: [
                        "PACKAGE_RESOURCE_BUNDLE_PATH": bundle.deletingLastPathComponent().path
                    ],
                    workingDirectory: directory)
                check(run, bundleReachable: true)
            }
        }
    #endif
}
