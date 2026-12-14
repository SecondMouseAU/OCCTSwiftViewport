// DocumentNamingDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Document.md: the attributes a label holds, and the naming history that
// traces a shape through modelling steps with undo and redo.

import Foundation
import OCCTSwift
import simd

@MainActor
enum DocumentNamingDemos {
    static let all: [Demo] = [
        Demo(.documentAttributes, "naming", "Naming History and Undo", naming),
        Demo(.documentAttributes, "labels", "Label Attributes", labels),
    ]

    private static func naming(_ s: DemoScene) throws {
        let document = try s.require(Document.create(), "document")
        document.setUndoLimit(10)
        let node = try s.require(document.createLabel(), "label")
        let box = try s.require(Shape.box(width: 8, height: 6, depth: 4), "box")
        document.openTransaction()
        s.expect(
            document.recordNaming(on: node, evolution: .primitive, newShape: box),
            "the box recorded")
        s.expect(document.commitTransaction(), "a commit")

        // A selection is a face remembered by its history, found again later.
        let pick = try s.require(document.createLabel(), "selection label")
        let face = try s.require(Shape.fromFace(box.faces()[0]), "face")
        let selected = document.selectShape(face, context: box, on: pick)
        let resolved = try s.require(document.resolveShape(on: pick), "resolved selection")
        try s.add(resolved, Paint.orange, at: SIMD3(0, 0, 8), "resolved face")

        document.openTransaction()
        let rounded = try s.require(box.filleted(radius: 1), "filleted box")
        document.recordNaming(on: node, evolution: .modify, oldShape: box, newShape: rounded)
        document.setModified(node)
        let modified = document.isModified(node)
        _ = document.commitTransaction()
        document.clearModified()

        let current = try s.require(document.currentShape(on: node), "current shape")
        let stored = try s.require(document.storedShape(on: node), "stored shape")
        try s.add(box, Paint.translucent(Paint.grey, 0.4), at: SIMD3(-14, 0, 0), "first")
        try s.add(current, Paint.green, "current shape")
        let forward = document.tracedForward(from: box, scope: node)
        let backward = document.tracedBackward(from: stored, scope: node)
        let history = document.namingHistory(on: node)
        let entries = history.map {
            "\($0.evolution) old \($0.hasOldShape) new \($0.hasNewShape)"
                + ($0.isModification ? " modification" : "")
        }
        let latest = document.namingEvolution(on: node)

        // Undo takes the last transaction back and redo returns it.
        let undos = document.availableUndos
        let undone = document.undo()
        let afterUndo = try s.require(document.currentShape(on: node), "shape after undo")
        try s.add(afterUndo, Paint.blue, at: SIMD3(14, 0, 0), "after undo")
        let redos = document.availableRedos
        let redone = document.redo()

        // Deleting and generating are the other evolutions.
        let other = try s.require(document.createLabel(), "label")
        let generated: [NamingEvolution] = [.generated, .selected, .delete]
        for evolution in generated {
            document.recordNaming(
                on: other, evolution: evolution,
                oldShape: evolution == .delete ? box : nil,
                newShape: evolution == .delete ? nil : box)
        }
        s.expect(undone && redone && selected, "undo, redo and selection")
        s.note(
            "history \(entries); latest \(latest.map { "\($0)" } ?? "?"), modified \(modified); "
                + "\(forward.count) traced forward, \(backward.count) back; undo limit "
                + "\(document.undoLimit), \(undos) undos then \(redos) redos")
    }

