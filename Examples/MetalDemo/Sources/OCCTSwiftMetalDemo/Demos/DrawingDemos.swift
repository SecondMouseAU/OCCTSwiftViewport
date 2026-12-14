// DrawingDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Drawing.md and Drawing-Automation.md: projected views with automatic
// centrelines and dimensions, every annotation and dimension kind, and sheet layouts.

import Foundation
import OCCTSwift
import simd

@MainActor
enum DrawingDemos {
    static let all: [Demo] = [
        Demo(.drawing, "views", "Projected Views", view: .top, views),
        Demo(.drawing, "annotations", "Annotations and Dimensions", view: .top, annotations),
        Demo(.drawing, "layout", "Sheet Layout and Parts List", view: .top, layout),
    ]

    private static func part(_ s: DemoScene) throws -> Shape {
        var part = try s.require(Shape.box(width: 60, height: 40, depth: 12), "plate")
        for x in [-18.0, 18.0] {
            let drill = try s.require(
                Shape.cylinder(radius: 7, height: 40)?.translated(by: SIMD3(x, 0, -20)), "drill")
            part = try s.require(part.subtracting(drill), "hole")
        }
        let boss = try s.require(
            Shape.cylinder(radius: 6, height: 10)?.translated(by: SIMD3(0, 0, 5)), "boss")
        return try s.require(part.union(boss), "boss on the plate")
    }

    private static func views(_ s: DemoScene) throws {
        let part = try part(s)
        let z = SIMD3<Double>(0, 0, 1)
        let top = try s.require(Drawing.topView(of: part), "top view")
        let lines = top.addAutoCentrelines(from: part, viewDirection: z)
        let marks = top.addAutoCentermarks(from: part, viewDirection: z, extent: 10, minRadius: 1)
        let sizes = top.addAutoDimensions(from: part, viewDirection: z)
        s.expect(!marks.added.isEmpty && !sizes.added.isEmpty, "automatic marks and dimensions")
        try s.add(drawing: top, Paint.white, "top view")
        let extent = try s.require(top.bounds(), "bounds")

        let front = try s.require(Drawing.frontView(of: part), "front view")
        try s.add(drawing: front, Paint.cyan, at: SIMD2(0, -60), "front view")
        let side = try s.require(Drawing.sideView(of: part), "side view")
        try s.add(drawing: side, Paint.green, at: SIMD2(80, -60), "side view")
        let iso = try s.require(Drawing.isometricView(of: part), "isometric view")
        try s.add(drawing: iso, Paint.yellow, at: SIMD2(90, 0), "isometric view")
        let oblique = try s.require(
            Drawing.project(part, direction: SIMD3(1, 2, 1), type: .perspective(focus: 200)),
            "perspective view")
        try s.add(drawing: oblique, Paint.orange, at: SIMD2(-90, -60), "perspective view")
        let fast = try s.require(Drawing.fastTopView(of: part, deflection: 0.05), "fast top view")
        try s.add(drawing: fast, Paint.purple, at: SIMD2(80, -110), "polygonal projection")
        let fastIso = try s.require(
            Drawing.fastIsometricView(of: part, deflection: 0.05), "fast isometric view")
        try s.add(drawing: fastIso, Paint.blue, at: SIMD2(150, -110), "polygonal isometric")
        let tilted = try s.require(
            Drawing.projectFast(part, direction: SIMD3(0.3, -1, 0.5), deflection: 0.05),
            "fast tilted view")
        try s.add(drawing: tilted, Paint.magenta, at: SIMD2(160, -55), "fast tilted view")

        let layers = [top.visibleEdges, top.hiddenEdges, top.outlineEdges].map {
            $0?.subShapeCount(ofType: .edge) ?? 0
        }
        s.note(
            "\(lines.added.count) centrelines (\(lines.skipped.count) skipped), "
                + "\(marks.added.count) centre marks (\(marks.skipped.count) skipped), "
                + "\(sizes.added.count) dimensions (\(sizes.skipped.count) skipped); edges visible, "
                + "hidden, outline \(layers); bounds \(extent.min) to \(extent.max)")
    }

