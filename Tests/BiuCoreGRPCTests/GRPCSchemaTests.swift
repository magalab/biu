import BiuCore
import Foundation
import XCTest

@testable import BiuCoreGRPC

final class GRPCSchemaTests: XCTestCase {
  func testRequestPanelExposesOnlyProtoAndReflectionSources() {
    XCTAssertEqual(GRPCSchemaKind.allCases, [.localProto, .serverReflection])
  }

  func testLocalProtoBuildsServiceCatalogAndDynamicCodec() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let proto = root.appendingPathComponent("hello.proto")
    try Data(
      """
      syntax = "proto3";
      package demo;

      message HelloRequest {
        string name = 1;
      }

      message HelloReply {
        string greeting = 1;
      }

      service Greeter {
        rpc SayHello(HelloRequest) returns (HelloReply);
      }
      """.utf8
    ).write(to: proto)

    let catalog = try await GRPCSchemaResolver().resolve(
      .localProto(files: [proto]))
    XCTAssertEqual(catalog.services.map(\.name), ["demo.Greeter"])
    let method = try catalog.method(service: "demo.Greeter", method: "SayHello")
    XCTAssertEqual(method.callType, .unary)
    XCTAssertEqual(method.requestMessageName, "demo.HelloRequest")
    XCTAssertEqual(method.responseMessageName, "demo.HelloReply")

