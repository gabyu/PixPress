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
                    SliderRow(title: "Colors", value: $model.settings.palette.options.colors.double, range: 2...256)
                    SliderRow(title: "Dithering", value: $model.settings.palette.options.dither.double,
                              range: 0...1, step: 0.01, format: { String(format: "%.2f", $0) })
                }
                InspectorSection(title: "\(model.codec.displayName) options") {
                    codecPanel
                }
                InspectorSection(title: "Target size") {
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
            Text("COMPRESS")
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.7)
                .foregroundStyle(Theme.textSecondary)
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
            HStack(spacing: 6) {
                if model.isFittingSize { ProgressView().controlSize(.mini) }
                Text(model.isFittingSize ? "Finding the best quality…"
                     : model.targetMessage ?? "Drag right for a smaller file. Release to fit.")
                    .font(.system(size: 11))
                    .foregroundStyle(model.targetMessage == nil ? Theme.textSecondary : Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
