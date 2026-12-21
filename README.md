# PixPress

A native macOS image optimizer with Squoosh-grade codecs.

PixPress brings the encoders and controls of Google's [Squoosh](https://squoosh.app)
to a fast, native SwiftUI app with a pro dark interface, and adds the batch tools a
desktop app should have: presets, watch folders, a default output folder and
file renaming templates.

> **Status (2026-12-21): step 1, foundation.** The codec engine is built and linked;
> the app opens a placeholder window that tests each codec. The editor UI comes next.

## Goals

- **Squoosh-parity codecs and options**: MozJPEG, WebP, AVIF, JPEG XL, OxiPNG, QOI,
  plus palette reduction (libimagequant) and resize, each with the same options and
  defaults as Squoosh. WebP v2 once it builds cleanly (experimental upstream).
- **Live preview** of the encoded result as settings change.
- **Split compare**: draggable before/after divider, zoom and pan in sync, size and
  savings readout for each side.
- **Target file size**: search the quality setting that lands under a byte budget.
- **Presets**: save the current setup as a preset, update an existing one, and
  organize them (rename, duplicate, reorder, group, import/export).
- **Default output folder** that you choose once.
- **Renaming templates** for output files (for example `{name}-{codec}-{width}w`),
  with overwrite / skip / auto-number rules.
- **Watch folders**: pick folders, assign a preset to each, and new images are
  optimized automatically.
- **Batch queue** for many files at once, with per-file results.
- **Pro dark UI** in the spirit of Adobe and Meta's creative tools, and a friendly,
  original app icon.

## Requirements

- macOS 14 Sonoma or later (Apple silicon or Intel; the app is universal).
- To build: Xcode 16+, XcodeGen, and the codec toolchain listed in [RESTORE.md](RESTORE.md).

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
| `App/` | SwiftUI app sources and assets |
| `Packages/PixCodecs/` | Swift package: C shim + Swift API over the codecs |
| `native/oxipng-ffi/` | Rust crate exposing OxiPNG through a C ABI |
| `scripts/build-codecs.sh` | Builds all codecs into `Packages/PixCodecs/Artifacts/PixCodecsNative.xcframework` |
| `scripts/codec-versions.sh` | Pinned codec versions |
| `project.yml` | XcodeGen spec (the `.xcodeproj` is generated) |

## Roadmap

1. **Foundation** (done): repo, codec build, PixCodecs package, placeholder app.
2. **Editor**: open an image, codec picker with full option panels, live preview, split compare, target size.
3. **Workflow**: presets, default output folder, renaming templates, batch queue.
4. **Automation and polish**: watch folders, app icon, About window with licenses, signing and notarized releases.

TODO: WebP v2 (libwebp2) encoder, once it builds cleanly as a static library.

## License

GPL-3.0, see [LICENSE](LICENSE). PixPress statically links libimagequant (GPLv3) and
other open-source codecs; see [ACKNOWLEDGEMENTS.md](ACKNOWLEDGEMENTS.md). PixPress is
inspired by Squoosh (Apache-2.0) and is not affiliated with Google.
