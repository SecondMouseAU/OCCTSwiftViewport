// PowerBenchApp.swift
// Battery-lever benchmark for issue #300. Launched with `--plan`, it runs and exits; launched by
// hand it offers buttons, so a run can be started after switching Low Power Mode in Control Centre.

import Foundation
import OCCTSwiftViewport
import SwiftUI

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

@main
enum PowerBenchMain {
    @MainActor static func main() {
        #if os(macOS)
            // Off-screen runs need no window and no application.
            if CommandLine.arguments.contains("--headless") {
                var options = BenchOptions()
                options.modes.removeAll { $0 == .live }
                let runner = BenchRunner(stage: nil, options: options)
                Task { @MainActor in
                    await runner.run(screen: options.size, maximumFPS: 0)
                    exit(0)
                }
                RunLoop.main.run()
                return
            }
        #endif
        PowerBenchApp.main()
    }
}

struct PowerBenchApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.light)
        }
        #if os(macOS)
            .windowResizability(.contentSize)
        #endif
    }
}

struct RootView: View {
    @StateObject private var stage = BenchStage()
    @State private var running = false
    #if os(macOS)
        @State private var activity: NSObjectProtocol?
    #endif

    private var launchedWithPlan: Bool { CommandLine.arguments.contains("--plan") }

    var body: some View {
        ZStack {
            Color(white: 0.95)
            if let content = stage.content {
                MetalViewportView(
                    controller: content.controller, bodies: .constant(content.bodies)
                )
                .id(content.id)
            }
            if !running { menu }
        }
        .ignoresSafeArea()
        #if os(macOS)
            .frame(width: BenchOptions().window.width, height: BenchOptions().window.height)
        #else
            .statusBarHidden()
            .persistentSystemOverlays(.hidden)
        #endif
        .task {
            if launchedWithPlan { await run(BenchOptions(), exitWhenDone: true) }
        }
    }

    private var menu: some View {
        VStack(spacing: 20) {
            Text("PowerBench")
                .font(.title)
            Text(stage.status)
                .font(.footnote)
                .multilineTextAlignment(.center)
            Button("Run baseline plan (about 5 to 7 minutes)") { start(plan: "baseline") }
            Button("Run idle plan (about 4 minutes)") { start(plan: "idle") }
            // The full plan's flat-out part heats a device; only run-device.sh stops it.
            Button("Run full plan (about 30 minutes, heats the device)") { start(plan: "full") }
        }
        .buttonStyle(.borderedProminent)
        .padding()
    }

    private func start(plan: String) {
        var options = BenchOptions()
        options.plan = plan
        options.rounds = plan == "baseline" ? 3 : 2
        if plan == "baseline" { options.scenes = BenchScene.baseline }
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let state = MachineState.current()
        let name = "powerbench-\(plan)-\(state.lowPowerMode ? "lpm" : "normal")-"
        options.output = folder.appendingPathComponent(
            name + "\(Int(Date().timeIntervalSince1970)).log")
        Task { await run(options, exitWhenDone: false) }
    }

    private func run(_ options: BenchOptions, exitWhenDone: Bool) async {
        running = true
        var options = options
        if options.output == nil {
            let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            options.output = folder.appendingPathComponent("powerbench-latest.log")
        }
        prepare()
        try? await Task.sleep(for: .seconds(1))
        let runner = BenchRunner(stage: stage, options: options)
        let screen = screenInfo()
        await runner.run(screen: screen.size, maximumFPS: screen.maximumFPS)
        stage.status = "done: \(options.output?.lastPathComponent ?? "")"
        running = false
        if exitWhenDone { exit(0) }
    }

    private func prepare() {
        #if os(macOS)
            // Stay unoccluded for the length of the run without taking keyboard focus, and
            // keep App Nap from slowing a window that is not the active one.
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .latencyCritical], reason: "PowerBench measurement")
            for window in NSApp.windows {
                window.level = .floating
                window.orderFrontRegardless()
            }
        #else
            UIApplication.shared.isIdleTimerDisabled = true
        #endif
    }

    private func screenInfo() -> (size: CGSize, maximumFPS: Int) {
        #if os(macOS)
            let screen = NSScreen.main
            let scale = screen?.backingScaleFactor ?? 2
            let size = screen?.frame.size ?? .zero
            return (
                CGSize(width: size.width * scale, height: size.height * scale),
                screen?.maximumFramesPerSecond ?? 0
            )
        #else
            let screen = BenchRunner.windowScene?.screen
            return (screen?.nativeBounds.size ?? .zero, screen?.maximumFramesPerSecond ?? 0)
        #endif
    }
}
