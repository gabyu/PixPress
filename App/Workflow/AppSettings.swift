import Foundation
import Observation
import PixWorkflow

/// App-wide preferences, saved in UserDefaults (com.gabyu.PixPress).
@MainActor
@Observable
final class AppSettings {
    var output: OutputSettings { didSet { save(output, key: Keys.output) } }
    /// Preset the batch queue uses; nil = the editor's current settings.
    var batchPresetID: UUID? { didSet { UserDefaults.standard.set(batchPresetID?.uuidString, forKey: Keys.batchPreset) } }
    /// Simultaneous batch jobs.
    var batchConcurrency: Int { didSet { UserDefaults.standard.set(batchConcurrency, forKey: Keys.concurrency) } }

    private enum Keys {
        static let output = "output"
        static let batchPreset = "batchPresetID"
        static let concurrency = "batchConcurrency"
    }

    init() {
        let defaults = UserDefaults.standard
        output = Self.load(OutputSettings.self, key: Keys.output) ?? OutputSettings()
        batchPresetID = defaults.string(forKey: Keys.batchPreset).flatMap(UUID.init(uuidString:))
        let saved = defaults.integer(forKey: Keys.concurrency)
        batchConcurrency = saved > 0 ? saved : max(1, ProcessInfo.processInfo.activeProcessorCount / 2)
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
