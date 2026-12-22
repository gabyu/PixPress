import PixCodecs
import SwiftUI
import UniformTypeIdentifiers

/// The main window: compare canvas on the left, inspector on the right, status bar below.
struct EditorView: View {
    @Bindable var model: EditorModel
    @Bindable var presets: PresetStore
    @State private var dropTargeted = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ZStack {
                    if let image = model.displayImage {
                        CompareCanvas(model: model, image: image)
                    } else if model.isLoading {
                        VStack(spacing: 10) {
                            ProgressView().controlSize(.regular)
                            Text("Opening…").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                        }
                    } else {
                        EmptyState(open: model.showOpenPanel)
                    }
                    if dropTargeted {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                            .padding(10)
                            .allowsHitTesting(false)
                    }
                }
                .dropDestination(for: URL.self) { urls, _ in
                    guard let url = urls.first else { return false }
                    model.open(url)
                    return true
                } isTargeted: { dropTargeted = $0 }

                StatusBar(info: model.originalInfo, model: model.inspected)
            }
            Rectangle().fill(Color.black.opacity(0.6)).frame(width: 1)
            VStack(spacing: 0) {
                CompareBar(model: model)
                InspectorView(model: model.inspected, presets: presets)
                    .id(ObjectIdentifier(model.inspected))  // no half-typed value carries over to the other side
                ExportButton(title: exportTitle, action: model.inspected.export)
                    .disabled(model.inspected.result == nil)
            }
            .frame(width: 300)
        }
        .background(Theme.canvas)
        .toolbar { toolbar }
        .navigationTitle(model.originalInfo?.name ?? "PixPress")
        .alert("Something went wrong", isPresented: Binding(
            get: { model.errorMessage != nil && model.source == nil },
            set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var exportTitle: String {
        guard model.compare != nil else { return "Export" }
        return "Export \(model.editingLeft ? "left" : "right") · \(model.inspected.codec.displayName)"
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button(action: model.showOpenPanel) {
                Label("Open", systemImage: "photo.badge.plus")
            }
            .help("Open an image (⌘O)")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            ZoomReadout(text: model.displayPercentText)
            ZoomControls(model: model)
                .disabled(model.displayImage == nil)
        }
    }
}

private struct EmptyState: View {
    let open: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Theme.textSecondary)
            Text("Drop an image here")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text("JPEG, PNG, WebP, AVIF, JPEG XL, HEIC, TIFF, GIF, QOI")
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
            Button("Open Image…", action: open)
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The app's main action: fills the bottom of the inspector column, as tall as a collapsed section row.
struct ExportButton: View {
    var title = "Export"
    let action: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) { Label(title, systemImage: "square.and.arrow.down") }
            .buttonStyle(ExportButtonStyle(focused: focused))
            .focused($focused)
            .focusEffectDisabled()  // drawn inside by the style; the system ring would be cut by the window edge
            .help("Save to the output folder (⌘S). Export As… is ⇧⌘S.")
    }
}

private struct ExportButtonStyle: ButtonStyle {
    let focused: Bool

    func makeBody(configuration: Configuration) -> some View { Bar(configuration: configuration, focused: focused) }

    private struct Bar: View {
        let configuration: Configuration
        let focused: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isEnabled ? Color.white : Theme.textSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: Theme.rowHeight)
                .background(isEnabled ? Theme.accent : Theme.panelRaised)
                .brightness(!isEnabled ? 0 : configuration.isPressed ? -0.1 : hovering ? 0.05 : 0)
                .overlay { if focused { Rectangle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5) } }
                .overlay(alignment: .top) { Rectangle().fill(Color.black.opacity(0.6)).frame(height: 1) }
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

private struct StatusBar: View {
    let info: OriginalInfo?
    @Bindable var model: EditorModel

    var body: some View {
        HStack(spacing: 10) {
            if let info {
                Text("\(info.formatName) · \(info.width)×\(info.height) · \(Format.bytes(info.fileSize))")
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                if let message = model.exportMessage {
                    Button {
                        model.revealLastExport()
                    } label: {
                        Label(message, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Theme.ok)
                    }
                    .buttonStyle(.plain)
                    .help("Reveal in Finder")
                    .task(id: message) {
                        try? await Task.sleep(for: .seconds(6))
                        if model.exportMessage == message { model.exportMessage = nil }
                    }
                }
                if model.isEncoding {
                    ProgressView().controlSize(.mini)
                    Text("Encoding…").foregroundStyle(Theme.textSecondary)
                } else if let error = model.errorMessage {
                    Text(error).foregroundStyle(Theme.fail).lineLimit(1)
                }
                if let result = model.result {
                    Text("\(result.width)×\(result.height) · \(Format.bytes(result.data.count)) · \(Format.milliseconds(result.duration))")
                        .foregroundStyle(Theme.textSecondary)
                    SavingsBadge(original: info.fileSize, encoded: result.data.count)
                }
            } else {
                Text("No image open").foregroundStyle(Theme.textSecondary)
                Spacer()
            }
        }
        .font(.system(size: 11.5))
        .monospacedDigit()
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Color.black.opacity(0.6)).frame(height: 1) }
    }
}

private struct SavingsBadge: View {
    let original: Int
    let encoded: Int

    var body: some View {
        let change = original > 0 ? Double(encoded - original) / Double(original) : 0
        let smaller = change < 0
        Text(smaller ? "−\(Int((-change * 100).rounded()))%" : "+\(Int((change * 100).rounded()))%")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(smaller ? Theme.ok : Theme.fail)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background((smaller ? Theme.ok : Theme.fail).opacity(0.14), in: Capsule())
    }
}
