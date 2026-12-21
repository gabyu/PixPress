# Journal

## 2026-12-21: step 1, foundation
- Project renamed from "ImgOptim" (too close to the existing ImageOptim app) to PixPress.
- License: GPLv3, because libimagequant (Squoosh's palette reduction) is GPLv3 and we keep full Squoosh parity.
- Created public repo github.com/gabyu/PixPress (fresh repo crediting Squoosh, not a GitHub fork:
  Squoosh is a TypeScript/WASM web app, PixPress links the native codec libraries from Swift).
- Codec versions: current stable releases rather than Squoosh's older pins (see scripts/codec-versions.sh).
- libjxl's deps.sh pulls the large testdata submodule; the build script inits only brotli, highway, skcms.
