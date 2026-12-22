import AppKit
import SwiftUI

@main
struct PixPressApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var editor = EditorModel()
    @State private var settings = AppSettings()
    @State private var presets = PresetStore()
    @State private var batch = BatchModel()
    @State private var mode = AppMode.editor

    init() {
        // Files dropped on the Dock icon or opened from Finder ("Open With").
        AppDelegate.openHandler = { [editor] url in editor.open(url) }
    }

    var body: some Scene {
        Window("PixPress", id: "editor") {
            RootView(mode: $mode, editor: editor, settings: settings, presets: presets, batch: batch)
                .frame(minWidth: 980, minHeight: 620)
                .preferredColorScheme(.dark)
                .onAppear { editor.outputSettings = { [settings] in settings.output } }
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

        Window("Codec Check", id: "codec-check") {
            CodecStatusView()
                .frame(minWidth: 620, minHeight: 460)
                .preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView(settings: settings, store: presets)
                .preferredColorScheme(.dark)
        }
    }
}

enum AppMode: String, CaseIterable, Identifiable {
    case editor, batch
    var id: String { rawValue }
    var label: String { self == .editor ? "Editor" : "Batch" }
}

/// Switches the main window between the editor and the batch queue.
struct RootView: View {
    @Binding var mode: AppMode
    @Bindable var editor: EditorModel
    @Bindable var settings: AppSettings
    @Bindable var presets: PresetStore
    @Bindable var batch: BatchModel

    var body: some View {
        Group {
            switch mode {
            case .editor:
                EditorView(model: editor, presets: presets)
            case .batch:
                BatchView(batch: batch, settings: settings, store: presets, editor: editor) { url in
                    editor.open(url)
                    mode = .editor
                }
                .navigationTitle("Batch")
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Mode", selection: $mode) {
                    ForEach(AppMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
            }
        }
        .onOpenURL { url in
            editor.open(url)
            mode = .editor
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var openHandler: ((URL) -> Void)?

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            if let url = urls.first { AppDelegate.openHandler?(url) }
        }
    }
}

private struct AppCommands: Commands {
    let editor: EditorModel
    let batch: BatchModel
    @Binding var mode: AppMode

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Image…") { mode = .editor; editor.showOpenPanel() }
                .keyboardShortcut("o")
            Button("Add Files to Batch…") { mode = .batch; batch.showAddPanel() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            Button("Export") { editor.export() }
                .keyboardShortcut("s")
                .disabled(editor.result == nil || mode != .editor)
            Button("Export As…") { editor.showExportPanel() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(editor.result == nil || mode != .editor)
        }
        CommandGroup(after: .toolbar) {
            Button("Editor") { mode = .editor }.keyboardShortcut("1", modifiers: [.command, .option])
            Button("Batch") { mode = .batch }.keyboardShortcut("2", modifiers: [.command, .option])
            Divider()
            Button("Zoom In") { editor.zoom(by: 1.25) }.keyboardShortcut("+")
            Button("Zoom Out") { editor.zoom(by: 1 / 1.25) }.keyboardShortcut("-")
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

private struct CodecCheckButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Codec Check") { openWindow(id: "codec-check") }
    }
}
