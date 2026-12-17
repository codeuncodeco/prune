import Foundation
import ImageIO
import os

public struct Job: Identifiable, Sendable {
    public let id: UUID
    public let item: SourceItem
    /// Position in the batch, starting at 1. Fills `{n}`.
    public let number: Int
    public let settings: Options
    /// What an earlier run produced, which this run replaces if it's untouched.
    public let previous: Output?

    public init(id: UUID = UUID(), item: SourceItem, number: Int, settings: Options, previous: Output? = nil) {
        self.id = id
        self.item = item
        self.number = number
        self.settings = settings
        self.previous = previous
    }

    /// "Replace" is fine for swapping a JPEG for a smaller one, but it would trade a RAW
    /// master for a throwaway copy. Those stay put, and the result goes right beside them.
    public var sparingMasters: Job {
        guard settings.destination == .replace, item.isRaw else { return self }
        var settings = settings
        settings.destination = .beside
        return Job(id: id, item: SourceItem(url: item.url), number: number, settings: settings, previous: previous)
    }
}

public enum Outcome: Sendable {
    case done(Output)
    case skipped(String)
    case failed(String)
}

public enum BatchEvent: Sendable {
    case started(Job.ID)
    case finished(Job.ID, Outcome)
}

/// Ask a running batch to wind down. Images already in progress finish and report back.
public final class Stopper: Sendable {
    private let flag = OSAllocatedUnfairLock(initialState: false)
    public init() {}
    public var isStopped: Bool { flag.withLock { $0 } }
    public func stop() { flag.withLock { $0 = true } }
}

