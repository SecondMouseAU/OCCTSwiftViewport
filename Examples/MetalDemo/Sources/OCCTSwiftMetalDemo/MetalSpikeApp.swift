// MetalSpikeApp.swift
// Metal renderer demo for OCCTSwiftViewport.

import Darwin
import SwiftUI

/// Entry point. `--test-all-demos` and `--list-demos` run headlessly, without booting
/// AppKit or SwiftUI (so launchd, cron, CI and SSH can drive them); otherwise the app launches.
@main
enum AppEntry {
    @MainActor
    static func main() {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--list-demos") {
            DemoTestRunner.list()
            exit(0)
        }
        if arguments.contains("--test-all-demos") {
            let (_, failed) = DemoTestRunner.runAll()
            exit(failed > 0 ? 1 : 0)
        }
        OCCTSwiftMetalDemoApp.main()
    }
}

struct OCCTSwiftMetalDemoApp: App {
    var body: some Scene {
        WindowGroup {
            SpikeView()
        }
    }
}
