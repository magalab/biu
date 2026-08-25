// swift-tools-version: 6.0

import PackageDescription

let package = Package(
  name: "Biu",
  defaultLocalization: "en",
  platforms: [.macOS(.v15)],
  products: [
    .executable(name: "biu", targets: ["BiuApp"]),
  ],
  dependencies: [
    .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.8.0")
  ],
  targets: [
    .target(
      name: "BiuCore",
      dependencies: [
        .product(name: "GRDB", package: "GRDB.swift")
      ]),
    .executableTarget(
      name: "BiuApp", dependencies: ["BiuCore"],
      resources: [.process("Resources")]),
    .testTarget(name: "BiuCoreTests", dependencies: ["BiuCore"]),
    .testTarget(name: "BiuAppTests", dependencies: ["BiuCore", "BiuApp"]),
    .testTarget(name: "BiuIntegrationTests", dependencies: ["BiuCore"]),
  ]
)
