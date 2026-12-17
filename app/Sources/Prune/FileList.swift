import ImageIO
import PruneKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct FileList: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.rows) { RowView(row: $0).id($0.id) }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
            .onChange(of: model.selection) { _, id in if let id { scroll.scrollTo(id) } }
        }
        .focusable().focusEffectDisabled().focused($focused)
        .onAppear { focused = true }
        .onMoveCommand { direction in
            if direction == .up { model.moveSelection(-1) } else if direction == .down { model.moveSelection(1) }
        }
        .onKeyPress(keys: [.space, .return]) { _ in
            guard model.row(model.selection)?.output != nil else { return .ignored }
            withAnimation(.easeOut(duration: 0.15)) { model.comparing = model.comparing == nil ? model.selection : nil }
            return .handled
        }
        .onKeyPress(.delete) {
            guard let row = model.row(model.selection) else { return .ignored }
            model.remove(row)
            return .handled
        }
        .accessibilityLabel("Images")
    }
}

@MainActor
private struct RowView: View {
    @Environment(AppModel.self) private var model
    let row: Row
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            Thumbnail(url: row.item.url)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 6) {
                    subtitle.font(.system(size: 11)).foregroundStyle(Theme.quiet).lineLimit(1)
                    ForEach(row.output?.notes ?? [], id: \.self) { note in
                        Text(note.label)
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(note == .hdrFlattened || note == .infoKept ? Theme.pollen : Theme.leaf)
                            .padding(.horizontal, 6).padding(.vertical, 1.5)
                            .background(Theme.raised, in: .capsule).fixedSize()
                            .help(note.explanation)
                    }
                }
            }
            Spacer(minLength: 8)
            status
        }
        .padding(.horizontal, 10).frame(height: 52)
        .background(model.selection == row.id ? Theme.raised : (hovering ? Theme.surface : .clear), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .onTapGesture {
            model.selection = row.id
            if row.output != nil { withAnimation(.easeOut(duration: 0.15)) { model.comparing = row.id } }
        }
        .onDrag { NSItemProvider(contentsOf: row.output?.url ?? row.item.url) ?? NSItemProvider() }
        .contextMenu { menu }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(row.output != nil ? .isButton : [])
        .accessibilityHint(row.output != nil ? "Compares before and after" : "")
    }

    private var subtitle: Text {
        switch row.state {
        case .waiting: Text(row.isQueued || model.isRunning ? "Waiting" : "Ready")
        case .working: Text("Pruning…")
        case .failed(let why), .skipped(let why): Text(why).foregroundStyle(Theme.petal)
        case .done(let output):
            Text("\(kind(output)) · \(output.width) × \(output.height)")
        }
    }

    /// "JPEG", or "TIFF → JPEG" when it changed.
    private func kind(_ output: Output) -> String {
        let names = ["jpg": "JPEG", "jpeg": "JPEG", "jpe": "JPEG", "tif": "TIFF", "heif": "HEIC", "webp": "WebP"]
        func name(_ url: URL) -> String { names[url.pathExtension.lowercased()] ?? url.pathExtension.uppercased() }
        let (from, to) = (name(row.item.url), name(output.url))
        return from == to ? to : "\(from) → \(to)"
    }

    @ViewBuilder private var status: some View {
        switch row.state {
        case .waiting: Image(systemName: "circle.dotted").foregroundStyle(Theme.line)
        case .working: ProgressView().controlSize(.small)
        case .failed, .skipped: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.petal)
        case .done(let output):
            Text("\(output.originalBytes.asFileSize) → \(output.bytes.asFileSize)")
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.quiet).fixedSize()
            Text(output.change)
                .font(.system(size: 14, weight: .bold)).monospacedDigit()
                .foregroundStyle(output.saving > 0.005 ? Theme.leaf : (output.saving < -0.005 ? Theme.pollen : Theme.quiet))
                .frame(width: 52, alignment: .trailing)
        }
    }

    @ViewBuilder private var menu: some View {
        @Bindable var row = row
        if let output = row.output {
            Button("Compare Before and After") { (model.selection, model.comparing) = (row.id, row.id) }
            Button("Show in Finder") { model.reveal([output.url]) }
            Button("Copy Image File") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([output.url as NSURL])
            }
        }
        if output(isBesideItself: row) { Button("Show Original in Finder") { model.reveal([row.item.url]) } }
        Divider()
        Picker("Format for This Image", selection: $row.format) {
            Text("Use Shared Setting").tag(OutputFormat?.none)
            Divider()
            ForEach(OutputFormat.allCases, id: \.self) { Text($0 == .same ? "Same as Original" : $0.label).tag(Optional($0)) }
        }
        .disabled(row.originalIsGone)
        Picker("Quality for This Image", selection: $row.quality) {
            Text("Use Shared Setting").tag(QualityMode?.none)
            Divider()
            ForEach([QualityMode.lossless, .balanced, .small], id: \.self) { Text($0.label(custom: 0)).tag(Optional($0)) }
        }
        .disabled(row.originalIsGone)
        Divider()
        Button("Remove from List") { model.remove(row) }.disabled(model.isRunning)
    }

    private func output(isBesideItself row: Row) -> Bool { !row.originalIsGone && !row.isTemporary }
}

@MainActor
private struct Thumbnail: View {
    let url: URL
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Theme.surface
            if let image { Image(decorative: image, scale: 2).resizable().scaledToFill() }
        }
        .frame(width: 38, height: 38)
        .clipShape(.rect(cornerRadius: 6))
        .task(id: url) {
            let url = url
            image = await Task.detached(priority: .utility) { loadImage(url, longestEdge: 114, quickly: true) }.value
        }
        .accessibilityHidden(true)
    }
}

/// Upright image, no bigger than asked. `quickly` accepts a camera's embedded preview,
/// because developing a RAW photo takes seconds.
func loadImage(_ url: URL, longestEdge: Int, quickly: Bool = false) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
    let isRaw = UTType(filenameExtension: url.pathExtension)?.conforms(to: .rawImage) == true
    let method = quickly && isRaw ? kCGImageSourceCreateThumbnailFromImageIfAbsent : kCGImageSourceCreateThumbnailFromImageAlways
    return CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), [
        method: true, kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: longestEdge,
    ] as CFDictionary)
}
