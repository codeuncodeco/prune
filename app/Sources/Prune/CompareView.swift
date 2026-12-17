import PruneKit
import SwiftUI

/// Before on the left, after on the right, and a handle to wipe between them.
@MainActor
struct CompareView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var displayScale
    let row: Row

    @State private var before: CGImage?
    @State private var after: CGImage?
    @State private var loading = true
    @State private var split = 0.5
    @State private var zoom = 1.0 // 1 fits the window
    @State private var pinch = 1.0
    @State private var pan = CGSize.zero
    @State private var dragStart: CGSize?

    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { space in
                ZStack {
                    if let after {
                        stage(in: space.size, before: before, after: after)
                    } else if !loading {
                        Text("This image isn't there any more.").foregroundStyle(Theme.quiet)
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .clipped()
            .background(Color(hex: 0x1B0D15))
        }
        .background(Theme.ground)
        .task(id: row.output) { await load() }
        .onChange(of: row.id) { (zoom, pan, split) = (1, .zero, 0.5) }
        .onExitCommand(perform: close)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Comparing \(row.name)")
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                if let output = row.output {
                    Text("\(output.originalBytes.asFileSize) → \(output.bytes.asFileSize)  \(output.change)")
                        .font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.leaf)
                }
            }
            Spacer()
            Button("Fit") { withAnimation(.snappy) { (zoom, pan) = (1, .zero) } }.disabled(zoom == 1)
            Button("Zoom in") { withAnimation(.snappy) { zoom = min(zoom * 2, 16) } }.keyboardShortcut("+")
            Button("Done", action: close).keyboardShortcut(.cancelAction)
        }
        .buttonStyle(SoftButtonStyle(height: 30))
        .padding(.leading, 84).padding(.trailing, 12) // clear of the window buttons
        .frame(height: 52)
    }

    private func stage(in space: CGSize, before: CGImage?, after: CGImage) -> some View {
        let picture = CGSize(width: after.width, height: after.height)
        // Never blow small images up past their real pixels when fitting.
        let fit = min(space.width / picture.width, space.height / picture.height, 1 / displayScale * 2)
        let scale = fit * zoom * pinch
        let size = CGSize(width: picture.width * scale, height: picture.height * scale)
        let left = (space.width - size.width) / 2 + pan.width
        let line = min(max(space.width * split, 0), space.width)

        func layer(_ image: CGImage) -> some View {
            Image(decorative: image, scale: 1).resizable()
                .interpolation(scale * displayScale > 2 ? .none : .high)
                .frame(width: size.width, height: size.height)
                .position(x: left + size.width / 2, y: space.height / 2 + pan.height)
        }

        return ZStack(alignment: .topLeading) {
            layer(after)
            if let before {
                layer(before).mask(alignment: .leading) { Rectangle().frame(width: line) }
                Theme.leaf.frame(width: 2).position(x: line, y: space.height / 2).allowsHitTesting(false)
                tag("Before").position(x: 46, y: space.height - 26)
                handle.position(x: line, y: space.height / 2)
                    .gesture(DragGesture(coordinateSpace: .named("stage")).onChanged { split = min(max($0.location.x / space.width, 0), 1) })
                    .accessibilityElement().accessibilityLabel("Before and after divider").accessibilityValue("\(Int(split * 100))%")
                    .accessibilityAdjustableAction { split = min(max(split + ($0 == .increment ? 0.1 : -0.1), 0), 1) }
            } else {
                Text("The original is in the Trash, so only the result is shown.")
                    .font(.system(size: 12)).padding(8).background(Theme.ground.opacity(0.85), in: .capsule).position(x: space.width / 2, y: 26)
            }
            tag("After").position(x: space.width - 42, y: space.height - 26)
        }
        .coordinateSpace(.named("stage"))
        .contentShape(.rect)
        .gesture(
            // Zoomed in, dragging moves the picture. Fitted, it moves the divider.
            DragGesture(minimumDistance: 0, coordinateSpace: .named("stage")).onChanged { drag in
                if zoom > 1 {
                    let start = dragStart ?? pan
                    dragStart = start
                    pan = CGSize(width: start.width + drag.translation.width, height: start.height + drag.translation.height)
                } else {
                    split = min(max(drag.location.x / space.width, 0), 1)
                }
            }
            .onEnded { _ in dragStart = nil })
        .simultaneousGesture(
            MagnifyGesture().onChanged { pinch = $0.magnification }.onEnded { _ in
                zoom = min(max(zoom * pinch, 1), 16)
                pinch = 1
                if zoom == 1 { pan = .zero }
            })
        .onTapGesture(count: 2) { withAnimation(.snappy) { (zoom, pan) = zoom > 1 ? (1, .zero) : (max(2, Double(1 / (fit * displayScale))), .zero) } }
    }

    private var handle: some View {
        Circle().fill(Theme.leaf).frame(width: 32, height: 32)
            .overlay { Image(systemName: "arrow.left.and.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.leafInk) }
            .padding(8).contentShape(.circle)
            .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 10).padding(.vertical, 5)
            .background(Theme.ground.opacity(0.85), in: .capsule).allowsHitTesting(false)
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.15)) { model.comparing = nil }
    }

    private func load() async {
        guard let output = row.output else { return }
        loading = true
        (before, after) = (nil, nil)
        let original = row.originalIsGone ? nil : row.item.url
        // Enough to judge real pixels without holding a 100-megapixel bitmap twice.
        async let a = Task.detached(priority: .userInitiated) { original.flatMap { loadImage($0, longestEdge: max(output.width, output.height, 64)) } }.value
        async let b = Task.detached(priority: .userInitiated) { loadImage(output.url, longestEdge: 12_000) }.value
        let images = await (a, b)
        guard !Task.isCancelled else { return }
        (before, after, loading) = (images.0, images.1, false)
    }
}
