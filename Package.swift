// swift-tools-version: 6.0
import PackageDescription

var products: [Product] = [.library(name: "CaptureCore", targets: ["CaptureCore"])]
var targets: [Target] = [
    .target(name: "CaptureCore"),
    .testTarget(name: "CaptureCoreTests", dependencies: ["CaptureCore"])
]
#if os(macOS)
products.append(.executable(name: "Catpture", targets: ["Catpture"]))
targets += [
    .target(name: "CaptureKit", dependencies: ["CaptureCore"]),
    .executableTarget(name: "Catpture", dependencies: ["CaptureCore", "CaptureKit"]),
    .testTarget(name: "CatptureTests", dependencies: ["Catpture", "CaptureCore", "CaptureKit"]),
    .testTarget(name: "CaptureKitTests", dependencies: ["CaptureCore", "CaptureKit"])
]
#endif

let package = Package(
    name: "Catpture",
    platforms: [.macOS(.v15)],
    products: products, targets: targets,
    swiftLanguageModes: [.v5]
)
