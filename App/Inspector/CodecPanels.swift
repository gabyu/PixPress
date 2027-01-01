import AppKit
import PixCodecs
import struct PixCodecs.RGBColor  // AppKit brings in QuickDraw's RGBColor too
import SwiftUI

// Option panels for each encoder. Labels, grouping and ranges follow Squoosh's UI
// (src/features/encoders/*/client/index.tsx) so the two apps feel the same.

struct MozJPEGPanel: View {
    @Binding var o: MozJPEGOptions

    private static let quantTables: [(Int, String)] = [
        (0, "JPEG Annex K"), (1, "Flat"), (2, "MSSIM-tuned Kodak"), (3, "ImageMagick"),
        (4, "PSNR-HVS-M-tuned Kodak"), (5, "Klein et al"), (6, "Watson et al"),
        (7, "Ahumada et al"), (8, "Peterson et al"),
    ]

    var body: some View {
        SliderRow(title: "Quality", value: $o.quality.double, range: 0...100)
        PickerRow(title: "Channels", selection: $o.colorSpace, options: [
            (.ycbcr, "YCbCr"), (.rgb, "RGB"), (.grayscale, "Grayscale"),
        ])
        AdvancedGroup {
            ToggleRow(title: "Pointless spec compliance", isOn: $o.baseline,
                      help: "Baseline JPEG: forces 8-bit quantization tables and turns off progressive.")
            if !o.baseline {
                ToggleRow(title: "Progressive rendering", isOn: $o.progressive)
            }
            ToggleRow(title: "Arithmetic coding", isOn: $o.arithmetic,
                      help: "Smaller, but many decoders can't read it.")
            if !o.arithmetic {
                ToggleRow(title: "Optimize Huffman table", isOn: $o.optimizeCoding)
            }
            SliderRow(title: "Smoothing", value: $o.smoothing.double, range: 0...100)
            PickerRow(title: "Quantization", selection: $o.quantTable, options: Self.quantTables)
            if o.colorSpace == .ycbcr {
                ToggleRow(title: "Auto subsample chroma", isOn: $o.autoSubsample)
                if !o.autoSubsample {
                    SliderRow(title: "Subsample chroma by", value: $o.chromaSubsample.double, range: 1...4)
                }
                ToggleRow(title: "Separate chroma quality", isOn: $o.separateChromaQuality)
                if o.separateChromaQuality {
                    SliderRow(title: "Chroma quality", value: $o.chromaQuality.double, range: 0...100)
                }
            }
            ToggleRow(title: "Trellis multipass", isOn: $o.trellisMultipass)
            ToggleRow(title: "Optimize zero block runs", isOn: $o.trellisOptZero)
            ToggleRow(title: "Optimize after trellis quantization", isOn: $o.trellisOptTable)
            SliderRow(title: "Trellis quantization passes", value: $o.trellisLoops.double, range: 1...50)
        }
    }
}

struct WebPPanel: View {
    @Binding var o: WebPOptions

    var body: some View {
        ToggleRow(title: "Lossless", isOn: $o.lossless)
        SliderRow(title: "Effort", value: $o.method.double, range: 0...6)
        if o.lossless {
            SliderRow(title: "Lossless compression", value: $o.quality.double, range: 0...100,
                      help: "Higher spends more time for a smaller file.")
            SliderRow(title: "Slight loss", value: Binding(
                get: { Double(100 - o.nearLossless) },
                set: { o.nearLossless = 100 - Int($0.rounded()) }), range: 0...100)
            ToggleRow(title: "Discrete tone image", isOn: Binding(
                get: { o.imageHint == 3 }, set: { o.imageHint = $0 ? 3 : 0 }),
                help: "For graphics with few colours, like screenshots and charts.")
        } else {
            SliderRow(title: "Quality", value: $o.quality.double, range: 0...100, step: 0.1,
                      format: { String(format: "%.1f", $0) })
            AdvancedGroup {
                ToggleRow(title: "Compress alpha", isOn: Binding(
                    get: { o.alphaCompression == 1 }, set: { o.alphaCompression = $0 ? 1 : 0 }))
                SliderRow(title: "Alpha quality", value: $o.alphaQuality.double, range: 0...100)
                PickerRow(title: "Alpha filter quality", selection: $o.alphaFiltering, options: [
                    (0, "None"), (1, "Fast"), (2, "Best"),
                ])
                ToggleRow(title: "Auto adjust filter strength", isOn: $o.autofilter)
                if !o.autofilter {
                    SliderRow(title: "Filter strength", value: $o.filterStrength.double, range: 0...100)
                }
                ToggleRow(title: "Strong filter", isOn: Binding(
                    get: { o.filterType == 1 }, set: { o.filterType = $0 ? 1 : 0 }))
                SliderRow(title: "Filter sharpness", value: Binding(
                    get: { Double(7 - o.filterSharpness) },
                    set: { o.filterSharpness = 7 - Int($0.rounded()) }), range: 0...7)
                ToggleRow(title: "Sharp RGB→YUV conversion", isOn: $o.useSharpYUV)
                SliderRow(title: "Passes", value: $o.pass.double, range: 1...10)
                SliderRow(title: "Spatial noise shaping", value: $o.snsStrength.double, range: 0...100)
                PickerRow(title: "Preprocess", selection: $o.preprocessing, options: [
                    (0, "None"), (1, "Segment smooth"), (2, "Pseudo-random dithering"),
                ])
                SliderRow(title: "Segments", value: $o.segments.double, range: 1...4)
                SliderRow(title: "Partitions", value: $o.partitions.double, range: 0...3)
                ToggleRow(title: "Preserve transparent data", isOn: $o.exact)
            }
        }
    }
}

