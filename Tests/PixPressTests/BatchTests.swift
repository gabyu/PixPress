import PixCodecs
import PixWorkflow
import XCTest
@testable import PixPress

/// End-to-end checks of what the batch queue and the editor export do on disk.
final class BatchTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("PixPressTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
        // A JPEG and a PNG made with the codecs themselves.
        let image = PixCodecs.testImage(width: 320, height: 200)
        try PixCodecs.encode(image, settings: .defaults(for: .mozjpeg)).write(to: folder.appendingPathComponent("a.jpg"))
        try PixCodecs.encode(image, settings: .oxipng(.init())).write(to: folder.appendingPathComponent("sub/b.png"))
        try Data("not an image".utf8).write(to: folder.appendingPathComponent("sub/notes.txt"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func job(_ name: String, settings: ProcessSettings, output: OutputSettings, target: Int? = nil) -> BatchModel.Job {
        BatchModel.Job(id: UUID(), url: folder.appendingPathComponent(name), index: 3, settings: settings,
                       presetName: "Web", targetBytes: target, output: output)
    }

    func testProcessWritesIntoSubfolderWithTemplate() throws {
        var settings = ProcessSettings(encoder: .defaults(for: .webp))
        settings.resize.enabled = true
        settings.resize.mode = .fitWithin
        settings.resize.width = 160
        var output = OutputSettings()
        output.destination = .subfolder
        output.template = "{name}-{width}w-{preset}-{n}"

        let status = BatchModel.process(job("a.jpg", settings: settings, output: output))
        guard case .done(let url, let size) = status else { return XCTFail("\(status)") }
        XCTAssertEqual(url.lastPathComponent, "a-160w-Web-003.webp")
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "Optimized")
        XCTAssertGreaterThan(size, 0)
        let decoded = try PixCodecs.decode(Data(contentsOf: url), as: .webp)
        XCTAssertEqual(decoded.width, 160)
        XCTAssertEqual(decoded.height, 100)
    }

    func testConflictPoliciesAndSourceProtection() {
        var output = OutputSettings()
        output.destination = .sameFolder
        output.conflict = .overwrite
        let png = ProcessSettings(encoder: .oxipng(.init()))

        // Same name, same folder, "overwrite": the original must survive under a new name.
        let status = BatchModel.process(job("sub/b.png", settings: png, output: output))
        guard case .done(let url, _) = status else { return XCTFail("\(status)") }
        XCTAssertEqual(url.lastPathComponent, "b 2.png")

        output.conflict = .skip
        let again = BatchModel.process(job("sub/b.png", settings: png, output: output))
        XCTAssertEqual(again, .done(output: folder.appendingPathComponent("sub/b 3.png").standardizedFileURL,
                                    size: (try? Data(contentsOf: folder.appendingPathComponent("sub/b 3.png")).count) ?? -1),
                       "the source file itself is never a 'skip', it gets a new number")
    }

    func testTargetSizeAndFailure() {
        let output = OutputSettings()
        var custom = output
        custom.destination = .customFolder
        custom.customFolderPath = folder.appendingPathComponent("out").path
        let status = BatchModel.process(job("a.jpg", settings: .init(encoder: .defaults(for: .avif)),
                                            output: custom, target: 2_000))
        guard case .done(_, let size) = status else { return XCTFail("\(status)") }
        XCTAssertLessThanOrEqual(size, 2_000)

        let bad = BatchModel.process(job("sub/notes.txt", settings: .init(), output: custom))
        guard case .failed = bad else { return XCTFail("expected failure, got \(bad)") }
    }

    @MainActor
    func testAddExpandsFoldersToImagesOnly() {
        let batch = BatchModel()
        batch.add([folder])
        XCTAssertEqual(Set(batch.items.map(\.name)), ["a.jpg", "b.png"])
        batch.add([folder.appendingPathComponent("a.jpg")])
        XCTAssertEqual(batch.items.count, 2, "no duplicates")
    }

    @MainActor
    func testBatchRunsToCompletion() async throws {
        let batch = BatchModel()
        batch.add([folder])
        var output = OutputSettings()
        output.destination = .customFolder
        output.customFolderPath = folder.appendingPathComponent("run").path
        batch.start(settings: .init(encoder: .defaults(for: .mozjpeg)), presetName: nil, targetKB: nil,
                    output: output, concurrency: 2)
        for _ in 0..<200 where batch.isRunning { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(batch.isRunning)
        XCTAssertEqual(batch.finishedCount, 2)
        XCTAssertEqual(batch.items.compactMap(\.outputURL).count, 2)
    }
}