    private static func labels(_ s: DemoScene) throws {
        let document = try s.require(Document.create(), "document")
        func label() throws -> AssemblyNode {
            try s.require(document.createLabel(), "label")
        }
        var good: [Bool] = []

        let values = try label()
        good.append(values.setInteger(42))
        good.append(values.setReal(2.5))
        good.append(values.setAsciiString("plate"))
        good.append(values.initIntegerArray(lower: 1, upper: 3))
        for i in 1...3 {
            good.append(values.setIntegerArrayValue(at: Int32(i), value: Int32(i * i)))
        }
        good.append(values.initRealArray(lower: 0, upper: 3))
        for i in 0...3 {
            good.append(values.setRealArrayValue(at: Int32(i), value: 1 + Double(i) * 0.5))
        }
        good.append(values.setNamedInteger("holes", value: 4))
        good.append(values.setNamedReal("mass", value: 1.25))
        good.append(values.setNamedString("finish", value: "anodised"))
        good.append(values.setNoteComment(userName: "demo", timeStamp: "now", comment: "noted"))
        good.append(values.setComment("checked"))

        // A point, axis or plane attribute is stored as the label's shape, so each has its own.
        good.append(try label().setPointAttribute(x: 0, y: 0, z: 7))
        good.append(
            try label().setAxisAttribute(
                originX: 0, originY: 0, originZ: 0, directionX: 0, directionY: 0, directionZ: 1))
        good.append(
            try label().setPlaneAttribute(
                originX: 0, originY: 0, originZ: 5, normalX: 0, normalY: 0, normalZ: 1))
        let geometry = try label()
        let cylinder = try s.require(Shape.cylinder(radius: 3, height: 5), "cylinder")
        good.append(geometry.setShapeAttribute(cylinder))
        good.append(geometry.setGeometryType(.cylinder))
        good.append(geometry.setPositionAttribute(x: 8, y: 0, z: 0))
        good.append(geometry.setColorAttribute(red: 0.9, green: 0.5, blue: 0.1))
        good.append(geometry.setTriangulationFromShape(cylinder, deflection: 0.2))

        // Trees, graph links, logbooks and functions join labels to one another.
        let root = try label()
        let child = try label()
        good.append(root.setTreeNode())
        good.append(child.setTreeNode())
        good.append(root.appendTreeChild(child))
        let graph = try label()
        good.append(graph.setGraphNode())
        good.append(graph.graphNodeAddNext(tag: values.tag))
        good.append(graph.setGraphNodeStatus(.succeeded))
        let log = try label()
        good.append(log.setLogbook())
        good.append(log.logbookSetTouched(values))
        let touched = log.logbookIsModified(values)
        good.append(log.logbookClear())
        let function = try label()
        good.append(function.setFunctionAttribute())

        let shape = try s.require(geometry.shapeAttribute(), "stored shape")
        let color = try s.require(geometry.colorAttribute, "stored colour")
        try s.add(
            shape, SIMD4(Float(color.red), Float(color.green), Float(color.blue), 0.6),
            "stored shape")
        let position = try s.require(geometry.positionAttribute(), "stored position")
        s.marker(SIMD3(position.x, position.y, position.z), Paint.red, radius: 0.5)
        try s.bars(
            (1...3).compactMap { values.integerArrayValue(at: Int32($0)).map(Double.init) },
            Paint.blue, at: SIMD3(12, 0, 0), "integer array")

        let failed = good.indices.filter { !good[$0] }
        s.expect(failed.isEmpty, "every store, not \(failed)")
        s.expect(touched && log.logbookIsEmpty, "a logbook that clears")
        s.note(
            "\(good.count) stores; integer \(values.integer ?? 0), real "
                + "\(s.num(values.real, "real")), \(values.asciiString ?? "?"), comment "
                + "\(values.comment ?? "?"), real bounds \(values.realArrayBounds.map { "\($0.lower)...\($0.upper)" } ?? "?")")
        s.note(
            "named: \(values.namedInteger("holes") ?? 0) \(values.namedString("finish") ?? "?") "
                + "\(s.num(values.namedReal("mass"), "mass")), present "
                + "\(values.hasNamedInteger("holes")); \(geometry.geometryType().map { "\($0)" } ?? "?") "
                + "shape \(geometry.hasShapeAttribute), mesh \(geometry.triangulationNodeCount) "
                + "nodes, \(geometry.triangulationTriangleCount) triangles at "
                + "\(s.num(geometry.triangulationDeflection, "deflection"))")
        s.note(
            "tree: \(root.treeNodeChildCount) child, depth \(child.treeNodeDepth), father "
                + "\(child.treeNodeHasFather), first \(root.treeNodeFirstChild != nil), next "
                + "\(child.treeNodeNext != nil); graph "
                + "\(graph.graphNodeStatus().map { "\($0)" } ?? "?"), function failed "
                + "\(function.functionIsFailed)")
    }
}
