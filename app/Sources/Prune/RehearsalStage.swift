#if REHEARSAL
import AppKit
import ImageIO
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

/// Extras for recording demos with scripted runs: a visible pointer that sends real clicks and
/// drags to the window, typing and shortcuts, a stack of files being dragged in, and frame capture.
/// Like the rest of Rehearsal, none of this is compiled into the real app.
@MainActor @Observable final class Stage {
    static let shared = Stage()
    var point = CGPoint(x: -60, y: -60)
    var showsPointer = false
    var pressed = false
    var ripple = 0
    var ripplePoint = CGPoint.zero
    var ghost: [NSImage] = []
    var ghostCount = 0
    var keys: String?

    // MARK: Steps

    /// Returns false when the step isn't one of these.
    func perform(_ step: String, _ value: String) async -> Bool {
        switch step {
        case "pointer":
            if value == "off" { showsPointer = false } else if let p = parsePoint(value) { point = p; showsPointer = true }
        case "move":
            let (target, seconds) = parseTarget(value)
            if let target { await glide(to: target, seconds: seconds ?? 0.7) }
        case "click":
            await click()
        case "focus":
            await focus()
        case "drag":
            let (target, seconds) = parseTarget(value)
            guard let target else { break }
            press(true)
            send(.leftMouseDown, at: point)
            await glide(to: target, seconds: seconds ?? 0.8) { self.send(.leftMouseDragged, at: $0) }
            send(.leftMouseUp, at: point)
            press(false)
        case "sweep":
            // "sweep 778,911,170 78 58 @1.2": drag the Quality slider's thumb from one value to another.
            // The first part is the thumb's x at 10 and at 100, and its y, in window points.
            let parts = value.split(separator: " ").map(String.init)
            let track = parts.first?.split(separator: ",").compactMap { Double($0) } ?? []
            guard parts.count >= 3, track.count == 3, let from = Double(parts[1]), let to = Double(parts[2]) else { break }
            let seconds = parts.count > 3 ? Double(parts[3].dropFirst()) ?? 1 : 1
            let x = { (v: Double) in track[0] + (track[1] - track[0]) * (v - 10) / 90 }
            await glide(to: CGPoint(x: x(from), y: track[2]), seconds: 0.6)
            press(true)
            let model = AppModel.shared
            await glide(to: CGPoint(x: x(to), y: track[2]), seconds: seconds) { p in
                model.settings.quality = .custom
                model.settings.customQuality = Int((10 + (p.x - track[0]) / (track[1] - track[0]) * 90).rounded())
            }
            press(false)
        case "type":
            for character in value {
                key(String(character), code: 0)
                try? await Task.sleep(for: .seconds(0.075))
            }
        case "key":
            await shortcut(value)
        case "ghost":
            if value == "off" { ghost = []; break }
            let files = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: value), includingPropertiesForKeys: nil)) ?? []
            let images = files.filter { ["jpg", "png", "heic", "webp"].contains($0.pathExtension.lowercased()) }.sorted { $0.path < $1.path }
            ghostCount = images.count
            ghost = images.prefix(3).compactMap(thumbnail)
        case "record":
            guard let window = Self.window else { break }
            Recorder.current = Recorder(folder: URL(fileURLWithPath: value), windowID: CGWindowID(window.windowNumber))
            Recorder.current?.start()
        case "cut":
            await Recorder.current?.stop()
            Recorder.current = nil
        default:
            return false
        }
        return true
    }

    // MARK: Pointer

    private func glide(to target: CGPoint, seconds: Double, along: ((CGPoint) -> Void)? = nil) async {
        let start = point, began = CACurrentMediaTime()
        if !showsPointer { showsPointer = true }
        while true {
            let t = min(1, (CACurrentMediaTime() - began) / max(seconds, 0.01))
            let eased = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
            point = CGPoint(x: start.x + (target.x - start.x) * eased, y: start.y + (target.y - start.y) * eased)
            along?(point)
            if t >= 1 { break }
            try? await Task.sleep(for: .seconds(1.0 / 60))
        }
    }

    private func press(_ down: Bool) {
        withAnimation(.easeOut(duration: 0.08)) { pressed = down }
        if down { ripplePoint = point; ripple += 1 }
    }

    /// Press and release, for buttons and rows.
    private func click() async {
        press(true)
        send(.leftMouseDown, at: point)
        try? await Task.sleep(for: .seconds(0.09))
        send(.leftMouseUp, at: point)
        press(false)
        try? await Task.sleep(for: .seconds(0.15))
    }

    /// A click for text fields, which run their own tracking loop on mouse-down and wait there
    /// for the release, so the release has to be queued before the press is sent.
    private func focus() async {
        press(true)
        try? await Task.sleep(for: .seconds(0.09))
        let now = ProcessInfo.processInfo.systemUptime
        if let up = mouseEvent(.leftMouseUp, at: point, time: now + 0.06) { NSApp.postEvent(up, atStart: false) }
        send(.leftMouseDown, at: point, time: now)
        press(false)
        try? await Task.sleep(for: .seconds(0.15))
    }

    // MARK: Events

    static var window: NSWindow? { NSApp.windows.first { $0.isVisible && $0.contentView != nil && $0.canBecomeKey } }

    private func mouseEvent(_ type: NSEvent.EventType, at p: CGPoint, time: TimeInterval) -> NSEvent? {
        guard let window = Self.window, let height = window.contentView?.bounds.height else { return nil }
        return NSEvent.mouseEvent(with: type, location: NSPoint(x: p.x, y: height - p.y), modifierFlags: [], timestamp: time,
                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
    }

    /// Hands the event straight to the view under the pointer. Going through the window instead
    /// would spend the first click on activating it whenever another app is in front.
    private func send(_ type: NSEvent.EventType, at p: CGPoint, time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let event = mouseEvent(type, at: p, time: time), let content = Self.window?.contentView,
              let view = content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow)
        else { return }
        switch type {
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        case .leftMouseUp: view.mouseUp(with: event)
        default: Self.window?.sendEvent(event)
        }
    }

    private func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = []) {
        guard let window = Self.window else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                               context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
            else { continue }
            NSApp.sendEvent(event)
        }
    }

    /// "cmd-r", "cmd-a", "escape". Command shortcuts also show a key badge for the viewer.
    private func shortcut(_ name: String) async {
        let codes: [String: (String, UInt16)] = ["a": ("a", 0), "r": ("r", 15), "o": ("o", 31), "i": ("i", 34), "escape": ("\u{1B}", 53), "return": ("\r", 36)]
        let parts = name.split(separator: "-").map(String.init)
        guard let (characters, code) = codes[parts.last ?? ""] else { return }
        var flags: NSEvent.ModifierFlags = []
        var badge = ""
        if parts.contains("opt") { flags.insert(.option); badge += "⌥" }
        if parts.contains("cmd") { flags.insert(.command); badge += "⌘" }
        if !badge.isEmpty {
            withAnimation(.easeOut(duration: 0.15)) { keys = badge + characters.uppercased() }
            try? await Task.sleep(for: .seconds(0.35))
        }
        // The demo app isn't the active app, so menu shortcuts don't reach it as key events;
        // run what the menu item runs instead.
        if name == "cmd-r" { AppModel.shared.pruneAgain() } else { key(characters, code: code, flags: flags) }
        if !badge.isEmpty {
            try? await Task.sleep(for: .seconds(0.7))
            withAnimation(.easeIn(duration: 0.25)) { keys = nil }
        }
    }

    // MARK: Targets

    /// "120,300" in window points, optionally followed by "@0.9" for how many seconds to take.
    /// (SwiftUI only builds its accessibility tree for real assistive clients, so targets can't be found by name.)
    private func parseTarget(_ value: String) -> (CGPoint?, Double?) {
        let words = value.split(separator: " ").map(String.init)
        let seconds = words.last.flatMap { $0.hasPrefix("@") ? Double($0.dropFirst()) : nil }
        guard let point = words.first.flatMap(parsePoint) else { print("expected x,y but got \"\(value)\""); return (nil, seconds) }
        return (point, seconds)
    }

    private func parsePoint(_ text: String) -> CGPoint? {
        let n = text.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        return n.count == 2 ? CGPoint(x: n[0], y: n[1]) : nil
    }

    private func thumbnail(_ url: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 240] as CFDictionary)
        else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))
    }
}

