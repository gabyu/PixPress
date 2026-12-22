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

    var name: String { url.lastPathComponent }

    var outputSize: Int? { if case .done(_, let size) = status { size } else { nil } }
    var outputURL: URL? { if case .done(let url, _) = status { url } else { nil } }
}

/// The batch queue: files in, optimized files out, a few at a time.
@MainActor
@Observable
final class BatchModel {
    private(set) var items: [BatchItem] = []
    private(set) var isRunning = false
    @ObservationIgnored private var runTask: Task<Void, Never>?

    var finishedCount: Int { items.filter { $0.status.isFinished }.count }
    var pendingCount: Int { items.filter { $0.status == .queued }.count }
    var savedBytes: Int {
        items.reduce(0) { total, item in total + max(0, item.originalSize - (item.outputSize ?? item.originalSize)) }
    }

    // MARK: Adding

    func add(_ urls: [URL]) {
        let known = Set(items.map { $0.url.standardizedFileURL })
        var seen = known
        for url in expand(urls) where !seen.contains(url.standardizedFileURL) {
            seen.insert(url.standardizedFileURL)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            items.append(BatchItem(url: url, originalSize: size))
        }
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

    /// Files as-is; folders recursively, images only, hidden files skipped.
    private func expand(_ urls: [URL]) -> [URL] {
        var result: [URL] = []
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let walker = FileManager.default.enumerator(
                    at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
                while let file = walker?.nextObject() as? URL {
                    if SourceImage.imageExtensions.contains(file.pathExtension.lowercased()) { result.append(file) }
                }
            } else {
                result.append(url)
            }
        }
        return result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    func remove(_ ids: Set<UUID>) {
        items.removeAll { ids.contains($0.id) && $0.status != .running }
    }

    func clearFinished() { items.removeAll { $0.status.isFinished } }

    func requeueFailed() {
        for i in items.indices {
            switch items[i].status {
            case .failed, .skipped: items[i].status = .queued
            default: break
            }
        }
    }

    // MARK: Running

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
    }

    enum WatchError: LocalizedError {
        case incomplete
        var errorDescription: String? { "The file is incomplete" }
    }

    /// Files that finish together must not pick the same free name.
    private nonisolated static let writing = NSLock()

    func start(settings: ProcessSettings, presetName: String?, targetKB: Double?, output: OutputSettings,
               concurrency: Int) {
        guard !isRunning else { return }
        let jobs = items.enumerated().compactMap { offset, item -> Job? in
            guard item.status == .queued else { return nil }
            return Job(id: item.id, url: item.url, index: offset + 1, settings: settings, presetName: presetName,
                       targetBytes: targetKB.map { Int($0 * 1024) }, output: output)
        }
        guard !jobs.isEmpty else { return }
        isRunning = true
        let limit = max(1, concurrency)
        runTask = Task { @MainActor in
            await withTaskGroup(of: (UUID, BatchItem.Status).self) { group in
                var next = 0
                while next < min(limit, jobs.count) {
                    let job = jobs[next]
                    next += 1
                    self.setStatus(job.id, .running)
                    group.addTask { (job.id, BatchModel.process(job)) }
                }
                while let (id, status) = await group.next() {
                    self.setStatus(id, status)
                    if next < jobs.count, !Task.isCancelled {
                        let job = jobs[next]
                        next += 1
                        self.setStatus(job.id, .running)
                        group.addTask { (job.id, BatchModel.process(job)) }
                    }
                }
            }
            self.isRunning = false
        }
    }

    func stop() {
        runTask?.cancel()  // running files finish; queued ones stay queued
    }

    private func setStatus(_ id: UUID, _ status: BatchItem.Status) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].status = status }
    }

    /// Load, encode and write one file. Runs off the main actor.
    nonisolated static func process(_ job: Job) -> BatchItem.Status {
        do {
            let data = try Data(contentsOf: job.url)
            if let expected = job.watched,
               FileSignature(url: job.url) != expected || !FileCompleteness.isComplete(data) { throw WatchError.incomplete }
            let pixels = try SourceImage.decodePixels(data, url: job.url)
            let out = try Pipeline.run(pixels, settings: job.settings, targetBytes: job.targetBytes)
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
            switch FileNamer.resolve(source: job.url, settings: output, fileName: name) {
            case .skip(let url):
                return .skipped("\(url.lastPathComponent) exists")
            case .write(let url):
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try out.data.write(to: url, options: .atomic)
                OutputMark.set(on: url, size: out.data.count)
                return .done(output: url, size: out.data.count)
            }
        } catch {
            return .failed((error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }
}
