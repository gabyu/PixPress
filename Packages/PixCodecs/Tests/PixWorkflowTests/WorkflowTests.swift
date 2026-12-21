import PixCodecs
import XCTest
@testable import PixWorkflow

final class PresetLibraryTests: XCTestCase {
    func testAddKeepsNamesUnique() {
        var lib = PresetLibrary()
        let a = lib.add(name: "Web", settings: .init())
        let b = lib.add(name: "Web", settings: .init())
        XCTAssertEqual(a.name, "Web")
        XCTAssertEqual(b.name, "Web 2")
    }

    func testUpdateRenameGroupDuplicateDelete() throws {
        var lib = PresetLibrary()
        let p = lib.add(name: "A", settings: .init())
        var s = ProcessSettings(encoder: .defaults(for: .avif))
        s.palette.enabled = true
        lib.update(p.id, settings: s, targetSizeKB: 120)
        XCTAssertEqual(lib[p.id]?.settings, s)
        XCTAssertEqual(lib[p.id]?.targetSizeKB, 120)

        lib.rename(p.id, to: "  Hero  ")
        XCTAssertEqual(lib[p.id]?.name, "Hero")
        lib.setGroup(p.id, to: "Site")
        XCTAssertEqual(lib.groups, ["Site"])

        let copy = try XCTUnwrap(lib.duplicate(p.id))
        XCTAssertEqual(copy.name, "Hero copy")
        XCTAssertEqual(lib.presets.map(\.id), [p.id, copy.id])

        lib.delete([p.id])
        XCTAssertEqual(lib.presets.map(\.id), [copy.id])
    }

    func testMoveWithinGroupLeavesOtherGroupsInPlace() {
        var lib = PresetLibrary()
        let a = lib.add(name: "a", group: "G", settings: .init())
        let x = lib.add(name: "x", group: "Other", settings: .init())
        let b = lib.add(name: "b", group: "G", settings: .init())
        let c = lib.add(name: "c", group: "G", settings: .init())
        lib.move(inGroup: "G", fromOffsets: [2], toOffset: 0)  // c to the top
        XCTAssertEqual(lib.presets(inGroup: "G").map(\.id), [c.id, a.id, b.id])
        XCTAssertEqual(lib.presets[1].id, x.id)
    }

    func testRoundTripAndMergeImport() throws {
        let lib = PresetLibrary.starter
        let decoded = try PresetLibrary.decode(lib.encoded())
        XCTAssertEqual(decoded.presets.map(\.name), lib.presets.map(\.name))
        XCTAssertEqual(decoded.presets.map(\.settings), lib.presets.map(\.settings))

        var target = lib
        let added = target.merge(decoded)
        XCTAssertEqual(added.count, lib.presets.count)
        XCTAssertEqual(Set(target.presets.map(\.id)).count, target.presets.count, "ids stay unique")
        XCTAssertEqual(Set(target.presets.map(\.name)).count, target.presets.count, "names stay unique")
    }

    func testGroupsPutUngroupedFirst() {
        var lib = PresetLibrary()
        lib.add(name: "a", group: "Web", settings: .init())
        lib.add(name: "b", settings: .init())
        XCTAssertEqual(lib.groups, ["", "Web"])
    }
}

final class FileNamerTests: XCTestCase {
    let context = NamingContext(originalName: "IMG_0042", originalExtension: "heic", codec: .webp,
                                presetName: "Web", width: 1920, height: 1080, quality: 75, index: 7,
                                date: Date(timeIntervalSince1970: 0))

    func testTokens() {
        XCTAssertEqual(FileNamer.fileName(template: "{name}", context: context), "IMG_0042.webp")
        XCTAssertEqual(FileNamer.fileName(template: "{name}-{width}x{height}-q{quality}", context: context),
                       "IMG_0042-1920x1080-q75.webp")
        XCTAssertEqual(FileNamer.fileName(template: "{preset}_{n}_{ext}", context: context), "Web_007_heic.webp")
    }