struct AVIFPanel: View {
    @Binding var o: AVIFOptions

    var body: some View {
        ToggleRow(title: "Lossless", isOn: $o.lossless)
        if !o.lossless {
            SliderRow(title: "Quality", value: $o.quality.double, range: 0...100)
        }
        SliderRow(title: "Effort", value: Binding(
            get: { Double(10 - o.speed) }, set: { o.speed = 10 - Int($0.rounded()) }), range: 0...10,
            help: "Higher is slower and smaller.")
        if !o.lossless {
            AdvancedGroup {
                ToggleRow(title: "Separate alpha quality", isOn: Binding(
                    get: { o.qualityAlpha >= 0 }, set: { o.qualityAlpha = $0 ? o.quality : -1 }))
                if o.qualityAlpha >= 0 {
                    SliderRow(title: "Alpha quality", value: $o.qualityAlpha.double, range: 0...100)
                }
                PickerRow(title: "Subsample chroma", selection: $o.subsample, options: [
                    (.yuv420, "Half (4:2:0)"), (.yuv422, "4:2:2"), (.yuv444, "Full (4:4:4)"),
                    (.yuv400, "Grayscale (4:0:0)"),
                ])
                ToggleRow(title: "Sharp YUV downsampling", isOn: $o.enableSharpYUV)
                SliderRow(title: "Sharpness", value: $o.sharpness.double, range: 0...7)
                SliderRow(title: "Noise synthesis", value: $o.denoiseLevel.double, range: 0...50)
                PickerRow(title: "Tuning", selection: $o.tune, options: [
                    (.auto, "Auto"), (.psnr, "PSNR"), (.ssim, "SSIM"),
                ])
                SliderRow(title: "Log2 of tile rows", value: $o.tileRowsLog2.double, range: 0...6)
                SliderRow(title: "Log2 of tile cols", value: $o.tileColsLog2.double, range: 0...6)
                ToggleRow(title: "Extra chroma compression", isOn: $o.chromaDeltaQ)
            }
        }
    }
}

struct JXLPanel: View {
    @Binding var o: JXLOptions

    private var lossless: Binding<Bool> {
        Binding(get: { o.quality >= 100 }, set: { o.quality = $0 ? 100 : 75 })
    }

    var body: some View {
        ToggleRow(title: "Lossless", isOn: lossless)
        if lossless.wrappedValue {
            ToggleRow(title: "Slight loss", isOn: $o.lossyPalette)
        } else {
            SliderRow(title: "Quality", value: Binding(
                get: { Double(o.quality) }, set: { o.quality = Float(min($0, 99.9)) }),
                range: 0...99.9, step: 0.1, format: { String(format: "%.1f", $0) })
        }
        SliderRow(title: "Effort", value: $o.effort.double, range: 1...9)
        AdvancedGroup {
            ToggleRow(title: "Progressive rendering", isOn: $o.progressive)
            if !lossless.wrappedValue {
                ToggleRow(title: "Auto edge filter", isOn: Binding(
                    get: { o.epf < 0 }, set: { o.epf = $0 ? -1 : 1 }))
                if o.epf >= 0 {
                    SliderRow(title: "Edge preserving filter", value: $o.epf.double, range: 0...3)
                }
                SliderRow(title: "Optimise for decoding speed", value: $o.decodingSpeedTier.double, range: 0...4)
                SliderRow(title: "Noise equivalent to ISO", value: $o.photonNoiseISO.double,
                          range: 0...50_000, step: 100)
                ToggleRow(title: "Alternative lossy mode", isOn: $o.lossyModular)
            }
        }
    }
}

