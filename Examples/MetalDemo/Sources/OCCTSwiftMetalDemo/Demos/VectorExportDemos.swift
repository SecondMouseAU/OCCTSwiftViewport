// VectorExportDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Export-Vector.md: DXF, PDF and SVG from drawings and sheets, and PixMap
// images.

import CoreGraphics
import Foundation
import OCCTSwift
import simd

@MainActor
enum VectorExportDemos {
    static let all: [Demo] = [
        Demo(.vectorExport, "dxf", "DXF, Read Back", view: .top, dxf),
        Demo(.vectorExport, "sheet", "Drawing Sheet", view: .top, sheet),
        Demo(.vectorExport, "pdfSvg", "PDF and SVG", view: .top, pdfSvg),
        Demo(.vectorExport, "pixmap", "PixMap Images", view: .top, pixmap),
    ]

    private static func part(_ s: DemoScene) throws -> Shape {
        let plate = try s.require(Shape.box(width: 60, height: 40, depth: 12), "plate")
        var part = plate
        for x in [-18.0, 18.0] {
            let drill = try s.require(
                Shape.cylinder(radius: 7, height: 40)?.translated(by: SIMD3(x, 0, -20)), "drill")
            part = try s.require(part.subtracting(drill), "hole")
        }
        return part
    }

    private static func draw(
        _ s: DemoScene, _ read: DXFReadBack, at offset: SIMD2<Double>, _ color: SIMD4<Float>
    ) throws {
        s.expect(!read.paths.isEmpty, "entities in the DXF")
        try s.lines(
            read.paths.map { $0.map { SIMD3($0.x + offset.x, $0.y + offset.y, 0) } }, color,
            "DXF entities")
        // Text is shown as the box it occupies.
        for text in read.texts {
            let width = Double(text.text.count) * text.height * 0.6
            let p = text.position + offset
            try s.outline(
                [p, p + SIMD2(width, 0), p + SIMD2(width, text.height), p + SIMD2(0, text.height)],
                Paint.grey)
        }
    }

    private static func dxf(_ s: DemoScene) throws {
        let part = try part(s)
        let fromShape = s.temporaryURL("shape.dxf")
        try Exporter.writeDXF(shape: part, to: fromShape, viewDirection: SIMD3(0, 0, 1))
        try draw(s, DXFReadBack(url: fromShape), at: .zero, Paint.white)

        let drawing = try s.require(Drawing.topView(of: part), "top view")
        let writer = DXFWriter(deflection: 0.05)
        writer.collectFromDrawing(drawing, translate: SIMD2(80, 0), scale: 1)
        writer.collectFromDrawing(drawing.transformed(translate: SIMD2(160, 0), scale: 0.5))
        writer.addLine(from: SIMD2(-30, -35), to: SIMD2(30, -35), layer: "VISIBLE")
        writer.addPolyline([SIMD2(-10, 30), SIMD2(0, 45), SIMD2(10, 30)], closed: true)
        writer.addCircle(centre: SIMD2(40, 35), radius: 8)
        writer.addArc(centre: SIMD2(-40, 35), radius: 8, startAngleDeg: 0, endAngleDeg: 225)
        writer.addText("OCCTSwift", at: SIMD2(-30, -48), height: 6)
        writer.addDimension(
            .linear(.init(from: SIMD2(-30, -20), to: SIMD2(30, -20), offset: -8)))
        writer.addCosmeticThreadEndView(centre: SIMD2(80, -35), majorDiameter: 10, pitch: 1.5)
        let counts = writer.entityCounts
        let url = s.temporaryURL("writer.dxf")
        try writer.write(to: url)
        let back = try DXFReadBack(url: url)
        try draw(s, back, at: SIMD2(0, -110), Paint.cyan)

        let direct = s.temporaryURL("drawing.dxf")
        try Exporter.writeDXF(drawing: drawing, to: direct)
        s.note(
            "written: \(counts.lines) lines, \(counts.polylines) polylines, \(counts.circles) "
                + "circles, \(counts.arcs) arcs, \(counts.texts) texts; read back "
                + "\(back.paths.count) paths and \(back.texts.count) texts; "
                + "\(s.fileSize(direct, "drawing DXF")) bytes")
    }

    private static func titleBlock() -> TitleBlock {
        TitleBlock(
            title: "Plate with two holes", drawingNumber: "DEMO-001", owner: "OCCTSwift",
            creator: "MetalDemo", documentType: "Part drawing", dateOfIssue: "2026-01-01",
            revision: "A", sheetNumber: "1/1")
    }

