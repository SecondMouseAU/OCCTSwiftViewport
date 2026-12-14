// swift-tools-version: 6.0
import PackageDescription

// Standalone package for the interactive Metal demo.
//
// This lives outside the root OCCTSwiftViewport package on purpose: the demo
// uses both the kernel (OCCTSwift) and the bridge layer (OCCTSwiftTools, a product
// of the OCCTSwiftInteraction package), and OCCTSwiftTools depends back on
// OCCTSwiftViewport. If the demo target were declared in the root manifest, that
// manifest would gain an upward dependency on Tools and form a
// Viewport -> Tools -> Viewport package cycle.
//
// The Viewport dependency is taken via `path: "../.."`, so SwiftPM resolves
// the demo against this working copy of Viewport and uses it to satisfy Tools'
// own versioned dependency on OCCTSwiftViewport (local path overrides win by
// package identity). No cycle, no stale tagged copy of Viewport pulled in.
//
// Checkout directory name: SwiftPM derives a path dependency's identity from its
// directory name, and `name:` below does NOT change that identity (it only lets
// `.product(..., package: "OCCTSwiftViewport")` resolve). So the override above
// only works when this checkout's directory is named `OCCTSwiftViewport`. In a
// worktree or renamed clone, Tools' remote OCCTSwiftViewport is pulled in as a
// second package and resolution fails with "multiple similar targets
// 'OCCTSwiftViewport'". Build the demo from a checkout named OCCTSwiftViewport.
// A symlink of that name does not do it, because SwiftPM resolves it; README.md
// here gives the layout that works from a worktree.
let package = Package(
    name: "OCCTSwiftMetalDemo",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    dependencies: [
        .package(name: "OCCTSwiftViewport", path: "../.."),
        .package(url: "https://github.com/SecondMouseAU/OCCTSwift.git", from: "4.0.1"),
        // OCCTSwiftTools is a product of OCCTSwiftInteraction (the standalone OCCTSwiftTools
        // package stopped at 1.6.4, on OCCTSwift < 4.0.0). Interaction 3.x needs OCCTSwift 4.0.0+.
        // 3.2.1 is the floor: with this repository's pick on release (#313), an earlier CADKit
        // clears the selection when the click that activates the window is held.
        .package(url: "https://github.com/SecondMouseAU/OCCTSwiftInteraction.git", from: "3.2.1"),
    ],
    targets: [
        .executableTarget(
            name: "OCCTSwiftMetalDemo",
            dependencies: [
                .product(name: "OCCTSwiftViewport", package: "OCCTSwiftViewport"),
                .product(name: "OCCTSwiftTools", package: "OCCTSwiftInteraction"),
                .product(name: "OCCTSwift", package: "OCCTSwift"),
            ],
            path: "Sources/OCCTSwiftMetalDemo",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
    ]
)
