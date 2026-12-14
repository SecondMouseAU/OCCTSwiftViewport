// ColorDisplayDemos.swift
// OCCTSwiftMetalDemo
//
// docs/reference/Color-Material.md and Display.md: OCCT's colour operations and predefined
// materials, and the camera, clip plane and layer settings of its display layer.

import Foundation
import OCCTSwift
import OCCTSwiftViewport
import simd

@MainActor
enum ColorDisplayDemos {
    static let all: [Demo] = [
        Demo(.colorDisplay, "colors", "Colour Operations", view: .top, colors),
        Demo(.colorDisplay, "materials", "Predefined Materials", materials),
        Demo(.colorDisplay, "camera", "Camera, Clip Plane and Layers", camera),
    ]

    private static func paint(_ color: OCCTSwift.Color) -> SIMD4<Float> {
        SIMD4(Float(color.red), Float(color.green), Float(color.blue), 1)
    }

    private static func colors(_ s: DemoScene) throws {
        let base = try s.require(OCCTSwift.Color.fromHex("#2E86C1"), "colour from hex")
        let named = try s.require(OCCTSwift.Color.fromName("ORANGE"), "colour by name")
        let hls = base.hls
        func swatch(_ color: OCCTSwift.Color, _ x: Double, _ y: Double) throws {
            try s.add(
                Shape.box(origin: SIMD3(x, y, 0), width: 1.6, height: 1.6, depth: 0.2),
                paint(color), "swatch")
        }
        // A hue wheel at the lightness and saturation of the base colour.
        for i in 0..<12 {
            let hue = Double(i) * 30
            let color = OCCTSwift.Color.fromHLS(
                hue: hue, lightness: hls.lightness, saturation: hls.saturation)
            let angle = Double(i) * .pi / 6
            try swatch(color, 6 * cos(angle), 6 * sin(angle))
        }
        let rows: [[OCCTSwift.Color]] = [
            [-0.3, -0.15, 0, 0.15, 0.3].map { base.withIntensityChanged(by: $0) },
            [-40, -20, 0, 20, 40].map { base.withContrastChanged(by: $0) },
            [base, base.sRGB, base.linearRGB, named, .gray],
        ]
        for (row, list) in rows.enumerated() {
            for (i, color) in list.enumerated() {
                try swatch(color, 10 + Double(i) * 2, 4 - Double(row) * 3)
            }
        }
        let lab = base.lab
        s.note(
            "base \(base.toHex() ?? "?"): hue \(s.num(hls.hue, "hue")), lab "
                + "(\(s.num(lab.l, "L")), \(s.num(lab.a, "a")), \(s.num(lab.b, "b"))); to "
                + "orange: distance \(s.num(base.distance(to: named), "distance")), dE2000 "
                + "\(s.num(base.deltaE2000(to: named), "delta E")); epsilon "
                + "\(OCCTSwift.Color.epsilon); \(OCCTSwift.Color.namedColorCount) named colours")
    }

    private static func materials(_ s: DemoScene) throws {
        let names = [
            "Brass", "Bronze", "Copper", "Gold", "Silver", "Steel", "Chrome", "Aluminium",
        ]
        var found = 0
        var last: OCCTSwift.Material.PredefinedMaterial?
        for (i, name) in names.enumerated() {
            guard let material = OCCTSwift.Material.predefinedMaterial(named: name) else {
                continue
            }
            found += 1
            last = material
            // A metal's colour is in its specular term; a dielectric's in its diffuse term.
            let tint = material.pbrMetallic > 0.5 ? material.specularColor : material.diffuseColor
            var body = ViewportBody.sphere(
                id: "material-\(name)", radius: 1.2, segments: 48, rings: 32,
                color: paint(tint), up: .z)
            body.material = PBRMaterial(
                baseColor: SIMD3(Float(tint.red), Float(tint.green), Float(tint.blue)),
                metallic: material.pbrMetallic, roughness: material.pbrRoughness)
            body.transform.columns.3 = SIMD4(Float(i % 4) * 3, Float(i / 4) * 3, 0, 1)
            s.add(body)
        }
        s.expect(found == names.count, "every named material")
        let material = try s.require(last, "a predefined material")
        let metallic = OCCTSwift.Material.metallicFromSpecular(color: material.specularColor)
        let roughness = OCCTSwift.Material.roughnessFromSpecular(
            color: material.specularColor, shininess: Double(material.shininess))
        s.note(
            "\(found) of \(OCCTSwift.Material.predefinedMaterialCount) predefined materials; "
                + "last: shininess \(s.num(Double(material.shininess), "shininess")), from its "
                + "specular colour metallic \(s.num(Double(metallic), "metallic")) and "
                + "roughness \(s.num(Double(roughness), "roughness"))")
    }

