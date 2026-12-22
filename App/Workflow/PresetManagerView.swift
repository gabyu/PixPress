import PixCodecs
import PixWorkflow
import SwiftUI

/// "Manage Presets" window: organize, rename, group, reorder, duplicate, delete, import, export.
struct PresetManagerView: View {
    @Bindable var store: PresetStore
    @Bindable var model: EditorModel
    @State private var selection = Set<UUID>()

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(store.library.groups, id: \.self) { group in
                    Section(group.isEmpty ? "Ungrouped" : group) {
                        ForEach(store.library.presets(inGroup: group)) { preset in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.name)
                                Text(preset.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .tag(preset.id)
                            .contextMenu { contextMenu(for: preset) }
                        }
                        .onMove { store.library.move(inGroup: group, fromOffsets: $0, toOffset: $1) }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 280)
            .onDeleteCommand { store.library.delete(selection); selection = [] }
            .safeAreaInset(edge: .bottom) { toolbarRow }
        } detail: {
            if selection.count == 1, let id = selection.first, let preset = store.library[id] {
                PresetDetail(store: store, model: model, preset: preset)
                    .id(id)
            } else {
                Text(selection.isEmpty ? "Select a preset" : "\(selection.count) presets selected")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .alert("Presets", isPresented: Binding(get: { store.lastError != nil },
                                               set: { if !$0 { store.lastError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(store.lastError ?? "") }
    }

    private var toolbarRow: some View {
        HStack(spacing: 4) {
            Button { duplicateSelection() } label: { Image(systemName: "plus.square.on.square") }
                .help("Duplicate").disabled(selection.count != 1)
            Button { store.library.delete(selection); selection = [] } label: { Image(systemName: "trash") }
                .help("Delete").disabled(selection.isEmpty)
            Spacer()
            Menu {
                Button("Import Presets…") {
                    let added = store.importPresets()
                    selection = Set(added.map(\.id))
                }
                Button(selection.isEmpty ? "Export All Presets…" : "Export Selected…") {
                    store.exportPresets(selection)
                }
            } label: { Image(systemName: "square.and.arrow.up.on.square") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Import or export")
        }
        .buttonStyle(.borderless)
        .padding(8)
        .background(.bar)
    }

    @ViewBuilder private func contextMenu(for preset: Preset) -> some View {
        Button("Apply in Editor") { model.inspected.apply(preset) }
        Button("Duplicate") { if let copy = store.library.duplicate(preset.id) { selection = [copy.id] } }
        Button("Export…") { store.exportPresets([preset.id]) }
        Divider()
        Button("Delete", role: .destructive) { store.library.delete([preset.id]); selection.remove(preset.id) }
    }

    private func duplicateSelection() {
        guard let id = selection.first, let copy = store.library.duplicate(id) else { return }
        selection = [copy.id]
    }
}

private struct PresetDetail: View {
    @Bindable var store: PresetStore
    @Bindable var model: EditorModel
    let preset: Preset
    @State private var name = ""
    @State private var group = ""

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                    .onSubmit { store.library.rename(preset.id, to: name) }
                HStack {
                    TextField("Group", text: $group, prompt: Text("None"))
                        .onSubmit { store.library.setGroup(preset.id, to: group) }
                    Menu {
                        Button("None") { group = ""; store.library.setGroup(preset.id, to: "") }
                        ForEach(store.library.groups.filter { !$0.isEmpty }, id: \.self) { g in
                            Button(g) { group = g; store.library.setGroup(preset.id, to: g) }
                        }
                    } label: { Image(systemName: "folder") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
            }
            Section("Settings") {
                LabeledContent("Format", value: preset.settings.encoder.codec.displayName)
                LabeledContent("Quality", value: preset.settings.encoder.quality.map(String.init) ?? "Lossless")
                LabeledContent("Resize", value: resizeText)
                LabeledContent("Reduce palette",
                               value: paletteText)
                LabeledContent("Target size", value: preset.targetSizeKB.map { "≤ \(Int($0)) KB" } ?? "None")
                LabeledContent("Modified", value: preset.modified.formatted(date: .abbreviated, time: .shortened))
            }
            Section {
                HStack {
                    Button("Apply in Editor") { model.inspected.apply(preset) }
                    Button("Replace with Editor Settings") {
                        store.library.update(preset.id, settings: model.inspected.settings,
                                             targetSizeKB: model.inspected.activeTargetSizeKB)
                        if let saved = store.library[preset.id] { model.inspected.markSaved(as: saved) }
                    }
                    .help("Overwrite this preset with what the editor currently uses")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { name = preset.name; group = preset.group }
        .onDisappear {
            if name != preset.name { store.library.rename(preset.id, to: name) }
            if group != preset.group { store.library.setGroup(preset.id, to: group) }
        }
    }

    private var paletteText: String {
        let p = preset.settings.palette
        guard p.enabled else { return "Off" }
        return "\(p.options.colors) colors, \(p.options.mode.displayName)"
    }

    private var resizeText: String {
        let r = preset.settings.resize
        guard r.enabled else { return "Off" }
        switch r.mode {
        case .exact: return "\(r.width) × \(r.height) (\(r.method.displayName))"
        case .percent: return "\(Int(r.percent))% (\(r.method.displayName))"
        case .fitWithin: return "Fit within \(r.width) × \(r.height) (\(r.method.displayName))"
        }
    }
}
