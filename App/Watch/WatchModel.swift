import AppKit
import Foundation
import Observation
import PixWorkflow

/// Watched folders: finds new images in them and optimizes each with its folder's preset.
///
/// One loop scans every enabled folder, processes what is ready, then sleeps until a file event, a short
/// delay when a file is still being written, or a slow poll (network disks send no events).
@MainActor
@Observable
final class WatchModel {
    enum FolderStatus: Equatable {
        case watching, paused, working(Int), needsPreset, unavailable
    }

    struct Activity: Identifiable {
        let id = UUID()
        let url: URL
        let folderID: UUID
        let date = Date()
        let originalSize: Int
        let status: BatchItem.Status
    }

    private(set) var folders: [WatchFolder]
    /// Latest first.
    private(set) var activity: [Activity] = []
    var errorMessage: String?
    private var progress: [UUID: Int] = [:]
    private var unavailable: Set<UUID> = []

    @ObservationIgnored var preset: (UUID) -> Preset? = { _ in nil }
    @ObservationIgnored var defaultOutput: () -> OutputSettings = { OutputSettings() }
    @ObservationIgnored var concurrency: () -> Int = { 2 }

    @ObservationIgnored private var ledgers: [UUID: WatchLedger]
    @ObservationIgnored private var savedLedgers: [UUID: WatchLedger]
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let settle: TimeInterval
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var sleeper: Task<Void, Never>?
    @ObservationIgnored private var events: FolderEvents?
    @ObservationIgnored private var eventPaths: [String] = []
    @ObservationIgnored private var awake: NSObjectProtocol?
    @ObservationIgnored private var dirty = false

    private var foldersURL: URL { directory.appendingPathComponent("watch-folders.json") }
    private var ledgersURL: URL { directory.appendingPathComponent("watch-state.json") }

    /// `settle`: how long a file must stay unchanged before it is read.
    init(directory: URL? = nil, settle: TimeInterval = 2) {
        let directory = directory ?? PresetStore.fileURL.deletingLastPathComponent()
        self.directory = directory
        self.settle = settle
        func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
            (try? Data(contentsOf: directory.appendingPathComponent(name)))
                .flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
        folders = load([WatchFolder].self, "watch-folders.json") ?? []
        ledgers = load([UUID: WatchLedger].self, "watch-state.json") ?? [:]
        savedLedgers = ledgers
    }

    var isActive: Bool { loop != nil && folders.contains(where: \.enabled) }

    func status(of folder: WatchFolder) -> FolderStatus {
        if let count = progress[folder.id], count > 0 { return .working(count) }
        if !folder.enabled { return .paused }
        if folder.presetID.flatMap(preset) == nil { return .needsPreset }
        return unavailable.contains(folder.id) ? .unavailable : .watching
    }

    // MARK: Editing

    /// Images already in the folder are left alone; only what arrives from now on is processed.
    @discardableResult
    func add(_ url: URL, presetID: UUID?) -> Bool {
        let path = url.standardizedFileURL.path
        guard !folders.contains(where: { $0.path == path }) else {
            errorMessage = "“\(url.lastPathComponent)” is already watched."
            return false
        }
        folders.append(WatchFolder(path: path, presetID: presetID))
        foldersChanged()
        return true
    }

    func update(_ folder: WatchFolder) {
        guard let i = folders.firstIndex(where: { $0.id == folder.id }), folders[i] != folder else { return }
        folders[i] = folder
        foldersChanged()
    }

    func remove(_ id: UUID) {
        folders.removeAll { $0.id == id }
        ledgers[id] = nil
        progress[id] = nil
        unavailable.remove(id)
        foldersChanged()
    }

    /// Also process the images that were in the folder already.
    func processExisting(_ id: UUID) {
        ledgers[id]?.releaseExisting()
        wake()
    }

    func clearActivity() { activity = [] }

    private func foldersChanged() {
        save(folders, to: foldersURL)
        saveLedgers()
        if loop != nil { observe() }
        wake()
    }

    private func saveLedgers() {
        guard ledgers != savedLedgers else { return }
        savedLedgers = ledgers
        save(ledgers, to: ledgersURL)
    }