    private static func camera(_ s: DemoScene) throws {
        let cam = Camera()
        cam.eye = SIMD3(14, -10, 8)
        cam.center = .zero
        cam.up = SIMD3(0, 0, 1)
        // A new camera is orthographic, where the field of view has no effect.
        cam.projectionType = .perspective
        cam.fieldOfView = 30
        cam.aspect = 1.5
        cam.zRange = (near: 8, far: 28)

        // The frustum, from the corners unprojected at the near and far distances.
        let direction = simd_normalize(cam.center - cam.eye)
        let depths = [cam.zRange.near, cam.zRange.far].map {
            cam.project(cam.eye + direction * $0).z
        }
        let corners: [SIMD2<Double>] = [SIMD2(-1, -1), SIMD2(1, -1), SIMD2(1, 1), SIMD2(-1, 1)]
        let rings = depths.map { z in corners.map { cam.unproject(SIMD3($0.x, $0.y, z)) } }
        for ring in rings {
            try s.line(ring + [ring[0]], Paint.yellow, "frustum end")
        }
        for i in 0..<4 {
            try s.line([rings[0][i], rings[1][i]], Paint.grey, "frustum edge")
        }
        s.marker(cam.eye, Paint.red, radius: 0.3)

        // A clip plane sorts a row of blocks into kept, cut and discarded.
        let plane = ClipPlane(normal: SIMD3(-1, 0, 0), distance: 0)
        plane.isOn = true
        plane.isCapping = true
        plane.hatchStyle = .diagonal45
        plane.isHatchOn = true
        var states: [String] = []
        for i in -2...2 {
            let low = SIMD3(Double(i) * 2.2 - 0.8, -0.8, -0.8)
            let high = low + SIMD3(1.6, 1.6, 1.6)
            let state = plane.probe(box: (min: low, max: high))
            states.append("\(state)")
            let color = state == .in ? Paint.green : state == .on ? Paint.orange : Paint.red
            try s.add(
                Shape.box(origin: low, width: 1.6, height: 1.6, depth: 1.6), color, "block")
        }
        try s.outline(
            [SIMD2(0, -3), SIMD2(0, 3)], Paint.cyan, z: 0, closed: false)

        let layer = ZLayerSettings()
        layer.setDepthOffsetPositive()
        layer.depthTestEnabled = true
        let drawer = DisplayDrawer()
        drawer.deviationCoefficient = 0.002
        drawer.deflectionType = .relative
        let ndc = cam.project(.zero)
        let view: Matrix4x4F = cam.viewMatrix
        let projection = cam.projectionMatrix
        s.expect(abs(abs(view.determinant) - 1) < 1e-3, "a rigid view matrix")
        s.note("\(projection.columnMajorElements.count) projection elements, last column "
            + "\(view.column3)")
        s.note(
            "centre projects to (\(s.num(ndc.x, "x")), \(s.num(ndc.y, "y"))); blocks "
                + "\(states.joined(separator: " ")) (point at origin \(plane.probe(point: .zero)));"
                + " layer offset \(layer.polygonOffset.mode), factor "
                + "\(s.num(Double(layer.polygonOffset.factor), "factor")); drawer deviation "
                + "\(s.num(drawer.deviationCoefficient, "deviation", digits: 3))")
    }
}