    let codec = GRPCDynamicMessageCodec(registry: catalog.registry)
    let request = try await codec.decodeJSON(
      "{\"name\":\"Biu\"}", using: method.requestDescriptor)
    let requestData = try codec.encodeBinary(request)
    XCTAssertFalse(requestData.isEmpty)
    let decoded = try await codec.decodeBinary(requestData, using: method.requestDescriptor)
    let json = try await codec.encodeJSON(decoded, prettyPrinted: false)
    let object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: String])
    XCTAssertEqual(object["name"], "Biu")
  }

  func testLocalProtoDiscoversAllStreamingCallTypes() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let proto = root.appendingPathComponent("streaming.proto")
    try Data(
      """
      syntax = "proto3";
      package demo;

      message Request {}
      message Reply {}

      service Streaming {
        rpc Unary(Request) returns (Reply);
        rpc Client(stream Request) returns (Reply);
        rpc Server(Request) returns (stream Reply);
        rpc Bidi(stream Request) returns (stream Reply);
      }
      """.utf8
    ).write(to: proto)

    let catalog = try await GRPCSchemaResolver().resolve(.localProto(files: [proto]))
    let service = try XCTUnwrap(catalog.service(named: "demo.Streaming"))
    XCTAssertEqual(service.methods.map(\.methodName), ["Bidi", "Client", "Server", "Unary"])
    XCTAssertEqual(
      service.methods.map(\.callType),
      [.bidirectionalStreaming, .clientStreaming, .serverStreaming, .unary])
  }

  func testMalformedProtoProducesARecoverableError() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let proto = root.appendingPathComponent("broken.proto")
    try Data("syntax = \"proto3\"; message Broken { string name = ; }".utf8).write(to: proto)

    do {
      _ = try await GRPCSchemaResolver().resolve(.localProto(files: [proto]))
      XCTFail("Expected malformed proto to fail")
    } catch let error as GRPCSchemaError {
      guard case .parseFailed(let path, _) = error else {
        return XCTFail("Unexpected schema error: \(error)")
      }
      XCTAssertEqual(path, proto.path)
    } catch {
      XCTFail("Unexpected error type: \(error)")
    }
  }

  func testAbsoluteProtoReferenceResolvesWithoutWorkspace() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let proto = root.appendingPathComponent("external.proto")
    try Data(
      """
      syntax = "proto3";
      package external;

      message Request {}
      message Reply {}

      service External {
        rpc Call(Request) returns (Reply);
      }
      """.utf8
    ).write(to: proto)

    let input = try GRPCSchemaSourceLoader().input(
      for: GRPCRequestConfiguration(protoFiles: [proto.path]), workspaceRoot: nil)
    let catalog = try await GRPCSchemaResolver().resolve(input)

    XCTAssertEqual(catalog.services.map(\.name), ["external.External"])
  }

  func testGRPCMetadataValidationRejectsReservedAndInvalidKeys() {
    XCTAssertThrowsError(
      try GRPCRequestConfiguration.validateMetadataName("grpc-timeout"))
    XCTAssertThrowsError(
      try GRPCRequestConfiguration.validateMetadataName("content-type"))
    XCTAssertThrowsError(
      try GRPCRequestConfiguration.validateMetadataName("authorization", isBinary: true))
    XCTAssertNoThrow(
      try GRPCRequestConfiguration.validateMetadataName("authorization"))
  }

  func testGRPCConfigurationRejectsNonPositiveDeadline() {
    let configuration = GRPCRequestConfiguration(
      protoFiles: ["hello.proto"], deadlineMilliseconds: 0)

    XCTAssertThrowsError(try configuration.validate()) { error in
      XCTAssertTrue(error.localizedDescription.contains("greater than zero"))
    }
  }

  func testGRPCConfigurationIgnoresDisabledMetadataDuringValidation() {
    let configuration = GRPCRequestConfiguration(
      protoFiles: ["hello.proto"],
      metadata: [GRPCMetadataField(name: "invalid key", value: "line\nfeed", enabled: false)])

    XCTAssertNoThrow(try configuration.validate())
  }

  func testSchemaSourceLoaderRejectsPathsOutsideWorkspace() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let configuration = GRPCRequestConfiguration(protoFiles: ["../outside.proto"])

    XCTAssertThrowsError(
      try GRPCSchemaSourceLoader().input(for: configuration, workspaceRoot: root)
    ) { error in
      guard case .pathEscapesWorkspace = error as? GRPCSchemaError else {
        return XCTFail("Expected workspace path error, got \(error)")
      }
    }
  }

  func testSchemaSourceLoaderRejectsWorkspaceSymlinkToOutside() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-grpc-schema-\(UUID().uuidString)")
    let outside = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-grpc-outside-\(UUID().uuidString)")
    defer {
      try? FileManager.default.removeItem(at: root)
      try? FileManager.default.removeItem(at: outside)
    }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    let outsideProto = outside.appendingPathComponent("outside.proto")
    try Data("syntax = \"proto3\";".utf8).write(to: outsideProto)
    try FileManager.default.createSymbolicLink(
      at: root.appendingPathComponent("linked.proto"), withDestinationURL: outsideProto)

    let configuration = GRPCRequestConfiguration(protoFiles: ["linked.proto"])
    XCTAssertThrowsError(
      try GRPCSchemaSourceLoader().input(for: configuration, workspaceRoot: root)
    ) { error in
      guard case .pathEscapesWorkspace = error as? GRPCSchemaError else {
        return XCTFail("Expected symlink path error, got \(error)")
      }
    }
  }

  func testReflectionServiceNamesDecodeNestedServiceResponses() {
    let names = ["fixture.v1.EchoService", "grpc.reflection.v1alpha.ServerReflection"]
    let listServicesResponse = names.map { name in
      let serviceResponse = lengthDelimitedField(number: 1, value: Data(name.utf8))
      return lengthDelimitedField(number: 1, value: serviceResponse)
    }.reduce(into: Data()) { result, serviceResponse in
      result.append(serviceResponse)
    }
    let response = lengthDelimitedField(number: 6, value: listServicesResponse)

    XCTAssertEqual(ReflectionWire.serviceNames(response), names)
  }

  private func lengthDelimitedField(number: Int, value: Data) -> Data {
    var result = Data([UInt8(number << 3 | 2)])
    result.append(varint(UInt64(value.count)))
    result.append(value)
    return result
  }

  private func varint(_ value: UInt64) -> Data {
    var value = value
    var result = Data()
    repeat {
      var byte = UInt8(value & 0x7f)
      value >>= 7
      if value != 0 { byte |= 0x80 }
      result.append(byte)
    } while value != 0
    return result
  }
}
