import AppKit
import Observation
import PixCodecs
import PixWorkflow
import SwiftUI
import UniformTypeIdentifiers

/// State of the editor window: the open image, the settings, and the live encode.
@MainActor
@Observable
final class EditorModel {
    // MARK: Image and settings

    private(set) var source: SourceImage?
    /// The original, shown while its pixels are still being prepared for the encoders.
    private(set) var incoming: (display: DisplayImage, info: OriginalInfo)?

    /// What the canvas draws as the original.
    var displayImage: DisplayImage? { source?.display ?? incoming?.display }
    var originalInfo: OriginalInfo? { source?.info ?? incoming?.info }
    var settings = ProcessSettings() {
        didSet { if settings != oldValue && !applyingFit { settingsChanged(from: oldValue) } }
    }
    @ObservationIgnored private var applyingFit = false

    /// Last settings used per codec, so switching codecs and back keeps your tweaks.
    @ObservationIgnored private var codecMemory: [ImageCodec: EncoderSettings] = [:]

    // MARK: Encode state

    private(set) var result: EncodeResult? {
        didSet { if result?.player == nil { playedFrame = nil } }
    }
    private(set) var isEncoding = false
    private(set) var isLoading = false
    /// Size of the last encode made by the settings (not by a size fit): the left end of the target bar.
    private(set) var referenceBytes: Int?
    var errorMessage: String?

    // MARK: Comparing two versions

    /// The left side when two encodes are compared: its own settings, result and target, fed the same image.
    /// nil = the left side shows the original. Zoom, pan and divider always live on the main model.
    private(set) var compare: EditorModel?
    var editingLeft = false
    /// The side the inspector, the status bar and Export work on.
    var inspected: EditorModel { editingLeft ? compare ?? self : self }

    /// On: the left side starts as a copy of the current version, so the right can be changed against it.
    func setComparing(_ on: Bool) {
        guard on != (compare != nil) else { return }
        editingLeft = false
        guard on else {
            compare?.dropImage()
            compare = nil
            return
        }
        let left = EditorModel()
        left.outputSettings = { [weak self] in self?.outputSettings() ?? OutputSettings() }
        left.copySetup(from: self)
        left.source = source
        if isEncoding || result == nil {
            left.scheduleEncode(delay: .zero)
        } else {
            left.result = result
            left.referenceBytes = referenceBytes
        }
        compare = left
    }

    /// Gives the side being edited's settings to the other side.
    func copyToOtherSide() {
        guard let compare else { return }
        if editingLeft { copySetup(from: compare) } else { compare.copySetup(from: self) }
    }

    private func copySetup(from other: EditorModel) {
        settings = other.settings
        targetSizeKB = other.targetSizeKB
        targetSizeEnabled = other.targetSizeEnabled
        activePreset = other.activePreset
    }

    /// Forget the image and stop any work on it; settings stay.
    private func dropImage() {
        encodeTask?.cancel()
        fitTask?.cancel()
        playTask?.cancel()
        isFittingSize = false
        isEncoding = false
        source = nil
        originalFrame = nil
        result = nil
        referenceBytes = nil
        targetMessage = nil
    }

    private func adopt(_ image: SourceImage) {
        source = image
        applyingFit = true
        settings.resize.width = image.width
        settings.resize.height = image.height
        applyingFit = false
        scheduleEncode(delay: .zero)
    }

    // MARK: Playing an animation

    /// Number of frames in the open file, or nil for a still image.
    var frameCount: Int? { source?.animation?.frameCount }
    /// On the main model only: it plays the original and both sides together, in step.
    var isPlaying = true
    private(set) var frameIndex = 0
    /// The frames on screen now; nil = show the still pictures.
    private(set) var originalFrame: CGImage?
    private(set) var playedFrame: CGImage?
    @ObservationIgnored private var playTask: Task<Void, Never>?

