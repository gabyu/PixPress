# Restore PixPress on a fresh Mac

## Prerequisites
- macOS 14+ and Xcode 16+ (tested with Xcode 27.3), then `xcode-select --install` if needed.
- Homebrew, then:

```bash
brew install xcodegen cmake nasm meson ninja pkg-config rustup
```

```bash
/opt/homebrew/opt/rustup/bin/rustup default stable
```

```bash
/opt/homebrew/opt/rustup/bin/rustup target add aarch64-apple-darwin x86_64-apple-darwin
```

- GitHub CLI signed in as `gabyu` (`gh auth login`) to push.

## Get the code and build

```bash
git clone git@github.com:gabyu/PixPress.git ~/Dev/pixpress
```

```bash
cd ~/Dev/pixpress && scripts/build-codecs.sh && xcodegen generate
```

```bash
xcodebuild -project PixPress.xcodeproj -scheme PixPress -configuration Debug build
```

## Secrets and config
None to build and run. To distribute the app (`scripts/release.sh`), both from the Apple Developer account (paid):
- a "Developer ID Application" certificate in the keychain (Xcode ▸ Settings ▸ Accounts ▸ Manage Certificates);
- a notarytool profile: `xcrun notarytool store-credentials pixpress`, then `NOTARY_PROFILE=pixpress scripts/release.sh`.

## Outside the folder
- Presets: `~/Library/Application Support/PixPress/presets.json` (also exportable from
  Manage Presets as a `.pixpresets` file). Back this up to keep your presets.
- Watched folders: `watch-folders.json` (and `watch-state.json`, what was already processed) in the same folder.
- Preferences (output folder, file-name template, batch settings):
  `~/Library/Preferences/com.gabyu.PixPress.plist`.

## Local-only files (not in git, rebuildable)
- `build/codecs/` (codec sources and builds), `Packages/PixCodecs/Artifacts/` (xcframework),
  `PixPress.xcodeproj/` (generated).

## Check it works
1. `cd Packages/PixCodecs && swift test` passes.
2. The app builds and its window shows a green check for every codec.
