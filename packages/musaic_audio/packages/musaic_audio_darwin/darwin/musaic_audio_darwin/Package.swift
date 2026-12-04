// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "musaic_audio_darwin",
    platforms: [.iOS(.v13), .macOS(.v10_15)],
    products: [.library(name: "musaic-audio-darwin", targets: ["musaic_audio_darwin"])],
    dependencies: [.package(name: "FlutterFramework", path: "../FlutterFramework")],
    targets: [
        .target(name: "musaic_audio_darwin", dependencies: [
            .product(name: "FlutterFramework", package: "FlutterFramework")
        ])
    ]
)
