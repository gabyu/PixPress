# Pinned codec versions used by scripts/build-codecs.sh.
# Squoosh's pins are noted for reference; we use newer stable releases where
# Squoosh's are years old, because they build natively for arm64 and carry fixes.
# Bump a version here, rerun the build script, and update ACKNOWLEDGEMENTS.md.

MOZJPEG_REPO=https://github.com/mozilla/mozjpeg.git
MOZJPEG_TAG=v4.1.5            # Squoosh: v3.3.1

LIBWEBP_REPO=https://github.com/webmproject/libwebp.git
LIBWEBP_TAG=v1.6.0            # Squoosh: commit d2e245e (~v1.2)

AOM_REPO=https://aomedia.googlesource.com/aom
AOM_TAG=v3.15.3               # Squoosh: v3.7.0 (AV1 encoder for AVIF)

DAV1D_REPO=https://code.videolan.org/videolan/dav1d.git
DAV1D_TAG=1.5.5               # AV1 decoder for AVIF (Squoosh decodes with libaom)

LIBAVIF_REPO=https://github.com/AOMediaCodec/libavif.git
LIBAVIF_TAG=v1.4.2            # Squoosh: v1.0.1

LIBJXL_REPO=https://github.com/libjxl/libjxl.git
LIBJXL_TAG=v0.13.0            # Squoosh: commit 9f54464 (~v0.8)

LIBIMAGEQUANT_REPO=https://github.com/ImageOptim/libimagequant.git
LIBIMAGEQUANT_TAG=2.18.0      # Squoosh: 2.12.1 (last C releases are 2.x, GPLv3)

# OxiPNG is a Rust crate, pinned in native/oxipng-ffi/Cargo.toml (Squoosh: 9.0).
# QOI is a single MIT header vendored at Squoosh's commit 8d35d93 in
# Packages/PixCodecs/Sources/CPixCodecs/qoi.h.
# WebP v2 (libwebp2) is experimental and not built yet: see TODO in README.
