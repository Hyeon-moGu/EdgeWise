// swift-tools-version:5.9
import PackageDescription

// The parts of Edgewise that need no device, kept apart from the app so they can be tested
// on a Mac with `swift test`.
let package = Package(
  name: "EdgewiseCore",
  platforms: [.iOS(.v17), .macOS(.v13)],
  products: [
    .library(name: "EdgewiseCore", targets: ["EdgewiseCore"]),
  ],
  targets: [
    .target(name: "EdgewiseCore"),
    .testTarget(name: "EdgewiseCoreTests", dependencies: ["EdgewiseCore"]),
  ]
)
