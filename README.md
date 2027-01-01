<div align="center">

<img src="docs/readme/icon.png" width="128" alt="PixPress icon">

# PixPress

**Smaller images. Same good looks. All on your Mac.**

Squoosh's best encoders in a native Mac app, with a live preview,<br>and the batch tools to do a whole folder at once.

[**Download for macOS**](https://github.com/gabyu/PixPress/releases/latest) · [User guide](docs/guide.md) · [Share an idea](https://github.com/gabyu/PixPress/issues)

macOS 14 or later · Apple silicon and Intel · Free and open source

<img src="docs/readme/hero.webp" alt="The PixPress editor: the original photo on the left, an 8-color halftone version on the right, and the settings panel">

</div>

## See what you save, before you save

Every change you make is encoded for real, and the preview shows the actual result. Drag the divider across the image, zoom in on the details, and stop when it looks right.

<img src="docs/readme/codecs.webp" alt="The same detail at 100%: original 1.29 MB, MozJPEG 619 KB, AVIF 324 KB">

One photo, 1907 × 2857 pixels, each format at its default settings:

| Format | File size | Saved |
|---|--:|--:|
| Original JPEG | 1.29 MB | |
| MozJPEG, quality 75 | 619 KB | 52% |
| JPEG XL, quality 75 | 541 KB | 58% |
| WebP, quality 75 | 515 KB | 60% |
| **AVIF, quality 50** | **324 KB** | **75%** |

<sub>Measured with PixPress's own encoders. Quality scales differ between formats, so the same number does not mean the same look. Your images will give other results: that is what the preview is for.</sub>

## What's inside

- **The encoders that make Squoosh great.** MozJPEG, WebP, AVIF, JPEG XL, OxiPNG, QOI and the experimental WebP 2, with the same options and defaults. Resizing is there too.
- **GIF, moving or not.** Export GIF with or without transparency. Animated GIF, WebP and PNG files stay animated when you save them as GIF or WebP.
- **Target size.** Need it under 300 KB? Say so, and PixPress finds the highest quality that fits.
- **Presets.** Save a setup you like, then rename, group, reorder, import and export your collection.
- **Batch.** Drop in files or whole folders, and they are compressed right away with the preset you picked. Changed your mind? Recompress.
- **Watched folders.** Choose a folder and a preset. While PixPress is open, new images are optimized as they arrive.
- **Your names, your folder.** Set a default output folder and name files with templates such as `{name}-{codec}-{width}w`.
- **Safe with your originals.** PixPress leaves the source image alone unless you ask Batch to replace it, and then it goes to the Trash. Also, your images never leave your Mac.
- **Automatic updates.** New versions install from inside the app.

### Can't decide? Compare two versions

Give each side its own format and settings, then judge them on the same image, at the same zoom.

<img src="docs/readme/compare.webp" alt="Comparing MozJPEG at 619 KB on the left with AVIF at 324 KB on the right">

### Fewer colors, more character

Reduce an image to a handful of colors and choose how they mix. There are nine dithering modes, from classic Floyd–Steinberg to halftone dots with adjustable size and angle. Here are five of them, plus no dithering, at 8 colors:

<img src="docs/readme/dithering.png" alt="The same photo in 8 colors with no dithering, Floyd–Steinberg, Atkinson, Bayer 4×4, halftone dots and Lattice-Boltzmann">

## Install

1. Download the DMG from the [latest release](https://github.com/gabyu/PixPress/releases/latest) and drag PixPress to Applications.
2. Open PixPress. macOS says it cannot check the app: click **Done**, not Move to Trash.
3. Open **System Settings ▸ Privacy & Security**, scroll down to the message about PixPress and click **Open Anyway**.
4. Confirm. macOS does not ask again for this copy.

**Why the extra steps?** I don't have an Apple Developer account yet, so Apple has not checked or signed PixPress. If you would rather not open an unsigned app, the full source code is here and you can [build it yourself](docs/building.md).

## Hello from Gabriel

PixPress is my first app. It is young, and you may find rough edges. Thank you for your patience with the install steps, and for giving it a try!

Where it goes next is still open. It could dive deeper into dithering and filters, or focus on even finer compression options. Either way, we'll have fun together.

Which way would you go? [Tell me in an issue](https://github.com/gabyu/PixPress/issues). Bug reports are welcome there too.

## Credits and license

PixPress is inspired by Google's [Squoosh](https://squoosh.app) and is not affiliated with Google. It stands on the work of many open source projects, listed in the [acknowledgements](ACKNOWLEDGEMENTS.md).

Demo photo by [Gavin Wilson](https://unsplash.com/@imgavinwilson?utm_source=unsplash&utm_medium=referral&utm_content=creditCopyText) on [Unsplash](https://unsplash.com/photos/a-white-building-with-palm-trees-in-front-of-it-syLFc-XQNIA?utm_source=unsplash&utm_medium=referral&utm_content=creditCopyText).

Licensed under the [GPL-3.0](LICENSE).
