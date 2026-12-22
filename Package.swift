// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "Moorings",
  platforms: [.macOS(.v15)],
  products: [
    .executable(name: "moorings", targets: ["moorings"]),
    .executable(name: "moorings-router", targets: ["moorings-router"]),
    .executable(name: "MooringsApp", targets: ["MooringsApp"]),
  ],
  targets: [
    // launchd hands over its sockets through a C call that Swift has no module for.
    .target(name: "CLaunchSockets"),
    .target(name: "MooringsCore"),
    .executableTarget(name: "moorings-router", dependencies: ["CLaunchSockets", "MooringsCore"]),
    .executableTarget(name: "moorings", dependencies: ["MooringsCore"]),
    .executableTarget(name: "MooringsApp", dependencies: ["MooringsCore"]),
    .testTarget(name: "MooringsCoreTests", dependencies: ["MooringsCore"]),
  ]
)
