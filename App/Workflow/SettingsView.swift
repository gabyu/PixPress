import AppKit
import PixCodecs
import PixWorkflow
import SwiftUI

/// PixPress ▸ Settings (⌘,).
struct SettingsView: View {
    @Bindable var settings: AppSettings
    @Bindable var store: PresetStore

    var body: some View {
        TabView {
            Form { OutputFields(output: $settings.output) }
                .formStyle(.grouped)
                .tabItem { Label("Output", systemImage: "folder") }
            BatchSettingsView(settings: settings, store: store)
                .tabItem { Label("Batch", systemImage: "square.stack.3d.up") }
            UpdateSettingsView()
                .tabItem { Label("Updates", systemImage: "arrow.triangle.2.circlepath") }
        }
        .frame(width: 560, height: 600)
    }
}

/// Where files go and how they are named: used for the app's default and for each watched folder.
struct OutputFields: View {
    @Binding var output: OutputSettings
    var isDefault = true

    var body: some View {
        Group {
            Section("Save files") {
                Picker("Location", selection: $output.destination) {
                    ForEach(OutputSettings.Destination.allCases) { Text($0.label).tag($0) }
                }
                if output.destination == .subfolder {
                    TextField("Subfolder name", text: $output.subfolderName)
                }
                HStack {
                    LabeledContent(output.destination == .customFolder ? "Folder" : "Default folder") {
                        Text((output.customFolderPath as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(.secondary)
                    }
                    Button("Choose…", action: chooseFolder)
                }
                if isDefault, output.destination != .customFolder {
                    Text("The default folder is used when an image has no file of its own.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("File name") {
                TextField("Template", text: $output.template)
                    .font(.system(.body, design: .monospaced))
                TokenButtons(template: $output.template)
                LabeledContent("Example") {
                    Text(example).font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                }
                Picker("If the file exists", selection: $output.conflict) {
                    ForEach(OutputSettings.Conflict.allCases) { Text($0.label).tag($0) }
                }
                Text("PixPress never replaces the original image, whatever this is set to.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var example: String {
        let context = NamingContext(originalName: "IMG_0042", originalExtension: "heic", codec: .webp,
                                    presetName: "Web photo", width: 2048, height: 1536, quality: 75, index: 1)
        return FileNamer.fileName(template: output.template, context: context)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        output.customFolderPath = url.path
        output.destination = .customFolder
    }
}

/// Clickable tokens that append to the template.
private struct TokenButtons: View {
    @Binding var template: String

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(FileNamer.tokens) { token in
                Button(token.key) { template += token.key }
                    .font(.system(size: 11, design: .monospaced))
                    .controlSize(.small)
                    .help(token.help)
            }
        }
    }
}

private struct BatchSettingsView: View {
    @Bindable var settings: AppSettings
    @Bindable var store: PresetStore

    var body: some View {
        Form {
            Section("Batch queue") {
                Picker("Settings", selection: $settings.batchPresetID) {
                    Text("Editor's current settings").tag(UUID?.none)
                    ForEach(store.library.presets) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                Stepper("Files at once: \(settings.batchConcurrency)", value: $settings.batchConcurrency,
                        in: 1...max(1, ProcessInfo.processInfo.activeProcessorCount))
                Text("AVIF and JPEG XL already use several cores per file; 2 to 4 at once is usually fastest.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Simple wrapping row layout.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
            maxX = max(maxX, x)
        }
        return CGSize(width: min(maxX, width), height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}
