// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Fieldnotes",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Fieldnotes", targets: ["Fieldnotes"])],
    targets: [
        .executableTarget(name: "Fieldnotes"),
        .testTarget(name: "FieldnotesTests", dependencies: ["Fieldnotes"])
    ]
)
