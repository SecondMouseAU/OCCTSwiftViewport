// ViewportDemos.swift
// OCCTSwiftMetalDemo
//
// The direct-mesh render path (`ViewportBody.directMesh`): position and normal buffers with no
// interleaved `vertexData`. On a device, tapping each body exercises the GPU pick readback, and
// the screen shows SSAO and silhouettes on direct bodies.

import OCCTSwiftViewport
import simd

@MainActor
enum ViewportDemos {
    static let all: [Demo] = [
        Demo(.viewport, "directMesh", "Direct Mesh", directMesh)
    ]

    /// De-interleave a primitive's [px,py,pz,nx,ny,nz,...] into separate arrays.
    private static func deinterleave(_ vd: [Float]) -> (pos: [Float], nrm: [Float]) {
        var pos: [Float] = [], nrm: [Float] = []
        pos.reserveCapacity(vd.count / 2)
        nrm.reserveCapacity(vd.count / 2)
        var i = 0
        while i + 5 < vd.count {
            pos.append(vd[i]);     pos.append(vd[i + 1]); pos.append(vd[i + 2])
            nrm.append(vd[i + 3]); nrm.append(vd[i + 4]); nrm.append(vd[i + 5])
            i += 6
        }
        return (pos, nrm)
    }

    /// Rebuild an interleaved primitive as a direct-mesh body with the same geometry.
    private static func direct(from ref: ViewportBody, id: String,
                               color: SIMD4<Float>, material: PBRMaterial? = nil) -> ViewportBody {
        let d = deinterleave(ref.vertexData)
        return ViewportBody.directMesh(id: id, positions: d.pos, normals: d.nrm,
                                       indices: ref.indices, color: color, material: material)
    }

    private static func translation(_ t: SIMD3<Float>) -> simd_float4x4 {
        simd_float4x4(SIMD4<Float>(1, 0, 0, 0),
                      SIMD4<Float>(0, 1, 0, 0),
                      SIMD4<Float>(0, 0, 1, 0),
                      SIMD4<Float>(t.x, t.y, t.z, 1))
    }

    /// Three direct-mesh solids plus one overlay-layer direct box drawn on top. All pickable.
    private static func directMesh(_ scene: DemoScene) throws {
        let steel = Paint.steel
        let brass = Paint.brass
        let green = Paint.green
        let orange = Paint.orange

        var sphere = direct(
            from: ViewportBody.sphere(
                id: "s", radius: 1.0, segments: 40, rings: 24, color: steel, up: .z),
            id: "direct-sphere", color: steel, material: .chromedSteel)
        sphere.transform = translation(SIMD3<Float>(-2.6, 0, 1.0))

        var cylinder = direct(
            from: ViewportBody.cylinder(
                id: "c", radius: 0.7, height: 2.0, segments: 40, color: brass, up: .z),
            id: "direct-cylinder", color: brass, material: .brass)
        cylinder.transform = translation(SIMD3<Float>(0, 0, 1.0))

        var box = direct(
            from: ViewportBody.box(
                id: "b", width: 1.4, height: 1.4, depth: 1.4, color: green, up: .z),
            id: "direct-box", color: green)
        box.transform = translation(SIMD3<Float>(2.6, 0, 0.7))

        var overlay = direct(
            from: ViewportBody.box(
                id: "o", width: 0.6, height: 0.6, depth: 0.6, color: orange, up: .z),
            id: "direct-overlay", color: orange)
        overlay.renderLayer = .overlay
        overlay.transform = translation(SIMD3<Float>(0, 0, 2.6))

        for body in [sphere, cylinder, box, overlay] {
            scene.expect(body.usesDirectMesh, "\(body.id) to take the direct-mesh path")
            scene.add(body)
        }
        scene.note("Direct mesh: sphere, cylinder, box and an overlay box. Tap a body to pick it.")
    }
}
