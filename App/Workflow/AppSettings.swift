import Foundation
import Observation
import PixWorkflow

/// App-wide preferences, saved in UserDefaults (com.gabyu.PixPress).
@MainActor
@Observable
final class AppSettings {
    var output: OutputSettings { didSet { save(output, key: Keys.output) } }
    /// Preset the batch uses; nil or deleted = the first one.
    var batchPresetID: UUID? { didSet { UserDefaults.standard.set(batchPresetID?.uuidString, forKey: Keys.batchPreset) } }
    /// Folder for batch files, instead of the default output location; nil = no override.
    var batchFolderPath: String? { didSet { UserDefaults.standard.set(batchFolderPath, forKey: Keys.batchFolder) } }
    /// Move each original to the Trash once its compressed file is written.
    var batchReplacesOriginals: Bool {
        didSet { UserDefaults.standard.set(batchReplacesOriginals, forKey: Keys.batchReplace) }
    }
    /// Simultaneous batch jobs.
    var batchConcurrency: Int { didSet { UserDefaults.standard.set(batchConcurrency, forKey: Keys.concurrency) } }

    private enum Keys {
        static let output = "output"
        static let batchPreset = "batchPresetID"
        static let batchFolder = "batchFolderPath"
        static let batchReplace = "batchReplacesOriginals"
        static let concurrency = "batchConcurrency"
    }

    init() {
        let defaults = UserDefaults.standard
        output = Self.load(OutputSettings.self, key: Keys.output) ?? OutputSettings()
        batchPresetID = defaults.string(forKey: Keys.batchPreset).flatMap(UUID.init(uuidString:))
        batchFolderPath = defaults.string(forKey: Keys.batchFolder)
        batchReplacesOriginals = defaults.bool(forKey: Keys.batchReplace)
        let saved = defaults.integer(forKey: Keys.concurrency)
        batchConcurrency = saved > 0 ? saved : max(1, ProcessInfo.processInfo.activeProcessorCount / 2)
    }

    func batchPreset(in library: PresetLibrary) -> Preset? {
        batchPresetID.flatMap { library[$0] } ?? library.presets.first
    }

    /// The default output settings with the Batch screen's options applied. Replacing without a chosen folder
    /// means the new file takes the original's place.
    var batchOutput: OutputSettings {
        var result = output
        if let batchFolderPath {
            result.destination = .customFolder
            result.customFolderPath = batchFolderPath
        } else if batchReplacesOriginals {
            result.destination = .sameFolder
        }
        return result
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
