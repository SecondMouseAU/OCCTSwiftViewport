// Visuals.swift
// What a lever costs on screen: pixel differences against the default's frame, and side-by-side
// crops for the results page.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A BGRA8 frame as the renderer reads it back.
struct Frame {
    var pixels: [UInt8]
    var width: Int
    var height: Int

    struct Difference {
        var changedPercent: Double
        var changed16Percent: Double
        var mean: Double
    }

    func difference(from other: Frame) -> Difference? {
        guard width == other.width, height == other.height else { return nil }
        var changed = 0
        var changed16 = 0
        var total = 0
        pixels.withUnsafeBufferPointer { a in
            other.pixels.withUnsafeBufferPointer { b in
                var i = 0
                while i < a.count {
                    let blue = abs(Int(a[i]) - Int(b[i]))
                    let green = abs(Int(a[i + 1]) - Int(b[i + 1]))
                    let red = abs(Int(a[i + 2]) - Int(b[i + 2]))
                    let largest = max(blue, max(green, red))
                    if largest > 2 { changed += 1 }
                    if largest > 16 { changed16 += 1 }
                    total += largest
                    i += 4
                }
            }
        }
        let count = Double(width * height)
        return Difference(
            changedPercent: Double(changed) / count * 100,
            changed16Percent: Double(changed16) / count * 100,
            mean: Double(total) / count)
    }

    /// Stretches this frame to the size of `other`, as a compositor would show it.
    func resized(like other: Frame) -> Frame? {
        guard width != other.width || height != other.height else { return self }
        var bytes = [UInt8](repeating: 0, count: other.width * other.height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let image,
                let context = CGContext(
                    data: buffer.baseAddress, width: other.width, height: other.height,
                    bitsPerComponent: 8, bytesPerRow: other.width * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                        | CGBitmapInfo.byteOrder32Little.rawValue)
            else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: other.width, height: other.height))
            return true
        }
        return drawn ? Frame(pixels: bytes, width: other.width, height: other.height) : nil
    }

    var image: CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        let info = CGBitmapInfo(
            rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info,
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Writes the same crop of several frames side by side, magnified with hard pixel edges.
    static func writeStrip(_ frames: [Frame], crop: CGRect, scale: Int, to url: URL) {
        let gap = 8
        let tileWidth = Int(crop.width) * scale
        let tileHeight = Int(crop.height) * scale
        let width = tileWidth * frames.count + gap * (frames.count - 1)
        guard
            let context = CGContext(
                data: nil, width: width, height: tileHeight, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return }
        context.setFillColor(CGColor(red: 1, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: tileHeight))
        context.interpolationQuality = .none
        for (index, frame) in frames.enumerated() {
            guard let tile = frame.image?.cropping(to: crop) else { return }
            context.draw(
                tile,
                in: CGRect(
                    x: index * (tileWidth + gap), y: 0, width: tileWidth, height: tileHeight))
        }
        guard let image = context.makeImage(),
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }
}
