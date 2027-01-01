// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "VeinSpeech",
    platforms: [.macOS(.v26)],
    products: [.library(name: "VeinSpeech", type: .dynamic, targets: ["VeinSpeech"])],
    dependencies: [.package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8")],
    targets: [
        .target(name: "CTinyASR"),
        .binaryTarget(
            name: "CTranscribe",
            url: "https://github.com/handy-computer/transcribe.cpp/releases/download/v0.6.0/TranscribeCpp.xcframework.zip",
            checksum: "f28118bb9223a5165319fff039af5ba0c8d645b55840ea9644c7d9ca88363ccd"),
        .target(
            name: "VeinSpeech",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio"), "CTinyASR", "CTranscribe"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-install_name", "-Xlinker", "@executable_path/../Frameworks/libVeinSpeech.dylib", "-Xlinker", "-rpath", "-Xlinker", "@loader_path"]),
                .unsafeFlags(["\(Context.packageDirectory)/../vendor/tinyasr/libtinyasr.a"]),
            ]
        ),
    ]
)
