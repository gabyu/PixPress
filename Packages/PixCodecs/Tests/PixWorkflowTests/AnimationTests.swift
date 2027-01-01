import PixCodecs
import XCTest
@testable import PixWorkflow

final class AnimationTests: XCTestCase {
    /// A square moving over a transparent background, with a soft (half transparent) column beside it.
    static func frame(_ i: Int, width w: Int = 40, height h: Int = 24) -> RGBAImage {
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for y in 4..<14 {
            for x in (i * 3)..<(i * 3 + 10) {
                let p = (y * w + x) * 4
                px[p] = 200; px[p + 1] = 40; px[p + 3] = x == i * 3 + 9 ? 191 : 255
            }
        }
        return RGBAImage(width: w, height: h, pixels: px)
    }

    private let animation = AnimatedImage(delays: [50, 50, 120, 50], plays: 0) { { AnimationTests.frame($0) } }

    /// Frames in a GIF or WebP file, counted from its structure.
    private func frames(_ data: Data) -> Int {
        let bytes = [UInt8](data)
        let marker: [UInt8] = bytes.starts(with: Array("RIFF".utf8)) ? Array("ANMF".utf8) : [0x21, 0xF9, 0x04]
        return bytes.indices.filter { bytes[$0...].starts(with: marker) }.count
    }

    func testAnimationIsKeptOnlyWhereTheFormatAndSettingsAllowIt() throws {
        for codec in ImageCodec.allCases {
            var s = ProcessSettings(encoder: .defaults(for: codec))
            XCTAssertEqual(s.keepsAnimation, codec == .gif || codec == .webp, codec.displayName)
            guard s.keepsAnimation else { continue }
            XCTAssertEqual(frames(try Pipeline.run(Self.frame(0), animation: animation, settings: s).data), 4,
                           codec.displayName)
            s.firstFrameOnly = true
            XCTAssertEqual(try Pipeline.run(Self.frame(0), animation: animation, settings: s).data,
                           try Pipeline.run(Self.frame(0), settings: s).data)
        }
    }

    /// ImageIO calls a frame opaque, black background included, unless a frame up to it sets the transparency flag.
    func testSeeThroughGIFFramesSayTheyAreTransparent() throws {
        let settings = ProcessSettings(encoder: .defaults(for: .gif))
        let data = [UInt8](try Pipeline.run(Self.frame(0), animation: animation, settings: settings).data)
        let controls = data.indices.filter { data[$0...].starts(with: [0x21, 0xF9, 0x04]) }
        XCTAssertEqual(controls.map { data[$0 + 3] & 1 }, [1, 1, 1, 1])
    }

    func testAnimationIsResizedAndFitsATarget() throws {
        var s = ProcessSettings(encoder: .defaults(for: .webp))
        s.resize.enabled = true
        s.resize.mode = .percent
        s.resize.percent = 200
        let full = try Pipeline.run(Self.frame(0), animation: animation, settings: s)
        XCTAssertEqual(full.width, 80)
        XCTAssertEqual(full.height, 48)
        let small = try Pipeline.run(Self.frame(0), animation: animation, settings: s, targetBytes: full.data.count - 20)
        XCTAssertTrue(small.fitsTarget)
        XCTAssertEqual(frames(small.data), 4)
    }

    func testStillAreasAreNotStoredAgain() throws {
        // A dithered photo-like background where nothing moves: later frames must cost next to nothing.
        let still = PixCodecs.testImage(width: 120, height: 90)
        var s = ProcessSettings(encoder: .defaults(for: .gif))
        s.palette.enabled = true
        s.palette.options.colors = 16
        s.palette.options.mode = .floydSteinberg
        let one = try Pipeline.run(still, settings: s).data.count
        let moving = AnimatedImage(delays: Array(repeating: 100, count: 10), plays: 0) { { _ in still } }
        let ten = try Pipeline.run(still, animation: moving, settings: s).data.count
        XCTAssertLessThan(ten, one + 400)
    }

    func testFlattenTransparency() {
        let image = RGBAImage(width: 3, height: 1, pixels: [10, 20, 30, 255, 0, 0, 0, 191, 0, 0, 0, 64])
        var o = GIFOptions()
        o.matte = RGBColor(red: 255, green: 0, blue: 0)
        XCTAssertEqual(PixCodecs.flatten(image, options: o).pixels, [10, 20, 30, 255, 64, 0, 0, 255, 0, 0, 0, 0])
        o.transparency = false
        XCTAssertEqual(PixCodecs.flatten(image, options: o).pixels, [10, 20, 30, 255, 64, 0, 0, 255, 191, 0, 0, 255])
    }

    func testPresetsWithAndWithoutTheNewSettings() throws {
        var gif = GIFOptions()
        gif.transparency = false
        gif.matte = RGBColor(red: 1, green: 2, blue: 3)
        var s = ProcessSettings(encoder: .gif(gif))
        s.firstFrameOnly = true
        XCTAssertEqual(try JSONDecoder().decode(ProcessSettings.self, from: JSONEncoder().encode(s)), s)

        // A preset saved before animations existed.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(ProcessSettings(encoder: .defaults(for: .avif)))) as? [String: Any])
        json["firstFrameOnly"] = nil
        let old = try JSONDecoder().decode(ProcessSettings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old, ProcessSettings(encoder: .defaults(for: .avif)))
    }

    func testCutOffGIFIsIncomplete() throws {
        let data = try Pipeline.run(Self.frame(0), animation: animation,
                                    settings: ProcessSettings(encoder: .defaults(for: .gif))).data
        XCTAssertTrue(FileCompleteness.isComplete(data))
        XCTAssertTrue(FileCompleteness.isComplete(data.dropLast()), "some writers leave out the end marker")
        for cut in [data.count / 4, data.count / 2, data.count * 9 / 10] {
            XCTAssertFalse(FileCompleteness.isComplete(Data(data.prefix(cut))), "\(cut) of \(data.count)")
        }
    }
}
