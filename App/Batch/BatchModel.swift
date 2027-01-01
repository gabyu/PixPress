import AppKit
import Foundation
import Observation
import PixCodecs
import PixWorkflow

struct BatchItem: Identifiable, Sendable {
    enum Status: Sendable, Equatable {
        case queued
        case running
        case done(output: URL, size: Int)
        case skipped(String)
        case failed(String)

        var isFinished: Bool {
            switch self {
            case .queued, .running: false
            default: true
            }
        }
    }

    let id = UUID()
    let url: URL
    let originalSize: Int
    var status = Status.queued
    /// The settings of its last (or coming) run; nil = there was no preset to use.
    var run: BatchRun?
    /// The file its last successful run wrote: the next run replaces it.
    var lastOutput: URL?

    var name: String { url.lastPathComponent }

    var outputSize: Int? { if case .done(_, let size) = status { size } else { nil } }
    var outputURL: URL? { if case .done(let url, _) = status { url } else { nil } }
}

/// What the Batch screen is set to do with every file.
struct BatchRun: Equatable, Sendable {
    var settings: ProcessSettings
    var presetName: String?
    var targetBytes: Int?
    var output: OutputSettings
    var replaceOriginals = false
}

extension BatchRun {
    /// The chosen preset and options; nil when there are no presets.
    @MainActor
    init?(settings: AppSettings, library: PresetLibrary) {
        guard let preset = settings.batchPreset(in: library) else { return nil }
        self.init(settings: preset.settings, presetName: preset.name,
                  targetBytes: preset.targetSizeKB.map { Int($0 * 1024) }, output: settings.batchOutput,
                  replaceOriginals: settings.batchReplacesOriginals)
    }
}

/// The batch list: files are compressed as soon as they are added, a few at a time.
@MainActor
@Observable
final class BatchModel {
    private(set) var items: [BatchItem] = []
    private var active = 0

    @ObservationIgnored var configuration: () -> BatchRun? = { nil }
    @ObservationIgnored var concurrency: () -> Int = { 2 }
    /// Untouched copies of replaced originals, so Recompress never starts from a compressed file.
    @ObservationIgnored private let originals: URL
    @ObservationIgnored private let trash: @Sendable (URL) throws -> Void

    @Sendable nonisolated static func moveToTrash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    init(originals: URL? = nil, trash: @escaping @Sendable (URL) throws -> Void = BatchModel.moveToTrash) {
        self.originals = originals
            ?? PresetStore.fileURL.deletingLastPathComponent().appendingPathComponent("Originals", isDirectory: true)
        self.trash = trash
    }

    var isRunning: Bool { active > 0 }
    var finishedCount: Int { items.filter { $0.status.isFinished }.count }
    var savedBytes: Int {
        items.reduce(0) { total, item in total + max(0, item.originalSize - (item.outputSize ?? item.originalSize)) }
    }
    /// The preset or an option changed since the files were compressed.
    var isOutdated: Bool {
        let run = configuration()
        return items.contains { $0.run != run }
    }

    // MARK: Adding

    func add(_ urls: [URL]) {
        let known = Set(items.map { $0.url.standardizedFileURL })
        var seen = known
        for url in expand(urls) where !seen.contains(url.standardizedFileURL) {
            seen.insert(url.standardizedFileURL)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            items.append(BatchItem(url: url, originalSize: size, run: configuration()))
        }
        startNext()
    }

