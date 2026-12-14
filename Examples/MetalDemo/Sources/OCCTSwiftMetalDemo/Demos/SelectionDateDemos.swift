// SelectionDateDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Selection.md and DateTime.md: the kernel's own picking and ray casting, a
// bill of materials, and dates and periods.

import Foundation
import OCCTSwift
import simd

@MainActor
enum SelectionDateDemos {
    static let all: [Demo] = [
        Demo(.selectionDates, "picking", "Picking and Ray Casts", picking),
        Demo(.selectionDates, "bom", "Bill of Materials", view: .top, billOfMaterials),
        Demo(.selectionDates, "dates", "Dates and Periods", view: .front, dates),
    ]

    private static func picking(_ s: DemoScene) throws {
        let box = try s.require(Shape.box(width: 8, height: 8, depth: 8), "box")
        let ball = try s.require(Shape.sphere(radius: 3)?.translated(by: SIMD3(12, 0, 0)), "ball")
        try s.add(box, Paint.translucent(Paint.steel, 0.4), "box")
        try s.add(ball, Paint.translucent(Paint.blue, 0.4), "ball")

        // Rays through both solids, with every hit and its normal.
        var hits: [RayHit] = []
        for z in [-2.0, 0.0, 2.0] {
            let origin = SIMD3(-10.0, 0.5, z)
            try s.line([origin, SIMD3(20, 0.5, z)], Paint.grey, "ray")
            for shape in [box, ball] {
                for hit in shape.raycast(origin: origin, direction: SIMD3(1, 0, 0)) {
                    hits.append(hit)
                    s.marker(hit.point, Paint.red, radius: 0.25)
                    if hit.normalDefined {
                        try s.line([hit.point, hit.point + hit.normal * 2], Paint.yellow, "normal")
                    }
                }
            }
        }
        s.expect(hits.count >= 8, "a hit on every side the rays cross")
        let nearest = try s.require(
            box.raycastNearest(origin: SIMD3(-10, 0.5, 0), direction: SIMD3(1, 0, 0)),
            "nearest hit")

        // The selector picks at a pixel of a camera's view, or inside a rectangle or polygon.
        let camera = Camera()
        camera.eye = SIMD3(5, 0, 60)
        camera.center = SIMD3(5, 0, 0)
        camera.up = SIMD3(0, 1, 0)
        camera.projectionType = .orthographic
        camera.scale = 30
        let size = SIMD2<Double>(400, 400)
        let selector = Selector()
        selector.add(shape: box, id: 1)
        selector.add(shape: ball, id: 2)
        selector.activateMode(.face, for: 1)
        selector.activateMode(.face, for: 2)
        selector.pixelTolerance = 4
        let ndc = camera.project(SIMD3(0, 0, 4))
        let pixel = SIMD2((ndc.x + 1) / 2 * size.x, (1 - ndc.y) / 2 * size.y)
        let atPixel = selector.pick(at: pixel, camera: camera, viewSize: size)
        let inRect = selector.pick(
            rect: (min: SIMD2(0, 0), max: size), camera: camera, viewSize: size)
        let inPolygon = selector.pick(
            polygon: [SIMD2(0, 0), SIMD2(400, 0), SIMD2(200, 400)], camera: camera,
            viewSize: size)
        for pick in atPixel {
            s.marker(pick.point, Paint.green, radius: 0.5)
        }
        s.expect(!atPixel.isEmpty, "a pick on the box")
        let active = selector.isModeActive(.face, for: 1)
        selector.deactivateMode(.face, for: 1)
        selector.remove(id: 2)
        selector.clearAll()
        s.note(
            "\(hits.count) hits on faces \(Set(hits.map(\.faceIndex)).sorted()), nearest at "
                + "\(s.num(nearest.distance, "distance")); \(box.faceCount) faces; picked "
                + "\(atPixel.count) at the pixel, \(inRect.count) in the rectangle, "
                + "\(inPolygon.count) in the polygon; face mode was \(active)")
    }

    private static func billOfMaterials(_ s: DemoScene) throws {
        let bom = BillOfMaterials(
            items: [
                .init(
                    number: 1, partNumber: "BRK-100", description: "Bracket", quantity: 2,
                    material: "Steel", mass: 0.42, notes: "zinc"),
                .init(
                    number: 2, partNumber: "PIN-008", description: "Pin", quantity: 4,
                    material: "Brass", mass: 0.03, notes: nil),
                .init(
                    number: 3, partNumber: nil, description: "Spacer", quantity: 8,
                    material: "Nylon", mass: 0.01, notes: nil),
            ], title: "Assembly BOM")
        let writer = DXFWriter()
        let corner = Sheet(size: .a3, orientation: .landscape, projection: .third)
            .renderBOM(bom, into: writer, at: SIMD2(0, 60), rowHeight: 8)
        let url = s.temporaryURL("bom.dxf")
        try writer.write(to: url)
        s.fileSize(url, "DXF")
        let read = try DXFReadBack(url: url)
        s.expect(!read.texts.isEmpty, "table text in the file")
        for path in read.paths {
            try s.outline(path.map { $0 * 0.2 }, Paint.grey, closed: false)
        }
        // The viewport draws no text, so each cell's text is a bar of its length.
        for text in read.texts {
            let start = text.position * 0.2
            let length = Double(text.text.count) * text.height * 0.1
            try s.outline(
                [start, start + SIMD2(length, 0)], Paint.cyan, z: 0.05, closed: false)
        }
        s.note(
            "\(bom.items.count) items, \(read.texts.count) cells, table ends at "
                + "(\(s.num(corner.x, "x")), \(s.num(corner.y, "y"))); first cells "
                + read.texts.prefix(4).map(\.text).joined(separator: ", "))
    }

    private static func dates(_ s: DemoScene) throws {
        let start = try s.require(OCCTDate(month: 1, day: 28, year: 2028, hour: 9), "start date")
        let tasks = [(6, 0), (12, 12), (30, 6)]
        var cursor = start
        var row = 0.0
        var labels: [String] = []
        for (days, hours) in tasks {
            let length = try s.require(Period(days: days, hours: hours), "period")
            let end = cursor + length
            let offset = Double(start.difference(to: cursor).totalSeconds) / 86_400
            let width = Double(cursor.difference(to: end).totalSeconds) / 86_400
            try s.add(
                Shape.box(origin: SIMD3(offset, 0, -row * 4), width: width, height: 1, depth: 3),
                Paint.series(Int(row)), "task bar")
            labels.append("\(end.year)-\(end.month)-\(end.day) \(end.hour):\(end.minute)")
            cursor = end
            row += 1
        }
        let total = try s.require(Period(totalSeconds: 0), "zero period")
            + (try s.require(Period(days: 48, hours: 18), "total period"))
        let back = try s.require(cursor - total, "start again")
        s.expect(start.adding(total) == cursor, "adding the total to reach the end")
        s.expect(back == start && start < cursor, "the periods to add up")
        let components = cursor.components
        s.expect(
            OCCTDate.isValid(
                month: components.month, day: components.day, year: components.year),
            "a valid end date")
        s.note(
            "ends \(labels.joined(separator: ", ")); leap \(start.year) "
                + "\(OCCTDate.isLeap(year: start.year)); epoch \(OCCTDate.epoch.year); total "
                + "\(total.totalSeconds) s")
    }
}
