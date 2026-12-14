// ExchangeDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Exporter.md and the import section of Shape.md: every format written, and
// loaded back where OCCTSwift has a reader for it.

import Foundation
import OCCTSwift
import simd

@MainActor
enum ExchangeDemos {
    static let all: [Demo] = [
        Demo(.exchange, "roundTrip", "Format Round Trips", roundTrip),
        Demo(.exchange, "stepOptions", "STEP and IGES Options", stepOptions),
        Demo(.exchange, "inMemory", "In-memory and Binary Data", inMemory),
        Demo(.exchange, "assembly", "STEP Assembly", assembly),
        Demo(.exchange, "progress", "Progress, Cancellation and Roots", progress),
    ]

    /// A bracket with a hole, so a format that loses faces or units is visible.
    private static func part(_ s: DemoScene) throws -> Shape {
        let block = try s.require(Shape.box(width: 3, height: 2, depth: 1), "block")
        let drill = try s.require(
            Shape.cylinder(radius: 0.6, height: 4)?.translated(by: SIMD3(0.6, 0, -2)), "drill")
        return try s.require(block.subtracting(drill), "part")
    }

    private static func roundTrip(_ s: DemoScene) throws {
        let part = try part(s)
        let volume = try s.require(part.volume, "volume")
        try s.add(part, Paint.white, at: SIMD3(0, 0, 0), "original")

        let step = s.temporaryURL("part.step")
        let iges = s.temporaryURL("part.igs")
        let brep = s.temporaryURL("part.brep")
        let stl = s.temporaryURL("part.stl")
        let obj = s.temporaryURL("part.obj")
        let ply = s.temporaryURL("part.ply")
        let glb = s.temporaryURL("part.glb")
        try part.writeSTEP(to: step, name: "bracket")
        try part.writeIGES(to: iges)
        try part.writeBREP(to: brep)
        try part.writeSTL(to: stl, deflection: 0.02)
        try part.writeOBJ(to: obj, deflection: 0.02)
        try part.writePLY(to: ply, deflection: 0.02)
        try Exporter.writeGLTF(shape: part, to: glb, binary: true, deflection: 0.02)

        let loaded: [(String, Shape)] = [
            ("STEP", try Shape.load(from: step)),
            ("IGES", try Shape.loadIGES(from: iges)),
            ("BREP", try Shape.loadBREP(from: brep)),
            ("STL", try Shape.loadSTL(from: stl)),
            ("OBJ", try Shape.loadOBJ(from: obj)),
        ]
        var faces: [String] = []
        for (i, entry) in loaded.enumerated() {
            let slot = i + 1
            try s.add(
                entry.1, Paint.series(i),
                at: SIMD3(Double(slot % 3) * 4.5, Double(slot / 3) * 3.5, 0),
                "shape read from \(entry.0)")
            faces.append("\(entry.0) \(entry.1.faces().count)")
        }
        let exact = loaded[0].1.volume ?? 0
        s.expect(abs(exact - volume) < 1e-3, "STEP to keep the volume, \(s.num(exact, "STEP volume"))")
        let sizes = [ply, glb].map { s.fileSize($0, $0.pathExtension) }
        s.note(
            "faces read back: \(faces.joined(separator: ", ")) (from "
                + "\(part.faces().count)); PLY \(sizes[0]) bytes, GLB \(sizes[1]) bytes")
    }

