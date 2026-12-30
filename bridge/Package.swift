// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "VeinSpeech",
    platforms: [.macOS(.v26)],
    products: [.library(name: "VeinSpeech", type: .dynamic, targets: ["VeinSpeech"])],
    dependencies: [.package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8")],
    targets: [
        .target(name: "CTinyASR"),
        .target(
            name: "VeinSpeech",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio"), "CTinyASR"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-install_name", "-Xlinker", "@executable_path/../Frameworks/libVeinSpeech.dylib"]),
                .unsafeFlags(["\(Context.packageDirectory)/../vendor/tinyasr/libtinyasr.a"]),
            ]
        ),
    ]
)
