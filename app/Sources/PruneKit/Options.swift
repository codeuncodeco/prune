import Foundation

public enum OutputFormat: String, Codable, CaseIterable, Sendable {
    case same, jpeg, png, webp, avif, heic

    public var label: String {
        switch self {
        case .same: "Same"
        case .jpeg: "JPEG"
        case .png: "PNG"
        case .webp: "WebP"
        case .avif: "AVIF"
        case .heic: "HEIC"
        }
    }

    public var fileExtension: String {
        self == .jpeg ? "jpg" : rawValue
    }

    /// Whether "Lossless" can be taken literally when converting into this format.
    public var canBeLossless: Bool {
        self == .png || self == .webp
    }
}

public enum QualityMode: String, Codable, CaseIterable, Sendable {
    case lossless, balanced, small, custom
}

public enum Destination: String, Codable, CaseIterable, Sendable {
    case folder, beside, replace
}

public enum Sizing: String, Codable, CaseIterable, Sendable {
    case original, longestEdge, percent
}

public enum ConflictRule: String, Codable, CaseIterable, Sendable {
    case keepBoth, replace, skip
}

/// Everything a person can change. The defaults are the app's opinion.
public struct Options: Codable, Hashable, Sendable {
    public var format = OutputFormat.same
    public var quality = QualityMode.balanced
    public var customQuality = 78
    public var destination = Destination.folder
    public var folderPath = "~/Pictures/Prune"
    public var pattern = "{name}"
    public var sizing = Sizing.original
    public var longestEdge = 2048
    public var percent = 50
    public var keepsInfo = false
    public var conflict = ConflictRule.keepBoth

    public init() {}

    /// Missing or unknown values fall back to defaults, so saved recipes survive app updates.
    public init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? saved.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        format = read(.format, format)
        quality = read(.quality, quality)
        customQuality = read(.customQuality, customQuality)
        destination = read(.destination, destination)
        folderPath = read(.folderPath, folderPath)
        pattern = read(.pattern, pattern)
        sizing = read(.sizing, sizing)
        longestEdge = read(.longestEdge, longestEdge)
        percent = read(.percent, percent)
        keepsInfo = read(.keepsInfo, keepsInfo)
        conflict = read(.conflict, conflict)
    }

    public static let balancedQuality = 78
    public static let smallQuality = 58

    /// Equal when two settings would do the same thing, ignoring values that aren't in use.
    public var effective: Options {
        var s = self
        let defaults = Options()
        if quality != .custom { s.customQuality = defaults.customQuality }
        if destination != .folder { s.folderPath = defaults.folderPath }
        if destination == .replace { (s.pattern, s.conflict) = (defaults.pattern, defaults.conflict) }
        if sizing != .longestEdge { s.longestEdge = defaults.longestEdge }
        if sizing != .percent { s.percent = defaults.percent }
        return s
    }

    public var isLossless: Bool { quality == .lossless }

    /// The one 1–100 number the person thinks in.
    public var qualityValue: Int {
        switch quality {
        case .lossless: 100
        case .balanced: Self.balancedQuality
        case .small: Self.smallQuality
        case .custom: min(max(customQuality, 1), 100)
        }
    }

    /// The same visual quality lands on different numbers in each codec. Offsets were
    /// matched by measuring blockwise SSIM against JPEG 78 on photographs.
    func codecQuality(for format: OutputFormat) -> Int {
        let q = qualityValue
        let mapped = switch format {
        case .jpeg, .webp, .same: q
        case .png: q + 7
        case .avif: q - 6
        case .heic: q <= 78 ? q * 3 / 5 : 46 + (q - 78) * 49 / 22
        }
        return min(max(mapped, 1), 100)
    }

    public var folderURL: URL {
        URL(fileURLWithPath: (folderPath as NSString).expandingTildeInPath, isDirectory: true)
    }

    public func targetSize(width: Int, height: Int) -> (width: Int, height: Int) {
        let scale: Double = switch sizing {
        case .original: 1
        case .longestEdge: min(1, Double(max(longestEdge, 1)) / Double(max(width, height, 1)))
        case .percent: min(1, Double(max(percent, 1)) / 100)
        }
        return (max(1, Int((Double(width) * scale).rounded())), max(1, Int((Double(height) * scale).rounded())))
    }
}

public struct Recipe: Identifiable, Codable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var settings: Options

    public init(name: String, settings: Options) {
        self.name = name
        self.settings = settings
    }
}
