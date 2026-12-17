import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import PruneKit
import UniformTypeIdentifiers

// XCTest needs full Xcode, so this is a plain program: it prints what failed and exits 1.

var (passed, failed) = (0, 0)
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else {
        failed += 1
        print("✗ line \(line): \(what)")
    }
}

let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("prune-checks-\(UUID().uuidString)", isDirectory: true)
try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: sandbox) }

func place(_ path: String) -> URL { sandbox.appendingPathComponent(path) }
func hash(_ url: URL) -> String { (try? Data(contentsOf: url)).map { SHA256.hash(data: $0).description } ?? "missing" }
func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
func settings(_ out: String = "out", _ change: (inout Options) -> Void = { _ in }) -> Options {
    var s = Options()
    s.folderPath = place(out).path
    change(&s)
    return s
}

func run(_ items: [SourceItem], _ s: Options, previous: [Output?]? = nil) async -> [Outcome] {
    let jobs = items.enumerated().map { Job(item: $1, number: $0 + 1, settings: s, previous: previous?[$0]) }
    var outcomes: [UUID: Outcome] = [:]
    for await case .finished(let id, let outcome) in BatchRunner.run(jobs) { outcomes[id] = outcome }
    return jobs.map { outcomes[$0.id] ?? .failed("never ran") }
}
func run(_ urls: [URL], _ s: Options, previous: [Output?]? = nil) async -> [Outcome] {
    await run(urls.map { SourceItem(url: $0) }, s, previous: previous)
}
extension Outcome {
    var output: Output? { if case .done(let o) = self { o } else { nil } }
    var isFailure: Bool { if case .failed = self { true } else { false } }
    var isSkip: Bool { if case .skipped = self { true } else { false } }
}

// MARK: Names
do {
    let values = NamePattern.Values(name: "beach", number: 7, date: Date(timeIntervalSince1970: 1_710_000_000), width: 1600, height: 900, format: "webp", folder: "Goa")
    check(NamePattern("{name}").stem(values) == "beach", "plain name")
    check(NamePattern("{folder}-{n:03}_{w}x{h}").stem(values) == "Goa-007_1600x900", "several tokens")
    check(NamePattern("{date}").stem(values).hasPrefix("2024-03-"), "date")
    check(NamePattern("{oops}-{name}").stem(values) == "{oops}-beach", "unknown tokens stay visible")
    check(NamePattern("{oops}{name}").unknownTokens == ["oops"], "unknown tokens are reported")
    check(NamePattern("  ").stem(values) == "beach", "blank falls back to the name")
    check(NamePattern("../../{name}").stem(values) == "-..-beach", "a pattern can't climb out of its folder")
    check(NamePattern(String(repeating: "é", count: 400)).stem(values).utf8.count <= 220, "long names are cut")
}

