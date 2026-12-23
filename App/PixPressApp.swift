import AppKit
import SwiftUI

@main
struct PixPressApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var editor: EditorModel
    @State private var settings: AppSettings
    @State private var presets: PresetStore
    @State private var batch: BatchModel
    @State private var watch: WatchModel
    @State private var mode = AppMode.editor

    init() {
        let batch = BatchModel()
        // Wire plain objects, then hand them to State: reading a State here would make a new object each time.
        let editor = EditorModel(), settings = AppSettings(), presets = PresetStore(), watch = WatchModel()
        editor.outputSettings = { settings.output }
        watch.preset = { presets.library[$0] }
        watch.defaultOutput = { settings.output }
        watch.concurrency = { settings.batchConcurrency }
        batch.configuration = { BatchRun(settings: settings, library: presets.library) }
        batch.concurrency = { settings.batchConcurrency }
        AppDelegate.keepRunning = { watch.isActive }
        // The unit tests run inside the app: they must not touch the user's folders.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            batch.removeLeftovers()
            watch.start()
        }

        _editor = State(initialValue: editor)
        _settings = State(initialValue: settings)
        _presets = State(initialValue: presets)
        _batch = State(initialValue: batch)
        _watch = State(initialValue: watch)
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    var body: some Scene {
        // A group, used as one window: closing a sole `Window` would quit the app and stop the watched folders.
        WindowGroup("PixPress", id: "editor") {
            RootView(mode: $mode, editor: editor, settings: settings, presets: presets, batch: batch,
                     watch: watch)
                .frame(minWidth: 980, minHeight: 620)
                .preferredColorScheme(.dark)
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])  // files open in the window already there
        }
        .windowToolbarStyle(.unifiedCompact)
        .defaultSize(width: 1280, height: 820)
        .commands { AppCommands(editor: editor, batch: batch, mode: $mode) }

        Window("Presets", id: "presets") {
            PresetManagerView(store: presets, model: editor)
                .frame(minWidth: 640, minHeight: 420)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 760, height: 520)

        Window("About PixPress", id: "about") {
            AboutView()
                .frame(minWidth: 700, minHeight: 460)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 800, height: 600)

        Window("Codec Check", id: "codec-check") {
            CodecStatusView()
                .frame(minWidth: 620, minHeight: 460)
                .preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView(settings: settings)
                .preferredColorScheme(.dark)
        }
    }
}

enum AppMode: String, CaseIterable, Identifiable {
    case editor, batch, watch
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// Switches the main window between the editor, the batch queue and the watched folders.
struct RootView: View {
    @Binding var mode: AppMode
    @Bindable var editor: EditorModel
    @Bindable var settings: AppSettings
    @Bindable var presets: PresetStore
    @Bindable var batch: BatchModel
    @Bindable var watch: WatchModel

    var body: some View {
        Group {
            switch mode {
            case .editor:
                EditorView(model: editor, presets: presets)
            case .batch:
                BatchView(batch: batch, settings: settings, store: presets)
                    .navigationTitle("Batch")
            case .watch:
                WatchView(watch: watch, store: presets, settings: settings)
                    .navigationTitle("Watch Folders")
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                ModeSwitch(mode: $mode)
            }
        }
        .onOpenURL { url in
            editor.open(url)
            mode = .editor
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Watched folders keep working with the window closed; the Dock icon opens it again.
    @MainActor static var keepRunning: () -> Bool = { false }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        MainActor.assumeIsolated { !AppDelegate.keepRunning() }
    }

}

private struct AppCommands: Commands {
    let editor: EditorModel
    let batch: BatchModel
    @Binding var mode: AppMode

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            AboutButton()
            CheckForUpdatesButton()
        }
        CommandGroup(replacing: .newItem) {
            Button("Open Image…") { mode = .editor; editor.showOpenPanel() }
                .keyboardShortcut("o")
            Button("Add Files to Batch…") { mode = .batch; batch.showAddPanel() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            Button("Export") { editor.inspected.export() }
                .keyboardShortcut("s")
                .disabled(editor.inspected.result == nil || mode != .editor)
            Button("Export As…") { editor.inspected.showExportPanel() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(editor.inspected.result == nil || mode != .editor)
        }
        CommandGroup(after: .toolbar) {
            Button("Editor") { mode = .editor }.keyboardShortcut("1", modifiers: [.command, .option])
            Button("Batch") { mode = .batch }.keyboardShortcut("2", modifiers: [.command, .option])
            Button("Watch Folders") { mode = .watch }.keyboardShortcut("3", modifiers: [.command, .option])
            Divider()
            Button(editor.compare == nil ? "Compare Two Versions" : "Stop Comparing") {
                editor.setComparing(editor.compare == nil)
            }
            .keyboardShortcut("d")
            .disabled(mode != .editor)
            Divider()
            Button("Zoom In") { editor.stepZoom(1) }.keyboardShortcut("+")
            Button("Zoom Out") { editor.stepZoom(-1) }.keyboardShortcut("-")
            Button("Fit in Window") { editor.zoomToFit() }.keyboardShortcut("0")
            Button("Actual Size (1:1)") { editor.zoomToActualSize() }.keyboardShortcut("1")
            Divider()
        }
        CommandMenu("Presets") {
            ManagePresetsButton()
        }
        CommandGroup(after: .help) {
            CodecCheckButton()
        }
    }
}

private struct ManagePresetsButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Manage Presets…") { openWindow(id: "presets") }
            .keyboardShortcut("p", modifiers: [.command, .shift])
    }
}

private struct AboutButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("About PixPress") { openWindow(id: "about") }
    }
}

private struct CodecCheckButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Codec Check") { openWindow(id: "codec-check") }
    }
}
