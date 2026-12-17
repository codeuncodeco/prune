import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Something worth telling the person about how a file was handled.
public enum Note: String, Sendable, Codable {
    case alreadyLean, losslessRepack, severalImages, hdrFlattened, infoKept, rawKept

    public var label: String {
        switch self {
        case .alreadyLean: "Already lean"
        case .losslessRepack: "No quality lost"
        case .severalImages: "Several images, copied"
        case .hdrFlattened: "HDR → SDR"
        case .infoKept: "Private info kept"
        case .rawKept: "RAW kept"
        }
    }

    public var explanation: String {
        switch self {
        case .alreadyLean: "Squeezing this further would only hurt it, so it was left alone."
        case .losslessRepack: "Repacked without changing a single pixel."
        case .severalImages: "This file holds several frames or pages. Prune copies those rather than flattening them."
        case .hdrFlattened: "The original has extra-bright HDR detail that this version doesn't carry."
        case .infoKept: "This format can't be cleaned without re-encoding, so location or camera details may remain."
        case .rawKept: "Prune never replaces RAW originals. This copy was saved next to yours."
        }
    }
}

/// The compressed bytes and what they are, before anything is written.
struct Compressed {
    var data: Data
    var format: OutputFormat?
    var fileExtension: String
    var width: Int
    var height: Int
    var notes: [Note]
    var captureDate: Date?
}

/// Pure function from original bytes to best result. Touches no files.
enum Compressor {
    /// A lossy re-encode has to earn its quality loss.
    private static let worthwhileSaving = 0.95

    static func compress(_ original: Data, fileExtension: String, settings: Options) throws -> Compressed {
        let picture = try Picture(data: original, fileExtension: fileExtension)
        let own = picture.ownFormat
        let size = settings.targetSize(width: picture.width, height: picture.height)
        let resizes = size != (picture.width, picture.height)
        var result = Compressed(
            data: original, format: own, fileExtension: fileExtension, width: picture.width, height: picture.height, notes: [],
            captureDate: picture.captureDate)

        if picture.losesImages(convertingTo: settings.format) {
            if let own, !settings.keepsInfo, let clean = try? Engine.scrub(original, as: own, keepsInfo: false, orientation: 1) { result.data = clean }
            result.notes = [.severalImages]
            return result
        }

        // ImageIO happily decodes half a download and fills the rest with gray. Our parsers don't.
        if let own, [.jpeg, .png, .webp].contains(own),
           (try? Engine.scrub(original, as: own, keepsInfo: false, orientation: 1)) == nil {
            throw PruneError("This image is damaged or cut short.")
        }

        // Work that needs only the original bytes.
        let wanted = settings.format == .same ? own : settings.format
        let untouched = wanted == own && !resizes
        var fallback: Data?
        if untouched, let own {
            fallback = try repack(original, picture, as: own, settings: settings)
            let sourceQuality = own == .jpeg ? Engine.jpegQuality(original) : nil
            let alreadyThere = sourceQuality.map { $0 <= settings.codecQuality(for: .jpeg) } ?? false
            if let fallback, settings.isLossless || alreadyThere {
                _ = try picture.fullImage() // refuse to pass along a damaged file as a success
                return finish(&result, with: fallback, original: original, picture: picture, reencoded: false)
            }
        }

        // Everything else starts from pixels.
        let image = try picture.fullImage()
        var target = wanted
        if target == nil {
            let seeThrough = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
            if settings.isLossless || seeThrough {
                target = .png
            }
        }
        let (bitmap, space) = try picture.render(image, width: size.width, height: size.height, forceSRGB: target == .avif)
        // macOS develops a half-copied RAW as solid black and calls it a success. Real sensors have noise.
        if picture.type.conforms(to: .rawImage), Picture.isOneColour(bitmap) {
            throw PruneError("This image is damaged or cut short.")
        }
        let format = target ?? (Picture.looksFlat(bitmap) ? .png : .jpeg)

        let encoded: Data
        if format == .heic {
            let properties = settings.keepsInfo ? picture.carriedProperties(width: size.width, height: size.height) : [:]
            let quality = settings.isLossless ? 0.95 : Double(settings.codecQuality(for: .heic)) / 100
            encoded = try Picture.write(
                Picture.image(from: bitmap, space: space), as: .heic, properties: properties.merging([kCGImageDestinationLossyCompressionQuality: quality]) { $1 })
        } else if format == .png, settings.isLossless, picture.depth > 8, !resizes, picture.orientation == 1 {
            // Our pixel pipeline is 8-bit, so deep images go through ImageIO to stay truly lossless.
            let raw = try Picture.write(image, as: .png, properties: settings.keepsInfo ? picture.carriedProperties(width: size.width, height: size.height) : [:])
            encoded = try Engine.squeeze(raw, as: .png, keepsInfo: settings.keepsInfo, orientation: 1)
        } else {
            encoded = try Engine.encode(
                bitmap, as: format, quality: settings.codecQuality(for: format), lossless: settings.isLossless,
                icc: format == .avif ? nil : Picture.profile(for: space),
                exifCarrier: settings.keepsInfo ? picture.exifCarrier(width: size.width, height: size.height) : nil)
        }

        if let fallback, Double(encoded.count) >= Double(fallback.count) * worthwhileSaving {
            return finish(&result, with: fallback, original: original, picture: picture, reencoded: false)
        }
        result.format = format
        if format != own { result.fileExtension = format.fileExtension }
        (result.width, result.height) = size
        return finish(&result, with: encoded, original: original, picture: picture, reencoded: true)
    }

    /// The best version of a file that keeps its exact pixels, or nil if private info can't be removed that way.
    private static func repack(_ original: Data, _ picture: Picture, as format: OutputFormat, settings: Options) throws -> Data? {
        switch format {
        case .jpeg, .png, .webp:
            // Rotation lives in metadata that only JPEG gets to keep.
            guard format == .jpeg || picture.orientation == 1 || settings.keepsInfo else { return nil }
            let clean = try? Engine.scrub(original, as: format, keepsInfo: settings.keepsInfo, orientation: picture.orientation)
            let tight = try? Engine.squeeze(original, as: format, keepsInfo: settings.keepsInfo, orientation: picture.orientation)
            return [clean, tight].compactMap { $0 }.min { $0.count < $1.count }
        case .heic, .avif:
            return settings.keepsInfo || !picture.hasPrivateInfo || settings.isLossless ? original : nil
        case .same:
            return nil
        }
    }

    private static func finish(_ result: inout Compressed, with data: Data, original: Data, picture: Picture, reencoded: Bool) -> Compressed {
        result.data = data
        if !reencoded {
            let lean = Double(data.count) > Double(original.count) * 0.99
            result.notes.append(lean ? .alreadyLean : .losslessRepack)
            if data == original, picture.hasPrivateInfo, result.format == .heic || result.format == .avif { result.notes.append(.infoKept) }
        }
        if picture.isHDR, data != original { result.notes.append(.hdrFlattened) }
        return result
    }
}
