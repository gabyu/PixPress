import SwiftUI

/// Inspector section. Optional steps (Resize, Reduce palette) have one switch in the header:
/// off = collapsed, on = options shown. Other sections are always open. No chevrons.
struct InspectorSection<Content: View>: View {
    let title: String
    var isEnabled: Binding<Bool>?
    @ViewBuilder var content: Content

    private var isOn: Bool { isEnabled?.wrappedValue ?? true }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(isOn ? Theme.textPrimary : Theme.textSecondary)
                Spacer()
                if let isEnabled {
                    Toggle("", isOn: isEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                        .tint(Theme.accent)
                }
            }
            .frame(height: Theme.rowHeight - 16)
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, isOn ? 6 : 8)
            .contentShape(Rectangle())
            .onTapGesture {
                if let isEnabled { withAnimation(.easeOut(duration: 0.15)) { isEnabled.wrappedValue.toggle() } }
            }

            if isOn {
                VStack(alignment: .leading, spacing: 12) { content }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: isOn)
        .background(Theme.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }
}

/// How a slider's track maps to its values.
enum SliderScale {
    case linear
    /// Every doubling takes the same distance, so low values get most of the track. Needs a range above 0.
    case logarithmic

    /// Position on the track, 0...1.
    func fraction(of value: Double, in range: ClosedRange<Double>) -> Double {
        let v = min(max(value, range.lowerBound), range.upperBound)
        switch self {
        case .linear: return (v - range.lowerBound) / (range.upperBound - range.lowerBound)
        case .logarithmic: return log(v / range.lowerBound) / log(range.upperBound / range.lowerBound)
        }
    }

    /// Value at a track position, snapped to `step` (0 = no snapping).
    func value(at fraction: Double, in range: ClosedRange<Double>, step: Double = 0) -> Double {
        let f = min(max(fraction, 0), 1)
        var v = switch self {
        case .linear: range.lowerBound + f * (range.upperBound - range.lowerBound)
        case .logarithmic: range.lowerBound * pow(range.upperBound / range.lowerBound, f)
        }
        if step > 0 { v = (v / step).rounded() * step }
        return min(max(v, range.lowerBound), range.upperBound)
    }
}

/// Slim custom slider: thin track, accent fill, round thumb, no tick marks.
/// `onEditingChanged(false)` fires when the drag ends.
struct PixSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0
    var scale = SliderScale.linear
    var onEditingChanged: (Bool) -> Void = { _ in }

    @State private var dragging = false
    private let thumb: CGFloat = 14
    private let track: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width - thumb, 1)
            let x = CGFloat(scale.fraction(of: value, in: range)) * width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                    .frame(height: track)
                    .padding(.horizontal, thumb / 2)
                Capsule().fill(Theme.accent)
                    .frame(width: x + thumb / 2, height: track)
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(Color.black.opacity(0.25), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.45), radius: dragging ? 4 : 2, y: 1)
                    .frame(width: thumb, height: thumb)
                    .scaleEffect(dragging ? 1.12 : 1)
                    .offset(x: x)
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !dragging { dragging = true; onEditingChanged(true) }
                        value = scale.value(at: Double((drag.location.x - thumb / 2) / width), in: range, step: step)
                    }
                    .onEnded { _ in
                        dragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 18)
        .accessibilityRepresentation {
            Slider(value: $value, in: range)
        }
    }
}

/// Label + value readout over a slider, Lightroom style.
struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var format: (Double) -> String = { String(Int($0.rounded())) }
    var help: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(format(value))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
            }
            .font(.system(size: 11.5))
            PixSlider(value: $value, range: range, step: step)
        }
        .help(help ?? "")
    }
}

/// Whole-number setting: logarithmic slider for quick moves, plus a field and stepper for exact values.
struct CountRow: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    /// Typed values outside the range snap to its nearest end.
    static func clamped(_ binding: Binding<Int>, to range: ClosedRange<Int>) -> Binding<Int> {
        Binding(get: { binding.wrappedValue },
                set: { binding.wrappedValue = min(max($0, range.lowerBound), range.upperBound) })
    }

    var body: some View {
        let exact = Self.clamped($value, to: range)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                Spacer()
                TextField(title, value: exact, format: .number.grouping(.never))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 46)
                Stepper(title, value: exact, in: range).labelsHidden()
            }
            .controlSize(.small)
            PixSlider(value: exact.double, range: Double(range.lowerBound)...Double(range.upperBound),
                      step: 1, scale: .logarithmic)
        }
    }
}

struct ToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    var help: String?

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title).font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
        }
        .toggleStyle(.checkbox)
        .tint(Theme.accent)
        .help(help ?? "")
    }
}

struct PickerRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]

    var body: some View {
        HStack {
            Text(title).font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
            Spacer()
            Picker("", selection: $selection) {
                ForEach(options, id: \.0) { option in Text(option.1).tag(option.0) }
            }
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
        }
    }
}

/// Reveals rarely used options, like Squoosh's "Advanced settings".
struct AdvancedGroup<Content: View>: View {
    @State private var open = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { open.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: open ? "minus.circle" : "plus.circle")
                    Text("Advanced settings")
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
            if open { content }
        }
    }
}

extension Binding where Value == Int {
    var double: Binding<Double> {
        Binding<Double>(get: { Double(wrappedValue) }, set: { wrappedValue = Int($0.rounded()) })
    }
}

extension Binding where Value == Float {
    var double: Binding<Double> {
        Binding<Double>(get: { Double(wrappedValue) }, set: { wrappedValue = Float($0) })
    }
}
