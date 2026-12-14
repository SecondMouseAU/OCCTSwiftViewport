// Demo.swift
// OCCTSwiftMetalDemo
//
// One gallery entry, what running it produces, and the areas the gallery is grouped by.

import OCCTSwiftViewport

/// The groups the gallery is organised by, each written from pages of OCCTSwift's
/// `docs/reference`. See the README next to the package manifest for the mapping.
enum DemoArea: String, CaseIterable, Identifiable, Sendable {
    case shape, shapeFeatures, shapeBuilders, shapeCompletions, shapeHealing, shapeMeasurement
    case shapeRecognition, shapeHLR, wire, edgeFace
    case curve2D, curve2DAnalysis, curve2DAnalytic, curve2DSolvers
    case curve3D, curve3DAnalysis
    case surface, surfaceFreeform, surfaceAnalysis
    case mesh, exchange, vectorExport
    case documentAssembly, documentPersistence, documentNotes, documentAttributes
    case documentTransforms, documentMath, documentGeometry, documentBuilders
    case brepGraph, annotation, drawing, construction, recognition
    case sheetMetalThreads, colorDisplay, selectionDates, geometrySolvers, platform
    case workflows, viewport

    var id: String { rawValue }

    /// The sidebar label.
    var title: String {
        switch self {
        case .shape: "Shape"
        case .shapeFeatures: "Shape Features"
        case .shapeBuilders: "Shape Builders"
        case .shapeCompletions: "Shape Completions"
        case .shapeHealing: "Shape Healing"
        case .shapeMeasurement: "Shape Measurement"
        case .shapeRecognition: "Shape Recognition"
        case .shapeHLR: "Shape HLR and Geometry"
        case .wire: "Wire and Curve Adaptors"
        case .edgeFace: "Edge and Face"
        case .curve2D: "Curve2D"
        case .curve2DAnalysis: "Curve2D Analysis"
        case .curve2DAnalytic: "Curve2D Analytic Types"
        case .curve2DSolvers: "Curve2D Constraint Solvers"
        case .curve3D: "Curve3D"
        case .curve3DAnalysis: "Curve3D Analysis"
        case .surface: "Surface"
        case .surfaceFreeform: "Surface BSpline and Bezier"
        case .surfaceAnalysis: "Surface Analysis"
        case .mesh: "Mesh"
        case .exchange: "Import and Export"
        case .vectorExport: "Vector Export"
        case .documentAssembly: "Document Assembly"
        case .documentPersistence: "Document Persistence"
        case .documentNotes: "Document XCAF Notes"
        case .documentAttributes: "Document OCAF Attributes"
        case .documentTransforms: "Document Transforms"
        case .documentMath: "Math and Bounds"
        case .documentGeometry: "Geometry Constructors"
        case .documentBuilders: "Builders and Mesh Fixing"
        case .brepGraph: "BRepGraph"
        case .annotation: "Annotation and GD&T"
        case .drawing: "Drawing"
        case .construction: "Construction and 2D Geometry"
        case .recognition: "Recognition and Reconstruction"
        case .sheetMetalThreads: "Sheet Metal and Threads"
        case .colorDisplay: "Color, Material and Display"
        case .selectionDates: "Selection, BOM and Dates"
        case .geometrySolvers: "Geometry Solvers"
        case .platform: "Concurrency and Kernel"
        case .workflows: "Workflows"
        case .viewport: "Viewport"
        }
    }
}

/// One gallery entry: a button in the sidebar and a case in the headless runner.
struct Demo: Identifiable, Sendable {
    let area: DemoArea
    let name: String
    let title: String
    let view: StandardView
    let build: @MainActor @Sendable (DemoScene) throws -> Void

    var id: String { "\(area.rawValue)/\(name)" }

    init(
        _ area: DemoArea, _ name: String, _ title: String, view: StandardView = .isometricFrontRight,
        _ build: @escaping @MainActor @Sendable (DemoScene) throws -> Void
    ) {
        self.area = area
        self.name = name
        self.title = title
        self.view = view
        self.build = build
    }

    /// Runs the demo. A thrown error and a failed expectation both end up in `failures`.
    @MainActor
    func run() -> DemoRun {
        let scene = DemoScene(prefix: name)
        defer { scene.removeTemporaryFiles() }
        var thrown: [String] = []
        do {
            try build(scene)
        } catch let missing as DemoScene.Missing {
            thrown.append("missing \(missing.what)")
        } catch {
            thrown.append("threw \(error)")
        }
        return DemoRun(
            bodies: scene.bodies, notes: scene.notes, failures: scene.failures + thrown, view: view)
    }
}

/// What one run of a demo drew and reported.
struct DemoRun: Sendable {
    var bodies: [ViewportBody]
    var notes: [String]
    var failures: [String]
    var view: StandardView

    var summary: String { notes.joined(separator: " | ") }
}
