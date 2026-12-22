// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "Moorings",
  platforms: [.macOS(.v15)],
  products: [
    .executable(name: "moorings", targets: ["moorings"]),
    .executable(name: "MooringsApp", targets: ["MooringsApp"]),
  ],
  dependencies: [
    .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0")
  ],
  targets: [
    // The router is a program of its own, in Go: see router/.
    .target(name: "MooringsCore"),
    .executableTarget(name: "moorings", dependencies: ["MooringsCore"]),
    // The app's window is a library, so the tests can draw it.
    .target(name: "MooringsUI", dependencies: ["MooringsCore"]),
    .executableTarget(
      name: "MooringsApp",
      dependencies: ["MooringsUI", .product(name: "Sparkle", package: "Sparkle")]),
    .testTarget(name: "MooringsCoreTests", dependencies: ["MooringsCore"]),
    .testTarget(name: "MooringsCommandTests", dependencies: ["moorings"]),
    .testTarget(name: "MooringsUITests", dependencies: ["MooringsUI"]),
  ]
)
