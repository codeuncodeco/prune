import AppKit
import Observation
import PruneKit
import SwiftUI
import UniformTypeIdentifiers

/// One image in the list.
@MainActor @Observable
final class Row: Identifiable {
    enum State {
        case waiting, working
        case done(Output)
        case skipped(String)
        case failed(String)
    }

    let id = UUID()
    let item: SourceItem
    let number: Int
    /// Pasted or dragged from an app that had no file to give, so it only lives in our temp folder.
    let isTemporary: Bool
    var state = State.waiting
    var isQueued = false
    var format: OutputFormat?
    var quality: QualityMode?
    /// The settings behind the current result.
    fileprivate(set) var ranWith: Options?

    init(item: SourceItem, number: Int, isTemporary: Bool) {
        self.item = item
        self.number = number
        self.isTemporary = isTemporary
    }

    var name: String { item.url.lastPathComponent }
    var output: Output? { if case .done(let output) = state { output } else { nil } }

    /// The original is in the Trash, where apps aren't allowed to read it back.
    var originalIsGone: Bool { output?.placement == .replacedOriginal }

    func settings(from shared: Options) -> Options {
        var s = shared
        if let format { s.format = format }
        if let quality { s.quality = quality }
        if isTemporary { s.destination = .folder }
        return s.effective
    }
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    var settings: Options { didSet { save(settings, "settings") } }
    var recipes: [Recipe] { didSet { save(recipes, "recipes") } }
    private(set) var rows: [Row] = []
    private(set) var isRunning = false
    private(set) var runTotal = 0
    private(set) var runFinished = 0
    var selection: Row.ID?
    var comparing: Row.ID?
    var showsInspector = false
    /// Off by default: nothing is written until the person says go.
    var startsOnDrop: Bool { didSet { UserDefaults.standard.set(startsOnDrop, forKey: "startsOnDrop") } }
    var isDropTarget = false
    var notice: String?

    private var stopper = Stopper()
    private var onceIdle: (() -> Void)?

    private init() {
        settings = Self.load("settings") ?? Options()
        recipes = Self.load("recipes") ?? Self.starterRecipes
        startsOnDrop = UserDefaults.standard.bool(forKey: "startsOnDrop")
    }

    private static let starterRecipes: [Recipe] = {
        var web = Options(), email = Options(), archive = Options()
        (web.format, web.sizing, web.longestEdge) = (.webp, .longestEdge, 1600)
        (email.format, email.quality, email.sizing, email.longestEdge) = (.jpeg, .small, .longestEdge, 1280)
        (archive.quality, archive.keepsInfo) = (.lossless, true)
        return [Recipe(name: "Website", settings: web), Recipe(name: "Email", settings: email), Recipe(name: "Archive", settings: archive)]
    }()

    // MARK: Adding images

    func add(_ urls: [URL], temporary: Bool = false) {
        guard !urls.isEmpty else { return }
        let output = settings.destination == .folder ? settings.folderURL : nil
        Task {
            let scan = await Task.detached(priority: .userInitiated) { Scanner.scan(urls, outputFolder: output) }.value
            let known = Set(rows.map(\.item.url))
            let fresh = scan.items.filter { !known.contains($0.url) }
            let start = rows.count
            withAnimation(.snappy) {
                rows += fresh.enumerated().map { Row(item: $1, number: start + $0 + 1, isTemporary: temporary) }
            }
            if startsOnDrop { rows.suffix(fresh.count).forEach { $0.isQueued = true } }
            notice = Self.notice(for: scan, fresh: fresh.count, output: output)
            pump()
        }
    }

