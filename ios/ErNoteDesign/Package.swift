// swift-tools-version: 5.9
import PackageDescription

// The shared design layer: tokens, primitives, frames, the form kit and the strings table.
// No Rust and no ErNoteKit dependency, so the watch app and the widget can import it (D1).
let package = Package(
    name: "ErNoteDesign",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .watchOS(.v10)],
    products: [.library(name: "ErNoteDesign", targets: ["ErNoteDesign"])],
    targets: [
        .target(name: "ErNoteDesign", resources: [.process("Resources")]),
        .testTarget(name: "ErNoteDesignTests", dependencies: ["ErNoteDesign"])
    ]
)
