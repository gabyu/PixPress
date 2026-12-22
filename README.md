# PixPress

A native macOS image optimizer with Squoosh-grade codecs.

PixPress brings the encoders and controls of Google's [Squoosh](https://squoosh.app)
to a fast, native SwiftUI app with a pro dark interface, and adds the batch tools a
desktop app should have: presets, watch folders, a default output folder and
file renaming templates.

> **Status (2026-12-22): step 4.** Editor with split compare and every Squoosh
> option (including WebP v2 and Squoosh's resize filters), presets, output folder, renaming
> templates, a batch queue, watch folders and two-version compare. Download it from the [releases](https://github.com/gabyu/PixPress/releases/latest); it is not signed by Apple yet, so macOS asks you to allow it once (steps in the release notes).

![PixPress editor](docs/step2-editor.jpg)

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

## Using the editor

- Open with ⌘O, drop a file on the window, or drop it on the Dock icon.
- Drag the round handle to move the split. Drag the image to pan, scroll to pan,
  ⌘- or ⌥-scroll or pinch to zoom. mouse wheel zooms toward the pointer (trackpad two-finger scroll pans), ⌘0 fits, ⌘1 is true 1:1 (one image pixel per screen pixel, the 1:1 button), ⌘+ / ⌘- (and the − / + buttons) step through 5, 10, 12.5, 15, 20, 25, 30, 33.3, 40, 50, 60, 66.6, 70, 75, 80, 90, 100, 125, 150, 200, 300, 400, 600, 800, 1200, 1600, 2400, 3200%.
- Target size (off by default): turn it on, then drag the "Fit under" bar (left = current size, right = smaller) and release; PixPress finds the highest quality under it. You can also type a size in KB and press Return.
- Export with the button at the bottom right or ⌘S: saved to the output folder with your file-name template (Settings, ⌘,).
  ⇧⌘S asks where to save. The Codec Check window is in the Help menu.
- Compare two versions (⌘D, or the switch at the top of the inspector): the left side gets its own format and
  settings instead of showing the original. Click a side's label, or Left / Right, to choose which one the
  inspector and Export work on. Zoom and pan stay shared.
- Reduce palette: pick the number of colors and, if you want, a dithering mode (none by default). Floyd–Steinberg, Stucki and
  Atkinson diffuse the error; Bayer 2×2/4×4/8×8 and random noise use thresholds; Halftone makes
  clustered dots (dot size 3 px and up, any angle); Lattice-Boltzmann is a slow, edge-keeping method
  that dithers each channel on an even grid (colors → levels² per channel: 8, 27, 64, 125, 216).
  Sliders: error strength or spread, dot size and angle, iterations. Everything updates the live preview.
- Presets: the menu at the top of the inspector applies a preset; the ⋯ button saves the
  current setup as a new preset, updates or reverts the active one, or opens Manage Presets (⇧⌘P).
  A dot means the settings changed since the preset was applied.
- Watch folders (⌥⌘3): drop a folder in, pick a preset and where results go. New images are optimized as they
  arrive (also those added while PixPress was closed); images already there are left alone unless you choose
  "Optimize Images Already There" in the ⋯ menu. Files still being copied wait until they are complete, and
  images made by PixPress are never used as input. It runs while PixPress is open, even with its window closed.
- Batch (⌥⌘2): drop files or folders, pick a preset or the editor's settings, press Start (⌘↩).
- File names: tokens `{name} {ext} {codec} {preset} {width} {height} {quality} {date} {time} {n}`.
  PixPress never overwrites the original image.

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

## License

GPL-3.0, see [LICENSE](LICENSE). PixPress statically links libimagequant (GPLv3) and
other open-source codecs; see [ACKNOWLEDGEMENTS.md](ACKNOWLEDGEMENTS.md). PixPress is
inspired by Squoosh (Apache-2.0) and is not affiliated with Google.
