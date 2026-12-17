import PruneKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if model.rows.isEmpty {
                    Welcome().transition(.opacity)
                } else {
                    Summary()
                    FileList().transition(.opacity)
                }
                if let notice = model.notice { NoticeBar(text: notice) { model.notice = nil } }
                ControlBar()
            }
            .frame(minWidth: 720)
            .overlay {
                if let row = model.row(model.comparing) { CompareView(row: row).transition(.opacity) }
            }
            if model.showsInspector {
                Inspector().transition(.move(edge: .trailing))
            }
        }
        .frame(minHeight: 480)
        .background(Theme.ground)
        .foregroundStyle(Theme.text)
        .ignoresSafeArea()
        .overlay {
            if model.isDropTarget, !model.rows.isEmpty { DropVeil() }
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $model.isDropTarget.animation(.easeOut(duration: 0.15))) { model.drop($0) }
    }
}

/// The empty state: a meadow and an invitation.
@MainActor
private struct Welcome: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack(alignment: .bottom) {
            MeadowView(growth: 0.45, bloom: model.isDropTarget ? 9 : 5, hover: model.isDropTarget)
            VStack(spacing: 6) {
                Text(model.isDropTarget ? "Let go" : "Drop images here")
                    .font(.system(size: 24, weight: .bold))
                HStack(spacing: 4) {
                    Text("Folders too. Or")
                    Button("choose some") { model.choose() }
                        .buttonStyle(.plain).foregroundStyle(Theme.leaf).underline()
                        .pointerOnHover()
                }
                .font(.system(size: 13)).foregroundStyle(Theme.quiet)
                .opacity(model.isDropTarget ? 0 : 1)
            }
            .padding(.bottom, 44)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Drop images here to make them smaller")
    }
}

/// The strip of meadow above the list, with the score.
@MainActor
private struct Summary: View {
    @Environment(AppModel.self) private var model

    private var progress: Double { model.runTotal == 0 ? 1 : Double(model.runFinished) / Double(model.runTotal) }

    var body: some View {
        MeadowView(growth: model.isRunning ? progress : 1, bloom: Double(min(model.outputs.count, 60)), hover: model.isDropTarget)
            .frame(height: 141) // 47 meadow pixels
            .overlay(alignment: .leading) {
                VStack(alignment: .leading, spacing: 2) {
                    if model.isRunning {
                        Text("Pruning \(min(model.runFinished + 1, model.runTotal)) of \(model.runTotal)")
                            .font(.system(size: 24, weight: .bold)).monospacedDigit()
                        ProgressBar(value: progress)
                    } else if model.outputs.isEmpty {
                        Text(model.troubled > 0 ? "Nothing pruned" : "\(model.rows.count) \(model.rows.count == 1 ? "image" : "images") ready")
                            .font(.system(size: 24, weight: .bold)).monospacedDigit()
                    } else {
                        Text(model.saving < 0.005 && model.saving >= 0 ? "Already lean" : "\(wholePercent(model.saving))% \(model.saving >= 0 ? "smaller" : "bigger")")
                            .font(.system(size: 32, weight: .bold)).monospacedDigit().contentTransition(.numericText())
                        Text("\(model.bytesBefore.asFileSize) → \(model.bytesAfter.asFileSize)")
                            .font(.system(size: 14, weight: .medium)).monospacedDigit()
                    }
                    if !model.isRunning { whereabouts.font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle) }
                    HStack(spacing: 10) {
                        if let detail { Text(detail).foregroundStyle(Theme.quiet) }
                        if !model.isRunning { link("Clear list") { model.clear() }.help("Empties this list. Your files stay where they are.") }
                    }
                    .font(.system(size: 12))
                }
                .frame(maxWidth: 320, alignment: .leading)
                .padding(.leading, 24).padding(.top, 22)
                .accessibilityElement(children: .contain)
            }
    }

    /// Before: where files will go. After: where they went, one click away.
    @ViewBuilder private var whereabouts: some View {
        if model.outputs.isEmpty {
            Text(model.settings.destinationSentence).foregroundStyle(model.settings.destination == .replace ? Theme.pollen : Theme.quiet)
        } else if let folder = model.savedFolder {
            HStack(spacing: 4) {
                Text("Saved to").foregroundStyle(Theme.quiet).fixedSize()
                link((folder.path as NSString).abbreviatingWithTildeInPath) { model.reveal(model.outputs.map(\.url)) }.help("Show in Finder")
            }
        } else {
            link("Replaced the originals") { model.reveal(model.outputs.map(\.url)) }.help("The old versions are in the Trash. Click to show the new ones in Finder.")
        }
    }

    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.plain).foregroundStyle(Theme.leaf).underline().pointerOnHover()
    }

    private var detail: String? {
        let done = model.outputs.count
        var parts: [String] = []
        if done > 0 { parts.append("\(done) \(done == 1 ? "image" : "images")") }
        if model.troubled > 0 { parts.append("\(model.troubled) couldn't be read") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

@MainActor
private struct ProgressBar: View {
    let value: Double

    var body: some View {
        Capsule().fill(Theme.raised).frame(width: 200, height: 6)
            .overlay(alignment: .leading) { Capsule().fill(Theme.leaf).frame(width: max(6, 200 * value)) }
            .animation(.easeOut(duration: 0.25), value: value)
            .padding(.vertical, 5)
            .accessibilityElement().accessibilityLabel("Progress").accessibilityValue("\(Int(value * 100))%")
    }
}

@MainActor
private struct NoticeBar: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack {
            Text(text).font(.system(size: 12, weight: .medium))
            Spacer()
            Button(action: dismiss) { Image(systemName: "xmark").frame(width: 24, height: 24).contentShape(.rect) }
                .buttonStyle(.plain).accessibilityLabel("Dismiss")
        }
        .foregroundStyle(Theme.pollen)
        .padding(.leading, 20).padding(.trailing, 12).frame(height: 34)
        .background(Theme.surface)
        .task(id: text) {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { dismiss() }
        }
    }
}

