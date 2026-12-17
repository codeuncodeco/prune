import PruneKit
import SwiftUI

/// Everything else. Closed until you ask for it.
@MainActor
struct Inspector: View {
    @Environment(AppModel.self) private var model
    @State private var isNamingRecipe = false
    @State private var recipeName = ""

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                recipes
                quality
                Section("Size") {
                    Picker("Size", selection: $model.settings.sizing) {
                        Text("Original").tag(Sizing.original)
                        Text("Longest edge").tag(Sizing.longestEdge)
                        Text("Percent").tag(Sizing.percent)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    switch model.settings.sizing {
                    case .original: EmptyView()
                    case .longestEdge: NumberField(value: $model.settings.longestEdge, range: 16...30_000, unit: "pixels", label: "Longest edge")
                    case .percent: NumberField(value: $model.settings.percent, range: 1...100, unit: "percent", label: "Percent")
                    }
                    if model.settings.sizing != .original { Hint("Images already smaller than this stay as they are.") }
                }
                if model.settings.destination != .replace { name }
                Section("Private info") {
                    Toggle("Remove location and camera details", isOn: Binding { !model.settings.keepsInfo } set: { model.settings.keepsInfo = !$0 })
                        .toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
                    Hint("Colour profiles and rotation are always kept.")
                }
                Section("When I add images") {
                    Toggle("Start pruning right away", isOn: $model.startsOnDrop).toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
                }
                Button("Reset to defaults") { model.settings = Options() }
                    .buttonStyle(SoftButtonStyle(height: 30)).disabled(model.settings == Options())
            }
            .padding(18).padding(.top, 14)
        }
        .frame(width: 290)
        .background(Theme.surface)
        .overlay(alignment: .leading) { Theme.line.opacity(0.6).frame(width: 1) }
    }

    private var recipes: some View {
        Section("Recipes") {
            Flow(spacing: 6) {
                ForEach(model.recipes) { recipe in
                    let active = model.isActive(recipe)
                    Button(recipe.name) { model.settings = recipe.settings }
                        .buttonStyle(ChipStyle(active: active))
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .contextMenu {
                            Button("Update to Current Settings") { model.saveRecipe(named: recipe.name) }
                            Button("Delete", role: .destructive) { model.recipes.removeAll { $0.id == recipe.id } }
                        }
                }
                Button("Save current…") { isNamingRecipe = true }
                    .buttonStyle(ChipStyle(active: false, dashed: true))
                    .popover(isPresented: $isNamingRecipe, arrowEdge: .bottom) {
                        HStack {
                            TextField("Recipe name", text: $recipeName).frame(width: 160).onSubmit(saveRecipe)
                            Button("Save", action: saveRecipe).disabled(recipeName.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        .padding(12)
                    }
            }
        }
    }

    private func saveRecipe() {
        model.saveRecipe(named: recipeName)
        (recipeName, isNamingRecipe) = ("", false)
    }

    private var quality: some View {
        Section("Quality") {
            HStack {
                Slider(value: Binding { Double(model.settings.qualityValue) } set: {
                    model.settings.customQuality = Int($0)
                    model.settings.quality = .custom
                }, in: 10...100) { Text("Quality") } minimumValueLabel: { Text("Small") } maximumValueLabel: { Text("Sharp") }
                    .labelsHidden().controlSize(.small)
                Text(model.settings.isLossless ? "Max" : "\(model.settings.qualityValue)").font(.system(size: 13, weight: .semibold)).monospacedDigit().frame(width: 32, alignment: .trailing)
            }
            if model.settings.isLossless, ![.same, .png, .webp].contains(model.settings.format) {
                Hint("\(model.settings.format.label) always loses a little when converting. Prune uses its best quality.")
            } else if model.settings.isLossless {
                Hint("Lossless: not a pixel changes, but files stay larger.")
            }
        }
    }

    private var name: some View {
        @Bindable var model = model
        let pattern = NamePattern(model.settings.pattern)
        return Section("File name") {
            TextField("Name", text: $model.settings.pattern, prompt: Text("{name}"))
                .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
            Flow(spacing: 5) {
                ForEach(NamePattern.tokens, id: \.self) { token in
                    Button(Self.tokenNames[token] ?? token) { model.settings.pattern += "{\(token)}" }
                        .buttonStyle(ChipStyle(active: false, small: true)).help("Adds {\(token)}")
                }
            }
            Hint("Example: \(example(pattern))")
            if let unknown = pattern.unknownTokens.first {
                Text("{\(unknown)} isn't something Prune can fill in.").font(.system(size: 11)).foregroundStyle(Theme.pollen)
            }
            Picker("If the name is taken", selection: $model.settings.conflict) {
                Text("Keep both").tag(ConflictRule.keepBoth)
                Text("Replace").tag(ConflictRule.replace)
                Text("Skip").tag(ConflictRule.skip)
            }
            .font(.system(size: 12)).padding(.top, 4)
        }
    }

    private static let tokenNames = [
        "name": "Name", "n": "1, 2, 3", "n:03": "001, 002", "date": "Date", "w": "Width", "h": "Height", "format": "Format", "folder": "Folder",
    ]

    /// Uses a real image from the list when there is one.
    private func example(_ pattern: NamePattern) -> String {
        let row = model.row(model.selection) ?? model.rows.first
        let url = row?.item.url ?? URL(fileURLWithPath: "/Holiday/beach.jpg")
        let size = model.settings.targetSize(width: 4032, height: 3024)
        let ext = model.settings.format == .same ? url.pathExtension : model.settings.format.fileExtension
        let stem = pattern.stem(.init(
            name: url.deletingPathExtension().lastPathComponent, number: row?.number ?? 1, date: .now, width: row?.output?.width ?? size.width,
            height: row?.output?.height ?? size.height, format: ext, folder: url.deletingLastPathComponent().lastPathComponent))
        return "\(stem).\(ext)"
    }
}

@MainActor
private struct Section<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor
private struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11)).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
    }
}

@MainActor
private struct NumberField: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let unit: String
    let label: String

    var body: some View {
        HStack {
            TextField(label, value: Binding { value } set: { value = min(max($0, range.lowerBound), range.upperBound) }, format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder).frame(width: 80).labelsHidden().accessibilityLabel(label)
            Text(unit).font(.system(size: 12)).foregroundStyle(Theme.quiet)
        }
    }
}

private struct ChipStyle: ButtonStyle {
    var active: Bool
    var dashed = false
    var small = false
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: small ? 11 : 12, weight: .medium))
            .foregroundStyle(active ? Theme.leafInk : Theme.text)
            .padding(.horizontal, small ? 8 : 11).frame(height: small ? 24 : 28)
            .background(active ? Theme.leaf : (hovering || configuration.isPressed ? Theme.line : Theme.raised).opacity(dashed ? 0.4 : 1), in: .capsule)
            .overlay { if dashed { Capsule().strokeBorder(Theme.quiet.opacity(0.6), style: StrokeStyle(dash: [4, 3])) } }
            .contentShape(.capsule)
            .onHover { hovering = $0 }
    }
}

/// Left-to-right layout that wraps.
private struct Flow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, origin) in zip(subviews, arrange(subviews, width: bounds.width).origins) {
            view.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (origins: [CGPoint], size: CGSize) {
        var (x, y, line, widest) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        let origins = subviews.map { view -> CGPoint in
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { (x, y, line) = (0, y + line + spacing, 0) }
            defer { (x, line, widest) = (x + size.width + spacing, max(line, size.height), max(widest, x + size.width)) }
            return CGPoint(x: x, y: y)
        }
        return (origins, CGSize(width: widest, height: y + line))
    }
}
