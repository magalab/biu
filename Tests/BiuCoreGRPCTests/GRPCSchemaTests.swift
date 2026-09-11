import BiuCore
import Foundation
import SwiftProtoReflect
import SwiftProtobuf
import XCTest

@testable import BiuCoreGRPC

final class GRPCSchemaTests: XCTestCase {
  func testWorkspaceProtoModificationRefreshesCatalogAndFingerprint() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let proto = root.appendingPathComponent("schema.proto")
    let original = """
      syntax = "proto3";
      package fixture;
      message Request {}
      message Reply { string value = 1; }
      service Echo { rpc Original(Request) returns (Reply); }
      """
    try original.write(to: proto, atomically: true, encoding: .utf8)
    var configuration = GRPCRequestConfiguration(endpoint: "http://localhost:50051")
    configuration.protoFiles = ["schema.proto"]
    let loader = GRPCSchemaSourceLoader()
    let resolver = GRPCSchemaResolver()
    let first = try await resolver.resolve(
      loader.input(for: configuration, workspaceRoot: root))
    _ = try first.method(service: "fixture.Echo", method: "Original")
    try original.replacingOccurrences(of: "Original", with: "Updated")
      .write(to: proto, atomically: true, encoding: .utf8)
    let second = try await resolver.resolve(
      loader.input(for: configuration, workspaceRoot: root))
    XCTAssertNotEqual(first.fingerprint, second.fingerprint)
    _ = try second.method(service: "fixture.Echo", method: "Updated")
    XCTAssertThrowsError(try second.method(service: "fixture.Echo", method: "Original"))
  }

  func testSchemaFileWatcherDetectsSelectedAndImportedProtoChanges() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-grpc-schema-watcher-\(UUID().uuidString)")
    let imports = root.appendingPathComponent("imports", isDirectory: true)
    let proto = root.appendingPathComponent("schema.proto")
    let siblingImport = root.appendingPathComponent("sibling.proto")
    let imported = imports.appendingPathComponent("common.proto")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: imports, withIntermediateDirectories: true)
    try Data("syntax = \"proto3\"; message Schema {}".utf8).write(to: proto)
    try Data("syntax = \"proto3\"; message Sibling {}".utf8).write(to: siblingImport)
    try Data("syntax = \"proto3\"; message Common {}".utf8).write(to: imported)

    let watcher = GRPCSchemaFileWatcher(
      input: .localProto(files: [proto], importPaths: [imports]))
    let initialChange = await watcher.poll()
    XCTAssertFalse(initialChange)

    try Data("syntax = \"proto3\"; message ChangedSibling {}".utf8).write(to: siblingImport)
    let siblingFileChanged = await watcher.poll()
    XCTAssertTrue(siblingFileChanged)
    let afterSiblingFileChange = await watcher.poll()
    XCTAssertFalse(afterSiblingFileChange)

    try Data("syntax = \"proto3\"; message ChangedSchema {}".utf8).write(to: proto)
    let selectedFileChanged = await watcher.poll()
    XCTAssertTrue(selectedFileChanged)
    let afterSelectedFileChange = await watcher.poll()
    XCTAssertFalse(afterSelectedFileChange)

    try Data("syntax = \"proto3\"; message ChangedCommon {}".utf8).write(to: imported)
    let importedFileChanged = await watcher.poll()
    XCTAssertTrue(importedFileChanged)

    try Data("syntax = \"proto3\"; message UpdatedCommon {}".utf8).write(to: imported)
    let sameSizeFileChanged = await watcher.poll()
    XCTAssertTrue(sameSizeFileChanged)

    try FileManager.default.removeItem(at: proto)
    let selectedFileDeleted = await watcher.poll()
    XCTAssertTrue(selectedFileDeleted)
  }

  func testLocalProtoSupportsImportedWellKnownTypesAndCanonicalJSON() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-grpc-wkt-\(UUID().uuidString)")
    let googleProtobuf = root.appendingPathComponent("google/protobuf", isDirectory: true)
    let serviceProto = root.appendingPathComponent("service.proto")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: googleProtobuf, withIntermediateDirectories: true)

    try Data(
      """
      syntax = "proto3";
      package google.protobuf;
      message Timestamp {
        int64 seconds = 1;
        int32 nanos = 2;
      }
      """.utf8
    ).write(to: googleProtobuf.appendingPathComponent("timestamp.proto"))
    try Data(
      """
      syntax = "proto3";
      package google.protobuf;
      message Duration {
        int64 seconds = 1;
        int32 nanos = 2;
      }
      """.utf8
    ).write(to: googleProtobuf.appendingPathComponent("duration.proto"))
    try Data(
      """
      syntax = "proto3";
      package google.protobuf;
      message Any {
        string type_url = 1;
        bytes value = 2;
      }
      """.utf8
    ).write(to: googleProtobuf.appendingPathComponent("any.proto"))
    try Data(
      """
      syntax = "proto3";
      package google.protobuf;
      message Struct {
        string marker = 1;
      }
      message ListValue {
        string marker = 1;
      }
      """.utf8
    ).write(to: googleProtobuf.appendingPathComponent("struct.proto"))
    try Data(
      """
      syntax = "proto3";
      package google.protobuf;
      message Int64Value {
        int64 value = 1;
      }
      """.utf8
    ).write(to: googleProtobuf.appendingPathComponent("wrappers.proto"))
    try Data(
      """
      syntax = "proto3";
      package compat;

      import "google/protobuf/any.proto";
      import "google/protobuf/duration.proto";
      import "google/protobuf/struct.proto";
      import "google/protobuf/timestamp.proto";
      import "google/protobuf/wrappers.proto";

      message Payload {
        string name = 1;
      }

      message Request {
        google.protobuf.Timestamp created_at = 1;
        google.protobuf.Duration timeout = 2;
        google.protobuf.Any payload = 3;
        int64 sequence = 4;
        bytes token = 5;
        google.protobuf.Struct attributes = 6;
        google.protobuf.ListValue items = 7;
        google.protobuf.Int64Value sequence_wrapper = 8;
      }

      message Reply {}
      service Compatibility {
        rpc Call(Request) returns (Reply);
      }
      """.utf8
    ).write(to: serviceProto)

    let catalog = try await GRPCSchemaResolver().resolve(
      .localProto(files: [serviceProto], importPaths: [root]))
    let method = try catalog.method(service: "compat.Compatibility", method: "Call")
    let codec = GRPCDynamicMessageCodec(registry: catalog.registry)
    do {
      _ = try await codec.decodeJSON(
        #"{"createdAt":42}"#, using: method.requestDescriptor)
      XCTFail("Expected a Timestamp type error")
    } catch let error as GRPCCodecError {
      guard case .invalidJSON(let message) = error else {
        return XCTFail("Expected an invalid JSON error, got \(error)")
      }
      XCTAssertTrue(message.contains("created_at"))
    }
    await assertJSONDecodeFails(
      #"{"timeout":42}"#, codec: codec, descriptor: method.requestDescriptor)
    await assertJSONDecodeFails(
      #"{"payload":"not-an-object"}"#, codec: codec, descriptor: method.requestDescriptor)
    await assertJSONDecodeFails(
      #"{"attributes":"not-an-object"}"#, codec: codec, descriptor: method.requestDescriptor)
    await assertJSONDecodeFails(
      #"{"items":{}}"#, codec: codec, descriptor: method.requestDescriptor)
    await assertJSONDecodeFails(
      #"{"sequenceWrapper":true}"#, codec: codec, descriptor: method.requestDescriptor)
    let request = try await codec.decodeJSON(
      """
      {
        "createdAt": "2026-09-10T12:34:56.123Z",
        "timeout": "1.250s",
        "payload": {
          "@type": "type.googleapis.com/compat.Payload",
          "name": "Biu"
        },
        "sequence": "42",
        "token": "AQI="
      }
      """,
      using: method.requestDescriptor)
    let encoded = try codec.encodeBinary(request)
    let decoded = try await codec.decodeBinary(encoded, using: method.requestDescriptor)
    let json = try await codec.encodeJSON(decoded, prettyPrinted: false)
    let object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    XCTAssertEqual(object["createdAt"] as? String, "2026-09-10T12:34:56.123Z")
    XCTAssertEqual(object["timeout"] as? String, "1.25s")
    XCTAssertEqual(object["sequence"] as? String, "42")
    XCTAssertEqual(object["token"] as? String, "AQI=")
    let payload = try XCTUnwrap(object["payload"] as? [String: Any])
    XCTAssertEqual(payload["@type"] as? String, "type.googleapis.com/compat.Payload")
    XCTAssertEqual(payload["name"] as? String, "Biu")
  }

  func testProto2DescriptorPreservesPresenceDefaultsAndPackedEncoding() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-grpc-proto2-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let proto = root.appendingPathComponent("legacy.proto")
    try Data(
      """
      syntax = "proto2";
      package legacy;

      message Request {
        required string name = 1;
        optional int64 sequence = 2 [default = 7];
        repeated int32 values = 3 [packed = true];
      }

      message Reply {
        required string message = 1;
      }

      service Legacy {
        rpc Call(Request) returns (Reply);
      }
      """.utf8
    ).write(to: proto)

    let catalog = try await GRPCSchemaResolver().resolve(.localProto(files: [proto]))
    let method = try catalog.method(service: "legacy.Legacy", method: "Call")
    XCTAssertEqual(method.requestDescriptor.syntax, "proto2")
    let name = try XCTUnwrap(method.requestDescriptor.field(named: "name"))
    XCTAssertTrue(name.isRequired)
    let sequence = try XCTUnwrap(method.requestDescriptor.field(named: "sequence"))
    XCTAssertTrue(sequence.isOptional)
    XCTAssertEqual(sequence.defaultValue, .int(7))
    let values = try XCTUnwrap(method.requestDescriptor.field(named: "values"))
    XCTAssertTrue(values.isRepeated)
    XCTAssertTrue(values.effectiveIsPacked(syntax: method.requestDescriptor.syntax))

    let codec = GRPCDynamicMessageCodec(registry: catalog.registry)
    let message = try await codec.decodeJSON(
      #"{"name":"legacy","sequence":"42","values":[1,2,3]}"#,
      using: method.requestDescriptor)
    let encoded = try codec.encodeBinary(message)
    let decoded = try await codec.decodeBinary(encoded, using: method.requestDescriptor)
    let json = try await codec.encodeJSON(decoded, prettyPrinted: false)
    let object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    XCTAssertEqual(object["name"] as? String, "legacy")
    XCTAssertEqual(object["sequence"] as? String, "42")
    XCTAssertEqual(object["values"] as? [Int], [1, 2, 3])
  }

  func testProto2GroupDescriptorRoundTripsThroughJSONAndWire() async throws {
    let endpoint = URL(string: "http://group-\(UUID().uuidString).test")!
    let descriptorSet = makeProto2GroupDescriptorSet()
    let cache = GRPCSchemaCache(maxEntries: 1, maxBytes: 1024 * 1024)
    let cacheKey = GRPCSchemaCacheKey.make(
      endpoint: endpoint,
      metadata: [],
      customCACertificatePEM: nil,
      maxResponseBytes: 10 * 1024 * 1024)
    await cache.insert(try descriptorSet.serializedData(), for: cacheKey)

    let catalog = try await GRPCSchemaResolver().resolve(
      .serverReflection(endpoint: endpoint), cache: cache)
    let method = try catalog.method(service: "compat.Compatibility", method: "Call")
    let details = try XCTUnwrap(method.requestDescriptor.field(named: "details"))
    XCTAssertEqual(details.type, .group)
    XCTAssertEqual(
      details.typeName?.trimmingCharacters(in: CharacterSet(charactersIn: ".")),
      "compat.Request.Details")

    let codec = GRPCDynamicMessageCodec(registry: catalog.registry)
    let message = try await codec.decodeJSON(
      #"{"name":"legacy","details":{"note":"grouped","count":7}}"#,
      using: method.requestDescriptor)
    let encoded = try codec.encodeBinary(message)
    let decoded = try await codec.decodeBinary(encoded, using: method.requestDescriptor)
    let json = try await codec.encodeJSON(decoded, prettyPrinted: false)
    let object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    XCTAssertEqual(object["name"] as? String, "legacy")
    let detailsObject = try XCTUnwrap(object["details"] as? [String: Any])
    XCTAssertEqual(detailsObject["note"] as? String, "grouped")
    XCTAssertEqual(detailsObject["count"] as? Int, 7)
  }

  func testProto2ExtensionFieldRoundTripsThroughJSONAndWire() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-grpc-proto2-extension-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let proto = root.appendingPathComponent("extension.proto")
    try Data(
      """
      syntax = "proto2";
      package compat;

      message Request {
        required string name = 1;
        extensions 100 to 200;
      }

      extend Request {
        optional string trace_id = 100;
      }

      message Reply {}
      service Compatibility {
        rpc Call(Request) returns (Reply);
      }
      """.utf8
    ).write(to: proto)

    let catalog = try await GRPCSchemaResolver().resolve(.localProto(files: [proto]))
    let method = try catalog.method(service: "compat.Compatibility", method: "Call")
    let extensionField = try XCTUnwrap(method.requestDescriptor.extensions[100])
    XCTAssertEqual(extensionField.name, "trace_id")
    XCTAssertEqual(extensionField.jsonName, "traceId")

    let codec = GRPCDynamicMessageCodec(registry: catalog.registry)
    let message = try await codec.decodeJSON(
      #"{"name":"extended","traceId":"trace-100"}"#,
      using: method.requestDescriptor)
    let encoded = try codec.encodeBinary(message)
    let decoded = try await codec.decodeBinary(encoded, using: method.requestDescriptor)
    let json = try await codec.encodeJSON(decoded, prettyPrinted: false)
    let object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    XCTAssertEqual(object["name"] as? String, "extended")
    XCTAssertEqual(object["traceId"] as? String, "trace-100")
  }

  func testProto3OptionalUnsignedAndStrictJSONValidation() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-grpc-proto3-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let proto = root.appendingPathComponent("compat.proto")
    try Data(
      """
      syntax = "proto3";
      package compat;

      enum State {
        STATE_UNSPECIFIED = 0;
        STATE_READY = 1;
      }

      message Request {
        optional string nickname = 1;
        uint64 sequence = 2;
        State state = 3;
        oneof choice {
          string name = 4;
          int32 number = 5;
        }
      }

      message Reply {}
      service Compatibility {
        rpc Call(Request) returns (Reply);
      }
      """.utf8
    ).write(to: proto)

    let catalog = try await GRPCSchemaResolver().resolve(.localProto(files: [proto]))
    let method = try catalog.method(service: "compat.Compatibility", method: "Call")
    let nickname = try XCTUnwrap(method.requestDescriptor.field(named: "nickname"))
    XCTAssertTrue(nickname.proto3Optional)
    XCTAssertTrue(nickname.isOptional)
    let sequence = try XCTUnwrap(method.requestDescriptor.field(named: "sequence"))
    XCTAssertEqual(sequence.type, .uint64)
    let choiceFields = method.requestDescriptor.allFields().filter { $0.oneofIndex == 0 }
    XCTAssertEqual(choiceFields.map(\.name), ["name", "number"])

    let codec = GRPCDynamicMessageCodec(registry: catalog.registry)
    let message = try await codec.decodeJSON(
      #"{"nickname":"Biu","sequence":"18446744073709551615","state":"STATE_READY","name":"one"}"#,
      using: method.requestDescriptor)
    let encoded = try codec.encodeBinary(message)
    let json = try await codec.encodeJSON(
      try await codec.decodeBinary(encoded, using: method.requestDescriptor), prettyPrinted: false)
    let object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    XCTAssertEqual(object["sequence"] as? String, "18446744073709551615")
    XCTAssertEqual(object["name"] as? String, "one")

    await assertJSONDecodeFails(
      #"{"unknown":true}"#, codec: codec, descriptor: method.requestDescriptor)
    await assertJSONDecodeFails(
      #"{"sequence":true}"#, codec: codec, descriptor: method.requestDescriptor)
    await assertJSONDecodeFails(
      #"{"name":"one","number":2}"#, codec: codec, descriptor: method.requestDescriptor)
  }

  func testMissingProtoImportProducesRecoverableError() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-grpc-missing-import-\(UUID().uuidString)")
    let proto = root.appendingPathComponent("service.proto")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data(
      """
      syntax = "proto3";
      package compat;
      import "missing.proto";
      message Request {}
      message Reply {}
      service Compatibility {
        rpc Call(Request) returns (Reply);
      }
      """.utf8
    ).write(to: proto)

    do {
      _ = try await GRPCSchemaResolver().resolve(.localProto(files: [proto], importPaths: [root]))
      XCTFail("Expected missing proto import to fail")
    } catch let error as GRPCSchemaError {
      guard case .parseFailed(let path, let message) = error else {
        return XCTFail("Unexpected schema error: \(error)")
      }
      XCTAssertEqual(path, proto.path)
      XCTAssertFalse(message.isEmpty)
    }
  }

  func testSchemaCatalogReportsCompatibilityDiagnosticsWithoutBlockingMethods() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-grpc-schema-diagnostics-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let proto = root.appendingPathComponent("diagnostics.proto")
    try Data(
      """
      syntax = "proto2";
      package compat;
      option (company.file_flag) = "enabled";

      message Request {
        optional string name = 1;
      }

      message Reply {}
      service Compatibility {
        rpc Call(Request) returns (Reply);
      }
      """.utf8
    ).write(to: proto)

    let catalog = try await GRPCSchemaResolver().resolve(.localProto(files: [proto]))
    _ = try catalog.method(service: "compat.Compatibility", method: "Call")
    XCTAssertTrue(
      catalog.diagnostics.contains {
        $0.path == proto.lastPathComponent
          && $0.message.contains("company.file_flag")
          && $0.message.contains("does not affect")
      })
  }

  func testReflectionSchemaCacheUsesCachedDescriptorWithoutOpeningTransport() async throws {
    let endpoint = try XCTUnwrap(URL(string: "http://127.0.0.1:1"))
    let descriptorSet = makeCachedDescriptorSet()
    let cache = GRPCSchemaCache(maxEntries: 2, maxBytes: 1024 * 1024)
    let data = try descriptorSet.serializedData()
    let key = GRPCSchemaCacheKey.make(
      endpoint: endpoint,
      metadata: [],
      customCACertificatePEM: nil,
      maxResponseBytes: 10 * 1024 * 1024)
    await cache.insert(data, for: key)

    let catalog = try await GRPCSchemaResolver().resolve(
      .serverReflection(endpoint: endpoint), cache: cache)

    _ = try catalog.method(service: "cached.Echo", method: "Call")
    let cachedEntryCount = await cache.entryCount
    XCTAssertEqual(cachedEntryCount, 1)
  }

  func testReflectionSchemaCacheIsBoundedAndDoesNotKeyDisabledMetadata() async {
    let endpoint = URL(string: "http://localhost:50051")!
    let baseKey = GRPCSchemaCacheKey.make(
      endpoint: endpoint,
      metadata: [],
      customCACertificatePEM: nil,
      maxResponseBytes: 1024)
    let disabledKey = GRPCSchemaCacheKey.make(
      endpoint: endpoint,
      metadata: [GRPCMetadataField(name: "authorization", value: "secret", enabled: false)],
      customCACertificatePEM: nil,
      maxResponseBytes: 1024)
    let enabledKey = GRPCSchemaCacheKey.make(
      endpoint: endpoint,
      metadata: [GRPCMetadataField(name: "authorization", value: "secret")],
      customCACertificatePEM: nil,
      maxResponseBytes: 1024)
    let otherEndpointKey = GRPCSchemaCacheKey.make(
      endpoint: URL(string: "http://localhost:50052")!, metadata: [],
      customCACertificatePEM: nil, maxResponseBytes: 1024)
    let customCAKey = GRPCSchemaCacheKey.make(
      endpoint: endpoint, metadata: [], customCACertificatePEM: Data("ca".utf8),
      maxResponseBytes: 1024)
    let otherLimitKey = GRPCSchemaCacheKey.make(
      endpoint: endpoint, metadata: [], customCACertificatePEM: nil,
      maxResponseBytes: 2048)
    XCTAssertEqual(baseKey, disabledKey)
    XCTAssertNotEqual(baseKey, enabledKey)
    XCTAssertNotEqual(baseKey, otherEndpointKey)
    XCTAssertNotEqual(baseKey, customCAKey)
    XCTAssertNotEqual(baseKey, otherLimitKey)

    let cache = GRPCSchemaCache(maxEntries: 2, maxBytes: 4)
    await cache.insert(Data([1, 2]), for: baseKey)
    await cache.insert(Data([3, 4]), for: enabledKey)
    _ = await cache.data(for: baseKey)
    let evictedKey = GRPCSchemaCacheKey.make(
      endpoint: endpoint,
      metadata: [GRPCMetadataField(name: "x-request-id", value: "3")],
      customCACertificatePEM: nil,
      maxResponseBytes: 1024)
    await cache.insert(Data([5, 6]), for: evictedKey)

    let retainedBase = await cache.data(for: baseKey)
    let evictedEnabled = await cache.data(for: enabledKey)
    let retainedNewest = await cache.data(for: evictedKey)
    XCTAssertNotNil(retainedBase)
    XCTAssertNil(evictedEnabled)
    XCTAssertNotNil(retainedNewest)

    await cache.removeAll()
    let finalEntryCount = await cache.entryCount
    XCTAssertEqual(finalEntryCount, 0)
  }

  func testReflectionFailuresExposeStatusNamesAndRecoverySuggestions() {
    let unavailable = GRPCSchemaError.reflectionFailure(code: 12, message: "unimplemented")
    XCTAssertTrue(unavailable.localizedDescription.contains("UNIMPLEMENTED"))
    XCTAssertEqual(
      unavailable.reflectionRecoverySuggestionKey,
      "grpc.reflection.recovery.unavailable")

    let denied = GRPCSchemaError.reflectionFailure(code: 7, message: "denied")
    XCTAssertEqual(
      denied.reflectionRecoverySuggestionKey,
      "grpc.reflection.recovery.permissionDenied")

    let authenticated = GRPCSchemaError.reflectionFailure(code: 16, message: "unauthenticated")
    XCTAssertEqual(
      authenticated.reflectionRecoverySuggestionKey,
      "grpc.reflection.recovery.authenticationFailed"
    )
  }

  private func assertJSONDecodeFails(
    _ json: String,
    codec: GRPCDynamicMessageCodec,
    descriptor: MessageDescriptor
  ) async {
    do {
      _ = try await codec.decodeJSON(json, using: descriptor)
      XCTFail("Expected protobuf JSON to be rejected: \(json)")
    } catch {
      // Expected validation failure.
    }
  }

  private func makeCachedDescriptorSet() -> Google_Protobuf_FileDescriptorSet {
    var request = Google_Protobuf_DescriptorProto()
    request.name = "Request"
    var reply = Google_Protobuf_DescriptorProto()
    reply.name = "Reply"

    var method = Google_Protobuf_MethodDescriptorProto()
    method.name = "Call"
    method.inputType = ".cached.Request"
    method.outputType = ".cached.Reply"
    var service = Google_Protobuf_ServiceDescriptorProto()
    service.name = "Echo"
    service.method = [method]

    var file = Google_Protobuf_FileDescriptorProto()
    file.name = "cached.proto"
    file.package = "cached"
    file.syntax = "proto3"
    file.messageType = [request, reply]
    file.service = [service]

    var descriptorSet = Google_Protobuf_FileDescriptorSet()
    descriptorSet.file = [file]
    return descriptorSet
  }

  private func makeProto2GroupDescriptorSet() -> Google_Protobuf_FileDescriptorSet {
    var note = Google_Protobuf_FieldDescriptorProto()
    note.name = "note"
    note.number = 3
    note.label = .optional
    note.type = .string

    var count = Google_Protobuf_FieldDescriptorProto()
    count.name = "count"
    count.number = 4
    count.label = .optional
    count.type = .int32

    var details = Google_Protobuf_DescriptorProto()
    details.name = "Details"
    details.field = [note, count]

    var name = Google_Protobuf_FieldDescriptorProto()
    name.name = "name"
    name.number = 1
    name.label = .required
    name.type = .string

    var group = Google_Protobuf_FieldDescriptorProto()
    group.name = "details"
    group.number = 2
    group.label = .optional
    group.type = .group
    group.typeName = ".compat.Request.Details"

    var request = Google_Protobuf_DescriptorProto()
    request.name = "Request"
    request.field = [name, group]
    request.nestedType = [details]

    var reply = Google_Protobuf_DescriptorProto()
    reply.name = "Reply"

    var method = Google_Protobuf_MethodDescriptorProto()
    method.name = "Call"
    method.inputType = ".compat.Request"
    method.outputType = ".compat.Reply"

    var service = Google_Protobuf_ServiceDescriptorProto()
    service.name = "Compatibility"
    service.method = [method]

    var file = Google_Protobuf_FileDescriptorProto()
    file.name = "group.proto"
    file.package = "compat"
    file.syntax = "proto2"
    file.messageType = [request, reply]
    file.service = [service]

    var descriptorSet = Google_Protobuf_FileDescriptorSet()
    descriptorSet.file = [file]
    return descriptorSet
  }

  func testRequestPanelExposesOnlyProtoAndReflectionSources() {
    XCTAssertEqual(GRPCSchemaKind.allCases, [.localProto, .serverReflection])
  }

  func testCallTypeSupportMatchesCurrentExecutionSurface() {
    let supported = GRPCCallType.allCases.filter(\.isSupportedByCurrentClient)
    XCTAssertEqual(supported, [.unary, .clientStreaming, .serverStreaming])
    XCTAssertFalse(GRPCCallType.bidirectionalStreaming.isSupportedByCurrentClient)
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

  func testLocalProtoRejectsGroupSyntaxBeforeParserCanMisencodeIt() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-grpc-proto2-group-source-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let proto = root.appendingPathComponent("group.proto")
    try Data(
      """
      syntax = "proto2";
      package compat;
      message Request {
        optional group Details = 1 {
          optional string note = 2;
        }
      }
      message Reply {}
      service Compatibility { rpc Call(Request) returns (Reply); }
      """.utf8
    ).write(to: proto)

    do {
      _ = try await GRPCSchemaResolver().resolve(.localProto(files: [proto]))
      XCTFail("Expected local proto group syntax to be rejected")
    } catch let error as GRPCSchemaError {
      guard case .unsupportedFeature(let path, let message) = error else {
        return XCTFail("Unexpected schema error: \(error)")
      }
      XCTAssertEqual(path, proto.path)
      XCTAssertTrue(message.contains("descriptor set or Server Reflection"))
    }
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
    XCTAssertThrowsError(
      try GRPCRequestConfiguration.validateMetadataName("trace-bin"))
    XCTAssertNoThrow(
      try GRPCRequestConfiguration.validateMetadataName("trace-bin", isBinary: true))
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