public enum BatchRunner {
    /// Moves a file to the Trash and says where it went. The checks swap this out to leave the real Trash alone.
    public static var trash: @Sendable (URL) throws -> URL? = { url in
        var landed: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &landed)
        return landed as URL?
    }

    /// Run jobs in parallel. `protecting` lists further files that must never be overwritten.
    public static func run(_ jobs: [Job], protecting: [URL] = [], stopper: Stopper = Stopper()) -> AsyncStream<BatchEvent> {
        AsyncStream { continuation in
            Task.detached(priority: .userInitiated) {
                let ledger = Ledger(originals: jobs.map(\.item.url) + protecting)
                let cores = ProcessInfo.processInfo.activeProcessorCount
                // AVIF already spreads one image over every core.
                let workers = jobs.contains { $0.settings.format == .avif } ? max(1, cores / 3) : max(2, cores - 2)
                let memory = PixelBudget(total: Int(ProcessInfo.processInfo.physicalMemory / 4 / 20)) // about 20 bytes a pixel, in a quarter of RAM
                await withTaskGroup(of: Void.self) { group in
                    var queue = jobs.makeIterator()
                    func next() {
                        guard !stopper.isStopped, let job = queue.next() else { return }
                        group.addTask {
                            let cost = pixelCount(of: job.item.url)
                            let granted = await memory.take(cost)
                            if !stopper.isStopped {
                                continuation.yield(.started(job.id))
                                continuation.yield(.finished(job.id, await perform(job, ledger: ledger)))
                            }
                            await memory.give(granted)
                        }
                    }
                    for _ in 0..<workers { next() }
                    while await group.next() != nil { next() }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in stopper.stop() }
        }
    }

    private static func pixelCount(of url: URL) -> Int {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int
        else { return 0 }
        return w * h
    }

    static func perform(_ requested: Job, ledger: Ledger) async -> Outcome {
        let job = requested.sparingMasters
        do {
            let original = job.item.url
            var compressed = try autoreleasepool {
                let data = try read(original)
                return (try Compressor.compress(data, fileExtension: original.pathExtension, settings: job.settings), data.count)
            }
            if job.settings.destination != requested.settings.destination { compressed.0.notes.append(.rawKept) }
            return try await save(compressed.0, originalBytes: compressed.1, job: job, ledger: ledger)
        } catch let error as PruneError {
            return .failed(error.message)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private static func read(_ url: URL) throws -> Data {
        guard FileManager.default.fileExists(atPath: url.path) else { throw PruneError("The original isn't there any more.") }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        if data.isEmpty { throw PruneError("This file is empty.") }
        return data
    }

    private static func save(_ c: Compressed, originalBytes: Int, job: Job, ledger: Ledger) async throws -> Outcome {
        let original = job.item.url
        let settings = job.settings
        let previous = job.previous.flatMap { $0.isOursToReplace ? $0 : nil }

        func output(_ url: URL, _ placement: Output.Placement) -> Outcome {
            .done(Output(
                url: url, bytes: c.data.count, originalBytes: originalBytes, format: c.format, width: c.width, height: c.height, notes: c.notes,
                placement: placement, fingerprint: Fingerprint(url)))
        }

        if settings.destination == .replace, c.notes.contains(.severalImages) || c.data.count == originalBytes && c.notes.contains(.alreadyLean) {
            discard(previous, unless: original)
            return output(original, .leftInPlace) // nothing to gain, so leave it exactly where it is
        }

        let folder = outputFolder(for: job)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        // Write beside the final spot first, so a half-written file never has a real name.
        let temporary = folder.appendingPathComponent(".prune-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try c.data.write(to: temporary, options: .withoutOverwriting)
        try verify(temporary, against: c, fully: settings.destination == .replace)

        if settings.destination == .replace {
            return try await replace(original, with: temporary, c, ledger: ledger, output: output) { discard(previous, unless: $0) }
        }

        let claim = await ledger.claim(folder: folder, stem: stem(for: job, c), fileExtension: c.fileExtension, rule: settings.conflict, mine: previous?.url)
        guard case .write(let url, let overwrite) = claim else { return .skipped("A file with this name already exists.") }
        try move(temporary, to: url, overwrite: overwrite)
        discard(previous, unless: url)
        return output(url, .created)
    }

    private static func replace(
        _ original: URL, with temporary: URL, _ c: Compressed, ledger: Ledger, output: (URL, Output.Placement) -> Outcome, cleanUp: (URL) -> Void
    ) async throws -> Outcome {
        var final = original
        if original.pathExtension.lowercased() != c.fileExtension.lowercased() {
            let claim = await ledger.claim(
                folder: original.deletingLastPathComponent(), stem: original.deletingPathExtension().lastPathComponent, fileExtension: c.fileExtension,
                rule: .keepBoth, mine: nil)
            guard case .write(let url, _) = claim else { return .skipped("A file with this name already exists.") }
            final = url
        }
        let trashed = try trash(original)
        do {
            try move(temporary, to: final, overwrite: false)
        } catch {
            if let trashed { try? FileManager.default.moveItem(at: trashed, to: original) }
            throw error
        }
        cleanUp(final)
        return output(final, .replacedOriginal)
    }

    /// Remove an earlier result of ours once its successor is safely in place.
    private static func discard(_ previous: Output?, unless url: URL) {
        guard let previous, Ledger.key(previous.url) != Ledger.key(url), previous.isOursToReplace else { return }
        try? FileManager.default.removeItem(at: previous.url)
    }

    private static func move(_ from: URL, to: URL, overwrite: Bool) throws {
        let flags = overwrite ? 0 : UInt32(RENAME_EXCL)
        guard renamex_np(from.path, to.path, flags) == 0 else {
            throw PruneError("Couldn't save \(to.lastPathComponent): \(String(cString: strerror(errno))).")
        }
    }

    private static func verify(_ url: URL, against c: Compressed, fully: Bool) throws {
        let problem = PruneError("The result didn't pass its check, so nothing was saved.")
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw problem }
        if c.notes.contains(.severalImages) { return }
        guard let p = CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int, max(w, h) == max(c.width, c.height)
        else { throw problem }
        if fully {
            _ = try Picture(data: Data(contentsOf: url)).fullImage()
        }
    }

    static func outputFolder(for job: Job) -> URL {
        let item = job.item
        switch job.settings.destination {
        case .replace:
            return item.url.deletingLastPathComponent()
        case .beside:
            guard let root = item.root else { return item.url.deletingLastPathComponent() }
            return append(item.subpath, to: root.deletingLastPathComponent().appendingPathComponent(root.lastPathComponent + "-min", isDirectory: true))
        case .folder:
            guard let root = item.root else { return job.settings.folderURL }
            return append(item.subpath, to: job.settings.folderURL.appendingPathComponent(root.lastPathComponent, isDirectory: true))
        }
    }

    private static func append(_ subpath: String, to url: URL) -> URL {
        subpath.isEmpty ? url : url.appendingPathComponent(subpath, isDirectory: true)
    }

    private static func stem(for job: Job, _ c: Compressed) -> String {
        let url = job.item.url
        let name = url.deletingPathExtension().lastPathComponent
        let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        let stem = NamePattern(job.settings.pattern).stem(.init(
            name: name, number: job.number, date: c.captureDate ?? created ?? .now, width: c.width, height: c.height,
            format: c.format?.fileExtension ?? c.fileExtension, folder: url.deletingLastPathComponent().lastPathComponent))
        // Right next to its original, a same-named result needs to say which one it is.
        if job.settings.destination == .beside, job.item.root == nil, stem.lowercased() == name.lowercased(), c.fileExtension.lowercased() == url.pathExtension.lowercased() {
            return stem + "-min"
        }
        return stem
    }
}

/// Keeps a pile of huge images from being in memory all at once.
actor PixelBudget {
    private let total: Int
    private var free: Int
    private var waiting: [(cost: Int, resume: CheckedContinuation<Void, Never>)] = []

    init(total: Int) {
        self.total = total
        free = total
    }

    /// Returns what was actually taken: an image bigger than the budget gets all of it, and runs alone.
    func take(_ cost: Int) async -> Int {
        let cost = min(cost, total)
        if waiting.isEmpty, free >= cost {
            free -= cost
        } else {
            await withCheckedContinuation { waiting.append((cost, $0)) }
        }
        return cost
    }

    func give(_ cost: Int) {
        free += cost
        while let first = waiting.first, free >= first.cost {
            free -= first.cost
            waiting.removeFirst().resume.resume()
        }
    }
}
