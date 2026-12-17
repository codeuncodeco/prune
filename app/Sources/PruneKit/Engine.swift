import CPrune
import Foundation

public struct PruneError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Straight from Core Graphics: premultiplied RGBA, 8 bits a channel.
struct Bitmap {
    var data: Data
    var width: Int
    var height: Int
    var stride: Int
    var hasAlpha: Bool
}

/// Thin, safe wrapper around the Rust library.
enum Engine {
    static func code(_ format: OutputFormat) -> UInt32? {
        switch format {
        case .jpeg: UInt32(PRUNE_JPEG)
        case .png: UInt32(PRUNE_PNG)
        case .webp: UInt32(PRUNE_WEBP)
        case .avif: UInt32(PRUNE_AVIF)
        case .same, .heic: nil
        }
    }

    static func encode(_ bitmap: Bitmap, as format: OutputFormat, quality: Int, lossless: Bool, icc: Data?, exifCarrier: Data?) throws -> Data {
        guard let code = code(format) else { throw PruneError("\(format.label) isn't handled by the engine") }
        return try bitmap.data.withUnsafeBytes { pixels in
            try withBytes(icc) { icc, iccLength in
                try withBytes(exifCarrier) { exif, exifLength in
                    var image = PruneImage(
                        rgba: pixels.bindMemory(to: UInt8.self).baseAddress, width: bitmap.width, height: bitmap.height,
                        stride: bitmap.stride, has_alpha: bitmap.hasAlpha, premultiplied: true)
                    var settings = PruneSettings(
                        format: code, quality: UInt32(quality), lossless: lossless, icc: icc, icc_len: iccLength,
                        exif_carrier: exif, exif_carrier_len: exifLength)
                    return try take(prune_encode(&image, &settings))
                }
            }
        }
    }

    /// Smaller file, identical pixels.
    static func squeeze(_ data: Data, as format: OutputFormat, keepsInfo: Bool, orientation: Int) throws -> Data {
        guard let code = code(format) else { throw PruneError("\(format.label) can't be repacked losslessly") }
        return try withBytes(data) { try take(prune_squeeze($0, $1, code, keepsInfo, UInt16(orientation))) }
    }

    /// Same image data, minus private info.
    static func scrub(_ data: Data, as format: OutputFormat, keepsInfo: Bool, orientation: Int) throws -> Data {
        guard let code = code(format) else { throw PruneError("\(format.label) can't be cleaned in place") }
        return try withBytes(data) { try take(prune_scrub($0, $1, code, keepsInfo, UInt16(orientation))) }
    }

    static func jpegQuality(_ data: Data) -> Int? {
        let q = withBytes(data) { prune_jpeg_quality($0, $1) }
        return q == 0 ? nil : Int(q)
    }

    private static func withBytes<T>(_ data: Data?, _ body: (UnsafePointer<UInt8>?, Int) throws -> T) rethrows -> T {
        guard let data, !data.isEmpty else { return try body(nil, 0) }
        return try data.withUnsafeBytes { try body($0.bindMemory(to: UInt8.self).baseAddress, data.count) }
    }

    private static func take(_ result: PruneResult) throws -> Data {
        defer { prune_free(result) }
        if let error = result.error { throw PruneError(String(cString: error)) }
        guard let bytes = result.data else { throw PruneError("the encoder returned nothing") }
        return Data(bytes: bytes, count: result.len)
    }
}
