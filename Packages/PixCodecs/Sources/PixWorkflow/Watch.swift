import Foundation

/// A folder PixPress keeps an eye on: new images in it are optimized with a preset.
public struct WatchFolder: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var path: String
    public var enabled: Bool
    public var includeSubfolders: Bool
    public var presetID: UUID?
    /// nil = the app's default output settings.
    public var output: OutputSettings?

    public init(id: UUID = UUID(), path: String, enabled: Bool = true, includeSubfolders: Bool = false,
                presetID: UUID? = nil, output: OutputSettings? = nil) {
        self.id = id
        self.path = path
        self.enabled = enabled
        self.includeSubfolders = includeSubfolders
        self.presetID = presetID
        self.output = output
    }

    public var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    public var name: String { url.lastPathComponent }
}

/// Size and date: a file whose signature changed has new content.
public struct FileSignature: Codable, Equatable, Sendable {
    public var size: Int
    public var modified: TimeInterval

    public init(size: Int, modified: TimeInterval) {
        self.size = size
        self.modified = modified
    }

    public init?(url: URL) {
        guard let info = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = info[.size] as? Int, let date = info[.modificationDate] as? Date else { return nil }
        self.init(size: size, modified: date.timeIntervalSinceReferenceDate)
    }
}

/// Remembers which files of one watched folder are dealt with, and holds back files still being written.
public struct WatchLedger: Codable, Equatable, Sendable {
    /// What was being watched when `seen` was filled. A different scope makes other files visible: those are
    /// existing files, not new ones, so they are taken as seen.
    private var scope: String?
    private var seen: [String: FileSignature] = [:]
    /// The part of `seen` that was there before watching began and was never processed.
    private var existing: Set<String> = []
    /// Unseen files and since when they have looked the same.
    private var waiting: [String: Waiting] = [:]

    private struct Waiting: Equatable, Sendable {
        var signature: FileSignature
        var since: Date
    }

    private enum CodingKeys: String, CodingKey { case scope, seen, existing }

    public init() {}

    /// Some files are not ready yet: look again soon.
    public var isWaiting: Bool { !waiting.isEmpty }

    /// Files to process now: new or changed, and unchanged for `settle` seconds. Keys are relative paths.
    public mutating func ready(in files: [String: FileSignature], scope newScope: String, now: Date = Date(),
                               settle: TimeInterval) -> [String] {
        if scope != newScope {
            for (path, signature) in files where seen[path] == nil && waiting[path] == nil {
                seen[path] = signature
                existing.insert(path)
            }
            scope = newScope
        }
        seen = seen.filter { files[$0.key] != nil }
        existing = existing.filter { files[$0] != nil }
        waiting = waiting.filter { files[$0.key] != nil }
        var result: [String] = []
        for (path, signature) in files {
            if seen[path] == signature {
                waiting[path] = nil
            } else if let known = waiting[path], known.signature == signature {
                if now.timeIntervalSince(known.since) >= settle { result.append(path) }
            } else {
                waiting[path] = Waiting(signature: signature, since: now)
            }
        }
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// `path` was handled (well or badly) as it was at `signature`.
    public mutating func markSeen(_ path: String, _ signature: FileSignature) {
        seen[path] = signature
        existing.remove(path)
        waiting[path] = nil
    }

    /// Treat the files that were left alone at the start as new.
    public mutating func releaseExisting() {
        for path in existing { seen[path] = nil }
        existing = []
    }
}

/// Marks files PixPress wrote (an extended attribute holding their size), so that watched folders never
/// take them as input. An output edited later has another size and counts as a new file.
public enum OutputMark {
    static let attribute = "com.gabyu.PixPress.output"

    public static func set(on url: URL, size: Int) {
        let value = Array(String(size).utf8)
        _ = setxattr(url.path, attribute, value, value.count, 0, 0)  // best effort: some disks have no attributes
    }

    public static func isSet(on url: URL) -> Bool {
        var buffer = [UInt8](repeating: 0, count: 32)
        let length = getxattr(url.path, attribute, &buffer, buffer.count, 0, 0)
        guard length > 0, let size = Int(String(decoding: buffer.prefix(length), as: UTF8.self)) else { return false }
        return FileSignature(url: url)?.size == size
    }
}

public enum WatchScanner {
    /// Images in the folder that could be input, by path relative to it. nil = the folder can't be read
    /// (missing, disk not connected, no permission).
    public static func scan(_ folder: WatchFolder, output: OutputSettings,
                            extensions: Set<String>) -> [String: FileSignature]? {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .creationDateKey]
        let root = folder.url.resolvingSymlinksInPath()
        guard (try? FileManager.default.contentsOfDirectory(atPath: root.path)) != nil,
              let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return nil }
        let skipped = skippedFolders(output)
        var files: [String: FileSignature] = [:]
        while let url = walker.nextObject() as? URL {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isDirectory == true {
                if !folder.includeSubfolders || skipped.name == url.lastPathComponent
                    || skipped.path == url.resolvingSymlinksInPath().path { walker.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true, extensions.contains(url.pathExtension.lowercased()),
                  // Finder dates a file 24 January 1984 until its copy is complete.
                  abs((values.creationDate?.timeIntervalSince1970 ?? 0) - 443_779_200) > 2 * 86_400,
                  let signature = FileSignature(url: url), signature.size > 0, !OutputMark.isSet(on: url)
            else { continue }
            files[url.pathComponents.suffix(walker.level).joined(separator: "/")] = signature
        }
        return files
    }

    /// Identifies what `scan` looks at, for `WatchLedger.ready`.
    public static func scope(_ folder: WatchFolder, output: OutputSettings) -> String {
        guard folder.includeSubfolders else { return folder.path }
        let skipped = skippedFolders(output)
        return "\(folder.path)/**, not \(skipped.name ?? skipped.path ?? "")"
    }

    private static func skippedFolders(_ output: OutputSettings) -> (name: String?, path: String?) {
        switch output.destination {
        case .sameFolder: (nil, nil)
        case .subfolder: (FileNamer.sanitize(output.subfolderName), nil)
        case .customFolder: (nil, FileNamer.outputFolder(for: nil, settings: output).resolvingSymlinksInPath().path)
        }
    }
}
