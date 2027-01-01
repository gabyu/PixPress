import AppKit
import PixCodecs
import SwiftUI

/// Side-by-side split view: the original (or a second version, when comparing two) on the left,
/// the encoded result on the right, one shared zoom and pan, and a draggable divider.
struct CompareCanvas: View {
    @Bindable var model: EditorModel
    let image: DisplayImage

    @State private var panStart: CGSize?
    @State private var movingSplit = false
    @State private var overDivider = false  // a Bool, so mouse moves do not redraw the canvas
    @State private var pinchStart: CGFloat?
    @State private var scrollMonitor: Any?

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let shown = CGSize(width: CGFloat(image.width) * model.zoom,
                               height: CGFloat(image.height) * model.zoom)
            let center = CGPoint(x: size.width / 2 + model.offset.width,
                                 y: size.height / 2 + model.offset.height)
            let splitX = (size.width * model.split).rounded()
            let imageRect = CGRect(x: center.x - shown.width / 2, y: center.y - shown.height / 2,
                                   width: shown.width, height: shown.height)
            let visible = imageRect.intersection(CGRect(origin: .zero, size: size))

            ZStack(alignment: .topLeading) {
                Theme.canvas

                if !visible.isNull, visible.width > 0, visible.height > 0 {
                    Checkerboard()
                        .frame(width: visible.width, height: visible.height)
                        .position(x: visible.midX, y: visible.midY)
                }

                if let left = model.compare {
                    encodedSide(left, from: 0, to: splitX, shown: shown, center: center, canvas: size)
                } else {
                    imageLayer(model.originalFrame ?? image.cgImage, shown: shown, center: center, canvas: size)
                        .mask(alignment: .leading) { Rectangle().frame(width: splitX) }
                }
                encodedSide(model, from: splitX, to: size.width, shown: shown, center: center, canvas: size)

                SplitHandle()
                    .frame(width: CanvasPointer.handleWidth, height: size.height)
                    .position(x: splitX, y: size.height / 2)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas"))
                            .onChanged {
                                movingSplit = true
                                model.split = min(max($0.location.x / size.width, 0), 1)
                            }
                            .onEnded { _ in movingSplit = false }
                    )

                sideLabels(width: size.width)

                if let count = model.frameCount {
                    PlaybackPill(isPlaying: $model.isPlaying, frame: model.frameIndex, count: count)
                        .position(x: size.width / 2, y: size.height - 26)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .contentShape(Rectangle())
            .coordinateSpace(name: "canvas")
            .gesture(panGesture)
            .simultaneousGesture(magnifyGesture)
            .onContinuousHover { phase in
                if case .active(let location) = phase {
                    overDivider = CanvasPointer.isOverDivider(x: location.x, splitX: splitX)
                    model.pointerInCanvas = true
                    model.pointerLocation = location
                } else {
                    overDivider = false
                    model.pointerInCanvas = false
                    model.pointerLocation = nil
                }
            }
            .canvasPointer(.of(overDivider: overDivider, panning: panStart != nil, movingSplit: movingSplit))
            .onAppear { model.canvasSize = size; fit(in: size) }
            .onChange(of: size) { model.canvasSize = size }
            .onChange(of: model.fitRequest) { fit(in: size) }
        }
        .onAppear(perform: installScrollMonitor)
        .onDisappear(perform: removeScrollMonitor)
    }

    /// One version's preview between two x positions, or the dimmed original while its first encode runs.
    @ViewBuilder
    private func encodedSide(_ side: EditorModel, from x0: CGFloat, to x1: CGFloat,
                             shown: CGSize, center: CGPoint, canvas: CGSize) -> some View {
        let width = max(0, x1 - x0)
        if let preview = side.playedFrame ?? side.result?.preview {
            imageLayer(preview, shown: shown, center: center, canvas: canvas)
                .mask(alignment: .leading) { Rectangle().frame(width: width).offset(x: x0) }
        } else {
            ZStack {
                imageLayer(image.cgImage, shown: shown, center: center, canvas: canvas)
                Color.black.opacity(0.55)
                    .frame(width: shown.width, height: shown.height)
                    .position(center)
            }
            .mask(alignment: .leading) { Rectangle().frame(width: width).offset(x: x0) }
            OptimizingBadge()
                .position(x: x0 + width / 2, y: canvas.height / 2)
                .allowsHitTesting(false)
        }
    }

    private func imageLayer(_ image: CGImage, shown: CGSize, center: CGPoint, canvas: CGSize) -> some View {
        ZStack {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(model.zoom * model.pixelScale >= 2 ? .none : .high)
                .frame(width: shown.width, height: shown.height)
                .position(center)
        }
        .frame(width: canvas.width, height: canvas.height)
    }

    private func sideLabels(width: CGFloat) -> some View {
        HStack {
            if let left = model.compare {
                sideButton(left, isLeft: true)
                Spacer()
                sideButton(model, isLeft: false)
            } else {
                Pill(text: "Original")
                Spacer()
                Pill(text: model.codec.displayName, accent: true)
            }
        }
        .padding(12)
        .frame(width: width)
        .allowsHitTesting(model.compare != nil)
    }

    /// While comparing, each label shows its size and picks the side to edit.
    private func sideButton(_ side: EditorModel, isLeft: Bool) -> some View {
        Button { model.editingLeft = isLeft } label: {
            Pill(text: CompareBar.summary(side, original: model.originalInfo), accent: model.editingLeft == isLeft)
        }
        .buttonStyle(.plain)
        .help("Edit the \(isLeft ? "left" : "right") version")
    }

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                if panStart == nil { panStart = model.offset }
                model.offset = CGSize(width: panStart!.width + value.translation.width,
                                      height: panStart!.height + value.translation.height)
            }
            .onEnded { _ in panStart = nil }
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchStart == nil { pinchStart = model.zoom }
                let wanted = pinchStart! * value.magnification
                model.zoom(by: wanted / model.zoom, anchor: value.startLocation)
            }
            .onEnded { _ in pinchStart = nil }
    }

    private func fit(in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let scale = min(size.width / CGFloat(image.width), size.height / CGFloat(image.height)) * 0.92
        model.zoom = min(scale, 1)
        model.offset = .zero
    }

    /// Scroll to pan, ⌘ or ⌥ + scroll to zoom toward the pointer, while it is over the canvas.
    private func installScrollMonitor() {
        guard scrollMonitor == nil else { return }
        let model = self.model
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard model.pointerInCanvas else { return event }
            let precise = event.hasPreciseScrollingDeltas  // trackpads and Magic Mouse; false for a wheel
            let flags = event.modifierFlags
            switch ScrollIntent.of(precise: precise, command: flags.contains(.command), option: flags.contains(.option)) {
            case .zoom:
                let factor = ScrollIntent.zoomFactor(deltaY: event.scrollingDeltaY, precise: precise)
                model.zoom(by: factor, anchor: model.pointerLocation)
            case .pan:
                model.offset = CGSize(width: model.offset.width + event.scrollingDeltaX,
                                      height: model.offset.height + event.scrollingDeltaY)
            }
            return nil
        }
    }

    private func removeScrollMonitor() {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
    }
}

