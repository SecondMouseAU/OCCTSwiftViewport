// DocumentNoteDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Document-XCAF-Notes.md: notes and clipping planes, saved views, visual
// materials, the assembly graph, and the variables, directories and units of a document.

import Foundation
import OCCTSwift
import simd

@MainActor
enum DocumentNoteDemos {
    static let all: [Demo] = [
        Demo(.documentNotes, "notes", "Notes and Clipping Planes", notes),
        Demo(.documentNotes, "views", "Saved Views", views),
        Demo(.documentNotes, "materials", "Visual Materials", materials),
        Demo(.documentNotes, "graph", "Assembly Graph", graph),
        Demo(.documentNotes, "variables", "Variables and Units", variables),
    ]

    private static func notes(_ s: DemoScene) throws {
        let (document, _, plate, _) = try DocumentAssemblyDemos.build(s)
        let shape = try s.require(document.node(at: plate)?.shape, "plate")
        try s.add(shape, Paint.translucent(Paint.steel, 0.5), "annotated plate")

        let comment = try s.require(
            document.notesToolCreateComment(
                userName: "ed", timeStamp: "2026-01-01T12:00:00", comment: "check this face"),
            "comment")
        _ = try s.require(
            document.notesToolCreateBalloon(userName: "ed", timeStamp: "now", comment: "1"),
            "balloon")
        let blob: [UInt8] = Array("measured 12.5".utf8)
        let data = try s.require(
            document.notesToolCreateBinData(
                userName: "ed", timeStamp: "now", title: "measurement", mimeType: "text/plain",
                data: blob),
            "binary note")
        let made = document.notesToolNoteCount
        let orphans = document.notesToolOrphanNoteCount
        // Read while the notes exist: the values go with them.
        let text = try s.require(comment.noteCommentText, "comment text")
        let author = try s.require(comment.noteUserName, "comment author")
        let bytes = data.noteBinDataSize
        s.expect(Int(bytes) == blob.count, "the binary data back")

        let note = try s.require(NoteObject(), "note object")
        note.setPlane(originX: 1, originY: 1, originZ: 3, normalX: 0, normalY: 0, normalZ: 1)
        note.setPoint(x: 2, y: 1, z: 0.6)
        note.setPresentation(
            try s.require(
                Shape.cylinder(radius: 0.3, height: 1)?.translated(by: SIMD3(1, 1, 3)),
                "note presentation"))
        let from = SIMD3(note.point.x, note.point.y, note.point.z)
        let origin = SIMD3(note.planeOrigin.x, note.planeOrigin.y, note.planeOrigin.z)
        s.marker(from, Paint.yellow, radius: 0.2)
        try s.line([from, origin], Paint.yellow, "leader")
        try s.add(note.presentation, Paint.orange, "note presentation")
        let flags = "\(note.hasPlane) \(note.hasPoint) \(note.hasPointText)"
        note.reset()

        let cut = try s.require(
            document.clippingPlaneToolAdd(
                originX: -1.5, originY: 0, originZ: 0, normalX: 1, normalY: 0, normalZ: 0,
                name: "section", capping: true), "clipping plane")
        let plane = try s.require(document.clippingPlaneToolGet(cut), "plane values")
        s.expect(document.clippingPlaneToolIsClipPlane(cut), "a clipping plane label")
        try s.line(
            [
                SIMD3(plane.originX, -3, -1), SIMD3(plane.originX, 3, -1),
                SIMD3(plane.originX, 3, 3), SIMD3(plane.originX, -3, 3),
                SIMD3(plane.originX, -3, -1),
            ], Paint.red, "clipping plane")
        let removedPlane = document.clippingPlaneToolRemove(cut)

        let deleted = document.notesToolDeleteNote(comment)
        let orphaned = document.notesToolDeleteOrphanNotes()
        let rest = document.notesToolDeleteAllNotes()
        s.expect(made == 3, "three notes")
        s.note(
            "\(made) notes (\(orphans) orphans), comment text \"\(text)\" by \(author), "
                + "\(bytes) bytes of data; object "
                + "plane/point/text \(flags); capping \(plane.capping), plane removed "
                + "\(removedPlane); deleted \(deleted), \(orphaned) orphans, \(rest) rest")
    }

