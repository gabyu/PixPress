import Foundation
import PixCodecs

/// Where and under what name output files are written.
public struct OutputSettings: Codable, Equatable, Sendable {
    public enum Destination: String, CaseIterable, Codable, Sendable, Identifiable {
        case sameFolder, subfolder, customFolder
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .sameFolder: "Next to the original"
            case .subfolder: "In a subfolder next to the original"
            case .customFolder: "In a chosen folder"
            }
        }
    }

    public enum Conflict: String, CaseIterable, Codable, Sendable, Identifiable {
        case uniqueName, overwrite, skip
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .uniqueName: "Keep both (add a number)"
            case .overwrite: "Replace the existing file"
            case .skip: "Skip the file"
            }
        }
    }

    public var destination = Destination.subfolder
    public var subfolderName = "Optimized"
    public var customFolderPath = (NSHomeDirectory() as NSString).appendingPathComponent("Pictures/PixPress")
    public var template = "{name}"
    public var conflict = Conflict.uniqueName

    public init() {}
}

/// Values a filename template can use.
public struct NamingContext: Sendable {
    public var originalName: String      // without extension
    public var originalExtension: String
    public var codec: ImageCodec
    public var presetName: String?
    public var width: Int
    public var height: Int
    public var quality: Int?
    public var index: Int                // 1-based position in a batch
    public var date: Date

    public init(originalName: String, originalExtension: String, codec: ImageCodec, presetName: String?,
                width: Int, height: Int, quality: Int?, index: Int = 1, date: Date = Date()) {
        self.originalName = originalName
        self.originalExtension = originalExtension
        self.codec = codec
        self.presetName = presetName
        self.width = width
        self.height = height
        self.quality = quality
        self.index = index
        self.date = date
    }
}

/// Renders filename templates such as "{name}-{width}w" and resolves the output path.
public enum FileNamer {
    public struct Token: Sendable, Identifiable {
        public let key: String
        public let help: String
        public var id: String { key }
    }

    public static let tokens: [Token] = [
        Token(key: "{name}", help: "Original file name"),
        Token(key: "{ext}", help: "Original extension"),
        Token(key: "{codec}", help: "Output format, e.g. webp"),
        Token(key: "{preset}", help: "Preset name"),
        Token(key: "{width}", help: "Output width"),
        Token(key: "{height}", help: "Output height"),
        Token(key: "{quality}", help: "Quality setting"),
        Token(key: "{date}", help: "Date, 2026-12-21"),
        Token(key: "{time}", help: "Time, 153012"),
        Token(key: "{n}", help: "Number in the batch, 001"),
    ]

    /// File name without directory, extension included.
    public static func fileName(template: String, context c: NamingContext) -> String {
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd"
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "HHmmss"

        let values: [String: String] = [
            "{name}": c.originalName,
            "{ext}": c.originalExtension,
            "{codec}": c.codec.fileExtension,
            "{preset}": c.presetName ?? "custom",
            "{width}": String(c.width),
            "{height}": String(c.height),
            "{quality}": c.quality.map(String.init) ?? (c.codec == .gif ? "palette" : "lossless"),
            "{date}": date.string(from: c.date),
            "{time}": time.string(from: c.date),
            "{n}": String(format: "%03d", c.index),
        ]
        var base = template
        for (key, value) in values { base = base.replacingOccurrences(of: key, with: value) }
        base = sanitize(base)
        if base.isEmpty { base = sanitize(c.originalName).isEmpty ? "image" : sanitize(c.originalName) }
        return base + "." + c.codec.fileExtension
    }

    /// Remove characters macOS or other systems refuse in file names.
    public static func sanitize(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\\0").union(.controlCharacters)
        let cleaned = name.unicodeScalars.map { bad.contains($0) ? "-" : String($0) }.joined()
        var trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix(".") { trimmed.removeFirst() }  // no hidden files
        return String(trimmed.prefix(240))
    }

    public enum Resolution: Equatable, Sendable {
        case write(URL)
        case skip(URL)
    }

    /// Final URL for an output file, applying the destination and conflict rules.
    /// Never returns the source file itself (that always gets a numbered name), unless `replacingSource`: then
    /// the source gets no special treatment, and `fileExists` says which files may be replaced.
    public static func resolve(source: URL?, settings: OutputSettings, fileName: String, replacingSource: Bool = false,
                               fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) })
        -> Resolution
    {
        let folder = outputFolder(for: source, settings: settings)
        let url = folder.appendingPathComponent(fileName)
        let isSource = !replacingSource && (source.map { isSameFile($0, url) } ?? false)
        guard fileExists(url) || isSource else { return .write(url) }
        switch settings.conflict {
        case .overwrite where !isSource: return .write(url)
        case .skip where !isSource: return .skip(url)
        default:
            let stem = (fileName as NSString).deletingPathExtension
            let ext = (fileName as NSString).pathExtension
            var n = 2
            while true {
                let candidate = folder.appendingPathComponent("\(stem) \(n).\(ext)")
                if !fileExists(candidate) && candidate.standardizedFileURL != source?.standardizedFileURL {
                    return .write(candidate)
                }
                n += 1
            }
        }
    }

    /// Also true for "a.JPG" and "a.jpg" on a disk that ignores case, where they are one file.
    public static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        if a.standardizedFileURL == b.standardizedFileURL { return true }
        var x = stat(), y = stat()
        return stat(a.path, &x) == 0 && stat(b.path, &y) == 0 && x.st_dev == y.st_dev && x.st_ino == y.st_ino
    }

    public static func outputFolder(for source: URL?, settings: OutputSettings) -> URL {
        let custom = URL(fileURLWithPath: (settings.customFolderPath as NSString).expandingTildeInPath, isDirectory: true)
        guard let parent = source?.deletingLastPathComponent() else { return custom }
        switch settings.destination {
        case .sameFolder: return parent
        case .subfolder:
            let name = sanitize(settings.subfolderName)
            return name.isEmpty ? parent : parent.appendingPathComponent(name, isDirectory: true)
        case .customFolder: return custom
        }
    }
}