    private static func notice(for scan: ScanResult, fresh: Int, output: URL?) -> String? {
        if let folder = scan.rejected.first(where: { $0.standardizedFileURL.path == output?.standardizedFileURL.path }) {
            return "“\(folder.lastPathComponent)” is where results are saved, so it was left alone."
        }
        if scan.rejected.count == 1 { return "“\(scan.rejected[0].lastPathComponent)” isn't an image Prune can read." }
        if scan.rejected.count > 1 { return "\(scan.rejected.count) files aren't images Prune can read." }
        if scan.items.isEmpty { return "There are no images in there." }
        return fresh == 0 ? "Those are already in the list." : nil
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.prompt = "Prune"
        panel.message = "Choose images or folders"
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func paste() {
        let board = NSPasteboard.general
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            add(urls)
        } else if let image = NSImage(pasteboard: board), let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            let stamp = Date.now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) at \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .current))
            addTemporary(png, name: "Pasted image \(stamp).png")
        } else {
            notice = "There's no image on the clipboard."
        }
    }

    private func addTemporary(_ data: Data, name: String) {
        do {
            let url = try Self.temporaryFolder().appendingPathComponent(name)
            try data.write(to: url)
            add([url], temporary: true)
        } catch {
            notice = "That image couldn't be read."
        }
    }

    nonisolated static func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Prune/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Accept files, folders, and images dragged out of apps that have no file behind them.
    func drop(_ providers: [NSItemProvider]) -> Bool {
        Task {
            var files: [URL] = [], loose: [URL] = []
            for provider in providers {
                if let url = await Self.fileURL(from: provider) { files.append(url) } else if let url = await Self.imageCopy(from: provider) { loose.append(url) }
            }
            if files.isEmpty, loose.isEmpty { notice = "Prune couldn't read what was dropped." }
            add(files)
            add(loose, temporary: true)
        }
        return true
    }

    private static func fileURL(from provider: NSItemProvider) async -> URL? {
        guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { return nil }
        return await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url?.isFileURL == true ? url : nil) }
        }
    }

    private static func imageCopy(from provider: NSItemProvider) async -> URL? {
        guard provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else { return nil }
        return await withCheckedContinuation { done in
            provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
                // The file vanishes when this closure returns, so copy it out first.
                guard let url, let copy = try? temporaryFolder().appendingPathComponent(url.lastPathComponent),
                      (try? FileManager.default.copyItem(at: url, to: copy)) != nil
                else { return done.resume(returning: nil) }
                done.resume(returning: copy)
            }
        }
    }

    // MARK: Pruning

    /// Rows whose result no longer matches the settings, or that never got one.
    var stale: [Row] {
        isRunning ? [] : rows.filter { row in
            if row.originalIsGone { return false }
            return row.ranWith != row.settings(from: settings)
        }
    }

    /// "Prune 12 images" for new arrivals, "Prune again" when redoing finished ones.
    var actionLabel: String {
        let fresh = stale.filter { $0.output == nil }.count
        return fresh == 0 ? "Prune again" : "Prune \(fresh == 1 ? "1 image" : "\(fresh) images")"
    }

    func pruneAgain() {
        stale.forEach { $0.isQueued = true }
        pump()
    }

    private func pump() {
        let batch = rows.filter(\.isQueued)
        guard !isRunning, !batch.isEmpty else { return }
        isRunning = true
        (runTotal, runFinished) = (batch.count, 0)
        stopper = Stopper()

        var jobs: [Job] = []
        for row in batch {
            let settings = row.settings(from: settings)
            let previous = row.output
            row.isQueued = false
            row.ranWith = settings
            jobs.append(Job(id: row.id, item: row.item, number: row.number, settings: settings, previous: previous))
        }
        let previousStates = Dictionary(uniqueKeysWithValues: batch.map { ($0.id, $0.state) })
        batch.forEach { $0.state = .waiting }
        let lookup = Dictionary(uniqueKeysWithValues: batch.map { ($0.id, $0) })
        let events = BatchRunner.run(jobs, protecting: rows.map(\.item.url), stopper: stopper)

        Task {
            for await event in events {
                switch event {
                case .started(let id): lookup[id]?.state = .working
                case .finished(let id, let outcome):
                    runFinished += 1
                    lookup[id]?.state = switch outcome {
                    case .done(let output): .done(output)
                    case .skipped(let why): .skipped(why)
                    case .failed(let why): .failed(why)
                    }
                }
            }
            // Stopped before these got a turn: put back whatever they had.
            for row in batch {
                if case .waiting = row.state {
                    row.state = previousStates[row.id] ?? .waiting
                    row.ranWith = nil
                }
            }
            isRunning = false
            if let onceIdle { return onceIdle() }
            if rows.contains(where: \.isQueued) { return pump() }
            if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
            AccessibilityNotification.Announcement(summary).post()
        }
    }

    func stop() {
        rows.forEach { $0.isQueued = false }
        stopper.stop()
    }

    /// Let images in progress finish, so quitting never leaves half-written files.
    func windDown(then done: @escaping () -> Void) -> Bool {
        guard isRunning else { return false }
        onceIdle = done
        stop()
        return true
    }

    // MARK: List

    var outputs: [Output] { rows.compactMap(\.output) }
    var bytesBefore: Int { outputs.reduce(0) { $0 + $1.originalBytes } }
    var bytesAfter: Int { outputs.reduce(0) { $0 + $1.bytes } }
    var saving: Double { bytesBefore == 0 ? 0 : 1 - Double(bytesAfter) / Double(bytesBefore) }
    var troubled: Int { rows.filter { if case .failed = $0.state { true } else { false } }.count }

    var summary: String {
        let done = outputs.count
        return "\(done) \(done == 1 ? "image" : "images"), \(bytesBefore.asFileSize) to \(bytesAfter.asFileSize)"
    }

    /// Where finished files really are, worked out from the files themselves.
    var savedFolder: URL? {
        let made = outputs.filter { $0.placement == .created }
        guard var shared = made.first?.url.deletingLastPathComponent().pathComponents else { return nil }
        for output in made.dropFirst() {
            let other = output.url.deletingLastPathComponent().pathComponents
            shared = Array(zip(shared, other).prefix { $0 == $1 }.map(\.0))
        }
        return URL(fileURLWithPath: NSString.path(withComponents: shared), isDirectory: true)
    }

    func clear() {
        guard !isRunning else { return }
        withAnimation(.snappy) {
            rows = []
            (selection, comparing, notice) = (nil, nil, nil)
        }
    }

    func remove(_ row: Row) {
        guard !isRunning else { return }
        withAnimation(.snappy) { rows.removeAll { $0.id == row.id } }
        if selection == row.id { selection = nil }
    }

    func row(_ id: Row.ID?) -> Row? { id.flatMap { id in rows.first { $0.id == id } } }

    func moveSelection(_ step: Int) {
        guard !rows.isEmpty else { return }
        let now = rows.firstIndex { $0.id == selection }
        selection = rows[min(max((now ?? (step > 0 ? -1 : rows.count)) + step, 0), rows.count - 1)].id
        if comparing != nil { comparing = selection }
    }

    func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls.filter { FileManager.default.fileExists(atPath: $0.path) })
    }

    // MARK: Settings

    func chooseFolder() {
        let panel = NSOpenPanel()
        (panel.canChooseFiles, panel.canChooseDirectories, panel.canCreateDirectories) = (false, true, true)
        panel.prompt = "Save here"
        panel.message = "Where should pruned images go?"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.folderPath = (url.path as NSString).abbreviatingWithTildeInPath
        settings.destination = .folder
    }

    func saveRecipe(named name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        if let i = recipes.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) {
            recipes[i].settings = settings
        } else {
            recipes.append(Recipe(name: name, settings: settings))
        }
    }

    func isActive(_ recipe: Recipe) -> Bool { recipe.settings.effective == settings.effective }

    private func save(_ value: some Encodable, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
