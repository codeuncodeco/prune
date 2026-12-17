import Foundation

/// Enough about a file to tell whether someone changed it since we wrote it.
public struct Fingerprint: Hashable, Sendable, Codable {
    let size: Int
    let modified: Date
    let inode: UInt64

    public init?(_ url: URL) {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path), let size = a[.size] as? Int,
              let modified = a[.modificationDate] as? Date, let inode = a[.systemFileNumber] as? UInt64
        else { return nil }
        self.size = size
        self.modified = modified
        self.inode = inode
    }
}

public struct Output: Sendable, Hashable {
    public enum Placement: Sendable {
        /// A new file that Prune made and may tidy up later.
        case created
        /// Sits where the original was. The original is in the Trash.
        case replacedOriginal
        /// Nothing to gain, so this *is* the original. Never delete it.
        case leftInPlace
    }

    public let url: URL
    public let bytes: Int
    public let originalBytes: Int
    public let format: OutputFormat?
    public let width: Int
    public let height: Int
    public let notes: [Note]
    public let placement: Placement
    public let fingerprint: Fingerprint?

    /// A file Prune made that nobody has changed since, so Prune may replace it.
    public var isOursToReplace: Bool { placement == .created && fingerprint != nil && Fingerprint(url) == fingerprint }

    public var saving: Double { originalBytes == 0 ? 0 : 1 - Double(bytes) / Double(originalBytes) }
}

/// Hands out file names so parallel jobs never collide, and originals are never overwritten.
actor Ledger {
    enum Claim {
        case write(URL, overwrite: Bool)
        case skip
    }

    private var claimed = Set<String>()
    private let originals: Set<String>

    init(originals: [URL]) {
        self.originals = Set(originals.map(Self.key))
    }

    func claim(folder: URL, stem: String, fileExtension: String, rule: ConflictRule, mine: URL?) -> Claim {
        for attempt in 1... {
            let name = attempt == 1 ? stem : "\(stem) \(attempt)"
            let url = folder.appendingPathComponent(name).appendingPathExtension(fileExtension)
            let key = Self.key(url)
            if claimed.contains(key) || originals.contains(key) { continue }
            let isMine = mine.map(Self.key) == key
            let exists = FileManager.default.fileExists(atPath: url.path)
            if exists, !isMine {
                switch rule {
                case .skip: return .skip
                case .keepBoth: continue
                case .replace:
                    var isFolder: ObjCBool = false
                    FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
                    if isFolder.boolValue { continue }
                }
            }
            claimed.insert(key)
            return .write(url, overwrite: exists)
        }
        return .skip
    }

    /// Mac disks ignore case and Unicode spelling, so names must be compared that way too.
    static func key(_ url: URL) -> String {
        url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent)
            .path.precomposedStringWithCanonicalMapping.lowercased()
    }
}
