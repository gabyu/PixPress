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

                StatusBar(model: model)
            }
            Rectangle().fill(Color.black.opacity(0.6)).frame(width: 1)
            InspectorView(model: model, presets: presets)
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

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button(action: model.showOpenPanel) {
                Label("Open", systemImage: "photo.badge.plus")
            }
            .help("Open an image (⌘O)")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Text("\(model.displayPercent)%")
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
                .frame(minWidth: 40, alignment: .trailing)
            ControlGroup {
                Button { model.zoom(by: 1 / 1.25) } label: { Label("Zoom out", systemImage: "minus.magnifyingglass") }
                Button { model.zoomToFit() } label: { Text("Fit") }
                    .help("Fit to window (⌘0)")
                Button { model.zoomToActualSize() } label: { Text("1:1") }
                    .help("Actual size: one image pixel per screen pixel (⌘1)")
                Button { model.zoom(by: 1.25) } label: { Label("Zoom in", systemImage: "plus.magnifyingglass") }
            }
            .disabled(model.displayImage == nil)
            Button(action: model.export) {
                Label("Export", systemImage: "square.and.arrow.down")
            }
            .help("Save to the output folder (⌘S). Export As… is ⇧⌘S.")
            .disabled(model.result == nil)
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

private struct StatusBar: View {
    @Bindable var model: EditorModel

    var body: some View {
        HStack(spacing: 10) {
            if let info = model.originalInfo {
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
