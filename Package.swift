// swift-tools-version: 6.1

import PackageDescription

let package = Package(
  name: "Biu",
  defaultLocalization: "en",
  platforms: [.macOS(.v15)],
  products: [
    .executable(name: "biu", targets: ["BiuApp"]),
  ],
  dependencies: [
    .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.8.0"),
    .package(url: "https://github.com/grpc/grpc-swift-2.git", from: "2.0.0"),
    .package(url: "https://github.com/grpc/grpc-swift-nio-transport.git", from: "2.0.0"),
    .package(url: "https://github.com/truewebber/swift-protoparser.git", from: "0.8.4"),
    .package(url: "https://github.com/truewebber/swift-protoreflect.git", from: "6.0.0")
  ],
  targets: [
    .target(
      name: "BiuCore",
      dependencies: [
        .product(name: "GRDB", package: "GRDB.swift")
      ]),
    .target(
      name: "BiuCoreGRPC",
      dependencies: [
        "BiuCore",
        .product(name: "GRPCCore", package: "grpc-swift-2"),
        .product(name: "GRPCNIOTransportHTTP2Posix", package: "grpc-swift-nio-transport"),
        .product(name: "SwiftProtoParser", package: "swift-protoparser"),
        .product(name: "SwiftProtoReflect", package: "swift-protoreflect")
      ]),
    .executableTarget(
      name: "BiuApp", dependencies: ["BiuCore", "BiuCoreGRPC"],
      resources: [.process("Resources")]),
    .testTarget(name: "BiuCoreTests", dependencies: ["BiuCore"]),
    .testTarget(name: "BiuCoreGRPCTests", dependencies: ["BiuCoreGRPC"]),
    .testTarget(name: "BiuAppTests", dependencies: ["BiuCore", "BiuApp"]),
    .testTarget(name: "BiuIntegrationTests", dependencies: ["BiuCore"]),
  ]
)