/// Pointer shape over the canvas. One place decides it for the whole canvas: the divider's own
/// `.onHover` covered the full canvas (`.position` expands a view to its parent), so ←|→ showed everywhere.
enum CanvasPointer: Equatable {
    case grab, grabbing, moveSplit

    static let handleWidth: CGFloat = 24

    static func isOverDivider(x: CGFloat, splitX: CGFloat) -> Bool { abs(x - splitX) <= handleWidth / 2 }

    /// A drag keeps its own pointer, wherever the mouse goes.
    static func of(overDivider: Bool, panning: Bool, movingSplit: Bool) -> CanvasPointer {
        if movingSplit { return .moveSplit }
        if panning { return .grabbing }
        return overDivider ? .moveSplit : .grab
    }

    var cursor: NSCursor {
        switch self {
        case .grab: .openHand
        case .grabbing: .closedHand
        case .moveSplit: .resizeLeftRight
        }
    }

    @available(macOS 15.0, *)
    var style: PointerStyle {
        switch self {
        case .grab: .grabIdle
        case .grabbing: .grabActive
        case .moveSplit: .columnResize
        }
    }
}

private extension View {
    @ViewBuilder func canvasPointer(_ pointer: CanvasPointer) -> some View {
        if #available(macOS 15.0, *) {
            pointerStyle(pointer.style)
        } else {
            onContinuousHover { phase in
                if case .active = phase { pointer.cursor.set() } else { NSCursor.arrow.set() }
            }
            .onChange(of: pointer) { pointer.cursor.set() }
        }
    }
}

/// Play/pause and the frame counter, shown for animated images.
private struct PlaybackPill: View {
    @Binding var isPlaying: Bool
    let frame: Int
    let count: Int

    var body: some View {
        Button { isPlaying.toggle() } label: {
            HStack(spacing: 7) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill").font(.system(size: 10))
                Text("\(frame + 1) / \(count)").font(.system(size: 11, weight: .medium)).monospacedDigit()
            }
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.black.opacity(0.7), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPlaying ? "Pause animation" : "Play animation")
        .help("\(count) frames")
    }
}

private struct OptimizingBadge: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Optimizing…").font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(Theme.textPrimary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.black.opacity(0.7), in: Capsule())
    }
}

private struct SplitHandle: View {
    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color.white.opacity(0.85))
                .frame(width: 1.5)
                .shadow(color: .black.opacity(0.5), radius: 2)
            Circle()
                .fill(Theme.panelRaised)
                .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1.5))
                .overlay(
                    Image(systemName: "arrow.left.and.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.white)
                )
                .frame(width: 26, height: 26)
                .shadow(color: .black.opacity(0.4), radius: 4, y: 1)
        }
        .contentShape(Rectangle())
    }
}

struct Pill: View {
    let text: String
    var accent = false

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(accent ? Theme.accent : Theme.textPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.55), in: Capsule())
    }
}

/// Transparency checkerboard drawn behind the image.
struct Checkerboard: View {
    var square: CGFloat = 8

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.30)))
            let cols = Int(ceil(size.width / square)), rows = Int(ceil(size.height / square))
            var path = Path()
            for row in 0..<rows {
                for col in 0..<cols where (row + col).isMultiple(of: 2) {
                    path.addRect(CGRect(x: CGFloat(col) * square, y: CGFloat(row) * square,
                                        width: square, height: square))
                }
            }
            context.fill(path, with: .color(Color(white: 0.36)))
        }
    }
}

/// What a scroll event does on the canvas: a mouse wheel zooms toward the pointer, a trackpad
/// two-finger scroll pans, and ⌘ or ⌥ with a trackpad scroll zooms. Pinch is handled separately.
enum ScrollIntent {
    case pan, zoom

    static func of(precise: Bool, command: Bool, option: Bool) -> ScrollIntent {
        (!precise || command || option) ? .zoom : .pan
    }

    /// Zoom multiplier for one scroll event. A wheel notch is 15%; trackpad deltas are smooth pixels.
    static func zoomFactor(deltaY: CGFloat, precise: Bool) -> CGFloat {
        if precise { return exp(deltaY * 0.01) }
        return pow(1.15, min(max(deltaY, -6), 6))
    }
}
