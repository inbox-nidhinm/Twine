// swift-tools-version: 6.2
import PackageDescription

// What draws a Twine project, on its own, for Thread to place Twine projects
// on its timeline: the model, evaluation, rendering, and the editing module for
// what it does to an older project as it opens; nothing of the app's look. Thread cannot take MotionKit itself, whose Theme has the same
// name as Thread's own, and Swift allows one of a name in a build.
//
// There is no code here: `Sources` holds links to MotionKit's own folders, so
// the two never differ, and Twine and Braid go on using MotionKit as it is.
// A target these come to need (none now) must be linked here too.
let package = Package(
    name: "MotionEngine",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "MotionModel", targets: ["MotionModel"]),
        .library(name: "MotionEvaluation", targets: ["MotionEvaluation"]),
        .library(name: "MotionEditing", targets: ["MotionEditing"]),
        .library(name: "MotionRendering", targets: ["MotionRendering"]),
    ],
    targets: [
        .target(name: "MotionModel"),
        .target(name: "MotionEvaluation", dependencies: ["MotionModel"]),
        .target(name: "MotionEditing", dependencies: ["MotionModel", "MotionEvaluation"]),
        .target(name: "MotionRendering", dependencies: ["MotionModel", "MotionEvaluation"]),
    ]
)