    func testSanitizesAndFallsBack() {
        XCTAssertEqual(FileNamer.fileName(template: "a/b:c", context: context), "a-b-c.webp")
        XCTAssertEqual(FileNamer.fileName(template: "   ", context: context), "IMG_0042.webp")
        XCTAssertEqual(FileNamer.fileName(template: "..hidden", context: context), "hidden.webp")
    }

    func testDestinations() {
        let src = URL(fileURLWithPath: "/Users/me/Photos/IMG.jpg")
        var s = OutputSettings()
        s.destination = .sameFolder
        XCTAssertEqual(FileNamer.outputFolder(for: src, settings: s).path, "/Users/me/Photos")
        s.destination = .subfolder
        XCTAssertEqual(FileNamer.outputFolder(for: src, settings: s).path, "/Users/me/Photos/Optimized")
        s.destination = .customFolder
        s.customFolderPath = "/tmp/out"
        XCTAssertEqual(FileNamer.outputFolder(for: src, settings: s).path, "/tmp/out")
    }

    func testConflicts() {
        let src = URL(fileURLWithPath: "/p/a.jpg")
        var s = OutputSettings()
        s.destination = .sameFolder
        let existing: Set<String> = ["/p/a.webp", "/p/a 2.webp"]
        let exists = { (u: URL) in existing.contains(u.path) }

        s.conflict = .uniqueName
        XCTAssertEqual(FileNamer.resolve(source: src, settings: s, fileName: "a.webp", fileExists: exists),
                       .write(URL(fileURLWithPath: "/p/a 3.webp")))
        s.conflict = .overwrite
        XCTAssertEqual(FileNamer.resolve(source: src, settings: s, fileName: "a.webp", fileExists: exists),
                       .write(URL(fileURLWithPath: "/p/a.webp")))
        s.conflict = .skip
        XCTAssertEqual(FileNamer.resolve(source: src, settings: s, fileName: "a.webp", fileExists: exists),
                       .skip(URL(fileURLWithPath: "/p/a.webp")))
    }

    func testNeverOverwritesTheSource() {
        let src = URL(fileURLWithPath: "/p/a.png")
        var s = OutputSettings()
        s.destination = .sameFolder
        s.conflict = .overwrite
        let exists = { (u: URL) in u.path == "/p/a.png" }
        XCTAssertEqual(FileNamer.resolve(source: src, settings: s, fileName: "a.png", fileExists: exists),
                       .write(URL(fileURLWithPath: "/p/a 2.png")))
    }
}

final class PipelineTests: XCTestCase {
    func testResizeModes() {
        var r = ResizeOptions()
        r.enabled = true
        r.mode = .fitWithin
        r.width = 1000; r.height = 1000
        XCTAssertEqual(r.targetSize(forWidth: 4000, height: 2000)?.width, 1000)
        XCTAssertEqual(r.targetSize(forWidth: 4000, height: 2000)?.height, 500)
        XCTAssertNil(r.targetSize(forWidth: 800, height: 600), "fit never enlarges")
        r.mode = .percent; r.percent = 25
        XCTAssertEqual(r.targetSize(forWidth: 4000, height: 2000)?.width, 1000)
        r.enabled = false
        XCTAssertNil(r.targetSize(forWidth: 4000, height: 2000))
    }

    func testRunWithTargetBytes() throws {
        let image = PixCodecs.testImage(width: 200, height: 200)
        let settings = ProcessSettings(encoder: .defaults(for: .mozjpeg))
        let full = try Pipeline.run(image, settings: settings).data.count
        let out = try Pipeline.run(image, settings: settings, targetBytes: full / 2)
        XCTAssertTrue(out.fitsTarget)
        XCTAssertLessThanOrEqual(out.data.count, full / 2)
        XCTAssertLessThan(out.settings.encoder.quality ?? 100, 75)
    }
}
