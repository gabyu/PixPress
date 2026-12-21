import Foundation
import PixCodecs

/// A saved setup: processing settings plus an optional size target.
public struct Preset: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    /// Folder-like group used to organize presets ("" = ungrouped).
    public var group: String
    public var settings: ProcessSettings
    public var targetSizeKB: Double?
    public var modified: Date

    public init(id: UUID = UUID(), name: String, group: String = "", settings: ProcessSettings,
                targetSizeKB: Double? = nil, modified: Date = Date()) {
        self.id = id
        self.name = name
        self.group = group
        self.settings = settings
        self.targetSizeKB = targetSizeKB
        self.modified = modified
    }

    public var summary: String {
        var s = settings.summary
        if let targetSizeKB { s += " · ≤ \(Int(targetSizeKB)) KB" }
        return s
    }
}

/// An ordered list of presets with the edits the presets manager needs. Value type, so the
/// app's store just persists it and the logic stays testable.
public struct PresetLibrary: Codable, Equatable, Sendable {
    public static let fileVersion = 1

    public var version = PresetLibrary.fileVersion
    public var presets: [Preset]

    public init(presets: [Preset] = []) { self.presets = presets }

    public subscript(id: UUID) -> Preset? { presets.first { $0.id == id } }

    /// Groups in first-appearance order ("" first when present).
    public var groups: [String] {
        var seen: [String] = []
        for p in presets where !seen.contains(p.group) { seen.append(p.group) }
        if let i = seen.firstIndex(of: "") { seen.remove(at: i); seen.insert("", at: 0) }
        return seen
    }

    public func presets(inGroup group: String) -> [Preset] { presets.filter { $0.group == group } }

    @discardableResult
    public mutating func add(name: String, group: String = "", settings: ProcessSettings,
                             targetSizeKB: Double? = nil) -> Preset {
        let preset = Preset(name: uniqueName(name), group: group, settings: settings, targetSizeKB: targetSizeKB)
        presets.append(preset)
        return preset
    }

    public mutating func update(_ id: UUID, settings: ProcessSettings, targetSizeKB: Double?) {
        guard let i = presets.firstIndex(where: { $0.id == id }) else { return }
        presets[i].settings = settings
        presets[i].targetSizeKB = targetSizeKB
        presets[i].modified = Date()
    }

    public mutating func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = presets.firstIndex(where: { $0.id == id }) else { return }
        presets[i].name = trimmed == presets[i].name ? trimmed : uniqueName(trimmed, excluding: id)
        presets[i].modified = Date()
    }

    public mutating func setGroup(_ id: UUID, to group: String) {
        guard let i = presets.firstIndex(where: { $0.id == id }) else { return }
        presets[i].group = group.trimmingCharacters(in: .whitespacesAndNewlines)
        presets[i].modified = Date()
    }

    @discardableResult
    public mutating func duplicate(_ id: UUID) -> Preset? {
        guard let i = presets.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = presets[i]
        copy.id = UUID()
        copy.name = uniqueName(copy.name + " copy")
        copy.modified = Date()
        presets.insert(copy, at: i + 1)
        return copy
    }

    public mutating func delete(_ ids: Set<UUID>) { presets.removeAll { ids.contains($0.id) } }

    /// Move presets within one group (offsets are positions in `presets(inGroup:)`).
    public mutating func move(inGroup group: String, fromOffsets source: IndexSet, toOffset destination: Int) {
        var members = presets(inGroup: group)
        let slots = presets.indices.filter { presets[$0].group == group }
        let moving = source.map { members[$0] }
        let remainingBefore = source.filter { $0 < destination }.count
        members.removeAll { m in moving.contains { $0.id == m.id } }
        members.insert(contentsOf: moving, at: destination - remainingBefore)
        for (slot, preset) in zip(slots, members) { presets[slot] = preset }
    }

    /// Add presets from another library (an import). Clashing ids get new ids; names stay unique.
    @discardableResult
    public mutating func merge(_ other: PresetLibrary) -> [Preset] {
        var added: [Preset] = []
        for var p in other.presets {
            if self[p.id] != nil { p.id = UUID() }
            p.name = uniqueName(p.name)
            presets.append(p)
            added.append(p)
        }
        return added
    }

    public func uniqueName(_ name: String, excluding id: UUID? = nil) -> String {
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Preset" : name
        let taken = Set(presets.filter { $0.id != id }.map(\.name))
        if !taken.contains(base) { return base }
        var n = 2
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> PresetLibrary {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(PresetLibrary.self, from: data)
    }

    /// Starter presets for a first launch.
    public static var starter: PresetLibrary {
        var lib = PresetLibrary()
        var web = ProcessSettings(encoder: .defaults(for: .mozjpeg))
        web.resize.enabled = true
        web.resize.mode = .fitWithin
        web.resize.width = 2048
        web.resize.height = 2048
        lib.add(name: "Web photo (JPEG)", group: "Web", settings: web)

        var webp = web
        webp.encoder = .defaults(for: .webp)
        lib.add(name: "Web photo (WebP)", group: "Web", settings: webp)

        var avif = web
        avif.encoder = .defaults(for: .avif)
        lib.add(name: "Smallest (AVIF)", group: "Web", settings: avif)

        var social = ProcessSettings(encoder: .defaults(for: .mozjpeg))
        social.resize.enabled = true
        social.resize.mode = .fitWithin
        social.resize.width = 1080
        social.resize.height = 1350
        lib.add(name: "Social post ≤ 500 KB", group: "Social", settings: social, targetSizeKB: 500)

        lib.add(name: "Lossless PNG", group: "Lossless", settings: ProcessSettings(encoder: .defaults(for: .oxipng)))
        return lib
    }
}
