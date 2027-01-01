# Journal

## 2026-12-21: step 1, foundation
- Project renamed from "ImgOptim" (too close to the existing ImageOptim app) to PixPress.
- License: GPLv3, because libimagequant (Squoosh's palette reduction) is GPLv3 and we keep full Squoosh parity.
- Created public repo github.com/gabyu/PixPress (fresh repo crediting Squoosh, not a GitHub fork:
  Squoosh is a TypeScript/WASM web app, PixPress links the native codec libraries from Swift).
- Codec versions: current stable releases rather than Squoosh's older pins (see scripts/codec-versions.sh).
- libjxl's deps.sh pulls the large testdata submodule; the build script inits only brotli, highway, skcms.

## 2026-12-21: step 2, editor
- Editor window: compare canvas (split divider, shared zoom/pan, checkerboard), inspector with
  Squoosh's option panels for all six codecs, resize (vImage Lanczos/bilinear), reduce palette,
  target size (binary search on quality, ~7 encodes), export, open from Finder/Dock.
- Fit-to-size search lives in the package (`QualitySearch`) so it is unit tested.
- Opening files from Finder needed `.onOpenURL`: the app delegate's open callback is not called
  for a SwiftUI `Window` scene.

## 2026-12-21: missing parts, then step 3 (workflow)
- WebP v2 (libwebp2, pinned commit, C++20 shim). Squoosh's resize via the Rust `resize` crate
  (triangle, Catmull-Rom, Mitchell, Lanczos3, premultiply, linear RGB) and hqx (Squoosh's source).
  The Rust crate is now `native/pix-rust` (one staticlib for all Rust code).
- Zoom toward the pointer (scroll with ⌘/⌥ and pinch).
- New `PixWorkflow` library in the package: ProcessSettings, Pipeline, PresetLibrary, FileNamer.
- Presets (JSON in Application Support, starter set on first launch), Settings window (output
  location, template with tokens, conflicts), ⌘S export to output folder, batch queue (Table,
  concurrency, per-file status), app test target running the batch on real files.
- Could not drive the UI this round: the screen-access card timed out. Logic is covered by tests.

## 2026-12-22: UI/UX pass 1 (Gabriel's feedback)
- Opening an image shows the original at once (ImageIO decode), the right side shows a dimmed
  copy with an "Optimizing…" badge until the first encode lands. No more dimmed empty state + spinner.
- Custom slim sliders (`PixSlider`) replace the stock sliders everywhere.
- Target size is a "Fit under" bar: left = size of the current encode, right = smaller; release to fit.
- 1:1 zoom button; percentages are now relative to screen pixels (Retina-aware), so 100% is true 1:1.
- Not checked on screen this round: Gabriel's own copy of the app was running.

## 2026-12-22: UI/UX pass 2
- Inspector sections: one control per section. Optional steps (Resize, Reduce palette) have a single
  switch (off = collapsed); the other sections are always open. Chevrons removed. Titles in sentence case.
- Zoom −/+ and ⌘+/⌘- step through fixed levels (5…3200%).
- `SnapshotTests` renders views through a never-shown NSWindow (ImageRenderer draws AppKit controls and
  ScrollViews blank) and writes a PNG to the temp dir: a way to review layout without driving the live app.

## 2026-12-22: wheel zoom and dither modes
- Mouse wheel zooms toward the pointer; trackpad two-finger scroll still pans; ⌘/⌥ + scroll and pinch zoom.
- Reduce palette gets dither modes in `palette.c`. Ordered modes first used a fixed spread and drifted in
  tone with palettes that lack pure black/white; they now mix between the pixel's two nearest-line palette colours.
- Lattice-Boltzmann implemented from the 2009 paper (3x3 stencil, BGK reference state, eq. 10). Converges in
  about 200 iterations (unsettled pixels fall to ~7%, the rest gets a grey-value-preserving threshold).
  The paper's method is greyscale and binary, so colour is done per channel on an even grid of levels.
  Speed: about 3.7 s for 1 megapixel at 50 iterations in a debug build (release is much faster): slow on big photos.
- `docs/dither-sheet.png`: sample sheet of every mode on a synthetic gradient.

## 2026-12-22: anti-alias for dither modes
- (Replaced the same day, see the next entry.) Optional Gaussian smoothing after any dither mode.
- Pipeline reports the resulting colour count; the Reduce palette panel shows it and the file size, live.
- Mutation-checked the transparency test: breaking premultiplication makes it fail.

## 2026-12-22: anti-alias becomes supersampling
- Gabriel asked to replace the blur with: dither at 2x, then downscale to the target size. Removed the Gaussian
  pass and the smoothing slider/setting (a stored `smoothing` key is ignored; `antiAlias` is kept).
- Pipeline resizes the original straight to 2x the target (one resample), dithers at 2x, box-averages 2x2.
- First attempt chose the palette from the 2x image: a fully transparent area came out at alpha 9 because the
  Lanczos edge ramp dragged the palette entry. Palette now comes from the sharp target-size image.
- Finding: supersampling cannot soften crisp, undithered edges (upscale + snap + average returns the input);
  it only smooths dither patterns. Tests pin this.
- Mutation-checked the dot-size scaling (breaking it fails the exactness and halftone tests).

## 2026-12-22: result lines only with Anti-alias
- "Result colors" and "File size" under Reduce palette show only while Anti-alias is on; they update live.
  Right after switching on, they show "…" until the anti-aliased encode lands (no stale indexed numbers).
- Rule lives in `PaletteResultLines` (unit tested); a test also reads the rendered panel's accessibility text.

## 2026-12-22: toolbar pills and the Colors control
- Editor/Batch: the picker had a fixed 160 pt frame around ~100 pt of labels, and the system focus ring spilled
  out of the pill. Replaced with `ModeSwitch`, sized to its labels, with the fill and ring inside.
- Zoom readout was right-aligned in a 52 pt pill with no padding, so "185.1%" touched the edge. Now whole
  percents, centred, with a constant width (fits 3200%). Zoom stops are unchanged (12.5, 33.3, 66.6).
- Colors: logarithmic slider (2-64 takes 71% of the track, was 24%) plus a number field and stepper.
- `ToolbarSnapshotTests` renders the real window toolbar offscreen; it reproduced the reported defects.

## 2026-12-22: canvas pointer, optional Target size, Export button
- ←|→ showed over the whole canvas: `.onHover` came after `.position`, which expands to the parent. The pointer is
  now computed from the distance to the divider: open hand, closed hand while panning, ←|→ at the divider.
- Target size is a switch, off by default; the idle hint line is gone. Turning it on starts at the current size.
  Updating a preset stores the target only when the switch is on.
- Export moved from the toolbar to a full-width accent button under the inspector, first level with
  the status bar, then as tall as a collapsed section row (40 pt, `Theme.rowHeight`) at Gabriel's request.

## 2026-12-22: Anti-alias removed, no dithering by default
- Gabriel found Anti-alias useless: removed the option, the 2x pipeline, its C helpers, and the "Result colors" and
  "File size" lines that only showed with it (the status bar has the size). Last version with it: c095045.
- Dithering defaults to None. Presets with Reduce palette on keep their mode; presets with the step off that carried
  the old untouched default load with None.

## 2026-12-22: Step 4, comparing two versions and watched folders
- The left side of the canvas can hold a second version with its own settings (`EditorModel.compare`).
- Watched folders. Two bugs surfaced while testing closing the window: a sole SwiftUI `Window` quits the app when it
  closes (now a `WindowGroup` used as one window), and reading `@State` in `App.init` creates throwaway objects, so
  "Open With" from Finder went to an editor nobody saw. Objects are now created first and handed to `State`.
- App icon (a smiling picture being squeezed, drawn by `scripts/make-icon.swift`), About window with all license
  texts, and `scripts/release.sh`. The keychain only has an "Apple Development" certificate, so the DMG is ad hoc.
- Icon redone after Gabriel's feedback: the smiling picture was rejected; three proposals (`docs/icons`), the flat one
  chosen with a glass bolt and a slim relief (`scripts/make-icon.swift`). No heavy shadows, nothing like proposal 3.
- Automatic updates with Sparkle 2.11.0. Tested with two ad hoc builds and a local feed: the update installs on quit.
  macOS refuses to load Sparkle in an ad hoc hardened app, hence `PixPress-adhoc.entitlements`.

## 2026-12-22: README becomes a presentation page
- The user guide moved to `docs/guide.md`; build steps, code layout and roadmap to `docs/building.md`.
- Size figures: Gabriel's Unsplash demo photo (1,292,326 bytes, 1907×2857) through `Pipeline.run` at each codec's defaults:
  MozJPEG 619,120, JPEG XL 541,404, WebP 515,412, AVIF 323,706 bytes. Dither tiles: 560 px wide, 8 colors.
  The page's WebP images were encoded by PixPress too. The photo itself is not in the repo at full size.

## 2026-12-23: Batch made simple
- Gabriel found Batch complicated. Now: drop files (compressed at once), preset, optional output folder, "Replace
  originals", Clear, Recompress. Removed: Start, the ⋯ menu, the editor's settings as a source, the sortable table.
- Fixed on the way: "a.JPG" saved as "a.jpg" next to itself with "Replace the existing file" overwrote the original on
  disks that ignore case. `FileNamer.isSameFile` compares the files, not their paths.

## 2027-01-01: GIF export and animations
- GIF export with optional transparency and a matte color. Animated GIF, WebP and APNG files keep their frames as GIF or
  WebP; before this, every animated file was silently exported as its first frame.
- The GIF writer was checked against Pillow, gifsicle and ffmpeg: exact pixels up to 256 colors, including frames that
  turn pixels transparent again.