    private func save<T: Encodable>(_ value: T, to url: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
        } catch {
            errorMessage = "Could not save the watched folders: \(error.localizedDescription)"
        }
    }

    // MARK: Running

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let delay = await self?.pass() else { return }
                await self?.sleep(delay)
            }
        }
        observe()
    }

    func stop() {
        loop?.cancel()
        loop = nil
        sleeper?.cancel()
        observe()
        saveLedgers()
    }

    private func wake() {
        dirty = true
        sleeper?.cancel()
    }

    private func sleep(_ seconds: TimeInterval) async {
        guard !dirty, !Task.isCancelled else { return }
        let task = Task { _ = try? await Task.sleep(for: .seconds(seconds)) }
        sleeper = task
        await task.value
    }

    private func observe() {
        let paths = loop == nil ? [] : folders.filter(\.enabled).map(\.path)
        if paths != eventPaths {
            eventPaths = paths
            events = FolderEvents(paths: paths) { [weak self] in MainActor.assumeIsolated { self?.wake() } }
        }
        // Without this, macOS slows the app down when its window is hidden.
        if isActive, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                          reason: "Watching folders")
        } else if !isActive, let token = awake {
            ProcessInfo.processInfo.endActivity(token)
            awake = nil
        }
    }

    private struct Work: Sendable {
        let folderID: UUID
        let path: String
        let signature: FileSignature
        let job: BatchModel.Job
    }

    /// Scan everything, process what is ready. Returns how long to sleep.
    private func pass() async -> TimeInterval {
        dirty = false
        var work: [Work] = []
        for folder in folders where folder.enabled {
            guard let chosen = folder.presetID.flatMap(preset) else { continue }
            let output = folder.output ?? defaultOutput()
            let files = await Task.detached {
                WatchScanner.scan(folder, output: output, extensions: SourceImage.imageExtensions)
            }.value
            guard folders.contains(folder) else { continue }  // edited meanwhile: a new pass is due
            guard let files else {
                unavailable.insert(folder.id)
                continue
            }
            unavailable.remove(folder.id)
            let ready = ledgers[folder.id, default: WatchLedger()]
                .ready(in: files, scope: WatchScanner.scope(folder, output: output), settle: settle)
            for (i, path) in ready.enumerated() {
                guard let signature = files[path] else { continue }
                let job = BatchModel.Job(id: UUID(), url: folder.url.appendingPathComponent(path), index: i + 1,
                                         settings: chosen.settings, presetName: chosen.name,
                                         targetBytes: chosen.targetSizeKB.map { Int($0 * 1024) }, output: output,
                                         watched: signature)
                work.append(Work(folderID: folder.id, path: path, signature: signature, job: job))
            }
            progress[folder.id] = ready.count
        }
        await run(work)
        progress = [:]
        saveLedgers()
        return folders.contains { $0.enabled && ledgers[$0.id]?.isWaiting == true } ? max(0.1, settle / 2) : 30
    }

    private func run(_ work: [Work]) async {
        var queue = work[...]
        await withTaskGroup(of: (Work, BatchItem.Status).self) { group in
            for _ in 0..<max(1, concurrency()) {
                guard let next = takeNext(from: &queue) else { break }
                group.addTask(priority: .utility) { (next, BatchModel.process(next.job)) }
            }
            var finished = 0
            while let (item, status) = await group.next() {
                finish(item, status)
                finished += 1
                if finished.isMultiple(of: 20) { saveLedgers() }
                if let next = takeNext(from: &queue) {
                    group.addTask(priority: .utility) { (next, BatchModel.process(next.job)) }
                }
            }
        }
    }

    /// Skips work whose folder was paused, removed or edited while it waited: the next pass decides again.
    private func takeNext(from queue: inout ArraySlice<Work>) -> Work? {
        while let next = queue.popFirst() {
            if !Task.isCancelled, let folder = folders.first(where: { $0.id == next.folderID }), folder.enabled,
               folder.presetID.flatMap(preset)?.settings == next.job.settings,
               (folder.output ?? defaultOutput()) == next.job.output { return next }
        }
        return nil
    }

    private func finish(_ item: Work, _ status: BatchItem.Status) {
        guard folders.contains(where: { $0.id == item.folderID }) else { return }
        ledgers[item.folderID, default: WatchLedger()].markSeen(item.path, item.signature)
        progress[item.folderID, default: 1] -= 1
        // A file that failed because it was incomplete comes back when it has changed: keep one line for it.
        activity.removeAll { if case .failed = $0.status { $0.url == item.job.url } else { false } }
        activity.insert(Activity(url: item.job.url, folderID: item.folderID, originalSize: item.signature.size,
                                 status: status), at: 0)
        if activity.count > 200 { activity.removeLast(activity.count - 200) }
    }
}
