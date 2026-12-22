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

final class DitherPipelineTests: XCTestCase {
    func testEveryDitherModeReachesTheEncodedFile() throws {
        let image = PixCodecs.testImage(width: 96, height: 64)
        var seen: [Data: DitherMode] = [:]
        for mode in DitherMode.allCases {
            var s = ProcessSettings(encoder: .qoi)       // lossless, so the file reflects the pixels exactly
            s.palette.enabled = true
            s.palette.options.colors = 6
            s.palette.options.mode = mode
            s.palette.options.iterations = 15
            let data = try Pipeline.run(image, settings: s).data
            if let other = seen[data] { XCTFail("\(mode.displayName) produced the same file as \(other.displayName)") }
            seen[data] = mode
        }
        // Off means untouched.
        var off = ProcessSettings(encoder: .qoi)
        off.palette.options.mode = .halftone
        XCTAssertEqual(try Pipeline.run(image, settings: off).data, try PixCodecs.encode(image, settings: .qoi))
    }

    func testPresetsKeepDitherSettingsAndLoadOldFiles() throws {
        var lib = PresetLibrary()
        var s = ProcessSettings(encoder: .defaults(for: .oxipng))
        s.palette.enabled = true
        s.palette.options.mode = .halftone
        s.palette.options.dotSize = 8
        s.palette.options.angle = 30
        let p = lib.add(name: "Newsprint", settings: s)
        let back = try PresetLibrary.decode(lib.encoded())
        XCTAssertEqual(back[p.id]?.settings.palette.options.mode, .halftone)
        XCTAssertEqual(back[p.id]?.settings.palette.options.dotSize, 8)

        // A palette block as an older PixPress wrote it.
        let oldJSON = #"{"enabled":true,"options":{"colors":32,"dither":0.75}}"#.data(using: .utf8)!
        let old = try JSONDecoder().decode(PaletteStep.self, from: oldJSON)
        XCTAssertEqual(old.options.mode, .floydSteinberg)
        XCTAssertEqual(old.options.amount, 0.75, accuracy: 1e-6)
        XCTAssertEqual(old.options.colors, 32)
    }
}

final class SupersamplePipelineTests: XCTestCase {
    func image(width: Int = 160, height: Int = 120) -> RGBAImage {
        var px = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height { for x in 0..<width {
            let i = (y * width + x) * 4
            px[i] = UInt8(x * 255 / (width - 1)); px[i + 1] = UInt8(y * 255 / (height - 1)); px[i + 2] = UInt8((x + y) % 256)
        } }
        return RGBAImage(width: width, height: height, pixels: px)
    }

    func test2xResizeStraightFromTheOriginalNotFromTheResizedCopy() throws {
        var s = ProcessSettings(encoder: .qoi)
        s.resize.enabled = true
        s.resize.mode = .fitWithin
        s.resize.width = 80
        s.resize.height = 80
        s.palette.enabled = true
        s.palette.options.colors = 8
        s.palette.options.mode = .bayer4
        s.palette.options.antiAlias = true
        let source = image()
        let out = try Pipeline.prepare(source, settings: s)
        XCTAssertEqual(out.width, 80)
        XCTAssertEqual(out.height, 60)
        // Same as: resize original to 2× the target, dither there, average down.
        let big = try PixCodecs.resize(source, width: 160, height: 120, method: s.resize.method,
                                       premultiply: s.resize.premultiplyAlpha, linearRGB: s.resize.linearRGB)
        let small = try Pipeline.resize(source, to: s.resize)
        XCTAssertEqual(out, try PixCodecs.reducePaletteSupersampled(big, paletteFrom: small, options: s.palette.options))
    }

    func testWithoutResizeTheTargetIsTheSourceSize() throws {
        var s = ProcessSettings(encoder: .qoi)
        s.palette.enabled = true
        s.palette.options.antiAlias = true
        let out = try Pipeline.prepare(image(width: 51, height: 37), settings: s)
        XCTAssertEqual(out.width, 51)
        XCTAssertEqual(out.height, 37)
    }

    func testColourCountFileSizeAndPresets() throws {
        func settings(_ aa: Bool, palette: Bool = true) -> ProcessSettings {
            var s = ProcessSettings(encoder: .oxipng(.init()))
            s.palette.enabled = palette
            s.palette.options.colors = 8
            s.palette.options.antiAlias = aa
            return s
        }
        let plain = try Pipeline.run(image(), settings: settings(false))
        let smooth = try Pipeline.run(image(), settings: settings(true))
        XCTAssertNil(try Pipeline.run(image(), settings: settings(false, palette: false)).colorCount)
        XCTAssertLessThanOrEqual(try XCTUnwrap(plain.colorCount), 8)
        XCTAssertGreaterThan(try XCTUnwrap(smooth.colorCount), 8 * 4, "averaged 2×2 blocks make many in-between colours")
        XCTAssertGreaterThan(smooth.data.count, plain.data.count, "full colour costs bytes")

        var lib = PresetLibrary()
        let p = lib.add(name: "AA", settings: settings(true))
        XCTAssertEqual(try PresetLibrary.decode(lib.encoded())[p.id]?.settings.palette.options.antiAlias, true)
        XCTAssertTrue(settings(true).summary.contains("anti-aliased"))
        XCTAssertFalse(settings(false).summary.contains("anti-aliased"))
        let old = try JSONDecoder().decode(PaletteStep.self, from: #"{"enabled":true,"options":{"colors":32,"mode":"bayer4"}}"#.data(using: .utf8)!)
        XCTAssertFalse(old.options.antiAlias)
    }
}
