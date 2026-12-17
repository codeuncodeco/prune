import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One image to work on, and where it sat inside whatever was dropped.
public struct SourceItem: Hashable, Sendable {
    public let url: URL
    /// The dropped folder this came from, if it came from one.
    public let root: URL?

    public init(url: URL, root: URL? = nil) {
        self.url = url
        self.root = root
    }

    /// A camera's master file. Prune can read these but never write one back.
    public var isRaw: Bool { UTType(filenameExtension: url.pathExtension)?.conforms(to: .rawImage) == true }

    /// Path of the containing folder relative to the dropped folder: "" or "a/b".
    var subpath: String {
        guard let root else { return "" }
        let base = root.standardizedFileURL.pathComponents
        return url.deletingLastPathComponent().standardizedFileURL.pathComponents.dropFirst(base.count).joined(separator: "/")
    }
}

public struct ScanResult: Sendable {
    public var items: [SourceItem] = []
    /// Dropped directly but unusable. Non-images inside folders are skipped quietly.
    public var rejected: [URL] = []
}

public enum Scanner {
    private static let readable: Set<String> = Set((CGImageSourceCopyTypeIdentifiers() as? [String]) ?? [])

    public static func isImage(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        if type == .svg || type == .pdf { return false }
        return readable.contains(type.identifier) || type.conforms(to: .rawImage)
    }

    /// Expand files and folders into images, in Finder order, each listed once.
    /// `outputFolder` is skipped so results are never fed back in as originals.
    public static func scan(_ urls: [URL], outputFolder: URL?) -> ScanResult {
        var result = ScanResult()
        var seen = Set<String>()
        let output = outputFolder?.resolvingSymlinksInPath().path
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isPackageKey]

        func add(_ item: SourceItem) {
            if seen.insert(item.url.resolvingSymlinksInPath().path).inserted { result.items.append(item) }
        }

        for url in urls {
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isDirectory == true else {
                if isImage(url) { add(SourceItem(url: url)) } else { result.rejected.append(url) }
                continue
            }
            guard values?.isPackage != true, url.resolvingSymlinksInPath().path != output else {
                result.rejected.append(url)
                continue
            }
            let root = url.resolvingSymlinksInPath()
            // The enumerator never follows symlinks, so loops can't happen.
            let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants])
            var found: [URL] = []
            while let file = walker?.nextObject() as? URL {
                // Compare names first: resolving every path in a big folder would be slow.
                if let outputFolder, file.lastPathComponent == outputFolder.lastPathComponent, file.resolvingSymlinksInPath().path == output {
                    walker?.skipDescendants()
                } else if isImage(file), (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                    found.append(file)
                }
            }
            found.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            found.forEach { add(SourceItem(url: $0, root: root)) }
        }
        return result
    }
}
