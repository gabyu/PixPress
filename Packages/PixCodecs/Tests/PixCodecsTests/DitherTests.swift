import CoreGraphics
import Foundation
import ImageIO
import CPixCodecs
import XCTest
@testable import PixCodecs

final class DitherTests: XCTestCase {
    // MARK: Helpers

    /// Left third black, middle third flat grey 128, right third white.
    func bandsImage(width: Int = 96, height: Int = 48) -> RGBAImage {
        var px = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let v: UInt8 = x < width / 3 ? 0 : (x < 2 * width / 3 ? 128 : 255)
                let i = (y * width + x) * 4
                px[i] = v; px[i + 1] = v; px[i + 2] = v; px[i + 3] = 255
            }
        }
        return RGBAImage(width: width, height: height, pixels: px)
    }

    func gradientImage(width: Int = 96, height: Int = 64) -> RGBAImage {
        var px = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                px[i] = UInt8(x * 255 / (width - 1))
                px[i + 1] = UInt8(y * 255 / (height - 1))
                px[i + 2] = UInt8((x + y) * 255 / (width + height - 2))
            }
        }
        return RGBAImage(width: width, height: height, pixels: px)
    }

    func options(_ mode: DitherMode, colors: Int = 16) -> PaletteOptions {
        var o = PaletteOptions()
        o.mode = mode
        o.colors = colors
        return o
    }

    func distinctColors(_ image: RGBAImage) -> Set<UInt32> {
        var set = Set<UInt32>()
        let p = image.pixels
        for i in stride(from: 0, to: p.count, by: 4) {
            set.insert(UInt32(p[i]) << 24 | UInt32(p[i + 1]) << 16 | UInt32(p[i + 2]) << 8 | UInt32(p[i + 3]))
        }
        return set
    }

    func mean(of image: RGBAImage, channel: Int, xRange: Range<Int>) -> Double {
        var sum = 0.0, n = 0.0
        for y in 0..<image.height {
            for x in xRange {
                sum += Double(image.pixels[(y * image.width + x) * 4 + channel]); n += 1
            }
        }
        return sum / n
    }

    // MARK: Every mode

    func testEveryModeStaysWithinItsColorBudget() throws {
        let image = gradientImage()
        for mode in DitherMode.allCases {
            let o = options(mode, colors: 16)
            let out = try PixCodecs.reducePalette(image, options: o)
            XCTAssertEqual(out.width, image.width)
            XCTAssertEqual(out.height, image.height)
            let budget = mode == .latticeBoltzmann ? o.latticeLevels * o.latticeLevels * o.latticeLevels : 16
            XCTAssertLessThanOrEqual(distinctColors(out).count, budget, mode.displayName)
        }
    }

    func testModesProduceDifferentPatterns() throws {
        let image = gradientImage()
        var outputs: [DitherMode: [UInt8]] = [:]
        for mode in DitherMode.allCases where mode != .latticeBoltzmann {
            outputs[mode] = try PixCodecs.reducePalette(image, options: options(mode, colors: 4)).pixels
        }
        let modes = Array(outputs.keys)
        for (i, a) in modes.enumerated() {
            for b in modes[(i + 1)...] {
                XCTAssertNotEqual(outputs[a], outputs[b], "\(a.displayName) and \(b.displayName) gave the same pixels")
            }
        }
    }

    func testResultsAreDeterministic() throws {
        let image = gradientImage()
        for mode in DitherMode.allCases {
            var o = options(mode, colors: 8)
            o.iterations = 20
            let a = try PixCodecs.reducePalette(image, options: o)
            let b = try PixCodecs.reducePalette(image, options: o)
            XCTAssertEqual(a, b, "\(mode.displayName) must not flicker between live previews")
        }
    }

    func testTinyImagesAndStripsDoNotCrash() throws {
        let one = RGBAImage(width: 1, height: 1, pixels: [200, 100, 50, 255])
        let strip = RGBAImage(width: 40, height: 1, pixels: (0..<40).flatMap { [UInt8($0 * 6), 90, 30, 255] })
        let column = RGBAImage(width: 1, height: 40, pixels: (0..<40).flatMap { [UInt8($0 * 6), 90, 30, 255] })
        for mode in DitherMode.allCases {
            for image in [one, strip, column] {
                var o = options(mode, colors: 4)
                o.iterations = 10
                let out = try PixCodecs.reducePalette(image, options: o)
                XCTAssertEqual(out.pixels.count, image.pixels.count, "\(mode.displayName) \(image.width)×\(image.height)")
            }
        }
    }

    func testTransparentPixelsStayTransparent() throws {
        var image = gradientImage(width: 64, height: 32)
        for y in 0..<32 { for x in 0..<16 { image.pixels[(y * 64 + x) * 4 + 3] = 0 } }
        for mode in DitherMode.allCases {
            var o = options(mode, colors: 16)
            o.iterations = 10
            let out = try PixCodecs.reducePalette(image, options: o)
            for y in 0..<32 {
                XCTAssertLessThan(out.pixels[(y * 64 + 4) * 4 + 3], 40, "\(mode.displayName) lost transparency")
                XCTAssertGreaterThan(out.pixels[(y * 64 + 48) * 4 + 3], 215, "\(mode.displayName) faded opaque pixels")
            }
        }
    }

    // MARK: Tone preservation

    func testDitheringKeepsTheAverageToneOfAFlatGrey() throws {
        let image = bandsImage()
        let grey = 33..<63  // inside the middle band, away from the edges where error leaks
        let modes: [DitherMode] = [.floydSteinberg, .stucki, .atkinson, .bayer2, .bayer4, .bayer8, .random]
        for mode in modes {
            let out = try PixCodecs.reducePalette(image, options: options(mode, colors: 2))
            XCTAssertEqual(distinctColors(out).count, 2, mode.displayName)
            let m = mean(of: out, channel: 0, xRange: grey)
            XCTAssertEqual(m, 128, accuracy: 10, "\(mode.displayName) drifted to \(m)")
        }
        // Without dithering the grey snaps to one palette colour, far from 128 on average.
        let flat = try PixCodecs.reducePalette(image, options: options(.none, colors: 2))
        let lo = Double(distinctColors(flat).map { $0 >> 24 }.min()!)
        let hi = Double(distinctColors(flat).map { $0 >> 24 }.max()!)
        let snapped = mean(of: flat, channel: 0, xRange: grey)
        XCTAssertTrue(snapped == lo || snapped == hi, "no dithering should leave a hard edge")
    }

    func testAmountZeroTurnsDiffusionAndOrderedIntoPlainRemapping() throws {
        let image = bandsImage()
        let plain = try PixCodecs.reducePalette(image, options: options(.none, colors: 2))
        for mode in [DitherMode.stucki, .atkinson, .bayer4, .random, .halftone] {
            var o = options(mode, colors: 2)
            o.amount = 0
            XCTAssertEqual(try PixCodecs.reducePalette(image, options: o), plain, mode.displayName)
        }
    }

    func testMoreAmountMeansMoreDitherNoise() throws {
        let image = bandsImage()
        func switches(_ amount: Float) throws -> Int {
            var o = options(.bayer4, colors: 2)
            o.amount = amount
            let out = try PixCodecs.reducePalette(image, options: o)
            var count = 0
            for y in 0..<out.height {
                for x in 33..<62 where out.pixels[(y * out.width + x) * 4] != out.pixels[(y * out.width + x + 1) * 4] { count += 1 }
            }
            return count
        }
        let low = try switches(0.2), high = try switches(1.0)
        XCTAssertGreaterThan(high, low)
    }

    // MARK: Thresholds

    func testBayerMatricesUseEveryRankOnce() {
        for size in [2, 4, 8] {
            var seen = Set<Int>()
            for y in 0..<size {
                for x in 0..<size {
                    let t = PixCodecs.bayerThreshold(size: size, x: x, y: y)
                    XCTAssertGreaterThan(t, 0)
                    XCTAssertLessThan(t, 1)
                    seen.insert(Int((t * Float(size * size) - 0.5).rounded()))
                    XCTAssertEqual(t, PixCodecs.bayerThreshold(size: size, x: x + size, y: y + size), "tiles")
                }
            }
            XCTAssertEqual(seen, Set(0..<(size * size)), "Bayer \(size)×\(size)")
        }
        XCTAssertEqual(PixCodecs.bayerThreshold(size: 2, x: 0, y: 0), 0.125, accuracy: 1e-6)
        XCTAssertEqual(PixCodecs.bayerThreshold(size: 2, x: 1, y: 0), 0.625, accuracy: 1e-6)
    }

    func testHalftoneThresholdIsPeriodicAndEvenlySpread() {
        let dot: Float = 6
        for (x, y) in [(0, 0), (2, 3), (5, 1)] {
            let t = PixCodecs.halftoneThreshold(x: x, y: y, dotSize: dot, angle: 0)
            XCTAssertEqual(t, PixCodecs.halftoneThreshold(x: x + 6, y: y, dotSize: dot, angle: 0), accuracy: 1e-5)
            XCTAssertEqual(t, PixCodecs.halftoneThreshold(x: x, y: y + 6, dotSize: dot, angle: 0), accuracy: 1e-5)
        }
        // Over a large area every grey level lights its share of the cell.
        var buckets = [Int](repeating: 0, count: 10)
        let n = 240
        for y in 0..<n { for x in 0..<n {
            let t = PixCodecs.halftoneThreshold(x: x, y: y, dotSize: 12, angle: 45)
            buckets[min(9, Int(t * 10))] += 1
        } }
        for b in buckets {
            XCTAssertEqual(Double(b) / Double(n * n), 0.1, accuracy: 0.03)
        }
        // The dot is centred: the smallest thresholds sit in the middle of a cell.
        let centre = PixCodecs.halftoneThreshold(x: 0, y: 0, dotSize: 6, angle: 0)   // cells are centred on 0, 6, 12…
        let corner = PixCodecs.halftoneThreshold(x: 2, y: 2, dotSize: 6, angle: 0)   // half a cell away
        XCTAssertLessThan(centre, 0.1)
        XCTAssertGreaterThan(corner, 0.9)
    }

    func testHalftoneDotSizeNeverGoesBelowThree() throws {
        XCTAssertEqual(PixCodecs.halftoneThreshold(x: 4, y: 7, dotSize: 1, angle: 20),
                       PixCodecs.halftoneThreshold(x: 4, y: 7, dotSize: 3, angle: 20))
        let image = bandsImage()
        var small = options(.halftone, colors: 2); small.dotSize = 1
        var three = options(.halftone, colors: 2); three.dotSize = 3
        XCTAssertEqual(try PixCodecs.reducePalette(image, options: small), try PixCodecs.reducePalette(image, options: three))
    }

    func testBiggerHalftoneDotsMakeCoarserPatterns() throws {
        let image = bandsImage(width: 192, height: 96)
        func runs(_ dot: Int) throws -> Double {
            var o = options(.halftone, colors: 2)
            o.dotSize = dot
            o.angle = 0
            let out = try PixCodecs.reducePalette(image, options: o)
            // Average length of a horizontal run of equal pixels inside the grey band.
            var total = 0.0, count = 0.0
            for y in 0..<out.height {
                var run = 1
                for x in 65..<126 {
                    if out.pixels[(y * out.width + x) * 4] == out.pixels[(y * out.width + x + 1) * 4] { run += 1 }
                    else { total += Double(run); count += 1; run = 1 }
                }
            }
            return total / count
        }
        XCTAssertGreaterThan(try runs(12), try runs(4))
    }

    // MARK: Lattice-Boltzmann

    func testLatticeBoltzmannLevels() {
        var o = PaletteOptions()
        for (colors, levels) in [(2, 2), (7, 2), (8, 2), (26, 2), (27, 3), (64, 4), (216, 6), (256, 6)] {
            o.colors = colors
            XCTAssertEqual(o.latticeLevels, levels, "\(colors) colours")
        }
    }

    func testLatticeBoltzmannTwoLevelsIsBinaryAndKeepsTheMean() throws {
        let image = gradientImage(width: 64, height: 64)
        var o = options(.latticeBoltzmann, colors: 8)
        o.iterations = 120
        let out = try PixCodecs.reducePalette(image, options: o)
        for i in stride(from: 0, to: out.pixels.count, by: 4) {
            for c in 0..<3 { XCTAssertTrue(out.pixels[i + c] == 0 || out.pixels[i + c] == 255) }
            XCTAssertEqual(out.pixels[i + 3], 255)
        }
        XCTAssertLessThanOrEqual(distinctColors(out).count, 8)
        for c in 0..<3 {
            // The scheme preserves grey value: the dithered channel has the input's average.
            XCTAssertEqual(mean(of: out, channel: c, xRange: 0..<64), mean(of: image, channel: c, xRange: 0..<64),
                           accuracy: 2, "channel \(c)")
        }
    }

    func testLatticeBoltzmannMultipleLevelsLandOnTheGrid() throws {
        var o = options(.latticeBoltzmann, colors: 27)   // 3 levels per channel: 0, 128, 255
        o.iterations = 60
        let out = try PixCodecs.reducePalette(gradientImage(width: 48, height: 48), options: o)
        for i in stride(from: 0, to: out.pixels.count, by: 4) {
            for c in 0..<3 { XCTAssertTrue([0, 128, 255].contains(out.pixels[i + c]), "got \(out.pixels[i + c])") }
        }
    }

    func testLatticeBoltzmannKeepsASharpEdge() throws {
        // A black/white step must stay a step: no halo of mid-tone dither next to the edge.
        let out = try PixCodecs.reducePalette(bandsImage(width: 60, height: 30), options: {
            var o = options(.latticeBoltzmann, colors: 8); o.iterations = 80; return o
        }())
        for y in 0..<out.height {
            XCTAssertEqual(out.pixels[(y * 60 + 2) * 4], 0, "deep inside black")
            XCTAssertEqual(out.pixels[(y * 60 + 57) * 4], 255, "deep inside white")
        }
    }

    func testLatticeBoltzmannSpeedOnALargeImage() throws {
        let image = gradientImage(width: 1024, height: 1024)
        var o = options(.latticeBoltzmann, colors: 64)
        o.iterations = 50
        let start = Date()
        _ = try PixCodecs.reducePalette(image, options: o)
        let seconds = Date().timeIntervalSince(start)
        print("LB 1024x1024, 50 iterations, 3 channels: \(String(format: "%.2f", seconds)) s")
        XCTAssertLessThan(seconds, 60, "far too slow for a live preview")
    }

    func testIterationCapStillGivesAValidImage() throws {
        var o = options(.latticeBoltzmann, colors: 8)
        o.iterations = 1
        let out = try PixCodecs.reducePalette(gradientImage(width: 40, height: 40), options: o)
        for i in stride(from: 0, to: out.pixels.count, by: 4) {
            XCTAssertTrue(out.pixels[i] == 0 || out.pixels[i] == 255)
        }
    }

    // MARK: Presets written before dither modes

    func testOldPresetsKeepTheirFloydSteinbergSetting() throws {
        let old = #"{"colors":64,"dither":0.4}"#.data(using: .utf8)!
        let o = try JSONDecoder().decode(PaletteOptions.self, from: old)
        XCTAssertEqual(o.colors, 64)
        XCTAssertEqual(o.mode, .floydSteinberg)
        XCTAssertEqual(o.amount, 0.4, accuracy: 1e-6)
        let off = try JSONDecoder().decode(PaletteOptions.self, from: #"{"colors":16,"dither":0}"#.data(using: .utf8)!)
        XCTAssertEqual(off.mode, DitherMode.none)
    }

    func testNewOptionsRoundTrip() throws {
        var o = PaletteOptions()
        o.mode = .halftone; o.dotSize = 9; o.angle = 15; o.amount = 0.7; o.colors = 5; o.iterations = 33
        let back = try JSONDecoder().decode(PaletteOptions.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back, o)
        let tooSmall = try JSONDecoder().decode(PaletteOptions.self, from: #"{"mode":"halftone","dotSize":1}"#.data(using: .utf8)!)
        XCTAssertEqual(tooSmall.dotSize, 3)
    }

    func testGroupsCoverEveryMode() {
        var seen = Set<DitherMode>()
        for group in DitherMode.Group.allCases { seen.formUnion(DitherMode.modes(in: group)) }
        XCTAssertEqual(seen, Set(DitherMode.allCases))
        XCTAssertEqual(DitherMode.modes(in: .halftone), [.halftone], "halftone is its own group")
    }

    // MARK: Anti-alias (dither at 2x, then scale down)

    func antiAliased(_ o: PaletteOptions) -> PaletteOptions {
        var a = o
        a.antiAlias = true
        return a
    }

    /// Independent reference for the 2x2 averaging: colour weighted by alpha, integer rounding.
    func referenceDownscale(_ big: RGBAImage) -> RGBAImage {
        let w = big.width / 2, h = big.height / 2
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            var a = 0, r = 0, g = 0, b = 0
            for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                let i = ((2 * y + dy) * big.width + 2 * x + dx) * 4
                let alpha = Int(big.pixels[i + 3])
                a += alpha
                r += Int(big.pixels[i]) * alpha; g += Int(big.pixels[i + 1]) * alpha; b += Int(big.pixels[i + 2]) * alpha
            }
            let o = (y * w + x) * 4
            if a == 0 {
                let first = ((2 * y) * big.width + 2 * x) * 4
                out[o] = big.pixels[first]; out[o + 1] = big.pixels[first + 1]; out[o + 2] = big.pixels[first + 2]
            } else {
                out[o] = UInt8((r + a / 2) / a); out[o + 1] = UInt8((g + a / 2) / a); out[o + 2] = UInt8((b + a / 2) / a)
                out[o + 3] = UInt8((a + 2) / 4)
            }
        } }
        return RGBAImage(width: w, height: h, pixels: out)
    }

    /// Average absolute difference between horizontal neighbours in red, over a band of columns.
    func roughness(_ image: RGBAImage, columns: Range<Int>) -> Double {
        var total = 0.0, n = 0.0
        for y in 0..<image.height {
            for x in columns.dropLast() {
                total += abs(Double(image.pixels[(y * image.width + x) * 4]) - Double(image.pixels[(y * image.width + x + 1) * 4]))
                n += 1
            }
        }
        return total / n
    }

    func testAntiAliasIsOffByDefaultAndChangesNothingWhenOff() throws {
        XCTAssertFalse(PaletteOptions().antiAlias)
        let image = gradientImage()
        for mode in DitherMode.allCases where mode != .latticeBoltzmann {
            var explicit = options(mode, colors: 8)
            explicit.antiAlias = false
            XCTAssertEqual(try PixCodecs.reducePalette(image, options: explicit),
                           try PixCodecs.reducePalette(image, options: options(mode, colors: 8)), mode.displayName)
        }
    }

    func testAntiAliasIsExactlyDitherAtDoubleSizeThenAverageDown() throws {
        let image = gradientImage(width: 48, height: 32)
        for mode in DitherMode.allCases {
            var o = options(mode, colors: 8)
            o.iterations = 10
            o.dotSize = 5
            let actual = try PixCodecs.reducePalette(image, options: antiAliased(o))

            let big = try PixCodecs.resize(image, width: 96, height: 64, method: .lanczos3, premultiply: true, linearRGB: true)
            var atDouble = o
            atDouble.dotSize = 10                      // dot size is given in final pixels
            let expected = referenceDownscale(try PixCodecs.reducePalette(big, paletteFrom: image, options: atDouble))
            XCTAssertEqual(actual, expected, "\(mode.displayName) is not 'dither at 2×, then downscale'")
        }
    }

    func testAntiAliasKeepsTheTargetSizeEvenForOddSizesAndStrips() throws {
        for (w, h) in [(33, 21), (1, 1), (40, 1), (1, 25)] {
            let px: [UInt8] = (0..<(w * h)).flatMap { (i: Int) -> [UInt8] in [UInt8((i * 7) % 256), UInt8((i * 13) % 256), 90, 255] }
            let image = RGBAImage(width: w, height: h, pixels: px)
            for mode in DitherMode.allCases {
                var o = options(mode, colors: 6)
                o.iterations = 5
                let out = try PixCodecs.reducePalette(image, options: antiAliased(o))
                XCTAssertEqual(out.width, w, "\(mode.displayName) \(w)×\(h)")
                XCTAssertEqual(out.height, h, "\(mode.displayName) \(w)×\(h)")
            }
        }
    }

    func testAntiAliasTurnsIndexedOutputIntoFullColour() throws {
        let image = gradientImage()
        for mode in DitherMode.allCases {
            var o = options(mode, colors: 8)
            o.iterations = 15
            let indexed = PixCodecs.countColors(try PixCodecs.reducePalette(image, options: o))
            let smooth = PixCodecs.countColors(try PixCodecs.reducePalette(image, options: antiAliased(o)))
            XCTAssertLessThanOrEqual(indexed, 8, mode.displayName)
            XCTAssertGreaterThan(smooth, indexed, "\(mode.displayName): \(indexed) → \(smooth) colours")
            if mode != .none { XCTAssertGreaterThan(smooth, indexed * 3, "\(mode.displayName): \(indexed) → \(smooth)") }
        }
    }

    func testAntiAliasSoftensTheDitherPatternAndKeepsTheTone() throws {
        let image = bandsImage()
        let grey = 33..<63
        for mode in [DitherMode.floydSteinberg, .stucki, .atkinson, .bayer4, .bayer8, .random, .halftone] {
            let plain = try PixCodecs.reducePalette(image, options: options(mode, colors: 2))
            let smooth = try PixCodecs.reducePalette(image, options: antiAliased(options(mode, colors: 2)))
            // Halftone's big dots are the intended pattern; averaging only softens their rims, so the
            // pixel-to-pixel roughness test is for the fine-grained modes.
            if mode != .halftone {
                XCTAssertLessThan(roughness(smooth, columns: grey), roughness(plain, columns: grey) * 0.85, mode.displayName)
            }
            XCTAssertEqual(mean(of: smooth, channel: 0, xRange: grey), mean(of: plain, channel: 0, xRange: grey),
                           accuracy: 6, "\(mode.displayName) tone shifted")
        }
    }

    func testHalftoneDotSizeStaysInFinalPixelsWhenAntiAliased() throws {
        let image = bandsImage(width: 192, height: 96)
        var o = options(.halftone, colors: 2)
        o.dotSize = 6
        o.angle = 0
        let out = try PixCodecs.reducePalette(image, options: antiAliased(o))
        // Inside the flat grey band the dot pattern repeats every `dotSize` final pixels, both ways.
        var distinct = Set<UInt8>()
        for y in 8..<40 { for x in 80..<110 {
            let a = out.pixels[(y * out.width + x) * 4]
            XCTAssertEqual(a, out.pixels[(y * out.width + x + 6) * 4], "x period at \(x),\(y)")
            XCTAssertEqual(a, out.pixels[((y + 6) * out.width + x) * 4], "y period at \(x),\(y)")
            distinct.insert(a)
        } }
        XCTAssertGreaterThan(distinct.count, 2, "dots are anti-aliased into more tones than the two palette colours")
    }

    func testTransparentPixelsNeverTintTheVisibleColour() throws {
        // Left half opaque red; right half invisible with black hidden in its RGB.
        let w = 32, h = 16
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h { for x in 0..<(w / 2) {
            let i = (y * w + x) * 4
            px[i] = 255; px[i + 3] = 255
        } }
        let image = RGBAImage(width: w, height: h, pixels: px)
        for mode in DitherMode.allCases {
            var o = options(mode, colors: 8)
            o.iterations = 10
            let out = try PixCodecs.reducePalette(image, options: antiAliased(o))
            for y in 0..<h { for x in 0..<w {
                let i = (y * w + x) * 4
                guard out.pixels[i + 3] > 20 else { continue }
                XCTAssertGreaterThan(out.pixels[i], 235, "\(mode.displayName) darkened the edge at x=\(x)")
                XCTAssertLessThan(out.pixels[i + 1], 25, mode.displayName)
                XCTAssertLessThan(out.pixels[i + 2], 25, mode.displayName)
            } }
        }
    }

    func testCrispContentWithoutDitheringIsLeftAlone() throws {
        // Supersampling adds nothing where there is no dither pattern: a hard diagonal edge stays hard,
        // solid areas stay solid, and no partial coverage or new colours appear.
        let w = 40, h = 40
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h { for x in 0..<w where x + y < 38 {
            let i = (y * w + x) * 4
            px[i] = 40; px[i + 1] = 90; px[i + 2] = 200; px[i + 3] = 255
        } }
        let image = RGBAImage(width: w, height: h, pixels: px)
        let plain = try PixCodecs.reducePalette(image, options: options(.none, colors: 4))
        let smooth = try PixCodecs.reducePalette(image, options: antiAliased(options(.none, colors: 4)))
        XCTAssertEqual(smooth, plain)
        XCTAssertEqual(smooth.pixels[(2 * w + 2) * 4 + 3], 255)
        XCTAssertEqual(smooth.pixels[(38 * w + 38) * 4 + 3], 0)
    }

    func testDitheredTransparencyBecomesSmoothCoverage() throws {
        // A horizontal fade from clear to opaque, dithered between a few alpha levels.
        let w = 64, h = 8
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            px[i] = 200; px[i + 1] = 50; px[i + 2] = 50; px[i + 3] = UInt8(x * 255 / (w - 1))
        } }
        let image = RGBAImage(width: w, height: h, pixels: px)
        func alphas(_ o: PaletteOptions) throws -> Set<UInt8> {
            let out = try PixCodecs.reducePalette(image, options: o)
            return Set(stride(from: 3, to: out.pixels.count, by: 4).map { out.pixels[$0] })
        }
        let plain = try alphas(options(.bayer4, colors: 4))
        let smooth = try alphas(antiAliased(options(.bayer4, colors: 4)))
        XCTAssertLessThanOrEqual(plain.count, 4)
        XCTAssertGreaterThan(smooth.count, plain.count + 2, "alpha becomes a smooth ramp, not a few dithered steps")
    }

    func testBoxDownscaleMatchesTheReference() throws {
        // Varied colours and alphas, including fully transparent blocks.
        let w = 10, h = 6
        let px = (0..<(w * h)).flatMap { i -> [UInt8] in
            [UInt8((i * 37) % 256), UInt8((i * 91) % 256), UInt8((i * 11) % 256), [0, 255, 128, 64, 255, 0][i % 6]]
        }
        let big = RGBAImage(width: w, height: h, pixels: px)
        var out = [UInt8](repeating: 0, count: (w / 2) * (h / 2) * 4)
        let rc = big.pixels.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                pix_box_downscale2(src.baseAddress, Int32(w / 2), Int32(h / 2), dst.baseAddress)
            }
        }
        XCTAssertEqual(rc, 0)
        XCTAssertEqual(out, referenceDownscale(big).pixels)
    }

    func testCountColorsIgnoresTransparentPixels() {
        var px = [UInt8](repeating: 0, count: 8 * 4)
        let colours: [[UInt8]] = [[10, 20, 30, 255], [10, 20, 30, 255], [200, 0, 0, 255], [0, 200, 0, 128],
                                  [99, 99, 99, 0], [1, 2, 3, 0], [200, 0, 0, 255], [0, 0, 255, 255]]
        for (i, c) in colours.enumerated() { px.replaceSubrange(i * 4..<i * 4 + 4, with: c) }
        XCTAssertEqual(PixCodecs.countColors(RGBAImage(width: 8, height: 1, pixels: px)), 4)
    }

    func testAntiAliasSettingRoundTripsAndOldFilesLoadWithItOff() throws {
        var o = PaletteOptions()
        o.antiAlias = true
        let back = try JSONDecoder().decode(PaletteOptions.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back, o)
        for old in [#"{"colors":64,"dither":0.4}"#, #"{"colors":16,"mode":"stucki","amount":0.5}"#] {
            XCTAssertFalse(try JSONDecoder().decode(PaletteOptions.self, from: old.data(using: .utf8)!).antiAlias, old)
        }
        // The blur version briefly wrote a `smoothing` key: it is ignored, the switch is kept.
        let blur = try JSONDecoder().decode(PaletteOptions.self,
                                            from: #"{"colors":16,"mode":"bayer4","antiAlias":true,"smoothing":2.5}"#.data(using: .utf8)!)
        XCTAssertTrue(blur.antiAlias)
        XCTAssertFalse(String(data: try JSONEncoder().encode(blur), encoding: .utf8)!.contains("smoothing"))
    }

    // MARK: Sample sheet for looking at the results

    func testWriteSampleSheet() throws {
        var image = gradientImage(width: 192, height: 128)
        var colors = 4
        // PIXPRESS_SAMPLE=/path/to/photo.jpg makes the sheet use a real picture (scaled to 192 px wide).
        if let path = ProcessInfo.processInfo.environment["PIXPRESS_SAMPLE"],
           let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
           let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceThumbnailMaxPixelSize: 192,
               kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) {
            let w = cg.width, h = cg.height
            var px = [UInt8](repeating: 0, count: w * h * 4)
            let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            image = RGBAImage(width: w, height: h, pixels: px)
            colors = Int(ProcessInfo.processInfo.environment["PIXPRESS_COLORS"] ?? "") ?? 16
        }
        var tiles: [(String, RGBAImage)] = [("original", image)]
        for mode in DitherMode.allCases {
            var o = options(mode, colors: colors)
            o.iterations = mode == .latticeBoltzmann ? 600 : 60
            o.dotSize = 6
            tiles.append((mode.displayName, try PixCodecs.reducePalette(image, options: o)))
        }
        let cols = 4, w = image.width, h = image.height
        let rows = (tiles.count + cols - 1) / cols
        var sheet = [UInt8](repeating: 30, count: cols * w * rows * h * 4)
        for (n, tile) in tiles.enumerated() {
            let ox = (n % cols) * w, oy = (n / cols) * h
            for y in 0..<h { for x in 0..<w {
                let s = (y * w + x) * 4, d = ((oy + y) * cols * w + ox + x) * 4
                for c in 0..<4 { sheet[d + c] = tile.1.pixels[s + c] }
            } }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pixpress-dither-sheet.png")
        let provider = CGDataProvider(data: Data(sheet) as CFData)!
        let cg = CGImage(width: cols * w, height: rows * h, bitsPerComponent: 8, bitsPerPixel: 32,
                         bytesPerRow: cols * w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider,
                         decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        print("SHEET \(url.path)")
    }
}
