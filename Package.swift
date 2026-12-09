// swift-tools-version: 5.10
// The swift-tools-version declares the minimum version of Swift required to build this package.

import Foundation
import PackageDescription

let coreVersion = "0.1.6-rc2"

// The engine: prebuilt xcframeworks - the ones the dimx-dev workspace builds
// into Libs/ (`./dev ios`) when that directory exists, the published dxcore
// archives otherwise. Libs/ is git-ignored and only the dev build creates it,
// so its presence is the declaration of intent: a standalone checkout
// resolves the published set. A Libs/ missing a framework fails in
// resolution, with SwiftPM naming the absent artifact - never a silent
// fallback to the published engine.
//
// The switch is read at resolution time, and an Xcode that has already
// resolved this package holds its answer for the whole session: the build
// that fills Libs/ touches this file (env/ios/build.sh), but a running Xcode
// does not necessarily look again. File > Packages > Reset Package Caches is
// not the cure either - it re-fetches what the graph in memory names, which
// is how a session that resolved the published dxcore downloads it again
// after Libs/ appeared. Quitting Xcode and reopening the project is what
// re-reads this file.

let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
var libsIsDirectory: ObjCBool = false
let useLocalEngine = FileManager.default.fileExists(
    atPath: packageDir.appendingPathComponent("Libs").path,
    isDirectory: &libsIsDirectory) && libsIsDirectory.boolValue

let engineTargets: [Target]
if useLocalEngine {
    print("[DimxWorld] ENGINE: local xcframeworks from Libs/ (remove Libs/ to use the published dxcore \(coreVersion))")
    engineTargets = [
        .binaryTarget(name: "dimx-core", path: "Libs/dimx-core.xcframework"),
        .binaryTarget(name: "dimx-net", path: "Libs/dimx-net.xcframework"),
        .binaryTarget(name: "dimx-vision", path: "Libs/dimx-vision.xcframework"),
        .binaryTarget(name: "dxaudio", path: "Libs/dxaudio.xcframework"),
        .binaryTarget(name: "dxvideo", path: "Libs/dxvideo.xcframework"),
    ]
} else {
    print("[DimxWorld] ENGINE: published dxcore \(coreVersion) from dl.dimx.world (no Libs/ directory)")
    engineTargets = [
        .binaryTarget(name: "dimx-core", url: "https://dl.dimx.world/sdk/ios/dxcore/\(coreVersion)/dimx-core.xcframework.zip", checksum: "678b8aa4c02cee2a0f5a6400cbfa5efe4b3fd3703dbdb44bae312bd017078369"),
        .binaryTarget(name: "dimx-net", url: "https://dl.dimx.world/sdk/ios/dxcore/\(coreVersion)/dimx-net.xcframework.zip", checksum: "436d93b45c9c342b338e9f93a8077a8b148e60eeb2bd2a61dd511e3405f8af3b"),
        .binaryTarget(name: "dimx-vision", url: "https://dl.dimx.world/sdk/ios/dxcore/\(coreVersion)/dimx-vision.xcframework.zip", checksum: "6aa0fb8cc40c55364cd02ca62cab42547f3d5456e8b45068ee59ca0c4c762124"),
        .binaryTarget(name: "dxaudio", url: "https://dl.dimx.world/sdk/ios/dxcore/\(coreVersion)/dxaudio.xcframework.zip", checksum: "c7fc1c00a2ab239e052f80dce26f21c902fbd99ff97757980f2fee32b9b1275c"),
        .binaryTarget(name: "dxvideo", url: "https://dl.dimx.world/sdk/ios/dxcore/\(coreVersion)/dxvideo.xcframework.zip", checksum: "d125cbc52e4810d992291df6ca2f55a60f1349c65d100747748735a8cb35b5ba"),
    ]
}

