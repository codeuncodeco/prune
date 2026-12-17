import PruneKit
import SwiftUI

@main
struct PruneApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private let model = AppModel.shared

    var body: some Scene {
        Window("Prune", id: "main") {
            MainView()
                .overlay { Rehearsal.stage }
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Theme.leaf)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 780, height: 600)
        .commands { commands }
    }

    @CommandsBuilder private var commands: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open…") { model.choose() }.keyboardShortcut("o")
        }
        CommandGroup(after: .newItem) {
            Divider()
            Button("Show Results in Finder") { model.reveal(model.outputs.map(\.url)) }
                .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(model.outputs.isEmpty)
            Button("Clear List") { model.clear() }
                .keyboardShortcut(.delete).disabled(model.rows.isEmpty || model.isRunning)
        }
        CommandGroup(after: .sidebar) {
            Button(model.showsInspector ? "Hide More Options" : "Show More Options") { withAnimation(.snappy) { model.showsInspector.toggle() } }
                .keyboardShortcut("i", modifiers: [.command, .option])
        }
        CommandMenu("Prune") {
            Button(model.stale.isEmpty ? "Prune" : model.actionLabel) { model.pruneAgain() }.keyboardShortcut("r").disabled(model.stale.isEmpty)
            Button("Stop") { model.stop() }.keyboardShortcut(".").disabled(!model.isRunning)
        }
        CommandMenu("Recipes") {
            ForEach(Array(model.recipes.prefix(9).enumerated()), id: \.element.id) { i, recipe in
                Button(recipe.name) { model.settings = recipe.settings }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
            Divider()
            Button("Reset to Defaults") { model.settings = Options() }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.activate()
        // ⌘V anywhere except in a text field, which keeps its own paste.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let isPaste = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command && event.charactersIgnoringModifiers == "v"
            guard isPaste, !(NSApp.keyWindow?.firstResponder is NSText) else { return event }
            AppModel.shared.paste()
            return nil
        }
        Rehearsal.begin()
    }

    /// Dock icon drops, "Open With" and double-clicks all arrive here.
    func application(_ application: NSApplication, open urls: [URL]) {
        AppModel.shared.add(urls.filter(\.isFileURL))
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppModel.shared.windDown { sender.reply(toApplicationShouldTerminate: true) } ? .terminateLater : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("Prune", isDirectory: true))
    }
}
