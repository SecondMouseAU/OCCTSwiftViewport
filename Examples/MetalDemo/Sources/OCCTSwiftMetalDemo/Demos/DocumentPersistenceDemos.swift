// DocumentPersistenceDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Document-Persistence-IO.md: OCAF save and load, STEP with reader and
// writer modes, and mesh formats in and out of a document.

import Foundation
import OCCTSwift
import simd

@MainActor
enum DocumentPersistenceDemos {
    static let all: [Demo] = [
        Demo(.documentPersistence, "ocaf", "OCAF Save and Load", ocaf),
        Demo(.documentPersistence, "stepModes", "STEP Reader and Writer Modes", stepModes),
        Demo(.documentPersistence, "meshFormats", "OBJ, PLY, VRML and glTF", meshFormats),
    ]

    private static func draw(
        _ s: DemoScene, _ document: Document, at offset: SIMD3<Double>, _ color: SIMD4<Float>,
        _ what: String
    ) throws -> Int {
        let shapes = document.allShapes()
        for shape in shapes { try s.add(shape, color, at: offset, what) }
        return shapes.count
    }

    private static func ocaf(_ s: DemoScene) throws {
        let (document, _, _, _) = try DocumentAssemblyDemos.build(s)
        _ = document.rootNodes.first?.setName("fixture")
        try _ = draw(s, document, at: .zero, Paint.blue, "shapes before saving")

        document.defineAllFormats()
        let formats = document.readingFormats.count + document.writingFormats.count
        let was = document.storageFormat
        let set = document.setStorageFormat("BinXCAF")
        let file = s.temporaryURL("assembly.xbf")
        let stored = document.saveOCAF(to: file.path)
        let inPlace = document.saveOCAFInPlace()
        let saved = document.isSaved
        let (loaded, status) = Document.loadOCAF(from: file.path)
        let back = try s.require(loaded, "loaded document, status \(status)")
        let shapes = try draw(s, back, at: SIMD3(9, 0, 0), Paint.green, "shapes after loading")

        let xml = try s.require(Document.create(format: "XmlOcaf"), "XML document")
        xml.defineFormatXml()
        xml.defineFormatXmlL()
        xml.defineFormatXmlXCAF()
        xml.defineFormatBin()
        xml.defineFormatBinL()
        xml.defineFormatBinXCAF()
        _ = xml.mainLabel?.setName("xml")

        s.expect(stored == .ok && inPlace == .ok, "both saves, \(stored) and \(inPlace)")
        s.note(
            "\(formats) reader and writer formats; storage \(was ?? "?") then "
                + "\(document.storageFormat ?? "?") (set \(set)), saved \(saved), "
                + "\(s.fileSize(file, "OCAF file")) bytes, loaded \(shapes) shapes; "
                + "\(back.documentCount) document(s) open")
    }

    private static func stepModes(_ s: DemoScene) throws {
        let (document, assembly, plate, pin) = try DocumentAssemblyDemos.build(s)
        document.node(at: assembly)?.setName("fixture")
        document.node(at: plate)?.setColor(.blue)
        document.node(at: pin)?.setColor(.red)
        document.node(at: plate)?.setLayer("plates")

        let full = s.temporaryURL("full.step")
        s.expect(document.writeSTEP(to: full, modelType: .asIs), "a STEP file")
        let bare = s.temporaryURL("bare.step")
        s.expect(
            document.writeSTEP(
                toPath: bare.path,
                modes: STEPWriterModes(color: false, name: false, layer: false, material: false)),
            "a STEP file without attributes")
        let plain = s.temporaryURL("plain.step")
        try document.write(to: plain)

        var colours: [Int] = []
        for (i, url) in [full, bare].enumerated() {
            let back = try s.require(
                Document.loadSTEP(fromPath: url.path, modes: STEPReaderModes()), "read back")
            var shown = 0
            var coloured = 0
            func show(_ node: AssemblyNode) throws {
                if node.isAssembly {
                    for child in node.children { try show(child) }
                } else if let shape = node.shape {
                    let c = node.color ?? node.referredNode?.color
                    if c != nil { coloured += 1 }
                    let paint =
                        c.map { SIMD4(Float($0.red), Float($0.green), Float($0.blue), 1) }
                        ?? Paint.white
                    try s.add(shape, paint, at: SIMD3(Double(i) * 9, 0, 0), "STEP component")
                    shown += 1
                }
            }
            for node in back.rootNodes { try show(node) }
            s.expect(shown == 3, "3 components from \(url.lastPathComponent)")
            colours.append(coloured)
        }
        let watched = try Document.load(from: full)
        let again = try Document.loadSTEP(from: full)
        let progress = try Document.loadSTEP(from: full, modes: STEPReaderModes(), progress: nil)
        try again.writeSTEP(to: s.temporaryURL("again.step"), progress: nil)
        let unit = progress.lengthUnit
        s.expect(colours[0] > colours[1], "colours only with the colour mode on")
        s.note(
            "coloured components \(colours[0]) with modes, \(colours[1]) without; "
                + "\(watched.shapeCount) shapes; unit \(unit?.name ?? "?") "
                + "(\(s.num(unit?.scale, "unit scale", digits: 3))); bytes \(s.fileSize(full, "full")) "
                + "and \(s.fileSize(bare, "bare"))")
    }

    private static func meshFormats(_ s: DemoScene) throws {
        let (document, _, _, _) = try DocumentAssemblyDemos.build(s)
        let obj = s.temporaryURL("assembly.obj")
        s.expect(document.writeOBJ(to: obj, deflection: 0.05), "an OBJ file")
        let ply = s.temporaryURL("assembly.ply")
        s.expect(
            document.writePLY(to: ply, deflection: 0.05, normals: true, colors: true),
            "a PLY file")
        let vrml = s.temporaryURL("assembly.wrl")
        s.expect(document.writeVRML(to: vrml), "a VRML file")
        let glb = s.temporaryURL("assembly.glb")
        s.expect(document.writeGLTF(to: glb, binary: true), "a glTF file")

        let loaded: [(String, Document?)] = [
            ("OBJ", Document.loadOBJ(from: obj)),
            ("OBJ double", Document.loadOBJ(from: obj, singlePrecision: false)),
            (
                "OBJ y up",
                Document.loadOBJ(from: obj, inputCS: .yUp, outputCS: .zUp)
            ),
            ("OBJ by path", Document.loadOBJ(fromPath: obj.path)),
            ("glTF", Document.loadGLTF(from: glb)),
            ("glTF by path", Document.loadGLTF(fromPath: glb.path)),
        ]
        var counts: [String] = []
        for (i, entry) in loaded.enumerated() {
            let back = try s.require(entry.1, entry.0)
            let count = try draw(
                s, back, at: SIMD3(Double(i % 3) * 9, Double(i / 3) * 7, 0), Paint.series(i),
                entry.0)
            counts.append("\(entry.0) \(count)")
        }
        let sizes = [obj, ply, vrml, glb].map { s.fileSize($0, $0.pathExtension) }
        s.note(
            "shapes read: \(counts.joined(separator: ", ")); bytes OBJ \(sizes[0]), PLY "
                + "\(sizes[1]), VRML \(sizes[2]), GLB \(sizes[3])")
    }
}