    private func startPlaying() {
        playTask?.cancel()
        frameIndex = 0
        isPlaying = true
        guard let player = source?.player, player.duration > 0 else { return }
        playTask = Task { [weak self] in
            let clock = ContinuousClock()
            var index = 0
            var shown: [ObjectIdentifier?] = []
            while !Task.isCancelled {
                let started = clock.now
                guard let sides = self.map({ [$0.result?.player, $0.compare?.result?.player] }) else { return }
                let identity = sides.map { $0.map(ObjectIdentifier.init) }
                let playing = self?.isPlaying ?? false
                // Paused: only a new encode changes what is on screen.
                if playing || identity != shown {
                    // The file may hold other frames than the original (WebP merges identical ones): go by time.
                    let time = player.start(of: index), frame = index
                    let images = await Task.detached(priority: .userInitiated) {
                        FrameSet(original: player.image(frame), sides: sides.map { $0?.image($0!.index(at: time)) })
                    }.value
                    if Task.isCancelled { return }
                    guard let self else { return }
                    frameIndex = frame
                    originalFrame = images.original
                    if result?.player === sides[0] { playedFrame = images.sides[0] }
                    if compare?.result?.player === sides[1] { compare?.playedFrame = images.sides[1] }
                    shown = identity
                }
                let hold = playing ? player.end(of: index) - player.start(of: index) : 100
                try? await Task.sleep(until: started + .milliseconds(hold), clock: clock)
                if self?.isPlaying == true { index = (index + 1) % player.delays.count }
            }
        }
    }

    private struct FrameSet: @unchecked Sendable {
        let original: CGImage?
        let sides: [CGImage?]
    }

    // MARK: Target size

    var targetSizeKB: Double = 200
    /// Off unless the user (or a preset with a target) turns it on.
    private(set) var targetSizeEnabled = false
    /// The target in force, or nil when the step is off.
    var activeTargetSizeKB: Double? { targetSizeEnabled ? targetSizeKB : nil }
    private(set) var isFittingSize = false
    private(set) var targetMessage: String?

    // MARK: Viewport (shared by both sides of the compare view)

    var zoom: CGFloat = 1
    var offset: CGSize = .zero
    var split: CGFloat = 0.5
    var fitRequest = 0
    @ObservationIgnored var pointerInCanvas = false
    /// Pointer position and canvas size in canvas coordinates, for zooming toward the pointer.
    @ObservationIgnored var pointerLocation: CGPoint?
    @ObservationIgnored var canvasSize: CGSize = .zero

    @ObservationIgnored private var encodeTask: Task<Void, Never>?
    @ObservationIgnored private var fitTask: Task<Void, Never>?
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    var codec: ImageCodec {
        get { settings.encoder.codec }
        set {
            guard newValue != codec else { return }
            codecMemory[codec] = settings.encoder
            settings.encoder = codecMemory[newValue] ?? .defaults(for: newValue)
        }
    }

    // MARK: Opening

