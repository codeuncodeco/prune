import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Generated test images. Nothing here comes from a real person or camera.
enum Fixture {
    static func space(_ name: CFString) -> CGColorSpace { CGColorSpace(name: name)! }

    /// Gradients, texture and an off-centre marker, so rotation mistakes show.
    static func photo(_ w: Int, _ h: Int, space: CGColorSpace = space(CGColorSpace.sRGB), seed: UInt64 = 1, alpha: Bool = false) -> CGImage {
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        var state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        let phase = Double(seed % 17)
        for y in 0..<h {
            for x in 0..<w {
                state ^= state << 13; state ^= state >> 7; state ^= state << 17
                let noise = Double(state & 15) - 8
                let (u, v) = (Double(x) / Double(w), Double(y) / Double(h))
                let i = (y * w + x) * 4
                let marker = u < 0.25 && v < 0.15
                let rgb = marker ? [250, 20, 20] : [u * 200 + 30, v * 180 + 40, (sin(u * 8 + phase) * cos(v * 6) * 0.5 + 0.5) * 220]
                let a = alpha && u > 0.6 ? 0.0 : 1.0
                for c in 0..<3 { pixels[i + c] = UInt8(min(max((rgb[c] + (marker ? 0 : noise)) * a, 0), 255)) }
                pixels[i + 3] = UInt8(a * 255)
            }
        }
        return make(pixels, w, h, space, alpha ? .premultipliedLast : .noneSkipLast)
    }

    /// Flat blocks of colour, like a logo or screenshot.
    static func flat(_ w: Int, _ h: Int) -> CGImage {
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w where (x / 40 + y / 40) % 2 == 0 {
                let i = (y * w + x) * 4
                (pixels[i], pixels[i + 1], pixels[i + 2]) = (40, 120, UInt8((x / 40) * 10 % 255))
            }
        }
        return make(pixels, w, h, space(CGColorSpace.sRGB), .noneSkipLast)
    }

    static func deep(_ w: Int, _ h: Int) -> CGImage {
        var pixels = [UInt16](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h) {
            (pixels[i * 4], pixels[i * 4 + 1], pixels[i * 4 + 2], pixels[i * 4 + 3]) = (UInt16(i % 65536), UInt16((i * 7) % 65536), UInt16((i * 31) % 65536), 65535)
        }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
        let data = pixels.withUnsafeBytes { Data($0) }
        return CGImage(
            width: w, height: h, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: w * 8, space: space(CGColorSpace.sRGB), bitmapInfo: info,
            provider: CGDataProvider(data: data as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    private static func make(_ pixels: [UInt8], _ w: Int, _ h: Int, _ space: CGColorSpace, _ alpha: CGImageAlphaInfo) -> CGImage {
        CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue),
            provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    static let privateInfo: [CFString: Any] = [
        kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 12.97, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 77.59, kCGImagePropertyGPSLongitudeRef: "E"],
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "SECRETCAM"],
        kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2024:03:09 10:11:12"],
    ]

    @discardableResult
    static func save(_ images: [CGImage], to url: URL, _ type: UTType, quality: Double = 0.95, properties: [CFString: Any] = [:]) -> URL {
        try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, images.count, nil)!
        for image in images {
            CGImageDestinationAddImage(destination, image, properties.merging([kCGImageDestinationLossyCompressionQuality: quality]) { $1 } as CFDictionary)
        }
        precondition(CGImageDestinationFinalize(destination), "couldn't write fixture \(url.lastPathComponent)")
        return url
    }
}

/// What a file looks like once decoded, read back independently through ImageIO.
struct Decoded {
    let width: Int, height: Int
    let type: String
    let properties: [CFString: Any]
    let image: CGImage
    private let rgba: [UInt8]

    init?(_ url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(source),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              // A "thumbnail" at full size is ImageIO's own idea of upright.
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 20_000,
              ] as CFDictionary)
        else { return nil }
        (width, height, self.type, self.properties, self.image) = (image.width, image.height, type as String, properties, image)
        var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let (w, h) = (image.width, image.height)
        buffer.withUnsafeMutableBytes {
            let context = CGContext(
                data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: Fixture.space(CGColorSpace.sRGB),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        rgba = buffer
    }

    func scaled(to w: Int, _ h: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: Fixture.space(CGColorSpace.displayP3),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage()!
    }

    func pixel(_ u: Double, _ v: Double) -> [Int] {
        let i = (Int(v * Double(height - 1)) * width + Int(u * Double(width - 1))) * 4
        return rgba[i..<i + 4].map(Int.init)
    }

    /// Mean difference per channel, 0–255, or nil if sizes differ.
    func difference(_ other: Decoded) -> Double? {
        guard (width, height) == (other.width, other.height) else { return nil }
        return zip(rgba, other.rgba).reduce(0.0) { $0 + Double(abs(Int($1.0) - Int($1.1))) } / Double(rgba.count)
    }

    var hasPrivateInfo: Bool {
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        return properties[kCGImagePropertyGPSDictionary] != nil || tiff?[kCGImagePropertyTIFFMake] != nil
    }

    var profile: String? { properties[kCGImagePropertyProfileName] as? String }
}
