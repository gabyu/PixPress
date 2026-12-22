import SwiftUI

/// Collapsible inspector panel with an optional on/off switch in its header.
struct InspectorSection<Content: View>: View {
    let title: String
    var isEnabled: Binding<Bool>?
    @State private var expanded = true
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .foregroundStyle(Theme.textSecondary)
                        Text(title.uppercased())
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(0.7)
                            .foregroundStyle(Theme.textPrimary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                if let isEnabled {
                    Toggle("", isOn: isEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                        .tint(Theme.accent)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if expanded && (isEnabled?.wrappedValue ?? true) {
                VStack(alignment: .leading, spacing: 12) { content }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
            }
        }
        .background(Theme.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }
}

/// Slim custom slider: thin track, accent fill, round thumb, no tick marks.
/// `onEditingChanged(false)` fires when the drag ends.
struct PixSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0
    var onEditingChanged: (Bool) -> Void = { _ in }

    @State private var dragging = false
    private let thumb: CGFloat = 14
    private let track: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width - thumb, 1)
            let fraction = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            let x = min(max(fraction, 0), 1) * width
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
                        let f = Double(min(max((drag.location.x - thumb / 2) / width, 0), 1))
                        var v = range.lowerBound + f * (range.upperBound - range.lowerBound)
                        if step > 0 { v = (v / step).rounded() * step }
                        value = min(max(v, range.lowerBound), range.upperBound)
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