    private static func stepOptions(_ s: DemoScene) throws {
        let part = try part(s)
        let ball = try s.require(
            Shape.sphere(radius: 0.8)?.translated(by: SIMD3(4, 0, 0)), "ball")

        let typed = s.temporaryURL("typed.step")
        try part.writeSTEP(to: typed, modelType: .manifoldSolidBrep)
        let coarse = s.temporaryURL("coarse.step")
        try part.writeSTEP(to: coarse, modelType: .asIs, tolerance: 0.01)
        let clean = s.temporaryURL("clean.step")
        try part.writeSTEPCleanDuplicates(to: clean)
        let optimised = s.temporaryURL("optimised.step")
        try Exporter.optimizeSTEP(input: typed, output: optimised)

        let millimetres = s.temporaryURL("mm.igs")
        try part.writeIGES(to: millimetres, unit: "MM")
        let inches = s.temporaryURL("inches.igs")
        try Exporter.writeIGES(shape: part, to: inches, unit: "IN")
        let asBRep = s.temporaryURL("brep.igs")
        try part.writeIGESBRep(to: asBRep)
        let several = s.temporaryURL("several.igs")
        try Exporter.writeIGES(shapes: [part, ball], to: several)

        let watched = Watcher()
        let again = try Shape.loadSTEP(from: typed, progress: watched)
        try s.add(again, Paint.blue, at: .zero, "STEP read with progress")
        let roots = Shape.stepRootCount(url: typed)
        let first = try Shape.loadSTEPRoot(from: typed, rootIndex: 1)
        try s.add(first, Paint.green, at: SIMD3(0, 4, 0), "first STEP root")
        let robust = try Shape.loadRobust(from: clean)
        try s.add(robust, Paint.orange, at: SIMD3(0, 8, 0), "robust load")
        let report = try Shape.loadWithDiagnostics(from: clean)
        let both = try Shape.loadIGES(from: several)
        try s.add(both, Paint.purple, at: SIMD3(6, 0, 0), "two shapes from IGES")
        let igesRoot = try Shape.loadIGESRoot(from: several, rootIndex: 1)
        try s.add(igesRoot, Paint.cyan, at: SIMD3(6, 4, 0), "first IGES root")
        let visible = try Shape.loadIGESVisible(from: millimetres)
        try s.add(visible, Paint.yellow, at: SIMD3(6, 8, 0), "visible IGES entities")

        s.expect(roots >= 1, "a STEP root")
        let sizes = [typed, coarse, clean, optimised, millimetres, asBRep].map {
            "\($0.lastPathComponent) \(s.fileSize($0, $0.lastPathComponent))"
        }
        s.note(
            "\(roots) STEP root, \(watched.count) progress reports, sewing "
                + "\(report.sewingApplied), healing \(report.healingApplied); bytes: "
                + sizes.joined(separator: ", "))
    }

    private static func inMemory(_ s: DemoScene) throws {
        let part = try part(s)
        let data: [(String, Data)] = [
            ("STL", try part.stlData(deflection: 0.02)),
            ("STEP", try part.stepData(name: "bracket")),
            ("IGES", try part.igesData()),
            ("BREP", try part.brepData(withTriangles: false)),
            ("binary", try s.require(part.toBinaryData(), "binary data")),
        ]
        let fromData = try s.require(Shape.fromBinaryData(data[4].1), "shape from binary data")
        try s.add(fromData, Paint.blue, at: .zero, "shape from binary data")
        let file = s.temporaryURL("part.bin")
        s.expect(part.writeBinary(to: file), "a binary file")
        let fromFile = try s.require(Shape.loadBinary(from: file), "shape from binary file")
        try s.add(fromFile, Paint.green, at: SIMD3(4.5, 0, 0), "shape from binary file")
        try s.bars(data.map { Double($0.1.count) }, Paint.orange, at: SIMD3(0, 4, 0), height: 3)
        s.note(
            "bytes: " + data.map { "\($0.0) \($0.1.count)" }.joined(separator: ", "))
    }

    private static func assembly(_ s: DemoScene) throws {
        let part = try part(s)
        let pin = try s.require(Shape.cylinder(radius: 0.4, height: 2), "pin")
        let document = try s.require(Document.create(), "document")
        let partLabel = document.addShape(part, makeAssembly: false)
        let pinLabel = document.addShape(pin, makeAssembly: false)
        let assembly = document.newShapeLabel()
        document.addComponent(assemblyLabelId: assembly, shapeLabelId: partLabel)
        document.addComponent(
            assemblyLabelId: assembly, shapeLabelId: pinLabel, translation: (0.6, 0, -1))
        document.addComponent(
            assemblyLabelId: assembly, shapeLabelId: partLabel, translation: (0, 3, 0))
        document.updateAssemblies()

        let url = s.temporaryURL("assembly.step")
        try Exporter.writeSTEPAssembly(document, to: url)
        let back = try s.require(
            Document.loadSTEP(from: url, modes: STEPReaderModes(color: true, name: true)),
            "document read back")

        var instances = 0
        func show(_ node: AssemblyNode) throws {
            if node.isAssembly {
                for child in node.children { try show(child) }
            } else if let shape = node.shape {
                try s.add(shape, Paint.series(instances), at: .zero, "component \(instances)")
                instances += 1
            }
        }
        for node in back.rootNodes { try show(node) }
        s.expect(instances == 3, "3 components back, not \(instances)")
        s.note(
            "\(document.shapeCount) shapes written, \(back.shapeCount) read, "
                + "\(back.freeShapeCount) free, \(instances) component instances, "
                + "\(s.fileSize(url, "assembly STEP")) bytes")
    }

