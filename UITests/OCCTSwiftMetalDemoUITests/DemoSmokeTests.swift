// DemoSmokeTests.swift
// Taps the first demo of every gallery area, to show the sidebar builds and the app survives.
//
// Every demo is built and rendered by the headless runner (`--test-all-demos --render`); this
// covers only what it cannot, which is the SwiftUI sidebar.
//
// Uses XCUIAutomation APIs (XCUIApplication, XCUIElement) via XCTest.
// Run with: xcodebuild test -project OCCTSwiftViewport.xcodeproj -scheme OCCTSwiftMetalDemoUITests_macOS -destination 'platform=macOS'
//       or: xcodebuild test -project OCCTSwiftViewport.xcodeproj -scheme OCCTSwiftMetalDemoUITests_iOS -destination 'platform=iOS Simulator,name=iPhone 17 Pro'

@preconcurrency import XCTest
@preconcurrency import XCUIAutomation

final class DemoSmokeTests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launch()

        #if os(iOS)
        let gear = app.buttons["settingsButton"]
        XCTAssertTrue(gear.waitForExistence(timeout: 5), "Settings button not found")
        gear.tap()
        Thread.sleep(forTimeInterval: 0.5)
        // Expand the sheet to full height by swiping up on the navigation bar area
        let navBar = app.navigationBars.firstMatch
        if navBar.waitForExistence(timeout: 3) {
            navBar.swipeUp()
            Thread.sleep(forTimeInterval: 0.3)
        }
        #endif
    }

    /// Each sidebar area (`DemoArea.title`) with the id of its first demo, in sidebar order.
    /// `OCCTSwiftMetalDemo --list-demos` prints the areas.
    private static let areas: [(title: String, demo: String)] = [
        ("Shape", "shape/primitives"),
        ("Shape Features", "shapeFeatures/faces"),
        ("Shape Builders", "shapeBuilders/split"),
        ("Shape Completions", "shapeCompletions/distances"),
        ("Shape Healing", "shapeHealing/analysis"),
        ("Shape Measurement", "shapeMeasurement/contents"),
        ("Shape Recognition", "shapeRecognition/canonical"),
        ("Shape HLR and Geometry", "shapeHLR/hiddenLines"),
        ("Wire and Curve Adaptors", "wire/profiles"),
        ("Edge and Face", "edgeFace/edges"),
        ("Curve2D", "curve2D/lines"),
        ("Curve2D Analysis", "curve2DAnalysis/curvature"),
        ("Curve2D Analytic Types", "curve2DAnalytic/conicProperties"),
        ("Curve2D Constraint Solvers", "curve2DSolvers/circleSolvers"),
        ("Curve3D", "curve3D/conics"),
        ("Curve3D Analysis", "curve3DAnalysis/frames"),
        ("Surface", "surface/analytic"),
        ("Surface BSpline and Bezier", "surfaceFreeform/fills"),
        ("Surface Analysis", "surfaceAnalysis/curvature"),
        ("Mesh", "mesh/parameters"),
        ("Import and Export", "exchange/roundTrip"),
        ("Vector Export", "vectorExport/dxf"),
        ("Document Assembly", "documentAssembly/assembly"),
        ("Document Persistence", "documentPersistence/ocaf"),
        ("Document XCAF Notes", "documentNotes/notes"),
        ("Document OCAF Attributes", "documentAttributes/arrays"),
        ("Document Transforms", "documentTransforms/frames"),
        ("Math and Bounds", "documentMath/linear"),
        ("Geometry Constructors", "documentGeometry/extrema"),
        ("Builders and Mesh Fixing", "documentBuilders/fillets"),
        ("BRepGraph", "brepGraph/topology"),
        ("Annotation and GD&T", "annotation/dimensions"),
        ("Drawing", "drawing/views"),
        ("Construction and 2D Geometry", "construction/entities"),
        ("Recognition and Reconstruction", "recognition/pockets"),
        ("Sheet Metal and Threads", "sheetMetalThreads/bracket"),
        ("Color, Material and Display", "colorDisplay/colors"),
        ("Selection, BOM and Dates", "selectionDates/picking"),
        ("Geometry Solvers", "geometrySolvers/approximation"),
        ("Kernel and Diagnostics", "platform/diagnostics"),
        ("Viewport", "viewport/directMesh"),
    ]

    func testFirstDemoOfEveryArea() {
        toggleGroup("OCCTSwift Demos")
        for area in Self.areas {
            toggleGroup(area.title)
            tapDemo("demo.\(area.demo)")
            // Collapse again, so the next area is close by.
            toggleGroup(area.title)
        }
    }

    // MARK: - Helpers

    /// Opens or closes a disclosure group by tapping its label, scrolling to find it if needed.
    private func toggleGroup(_ label: String) {
        let toggle = app.buttons[label].firstMatch
        guard reveal(toggle) else {
            XCTFail("Disclosure group '\(label)' not found after scrolling")
            return
        }
        toggle.tap()
        Thread.sleep(forTimeInterval: 0.3)
    }

    /// Taps a demo button and verifies the app stays alive.
    private func tapDemo(_ identifier: String) {
        let button = app.buttons[identifier].firstMatch
        guard reveal(button) else {
            XCTFail("Button '\(identifier)' not found or not hittable after scrolling")
            return
        }
        button.tap()
        verifyAppAlive(after: identifier)
    }

    /// Scrolls the sidebar down, then back up, until the element can be tapped.
    private func reveal(_ element: XCUIElement) -> Bool {
        if element.waitForExistence(timeout: 2) && element.isHittable { return true }
        for direction in [1.0, -1.0] {
            for _ in 0..<50 {
                scrollSidebar(direction)
                if element.waitForExistence(timeout: 0.5) && element.isHittable { return true }
            }
        }
        return false
    }

    /// `direction` 1 moves down the list, -1 up it.
    private func scrollSidebar(_ direction: Double) {
        #if os(macOS)
        app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -100 * direction)
        #else
        let sv = sidebarScrollable
        let low = sv.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        let high = sv.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let (start, end) = direction > 0 ? (low, high) : (high, low)
        start.press(forDuration: 0.05, thenDragTo: end)
        #endif
    }

    /// Waits briefly for geometry generation / Metal rendering then checks for crash.
    private func verifyAppAlive(after label: String) {
        Thread.sleep(forTimeInterval: 1.0)
        XCTAssertTrue(
            app.wait(for: .runningForeground, timeout: 5),
            "App crashed after tapping '\(label)'"
        )
    }

    /// The scrollable container holding the sidebar list.
    private var sidebarScrollable: XCUIElement {
        #if os(macOS)
        // NavigationSplitView sidebar — SwiftUI List renders as an outline view
        return app.outlines.firstMatch
        #else
        return app.collectionViews.firstMatch
        #endif
    }
}
