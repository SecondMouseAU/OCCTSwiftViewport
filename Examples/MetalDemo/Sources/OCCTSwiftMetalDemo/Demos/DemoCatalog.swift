// DemoCatalog.swift
// OCCTSwiftMetalDemo
//
// Every demo, in sidebar order. Add a file's `all` here when a new reference area gets demos.

@MainActor
enum DemoCatalog {
    static let all: [Demo] = [
        ShapeDemos.all,
        ShapeFeatureDemos.all,
        ShapeBuilderDemos.all,
        ShapeAlgorithmDemos.all,
        ShapeCompletionDemos.all,
        ShapeHealingDemos.all,
        ShapeRecognitionDemos.all,
        ShapeMeasurementDemos.all,
        ShapeHLRDemos.all,
        WireDemos.all,
        EdgeFaceDemos.all,
        Curve2DDemos.all,
        Curve2DAnalysisDemos.all,
        Curve2DAnalyticDemos.all,
        Curve2DSolverDemos.all,
        Curve3DDemos.all,
        Curve3DAnalysisDemos.all,
        SurfaceDemos.all,
        SurfaceFreeformDemos.all,
        SurfaceAnalysisDemos.all,
        MeshDemos.all,
        ExchangeDemos.all,
        VectorExportDemos.all,
        DocumentAssemblyDemos.all,
        DocumentPersistenceDemos.all,
        DocumentNoteDemos.all,
        DocumentAttributeDemos.all,
        DocumentNamingDemos.all,
        DocumentTransformDemos.all,
        DocumentMathDemos.all,
        DocumentGeometryDemos.all,
        DocumentBuilderDemos.all,
        BRepGraphDemos.all,
        AnnotationDemos.all,
        DrawingDemos.all,
        ConstructionDemos.all,
        SheetMetalThreadDemos.all,
        RecognitionDemos.all,
        ColorDisplayDemos.all,
        SelectionDateDemos.all,
        GeometrySolverDemos.all,
        MeasurementDemos.all,
        ShapeQueryDemos.all,
        ShapeRebuildDemos.all,
        PlatformDemos.all,
        GPropsDemos.all,
        ViewportDemos.all,
    ].flatMap { $0 }

    static func demos(in area: DemoArea) -> [Demo] {
        all.filter { $0.area == area }
    }
}
