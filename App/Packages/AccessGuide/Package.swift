// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "AccessGuide",
  defaultLocalization: "en",
  platforms: [.macOS(.v14)],
  products: [.library(name: "AccessGuide", targets: ["AccessGuide"])],
  targets: [
    .target(name: "AccessGuide", resources: [.process("Resources")]),
    .executableTarget(name: "Demo", dependencies: ["AccessGuide"]),
    .testTarget(name: "AccessGuideTests", dependencies: ["AccessGuide"])
  ]
)