@MainActor
private struct DropVeil: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(Theme.leaf, style: StrokeStyle(lineWidth: 3, dash: [9, 6]))
            .background(Theme.ground.opacity(0.75), in: .rect(cornerRadius: 12))
            .overlay { Text("Drop to add more").font(.system(size: 22, weight: .bold)) }
            .padding(8)
            .allowsHitTesting(false)
    }
}

/// The three choices most people ever need.
@MainActor
struct ControlBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            formatMenu
            qualityMenu
            destinationMenu
            Spacer(minLength: 4)
            if model.isRunning {
                Button("Stop") { model.stop() }.buttonStyle(SoftButtonStyle(height: 44))
            } else if !model.stale.isEmpty {
                Button(model.actionLabel) { model.pruneAgain() }
                    .buttonStyle(LeafButtonStyle()).help("\(model.settings.destinationSentence) (⌘R)")
            }
            Button { withAnimation(.snappy) { model.showsInspector.toggle() } } label: {
                Label("More", systemImage: "slider.horizontal.3").foregroundStyle(model.showsInspector ? Theme.leaf : Theme.text)
            }
            .buttonStyle(SoftButtonStyle(height: 44)).help("Size, names, recipes and more (⌥⌘I)")
        }
        .padding(12)
        .background(Theme.ground)
        .overlay(alignment: .top) { if !model.rows.isEmpty { Theme.line.opacity(0.5).frame(height: 1) } }
    }

    private var formatMenu: some View {
        @Bindable var model = model
        return Pill(title: "Format", value: model.settings.format == .same ? "Original" : model.settings.format.label) {
            Picker("Format", selection: $model.settings.format) {
                Text("Same as original").tag(OutputFormat.same)
                Divider()
                Text("JPEG: photos, works everywhere").tag(OutputFormat.jpeg)
                Text("PNG: screenshots and transparency").tag(OutputFormat.png)
                Text("WebP: small, for websites").tag(OutputFormat.webp)
                Text("AVIF: smallest, slower to make").tag(OutputFormat.avif)
                Text("HEIC: small, for Apple devices").tag(OutputFormat.heic)
            }
            .pickerStyle(.inline).labelsHidden()
        }
    }

    private var qualityMenu: some View {
        @Bindable var model = model
        return Pill(title: "Quality", value: model.settings.quality.label(custom: model.settings.customQuality)) {
            Picker("Quality", selection: $model.settings.quality) {
                Text("Lossless: not a pixel changed").tag(QualityMode.lossless)
                Text("Balanced: looks the same, much smaller").tag(QualityMode.balanced)
                Text("Small: fine for sharing").tag(QualityMode.small)
                if model.settings.quality == .custom { Text("Custom: \(model.settings.customQuality)").tag(QualityMode.custom) }
            }
            .pickerStyle(.inline).labelsHidden()
            Divider()
            Button("Fine-tune…") {
                model.settings.customQuality = model.settings.isLossless ? 95 : model.settings.qualityValue
                model.settings.quality = .custom
                withAnimation(.snappy) { model.showsInspector = true }
            }
        }
    }

    private var destinationMenu: some View {
        @Bindable var model = model
        return Pill(title: "Save to", value: model.settings.destinationLabel) {
            Picker("Save to", selection: $model.settings.destination) {
                Text(model.settings.folderLabel).tag(Destination.folder)
                Text("Next to the original").tag(Destination.beside)
                Text("Replace the original (moves it to the Trash, except RAW)").tag(Destination.replace)
            }
            .pickerStyle(.inline).labelsHidden()
            Divider()
            Button("Choose Folder…") { model.chooseFolder() }
        }
    }
}

extension QualityMode {
    func label(custom: Int) -> String {
        switch self {
        case .lossless: "Lossless"
        case .balanced: "Balanced"
        case .small: "Small"
        case .custom: "Custom \(custom)"
        }
    }
}

extension Options {
    /// "~/Pictures/Prune", or the last two folders of somewhere deeper.
    var folderLabel: String {
        let path = (folderURL.path as NSString).abbreviatingWithTildeInPath
        return path.count <= 24 ? path : "…/" + folderURL.pathComponents.suffix(2).joined(separator: "/")
    }

    var destinationSentence: String {
        switch destination {
        case .folder: "Will save to \((folderURL.path as NSString).abbreviatingWithTildeInPath)"
        case .beside: "Will save next to the originals"
        case .replace: "Will replace the originals"
        }
    }

    var destinationLabel: String {
        switch destination {
        case .folder: folderLabel
        case .beside: "Next to original"
        case .replace: "Replace original"
        }
    }
}

/// A menu that shows its current answer.
@MainActor
private struct Pill<Content: View>: View {
    let title: String
    let value: String
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        Menu { content } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.quiet)
                HStack(spacing: 5) {
                    Text(value).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.leaf)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(hovering ? Theme.raised : Theme.surface, in: .rect(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line.opacity(0.7)) }
            .contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .onHover { hovering = $0 }
        .accessibilityLabel(title).accessibilityValue(value)
    }
}

extension View {
    func pointerOnHover() -> some View {
        onHover { $0 ? NSCursor.pointingHand.push() : NSCursor.pop() }
    }
}