// MARK: Saved settings
do {
    var s = Options()
    (s.format, s.sizing, s.longestEdge, s.pattern) = (.avif, .longestEdge, 900, "{n}")
    check(try JSONDecoder().decode(Options.self, from: JSONEncoder().encode(s)) == s, "settings survive saving")
    let old = try JSONDecoder().decode(Options.self, from: Data(#"{"format":"webp","quality":"from-the-future"}"#.utf8))
    check(old.format == .webp && old.quality == .balanced && old.longestEdge == 2048, "older or newer saves still load")
}

// MARK: Formats and sizes
let photo = Fixture.save([Fixture.photo(640, 420)], to: place("in/photo.jpg"), .jpeg, properties: Fixture.privateInfo)
let clear = Fixture.save([Fixture.photo(300, 200, alpha: true)], to: place("in/clear.png"), .png)
let heic = Fixture.save([Fixture.photo(640, 420)], to: place("in/phone.heic"), .heic, properties: Fixture.privateInfo)
let wide = Fixture.save([Fixture.photo(400, 300, space: Fixture.space(CGColorSpace.displayP3))], to: place("in/wide.jpg"), .jpeg)
let originals = [photo, clear, heic, wide]
let before = originals.map(hash)

for format in OutputFormat.allCases {
    let results = await run(originals, settings("formats-\(format.rawValue)") { $0.format = format })
    for (source, result) in zip(originals, results) {
        guard let output = result.output, let a = Decoded(source), let b = Decoded(output.url) else {
            check(false, "\(source.lastPathComponent) → \(format): \(result)")
            continue
        }
        let label = "\(source.lastPathComponent) → \(format)"
        if source != clear || format != .jpeg {
            let difference = a.difference(b) ?? 999
            check(difference < 7, "\(label) looks like the original (differs by \(difference))")
        }
        check(!b.hasPrivateInfo, "\(label) has no private info")
        check(output.bytes == (try? Data(contentsOf: output.url).count), "\(label) reports its true size")
        if format == .same { check(output.bytes <= output.originalBytes && output.url.pathExtension == source.pathExtension, "\(label) never grows") }
        if source == clear, format != .jpeg { check(b.pixel(0.9, 0.5)[3] == 0, "\(label) keeps transparency") }
        if source == wide, format != .avif { check(b.profile?.contains("P3") == true, "\(label) keeps its wide-gamut profile, got \(b.profile ?? "none")") }
    }
}
check(originals.map(hash) == before, "originals are untouched")

do {
    let results = await run([photo, heic], settings("keep") { $0.keepsInfo = true; $0.format = .webp })
    check(results.allSatisfy { $0.output.flatMap { Decoded($0.url) }?.hasPrivateInfo == true }, "info is kept on request (WebP)")
    for format in [OutputFormat.jpeg, .png, .heic, .avif] {
        let r = await run([heic], settings("keep-\(format)") { $0.keepsInfo = true; $0.format = format })
        check(r[0].output.flatMap { Decoded($0.url) }?.hasPrivateInfo == true, "info is kept on request (\(format))")
    }
    let small = await run([photo, clear], settings("sized") { $0.sizing = .longestEdge; $0.longestEdge = 320 })
    check(small[0].output?.width == 320 && small[0].output?.height == 210, "longest edge")
    check(small[1].output?.width == 300, "never enlarges")
    check(Decoded(small[0].output!.url)?.width == 320, "the file really is smaller")
    let half = await run([photo], settings("half") { $0.sizing = .percent; $0.percent = 50 })
    check(half[0].output?.width == 320, "percent")
}

// MARK: Rotation
for orientation in 1...8 {
    for format in [OutputFormat.same, .png] {
        let source = Fixture.save([Fixture.photo(200, 120)], to: place("turn/\(orientation).jpg"), .jpeg, properties: [kCGImagePropertyOrientation: orientation])
        for quality in [QualityMode.small, .lossless] {
            let r = await run([source], settings("turned") { $0.format = format; $0.quality = quality })
            let difference = r[0].output.flatMap { Decoded($0.url) }.flatMap { Decoded(source)!.difference($0) } ?? 999
            check(difference < 9, "rotation \(orientation) to \(format) at \(quality) stays upright (differs by \(difference))")
        }
    }
}

// MARK: Lossless means lossless
do {
    let deep = Fixture.save([Fixture.deep(120, 80)], to: place("in/deep.tiff"), .tiff)
    let r = await run([photo, clear, deep], settings("lossless") { $0.quality = .lossless })
    for (source, result) in zip([photo, clear, deep], r) {
        check(result.output.flatMap { Decoded($0.url) }.flatMap { Decoded(source)!.difference($0) } == 0, "\(source.lastPathComponent) lossless is identical")
    }
    check((r[2].output.flatMap { Decoded($0.url) }?.properties[kCGImagePropertyDepth] as? Int) == 16, "16-bit stays 16-bit")
}

// MARK: Running twice doesn't wear an image down
do {
    let once = await run([photo], settings("once"))
    let twice = await run([once[0].output!.url], settings("twice"))
    check(twice[0].output?.notes.contains(.alreadyLean) == true, "a pruned JPEG is already lean, got \(twice[0])")
    check(Decoded(once[0].output!.url)!.difference(Decoded(twice[0].output!.url)!) == 0, "and its pixels don't change")
}

// MARK: Formats that need a rule
do {
    let frames = (1...3).map { Fixture.photo(60, 40, seed: UInt64($0)) }
    let gif = Fixture.save(frames, to: place("rule/dance.gif"), .gif)
    let flat = Fixture.save([Fixture.flat(400, 300)], to: place("rule/logo.bmp"), .bmp)
    let tiff = Fixture.save([Fixture.photo(300, 200)], to: place("rule/scan.tiff"), .tiff)
    let pages = Fixture.save(frames, to: place("rule/pages.tiff"), .tiff)
    let r = await run([gif, flat, tiff, pages], settings("rules"))
    check(r[0].output?.notes == [.severalImages] && hash(gif) == hash(r[0].output!.url), "animated GIF is copied exactly")
    check(r[1].output?.format == .png, "flat BMP becomes PNG")
    check(r[2].output?.format == .jpeg, "photographic TIFF becomes JPEG")
    check(r[3].output?.notes == [.severalImages], "multi-page TIFF isn't flattened")
    let forced = await run([gif], settings("rules2") { $0.format = .jpeg })
    check(forced[0].output?.url.pathExtension == "gif", "animation survives even when converting")
}

// MARK: RAW originals are never replaced
do {
    let replace = settings { $0.destination = .replace }
    for name in ["a.ARW", "a.cr3", "a.dng", "a.nef"] {
        let job = Job(item: SourceItem(url: place("x/\(name)"), root: sandbox), number: 1, settings: replace).sparingMasters
        check(job.settings.destination == .beside && job.item.root == nil, "\(name) stays, with the result right beside it")
    }
    check(Job(item: SourceItem(url: photo), number: 1, settings: replace).sparingMasters.settings.destination == .replace, "JPEGs can still be replaced")
}

// MARK: RAW
// Macs can't write RAW files, so these need real ones: PRUNE_RAW=/path/to/photo.arw PruneChecks
if let path = ProcessInfo.processInfo.environment["PRUNE_RAW"] {
    let raw = URL(fileURLWithPath: path)
    let untouched = hash(raw)
    for (format, size) in [(OutputFormat.same, 6000), (.webp, 1600), (.heic, 1600), (.avif, 1600)] {
        let r = await run([raw], settings("raw-\(format)") { $0.format = format; $0.sizing = .longestEdge; $0.longestEdge = size })
        guard let output = r[0].output, let result = Decoded(output.url) else {
            check(false, "RAW to \(format): \(r[0])")
            continue
        }
        let reference = Fixture.save([Decoded(raw)!.scaled(to: result.width, result.height)], to: place("raw-reference/\(format).png"), .png)
        let difference = Decoded(reference)!.difference(result) ?? 999
        check(difference < 7, "RAW to \(format) looks like macOS's own version (differs by \(difference))")
        check(!result.hasPrivateInfo, "RAW to \(format) has no private info")
        print("  RAW to \(format): \(result.width)x\(result.height), \(output.originalBytes) to \(output.bytes), differs by \(difference), notes \(output.notes)")
    }
    let copy = place("raw-replace").appendingPathComponent(raw.lastPathComponent)
    try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: raw, to: copy)
    let swapped = await run([copy], settings { $0.destination = .replace })
    check(hash(copy) == untouched && swapped[0].output?.notes.contains(.rawKept) == true, "replace mode leaves a RAW alone: \(swapped[0])")

    let cut = place("raw-cut/cut").appendingPathExtension(raw.pathExtension)
    try FileManager.default.createDirectory(at: cut.deletingLastPathComponent(), withIntermediateDirectories: true)
    for part in [0.02, 0.5] {
        let data = try Data(contentsOf: raw)
        try data.prefix(Int(Double(data.count) * part)).write(to: cut)
        let r = await run([cut], settings("raw-cut-out"))
        check(r[0].isFailure, "a RAW file cut to \(Int(part * 100))% is refused: \(r[0])")
    }
    check(hash(raw) == untouched, "the RAW original is untouched")
}

// MARK: Damage
do {
    let data = try Data(contentsOf: photo)
    let cut = place("bad/cut.jpg"), text = place("bad/text.png"), empty = place("bad/empty.jpg")
    try FileManager.default.createDirectory(at: place("bad"), withIntermediateDirectories: true)
    try data.prefix(data.count / 2).write(to: cut)
    try Data("hello".utf8).write(to: text)
    try Data().write(to: empty)
    let r = await run([cut, text, empty, place("bad/gone.jpg"), photo], settings("bad-out"))
    check(r[0...3].allSatisfy(\.isFailure), "damaged files fail: \(r[0...3])")
    check(r[4].output != nil, "and don't stop the rest")
    check(try FileManager.default.contentsOfDirectory(atPath: place("bad-out").path).count == 1, "no debris is left behind")
}

// MARK: Folders
do {
    let root = place("Trip 🌴")
    Fixture.save([Fixture.photo(80, 60)], to: root.appendingPathComponent("a.jpg"), .jpeg)
    Fixture.save([Fixture.photo(80, 60)], to: root.appendingPathComponent("día/día 2/b.jpg"), .jpeg)
    Fixture.save([Fixture.photo(80, 60)], to: root.appendingPathComponent(".hidden/c.jpg"), .jpeg)
    Fixture.save([Fixture.photo(80, 60)], to: root.appendingPathComponent("My.photoslibrary/d.jpg"), .jpeg)
    Fixture.save([Fixture.photo(80, 60)], to: root.appendingPathComponent("Prune/old.jpg"), .jpeg)
    try Data("notes".utf8).write(to: root.appendingPathComponent("notes.txt"))
    try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)
    let output = root.appendingPathComponent("Prune")
    let scan = Scanner.scan([root, root.appendingPathComponent("a.jpg")], outputFolder: output)
    check(scan.items.map(\.url.lastPathComponent) == ["a.jpg", "b.jpg"], "finds the right files once: \(scan.items.map(\.url.path))")
    check(Scanner.scan([output], outputFolder: output).rejected == [output], "refuses its own output folder")
    _ = await run(scan.items, settings("tree"))
    check(exists(place("tree/Trip 🌴/a.jpg")) && exists(place("tree/Trip 🌴/día/día 2/b.jpg")), "keeps folder structure")
    _ = await run(scan.items, settings { $0.destination = .beside })
    check(exists(place("Trip 🌴-min/día/día 2/b.jpg")), "beside makes a sibling folder")
    _ = await run([photo], settings { $0.destination = .beside })
    check(exists(place("in/photo-min.jpg")) && hash(photo) == before[0], "beside adds -min and leaves the original alone")
}

