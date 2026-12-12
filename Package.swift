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
    .package(url: "https://github.com/apple/swift-nio-ssl.git", from: "2.37.2"),
    .package(url: "https://github.com/apple/swift-protobuf.git", from: "1.38.1"),
    .package(url: "https://github.com/truewebber/swift-protoparser.git", from: "0.9.0"),
    .package(url: "https://github.com/truewebber/swift-protoreflect.git", from: "6.0.0"),
    .package(url: "https://github.com/emqx/swift-mqtt.git", exact: "1.5.2")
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
    .target(
      name: "BiuCoreMQTT",
      dependencies: [
        "BiuCore",
        .product(name: "MQTT", package: "swift-mqtt")
      ]),
    .executableTarget(
      name: "BiuApp",
      dependencies: ["BiuCore", "BiuCoreGRPC", "BiuCoreMQTT"],
      exclude: [
        "Resources/AppIcon.icns",
        "Resources/Biu-Info.plist",
        "Resources/README.txt"
      ],
      // Debug and test builds resolve localizations from Bundle.module; release
      // packaging copies them into the signed app's main bundle.
      swiftSettings: [
        .define("BIU_USE_PACKAGE_RESOURCES", .when(configuration: .debug))
      ]),
    .testTarget(
      name: "BiuCoreTests",
      dependencies: [
        "BiuCore",
        .product(name: "GRDB", package: "GRDB.swift")
      ]),
    .testTarget(
      name: "BiuCoreGRPCTests",
      dependencies: [
        "BiuCoreGRPC",
        .product(name: "GRPCNIOTransportHTTP2Posix", package: "grpc-swift-nio-transport"),
        .product(name: "NIOSSL", package: "swift-nio-ssl"),
        .product(name: "SwiftProtoReflect", package: "swift-protoreflect"),
        .product(name: "SwiftProtobuf", package: "swift-protobuf")
      ]),
    .testTarget(
      name: "BiuCoreMQTTTests",
      dependencies: [
        "BiuCoreMQTT",
        .product(name: "MQTT", package: "swift-mqtt")
      ]),
    .testTarget(
      name: "BiuAppTests", dependencies: ["BiuCore", "BiuCoreMQTT", "BiuApp"]),
    .testTarget(name: "BiuIntegrationTests", dependencies: ["BiuCore", "BiuApp"]),
  ]
)