    private static func views(_ s: DemoScene) throws {
        let part = try s.require(Shape.box(width: 3, height: 3, depth: 3), "part")
        try s.add(part, Paint.steel, "part")
        let cameras: [(String, SIMD3<Double>, SIMD3<Double>, ViewObject.ProjectionType)] = [
            ("front", SIMD3(0, 1, 0), SIMD3(0, 0, 1), .parallel),
            ("side", SIMD3(-1, 0, 0), SIMD3(0, 0, 1), .parallel),
            ("corner", simd_normalize(SIMD3(-1, -1, -1)), SIMD3(0, 0, 1), .central),
        ]
        var summaries: [String] = []
        for (i, camera) in cameras.enumerated() {
            let view = try s.require(ViewObject(), "view")
            view.setName(camera.0)
            view.setType(camera.3)
            view.setViewDirection(x: camera.1.x, y: camera.1.y, z: camera.1.z)
            view.setUpDirection(x: camera.2.x, y: camera.2.y, z: camera.2.z)
            view.setWindowHorizontalSize(3)
            view.setWindowVerticalSize(2)
            view.setFrontPlaneDistance(5)
            view.setBackPlaneDistance(9)

            let direction = SIMD3(view.viewDirection.x, view.viewDirection.y, view.viewDirection.z)
            let up = SIMD3(view.upDirection.x, view.upDirection.y, view.upDirection.z)
            let right = simd_normalize(simd_cross(direction, up))
            let top = simd_normalize(simd_cross(right, direction))
            // The camera sits back along its view direction; the window is drawn at the
            // front clipping plane, the far one at the back plane.
            let eye = -direction * 8
            func window(_ distance: Double) -> [SIMD3<Double>] {
                let centre = eye + direction * distance
                let h = right * (view.windowHorizontalSize / 2)
                let v = top * (view.windowVerticalSize / 2)
                return [centre - h - v, centre + h - v, centre + h + v, centre - h + v]
            }
            let near = window(view.frontPlaneDistance)
            let far = window(view.backPlaneDistance)
            var lines = [near + [near[0]], far + [far[0]]]
            lines += (0..<4).map { [eye, near[$0], far[$0]] }
            try s.lines(lines, Paint.series(i), "view frustum \(camera.0)")
            summaries.append(
                "\(view.name ?? "?") \(view.type) front \(view.hasFrontPlaneClipping) back "
                    + "\(view.hasBackPlaneClipping)")
            view.unsetFrontPlaneClipping()
            view.unsetBackPlaneClipping()
            s.expect(
                !view.hasFrontPlaneClipping && !view.hasBackPlaneClipping, "clipping planes unset")
        }
        s.note(summaries.joined(separator: "; "))
    }

    private static func materials(_ s: DemoScene) throws {
        func ball(_ color: (red: Double, green: Double, blue: Double), _ alpha: Float, _ i: Int)
            throws
        {
            try s.add(
                Shape.sphere(radius: 1), SIMD4(Float(color.red), Float(color.green), Float(color.blue), alpha),
                at: SIMD3(Double(i) * 2.5, 0, 0), "material ball \(i)")
        }
        var common = VisMaterialCommon()
        common.diffuseColor = (0.9, 0.3, 0.2)
        common.ambientColor = (0.2, 0.1, 0.1)
        common.specularColor = (1, 1, 1)
        common.emissiveColor = (0, 0, 0)
        common.shininess = 0.7
        common.transparency = 0.0
        common.isDefined = true
        var pbr = VisMaterialPBR()
        pbr.baseColor = (0.2, 0.6, 0.9)
        pbr.baseColorAlpha = 1
        pbr.metallic = 0.8
        pbr.roughness = 0.25
        pbr.refractionIndex = 1.5
        pbr.emissionColor = (0, 0, 0)
        pbr.isDefined = true
        var style = PresentationStyle(
            surfaceRed: 0.3, surfaceGreen: 0.8, surfaceBlue: 0.3, surfaceAlpha: 0.6)
        style.curveColor = (0, 0, 0)
        style.isVisible = true
        try ball(common.diffuseColor, 1 - common.transparency, 0)
        try ball(pbr.baseColor, pbr.baseColorAlpha, 1)
        try ball(try s.require(style.surfaceColor, "surface colour"), style.surfaceAlpha, 2)

        let empty = PresentationStyle()
        s.expect(
            common.isEqual(to: common) && pbr.isEqual(to: pbr) && style.isEqual(to: style),
            "each material equal to itself")
        s.note(
            "common shininess \(common.shininess), PBR metallic \(pbr.metallic) roughness "
                + "\(pbr.roughness); style empty \(style.isEmpty), default empty \(empty.isEmpty), "
                + "equal \(style.isEqual(to: empty))")
    }

