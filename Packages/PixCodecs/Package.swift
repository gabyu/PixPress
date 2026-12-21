// swift-tools-version: 5.10
// PixCodecs: Swift API over the native image codecs PixPress ships.
// Build the native libraries first: scripts/build-codecs.sh (creates Artifacts/).
import PackageDescription

let package = Package(
    name: "PixCodecs",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PixCodecs", targets: ["PixCodecs"]),
    ],
    targets: [
        // MozJPEG, libwebp, libavif (+aom, dav1d), libjxl, libimagequant, oxipng,
        // merged into one universal static library by scripts/build-codecs.sh.
        .binaryTarget(
            name: "PixCodecsNative",
            path: "Artifacts/PixCodecsNative.xcframework"
        ),
        .target(
            name: "CPixCodecs",
            dependencies: ["PixCodecsNative"],
            linkerSettings: [
                .linkedLibrary("c++"),   // libjxl, libaom are C++
                .linkedLibrary("iconv"), // Rust std
            ]
        ),
        .target(
            name: "PixCodecs",
            dependencies: ["CPixCodecs"]
        ),
        .testTarget(
            name: "PixCodecsTests",
            dependencies: ["PixCodecs"]
        ),
    ]
)
