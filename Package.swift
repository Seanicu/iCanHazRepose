// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "XiMu",
    platforms: [
        .macOS(.v13)
    ],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "XiMu",
            dependencies: [],
            path: "src"
        ),
        .testTarget(name: "XiMuTests", dependencies: ["XiMu"], path: "Tests"),
    ]
)
