import SwiftUI

/// Editor / Batch switch for the toolbar. Sized to its labels; the active fill and the keyboard
/// focus ring both stay inside the pill (the system ring is drawn around a control, so it spilled out).
struct ModeSwitch: View {
    @Binding var mode: AppMode
    @FocusState private var focus: AppMode?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppMode.allCases) { item in
                Button(item.label) { mode = item }
                    .buttonStyle(CompactToolbarButtonStyle(selected: item == mode, focused: focus == item, padding: 11))
                    .focused($focus, equals: item)
                    .accessibilityAddTraits(item == mode ? .isSelected : [])
            }
        }
        .focusEffectDisabled()
        .padding(2)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mode")
    }
}

/// Zoom percentage. Always as wide as the longest value, so the toolbar does not shift while zooming.
struct ZoomReadout: View {
    let text: String
    static let widest = "3200%"

    var body: some View {
        Text(Self.widest)
            .hidden()
            .accessibilityHidden(true)
            .overlay { Text(text).foregroundStyle(Theme.textSecondary) }
            .font(.system(size: 12))
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 8)
            .fixedSize()
    }
}

/// − / Fit / 1:1 / + in one pill, each button as wide as its own label.
struct ZoomControls: View {
    let model: EditorModel
    private enum Item { case zoomOut, fit, actual, zoomIn }
    @FocusState private var focus: Item?

    var body: some View {
        HStack(spacing: 0) {
            button(.zoomOut, "Zoom out (⌘−)", action: { model.stepZoom(-1) }) { Image(systemName: "minus.magnifyingglass") }
                .accessibilityLabel("Zoom out")
            button(.fit, "Fit to window (⌘0)", action: model.zoomToFit) { Text("Fit") }
            button(.actual, "Actual size: one image pixel per screen pixel (⌘1)", action: model.zoomToActualSize) { Text("1:1") }
            button(.zoomIn, "Zoom in (⌘+)", action: { model.stepZoom(1) }) { Image(systemName: "plus.magnifyingglass") }
                .accessibilityLabel("Zoom in")
        }
        .focusEffectDisabled()
        .padding(2)
        .fixedSize()
    }
    private func button<L: View>(_ item: Item, _ help: String, action: @escaping () -> Void,
                                 @ViewBuilder label: () -> L) -> some View {
        Button(action: action, label: label)
            .buttonStyle(CompactToolbarButtonStyle(focused: focus == item))
            .focused($focus, equals: item)
            .help(help)
    }
}

/// Text or icon in a capsule: fill for selected, pressed and hover, and a focus ring drawn inside the capsule.
struct CompactToolbarButtonStyle: ButtonStyle {
    var selected = false
    var focused = false
    var padding: CGFloat = 7

    func makeBody(configuration: Configuration) -> some View {
        Pill(configuration: configuration, selected: selected, focused: focused, padding: padding)
    }

    private struct Pill: View {
        let configuration: Configuration
        let selected: Bool
        let focused: Bool
        let padding: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        private var fill: Double {
            if !isEnabled { return 0 }
            if configuration.isPressed { return 0.24 }
            return selected ? 0.18 : hovering ? 0.1 : 0
        }

        var body: some View {
            configuration.label
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .opacity(isEnabled ? 1 : 0.35)
                .padding(.horizontal, padding)
                .frame(height: 20)
                .background(Color.white.opacity(fill), in: Capsule())
                .overlay { if focused { Capsule().strokeBorder(Theme.accent, lineWidth: 1.5) } }
                .contentShape(Capsule())
                .onHover { hovering = $0 }
        }
    }
}
