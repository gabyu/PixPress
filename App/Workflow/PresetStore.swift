import AppKit
import Foundation
import Observation
import PixWorkflow
import UniformTypeIdentifiers

/// The user's presets, saved as JSON in ~/Library/Application Support/PixPress/presets.json.
@MainActor
@Observable
final class PresetStore {
    var library: PresetLibrary { didSet { if library != oldValue { save() } } }
    var lastError: String?

    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PixPress", isDirectory: true).appendingPathComponent("presets.json")
    }

    init() {
        if let data = try? Data(contentsOf: Self.fileURL), let lib = try? PresetLibrary.decode(data) {
            library = lib
        } else {
            library = .starter  // first launch
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: Self.fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try library.encoded().write(to: Self.fileURL, options: .atomic)
        } catch {
            lastError = "Could not save presets: \(error.localizedDescription)"
        }
    }

    // MARK: Import / export (.pixpresets files hold the same JSON)


    func exportPresets(_ ids: Set<UUID>) {
        let chosen = library.presets.filter { ids.isEmpty || ids.contains($0.id) }
        guard !chosen.isEmpty else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = chosen.count == 1 ? "\(chosen[0].name).pixpresets" : "PixPress Presets.pixpresets"
        panel.allowedContentTypes = [.json]
        panel.allowsOtherFileTypes = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try PresetLibrary(presets: chosen).encoded().write(to: url, options: .atomic)
        } catch {
            lastError = "Could not export presets: \(error.localizedDescription)"
        }
    }

    @discardableResult
    func importPresets() -> [Preset] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsOtherFileTypes = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return [] }
        var added: [Preset] = []
        for url in panel.urls {
            do {
                added += library.merge(try PresetLibrary.decode(Data(contentsOf: url)))
            } catch {
                lastError = "“\(url.lastPathComponent)” is not a PixPress presets file."
            }
        }
        return added
    }
}
