import PixWorkflow
import SwiftUI

/// Watch mode: the folders PixPress keeps an eye on, and what it did in them.
struct WatchView: View {
    @Bindable var watch: WatchModel
    @Bindable var store: PresetStore
    @Bindable var settings: AppSettings
    @State private var dropTargeted = false
    @State private var editingOutput: WatchFolder?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if watch.folders.isEmpty { emptyState } else { content }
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
                let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                folders.forEach(add)
                return !folders.isEmpty
            } isTargeted: { dropTargeted = $0 }

            footer
        }
        .sheet(item: $editingOutput) { folder in
            WatchOutputSheet(folder: folder, defaultOutput: settings.output) { watch.update($0) }
        }
        .alert("Watch Folders", isPresented: Binding(
            get: { watch.errorMessage != nil }, set: { if !$0 { watch.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(watch.errorMessage ?? "")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "folder.badge.gearshape")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Theme.textSecondary)
            Text("Drop a folder here to watch it")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text("New images that land in it are optimized automatically with the preset you choose.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
            Button("Add Folder…", action: choose)
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .padding(.top, 4)
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(watch.folders) { folder in
                    WatchFolderRow(folder: folder, watch: watch, store: store, defaultOutput: settings.output) {
                        editingOutput = folder
                    }
                }
                HStack {
                    Text("Activity")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    if !watch.activity.isEmpty {
                        Button("Clear", action: watch.clearActivity).buttonStyle(.borderless)
                    }
                }
                .padding(.top, 10)
                if watch.activity.isEmpty {
                    Text("Nothing yet. Images already in a folder are left alone; new ones show up here.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(watch.activity) { ActivityRow(item: $0) }
                    }
                }
            }
            .padding(16)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button { choose() } label: { Label("Add Folder…", systemImage: "plus") }
            Spacer()
            Text("Works while PixPress is open, even with its window closed.")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(Theme.panel)
    }

    private func add(_ url: URL) { watch.add(url, presetID: store.library.presets.first?.id) }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Watch"
        if panel.runModal() == .OK { panel.urls.forEach(add) }
    }
}

private struct WatchFolderRow: View {
    let folder: WatchFolder
    let watch: WatchModel
    let store: PresetStore
    let defaultOutput: OutputSettings
    let editOutput: () -> Void

    private func binding<T>(_ key: WritableKeyPath<WatchFolder, T>) -> Binding<T> {
        Binding(get: { folder[keyPath: key] }, set: { value in
            var copy = folder
            copy[keyPath: key] = value
            watch.update(copy)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(folder.enabled ? Theme.accent : Theme.textSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(folder.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text((folder.path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .truncationMode(.middle)
                }
                .lineLimit(1)
                Spacer()
                statusLabel
                Toggle("Watch this folder", isOn: binding(\.enabled))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                Menu {
                    Button("Optimize Images Already There") { watch.processExisting(folder.id) }
                        .disabled(!folder.enabled)
                    Button("Show in Finder") { NSWorkspace.shared.open(folder.url) }
                    Divider()
                    Button("Stop Watching and Remove") { watch.remove(folder.id) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            HStack(spacing: 16) {
                Picker("Preset", selection: binding(\.presetID)) {
                    if folder.presetID.flatMap({ store.library[$0] }) == nil {
                        Text("Choose a preset").tag(folder.presetID)
                    }
                    ForEach(store.library.presets) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                .frame(maxWidth: 260)
                Button(action: editOutput) {
                    Label(outputText, systemImage: "square.and.arrow.down").lineLimit(1).truncationMode(.middle)
                }
                .help("Choose where files go and how they are named")
                Toggle("Include subfolders", isOn: binding(\.includeSubfolders))
                Spacer(minLength: 0)
            }
            .font(.system(size: 12))
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
    }

    private var outputText: String {
        let output = folder.output ?? defaultOutput
        let place = switch output.destination {
        case .sameFolder: "Next to the original"
        case .subfolder: "Subfolder “\(output.subfolderName)”"
        case .customFolder: (output.customFolderPath as NSString).abbreviatingWithTildeInPath
        }
        return folder.output == nil ? "Default: \(place)" : place
    }

    @ViewBuilder private var statusLabel: some View {
        Group {
            switch watch.status(of: folder) {
            case .watching: Label("Watching", systemImage: "eye").foregroundStyle(Theme.ok)
            case .paused: Label("Paused", systemImage: "pause.circle").foregroundStyle(Theme.textSecondary)
            case .working(let count):
                HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("\(count) to go") }
            case .needsPreset:
                Label("Choose a preset", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.accent)
            case .unavailable:
                Label("Folder not available", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.fail)
            }
        }
        .font(.system(size: 11.5))
    }
}

private struct ActivityRow: View {
    let item: WatchModel.Activity

    var body: some View {
        HStack(spacing: 12) {
            Text(item.date, style: .time)
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 60, alignment: .leading)
            Text(item.url.lastPathComponent)
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(item.url.path)
            if case .done(_, let size) = item.status {
                Text("\(Format.bytes(item.originalSize)) → \(Format.bytes(size))")
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
            }
            StatusCell(status: item.status).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .truncationMode(.middle)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .contextMenu {
            if case .done(let url, _) = item.status {
                Button("Reveal Output in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            Button("Reveal Original in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        }
    }
}

/// Output rule of one watched folder: the app's default, or its own.
private struct WatchOutputSheet: View {
    @State var folder: WatchFolder
    let defaultOutput: OutputSettings
    let save: (WatchFolder) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Files from “\(folder.name)”") {
                    Toggle("Use the default output settings", isOn: Binding(
                        get: { folder.output == nil }, set: { folder.output = $0 ? nil : defaultOutput }))
                }
                if let output = Binding($folder.output) { OutputFields(output: output, isDefault: false) }
                Text("“Replace the existing file” only replaces files made by PixPress here.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save(folder); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
            }
            .padding(12)
        }
        .frame(width: 540, height: folder.output == nil ? 220 : 600)
        .preferredColorScheme(.dark)
    }
}
