import AppKit
import SwiftUI

@main
struct PixPressApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var model = EditorModel()

    init() {
        // Files dropped on the Dock icon or opened from Finder ("Open With").
        AppDelegate.openHandler = { [model] url in model.open(url) }
    }

    var body: some Scene {
        Window("PixPress", id: "editor") {
            EditorView(model: model)
                .frame(minWidth: 960, minHeight: 600)
                .preferredColorScheme(.dark)
        }
        .windowToolbarStyle(.unifiedCompact)
        .defaultSize(width: 1280, height: 820)
        .commands { EditorCommands(model: model) }

        Window("Codec Check", id: "codec-check") {
            CodecStatusView()
                .frame(minWidth: 620, minHeight: 460)
                .preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)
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

private struct EditorCommands: Commands {
    let model: EditorModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Image…") { model.showOpenPanel() }
                .keyboardShortcut("o")
        }
        CommandGroup(replacing: .saveItem) {
            Button("Export…") { model.showExportPanel() }
                .keyboardShortcut("s")
                .disabled(model.result == nil)
        }
        CommandGroup(after: .toolbar) {
            Button("Zoom In") { model.zoom(by: 1.25) }.keyboardShortcut("+")
            Button("Zoom Out") { model.zoom(by: 1 / 1.25) }.keyboardShortcut("-")
            Button("Fit in Window") { model.zoomToFit() }.keyboardShortcut("0")
            Button("Actual Size") { model.zoomToActualSize() }.keyboardShortcut("1")
            Divider()
        }
        CommandGroup(after: .help) {
            CodecCheckButton()
        }
    }
}

private struct CodecCheckButton: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Codec Check") { openWindow(id: "codec-check") }
    }
}
