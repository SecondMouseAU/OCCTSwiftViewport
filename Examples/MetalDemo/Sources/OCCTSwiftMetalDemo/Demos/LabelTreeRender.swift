// LabelTreeRender.swift
// OCCTSwiftMetalDemo
//
// Draws a document's label tree as a node-link diagram in the XY plane, so a demo about
// labels and attributes shows the structure it built.

import OCCTSwift
import simd

extension DemoScene {
    /// Blue labels are assemblies, green ones references, orange ones hold a shape.
    ///
    /// Returns the number of labels drawn.
    @discardableResult
    func add(
        labelTree root: AssemblyNode, at origin: SIMD2<Double>, spacing: Double = 1.6,
        maxDepth: Int = 5
    ) throws -> Int {
        var leaf = 0.0
        var count = 0
        func place(_ node: AssemblyNode, _ depth: Int) throws -> SIMD2<Double> {
            var children: [SIMD2<Double>] = []
            // `children` is an assembly's components; the labels themselves are `descendants()`.
            if depth < maxDepth {
                for child in node.descendants() { children.append(try place(child, depth + 1)) }
            }
            let x: Double
            if let first = children.first, let last = children.last {
                x = (first.x + last.x) / 2
            } else {
                x = origin.x + leaf * spacing
                leaf += 1
            }
            let here = SIMD2(x, origin.y - Double(depth) * spacing)
            for child in children { try outline([here, child], Paint.grey, closed: false) }
            let colour =
                node.isAssembly
                ? Paint.blue
                : node.isReference ? Paint.green : node.shape != nil ? Paint.orange : Paint.white
            marker(here, colour, radius: Float(spacing * 0.18))
            count += 1
            return here
        }
        _ = try place(root, 0)
        return count
    }
}