    func showAddPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = EditorModel.readableTypes + [.folder]
        panel.allowsOtherFileTypes = true
        panel.prompt = "Add"
        if panel.runModal() == .OK { add(panel.urls) }
    }

    /// Files as-is; folders recursively, images only, hidden files skipped. In a folder, images PixPress made
    /// are left out unless there is nothing else.
    private func expand(_ urls: [URL]) -> [URL] {
        var result: [URL] = []
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                var images: [URL] = []
                let walker = FileManager.default.enumerator(
                    at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
                while let file = walker?.nextObject() as? URL {
                    if SourceImage.imageExtensions.contains(file.pathExtension.lowercased()) { images.append(file) }
                }
                let new = images.filter { !OutputMark.isSet(on: $0) }
                result += new.isEmpty ? images : new
            } else {
                result.append(url)
            }
        }
        return result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// Empties the list. Files on disk stay as they are.
    func clear() {
        guard !isRunning else { return }
        items = []
        removeLeftovers()
    }

    /// Copies of originals from a list that is gone.
    func removeLeftovers() { try? FileManager.default.removeItem(at: originals) }

    // MARK: Running

    /// Compress every file again, from its original, with the current settings.
    func recompress() {
        guard !isRunning, let run = configuration() else { return }
        for i in items.indices {
            items[i].run = run
            items[i].status = .queued
        }
        startNext()
    }

    /// Running files finish; the others are left alone.
    func stop() {
        for i in items.indices where items[i].status == .queued { items[i].status = .skipped("Stopped") }
    }

    private func startNext() {
        while active < max(1, concurrency()),
              let i = items.firstIndex(where: { $0.status == .queued && $0.run != nil }), let run = items[i].run {
            let item = items[i]
            let job = Job(id: item.id, url: item.url, index: i + 1, settings: run.settings, presetName: run.presetName,
                          targetBytes: run.targetBytes, output: run.output, replaceOriginal: run.replaceOriginals,
                          backup: originals.appendingPathComponent(item.id.uuidString), previousOutput: item.lastOutput,
                          trash: trash)
            items[i].status = .running
            active += 1
            Task {
                let status = await Task.detached { BatchModel.process(job) }.value
                self.finish(job.id, status)
            }
        }
    }

    private func finish(_ id: UUID, _ status: BatchItem.Status) {
        active -= 1
        if let i = items.firstIndex(where: { $0.id == id }) {
            items[i].status = status
            if let output = items[i].outputURL { items[i].lastOutput = output }
        }
        startNext()
    }

    struct Job: Sendable {
        let id: UUID
        let url: URL
        let index: Int
        let settings: ProcessSettings
        let presetName: String?
        let targetBytes: Int?
        let output: OutputSettings
        /// Set for watched folders, which run unattended: the file must still look like this and be complete,
        /// and only files PixPress wrote may be replaced.
        var watched: FileSignature?
        /// Move the original to the Trash once the new file is written.
        var replaceOriginal = false
        /// Where a copy of the original goes before it is trashed; when it exists, it is the input.
        var backup: URL?
        /// Written by an earlier run of the same item: this run replaces it.
        var previousOutput: URL?
        var trash: @Sendable (URL) throws -> Void = BatchModel.moveToTrash
    }

    enum JobError: LocalizedError {
        case incomplete, originalGone, animated(ImageCodec), trash(String)
        var errorDescription: String? {
            switch self {
            case .incomplete: "The file is incomplete"
            case .originalGone: "The original is no longer available; it is in the Trash"
            case .animated(let codec): "Original kept: \(codec.displayName) would lose its animation. Use GIF or WebP"
            case .trash(let why): "Original kept, it could not be moved to the Trash: \(why)"
            }
        }
    }

    /// Files that finish together must not pick the same free name.
    private nonisolated static let writing = NSLock()

    /// Load, encode and write one file. Runs off the main actor.
    nonisolated static func process(_ job: Job) -> BatchItem.Status {
        do {
            let files = FileManager.default
            // Set when an earlier run trashed the original.
            let trashed = job.backup.flatMap { files.fileExists(atPath: $0.path) ? $0 : nil }
            if trashed == nil, let previous = job.previousOutput, FileNamer.isSameFile(previous, job.url) {
                throw JobError.originalGone  // what is there now is our own output
            }
            let data = try Data(contentsOf: trashed ?? job.url)
            if let expected = job.watched,
               FileSignature(url: job.url) != expected || !FileCompleteness.isComplete(data) { throw JobError.incomplete }
            let pixels = try SourceImage.decodePixels(data, url: job.url)
            let animation = FrameReader.animation(in: data)
            // Nobody is asked here, so never trade a whole animation for one picture.
            if job.replaceOriginal, animation != nil, !job.settings.encoder.codec.supportsAnimation {
                throw JobError.animated(job.settings.encoder.codec)
            }
            let out = try Pipeline.run(pixels, animation: animation, settings: job.settings, targetBytes: job.targetBytes)
            let context = NamingContext(
                originalName: job.url.deletingPathExtension().lastPathComponent,
                originalExtension: job.url.pathExtension.lowercased(),
                codec: out.settings.encoder.codec, presetName: job.presetName,
                width: out.width, height: out.height, quality: out.settings.encoder.quality, index: job.index)
            let name = FileNamer.fileName(template: job.output.template, context: context)
            var output = job.output
            writing.lock()
            defer { writing.unlock() }
            if job.watched != nil, output.conflict == .overwrite {
                let target = FileNamer.outputFolder(for: job.url, settings: output).appendingPathComponent(name)
                if !OutputMark.isSet(on: target) { output.conflict = .uniqueName }
            }
            // Trashing the original must not cost another file as well.
            if job.replaceOriginal, output.conflict == .overwrite { output.conflict = .uniqueName }
            let previous = job.previousOutput.flatMap { OutputMark.isSet(on: $0) ? $0 : nil }
            var replaceable = previous.map { [$0] } ?? []
            if job.replaceOriginal, trashed == nil { replaceable.append(job.url) }
            let resolution = FileNamer.resolve(
                source: job.url, settings: output, fileName: name, replacingSource: job.replaceOriginal,
                fileExists: { url in
                    FileManager.default.fileExists(atPath: url.path)
                        && !replaceable.contains { FileNamer.isSameFile($0, url) }
                })
            switch resolution {
            case .skip(let url):
                return .skipped("\(url.lastPathComponent) exists")
            case .write(let url):
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try write(out.data, to: url, job: job, trashed: trashed, previous: previous)
                return .done(output: url, size: out.data.count)
            }
        } catch {
            return .failed((error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }

    /// Puts the new file in place, then settles the original: to the Trash, or back where it was when an earlier
    /// run had trashed it. Nothing is removed before the new file is safely on the disk.
    private nonisolated static func write(_ data: Data, to url: URL, job: Job, trashed: URL?, previous: URL?) throws {
        let files = FileManager.default
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".pixpress-\(UUID().uuidString)")
        defer { try? files.removeItem(at: temporary) }
        try data.write(to: temporary)

        if job.replaceOriginal, trashed == nil {
            if let backup = job.backup {
                try files.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
                try files.copyItem(at: job.url, to: backup)
            }
            do {
                try job.trash(job.url)
            } catch {
                if let backup = job.backup { try? files.removeItem(at: backup) }
                throw JobError.trash(error.localizedDescription)
            }
        }
        if let previous { try files.removeItem(at: previous) }
        if !job.replaceOriginal, let trashed, !files.fileExists(atPath: job.url.path) {
            try files.moveItem(at: trashed, to: job.url)
        }
        guard rename(temporary.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        OutputMark.set(on: url, size: data.count)
    }
}