// MARK: Names that clash
do {
    let a = Fixture.save([Fixture.photo(80, 60)], to: place("c1/Same.jpg"), .jpeg)
    let b = Fixture.save([Fixture.photo(90, 60)], to: place("c2/same.jpg"), .jpeg)
    let c = Fixture.save([Fixture.photo(90, 60)], to: place("c3/same.png"), .png)
    let r = await run([a, b, c], settings("clash") { $0.format = .jpeg })
    check(Set(r.compactMap { $0.output?.url.path.lowercased() }).count == 3, "three same-named files stay three files")
    let skip = await run([a], settings("clash") { $0.conflict = .skip; $0.pattern = "same" })
    check(skip[0].isSkip, "skip rule")
    let replaced = await run([a], settings("clash") { $0.conflict = .replace; $0.pattern = "same" })
    check(replaced[0].output?.url.lastPathComponent == "same.jpg", "replace rule")
    let self1 = hash(a)
    let self2 = await run([a], settings("c1") { $0.conflict = .replace })
    check(hash(a) == self1 && self2[0].output?.url.lastPathComponent == "Same 2.jpg", "an original is never overwritten, whatever the rule")
}

// MARK: Prune again
do {
    let first = await run([photo, wide], settings("again"))
    let out = first.map(\.output!)
    let handle = try FileHandle(forWritingTo: out[1].url) // someone edits the second result
    try handle.seekToEnd()
    try handle.write(contentsOf: Data([0]))
    try handle.close()
    let edited = hash(out[1].url)
    let second = await run([photo, wide], settings("again") { $0.format = .webp }, previous: out)
    check(second.allSatisfy { $0.output?.url.pathExtension == "webp" }, "rerun in a new format")
    check(!exists(out[0].url), "the untouched earlier result is replaced")
    check(hash(out[1].url) == edited, "the edited one is left alone")
    let third = await run([photo], settings("again") { $0.format = .webp; $0.quality = .small }, previous: [second[0].output])
    check(third[0].output?.url == second[0].output?.url, "rerun reuses the same name")
}

