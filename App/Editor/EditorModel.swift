import AppKit
import Observation
import PixCodecs
import SwiftUI
import UniformTypeIdentifiers

/// State of the editor window: the open image, the settings, and the live encode.
@MainActor
@Observable
final class EditorModel {
    // MARK: Image and settings

    private(set) var source: SourceImage?
    var settings = ProcessSettings() {
        didSet { if settings != oldValue && !applyingFit { settingsChanged(from: oldValue) } }
    }
    @ObservationIgnored private var applyingFit = false

    /// Last settings used per codec, so switching codecs and back keeps your tweaks.
    @ObservationIgnored private var codecMemory: [ImageCodec: EncoderSettings] = [:]

    // MARK: Encode state

    private(set) var result: EncodeResult?
    private(set) var isEncoding = false
    private(set) var isLoading = false
    var errorMessage: String?

    // MARK: Target size

    var targetSizeKB: Double = 200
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
        isLoading = true
        errorMessage = nil
        Task {
            let loaded = await Task.detached(priority: .userInitiated) {
                Result { try SourceImage.load(url: url) }
            }.value
            isLoading = false
            switch loaded {
            case .success(let image):
                source = image
                result = nil
                targetMessage = nil
                settings.resize.width = image.width
                settings.resize.height = image.height
                fitRequest += 1
                scheduleEncode(delay: .zero)
            case .failure(let error):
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
            let outcome = await Task.detached(priority: .userInitiated) {
                Result { try Processing.run(source.rgba, settings: settings) }
            }.value
            if Task.isCancelled { return }
            isEncoding = false
            switch outcome {
            case .success(let encoded):
                result = encoded
                errorMessage = nil
            case .failure(let error):
                errorMessage = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            }
        }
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
            let outcome = await Task.detached(priority: .userInitiated) {
                Result { try Processing.fitToSize(source.rgba, settings: settings, targetBytes: target) }
            }.value
            if Task.isCancelled { return }
            isFittingSize = false
            isEncoding = false
            switch outcome {
            case .success(let fit):
                // Apply the found quality without triggering another encode.
                applyingFit = true
                self.settings = fit.settings
                applyingFit = false
                result = fit.result
                let q = fit.settings.encoder.quality ?? 0
                targetMessage = fit.fits
                    ? "Quality \(q) fits: \(Format.bytes(fit.result.data.count))."
                    : "Even quality \(q) is \(Format.bytes(fit.result.data.count)). Try resizing."
            case .failure(let error):
                errorMessage = String(describing: error)
            }
        }
    }

    // MARK: Export

    var suggestedFileName: String {
        let base = (source?.name as NSString?)?.deletingPathExtension ?? "image"
        return "\(base).\(codec.fileExtension)"
    }

    func showExportPanel() {
        guard let result else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFileName
        if let type = UTType(filenameExtension: codec.fileExtension) {
            panel.allowedContentTypes = [type]
        }
        panel.allowsOtherFileTypes = true
        panel.canCreateDirectories = true
        if let dir = source?.url?.deletingLastPathComponent() { panel.directoryURL = dir }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try result.data.write(to: url, options: .atomic)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Zoom

    /// Zoom keeping the image point under `anchor` (canvas coordinates) still.
    /// Without an anchor, zooms around the canvas centre.
    func zoom(by factor: CGFloat, anchor: CGPoint? = nil) {
        let old = zoom
        let new = min(max(old * factor, 0.05), 32)
        guard new != old else { return }
        let half = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        let a = anchor ?? half
        let center = CGPoint(x: half.x + offset.width, y: half.y + offset.height)
        let k = new / old
        offset = CGSize(width: a.x - (a.x - center.x) * k - half.x,
                        height: a.y - (a.y - center.y) * k - half.y)
        zoom = new
    }
    func zoomToActualSize() { zoom = 1; offset = .zero }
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
