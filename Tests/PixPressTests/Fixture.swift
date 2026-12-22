import PixCodecs
import XCTest
@testable import PixPress

@MainActor
enum Fixture {
    static func wait(_ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(20)
        while !condition() {
            if Date() > end { return XCTFail("timed out") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// A gradient PNG in the temporary folder; the caller deletes it.
    static func imageFile(width w: Int = 480, height h: Int = 320) throws -> URL {
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            px[i] = UInt8(x * 255 / w); px[i + 1] = UInt8(y * 255 / h); px[i + 2] = UInt8((x ^ y) & 255)
        } }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pixpress-\(UUID().uuidString).png")
        try PixCodecs.encode(RGBAImage(width: w, height: h, pixels: px), settings: .oxipng(.init())).write(to: url)
        return url
    }

    static func openedModel() async throws -> EditorModel {
        let url = try imageFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let model = EditorModel()
        model.open(url)
        try await wait { model.result != nil && !model.isEncoding }
        return model
    }
}
