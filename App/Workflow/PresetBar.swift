import PixWorkflow
import SwiftUI

/// Inspector header: pick a preset, save the current setup, update or manage presets.
struct PresetBar: View {
    @Bindable var model: EditorModel
    @Bindable var store: PresetStore
    @Environment(\.openWindow) private var openWindow
    @State private var showingSave = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PRESET")
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.7)
                .foregroundStyle(Theme.textSecondary)
            HStack(spacing: 6) {
                Menu {
                    Button("No preset") { model.clearActivePreset() }
                    ForEach(store.library.groups, id: \.self) { group in
                        Section(group.isEmpty ? "Presets" : group) {
                            ForEach(store.library.presets(inGroup: group)) { preset in
                                Button(preset.name) { model.apply(preset) }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(model.activePreset?.name ?? "Custom settings")
                            .lineLimit(1)
                        if model.isModified {
                            Circle().fill(Theme.accent).frame(width: 6, height: 6)
                                .help("Changed since the preset was applied")
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 5))

                Menu {
                    Button("Save as New Preset…") { showingSave = true }
                    if let active = model.activePreset {
                        Button("Update “\(active.name)”") { update(active) }
                            .disabled(!model.isModified)
                        Button("Revert to “\(active.name)”") { revert(active) }
                            .disabled(!model.isModified)
                    }
                    Divider()
                    Button("Manage Presets…") { openWindow(id: "presets") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Save, update or manage presets")
            }
        }
        .sheet(isPresented: $showingSave) {
            SavePresetSheet(model: model, store: store)
        }
    }

    private func update(_ preset: Preset) {
        let target = preset.targetSizeKB == nil ? nil : model.targetSizeKB
        store.library.update(preset.id, settings: model.settings, targetSizeKB: target)
        if let saved = store.library[preset.id] { model.markSaved(as: saved) }
    }

    private func revert(_ preset: Preset) {
        if let current = store.library[preset.id] { model.apply(current) }
    }
}

struct SavePresetSheet: View {
    @Bindable var model: EditorModel
    @Bindable var store: PresetStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var group = ""
    @State private var includeTarget = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save Preset").font(.headline)
            Text(model.settings.summary)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Form {
                TextField("Name", text: $name)
                HStack {
                    TextField("Group", text: $group, prompt: Text("None"))
                    Menu {
                        ForEach(store.library.groups.filter { !$0.isEmpty }, id: \.self) { g in
                            Button(g) { group = g }
                        }
                    } label: { Image(systemName: "chevron.down") }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .disabled(store.library.groups.filter { !$0.isEmpty }.isEmpty)
                }
                if model.settings.encoder.supportsTargetSize {
                    Toggle("Fit each image to \(Int(model.targetSizeKB)) KB", isOn: $includeTarget)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { name = model.activePreset.map { "\($0.name) copy" } ?? model.codec.displayName }
    }

    private func save() {
        let preset = store.library.add(name: name, group: group, settings: model.settings,
                                       targetSizeKB: includeTarget ? model.targetSizeKB : nil)
        model.markSaved(as: preset)
        dismiss()
    }
}