// MARK: Replace
let bin = place("bin")
try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
BatchRunner.trash = { url in
    let spot = bin.appendingPathComponent(url.lastPathComponent)
    try FileManager.default.moveItem(at: url, to: spot)
    return spot
}
do {
    let a = Fixture.save([Fixture.photo(500, 400)], to: place("swap/a.jpg"), .jpeg, quality: 1)
    let b = Fixture.save([Fixture.photo(300, 200)], to: place("swap/b.png"), .png)
    let untouched = Fixture.save([Fixture.photo(300, 200)], to: place("swap/b.webp.jpg"), .jpeg)
    let (size, originalHash) = (try Data(contentsOf: a).count, hash(a))
    let r = await run([a], settings { $0.destination = .replace })
    let newSize = try Data(contentsOf: a).count
    check(r[0].output?.url.lastPathComponent == "a.jpg" && newSize < size, "replace keeps the name: \(r[0])")
    check(hash(bin.appendingPathComponent("a.jpg")) == originalHash, "the original is in the Trash, intact")
    let converted = await run([b], settings { $0.destination = .replace; $0.format = .webp })
    check(converted[0].output?.url.lastPathComponent == "b.webp" && !exists(b) && exists(untouched), "replace can convert: \(converted[0])")
    let lean = await run([a], settings { $0.destination = .replace })
    let kept = hash(a)
    let moved = await run([a], settings("moved") { $0.format = .webp }, previous: [lean[0].output])
    check(moved[0].output != nil && hash(a) == kept, "a rerun never deletes an original that was left in place")
    check(lean[0].output?.url == a && lean[0].output?.notes.contains(.alreadyLean) == true, "nothing to gain leaves the file in place: \(lean[0])")
}

// MARK: Cancelling
do {
    let many = (0..<40).map { SourceItem(url: Fixture.save([Fixture.photo(600, 400, seed: UInt64($0))], to: place("many/\($0).jpg"), .jpeg)) }
    let jobs = many.enumerated().map { Job(item: $1, number: $0 + 1, settings: settings("cancelled")) }
    let stopper = Stopper()
    var finished = 0
    for await case .finished in BatchRunner.run(jobs, stopper: stopper) {
        finished += 1
        if finished == 3 { stopper.stop() }
    }
    let files = try FileManager.default.contentsOfDirectory(atPath: place("cancelled").path)
    check(finished < 40 && files.count == finished, "stopping reports every file it wrote (\(files.count) files, \(finished) reported)")
}

print(failed == 0 ? "✓ all \(passed) checks passed" : "\(failed) failed, \(passed) passed")
try? FileManager.default.removeItem(at: sandbox)
exit(failed == 0 ? 0 : 1)