    private static func annotations(_ s: DemoScene) throws {
        let part = try part(s)
        let view = try s.require(Drawing.topView(of: part), "top view")
        view.addLinearDimension(from: SIMD2(-30, -20), to: SIMD2(30, -20), offset: -10)
        view.addRadialDimension(centre: SIMD2(18, 0), radius: 7, leaderAngle: 1)
        view.addDiameterDimension(centre: SIMD2(-18, 0), radius: 7, leaderAngle: 2.2)
        view.addAngularDimension(
            vertex: SIMD2(30, 20), ray1: SIMD2(45, 20), ray2: SIMD2(40, 32), arcRadius: 10)
        view.addOrdinateDimensions(
            origin: SIMD2(-30, 20),
            features: [(SIMD2(-18, 32), "A"), (SIMD2(0, 38), "B"), (SIMD2(18, 44), "C")],
            tolerance: .symmetric(0.1))
        view.addCentreLine(from: SIMD2(-34, 0), to: SIMD2(34, 0))
        view.addCentermark(centre: .zero, extent: 10)
        view.addTextLabel("TOP VIEW", at: SIMD2(-10, -44), height: 4)
        view.addBalloon(itemNumber: 1, at: SIMD2(44, -10), leaderTo: SIMD2(30, -5))
        view.addHatch(
            boundary: [SIMD2(36, -34), SIMD2(56, -34), SIMD2(56, -22), SIMD2(36, -22)],
            spacing: 2)
        let cutting = view.addCuttingPlaneLine(
            label: "A", cuttingPlaneOrigin: .zero, cuttingPlaneNormal: SIMD3(1, 0, 0),
            sectionViewDirection: SIMD3(1, 0, 0), viewDirection: SIMD3(0, 0, 1), traceLength: 60)
        s.expect(cutting != nil, "a cutting plane trace")
        view.append(
            .arc(.init(centre: .zero, radius: 10, startAngle: 0, endAngle: 2.5)))
        view.append(
            .balloon(.init(itemNumber: 2, centre: SIMD2(-44, -10), leaderTo: SIMD2(-30, -5))))
        view.append(.centermark(.init(centre: SIMD2(18, 0), extent: 9, id: "mark")))
        view.append(.centreline(.init(from: SIMD2(0, -26), to: SIMD2(0, 26), id: "axis")))
        view.append(.textLabel(.init(position: SIMD2(34, 36), text: "R10", height: 3)))
        view.append(
            .hatch(
                .init(
                    boundary: [SIMD2(-56, -34), SIMD2(-36, -34), SIMD2(-36, -22), SIMD2(-56, -22)],
                    angle: .pi / 3, spacing: 2.5)))
        view.append(contentsOf: [
            .linear(.init(from: SIMD2(30, -20), to: SIMD2(30, 20), offset: -12)),
            .radial(.init(centre: SIMD2(-18, 0), radius: 7, leaderAngle: 4)),
        ])
        // Each tolerance style a dimension can carry.
        let styles: [DrawingTolerance] = [
            .bilateral(plus: 0.2, minus: 0.1), .unilateral(0.3), .fitClass("H7"),
            .limits(lower: 29.9, upper: 30.1),
        ]
        for (i, style) in styles.enumerated() {
            view.append(
                .linear(
                    .init(
                        from: SIMD2(-30, 44 + Double(i) * 7), to: SIMD2(0, 44 + Double(i) * 7),
                        offset: 2, tolerance: style)))
        }
        view.append(.diameter(.init(centre: SIMD2(0, 0), radius: 6, leaderAngle: 5.5)))
        view.append(.angular(.init(vertex: SIMD2(-30, -20), ray1: SIMD2(-42, -20), ray2: SIMD2(-38, -32))))
        view.append(
            .ordinate(
                .init(origin: SIMD2(-30, -40), features: [.init(position: SIMD2(0, -52), label: "D")])))
        view.append(
            contentsOf: DrawingAnnotation.surfaceFinish(
                at: SIMD2(48, 8), leaderTo: SIMD2(30, 8), ra: 1.6, symbol: .machiningRequired,
                method: "MILL"))
        view.append(
            contentsOf: DrawingAnnotation.breakLine(
                from: SIMD2(-52, 4), to: SIMD2(-52, 28), amplitude: 3))
        view.append(
            contentsOf: DrawingAnnotation.rectangleCentrelines(
                min: SIMD2(46, 16), max: SIMD2(62, 30)))
        view.addCosmeticThreadSide(
            axisStart: SIMD2(-52, -10), axisEnd: SIMD2(-40, -10), majorDiameter: 6, pitch: 1,
            callout: "M6")
        view.addCosmeticThreadEndView(centre: SIMD2(54, -46), majorDiameter: 8, pitch: 1.25)
        view.append(
            contentsOf: DrawingAnnotation.cosmeticThreadSideView(
                axisStart: SIMD2(20, -46), axisEnd: SIMD2(36, -46), majorDiameter: 6, pitch: 1))
        view.append(
            contentsOf: DrawingAnnotation.cosmeticThreadEndView(
                centre: SIMD2(66, -46), majorDiameter: 6, pitch: 1))
        try s.add(drawing: view, Paint.white, "annotated view")

        let segments: [HatchSegment] = HatchPattern.generate(
            boundary: [SIMD2(-70, 30), SIMD2(-46, 30), SIMD2(-58, 48)],
            direction: SIMD2(1, 1), spacing: 2)
        try s.lines(
            segments.map { [SIMD3($0.start.x, $0.start.y, 0), SIMD3($0.end.x, $0.end.y, 0)] },
            Paint.cyan, "hatch segments")
        var ids: [String] = []
        for annotation in view.annotations {
            if case .centermark(let mark) = annotation, let id = mark.id { ids.append(id) }
            if case .centreline(let line) = annotation, let id = line.id { ids.append(id) }
        }
        var tolerances: [String] = []
        for dimension in view.dimensions {
            if case .ordinate(let ordinate) = dimension {
                tolerances.append("ordinate \(ordinate.tolerance)")
            }
        }
        s.note("ids \(ids); \(tolerances.first ?? "no ordinate"); \(segments.count) hatch lines")

        // A half size copy and a 2:1 detail of the same view.
        let half = view.transformed(translate: SIMD2(110, 20), scale: 0.5)
        let detail = view.detailView(at: SIMD2(170, -50), scale: 2)
        let edges = try s.require(view.visibleEdges, "visible edges")
            .allEdgePolylines(deflection: 0.02)
        for (i, copy) in [half, detail].enumerated() {
            try s.lines(
                edges.map { line in
                    line.map {
                        let p = copy.apply(SIMD2($0.x, $0.y))
                        return SIMD3(p.x, p.y, 0)
                    }
                }, Paint.series(i), "transformed copy")
        }

        let values = view.dimensions.map { s.num($0.value, "dimension value") }
        let kinds = view.dimensions.count
        let annotated = view.annotations.count
        s.note(
            "\(kinds) dimensions \(values), labels \(view.dimensions.compactMap(\.label)), "
                + "\(annotated) annotations, copy scale \(half.scale) at \(half.translate), line "
                + "widths \(DrawingLineWidth.thin) \(DrawingLineWidth.thick), text height "
                + "\(DrawingTextHeight.recommended(forPaper: "a3"))")
        view.clearAnnotations()
        s.expect(view.annotations.isEmpty, "cleared annotations")
    }

