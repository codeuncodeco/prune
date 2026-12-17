import Foundation

/// File names like `{name}-{w}x{h}` or `trip-{n:03}`.
public struct NamePattern {
    public struct Values {
        public var name: String
        public var number: Int
        public var date: Date
        public var width: Int
        public var height: Int
        public var format: String
        public var folder: String

        public init(name: String, number: Int, date: Date, width: Int, height: Int, format: String, folder: String) {
            self.name = name
            self.number = number
            self.date = date
            self.width = width
            self.height = height
            self.format = format
            self.folder = folder
        }
    }

    public static let tokens = ["name", "n", "n:03", "date", "w", "h", "format", "folder"]

    public let text: String
    public init(_ text: String) { self.text = text }

    private static let finder = try! NSRegularExpression(pattern: #"\{([^{}]*)\}"#)

    /// Anything in braces that isn't a token, so the UI can point it out.
    public var unknownTokens: [String] {
        matches.map(\.token).filter { value(of: $0, .init(name: "a", number: 1, date: .now, width: 1, height: 1, format: "a", folder: "a")) == nil }
    }

    /// A safe file name without extension. Never empty, never a path.
    public func stem(_ values: Values) -> String {
        var out = ""
        var end = text.startIndex
        for match in matches {
            out += text[end..<match.range.lowerBound]
            out += value(of: match.token, values) ?? String(text[match.range])
            end = match.range.upperBound
        }
        out += text[end...]
        let clean = Self.sanitise(out)
        return clean.isEmpty ? Self.sanitise(values.name) : clean
    }

    private var matches: [(range: Range<String.Index>, token: String)] {
        Self.finder.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            guard let whole = Range($0.range, in: text), let inner = Range($0.range(at: 1), in: text) else { return nil }
            return (whole, String(text[inner]))
        }
    }

    private func value(of token: String, _ v: Values) -> String? {
        switch token {
        case "name": return v.name
        case "n": return String(v.number)
        case "w": return String(v.width)
        case "h": return String(v.height)
        case "format": return v.format
        case "folder": return v.folder
        case "date":
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.string(from: v.date)
        default:
            guard token.hasPrefix("n:0"), let digits = Int(token.dropFirst(2)), (1...9).contains(digits) else { return nil }
            let number = String(v.number)
            return String(repeating: "0", count: max(0, digits - number.count)) + number
        }
    }

    static func sanitise(_ name: String) -> String {
        var s = String(name.map { "/:\0\n\r".contains($0) ? "-" : $0 }).trimmingCharacters(in: .whitespaces)
        while s.hasPrefix(".") { s.removeFirst() }
        while s.utf8.count > 220 { s.removeLast() } // leaves room for " 2" and an extension
        return s
    }
}
