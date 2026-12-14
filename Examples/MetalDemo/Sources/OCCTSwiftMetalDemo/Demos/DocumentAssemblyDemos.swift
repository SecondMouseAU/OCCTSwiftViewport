// DocumentAssemblyDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Document.md: assembly structure, components, colours, materials and
// layers, and the label tree underneath.

import Foundation
import OCCTSwift
import simd

@MainActor
enum DocumentAssemblyDemos {
    static let all: [Demo] = [
        Demo(.documentAssembly, "assembly", "Assembly with Colours", assembly),
        Demo(.documentAssembly, "components", "Components and Instances", components),
        Demo(.documentAssembly, "properties", "Shape Properties and Layers", properties),
        Demo(.documentAssembly, "labels", "Label Tree", view: .top, labels),
    ]

    /// A base plate and a pin, placed twice each in one assembly.
    static func build(
        _ s: DemoScene
    ) throws -> (document: Document, assembly: Int64, plate: Int64, pin: Int64) {
        let document = try s.require(Document.create(), "document")
        let plate = try s.require(Shape.box(width: 6, height: 4, depth: 0.6), "plate")
        let pin = try s.require(Shape.cylinder(radius: 0.5, height: 2), "pin")
        let plateLabel = document.addShape(plate, makeAssembly: false)
        let pinLabel = document.addShape(pin, makeAssembly: false)
        let assembly = document.newShapeLabel()
        document.addComponent(assemblyLabelId: assembly, shapeLabelId: plateLabel)
        document.addComponent(
            assemblyLabelId: assembly, shapeLabelId: pinLabel, translation: (-1.5, 0, 0))
        // Twelve values, grouped: the rotation, then the translation.
        document.addComponent(
            assemblyLabelId: assembly, shapeLabelId: pinLabel,
            matrix: [1, 0, 0, 0, 0, -1, 0, 1, 0, 1.5, 1, 1])
        document.updateAssemblies()
        return (document, assembly, plateLabel, pinLabel)
    }

    /// Draws every component under `root`, in the colour its label or its prototype carries.
    private static func draw(
        _ s: DemoScene, _ document: Document, at offset: SIMD3<Double>
    ) throws -> Int {
        var drawn = 0
        func show(_ node: AssemblyNode) throws {
            if node.isAssembly {
                for child in node.children { try show(child) }
            } else if let shape = node.shape {
                let c = node.color ?? node.referredNode?.color
                let paint =
                    c.map { SIMD4(Float($0.red), Float($0.green), Float($0.blue), 1) }
                    ?? Paint.series(drawn)
                try s.add(shape, paint, at: offset, "component \(drawn)")
                drawn += 1
            }
        }
        for node in document.rootNodes { try show(node) }
        return drawn
    }

    private static func assembly(_ s: DemoScene) throws {
        let (document, assembly, plate, pin) = try build(s)
        let plateNode = try s.require(document.node(at: plate), "plate node")
        let pinNode = try s.require(document.node(at: pin), "pin node")
        _ = plateNode.setName("plate")
        _ = pinNode.setName("pin")
        _ = document.node(at: assembly)?.setName("fixture")
        plateNode.setColor(Color(red: 0.3, green: 0.5, blue: 0.9))
        pinNode.setColor(Color.fromHex("#e8932f") ?? .red)
        plateNode.setMaterial(Material(baseColor: .gray, metallic: 0.9, roughness: 0.3))
        document.updateAssemblies()

        let drawn = try draw(s, document, at: .zero)
        let flat = document.allShapes()
        for (i, shape) in flat.enumerated() {
            try s.add(shape, Paint.series(i), at: SIMD3(9, 0, 0), "shape \(i)")
        }
        let coloured = document.shapesWithColors().filter { $0.color != nil }.count
        let metallic = document.shapesWithMaterials().filter { $0.material != nil }.count
        let root = try s.require(document.rootNodes.first, "root node")
        s.expect(drawn == 3, "three components, not \(drawn)")
        s.note(
            "\(root.name ?? "?") has \(root.children.count) components; \(flat.count) flat "
                + "shapes, \(coloured) with a colour, \(metallic) with a material, the plate "
                + "metallic \(s.num(plateNode.material?.metallic, "metallic")), pin reference "
                + "\(root.children[1].isReference)")
    }

    private static func components(_ s: DemoScene) throws {
        let (document, assembly, _, pin) = try build(s)
        let count = document.componentCount(assemblyLabelId: assembly)
        var referred: [Int64] = []
        for i in 0..<count {
            let component = document.componentLabelId(assemblyLabelId: assembly, at: i)
            referred.append(document.componentReferredLabelId(component))
        }
        let users = document.shapeUserCount(shapeLabelId: pin)
        let pinNode = try s.require(document.node(at: pin), "pin node")
        let pinShape = try s.require(pinNode.shape, "pin shape")
        let found = document.findShape(pinShape)
        let searched = document.searchShape(pinShape)
        _ = try draw(s, document, at: .zero)

        let last = document.componentLabelId(assemblyLabelId: assembly, at: count - 1)
        document.removeComponent(labelId: last)
        document.updateAssemblies()
        let remaining = try draw(s, document, at: SIMD3(8, 0, 0))

        let compound = try s.require(
            Shape.compound([
                pinShape, pinShape.translated(by: SIMD3(2, 0, 0)) ?? pinShape,
            ]), "compound")
        let group = document.addShape(compound, makeAssembly: false)
        let expanded = document.expandShape(labelId: group)
        let again = document.editorExpand(labelId: group, recursively: true)
        let rescaled = document.rescaleGeometry(
            labelId: assembly, scaleFactor: 1.5, forceIfNotRoot: true)
        try s.add(
            document.node(at: group)?.shape, Paint.purple, at: SIMD3(16, 0, 0), "expanded compound")

        s.expect(users == 2 && remaining == 2, "two pins, then two components")
        s.note(
            "\(count) components referring to labels \(referred.map(String.init).joined(separator: " ")), "
                + "pin used \(users) times, found \(found), searched \(searched); expanded "
                + "\(expanded) (again \(again)), rescaled \(rescaled); \(document.shapeCount) "
                + "shapes, \(document.freeShapeCount) free")
    }

