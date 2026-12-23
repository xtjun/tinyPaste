// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TinyPaste",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "TinyPaste", targets: ["TinyPaste"])
    ],
    targets: [
        .executableTarget(
            name: "TinyPaste",
            path: "Sources/TinyPaste"
        ),
        .testTarget(
            name: "TinyPasteTests",
            dependencies: ["TinyPaste"],
            path: "Tests/TinyPasteTests"
        )
    ],
    swiftLanguageVersions: [.v5]
)
