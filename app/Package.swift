// swift-tools-version:5.10
// Open in Xcode: double-click this file (or File → Open… → the app folder). Run with ⌘R.
import PackageDescription

let package = Package(
    name: "WeMotion",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "WeMotion", path: "Sources/WeMotion"),
        .testTarget(name: "WeMotionTests", dependencies: ["WeMotion"], path: "Tests/WeMotionTests")   // swift test
    ]
)