// MARK: Drawing

@MainActor struct StageOverlay: View {
    private let stage = Stage.shared

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if !stage.ghost.isEmpty {
                ghostStack.position(x: stage.point.x + 30, y: stage.point.y + 34)
            }
            Ripple().id(stage.ripple).position(stage.ripplePoint).opacity(stage.ripple == 0 ? 0 : 1)
            if stage.showsPointer {
                let cursor = NSCursor.arrow
                Image(nsImage: cursor.image)
                    .scaleEffect(stage.pressed ? 0.86 : 1, anchor: UnitPoint(x: cursor.hotSpot.x / cursor.image.size.width, y: cursor.hotSpot.y / cursor.image.size.height))
                    .position(x: stage.point.x - cursor.hotSpot.x + cursor.image.size.width / 2, y: stage.point.y - cursor.hotSpot.y + cursor.image.size.height / 2)
            }
            if let keys = stage.keys {
                Text(keys)
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 22).padding(.vertical, 12)
                    .background(.black.opacity(0.72), in: .rect(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.18)) }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var ghostStack: some View {
        ZStack(alignment: .topTrailing) {
            ForEach(Array(stage.ghost.enumerated()), id: \.offset) { i, image in
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: 84, height: 56).clipShape(.rect(cornerRadius: 6))
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.9), lineWidth: 2) }
                    .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
                    .rotationEffect(.degrees(Double(i - 1) * 7))
                    .offset(x: Double(i) * 4, y: Double(i) * -3)
            }
            Text("\(stage.ghostCount)")
                .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                .frame(minWidth: 24, minHeight: 24).background(Color(red: 0.92, green: 0.23, blue: 0.24), in: .capsule)
                .offset(x: 14, y: -14)
        }
        .opacity(0.92)
    }
}

