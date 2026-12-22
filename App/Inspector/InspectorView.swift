import PixCodecs
import PixWorkflow
import SwiftUI

/// Right-hand panel: resize, palette, encoder options and target size.
struct InspectorView: View {
    @Bindable var model: EditorModel
    @Bindable var presets: PresetStore

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                codecHeader
                InspectorSection(title: "Resize", isEnabled: $model.settings.resize.enabled) {
                    ResizePanel(model: model)
                }
                InspectorSection(title: "Reduce palette", isEnabled: $model.settings.palette.enabled) {
                    PalettePanel(options: $model.settings.palette.options, result: model.result, isEncoding: model.isEncoding)
                }
                InspectorSection(title: "\(model.codec.displayName) options") {
                    codecPanel
                }
                InspectorSection(title: "Target size", isEnabled: Binding(
                    get: { model.targetSizeEnabled }, set: { model.setTargetSizeEnabled($0) })) {
                    TargetSizePanel(model: model)
                }
            }
        }
        .scrollIndicators(.never)
        .background(Theme.panel)
    }

    private var codecHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            PresetBar(model: model, store: presets)
                .padding(.bottom, 6)
            Text("Format")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Picker("", selection: $model.codec) {
                ForEach(ImageCodec.allCases) { codec in
                    Text(codec.displayName).tag(codec)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelRaised)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    @ViewBuilder private var codecPanel: some View {
        switch model.settings.encoder {
        case .mozjpeg: MozJPEGPanel(o: binding(EncoderSettings.mozjpeg) { if case .mozjpeg(let o) = $0 { return o }; return nil })
        case .webp: WebPPanel(o: binding(EncoderSettings.webp) { if case .webp(let o) = $0 { return o }; return nil })
        case .avif: AVIFPanel(o: binding(EncoderSettings.avif) { if case .avif(let o) = $0 { return o }; return nil })
        case .jxl: JXLPanel(o: binding(EncoderSettings.jxl) { if case .jxl(let o) = $0 { return o }; return nil })
        case .wp2: WP2Panel(o: binding(EncoderSettings.wp2) { if case .wp2(let o) = $0 { return o }; return nil })
        case .oxipng: OxiPNGPanel(o: binding(EncoderSettings.oxipng) { if case .oxipng(let o) = $0 { return o }; return nil })
        case .qoi: QOIPanel()
        }
    }

    /// A binding to the options inside the current `EncoderSettings` case.
    private func binding<O: Codable & Equatable & Sendable>(
        _ wrap: @escaping (O) -> EncoderSettings,
        _ extract: @escaping (EncoderSettings) -> O?
    ) -> Binding<O> where O: DefaultInitializable {
        Binding(
            get: { extract(model.settings.encoder) ?? O() },
            set: { model.settings.encoder = wrap($0) })
    }
}

protocol DefaultInitializable { init() }
extension MozJPEGOptions: DefaultInitializable {}
extension WebPOptions: DefaultInitializable {}
extension AVIFOptions: DefaultInitializable {}
extension JXLOptions: DefaultInitializable {}
extension OxiPNGOptions: DefaultInitializable {}
extension WP2Options: DefaultInitializable {}

private struct ResizePanel: View {
    @Bindable var model: EditorModel

    private var resize: Binding<ResizeOptions> { $model.settings.resize }

