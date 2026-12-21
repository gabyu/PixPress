#!/usr/bin/env bash
# Builds every native codec PixPress uses as universal (arm64 + x86_64) static
# libraries, merges them into one static library and wraps it in
# Packages/PixCodecs/Artifacts/PixCodecsNative.xcframework.
#
# Usage:
#   scripts/build-codecs.sh            # build everything (skips codecs already installed)
#   scripts/build-codecs.sh --clean    # wipe build/codecs first
#   ONLY="libwebp" scripts/build-codecs.sh   # rebuild selected codecs, then repackage
#   ARCHS="arm64" scripts/build-codecs.sh    # single-arch build (faster, for local work)
#
# OxiPNG, resize and hqx come from the Rust crate in native/pix-rust.
# Needs: Xcode, cmake, ninja, meson, nasm, pkg-config, rustup (see RESTORE.md).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/codec-versions.sh"

WORK="$ROOT/build/codecs"
SRC="$WORK/src"
BLD="$WORK/build"
PREFIX="$WORK/install"
ARTIFACTS="$ROOT/Packages/PixCodecs/Artifacts"
ARCHS="${ARCHS:-arm64 x86_64}"
ONLY="${ONLY:-}"
JOBS="$(sysctl -n hw.ncpu)"

export MACOSX_DEPLOYMENT_TARGET=14.0
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"

log() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

if [[ "${1:-}" == "--clean" ]]; then rm -rf "$WORK"; fi
mkdir -p "$SRC" "$BLD" "$PREFIX" "$ARTIFACTS"

for tool in cmake ninja meson nasm pkg-config cargo rustup xcodebuild lipo libtool; do
  command -v "$tool" >/dev/null || die "missing tool: $tool (see RESTORE.md)"
done

# Should codec $1 be (re)built? Yes when ONLY lists it, or when its stamp is missing.
wanted() {
  local name="$1" arch="$2"
  if [[ -n "$ONLY" ]]; then [[ " $ONLY " == *" $name "* ]]; return; fi
  [[ ! -f "$PREFIX/$arch/.stamp-$name" ]]
}
stamp() { touch "$PREFIX/$2/.stamp-$1"; }

fetch() { # fetch <dir> <repo> <tag>
  local dir="$SRC/$1"
  if [[ ! -d "$dir" ]]; then
    log "fetch $1 $3"
    git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$3" "$2" "$dir"
  fi
}

# Compiler flags that pin the target arch and deployment target.
arch_flags() { echo "-arch $1 -mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET"; }
cpu_name() { [[ "$1" == arm64 ]] && echo aarch64 || echo x86_64; }

# Keep Homebrew's libraries out of the build: they are single-arch dylibs.
isolate_env() {
  local arch="$1"
  export PKG_CONFIG_LIBDIR="$PREFIX/$arch/lib/pkgconfig"
  export PKG_CONFIG_PATH=""
}

cmake_build() { # cmake_build <name> <srcdir> <arch> [cmake args...]
  local name="$1" src="$2" arch="$3"; shift 3
  local b="$BLD/$name-$arch"
  isolate_env "$arch"
  cmake -S "$src" -B "$b" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES="$arch" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
    -DCMAKE_SYSTEM_NAME=Darwin \
    -DCMAKE_SYSTEM_PROCESSOR="$( [[ $arch == arm64 ]] && echo arm64 || echo x86_64 )" \
    -DCMAKE_INSTALL_PREFIX="$PREFIX/$arch" \
    -DCMAKE_PREFIX_PATH="$PREFIX/$arch" \
    -DCMAKE_FIND_ROOT_PATH="$PREFIX/$arch" \
    -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DBUILD_SHARED_LIBS=OFF \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    "$@"
  cmake --build "$b" --parallel "$JOBS"
  cmake --install "$b"
}

# ---------------------------------------------------------------- codecs

build_mozjpeg() {
  local arch="$1"
  fetch mozjpeg "$MOZJPEG_REPO" "$MOZJPEG_TAG"
  # MozJPEG resolves a relative CMAKE_INSTALL_LIBDIR against the cwd: pass it absolute.
  cmake_build mozjpeg "$SRC/mozjpeg" "$arch" \
    -DCMAKE_INSTALL_LIBDIR="$PREFIX/$arch/lib" \
    -DENABLE_SHARED=OFF -DENABLE_STATIC=ON -DPNG_SUPPORTED=OFF \
    -DWITH_TURBOJPEG=OFF -DWITH_JAVA=OFF -DREQUIRE_SIMD=OFF
}

build_libwebp() {
  local arch="$1"
  fetch libwebp "$LIBWEBP_REPO" "$LIBWEBP_TAG"
  cmake_build libwebp "$SRC/libwebp" "$arch" \
    -DWEBP_BUILD_ANIM_UTILS=OFF -DWEBP_BUILD_CWEBP=OFF -DWEBP_BUILD_DWEBP=OFF \
    -DWEBP_BUILD_GIF2WEBP=OFF -DWEBP_BUILD_IMG2WEBP=OFF -DWEBP_BUILD_VWEBP=OFF \
    -DWEBP_BUILD_WEBPINFO=OFF -DWEBP_BUILD_WEBPMUX=OFF -DWEBP_BUILD_EXTRAS=OFF \
    -DWEBP_BUILD_LIBWEBPMUX=ON
}