private struct Ripple: View {
    @State private var grown = false
    var body: some View {
        Circle().stroke(Theme.leaf, lineWidth: 3)
            .frame(width: 34, height: 34)
            .scaleEffect(grown ? 1.5 : 0.4).opacity(grown ? 0 : 0.85)
            .onAppear { withAnimation(.easeOut(duration: 0.45)) { grown = true } }
    }
}

// MARK: Recording

/// Captures the window at 24 frames a second as numbered PNGs. Frame numbers follow the clock,
/// so a slow capture leaves a gap that scripts/demo.sh fills with the frame before it.
final class Recorder: @unchecked Sendable {
    nonisolated(unsafe) static var current: Recorder?
    let folder: URL
    let windowID: CGWindowID
    let fps = 24.0
    private let lock = NSLock()
    private var running = true
    private let writes = DispatchGroup()
    private let queue = DispatchQueue(label: "recorder", qos: .userInitiated, attributes: .concurrent)

    init(folder: URL, windowID: CGWindowID) {
        self.folder = folder
        self.windowID = windowID
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private var isRunning: Bool { lock.withLock { running } }

    func start() {
        Thread { [self] in
            let began = CACurrentMediaTime()
            var last = -1
            while isRunning {
                let index = Int((CACurrentMediaTime() - began) * fps)
                if index > last, let image = CGWindowListCreateImage(.null, .optionIncludingWindow, windowID, [.boundsIgnoreFraming, .bestResolution]) {
                    last = index
                    let url = folder.appendingPathComponent(String(format: "f%05d.png", index))
                    writes.enter()
                    queue.async { [writes] in
                        if let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
                            CGImageDestinationAddImage(destination, image, nil)
                            CGImageDestinationFinalize(destination)
                        }
                        writes.leave()
                    }
                }
                Thread.sleep(forTimeInterval: 0.003)
            }
        }.start()
    }

    func stop() async {
        lock.withLock { running = false }
        await withCheckedContinuation { done in writes.notify(queue: .main) { done.resume() } }
    }
}
#endif
