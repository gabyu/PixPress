import XCTest
@testable import PixWorkflow

final class WatchLedgerTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1000)
    private func sig(_ size: Int, _ date: TimeInterval = 1) -> FileSignature { FileSignature(size: size, modified: date) }

    func testExistingFilesAreLeftAloneAndNewOnesWaitUntilTheyStopChanging() {
        var l = WatchLedger()
        XCTAssertEqual(l.ready(in: ["old.png": sig(5)], scope: "a", now: t0, settle: 2), [])
        XCTAssertFalse(l.isWaiting)
        var files = ["old.png": sig(5), "new.png": sig(1)]
        XCTAssertEqual(l.ready(in: files, scope: "a", now: t0 + 1, settle: 2), [])
        XCTAssertTrue(l.isWaiting)
        files["new.png"] = sig(9)  // still growing: the clock restarts
        XCTAssertEqual(l.ready(in: files, scope: "a", now: t0 + 4, settle: 2), [])
        XCTAssertEqual(l.ready(in: files, scope: "a", now: t0 + 5, settle: 2), [])
        XCTAssertEqual(l.ready(in: files, scope: "a", now: t0 + 6, settle: 2), ["new.png"])
        l.markSeen("new.png", sig(9))
        XCTAssertEqual(l.ready(in: files, scope: "a", now: t0 + 99, settle: 2), [])
        XCTAssertFalse(l.isWaiting)
        files["old.png"] = sig(5, 2)  // saved again
        XCTAssertEqual(l.ready(in: files, scope: "a", now: t0 + 100, settle: 0), [])
        XCTAssertEqual(l.ready(in: files, scope: "a", now: t0 + 101, settle: 0), ["old.png"])
    }

    func testWideningTheScopeDoesNotMakeOldFilesNew() {
        var l = WatchLedger()
        _ = l.ready(in: ["a.png": sig(1)], scope: "flat", now: t0, settle: 0)
        let all = ["a.png": sig(1), "sub/b.png": sig(1)]
        for i in 1...3 { XCTAssertEqual(l.ready(in: all, scope: "deep", now: t0 + Double(i), settle: 0), []) }
    }

    func testFilesThatArriveWhileTheAppIsClosedAreFound() throws {
        var l = WatchLedger()
        _ = l.ready(in: ["a.png": sig(1)], scope: "s", now: t0, settle: 0)
        var back = try JSONDecoder().decode(WatchLedger.self, from: JSONEncoder().encode(l))
        let files = ["a.png": sig(1), "b.png": sig(1)]
        _ = back.ready(in: files, scope: "s", now: t0, settle: 0)
        XCTAssertEqual(back.ready(in: files, scope: "s", now: t0 + 1, settle: 0), ["b.png"])
    }
}

final class WatchScannerTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("PixPressWatch-\(UUID().uuidString)")
        for name in ["a.png", ".hidden.png", "notes.txt", "b.jpg.part", "sub/c.JPG", "Optimized/a.webp", "sub/Optimized/c.webp"] {
            let url = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("xx".utf8).write(to: url)
        }
        try Data().write(to: root.appendingPathComponent("empty.png"))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func scan(_ output: OutputSettings = OutputSettings(), deep: Bool) -> Set<String>? {
        WatchScanner.scan(WatchFolder(path: root.path, includeSubfolders: deep), output: output,
                          extensions: ["png", "jpg", "webp"]).map { Set($0.keys) }
    }

    func testOnlyRealImagesOutsideTheOutputFolder() {
        XCTAssertEqual(scan(deep: false), ["a.png"])
        XCTAssertEqual(scan(deep: true), ["a.png", "sub/c.JPG"])
        var custom = OutputSettings()
        custom.destination = .customFolder
        custom.customFolderPath = root.appendingPathComponent("sub").path
        XCTAssertEqual(scan(custom, deep: true), ["a.png", "Optimized/a.webp"])
    }

    func testMarkedOutputIsSkippedUntilItIsEdited() throws {
        let url = root.appendingPathComponent("a.png")
        OutputMark.set(on: url, size: 2)
        XCTAssertEqual(scan(deep: false), [])
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("more".utf8))
        try handle.close()
        XCTAssertEqual(scan(deep: false), ["a.png"])
    }

    func testMissingFolderIsNotAnEmptyOne() {
        XCTAssertNil(WatchScanner.scan(WatchFolder(path: root.path + "-gone"), output: OutputSettings(), extensions: ["png"]))
    }
}