    private static func properties(_ s: DemoScene) throws {
        let (document, assembly, plate, pin) = try build(s)
        let node = try s.require(document.node(at: plate), "plate node")
        let shape = try s.require(node.shape, "plate shape")
        document.setShapeColor(shape, color: .green)
        let colour = try s.require(document.shapeColor(shape), "shape colour")
        s.expect(document.isShapeColorSet(shape), "a colour set on the shape")

        node.setArea(shape.surfaceArea ?? 0)
        node.setVolume(shape.volume ?? 0)
        if let c = shape.centroid { node.setCentroid(x: c.x, y: c.y, z: c.z) }
        node.setLayer("machined")
        let layer = document.findLayer("machined")
        document.setLayerVisibility(layerLabelId: layer, visible: false)
        let hidden = !document.layerVisibility(layerLabelId: layer)
        node.isVisible = true

        _ = node.setColorAttribute(red: 0.8, green: 0.2, blue: 0.2, alpha: 0.9)
        let rgba = try s.require(node.colorRGBAAttribute, "RGBA attribute")
        _ = node.setColorAttribute(namedColor: 4)
        _ = node.setMaterialAttribute(
            name: "steel", description: "mild steel", density: 7.85, densityName: "g/cm3",
            densityValueType: "mass")
        _ = node.setLocationTranslation(x: 0, y: 6, z: 0)
        let other = try s.require(document.node(at: pin), "pin node")
        _ = node.setXCAFGraphNode()
        _ = other.setXCAFGraphNode()
        _ = node.xcafGraphNodeSetChild(other)
        _ = other.xcafGraphNodeSetFather(node)
        let children = node.xcafGraphNodeChildCount
        let fathers = other.xcafGraphNodeFatherCount
        let related = node.xcafGraphNodeIsFather(of: other) && other.xcafGraphNodeIsChild(of: node)
        _ = node.xcafGraphNodeUnSetChild(other)

        try s.add(
            shape, SIMD4(Float(rgba.red), Float(rgba.green), Float(rgba.blue), 1),
            "plate in its attribute colour")
        let moved = node.locationTranslation ?? (0, 0, 0)
        try s.add(shape, Paint.green, at: SIMD3(moved.x, moved.y, moved.z), "plate at its location")
        if let c = node.centroid { s.marker(SIMD3(c.x, c.y, c.z + 1), Paint.yellow, radius: 0.25) }
        let materials = document.materials
        s.expect(hidden, "a hidden layer")
        s.expect(related, "a related graph node")
        s.note(
            "colour \(s.num(colour.green, "green")) green; area \(s.num(node.area, "area")), "
                + "volume \(s.num(node.volume, "volume")); layers \(node.layers) of "
                + "\(document.layerCount) (\(document.layerName(at: 0) ?? "?")), set "
                + "\(node.isLayerSet("machined")); material \(node.materialAttributeName ?? "?") "
                + "(\(node.materialAttributeDescription ?? "?")) "
                + "\(s.num(node.materialAttributeDensity, "density")), \(document.materialCount) "
                + "document materials \(materials.map(\.name)); NOC \(node.colorNOCAttribute), alpha "
                + "\(node.colorAlphaAttribute); graph \(children) child, \(fathers) father; "
                + "assembly \(document.node(at: assembly)?.isAssembly == true)")
    }

    private static func labels(_ s: DemoScene) throws {
        let document = try s.require(Document.create(), "document")
        let main = try s.require(document.mainLabel, "main label")
        let top = try s.require(document.createLabel(), "label")
        _ = top.setName("top")
        var kids: [AssemblyNode] = []
        for i in 0..<3 {
            let kid = try s.require(document.createLabel(parent: top), "child label")
            _ = kid.setName("child \(i)")
            _ = kid.setInteger(Int32(i))
            kids.append(kid)
        }
        for i in 0..<2 {
            _ = try s.require(document.createLabel(parent: kids[0]), "grandchild \(i)")
        }
        _ = kids[1].setReference(to: kids[0])
        let found = try s.require(top.findChild(tag: 9, create: true), "child by tag")
        _ = found.setComment("made by tag")
        _ = document.copyLabel(from: kids[0], to: found)
        let drawn = try s.add(labelTree: top, at: .zero)
        _ = try s.add(labelTree: main, at: SIMD2(0, -7), spacing: 1)

        let deep = top.descendants(allLevels: true)
        let grandchild = try s.require(kids[0].descendants().first, "grandchild")
        let attributes = kids[2].attributeCount
        kids[2].forgetAllAttributes()
        s.expect(drawn == 1 + deep.count, "every label drawn once")
        s.note(
            "\(deep.count) descendants, grandchild tag \(grandchild.tag) depth "
                + "\(grandchild.depth), father \(grandchild.father?.name ?? "?"), root is root "
                + "\(grandchild.root?.isRoot == true); reference to "
                + "\(kids[1].referencedLabel?.name ?? "?"); attributes \(attributes) then "
                + "\(kids[2].attributeCount); child count \(top.childCount), has child "
                + "\(top.hasChild), null \(top.isNull)")
    }
}