    var body: some View {
        PickerRow(title: "Size", selection: resize.mode,
                  options: ResizeOptions.Mode.allCases.map { ($0, $0.label) })
        switch model.settings.resize.mode {
        case .exact:
            HStack(spacing: 8) {
                dimensionField("W", value: resize.width)
                Button {
                    model.settings.resize.keepAspectRatio.toggle()
                } label: {
                    Image(systemName: model.settings.resize.keepAspectRatio ? "link" : "link.badge.plus")
                        .foregroundStyle(model.settings.resize.keepAspectRatio ? Theme.accent : Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .help("Keep aspect ratio")
                dimensionField("H", value: resize.height)
            }
            if let source = model.source {
                HStack(spacing: 6) {
                    ForEach([0.25, 0.5, 0.75, 1.0], id: \.self) { scale in
                        Button("\(Int(scale * 100))%") {
                            model.settings.resize.width = max(1, Int((Double(source.width) * scale).rounded()))
                        }
                        .controlSize(.small)
                    }
                }
            }
        case .percent:
            SliderRow(title: "Scale", value: resize.percent, range: 1...400,
                      format: { "\(Int($0.rounded()))%" })
        case .fitWithin:
            HStack(spacing: 8) {
                dimensionField("Max W", value: resize.width)
                dimensionField("Max H", value: resize.height)
            }
            Text("Shrinks to fit inside the box, never enlarges. Leave a side at 0 to ignore it.")
                .font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        PickerRow(title: "Method", selection: resize.method,
                  options: ResizeMethod.allCases.map { ($0, $0.displayName) })
        ToggleRow(title: "Premultiply alpha channel", isOn: resize.premultiplyAlpha)
        ToggleRow(title: "Linear RGB", isOn: resize.linearRGB,
                  help: "Blend in linear light: more accurate, especially for downscaling.")
    }

    private func dimensionField(_ label: String, value: Binding<Int>) -> some View {
        HStack(spacing: 4) {
            Text(label).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.textSecondary)
            TextField("", value: value, format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// "Fit under" bar: the left end is the current file size, dragging right asks for a smaller file.
/// Releasing the bar finds the highest quality that fits.
private struct TargetSizePanel: View {
    @Bindable var model: EditorModel
    private let smallest = 0.05  // right end = 5% of the current size

    var body: some View {
        if model.settings.encoder.supportsTargetSize {
            if let reference = model.referenceBytes {
                bar(reference: reference)
            } else {
                Text("Open an image to set a size target.")
                    .font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
            }
        } else {
            Text("Target size needs a lossy setting with a quality slider.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func bar(reference: Int) -> some View {
        let refKB = Double(reference) / 1024
        let fraction = min(max(model.targetSizeKB / refKB, smallest), 1)
        // 0 = current size (left), 1 = smallest (right).
        let position = Binding<Double>(
            get: { (1 - fraction) / (1 - smallest) },
            set: { model.targetSizeKB = refKB * (1 - $0 * (1 - smallest)) })
        let saving = Int(((1 - fraction) * 100).rounded())

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Fit under").font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                Spacer()
                TextField("", value: $model.targetSizeKB, format: .number.precision(.fractionLength(0...1)))
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 70)
                    .multilineTextAlignment(.trailing)
                    .onSubmit { model.fitToTargetSize() }
                Text("KB").font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                Text(saving > 0 ? "−\(saving)%" : "now")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(saving > 0 ? Theme.ok : Theme.textSecondary)
                    .frame(width: 38, alignment: .trailing)
            }
            PixSlider(value: position, range: 0...1) { editing in
                if !editing { model.fitToTargetSize() }
            }
            .disabled(model.isFittingSize)
            HStack {
                Text("Current \(Format.bytes(reference))")
                Spacer()
                Text("Smaller")
            }
            .font(.system(size: 10.5))
            .foregroundStyle(Theme.textSecondary)
            if let status = model.isFittingSize ? "Finding the best quality…" : model.targetMessage {
                HStack(spacing: 6) {
                    if model.isFittingSize { ProgressView().controlSize(.mini) }
                    Text(status)
                        .font(.system(size: 11))
                        .foregroundStyle(model.isFittingSize ? Theme.textSecondary : Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Reduce palette: colour count, dither mode (grouped) and the controls that mode needs.
struct PalettePanel: View {
    @Binding var options: PaletteOptions
    let result: EncodeResult?
    let isEncoding: Bool

    var body: some View {
        CountRow(title: "Colors", value: $options.colors, range: 2...256)

        HStack {
            Text("Dithering").font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
            Spacer()
            Picker("", selection: $options.mode) {
                ForEach(DitherMode.Group.allCases) { group in
                    if group == .plain {
                        Text(DitherMode.none.displayName).tag(DitherMode.none)
                        Divider()
                    } else {
                        Section(group.rawValue) {
                            ForEach(DitherMode.modes(in: group)) { Text($0.displayName).tag($0) }
                        }
                    }
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
        }

        if options.mode.hasAmount {
            SliderRow(title: options.mode.amountLabel, value: $options.amount.double, range: 0...1, step: 0.01,
                      format: { String(format: "%.2f", $0) })
        }

        if options.mode == .halftone {
            SliderRow(title: "Dot size", value: $options.dotSize.double,
                      range: Double(PaletteOptions.minDotSize)...32, format: { "\(Int($0.rounded())) px" })
            SliderRow(title: "Angle", value: $options.angle.double, range: 0...90, step: 1,
                      format: { "\(Int($0.rounded()))°" })
            note("Dots are clearest with few colors.")
        }

        if options.mode == .latticeBoltzmann {
            SliderRow(title: "Iterations", value: $options.iterations.double, range: 10...400, step: 10,
                      help: "More iterations settle more pixels and look cleaner, but take longer.")
            let levels = options.latticeLevels
            note("Dithers each channel on an even grid: \(levels) levels, up to \(levels * levels * levels) colors. "
                 + "Slow on large images.")
        }

        antiAliasControls
        resultRow
    }

    @ViewBuilder private var antiAliasControls: some View {
        ToggleRow(title: "Anti-alias", isOn: $options.antiAlias,
                  help: "Dithers at twice the size, then scales down to the target size.")
        if options.antiAlias {
            note("Dithers at 2× size, then scales down: smoother, but full color (not indexed), so the file can be "
                 + "larger, and about 4× the work.")
        }
    }

    /// Colors in the image and the encoded file size: shown only with Anti-alias on, since that is when
    /// the palette stops being a fixed set and the numbers are worth watching. Updates live.
    @ViewBuilder private var resultRow: some View {
        if let lines = PaletteResultLines.lines(antiAlias: options.antiAlias, result: result) {
            VStack(spacing: 4) {
                resultLine("Result colors", lines.colors)
                resultLine("File size", lines.fileSize)
            }
            .opacity(isEncoding ? 0.5 : 1)
            .padding(.top, 2)
        }
    }

    private func resultLine(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.textSecondary)
            Spacer()
            Text(value).monospacedDigit().foregroundStyle(Theme.textPrimary)
        }
        .font(.system(size: 11.5))
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// What the "Result colors" and "File size" lines under Reduce palette show, and when.
enum PaletteResultLines {
    struct Lines: Equatable {
        var colors: String
        var fileSize: String
    }

    /// nil hides the lines: Anti-alias is off, or nothing has been encoded yet.
    /// A result made before Anti-alias was switched on is stale, so it shows "…" until the new one lands.
    static func lines(antiAlias: Bool, result: EncodeResult?) -> Lines? {
        guard antiAlias, let result else { return nil }
        guard result.settings.palette.options.antiAlias else { return Lines(colors: "…", fileSize: "…") }
        return Lines(colors: result.colorCount.map { $0.formatted() } ?? "—", fileSize: Format.bytes(result.data.count))
    }
}
