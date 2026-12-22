# Building PixPress

For installing the finished app, see the [README](../README.md).

## Requirements

- macOS 14 Sonoma or later (Apple silicon or Intel; the app is universal).
- To build: Xcode 16+, XcodeGen, and the codec toolchain listed in [RESTORE.md](../RESTORE.md).

## Build

```bash
scripts/build-codecs.sh          # once: builds the native codecs (~15-30 min)
xcodegen generate                # creates PixPress.xcodeproj from project.yml
xcodebuild -project PixPress.xcodeproj -scheme PixPress -configuration Debug build
```

Or open `PixPress.xcodeproj` in Xcode after `xcodegen generate` and press Run.

## Layout

| Path | What |
|---|---|
| `App/Engine/` | Image loading, resize, palette, encode pipeline, target-size search |
| `App/Editor/` | Editor window: model, split compare canvas, status bar |
| `App/Inspector/` | Right panel and the per-codec option panels |
| `App/Components/` | Theme, shared controls, codec check window |
| `App/Workflow/` | Presets store and manager, settings window, app settings |
| `App/Watch/` | Watched folders: loop, file events, view |
| `App/Batch/` | Batch queue model and view |
| `Packages/PixCodecs/Sources/PixWorkflow/` | Presets, file naming, output paths, encode pipeline (no UI, tested) |
| `Tests/PixPressTests/` | App tests: batch processing on disk |
| `Packages/PixCodecs/` | Swift package: C shim + Swift API over the codecs |
| `native/pix-rust/` | Rust crate exposing OxiPNG, resize and hqx through a C ABI |
| `scripts/build-codecs.sh` | Builds all codecs into `Packages/PixCodecs/Artifacts/PixCodecsNative.xcframework` |
| `scripts/codec-versions.sh` | Pinned codec versions |
| `project.yml` | XcodeGen spec (the `.xcodeproj` is generated) |

## Roadmap

1. **Foundation** (done): repo, codec build, PixCodecs package, codec check window.
2. **Editor** (done): open/drop an image, codec picker with full option panels, resize, reduce palette, live preview, split compare, target size, export.
3. **Workflow** (done): presets (save, update, revert, group, reorder, duplicate, import/export), output folder, renaming templates, conflict rules, batch queue.
4. **Automation and polish** (done, except notarized releases): two-version compare, watch folders, app icon, About window with licenses, DMG script. Notarizing needs a Developer ID certificate.

Not planned: Squoosh's "vector" resize method only applies to SVG sources, which PixPress does not open.
