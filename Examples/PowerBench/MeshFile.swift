// MeshFile.swift
// A mesh file given with `--mesh`, as one more scene. PowerBench deliberately links no CAD kernel,
// so it cannot read STEP; a STEP model is exported to STL first. Binary STL is the format of
// record, ASCII STL is read too. The file is read from where it is and is never copied or kept.

import Foundation
import OCCTSwiftViewport
import simd

enum MeshFile {
    struct Failure: Error, CustomStringConvertible {
        var description: String
    }

    /// Loads a file as one body.
    ///
    /// Every triangle has its own three vertices and its face normal, which is what an STL holds,
    /// so the renderer's normal smoothing has creases to keep.
    ///
    /// A path that is not absolute is taken relative to the app's Documents folder, which is where a
    /// file copied onto a device lands.
    static func load(path: String) throws -> ViewportBody {
        let url: URL
        if path.hasPrefix("/") {
            url = URL(fileURLWithPath: path)
        } else {
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[
                0]
            url = documents.appendingPathComponent(path)
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let triangles =
            isBinary(data) ? try binaryTriangles(data) : try asciiTriangles(data)
        guard !triangles.isEmpty else { throw Failure(description: "the file holds no triangles") }

        var vertices: [Float] = []
        vertices.reserveCapacity(triangles.count * 18)
        var indices: [UInt32] = []
        indices.reserveCapacity(triangles.count * 3)
        for (a, b, c) in triangles {
            let cross = simd_cross(b - a, c - a)
            let length = simd_length(cross)
            let normal = length > 0 ? cross / length : SIMD3<Float>(0, 0, 1)
            for point in [a, b, c] {
                indices.append(UInt32(indices.count))
                vertices += [point.x, point.y, point.z, normal.x, normal.y, normal.z]
            }
        }
        return ViewportBody(
            id: "mesh", vertexData: vertices, indices: indices, edges: [],
            color: SIMD4(0.62, 0.66, 0.72, 1))
    }

    /// A binary STL is its 80-byte header, a count and 50 bytes a triangle, and no more.
    private static func isBinary(_ data: Data) -> Bool {
        guard data.count >= 84 else { return false }
        let count = data.withUnsafeBytes {
            UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 80, as: UInt32.self))
        }
        return 84 + Int(count) * 50 == data.count
    }

    private static func binaryTriangles(_ data: Data) throws -> [(
        SIMD3<Float>, SIMD3<Float>, SIMD3<Float>
    )] {
        let count = data.withUnsafeBytes {
            Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 80, as: UInt32.self)))
        }
        return data.withUnsafeBytes { raw in
            func point(_ offset: Int) -> SIMD3<Float> {
                func value(_ at: Int) -> Float {
                    Float(
                        bitPattern: UInt32(
                            littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self)))
                }
                return SIMD3(value(offset), value(offset + 4), value(offset + 8))
            }
            return (0..<count).map { index in
                let start = 84 + index * 50
                // 12 bytes of normal come first; the three corners follow.
                return (point(start + 12), point(start + 24), point(start + 36))
            }
        }
    }

    private static func asciiTriangles(_ data: Data) throws -> [(
        SIMD3<Float>, SIMD3<Float>, SIMD3<Float>
    )] {
        guard
            let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1)
        else { throw Failure(description: "neither binary nor text STL") }
        var corners: [SIMD3<Float>] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard words.count == 4, words[0].lowercased() == "vertex",
                let x = Float(words[1]), let y = Float(words[2]), let z = Float(words[3])
            else { continue }
            corners.append(SIMD3(x, y, z))
        }
        guard corners.count >= 3, corners.count % 3 == 0 else {
            throw Failure(description: "an ASCII STL with \(corners.count) vertices")
        }
        return stride(from: 0, to: corners.count, by: 3).map {
            (corners[$0], corners[$0 + 1], corners[$0 + 2])
        }
    }
}
