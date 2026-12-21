# Acknowledgements and third-party notices

PixPress is licensed under the GNU General Public License v3.0 (see `LICENSE`).
It is a native macOS take on [Squoosh](https://github.com/GoogleChromeLabs/squoosh)
and links the open-source codec libraries listed below. Each keeps its own license;
the full license texts ship in each project's repository at the pinned version.

## Inspiration

| Project | License | Use in PixPress |
|---|---|---|
| [Squoosh](https://github.com/GoogleChromeLabs/squoosh) by Google Chrome Labs | Apache-2.0 | Feature set, encoder option names and defaults, encoder setup logic mirrored in `Packages/PixCodecs/Sources/CPixCodecs/pixcodecs.c`. No Squoosh source is copied verbatim. |

## Codec libraries (statically linked)

Versions are pinned in `scripts/codec-versions.sh` and `native/oxipng-ffi/Cargo.toml`.

| Library | Version | License |
|---|---|---|
| [MozJPEG](https://github.com/mozilla/mozjpeg) | 4.1.5 | IJG License, BSD-3-Clause, zlib (libjpeg-turbo) |
| [libwebp](https://chromium.googlesource.com/webm/libwebp) (incl. libsharpyuv) | 1.6.0 | BSD-3-Clause + WebM patent grant |
| [libavif](https://github.com/AOMediaCodec/libavif) | 1.4.2 | BSD-2-Clause |
| [libaom](https://aomedia.googlesource.com/aom) (AV1 encoder) | 3.15.3 | BSD-2-Clause + Alliance for Open Media Patent License 1.0 |
| [dav1d](https://code.videolan.org/videolan/dav1d) (AV1 decoder) | 1.5.5 | BSD-2-Clause |
| [libjxl](https://github.com/libjxl/libjxl) | 0.13.0 | BSD-3-Clause + patent grant |
| ↳ [Brotli](https://github.com/google/brotli) (bundled by libjxl) | libjxl pin | MIT |
| ↳ [Highway](https://github.com/google/highway) (bundled by libjxl) | libjxl pin | Apache-2.0 or BSD-3-Clause |
| ↳ [skcms](https://skia.googlesource.com/skcms) (bundled by libjxl) | libjxl pin | BSD-3-Clause |
| [libimagequant](https://github.com/ImageOptim/libimagequant) | 2.18.0 | GPL-3.0-or-later (why PixPress is GPLv3) |
| [OxiPNG](https://github.com/oxipng/oxipng) | 10.2.1 | MIT |
| ↳ [libdeflate](https://github.com/ebiggers/libdeflate) via libdeflater | crate pin | MIT |
| ↳ [Zopfli](https://github.com/zopfli-rs/zopfli) | crate pin | Apache-2.0 |
| ↳ other Rust crates (rayon, indexmap, rgb, …) | `Cargo.lock` | MIT and/or Apache-2.0 |
| [QOI](https://github.com/phoboslab/qoi) by Dominic Szablewski | commit 8d35d93 (Squoosh's pin) | MIT, vendored as `qoi.h` |

The in-app About window will reproduce these notices with full license texts before the
first public release (tracked in the README roadmap).