    private static func graph(_ s: DemoScene) throws {
        let (document, assembly, plate, _) = try DocumentAssemblyDemos.build(s)
        let graph = try s.require(AssemblyGraph(document: document), "assembly graph")
        var kinds: [String] = []
        for i in 1...max(graph.nodeCount, 1) {
            if let type = graph.nodeType(at: i) { kinds.append("\(type)") }
        }
        let root = try s.require(document.node(at: assembly), "assembly label")
        try s.add(labelTree: root, at: SIMD2(0, 0))

        let item = AssemblyItemId("0:1:1:1/0:1:1:2")
        let same = AssemblyItemId("0:1:1:1/0:1:1:2")
        let bad = AssemblyItemId("")
        let shape = try s.require(document.node(at: plate)?.shape, "plate shape")
        let map = try s.require(document.createLabel(), "map label")
        s.expect(map.setShapeMapTool(), "a shape map")
        _ = map.shapeMapToolSetShape(shape)
        let face = try s.require(shape.subShapes(ofType: .face).first, "a face")
        let inMap = map.shapeMapToolIsSubShape(face)
        try s.add(shape, Paint.blue, at: SIMD3(12, 0, 0), "mapped shape")
        s.note(
            "\(graph.nodeCount) nodes, \(graph.linkCount) links, \(graph.rootCount) roots: "
                + "\(kinds.joined(separator: " ")); item path of \(item.pathCount) valid "
                + "\(item.isValid), equal \(item.isEqual(to: same)), empty valid \(bad.isValid); "
                + "shape map of \(map.shapeMapToolExtent), face in it \(inMap)")
    }

    private static func variables(_ s: DemoScene) throws {
        let document = try s.require(
            TObjApplication.shared?.createDocument() ?? Document.create(), "document")
        TObjApplication.shared?.isVerbose = false
        s.expect(document.createDirectory(at: 100), "a directory")
        let sub = try s.require(document.addSubDirectory(under: 100), "sub directory")
        _ = try s.require(document.makeObjectLabel(under: 100), "object label")

        var values: [Double] = []
        for (i, entry) in [("width", 40.0, "mm"), ("height", 25.0, "mm"), ("angle", 30.0, "deg")]
            .enumerated()
        {
            let tag = 200 + i
            s.expect(document.setVariable(at: tag), "variable \(entry.0)")
            _ = document.setVariableName(entry.0, at: tag)
            _ = document.setVariableValue(entry.1, at: tag)
            _ = document.setVariableUnit(entry.2, at: tag)
            _ = document.setVariableConstant(i == 2, at: tag)
            _ = document.assignExpression(at: tag)
            _ = document.setExpression(at: tag)
            _ = document.setExpressionString("\(entry.0) * 2", at: tag)
            values.append(document.variableValue(at: tag))
        }
        let described = (200...202).map { tag in
            "\(document.variableName(at: tag) ?? "?") \(document.variableUnit(at: tag) ?? "") "
                + "valued \(document.variableIsValued(at: tag)) constant "
                + "\(document.variableIsConstant(at: tag)) assigned "
                + "\(document.variableIsAssigned(at: tag)) = "
                + "\(document.expressionString(at: tag) ?? "?")"
        }
        _ = document.expressionName(at: 200)
        _ = document.desassignExpression(at: 200)

        s.expect(document.setXLink(at: 300), "an external link")
        _ = document.setXLinkDocumentEntry("part.xbf", at: 300)
        _ = document.setXLinkLabelEntry("0:1:1", at: 300)

        DriverTable.initStandard()
        let drivers = DriverTable.exists
        DriverTable.clear()

        let metres = Units.toSI(40, from: "mm")
        let inches = Units.convert(40, from: "mm", to: "in")
        let back = Units.fromSI(metres, to: "mm")
        Units.setLocalSystem(.mdtv)
        let local = Units.toLocalSystem(1, from: "m")
        let metresAgain = Units.fromLocalSystem(local, to: "m")
        let system = Units.localSystem
        Units.setLocalSystem(.si)

        let messenger = try s.require(Messenger(), "messenger")
        let log = s.temporaryURL("messages.log")
        _ = messenger.addFilePrinter(path: log.path, gravity: .info)
        messenger.send("variables defined", gravity: .info)
        let printers = messenger.printerCount
        messenger.removeAllPrinters()

        try s.bars(values, at: SIMD3(0, 0, 0), "variable values")
        try s.bars([metres, inches, back, local], Paint.cyan, at: SIMD3(0, 6, 0), "conversions")
        s.note(
            described.joined(separator: "; ") + "; sub directory \(sub), has directory "
                + "\(document.hasDirectory(at: 100)); link "
                + "\(document.xLinkDocumentEntry(at: 300) ?? "?") "
                + "\(document.xLinkLabelEntry(at: 300) ?? "?"); dimensions "
                + "\(document.dimTolToolDimensionCount), tolerances "
                + "\(document.dimTolToolToleranceCount); drivers \(drivers); 40 mm = "
                + "\(s.num(metres, "metres", digits: 3)) m = \(s.num(inches, "inches", digits: 3)) in; "
                + "1 m is \(s.num(local, "local")) in \(system) (back \(s.num(metresAgain, "metres"))); "
                + "\(printers) printer, log \(s.fileSize(log, "message log")) bytes")
    }
}