    static let readableTypes: [UTType] = [.image] + ["webp", "avif", "jxl", "qoi", "wp2"].compactMap { UTType(filenameExtension: $0) }

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.readableTypes
        panel.allowsOtherFileTypes = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        loadTask?.cancel()
        isLoading = true
        errorMessage = nil
        loadTask = Task {
            // Stage 1: show the original as soon as ImageIO has decoded it.
            let opened = await Task.detached(priority: .userInitiated) {
                Result { try SourceImage.read(url: url) }
            }.value
            if Task.isCancelled { return }
            guard case .success(let file) = opened else {
                isLoading = false
                if case .failure(let error) = opened { errorMessage = error.localizedDescription }
                return
            }
            encodeTask?.cancel()
            fitTask?.cancel()
            isFittingSize = false
            if let info = file.info, let display = file.display {
                compare?.dropImage()
                dropImage()
                incoming = (display, info)
                activePreset = activePreset  // keep the active preset across images
                fitRequest += 1
                isEncoding = true
            }
            // Stage 2: pixels for the encoders, then the first encode.
            let loaded = await Task.detached(priority: .userInitiated) {
                Result { try SourceImage.finish(file) }
            }.value
            if Task.isCancelled { return }
            isLoading = false
            switch loaded {
            case .success(let image):
                incoming = nil
                if file.cgImage == nil { fitRequest += 1 }
                adopt(image)
                compare?.adopt(image)
                startPlaying()
            case .failure(let error):
                incoming = nil
                isEncoding = false
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: Encoding

    private func settingsChanged(from old: ProcessSettings) {
        if settings.resize.keepAspectRatio, settings.resize.mode == .exact, let source {
            let aspect = Double(source.width) / Double(source.height)
            if settings.resize.width != old.resize.width {
                settings.resize.height = max(1, Int((Double(settings.resize.width) / aspect).rounded()))
            } else if settings.resize.height != old.resize.height {
                settings.resize.width = max(1, Int((Double(settings.resize.height) * aspect).rounded()))
            }
        }
        targetMessage = nil
        scheduleEncode()
    }

    private func scheduleEncode(delay: Duration = .milliseconds(180)) {
        encodeTask?.cancel()
        fitTask?.cancel()
        isFittingSize = false
        guard let source else { return }
        let settings = self.settings
        isEncoding = true
        encodeTask = Task {
            if delay > .zero { try? await Task.sleep(for: delay) }
            if Task.isCancelled { return }
            let outcome = await inBackground {
                try Processing.run(source.rgba, animation: source.animation, settings: settings)
            }
            if Task.isCancelled { return }
            isEncoding = false
            switch outcome {
            case .success(let encoded):
                result = encoded
                referenceBytes = encoded.data.count
                errorMessage = nil
            case .failure(let error):
                errorMessage = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            }
        }
    }

    /// The Target size switch. On starts at the current size, so nothing changes until the user picks a target.
    func setTargetSizeEnabled(_ on: Bool) {
        guard on != targetSizeEnabled else { return }
        targetSizeEnabled = on
        targetMessage = nil
        if on, let referenceBytes { targetSizeKB = Double(referenceBytes) / 1024 }
        if !on, isFittingSize { scheduleEncode(delay: .zero) }  // drop the search, encode with the settings as they are
    }

    /// Search the highest quality that fits the target size, then apply it.
    func fitToTargetSize() {
        guard let source, settings.encoder.supportsTargetSize else { return }
        encodeTask?.cancel()
        fitTask?.cancel()
        let settings = self.settings
        let target = Int(targetSizeKB * 1024)
        isFittingSize = true
        isEncoding = true
        targetMessage = nil
        fitTask = Task {
            let outcome = await inBackground {
                try Processing.run(source.rgba, animation: source.animation, settings: settings, targetBytes: target)
            }
            if Task.isCancelled { return }
            isFittingSize = false
            isEncoding = false
            switch outcome {
            case .success(let fit):
                // Apply the found quality without triggering another encode.
                applyingFit = true
                self.settings = fit.settings
                applyingFit = false
                result = fit
                let q = fit.settings.encoder.quality ?? 0
                targetMessage = fit.fitsTarget
                    ? "Quality \(q) fits: \(Format.bytes(fit.data.count))."
                    : "Even quality \(q) is \(Format.bytes(fit.data.count)). Try resizing."
            case .failure(let error):
                errorMessage = String(describing: error)
            }
        }
    }

    // MARK: Presets

    /// The preset last applied or saved; `isModified` tells whether settings drifted from it.
    private(set) var activePreset: Preset?

    var isModified: Bool {
        guard let activePreset else { return false }
        return activePreset.settings != settings || activePreset.targetSizeKB != activeTargetSizeKB
    }

    func apply(_ preset: Preset) {
        activePreset = preset
        var s = preset.settings
        // Exact-size presets made on another image: keep the numbers, they are what was saved.
        if !s.resize.enabled, let source {
            s.resize.width = source.width
            s.resize.height = source.height
        }
        settings = s
        targetSizeEnabled = preset.targetSizeKB != nil
        if let kb = preset.targetSizeKB {
            targetSizeKB = kb
            fitToTargetSize()
        }
    }

    func markSaved(as preset: Preset) {
        activePreset = preset
        targetSizeEnabled = preset.targetSizeKB != nil
        if let kb = preset.targetSizeKB { targetSizeKB = kb }
    }
    func clearActivePreset() { activePreset = nil }

    // MARK: Export

    /// Set by the app: where output files go and how they are named.
    @ObservationIgnored var outputSettings: () -> OutputSettings = { OutputSettings() }
    private(set) var lastExport: URL?
    var exportMessage: String?

    var suggestedFileName: String {
        guard let source, let result else { return "image.\(codec.fileExtension)" }
        return FileNamer.fileName(template: outputSettings().template, context: namingContext(source, result))
    }

    private func namingContext(_ source: SourceImage, _ result: EncodeResult) -> NamingContext {
        NamingContext(
            originalName: (source.name as NSString).deletingPathExtension,
            originalExtension: (source.name as NSString).pathExtension.lowercased(),
            codec: result.settings.encoder.codec,
            presetName: isModified ? nil : activePreset?.name,
            width: result.width, height: result.height,
            quality: result.settings.encoder.quality)
    }

    /// ⌘S: write to the output folder with the naming template, no dialog.
    func export() {
        guard let source, let result else { return }
        let output = outputSettings()
        let name = FileNamer.fileName(template: output.template, context: namingContext(source, result))
        switch FileNamer.resolve(source: source.url, settings: output, fileName: name) {
        case .skip(let url):
            exportMessage = "Skipped: \(url.lastPathComponent) already exists."
        case .write(let url):
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try result.data.write(to: url, options: .atomic)
                OutputMark.set(on: url, size: result.data.count)
                lastExport = url
                exportMessage = "Saved \(url.lastPathComponent) · \(Format.bytes(result.data.count))"
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// ⇧⌘S: choose the name and place.
    func showExportPanel() {
        guard let result else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFileName
        if let type = UTType(filenameExtension: codec.fileExtension) {
            panel.allowedContentTypes = [type]
        }
        panel.allowsOtherFileTypes = true
        panel.canCreateDirectories = true
        if let source {
            panel.directoryURL = FileNamer.outputFolder(for: source.url, settings: outputSettings())
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try result.data.write(to: url, options: .atomic)
            OutputMark.set(on: url, size: result.data.count)
            lastExport = url
            exportMessage = "Saved \(url.lastPathComponent) · \(Format.bytes(result.data.count))"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func revealLastExport() {
        if let lastExport { NSWorkspace.shared.activateFileViewerSelecting([lastExport]) }
    }

    // MARK: Zoom

    /// Zoom keeping the image point under `anchor` (canvas coordinates) still.
    /// Without an anchor, zooms around the canvas centre.
    func zoom(by factor: CGFloat, anchor: CGPoint? = nil) {
        let old = zoom
        let new = min(max(old * factor, 0.01), 32)
        guard new != old else { return }
        let half = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        let a = anchor ?? half
        let center = CGPoint(x: half.x + offset.width, y: half.y + offset.height)
        let k = new / old
        offset = CGSize(width: a.x - (a.x - center.x) * k - half.x,
                        height: a.y - (a.y - center.y) * k - half.y)
        zoom = new
    }
    /// Device pixels per point (2 on Retina). 1:1 shows one image pixel per screen pixel.
    var pixelScale: CGFloat { NSScreen.main?.backingScaleFactor ?? 2 }
    /// Zoom as a percentage of screen pixels, so 100% is true 1:1.
    var displayPercent: Double { Double(zoom * pixelScale * 100) }

    /// Whole percent for display ("185%"); the zoom itself keeps its exact value.
    /// Rounded to a tenth first, so 12.5 stored as 12.4999… still reads 13%.
    var displayPercentText: String {
        "\(Int(((displayPercent * 10).rounded() / 10).rounded()))%"
    }

    /// Fixed zoom levels for the − and + buttons, as percentages of screen pixels.
    static let zoomStops: [Double] = [5, 10, 12.5, 15, 20, 25, 30, 33.3, 40, 50, 60, 66.6, 70, 75, 80, 90, 100,
                                      125, 150, 200, 300, 400, 600, 800, 1200, 1600, 2400, 3200]

    /// Jump to the next stop above (+1) or below (-1) the current zoom.
    func stepZoom(_ direction: Int) {
        let p = displayPercent
        let next: Double?
        if direction > 0 {
            next = Self.zoomStops.first { $0 > p + 0.05 }
        } else {
            next = Self.zoomStops.last { $0 < p - 0.05 }
        }
        guard let next else { return }
        let target = CGFloat(next / 100) / pixelScale
        zoom(by: target / zoom, anchor: pointerLocation)
    }

    func zoomToActualSize() {
        zoom(by: (1 / pixelScale) / zoom, anchor: pointerLocation)
    }
    func zoomToFit() { fitRequest += 1 }
}

enum Format {
    static func bytes(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }

    static func milliseconds(_ d: Duration) -> String {
        let ms = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
        return ms < 1000 ? "\(Int(ms.rounded())) ms" : String(format: "%.1f s", ms / 1000)
    }
}