    private static func sheet(_ s: DemoScene) throws {
        let part = try part(s)
        let sheet = Sheet(
            size: .a4, orientation: .landscape, projection: .third, title: titleBlock(),
            scale: DrawingScale.one.label)
        let top = try s.require(Drawing.topView(of: part), "top view")
        let front = try s.require(Drawing.frontView(of: part), "front view")

        let writer = DXFWriter()
        sheet.render(into: writer)
        writer.collectFromDrawing(top, translate: SIMD2(80, 130), scale: 1)
        writer.collectFromDrawing(front, translate: SIMD2(190, 130), scale: 1)
        let url = s.temporaryURL("sheet.dxf")
        try writer.write(to: url)
        try draw(s, DXFReadBack(url: url), at: .zero, Paint.white)

        let pdf = s.temporaryURL("sheet.pdf")
        try Exporter.writePDF(
            sheet: sheet, body: { $0.collectFromDrawing(top, translate: SIMD2(80, 130)) },
            to: pdf)
        let svg = s.temporaryURL("sheet.svg")
        try Exporter.writeSVG(
            sheet: sheet, body: { $0.collectFromDrawing(top, translate: SIMD2(80, 130)) },
            to: svg)
        let frame = sheet.innerFrame
        s.note(
            "A4 \(sheet.orientation) sheet, \(sheet.projection.rawValue) angle, "
                + "\(Int(sheet.dimensions.x)) x \(Int(sheet.dimensions.y)) mm, inner frame to "
                + "\(Int(frame.max.x)) x \(Int(frame.max.y)); PDF \(s.fileSize(pdf, "PDF")) and "
                + "SVG \(s.fileSize(svg, "SVG")) bytes")
    }

    private static func pdfSvg(_ s: DemoScene) throws {
        let part = try part(s)
        let drawing = try s.require(Drawing.isometricView(of: part), "isometric view")
        try s.add(drawing: drawing, Paint.white, "isometric view")

        let pdf = s.temporaryURL("view.pdf")
        try Exporter.writePDF(drawing: drawing, to: pdf, pageSize: Exporter.pdfA4Landscape)
        let svg = s.temporaryURL("view.svg")
        try Exporter.writeSVG(drawing: drawing, to: svg)

        let pageWriter = PDFWriter(pageSize: Exporter.pdfA3Landscape)
        pageWriter.collectFromDrawing(drawing, translate: SIMD2(200, 200), scale: 2)
        pageWriter.collectFromDrawing(drawing.transformed(translate: SIMD2(600, 200), scale: 1))
        pageWriter.addCircle(centre: SIMD2(100, 100), radius: 30)
        pageWriter.addText("A3", at: SIMD2(40, 40), height: 8)
        let second = s.temporaryURL("writer.pdf")
        try pageWriter.write(to: second)

        let vector = SVGWriter()
        vector.collectFromDrawing(drawing)
        vector.addCircle(centre: .zero, radius: 30)
        vector.addArc(centre: .zero, radius: 40, startAngleDeg: 0, endAngleDeg: 90)
        let third = s.temporaryURL("writer.svg")
        try vector.write(to: third)

        let document = try s.require(CGPDFDocument(second as CFURL), "readable PDF")
        let box = try s.require(document.page(at: 1)?.getBoxRect(.mediaBox), "page box")
        let markup = try String(contentsOf: third, encoding: .utf8)
        s.expect(markup.contains("<svg") && markup.contains("</svg>"), "an SVG document")
        let counts = vector.entityCounts
        s.note(
            "PDF \(s.fileSize(pdf, "PDF")) bytes, A3 page \(Int(box.width)) x \(Int(box.height)) pt; "
                + "SVG \(s.fileSize(svg, "SVG")) bytes, writer SVG with \(counts.polylines) "
                + "polylines, \(counts.circles) circle, \(counts.arcs) arc; PDF writer "
                + "\(pageWriter.entityCounts.polylines) polylines")
    }

    private static func pixmap(_ s: DemoScene) throws {
        let image = try s.require(PixMap(), "pixmap")
        let side = 16
        s.expect(image.initTrash(format: .rgba, width: side, height: side), "an image")
        for y in 0..<side {
            for x in 0..<side {
                let ring = hypot(Double(x) - 7.5, Double(y) - 7.5)
                image.setPixel(
                    at: x, y: y,
                    color: Color(
                        red: Double(x) / 15, green: Double(y) / 15, blue: ring < 5 ? 1 : 0.1,
                        alpha: 1))
            }
        }
        func show(_ pixels: PixMap, at origin: Double) throws {
            for y in 0..<pixels.height {
                for x in 0..<pixels.width {
                    let c = pixels.pixel(at: x, y: y)
                    let box = Shape.box(
                        origin: SIMD3(origin + Double(x), Double(y), 0), width: 0.9, height: 0.9,
                        depth: 0.5)
                    try s.add(
                        box, SIMD4(Float(c.red), Float(c.green), Float(c.blue), 1), "pixel")
                }
            }
        }
        try show(image, at: 0)
        let copy = try s.require(PixMap(), "copy")
        s.expect(copy.initCopy(from: image), "a copy")
        try show(copy, at: 20)
        let file = s.temporaryURL("image.ppm")
        s.expect(image.save(to: file.path), "a saved PPM file")
        // OCCT built without an image library writes PPM, but cannot load files or adjust
        // gamma, so both report false here.
        let again = try s.require(PixMap(), "loaded image")
        let loaded = again.load(from: file.path)
        let adjusted = copy.adjustGamma(2.2)
        image.clear()
        s.note(
            "\(copy.width) x \(copy.height), \(copy.format.bytesPerPixel) bytes per pixel, top down "
                + "\(PixMap.isTopDownDefault); PPM \(s.fileSize(file, "PPM")) bytes, loaded "
                + "\(loaded), gamma \(adjusted), cleared \(image.isEmpty)")
    }
}
