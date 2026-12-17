import AppKit
import PruneKit
import SwiftUI

/// Scripted steps for checking the interface without a person at the keyboard.
/// Compiled out of the real app; scripts/rehearse.sh builds a copy with it on.
enum Rehearsal {
    #if REHEARSAL
    static let isOn = true
    static let reducesMotion = ProcessInfo.processInfo.environment["PRUNE_STILL"] != nil

    /// Runs PRUNE_STEPS, such as "open /a/folder; idle; format webp; again; idle; compare beach.jpg; shot name".
    @MainActor static func begin() {
        guard let script = ProcessInfo.processInfo.environment["PRUNE_STEPS"] else { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            for step in script.split(separator: ";") {
                let words = step.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1).map(String.init)
                await perform(words[0], words.count > 1 ? words[1] : "")
            }
            NSApp.terminate(nil)
        }
    }

    @MainActor private static func perform(_ step: String, _ value: String) async {
        let model = AppModel.shared
        switch step {
        case "open": model.add([URL(fileURLWithPath: value)])
        case "idle":
            try? await Task.sleep(for: .seconds(0.4))
            while model.isRunning { try? await Task.sleep(for: .seconds(0.1)) }
        case "wait": try? await Task.sleep(for: .seconds(Double(value) ?? 1))
        case "format": model.settings.format = OutputFormat(rawValue: value) ?? .same
        case "quality":
            if let number = Int(value) { (model.settings.quality, model.settings.customQuality) = (.custom, number) } else { model.settings.quality = QualityMode(rawValue: value) ?? .balanced }
        case "save": model.settings.destination = Destination(rawValue: value) ?? .folder
        case "edge": (model.settings.sizing, model.settings.longestEdge) = (.longestEdge, Int(value) ?? 1000)
        case "name": model.settings.pattern = value
        case "again": model.pruneAgain()
        case "stop": model.stop()
        case "clear": model.clear()
        case "paste": model.paste()
        case "hover": model.isDropTarget = value == "on"
        case "more": model.showsInspector = value != "off"
        case "select": model.selection = model.rows.first { $0.name == value }?.id
        case "compare": model.comparing = model.rows.first { $0.name == value }?.id
        case "size":
            let n = value.split(separator: "x").compactMap { Double($0) }
            NSApp.windows.first { $0.isVisible }?.setContentSize(NSSize(width: n[0], height: n[1]))
        case "state":
            print("stale=\(model.stale.count) rows=\(model.rows.count) done=\(model.outputs.count) notice=\(model.notice ?? "-") \(model.summary)")
            fflush(stdout)
        case "shot":
            try? await Task.sleep(for: .seconds(0.5))
            guard let window = NSApp.windows.first(where: { $0.isVisible }),
                  let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution])
            else { return print("no window to capture") }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(value).png"))
        default:
            if await Stage.shared.perform(step, value) == false { print("unknown step \(step)") }
        }
    }

    /// Pointer, key badges and dragged files drawn over the window during scripted demos.
    @MainActor static var stage: some View { StageOverlay() }
    #else
    static let isOn = false
    static let reducesMotion = false
    @MainActor static func begin() {}
    @MainActor static var stage: some View { EmptyView() }
    #endif
}
