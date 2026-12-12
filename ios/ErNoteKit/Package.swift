// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ErNoteKit",
    platforms: [.iOS(.v17)],
    products: [.library(name: "ErNoteKit", targets: ["ErNoteKit"])],
    targets: [
        .binaryTarget(name: "RustCoreFFI", path: "Artifacts/RustCore.xcframework"),
        // The privacy manifest covers ErNoteKit and the Rust core it links (G5).
        .target(name: "ErNoteKit", dependencies: ["RustCoreFFI"], resources: [.process("PrivacyInfo.xcprivacy")]),
        .testTarget(name: "ErNoteKitTests", dependencies: ["ErNoteKit"])
    ]
)
