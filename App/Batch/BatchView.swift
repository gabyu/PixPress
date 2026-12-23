import AppKit
import PixWorkflow
import SwiftUI

/// Batch mode: drop files, they are compressed right away with the preset and options in the bar below.
struct BatchView: View {
    @Bindable var batch: BatchModel
    @Bindable var settings: AppSettings
    @Bindable var store: PresetStore

    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if batch.items.isEmpty { emptyState } else { list }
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

    private var preset: Preset? { settings.batchPreset(in: store.library) }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Theme.textSecondary)
            Text("Drop images or folders here")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text(preset.map { "They are compressed right away with “\($0.name)”." }
                 ?? "Save a preset in the editor first: Batch uses it to compress your files.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
            Button("Add Files…", action: batch.showAddPanel)
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .padding(.top, 4)
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(batch.items) { BatchRow(item: $0) }
            }
            .padding(.vertical, 6)
        }
    }

    // MARK: Bar

    private var controls: some View {
        HStack(spacing: 16) {
            Picker("Preset", selection: Binding(get: { preset?.id }, set: { settings.batchPresetID = $0 })) {
                if preset == nil { Text("No presets").tag(UUID?.none) }
                ForEach(store.library.presets) { Text($0.name).tag(UUID?.some($0.id)) }
            }
            .frame(width: 230)
            .disabled(preset == nil)

            HStack(spacing: 4) {
                Button(action: chooseFolder) {
                    Label(folderText, systemImage: "folder").lineLimit(1).truncationMode(.middle)
                }
                .help(settings.batchFolderPath ?? "Choose a folder to use instead of the default output location")
                if settings.batchFolderPath != nil {
                    Button { settings.batchFolderPath = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.textSecondary)
                        .help("Back to the default output location")
                        .accessibilityLabel("Remove output folder")
                }
            }
            .frame(maxWidth: 220, alignment: .leading)

            Toggle("Replace originals", isOn: $settings.batchReplacesOriginals)
                .toggleStyle(.checkbox)
                .tint(Theme.accent)
                .fixedSize()
                .help("Each original goes to the Trash once its compressed file is saved")

            Spacer(minLength: 0)

            if !batch.items.isEmpty {
                Text(progressText)
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(Theme.textSecondary)
            }
            Button("Clear", action: batch.clear)
                .disabled(batch.items.isEmpty || batch.isRunning)
                .help("Empty the list; files on disk are not touched")
            mainButton
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Color.black.opacity(0.6)).frame(height: 1) }
    }

    /// Stands out when the files on disk no longer match the chosen settings.
    @ViewBuilder private var mainButton: some View {
        if batch.isRunning {
            Button("Stop", action: batch.stop)
        } else if batch.isOutdated, preset != nil {
            Button("Recompress", action: batch.recompress)
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .keyboardShortcut(.return, modifiers: .command)
        } else {
            Button("Recompress", action: batch.recompress)
                .disabled(batch.items.isEmpty || preset == nil)
                .keyboardShortcut(.return, modifiers: .command)
        }
    }

    private var folderText: String {
        let output = settings.batchOutput
        switch output.destination {
        case .sameFolder: return "Same folder"
        case .subfolder: return "“\(output.subfolderName)” subfolder"
        case .customFolder: return (output.customFolderPath as NSString).lastPathComponent
        }
    }

    private var progressText: String {
        if batch.isRunning { return "\(batch.finishedCount) of \(batch.items.count)" }
        return batch.savedBytes > 0 ? "Saved \(Format.bytes(batch.savedBytes))" : ""
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { settings.batchFolderPath = url.path }
    }
}

/// One file: name, sizes, saving, state. Double-click shows the result in Finder.
private struct BatchRow: View {
    let item: BatchItem

    var body: some View {
        HStack(spacing: 12) {
            Text(item.name)
                .foregroundStyle(Theme.textPrimary)
                .help(item.url.path)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(item.outputSize.map { "\(Format.bytes(item.originalSize)) → \(Format.bytes($0))" }
                 ?? Format.bytes(item.originalSize))
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 150, alignment: .trailing)
            Text(change.map { $0 <= 0 ? "−\(-$0)%" : "+\($0)%" } ?? "")
                .monospacedDigit()
                .foregroundStyle((change ?? 0) <= 0 ? Theme.ok : Theme.fail)
                .frame(width: 50, alignment: .trailing)
            StatusCell(status: item.status)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .truncationMode(.middle)
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: reveal)
        .contextMenu { Button("Show in Finder", action: reveal) }
    }

    private var change: Int? {
        guard let out = item.outputSize, item.originalSize > 0 else { return nil }
        return Int((Double(out - item.originalSize) / Double(item.originalSize) * 100).rounded())
    }

    private func reveal() { NSWorkspace.shared.activateFileViewerSelecting([item.outputURL ?? item.url]) }
}

struct StatusCell: View {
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
