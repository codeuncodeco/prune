import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// An input image: what it is, and how to get pixels out of it.
struct Picture {
    let source: CGImageSource
    let type: UTType
    let width: Int // as displayed, after rotation
    let height: Int
    let orientation: Int
    let frames: Int
    let depth: Int
    let properties: [CFString: Any]

    init(data: Data, fileExtension: String = "") throws {
        var options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        // Most RAW formats are TIFF inside. Without a hint macOS takes them for empty TIFFs.
        // Other files are better judged by their bytes, since extensions can lie.
        if let named = UTType(filenameExtension: fileExtension), named.conforms(to: .rawImage) {
            options[kCGImageSourceTypeIdentifierHint] = named.identifier
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary),
              let id = CGImageSourceGetType(source), let type = UTType(id as String)
        else { throw PruneError("This file isn't an image macOS can read.") }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? Int, let h = properties[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0
        else { throw PruneError("This image is damaged.") }
        self.source = source
        self.type = type
        self.properties = properties
        orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        (width, height) = orientation > 4 ? (h, w) : (w, h)
        frames = CGImageSourceGetCount(source)
        depth = properties[kCGImagePropertyDepth] as? Int ?? 8
    }

    /// The output format that means "same as it came in", if we can write it.
    var ownFormat: OutputFormat? {
        switch type {
        case .jpeg: .jpeg
        case .png: .png
        case .webP: .webp
        case .heic, .heif: .heic
        case UTType("public.avif"): .avif
        default: nil
        }
    }

    /// Flattening these would silently lose frames or pages. Converting a multi-image
    /// HEIC is fine, though: it has a main picture, and asking for a JPEG means wanting that.
    func losesImages(convertingTo format: OutputFormat) -> Bool {
        guard frames > 1, !type.conforms(to: .rawImage) else { return false }
        switch type {
        case .jpeg, UTType("public.mpo-image"), UTType("public.avif"): return false
        case .heic, .heif: return format == .same || format == .heic
        default: return true
        }
    }

    var isHDR: Bool {
        let index = CGImageSourceGetPrimaryImageIndex(source)
        if CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, index, kCGImageAuxiliaryDataTypeHDRGainMap) != nil { return true }
        guard let profile = properties[kCGImagePropertyProfileName] as? String else { return false }
        return profile.contains("PQ") || profile.contains("HLG") || profile.contains("2100")
    }

    /// Camera, location or authoring details that stripping would remove.
    var hasPrivateInfo: Bool {
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        return properties[kCGImagePropertyGPSDictionary] != nil || properties[kCGImagePropertyMakerAppleDictionary] != nil
            || properties[kCGImagePropertyIPTCDictionary] != nil || tiff[kCGImagePropertyTIFFMake] != nil || tiff[kCGImagePropertyTIFFArtist] != nil
            || exif[kCGImagePropertyExifDateTimeOriginal] != nil || exif[kCGImagePropertyExifMakerNote] != nil
    }

    var captureDate: Date? {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        guard let text = exif?[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: text)
    }

    func fullImage() throws -> CGImage {
        let index = CGImageSourceGetPrimaryImageIndex(source)
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let image = CGImageSourceCreateImageAtIndex(source, index, options),
              CGImageSourceGetStatusAtIndex(source, index) == .statusComplete
        else { throw PruneError("This image is damaged or cut short.") }
        return image
    }

