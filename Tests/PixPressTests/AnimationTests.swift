import PixCodecs
import PixWorkflow
import XCTest
@testable import PixPress

/// Animated files from disk to disk, read back with ImageIO.
final class AnimationTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("PixPressAnim-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    /// A square moving over a transparent background: each frame also has to make old pixels transparent again.
    private static func frame(_ i: Int) -> RGBAImage {
        let w = 60, h = 40
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for y in 5..<20 { for x in (i * 8)..<(i * 8 + 15) {
            let p = (y * w + x) * 4
            px[p] = 255; px[p + 1] = UInt8(i * 50); px[p + 3] = 255
        } }
        return RGBAImage(width: w, height: h, pixels: px)
    }

    private static func encoded(_ codec: ImageCodec, plays: Int = 3) throws -> Data {
        var encoder = EncoderSettings.defaults(for: codec)
        if case .webp(var o) = encoder { o.lossless = true; encoder = .webp(o) }
        let animation = AnimatedImage(delays: [50, 70, 200, 50], plays: plays) { { frame($0) } }
        return try Pipeline.run(frame(0), animation: animation, settings: ProcessSettings(encoder: encoder)).data
    }

    func testFramesTimingAndLoopsSurviveARoundTrip() throws {
        for codec in [ImageCodec.gif, .webp] {
            for plays in [0, 1, 3] {
                let back = try XCTUnwrap(FrameReader.animation(in: Self.encoded(codec, plays: plays)), codec.displayName)
                XCTAssertEqual(back.delays, [50, 70, 200, 50], codec.displayName)
                XCTAssertEqual(back.plays, plays, codec.displayName)
                let read = try back.open()
                for i in 0..<4 {
                    let got = try read(i), want = Self.frame(i)
                    XCTAssertEqual(got.width, 60)
                    XCTAssertEqual(got.height, 40)
                    for p in stride(from: 0, to: want.pixels.count, by: 4) where got.pixels.count == want.pixels.count {
                        let same = got.pixels[p + 3] == want.pixels[p + 3]
                            && (want.pixels[p + 3] == 0 || (0..<3).allSatisfy {
                                abs(Int(got.pixels[p + $0]) - Int(want.pixels[p + $0])) <= 2 })
                        if !same { XCTFail("\(codec.displayName) frame \(i) differs at pixel \(p / 4)"); break }
                    }
                }
            }
        }
    }

    func testStillImagesAreNotAnimations() throws {
        for codec in [ImageCodec.gif, .webp, .oxipng, .mozjpeg] {
            XCTAssertNil(FrameReader.animation(in: try PixCodecs.encode(Self.frame(0), settings: .defaults(for: codec))))
        }
    }

    private func job(_ codec: ImageCodec, replace: Bool) throws -> (BatchModel.Job, URL) {
        let url = folder.appendingPathComponent("anim.gif")
        try Self.encoded(.gif).write(to: url)
        var output = OutputSettings()
        output.destination = .sameFolder
        var job = BatchModel.Job(id: UUID(), url: url, index: 1, settings: .init(encoder: .defaults(for: codec)),
                                 presetName: nil, targetBytes: nil, output: output)
        job.replaceOriginal = replace
        job.trash = { try FileManager.default.removeItem(at: $0) }
        return (job, url)
    }

    func testBatchKeepsTheAnimation() throws {
        let (job, _) = try job(.webp, replace: false)
        guard case .done(let out, _) = BatchModel.process(job) else { return XCTFail("not done") }
        XCTAssertEqual(FrameReader(try Data(contentsOf: out))?.delays.count, 4)
    }

    func testBatchNeverReplacesAnAnimationWithAStill() throws {
        let (still, url) = try job(.mozjpeg, replace: true)
        guard case .failed = BatchModel.process(still) else { return XCTFail("must be refused") }
        XCTAssertEqual(FrameReader(try Data(contentsOf: url))?.delays.count, 4, "the original is untouched")
    }

    @MainActor
    func testEditorPlaysAndExportsTheAnimation() async throws {
        let url = folder.appendingPathComponent("anim.gif")
        try Self.encoded(.gif).write(to: url)
        let model = EditorModel()
        model.codec = .gif
        model.open(url)
        try await Fixture.wait { model.result != nil && !model.isEncoding }
        XCTAssertEqual(model.frameCount, 4)
        XCTAssertEqual(model.result?.player?.delays.count, 4)
        try await Fixture.wait { model.frameIndex > 0 && model.playedFrame != nil && model.originalFrame != nil }

        model.codec = .mozjpeg
        try await Fixture.wait { model.result?.settings.encoder.codec == .mozjpeg }
        XCTAssertNil(model.result?.player)
        XCTAssertNil(model.playedFrame, "a still format shows its one picture")
    }
}
