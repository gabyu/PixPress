import PixCodecs
import PixWorkflow
import SwiftUI

/// Batch mode: a queue of files processed with a preset into the output folder.
struct BatchView: View {
    @Bindable var batch: BatchModel
    @Bindable var settings: AppSettings
    @Bindable var store: PresetStore
    @Bindable var editor: EditorModel
    var openInEditor: (URL) -> Void

    @State private var selection = Set<UUID>()
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if batch.items.isEmpty {
                    emptyState
                } else {
                    table
                }
                if dropTargeted {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                        .padding(10)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvas)
            .dropDestination(for: URL.self) { urls, _ in
                batch.add(urls)
                return true
            } isTargeted: { dropTargeted = $0 }

            controls
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Theme.textSecondary)
            Text("Drop images or folders here")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text("Every file is processed with the settings below and saved to your output folder.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
            Button("Add Files…", action: batch.showAddPanel)
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .padding(.top, 4)
        }
    }

    private var table: some View {
        Table(batch.items, selection: $selection) {
            TableColumn("File") { item in
                Text(item.name).lineLimit(1).truncationMode(.middle).help(item.url.path)
            }
            .width(min: 180, ideal: 280)
            TableColumn("Original") { item in
                Text(Format.bytes(item.originalSize)).monospacedDigit().foregroundStyle(.secondary)
            }
            .width(80)
            TableColumn("Result") { item in
                Text(item.outputSize.map(Format.bytes) ?? "—").monospacedDigit()
            }
            .width(80)
            TableColumn("Saved") { item in
                if let out = item.outputSize, item.originalSize > 0 {
                    let change = Double(out - item.originalSize) / Double(item.originalSize)
                    Text(change < 0 ? "−\(Int((-change * 100).rounded()))%" : "+\(Int((change * 100).rounded()))%")
                        .monospacedDigit()
                        .foregroundStyle(change < 0 ? Theme.ok : Theme.fail)
                } else {
                    Text("")
                }
            }
            .width(60)
            TableColumn("Status") { item in StatusCell(status: item.status) }
                .width(min: 120, ideal: 200)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            let chosen = batch.items.filter { ids.contains($0.id) }
            Button("Reveal Output in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(chosen.compactMap(\.outputURL))
            }
            .disabled(chosen.allSatisfy { $0.outputURL == nil })
            Button("Reveal Original in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(chosen.map(\.url))
            }
            if chosen.count == 1, let item = chosen.first {
                Button("Open in Editor") { openInEditor(item.url) }
            }
            Divider()
            Button("Remove from Queue") { batch.remove(ids) }
        } primaryAction: { ids in
            if let id = ids.first, let item = batch.items.first(where: { $0.id == id }) { openInEditor(item.url) }
        }
        .onDeleteCommand { batch.remove(selection); selection = [] }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Picker("Settings", selection: $settings.batchPresetID) {
                Text("Editor: \(editor.inspected.settings.summary)").tag(UUID?.none)
                Divider()
                ForEach(store.library.presets) { Text($0.name).tag(UUID?.some($0.id)) }
            }
            .frame(maxWidth: 320)

            SettingsLink {
                Label(destinationText, systemImage: "folder")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .buttonStyle(.borderless)
            .help("Change the output folder and file names")
            .frame(maxWidth: 260, alignment: .leading)

            Spacer()

            if !batch.items.isEmpty {
                Text(progressText)
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
            }
            Menu {
                Button("Add Files…", action: batch.showAddPanel)
                Button("Retry Failed and Skipped", action: batch.requeueFailed)
                Divider()
                Button("Clear Finished", action: batch.clearFinished)
                Button("Remove All") { batch.remove(Set(batch.items.map(\.id))) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            if batch.isRunning {
                Button("Stop", action: batch.stop)
            } else {
                Button("Start") { start() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .disabled(batch.pendingCount == 0)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .controlSize(.regular)
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Color.black.opacity(0.6)).frame(height: 1) }
    }

    private var destinationText: String {
        let o = settings.output
        switch o.destination {
        case .sameFolder: return "Next to originals · \(o.template)"
        case .subfolder: return "“\(o.subfolderName)” subfolder · \(o.template)"
        case .customFolder: return "\((o.customFolderPath as NSString).abbreviatingWithTildeInPath) · \(o.template)"
        }
    }

    private var progressText: String {
        var text = "\(batch.finishedCount) of \(batch.items.count) done"
        if batch.savedBytes > 0 { text += " · saved \(Format.bytes(batch.savedBytes))" }
        return text
    }

    private func start() {
        if let id = settings.batchPresetID, let preset = store.library[id] {
            batch.start(settings: preset.settings, presetName: preset.name, targetKB: preset.targetSizeKB,
                        output: settings.output, concurrency: settings.batchConcurrency)
        } else {
            let editor = editor.inspected  // the side being edited when two versions are compared
            var s = editor.settings
            // Exact sizes come from the editor's image; for other images keep proportions instead.
            if s.resize.enabled, s.resize.mode == .exact {
                s.resize.mode = .fitWithin
            }
            batch.start(settings: s, presetName: editor.isModified ? nil : editor.activePreset?.name,
                        targetKB: nil, output: settings.output, concurrency: settings.batchConcurrency)
        }
    }
}

private struct StatusCell: View {
    let status: BatchItem.Status

    var body: some View {
        switch status {
        case .queued:
            Label("Queued", systemImage: "clock").foregroundStyle(.secondary)
        case .running:
            HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Working…") }
        case .done(let url, _):
            Label(url.lastPathComponent, systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.ok)
                .help(url.path)
        case .skipped(let why):
            Label(why, systemImage: "arrow.uturn.right.circle").foregroundStyle(.secondary)
        case .failed(let why):
            Label(why, systemImage: "xmark.octagon.fill").foregroundStyle(Theme.fail).help(why)
        }
    }
}
