# PixPress

Native macOS (SwiftUI, macOS 14+) image optimizer for Gabriel: a Swift take on Google's
Squoosh with the same codecs and options, plus presets, default output folder, renaming
templates, watch folders and a batch queue. Public repo github.com/gabyu/PixPress (GPLv3).
Runs locally as a Mac app; no server.

## Stack and commands
- SwiftUI app generated with XcodeGen (`project.yml`); bundle id `com.gabyu.PixPress`.
- `Packages/PixCodecs`: local Swift package. `CPixCodecs` (C shim, `pixcodecs.c/.h`) over a
  binary target `PixCodecsNative.xcframework` (one merged universal static lib of all codecs).
- `native/oxipng-ffi`: Rust staticlib (C ABI) around the oxipng crate.
- Build codecs: `scripts/build-codecs.sh` (`--clean` to wipe, `ONLY="libwebp"` to rebuild one,
  `ARCHS=arm64` for a faster single-arch build). Needs PATH to include `/opt/homebrew/opt/rustup/bin`
  (the script adds it).
- Generate project: `xcodegen generate`
- Build app: `xcodebuild -project PixPress.xcodeproj -scheme PixPress -configuration Debug build`
- Test codecs: `cd Packages/PixCodecs && swift test`

## Layout
- `App/`: app sources. `Theme.swift` holds the dark palette.
- Generated, never edit: `PixPress.xcodeproj/`, `build/`, `Packages/PixCodecs/Artifacts/`.

## Decisions and gotchas
- GPLv3 because libimagequant 2.x (palette reduction, needed for Squoosh parity) is GPLv3.
- Name is PixPress, not ImgOptim: too close to the existing ImageOptim app. The icon must be original.
- Codec versions are newer than Squoosh's pins (see `scripts/codec-versions.sh` for both).
- Option structs and defaults mirror Squoosh's `meta.ts` files; keep them in sync so presets match.
- All codecs are merged into one static lib to avoid duplicate-header and duplicate-symbol issues
  across xcframeworks. libjxl's jpegli is disabled so it cannot clash with MozJPEG's libjpeg symbols.
- Only one Rust staticlib may be linked (two would duplicate Rust std); libimagequant stays on the C 2.x line.
- AV1: libaom encodes, dav1d decodes.
- libjxl: the script inits only brotli/highway/skcms submodules (deps.sh pulls huge testdata).
- CMake 4 needs `-DCMAKE_POLICY_VERSION_MINIMUM=3.5` for MozJPEG (set globally in the script).
- App is not sandboxed (watch/output folders); hardened runtime on, ad-hoc signed for now.
  ASSUMPTION: distribution is direct download, not the Mac App Store (not decided yet).

## Deploy
None yet. Do not create releases, tags or notarize without Gabriel's go-ahead. Never force-push.

## Secrets
None. Signing/notarization credentials, when added, stay in the keychain (documented in RESTORE.md).

## Status (2026-12-21)
- Step 1 (foundation) done: codecs build universal, PixCodecs package, placeholder app.
- Next: step 2, editor (preview, split compare, option panels, target size).
- Parked: WebP v2, app icon, About/licenses window.

See README.md, RESTORE.md, ACKNOWLEDGEMENTS.md, docs/journal.md.
