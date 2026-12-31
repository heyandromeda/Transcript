// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "EngineProbe",
    platforms: [.macOS("27.0")],
    dependencies: [
        // Empty traits: speech recognition only, no text-to-speech, diarization or text normalization.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: [])
    ],
    targets: [
        .executableTarget(name: "EngineProbe", dependencies: ["FluidAudio"])
    ]
)