build_aom() {
  local arch="$1" cpu
  cpu="$( [[ $arch == arm64 ]] && echo arm64 || echo x86_64 )"
  fetch aom "$AOM_REPO" "$AOM_TAG"
  cmake_build aom "$SRC/aom" "$arch" \
    -DAOM_TARGET_CPU="$cpu" \
    -DENABLE_DOCS=0 -DENABLE_EXAMPLES=0 -DENABLE_TESTDATA=0 -DENABLE_TESTS=0 \
    -DENABLE_TOOLS=0 -DCONFIG_AV1_DECODER=0 -DCONFIG_RUNTIME_CPU_DETECT=1
}

build_dav1d() {
  local arch="$1" cross="$BLD/dav1d-$arch.cross"
  fetch dav1d "$DAV1D_REPO" "$DAV1D_TAG"
  isolate_env "$arch"
  local flags; flags="$(arch_flags "$arch")"
  cat > "$cross" <<EOF
[binaries]
c = ['clang', $(printf "'%s', " $flags)]
cpp = ['clang++', $(printf "'%s', " $flags)]
ar = 'ar'
strip = 'strip'
nasm = 'nasm'
pkg-config = 'pkg-config'

[host_machine]
system = 'darwin'
cpu_family = '$(cpu_name "$arch")'
cpu = '$(cpu_name "$arch")'
endian = 'little'
EOF
  rm -rf "$BLD/dav1d-$arch"
  meson setup "$BLD/dav1d-$arch" "$SRC/dav1d" --cross-file "$cross" \
    --prefix "$PREFIX/$arch" --libdir lib --buildtype release --default-library static \
    -Denable_tools=false -Denable_tests=false -Denable_examples=false -Denable_docs=false
  meson compile -C "$BLD/dav1d-$arch"
  meson install -C "$BLD/dav1d-$arch"
}

build_libavif() {
  local arch="$1"
  fetch libavif "$LIBAVIF_REPO" "$LIBAVIF_TAG"
  cmake_build libavif "$SRC/libavif" "$arch" \
    -DAVIF_CODEC_AOM=SYSTEM -DAVIF_CODEC_AOM_DECODE=OFF -DAVIF_CODEC_AOM_ENCODE=ON \
    -DAVIF_CODEC_DAV1D=SYSTEM -DAVIF_LIBYUV=OFF -DAVIF_LIBSHARPYUV=SYSTEM \
    -DAVIF_LIBXML2=OFF -DAVIF_JPEG=OFF -DAVIF_ZLIBPNG=OFF \
    -DAVIF_BUILD_APPS=OFF -DAVIF_BUILD_TESTS=OFF -DAVIF_BUILD_EXAMPLES=OFF
}

build_libjxl() {
  local arch="$1"
  if [[ ! -d "$SRC/libjxl" ]]; then
    fetch libjxl "$LIBJXL_REPO" "$LIBJXL_TAG"
    # Only the submodules the library needs (deps.sh would also pull the large testdata).
    git -C "$SRC/libjxl" submodule update --init --depth 1 --recommend-shallow \
      third_party/brotli third_party/highway
    # skcms's mirror refuses shallow fetches of the pinned commit; it is small.
    git -C "$SRC/libjxl" submodule update --init third_party/skcms
  fi
  cmake_build libjxl "$SRC/libjxl" "$arch" \
    -DBUILD_TESTING=OFF -DJPEGXL_STATIC=OFF \
    -DJPEGXL_ENABLE_TOOLS=OFF -DJPEGXL_ENABLE_JPEGLI=OFF -DJPEGXL_ENABLE_DOXYGEN=OFF \
    -DJPEGXL_ENABLE_MANPAGES=OFF -DJPEGXL_ENABLE_BENCHMARK=OFF -DJPEGXL_ENABLE_EXAMPLES=OFF \
    -DJPEGXL_ENABLE_SJPEG=OFF -DJPEGXL_ENABLE_OPENEXR=OFF -DJPEGXL_ENABLE_SKCMS=ON \
    -DJPEGXL_BUNDLE_LIBPNG=OFF -DJPEGXL_ENABLE_JNI=OFF -DJPEGXL_ENABLE_PLUGINS=OFF \
    -DJPEGXL_ENABLE_VIEWERS=OFF -DJPEGXL_ENABLE_TCMALLOC=OFF -DJPEGXL_ENABLE_FUZZERS=OFF \
    -DJPEGXL_ENABLE_DEVTOOLS=OFF -DJPEGXL_FORCE_SYSTEM_BROTLI=OFF -DJPEGXL_FORCE_SYSTEM_HWY=OFF \
    -DJPEGXL_ENABLE_AVX512=OFF -DJPEGXL_ENABLE_AVX512_ZEN4=OFF -DJPEGXL_ENABLE_AVX512_SPR=OFF
  # Static builds leave the bundled brotli/highway archives in the build tree.
  find "$BLD/libjxl-$arch/third_party" -name '*.a' \( -name 'libbrotli*' -o -name 'libhwy.a' \) \
    -exec cp {} "$PREFIX/$arch/lib/" \;
}

