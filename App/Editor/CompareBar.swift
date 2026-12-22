import SwiftUI

/// Top of the inspector column: turns the two-version comparison on, then picks the side to edit.
struct CompareBar: View {
    @Bindable var model: EditorModel
    @FocusState private var focus: Bool?

    var body: some View {
        InspectorSection(title: "Compare two versions", isEnabled: Binding(
            get: { model.compare != nil }, set: { model.setComparing($0) })) {
            if let left = model.compare {
                HStack(spacing: 6) {
                    HStack(spacing: 2) {
                        side("Left · \(left.codec.displayName)", isLeft: true)
                        side("Right · \(model.codec.displayName)", isLeft: false)
                    }
                    .padding(2)
                    .background(Color.black.opacity(0.25), in: Capsule())
                    Spacer(minLength: 0)
                    Button(action: model.copyToOtherSide) {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityLabel("Copy settings to the other side")
                    .help("Copy these settings to the \(model.editingLeft ? "right" : "left") side")
                }
            }
        }
    }

    private func side(_ title: String, isLeft: Bool) -> some View {
        Button(title) { model.editingLeft = isLeft }
            .buttonStyle(CompactToolbarButtonStyle(selected: model.editingLeft == isLeft, focused: focus == isLeft,
                                                   padding: 8))
            .focused($focus, equals: isLeft)
            .focusEffectDisabled()
            .lineLimit(1)
            .accessibilityAddTraits(model.editingLeft == isLeft ? .isSelected : [])
    }

    /// "WebP · 120 KB · −45%"
    static func summary(_ side: EditorModel, original: OriginalInfo?) -> String {
        var parts = [side.codec.displayName]
        if let bytes = side.result?.data.count {
            parts.append(Format.bytes(bytes))
            if let size = original?.fileSize, size > 0 {
                let change = Int((Double(bytes - size) / Double(size) * 100).rounded())
                parts.append(change > 0 ? "+\(change)%" : "−\(-change)%")
            }
        }
        return parts.joined(separator: " · ")
    }
}
