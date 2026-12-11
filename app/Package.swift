// swift-tools-version:5.10
// Открыть в Xcode: двойной клик по этому файлу (или File → Open… → папка app). Run — ⌘R.
import PackageDescription

let package = Package(
    name: "WeMotion",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "WeMotion", path: "Sources/WeMotion")
    ]
)