let package = Package(
    name: "DimxWorld",
    platforms: [
        .iOS("16.4")
    ],
    products: [
        .library(
            name: "DimxCore",
            targets: ["DimxCore"]
        ),
    ],
    targets: [
        .target(
            name: "DimxCore",
            dependencies: [
                "DimxNative",
            ],
            path: "DimxCore",
            resources: [
                .copy("PrivacyInfo.xcprivacy"),
                .copy("src/WebInterface.js"),
                .copy("data"),
                .process("res")
            ]
        ),

        .target(
            name: "DimxNative",
            dependencies: [
                "dimx-core",
                "dimx-vision",
                "dimx-net",
                "dxaudio",
                "dxvideo",
                "quickjspp",
                "jsoncpp",
                "zstd",
                "ZXing",
                "opencv_world",
                "ozz_animation",
                "ozz_base",
                "openal-soft",
                "yogacore",
                "Jolt",
                "lunasvg",
                "plutovg",
                "avcodec",
                "avformat",
                "avutil",
                "swresample",
                "swscale"
            ],
            path: "DimxNative",
            sources: ["src"],
            publicHeadersPath: ".",
            cxxSettings: [
                .define("DIMX_PLATFORM_IOS")
            ],
            linkerSettings: [
//                .linkedFramework("CoreAudio"),
                .linkedFramework("VideoToolbox"),
                .linkedLibrary("bz2"),
                .linkedLibrary("z"),
                .linkedLibrary("iconv")
            ]
        ),

        .binaryTarget(name: "quickjspp", url: "https://dl.dimx.world/sdk/ios/quickjs/0.15.1/qjs.xcframework.zip", checksum: "8b45145b77941f6ad33696f394a0693db5f284a53bc26e8e2d10a3eeaf0445f0"),
        .binaryTarget(name: "jsoncpp", url: "https://dl.dimx.world/sdk/ios/jsoncpp/1.9.8/jsoncpp.xcframework.zip", checksum: "47df558f01eba46f31993bf1058a0c7d7d6f2b1cecc5b50b3c3ce6d1813685b5"),
        .binaryTarget(name: "zstd", url: "https://dl.dimx.world/sdk/ios/zstd/1.5.7/zstd.xcframework.zip", checksum: "65fbf1051fcc39a529d92bea0e66343bbb9dfe731620308060565b24fa31ae98"),
        .binaryTarget(name: "ZXing", url: "https://dl.dimx.world/sdk/ios/zxing-cpp/3.1.0/ZXing.xcframework.zip", checksum: "c8b548fa5f88b0ade9b42a404c44a97a8fa05375927c80d7f65c4cf1b5b28f96"),
        .binaryTarget(name: "opencv_world", url: "https://dl.dimx.world/sdk/ios/opencv/5.0.0/opencv_world.xcframework.zip", checksum: "cfb1ef88a2f59a5cb0d488077822777139719baa8200ef1ec7e65f37ead8d872"),
        .binaryTarget(name: "ozz_animation", url: "https://dl.dimx.world/sdk/ios/ozz-animation/0.16.0/ozz_animation.xcframework.zip", checksum: "1fca6f3f71fecba9179c5ee14d3cc88025d6c99b52935f9ac2e443dc0838fe28"),
        .binaryTarget(name: "ozz_base", url: "https://dl.dimx.world/sdk/ios/ozz-animation/0.16.0/ozz_base.xcframework.zip", checksum: "d86aec830b505bb329c807661e63f16bef250420136f230a652c8912a3a0b745"),
        .binaryTarget(name: "openal-soft", url: "https://dl.dimx.world/sdk/ios/openal-soft/1.25.2/openal.xcframework.zip", checksum: "5064beb68823ebd2f16d52226c85e9687cff662ca5cd8b9fda292bc7029c07ba"),
        .binaryTarget(name: "yogacore", url: "https://dl.dimx.world/sdk/ios/yoga/3.2.1/yogacore.xcframework.zip", checksum: "af52dbe41b6e0bfa70c43f1408557728335a5867e212d042df2bc2ff2b287ab4"),
        .binaryTarget(name: "Jolt", url: "https://dl.dimx.world/sdk/ios/jolt-physics/5.6.0/Jolt.xcframework.zip", checksum: "cfccb80aa0281e0b613cd7a7b9a8a1c276e39fe2e4896b4da2cd901d20a2fbad"),
        .binaryTarget(name: "lunasvg", url: "https://dl.dimx.world/sdk/ios/lunasvg/3.5.0/lunasvg.xcframework.zip", checksum: "cf0ebda24d334c72d9e083fdc4ad6240482842a2a56eca2de032b4b5ebfa4406"),
        .binaryTarget(name: "plutovg", url: "https://dl.dimx.world/sdk/ios/lunasvg/3.5.0/plutovg.xcframework.zip", checksum: "997f7099bbe640829379bb0b8bc736ba142d57e729c7435bc80c7ef63e7f4dce"),
        .binaryTarget(name: "avcodec", url: "https://dl.dimx.world/sdk/ios/ffmpeg/9.0/avcodec.xcframework.zip", checksum: "50bf6a4e23ba44a32e22c7afa148319b1e2eafde601b7fc47735a4bfe569c098"),
        .binaryTarget(name: "avformat", url: "https://dl.dimx.world/sdk/ios/ffmpeg/9.0/avformat.xcframework.zip", checksum: "21130ca12bb15a6710db2fe100fee7383c59b230f21a2dc47f982b79583d4085"),
        .binaryTarget(name: "avutil", url: "https://dl.dimx.world/sdk/ios/ffmpeg/9.0/avutil.xcframework.zip", checksum: "fe319f0236e5ad03a8f1b6a3a8ba8fd5c332c7c8f267a27d497ffb3fc2a78b75"),
        .binaryTarget(name: "swresample", url: "https://dl.dimx.world/sdk/ios/ffmpeg/9.0/swresample.xcframework.zip", checksum: "8a982fa01b9efdcdf5b8a5294402516766376f52855976cde5cf7cbbf5c9edc7"),
        .binaryTarget(name: "swscale", url: "https://dl.dimx.world/sdk/ios/ffmpeg/9.0/swscale.xcframework.zip", checksum: "2f5dd92d026d25fa37c5ec1a62389301f94deaa9a546dc38a992132e177d2c3d"),
    ] + engineTargets,
    cxxLanguageStandard: .cxx2b
)