build_libimagequant() {
  local arch="$1"
  fetch libimagequant "$LIBIMAGEQUANT_REPO" "$LIBIMAGEQUANT_TAG"
  local b="$BLD/libimagequant-$arch"; rm -rf "$b"; mkdir -p "$b"
  local src="$SRC/libimagequant" objs=()
  for f in libimagequant blur kmeans mediancut mempool nearest pam remap; do
    clang $(arch_flags "$arch") -O3 -DNDEBUG -std=c99 -fPIC -c "$src/$f.c" -o "$b/$f.o"
    objs+=("$b/$f.o")
  done
  mkdir -p "$PREFIX/$arch/lib" "$PREFIX/$arch/include"
  libtool -static -o "$PREFIX/$arch/lib/libimagequant.a" "${objs[@]}"
  cp "$src/libimagequant.h" "$PREFIX/$arch/include/"
}

build_libwebp2() {
  local arch="$1"
  if [[ ! -d "$SRC/libwebp2" ]]; then
    log "fetch libwebp2 ${LIBWEBP2_COMMIT:0:7}"
    git clone --quiet "$LIBWEBP2_REPO" "$SRC/libwebp2"
  fi
  git -C "$SRC/libwebp2" -c advice.detachedHead=false checkout --quiet "$LIBWEBP2_COMMIT"
  cmake_build libwebp2 "$SRC/libwebp2" "$arch" \
    -DWP2_BUILD_TESTS=OFF -DWP2_ENABLE_TESTS=OFF -DWP2_BUILD_EXAMPLES=OFF \
    -DWP2_BUILD_EXTRAS=OFF -DWP2_REDUCED=OFF
}

# OxiPNG, resize and hqx: one Rust staticlib (two would duplicate Rust std).
build_pixrust() {
  local arch="$1" target
  target="$( [[ $arch == arm64 ]] && echo aarch64-apple-darwin || echo x86_64-apple-darwin )"
  rustup target add "$target" >/dev/null
  (cd "$ROOT/native/pix-rust" && \
    CARGO_TARGET_DIR="$BLD/pix-rust" cargo build --release --locked --target "$target")
  mkdir -p "$PREFIX/$arch/lib"
  cp "$BLD/pix-rust/$target/release/libpix_rust.a" "$PREFIX/$arch/lib/"
}

CODECS=(mozjpeg libwebp aom dav1d libavif libjxl libimagequant libwebp2 pixrust)

for arch in $ARCHS; do
  for codec in "${CODECS[@]}"; do
    if wanted "$codec" "$arch"; then
      log "build $codec ($arch)"
      "build_$codec" "$arch"
      stamp "$codec" "$arch"
    else
      echo "skip $codec ($arch): already built"
    fi
  done
done

# ---------------------------------------------------------------- package

log "merge static libraries"
LIBS=(libjpeg.a libwebp.a libwebpdemux.a libwebpmux.a libsharpyuv.a
      libaom.a libdav1d.a libavif.a
      libjxl.a libjxl_threads.a libjxl_cms.a libhwy.a
      libbrotlienc.a libbrotlidec.a libbrotlicommon.a
      libimagequant.a libwebp2.a libpix_rust.a)
MERGED="$WORK/merged"; rm -rf "$MERGED"; mkdir -p "$MERGED/universal"
for arch in $ARCHS; do
  mkdir -p "$MERGED/$arch"
  inputs=()
  for l in "${LIBS[@]}"; do
    f="$PREFIX/$arch/lib/$l"
    # libjxl names its static archives with a -static suffix on some versions.
    [[ -f "$f" ]] || f="$PREFIX/$arch/lib/${l%.a}-static.a"
    [[ -f "$f" ]] || die "missing $l for $arch"
    inputs+=("$f")
  done
  libtool -static -no_warning_for_no_symbols -o "$MERGED/$arch/libpixcodecs.a" "${inputs[@]}" 2>/dev/null
done
lipo -create $(for a in $ARCHS; do echo "$MERGED/$a/libpixcodecs.a"; done) \
  -output "$MERGED/universal/libpixcodecs.a"

log "collect headers"
FIRST_ARCH="${ARCHS%% *}"
HDR="$MERGED/Headers"; mkdir -p "$HDR"
inc="$PREFIX/$FIRST_ARCH/include"
cp "$inc"/{jpeglib.h,jconfig.h,jmorecfg.h,jerror.h,libimagequant.h} "$HDR/"
cp -R "$inc"/{webp,avif,jxl,wp2} "$HDR/"

log "create xcframework"
rm -rf "$ARTIFACTS/PixCodecsNative.xcframework"
xcodebuild -create-xcframework \
  -library "$MERGED/universal/libpixcodecs.a" -headers "$HDR" \
  -output "$ARTIFACTS/PixCodecsNative.xcframework" >/dev/null

lipo -info "$MERGED/universal/libpixcodecs.a"
log "done: $ARTIFACTS/PixCodecsNative.xcframework"
