# PixPress user guide

How to use the editor, presets, batch and watched folders. For an overview, see the [README](../README.md).

## Using the editor

- Open with ⌘O, drop a file on the window, or drop it on the Dock icon.
- Drag the round handle to move the split. Drag the image to pan, scroll to pan,
  ⌘- or ⌥-scroll or pinch to zoom. The mouse wheel zooms toward the pointer (trackpad two-finger scroll pans), ⌘0 fits, ⌘1 is true 1:1 (one image pixel per screen pixel, the 1:1 button), ⌘+ / ⌘- (and the − / + buttons) step through 5, 10, 12.5, 15, 20, 25, 30, 33.3, 40, 50, 60, 66.6, 70, 75, 80, 90, 100, 125, 150, 200, 300, 400, 600, 800, 1200, 1600, 2400, 3200%.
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
- GIF: "Transparency" keeps the see-through areas; turn it off to fill them with a background color. GIF has no
  partial transparency, so soft edges are blended onto the edge color: pick the color of the page behind the image.
  "Transparent below" decides how faint a pixel must be to disappear. GIF holds 256 colors at most.
- Animated GIF, WebP and PNG files keep every frame, with timing and loops, when exported as GIF or WebP; turn on
  "First frame only" for a still. Every other format keeps the first frame only, and the inspector says so. The
  preview plays both sides in step; the button at the bottom pauses it. In Batch, "Replace originals" refuses to
  swap an animation for a still picture.
- Presets: the menu at the top of the inspector applies a preset; the ⋯ button saves the
  current setup as a new preset, updates or reverts the active one, or opens Manage Presets (⇧⌘P).
  A dot means the settings changed since the preset was applied.
- Watch folders (⌥⌘3): drop a folder in, pick a preset and where results go. New images are optimized as they
  arrive (also those added while PixPress was closed); images already there are left alone unless you choose
  "Optimize Images Already There" in the ⋯ menu. Files still being copied wait until they are complete, and
  images made by PixPress are never used as input. It runs while PixPress is open, even with its window closed.
- Batch (⌥⌘2): pick a preset, drop files or folders: they are compressed right away.
  The folder button sends the results to a folder of your choice instead of the default output location (Settings);
  the × next to it goes back. "Replace originals" moves each original to the Trash once its new file is saved; with no
  folder chosen, the new file takes the original's place. After changing the preset or an option, press Recompress (⌘↩):
  it starts again from the originals and replaces the earlier results. Clear empties the list, not your disk.
- File names: tokens `{name} {ext} {codec} {preset} {width} {height} {quality} {date} {time} {n}`.
  PixPress never overwrites the original image, unless "Replace originals" is on in Batch.
