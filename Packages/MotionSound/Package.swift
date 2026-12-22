// swift-tools-version: 6.2
import PackageDescription

// Sound with nothing of Twine's in it: the limiter that keeps a mix's peaks
// under the ceiling. Its own package, Foundation only, so Thread, the video
// editor, shares it without taking in the rest of MotionKit (22 December
// 2026). MotionKit's export and preview use it through MotionExport.
let package = Package(
    name: "MotionSound",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "MotionSound", targets: ["MotionSound"]),
    ],
    targets: [
        .target(name: "MotionSound"),
    ]
)