    /// Upright, resized pixels in a colour space the output can describe.
    func render(_ image: CGImage, width: Int, height: Int, forceSRGB: Bool) throws -> (bitmap: Bitmap, space: CGColorSpace) {
        let space = forceSRGB ? Self.sRGB : Self.workingSpace(for: image)
        let seeThrough = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let info = (seeThrough ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let stride = self.width * 4
        var full = Data(count: stride * self.height)
        try full.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: self.width, height: self.height, bitsPerComponent: 8, bytesPerRow: stride, space: space, bitmapInfo: info)
            else { throw PruneError("There isn't enough memory for this image.") }
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            context.concatenate(Self.upright(orientation, width: CGFloat(self.width), height: CGFloat(self.height)))
            let turned = orientation > 4
            context.draw(image, in: CGRect(x: 0, y: 0, width: turned ? self.height : self.width, height: turned ? self.width : self.height))
        }
        var bitmap = Bitmap(data: full, width: self.width, height: self.height, stride: stride, hasAlpha: seeThrough)
        if width != self.width || height != self.height { bitmap = try Self.resize(bitmap, width: width, height: height) }
        if seeThrough { bitmap.hasAlpha = Self.hasTransparentPixels(bitmap) }
        return (bitmap, space)
    }

    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Keep the image's own RGB space. Anything unusual moves to a standard one.
    private static func workingSpace(for image: CGImage) -> CGColorSpace {
        guard let space = image.colorSpace, space.model == .rgb else { return sRGB }
        if CGColorSpaceUsesExtendedRange(space) || CGColorSpaceUsesITUR_2100TF(space) || !space.supportsOutput || space.copyICCData() == nil {
            return space.isWideGamutRGB ? CGColorSpace(name: CGColorSpace.displayP3)! : sRGB
        }
        return space
    }

    /// A profile worth embedding, or nil when it's plain sRGB that everyone assumes anyway.
    static func profile(for space: CGColorSpace) -> Data? {
        if CFEqual(space, sRGB) || space.name == CGColorSpace.sRGB { return nil }
        return space.copyICCData() as Data?
    }

    private static func upright(_ orientation: Int, width w: CGFloat, height h: CGFloat) -> CGAffineTransform {
        switch orientation {
        case 2: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)
        case 3: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case 4: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)
        case 5: CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: w, ty: h)
        case 6: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: h)
        case 7: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case 8: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: w, ty: 0)
        default: .identity
        }
    }

    private static func resize(_ bitmap: Bitmap, width: Int, height: Int) throws -> Bitmap {
        var input = bitmap.data
        var output = Data(count: width * 4 * height)
        let status = input.withUnsafeMutableBytes { from in
            output.withUnsafeMutableBytes { to in
                var a = vImage_Buffer(data: from.baseAddress, height: UInt(bitmap.height), width: UInt(bitmap.width), rowBytes: bitmap.stride)
                var b = vImage_Buffer(data: to.baseAddress, height: UInt(height), width: UInt(width), rowBytes: width * 4)
                return vImageScale_ARGB8888(&a, &b, nil, vImage_Flags(kvImageHighQualityResampling))
            }
        }
        guard status == kvImageNoError else { throw PruneError("This image couldn't be resized.") }
        if bitmap.hasAlpha {
            // Sharpening can push a colour above its own alpha, which premultiplied pixels can't mean.
            output.withUnsafeMutableBytes { raw in
                let p = raw.bindMemory(to: UInt8.self)
                for i in Swift.stride(from: 0, to: p.count, by: 4) {
                    let a = p[i + 3]
                    if p[i] > a { p[i] = a }
                    if p[i + 1] > a { p[i + 1] = a }
                    if p[i + 2] > a { p[i + 2] = a }
                }
            }
        }
        return Bitmap(data: output, width: width, height: height, stride: width * 4, hasAlpha: bitmap.hasAlpha)
    }

    private static func hasTransparentPixels(_ bitmap: Bitmap) -> Bool {
        bitmap.data.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: UInt8.self)
            return Swift.stride(from: 3, to: p.count, by: 4).contains { p[$0] != 255 }
        }
    }

    static func isOneColour(_ bitmap: Bitmap) -> Bool {
        bitmap.data.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: UInt32.self)
            return p.allSatisfy { $0 == p[0] }
        }
    }

    /// Screenshots, logos and diagrams use few distinct colours; photos don't.
    static func looksFlat(_ bitmap: Bitmap) -> Bool {
        bitmap.data.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: UInt32.self)
            var seen = Set<UInt32>()
            for i in Swift.stride(from: 0, to: p.count, by: max(1, p.count / 50_000)) {
                seen.insert(p[i])
                if seen.count > 1024 { return false }
            }
            return true
        }
    }

    // MARK: Writing through ImageIO

    /// Properties to carry into a new file whose pixels are already upright.
    func carriedProperties(width: Int, height: Int) -> [CFString: Any] {
        var out: [CFString: Any] = [kCGImagePropertyOrientation: 1]
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyTIFFDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary] {
            out[key] = properties[key]
        }
        if var exif = out[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = width
            exif[kCGImagePropertyExifPixelYDimension] = height
            out[kCGImagePropertyExifDictionary] = exif
        }
        if var tiff = out[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            out[kCGImagePropertyTIFFDictionary] = tiff
        }
        return out
    }

    /// A one-pixel JPEG whose only job is to carry EXIF into the engine.
    func exifCarrier(width: Int, height: Int) -> Data? {
        guard let context = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: Self.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
            let pixel = context.makeImage()
        else { return nil }
        return try? Self.write(pixel, as: .jpeg, properties: carriedProperties(width: width, height: height))
    }

    static func write(_ image: CGImage, as type: UTType, properties: [CFString: Any]) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw PruneError("This Mac can't write \(type.localizedDescription ?? "this format").")
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw PruneError("macOS couldn't encode this image.") }
        return data as Data
    }

    static func image(from bitmap: Bitmap, space: CGColorSpace) throws -> CGImage {
        let info = (bitmap.hasAlpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let provider = CGDataProvider(data: bitmap.data as CFData),
              let image = CGImage(
                width: bitmap.width, height: bitmap.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bitmap.stride, space: space,
                bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw PruneError("There isn't enough memory for this image.") }
        return image
    }
}
