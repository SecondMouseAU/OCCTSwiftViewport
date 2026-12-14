// PlatformDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Kernel.md, Diagnostics.md, IOStatus.md, Concurrency.md and Display.md's
// FontManager: what the library says about its kernel and its failures.

import Foundation
import OCCTSwift
import simd

@MainActor
enum PlatformDemos {
    static let all: [Demo] = [
        Demo(.platform, "diagnostics", "Kernel, Diagnostics and Status", diagnostics)
    ]

    private static func diagnostics(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 6, height: 6, depth: 4), "box")
        // One lock around a workflow of several calls.
        let drilled = try s.require(
            OCCTSerial.withLock {
                box.filleted(radius: 0.8)?.drilled(
                    at: SIMD3(0, 0, 4), direction: SIMD3(0, 0, -1), radius: 1.5)
            }, "drilled block")
        try s.add(drilled, Paint.steel, "built under the OCCT lock")

        // A rotation about no axis fails in OCCT: the bridge returns nil and records why.
        let (refused, records) = OCCTDiagnostics.capturing {
            box.rotatedWithFullHistory(axis: .zero, angle: .pi / 4)
        }
        s.expect(refused == nil && !records.isEmpty, "a refused rotation with its record")
        let turned = try s.require(
            box.rotatedWithFullHistory(axis: SIMD3(0, 0, 1), angle: .pi / 4), "rotation")
        try s.add(turned.result, Paint.translucent(Paint.blue, 0.5), at: SIMD3(10, 0, 0), "rotated")

        // A file that is not STEP says how reading it failed.
        let junk = s.temporaryURL("junk.step")
        try Data("not a STEP file".utf8).write(to: junk)
        var status = "read"
        do {
            _ = try Shape.loadSTEP(fromPath: junk.path)
        } catch ImportError.readFailed(_, let reported) {
            status = reported.description
        }
        s.expect(status != "read", "the junk file refused")

        // OCCTSwift's kernel is built without FreeType, so the registry is normally empty.
        FontManager.initDatabase()
        let fonts = FontManager.fontCount
        let first = fonts > 0 ? FontManager.fontName(at: 0) ?? "?" : "none"

        let parts: [String] = [
            "OCCT \(Kernel.occtVersion), \(Kernel.flavour) kernel, fix F0080 "
                + "\(Kernel.hasFix("F0080").map(String.init(describing:)) ?? "unknown")",
            records.first?.description ?? "no record",
            status,
            "\(fonts) registered fonts, first \(first) (the kernel has no FreeType)",
        ]
        s.note(parts.joined(separator: "; "))
    }
}
