import PixCodecs
import SwiftUI

/// Placeholder window for step 1: lists the linked codecs and proves each one
/// works by encoding (and decoding back) a small test image.
struct CodecStatusView: View {
    @State private var results: [ImageCodec: CodecSelfTest] = [:]
    @State private var running = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Theme.hairline)
            ScrollView {
                VStack(spacing: 1) {
                    ForEach(ImageCodec.allCases) { codec in
                        CodecRow(codec: codec, result: results[codec])
                    }
                    PaletteRow()
                }
                .background(Theme.hairline)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .padding(20)
            }
        }
        .background(Theme.canvas)
        .task { await runSelfTests() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("PixPress")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("Codec engine check")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Button {
                Task { await runSelfTests() }
            } label: {
                Label(running ? "Testing…" : "Run again", systemImage: "arrow.clockwise")
            }
            .disabled(running)
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
        }
        .padding(.horizontal, 20)
        .padding(.top, 28)
        .padding(.bottom, 16)
    }

    private func runSelfTests() async {
        running = true
        results = [:]
        for codec in ImageCodec.allCases {
            let result = await Task.detached(priority: .userInitiated) {
                PixCodecs.selfTest(codec)
            }.value
            results[codec] = result
        }
        running = false
    }
}

private struct CodecRow: View {
    let codec: ImageCodec
    let result: CodecSelfTest?

    var body: some View {
        HStack(spacing: 14) {
            Text(codec.fileExtension.uppercased())
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.accent)
                .frame(width: 44, height: 24)
                .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 2) {
                Text(codec.displayName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text(codec.libraryVersion)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            status
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    @ViewBuilder private var status: some View {
        if let result {
            if result.passed {
                HStack(spacing: 6) {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(result.encodedBytes ?? 0), countStyle: .file))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok)
                }
            } else {
                HStack(spacing: 6) {
                    Text(result.error ?? "Round trip failed")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.fail)
                    Image(systemName: "xmark.octagon.fill").foregroundStyle(Theme.fail)
                }
            }
        } else {
            ProgressView().controlSize(.small)
        }
    }
}

private struct PaletteRow: View {
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "paintpalette")
                .foregroundStyle(Theme.accent)
                .frame(width: 44, height: 24)
                .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 2) {
                Text("Reduce palette")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text("libimagequant \(PixCodecs.imagequantVersion)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }
}