struct WP2Panel: View {
    @Binding var o: WP2Options

    private var lossless: Binding<Bool> {
        Binding(get: { o.quality >= 100 }, set: { o.quality = $0 ? 100 : 75 })
    }

    var body: some View {
        Label("Experimental: files may not open in future WebP v2 versions.", systemImage: "flask")
            .font(.system(size: 11))
            .foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        ToggleRow(title: "Lossless", isOn: lossless)
        if !lossless.wrappedValue {
            SliderRow(title: "Quality", value: Binding(
                get: { Double(o.quality) }, set: { o.quality = Float(min($0, 99.9)) }),
                range: 0...99.9, step: 0.1, format: { String(format: "%.1f", $0) })
            SliderRow(title: "Alpha quality", value: $o.alphaQuality.double, range: 0...100)
        }
        SliderRow(title: "Effort", value: $o.effort.double, range: 0...9)
        AdvancedGroup {
            SliderRow(title: "Passes", value: $o.pass.double, range: 1...10)
            SliderRow(title: "Spatial noise shaping", value: $o.sns.double, range: 0...100)
            PickerRow(title: "Subsample chroma", selection: $o.uvMode, options: [
                (.auto, "Auto"), (.adapt, "Adaptive"), (.yuv420, "Half (4:2:0)"), (.yuv444, "Full (4:4:4)"),
            ])
            PickerRow(title: "Color space", selection: $o.colorSpace, options: [
                (.ycocg, "YCoCg"), (.ycbcr, "YCbCr"), (.yiq, "YIQ"),
            ])
            SliderRow(title: "Error diffusion", value: $o.errorDiffusion.double, range: 0...100)
            ToggleRow(title: "Random matrix", isOn: $o.useRandomMatrix)
        }
    }
}

struct OxiPNGPanel: View {
    @Binding var o: OxiPNGOptions

    var body: some View {
        SliderRow(title: "Effort", value: $o.level.double, range: 0...6,
                  help: "Higher tries more compression strategies. Lossless at every level.")
        ToggleRow(title: "Interlace", isOn: $o.interlace,
                  help: "Progressive loading, usually a larger file.")
    }
}

struct GIFPanel: View {
    @Binding var o: GIFOptions

    var body: some View {
        ToggleRow(title: "Transparency", isOn: $o.transparency,
                  help: "Off: transparent areas are filled with the background color.")
        HStack {
            Text(o.transparency ? "Edge color" : "Background color")
                .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
            Spacer()
            ColorPicker("", selection: $o.matte.color, supportsOpacity: false).labelsHidden()
        }
        .help("GIF has no partial transparency: soft edges and shadows are blended onto this color. "
              + "Pick the color of the page the image will sit on.")
        if o.transparency {
            SliderRow(title: "Transparent below", value: $o.cutoff.double, range: 1...100,
                      format: { "\(Int($0.rounded()))% opacity" },
                      help: "Lower keeps more of soft shadows, blended onto the edge color.")
        }
        Text("GIF holds 256 colors at most. Use Reduce palette for fewer colors or dithering.")
            .font(.system(size: 11))
            .foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension Binding where Value == RGBColor {
    var color: Binding<Color> {
        Binding<Color>(
            get: {
                let c = wrappedValue
                return Color(.sRGB, red: Double(c.red) / 255, green: Double(c.green) / 255, blue: Double(c.blue) / 255)
            },
            set: { new in
                guard let c = NSColor(new).usingColorSpace(.sRGB) else { return }
                func byte(_ v: CGFloat) -> UInt8 { UInt8((Swift.min(Swift.max(v, 0), 1) * 255).rounded()) }
                wrappedValue = RGBColor(red: byte(c.redComponent), green: byte(c.greenComponent), blue: byte(c.blueComponent))
            })
    }
}

struct QOIPanel: View {
    var body: some View {
        Text("QOI is lossless and has no settings.")
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.textSecondary)
    }
}
