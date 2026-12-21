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

/// Label + value readout over a slider, Lightroom style.
struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var format: (Double) -> String = { String(Int($0.rounded())) }
    var help: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(format(value))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
            }
            .font(.system(size: 11.5))
            Slider(value: $value, in: range, step: step)
                .controlSize(.small)
                .tint(Theme.accent)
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