    private static func progress(_ s: DemoScene) throws {
        let part = try part(s)
        let step = s.temporaryURL("watched.step")
        let iges = s.temporaryURL("watched.igs")
        let writing = Watcher()
        // A watcher that leaves `shouldCancel` to the protocol's default never stops anything.
        try Exporter.writeSTEP(shape: part, to: step, progress: Listener())
        try Exporter.writeSTEP(shape: part, to: step, progress: writing)
        try Exporter.writeIGES(shape: part, to: iges, progress: writing)

        // A watcher that asks to stop ends a read or a write with a `cancelled` error.
        var cancelled: [String] = []
        do {
            _ = try Shape.loadSTEP(fromPath: step.path, progress: Watcher(cancelling: true))
        } catch ImportError.cancelled {
            cancelled.append("import")
        }
        do {
            try Exporter.writeSTEP(
                shape: part, to: s.temporaryURL("stopped.step"),
                progress: Watcher(cancelling: true))
        } catch Exporter.ExportError.cancelled {
            cancelled.append("export")
        }
        s.expect(!cancelled.isEmpty, "a cancelled operation")

        let reading = Watcher()
        let whole = try Shape.loadSTEP(fromPath: step.path, progress: reading)
        try s.add(whole, Paint.blue, "STEP read by path")
        let stepRoots = Shape.stepRootCount(path: step.path)
        let shapes = Shape.stepShapeCount(path: step.path)
        let root = try Shape.loadSTEPRoot(fromPath: step.path, rootIndex: 1)
        try s.add(root, Paint.green, at: SIMD3(0, 4, 0), "STEP root by path")
        let igesRoots = Shape.igesRootCount(path: iges.path)
        let other = try Shape.loadIGESRoot(fromPath: iges.path, rootIndex: 1)
        try s.add(other, Paint.orange, at: SIMD3(0, 8, 0), "IGES root by path")

        let vrml = s.temporaryURL("part.wrl")
        s.expect(
            part.writeVRML(to: vrml, version: 1, deflection: 0.02, representation: .wireFrame),
            "a VRML file")
        let tetrahedron = [
            SIMD3(0.0, 0, 0), SIMD3(3, 0, 0), SIMD3(0, 3, 0), SIMD3(0, 0, 3),
        ]
        let sewn = try s.require(
            Shape.fromMesh(
                points: tetrahedron,
                triangles: [(1, 3, 2), (1, 2, 4), (1, 4, 3), (2, 3, 4)]),
            "shape from a mesh")
        try s.add(sewn, Paint.purple, at: SIMD3(5, 0, 0), "shape from a mesh")

        let messenger = try s.require(Messenger(), "messenger")
        let log = s.temporaryURL("messages.log")
        s.expect(messenger.addFilePrinter(path: log.path, gravity: .warning), "a printer")
        messenger.send("cancelled: \(cancelled.joined(separator: ", "))", gravity: .warning)
        s.note(
            "\(writing.count) reports writing, \(reading.count) reading; cancelled "
                + "\(cancelled.joined(separator: " and ")); STEP \(stepRoots) root, \(shapes) "
                + "shape, IGES \(igesRoots); VRML \(s.fileSize(vrml, "VRML")) bytes; glTF is "
                + "\(MeshCoordinateSystem.gltf), Blender \(MeshCoordinateSystem.blender)")
    }

    private final class Listener: ImportProgress, Sendable {
        func progress(fraction: Double, step: String) {}
    }

    private final class Watcher: ImportProgress, @unchecked Sendable {
        private let lock = NSLock()
        private var reports = 0
        private let cancelling: Bool

        init(cancelling: Bool = false) {
            self.cancelling = cancelling
        }

        var count: Int { lock.withLock { reports } }

        func progress(fraction: Double, step: String) {
            lock.withLock { reports += 1 }
        }

        func shouldCancel() -> Bool { cancelling }
    }
}