    private static func layout(_ s: DemoScene) throws {
        let part = try part(s)
        let sheet = Sheet(
            size: .a3, orientation: .landscape, projection: .first,
            title: TitleBlock(title: "Plate with boss", drawingNumber: "DEMO-002"),
            scale: DrawingScale.enlargement(2).label)
        let placed = try s.require(
            sheet.standardLayout(of: part, scale: .enlargement(2)), "standard layout")
        let writer = DXFWriter()
        sheet.render(into: writer)
        placed.render(into: writer)
        let parts = BillOfMaterials(
            items: [
                .init(number: 1, partNumber: "PL-60", description: "Plate", material: "S235"),
                .init(number: 2, description: "Boss", quantity: 1, mass: 0.02),
            ], title: "Parts")
        let end = sheet.renderBOM(parts, into: writer, at: SIMD2(300, 280))
        let url = s.temporaryURL("layout.dxf")
        try writer.write(to: url)
        let back = try DXFReadBack(url: url)
        s.expect(!back.paths.isEmpty, "entities in the sheet")
        try s.lines(
            back.paths.map { $0.map { SIMD3($0.x, $0.y, 0) } }, Paint.white, "sheet entities")
        for text in back.texts {
            let width = Double(text.text.count) * text.height * 0.6
            let p = text.position
            try s.outline(
                [p, p + SIMD2(width, 0), p + SIMD2(width, text.height), p + SIMD2(0, text.height)],
                Paint.grey)
        }
        let views = [placed.front, placed.top, placed.side] + [placed.iso].compactMap { $0 }
        let edges = views.map {
            $0.drawing.visibleEdges?.subShapeCount(ofType: .edge) ?? 0
        }
        s.note(
            "sheet \(sheet.size); views at \(views.map(\.scale)) with \(edges) visible edges")
        let paper = PaperSize.a4.size(in: .landscape)
        s.note(
            "\(placed.placed.count) views placed, \(back.paths.count) paths and "
                + "\(back.texts.count) texts read back, parts list ends at \(end); scales "
                + "\(DrawingScale.preferred.prefix(4).map(\.label)), \(DrawingScale.reduction(5).label) "
                + "is \(DrawingScale.reduction(5).factor); A4 landscape \(paper), A3 "
                + "\(PaperSize.a3.dimensions)")
    }
}
