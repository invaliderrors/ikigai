// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "IkigaiKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "IkigaiCore", targets: ["IkigaiCore"]),
        .library(name: "IkigaiRender", targets: ["IkigaiRender"]),
        .library(name: "IkigaiDesktop", targets: ["IkigaiDesktop"]),
        .library(name: "IkigaiAudio", targets: ["IkigaiAudio"]),
    ],
    targets: [
        .target(name: "IkigaiCore"),
        // Phase 4: listening to what the Mac plays, for scenes that move with music.
        .target(name: "IkigaiAudio"),
        .target(name: "IkigaiRender", dependencies: ["IkigaiCore", "IkigaiAudio"]),
        .target(name: "IkigaiDesktop", dependencies: ["IkigaiCore", "IkigaiRender"]),
        // Phase 2 renderer spike benchmark: `swift run -c release IkigaiSpike`. Not part of the app.
        .executableTarget(name: "IkigaiSpike", dependencies: ["IkigaiRender"]),
        .testTarget(name: "IkigaiCoreTests", dependencies: ["IkigaiCore"]),
        .testTarget(name: "IkigaiAudioTests", dependencies: ["IkigaiAudio"]),
        .testTarget(name: "IkigaiDesktopTests", dependencies: ["IkigaiDesktop"]),
        .testTarget(name: "IkigaiRenderTests", dependencies: ["IkigaiRender", "IkigaiCore"]),
    ]
)
