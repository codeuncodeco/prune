import Foundation
import PruneKit

let usage = """
prune-cli: the Prune pipeline without the meadow.

  prune-cli [options] <images or folders…>

  --to FORMAT        same (default), jpeg, png, webp, avif, heic
  --quality Q        balanced (default), small, lossless, or 1-100
  --out FOLDER       save here (default ~/Pictures/Prune)
  --beside           save next to the originals
  --replace          replace originals, which go to the Trash
  --name PATTERN     e.g. "{name}-{w}x{h}" or "trip-{n:03}"
  --max-edge PIXELS  shrink so the longest side fits
  --percent N        shrink to N percent
  --keep-info        keep location and camera details
  --on-conflict RULE keepBoth (default), replace, skip
"""

func die(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

var settings = Options()
var paths: [URL] = []
var arguments = CommandLine.arguments.dropFirst().makeIterator()
func value(_ flag: String) -> String {
    guard let next = arguments.next() else { die("\(flag) needs a value") }
    return next
}
func number(_ flag: String) -> Int {
    guard let n = Int(value(flag)), n > 0 else { die("\(flag) needs a whole number above zero") }
    return n
}

while let argument = arguments.next() {
    switch argument {
    case "--to":
        guard let format = OutputFormat(rawValue: value(argument)) else { die("Unknown format") }
        settings.format = format
    case "--quality":
        let text = value(argument)
        if let mode = QualityMode(rawValue: text), mode != .custom {
            settings.quality = mode
        } else if let n = Int(text), (1...100).contains(n) {
            (settings.quality, settings.customQuality) = (.custom, n)
        } else {
            die("Quality is balanced, small, lossless or 1-100")
        }
    case "--out": (settings.destination, settings.folderPath) = (.folder, URL(fileURLWithPath: value(argument)).path)
    case "--beside": settings.destination = .beside
    case "--replace": settings.destination = .replace
    case "--name": settings.pattern = value(argument)
    case "--max-edge": (settings.sizing, settings.longestEdge) = (.longestEdge, number(argument))
    case "--percent": (settings.sizing, settings.percent) = (.percent, number(argument))
    case "--keep-info": settings.keepsInfo = true
    case "--on-conflict":
        guard let rule = ConflictRule(rawValue: value(argument)) else { die("Unknown rule") }
        settings.conflict = rule
    case "--help", "-h":
        print(usage)
        exit(0)
    default:
        if argument.hasPrefix("--") { die("Unknown option \(argument)\n\n\(usage)") }
        paths.append(URL(fileURLWithPath: argument))
    }
}
if paths.isEmpty { die(usage) }

let scan = Scanner.scan(paths, outputFolder: settings.destination == .folder ? settings.folderURL : nil)
scan.rejected.forEach { print("✗ \($0.lastPathComponent)  can't be used here") }
let jobs = scan.items.enumerated().map { Job(item: $1, number: $0 + 1, settings: settings) }
let names = Dictionary(uniqueKeysWithValues: jobs.map { ($0.id, $0.item.url.lastPathComponent) })
let clock = ContinuousClock()
let start = clock.now
var (before, after, failures) = (0, 0, scan.rejected.count)

for await case .finished(let id, let outcome) in BatchRunner.run(jobs) {
    let name = names[id] ?? "?"
    switch outcome {
    case .done(let o):
        before += o.originalBytes
        after += o.bytes
        let notes = o.notes.isEmpty ? "" : "  (" + o.notes.map(\.label).joined(separator: ", ") + ")"
        print("✓ \(name) → \(o.url.path)  \(o.originalBytes) → \(o.bytes)  \(String(format: "%+.0f%%", -o.saving * 100))\(notes)")
    case .skipped(let why): print("– \(name)  \(why)")
    case .failed(let why):
        failures += 1
        print("✗ \(name)  \(why)")
    }
}
print(String(format: "%d images, %.1f MB → %.1f MB in %.1fs", jobs.count, Double(before) / 1e6, Double(after) / 1e6, Double((clock.now - start).components.seconds) + Double((clock.now - start).components.attoseconds) / 1e18))
exit(failures == 0 ? 0 : 1)
