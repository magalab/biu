import BiuCore
import Foundation
import XCTest

@testable import BiuCoreGRPC

final class GRPCRemoteAcceptanceTests: XCTestCase {
  private func requiredEnvironment(_ name: String) throws -> String {
    guard let value = ProcessInfo.processInfo.environment[name], !value.isEmpty else {
      throw XCTSkip("Set \(name) to run this opt-in acceptance test")
    }
    return value
  }

  private func remoteEndpoint() throws -> URL {
    try XCTUnwrap(
      URL(string: try requiredEnvironment("BIU_GRPC_REMOTE_ENDPOINT")),
      "BIU_GRPC_REMOTE_ENDPOINT must be a valid URL")
  }

  private func remoteProtoPath() throws -> String {
    try requiredEnvironment("BIU_GRPC_REMOTE_PROTO")
  }

  private func requiredURL(_ name: String) throws -> URL {
    try XCTUnwrap(
      URL(string: try requiredEnvironment(name)),
      "\(name) must be a valid URL")
  }

  func testGrpcbinDefaultTargetUnaryWithSimpleMessage() async throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["BIU_RUN_GRPC_REMOTE_ACCEPTANCE"] == "1",
      "Set BIU_RUN_GRPC_REMOTE_ACCEPTANCE=1 to run the external endpoint acceptance test")
    let endpoint = try remoteEndpoint()
    let protoPath = try remoteProtoPath()
    let resolver = GRPCSchemaResolver()
    let catalog = try await resolver.resolve(
      .localProto(files: [URL(fileURLWithPath: protoPath)]))
    let method = try catalog.method(service: "grpcbin.GRPCBin", method: "DummyUnary")
    let client = GRPCDynamicClient(codec: GRPCDynamicMessageCodec(registry: catalog.registry))

    let result = try await client.unary(
      endpoint: endpoint,
      method: method,
      requestJSON: #"{"f_string":"biu-default-simple"}"#,
      deadlineMilliseconds: 5_000)
    XCTAssertTrue(result.responseJSON.contains("biu-default-simple"))
  }

  func testGrpcbinDefaultTargetUnaryFieldCompatibility() async throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["BIU_RUN_GRPC_REMOTE_ACCEPTANCE"] == "1",
      "Set BIU_RUN_GRPC_REMOTE_ACCEPTANCE=1 to run the external endpoint acceptance test")
    let endpoint = try remoteEndpoint()
    let protoPath = try remoteProtoPath()
    let resolver = GRPCSchemaResolver()
    let catalog = try await resolver.resolve(
      .localProto(files: [URL(fileURLWithPath: protoPath)]))
    let method = try catalog.method(service: "grpcbin.GRPCBin", method: "DummyUnary")
    let requests = [
      ("string", #"{"f_string":"biu-field-string"}"#),
      ("int32", #"{"f_int32":42}"#),
      ("enum", #"{"f_enum":"ENUM_1"}"#),
      ("nested", #"{"f_sub":{"f_string":"nested"}}"#),
      ("repeated", #"{"f_int32s":[1,2,3]}"#),
    ]

    for (label, request) in requests {
      do {
        let client = GRPCDynamicClient(
          codec: GRPCDynamicMessageCodec(registry: catalog.registry))
        _ = try await client.unary(
          endpoint: endpoint, method: method, requestJSON: request, deadlineMilliseconds: 1_000)
      } catch {
        XCTFail("grpcbin field compatibility failed for \(label): \(error)")
      }
    }
  }

  func testGrpcbinDefaultTargetUnaryCombinedFieldCompatibility() async throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["BIU_RUN_GRPC_REMOTE_ACCEPTANCE"] == "1",
      "Set BIU_RUN_GRPC_REMOTE_ACCEPTANCE=1 to run the external endpoint acceptance test")
    let endpoint = try remoteEndpoint()
    let protoPath = try remoteProtoPath()
    let resolver = GRPCSchemaResolver()
    let catalog = try await resolver.resolve(
      .localProto(files: [URL(fileURLWithPath: protoPath)]))
    let method = try catalog.method(service: "grpcbin.GRPCBin", method: "DummyUnary")
    let requests = [
      ("string+int32", #"{"f_string":"combined","f_int32":42}"#),
      ("+enum", #"{"f_string":"combined","f_int32":42,"f_enum":"ENUM_1"}"#),
      (
        "+nested",
        #"{"f_string":"combined","f_int32":42,"f_enum":"ENUM_1","f_sub":{"f_string":"nested"}}"#
      ),
      (
        "+repeated",
        #"{"f_string":"combined","f_int32":42,"f_enum":"ENUM_1","f_sub":{"f_string":"nested"},"f_int32s":[1,2,3]}"#
      ),
    ]

    for (label, request) in requests {
      do {
        let client = GRPCDynamicClient(
          codec: GRPCDynamicMessageCodec(registry: catalog.registry))
        _ = try await client.unary(
          endpoint: endpoint, method: method, requestJSON: request, deadlineMilliseconds: 1_000)
      } catch {
        XCTFail("grpcbin combined field compatibility failed for \(label): \(error)")
      }
    }
  }

  func testGrpcbinDefaultTargetServerStreamingAcceptance() async throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["BIU_RUN_GRPC_REMOTE_ACCEPTANCE"] == "1",
      "Set BIU_RUN_GRPC_REMOTE_ACCEPTANCE=1 to run the external endpoint acceptance test")
    let endpoint = try remoteEndpoint()
    let protoPath = try remoteProtoPath()
    let resolver = GRPCSchemaResolver()
    let catalog = try await resolver.resolve(
      .localProto(files: [URL(fileURLWithPath: protoPath)]))
    let method = try catalog.method(
      service: "grpcbin.GRPCBin", method: "DummyServerStream")
    let client = GRPCDynamicClient(codec: GRPCDynamicMessageCodec(registry: catalog.registry))

    let result = try await client.serverStreaming(
      endpoint: endpoint,
      method: method,
      requestJSON: #"{"f_string":"biu-server-stream"}"#,
      deadlineMilliseconds: 15_000)
    XCTAssertEqual(result.responseMessages.count, 10)
  }

  func testGrpcbinDefaultTargetServerStreamingCancellationRetainsMessages() async throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["BIU_RUN_GRPC_REMOTE_ACCEPTANCE"] == "1",
      "Set BIU_RUN_GRPC_REMOTE_ACCEPTANCE=1 to run the external endpoint acceptance test")
    let endpoint = try remoteEndpoint()
    let protoPath = try remoteProtoPath()
    let resolver = GRPCSchemaResolver()
    let catalog = try await resolver.resolve(
      .localProto(files: [URL(fileURLWithPath: protoPath)]))
    let method = try catalog.method(
      service: "grpcbin.GRPCBin", method: "DummyServerStream")
    let client = GRPCDynamicClient(codec: GRPCDynamicMessageCodec(registry: catalog.registry))
    let received = AsyncStream<GRPCStreamingMessage>.makeStream()
    let request = Task {
      try await client.serverStreaming(
        endpoint: endpoint,
        method: method,
        requestJSON: #"{"f_string":"biu-server-stream-cancel"}"#,
        deadlineMilliseconds: 15_000,
        onMessage: { message in
          received.continuation.yield(message)
        })
    }
    defer {
      request.cancel()
      received.continuation.finish()
    }

    var iterator = received.stream.makeAsyncIterator()
    let firstMessage = await iterator.next()
    let secondMessage = await iterator.next()
    let first = try XCTUnwrap(firstMessage)
    let second = try XCTUnwrap(secondMessage)
    XCTAssertTrue(first.responseJSON.contains("biu-server-stream-cancel"))
    XCTAssertTrue(second.responseJSON.contains("biu-server-stream-cancel"))

    request.cancel()
    do {
      _ = try await request.value
      XCTFail("Expected the remote server-streaming request to be cancelled")
    } catch is CancellationError {
      // Expected. The callback delivered the messages before cancellation.
    }
  }

  func testBiuTLSAuthFixtureWithExplicitCA() async throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["BIU_RUN_GRPC_REMOTE_ACCEPTANCE"] == "1",
      "Set BIU_RUN_GRPC_REMOTE_ACCEPTANCE=1 to run the external endpoint acceptance test")
    let caPath = try XCTUnwrap(
      ProcessInfo.processInfo.environment["BIU_GRPC_TLS_AUTH_CA"],
      "Set BIU_GRPC_TLS_AUTH_CA to the fixture CA certificate path")
    let authorization = try requiredEnvironment("BIU_GRPC_AUTHORIZATION")
    let endpoint = try requiredURL("BIU_GRPC_TLS_AUTH_ENDPOINT")
    let protoPath =
      ProcessInfo.processInfo.environment["BIU_GRPC_TLS_AUTH_PROTO"]
      ?? "Tests/Fixtures/GRPCTLSAuth/acceptance.proto"
    let caBytes = try Data(contentsOf: URL(fileURLWithPath: caPath))
    let resolver = GRPCSchemaResolver()
    let catalog = try await resolver.resolve(
      .localProto(
        files: [URL(fileURLWithPath: protoPath)],
        importPaths: [URL(fileURLWithPath: "Tests/Fixtures/GRPCTLSAuth")]),
      customCACertificatePEM: caBytes)
    let client = GRPCDynamicClient(
      codec: GRPCDynamicMessageCodec(registry: catalog.registry),
      customCACertificatePEM: caBytes)
    let unary = try catalog.method(service: "biu.acceptance.Acceptance", method: "Unary")
    let authenticated = try catalog.method(
      service: "biu.acceptance.Acceptance", method: "Authenticated")
    let imported = try catalog.method(
      service: "biu.acceptance.Acceptance", method: "Imported")
    let invalid = try catalog.method(service: "biu.acceptance.Acceptance", method: "Invalid")
    let serverStream = try catalog.method(
      service: "biu.acceptance.Acceptance", method: "ServerStream")
    let request = #"{"value":"biu-tls","shared":{"source":"swift","traceId":"remote-1"}}"#

    let unaryResult = try await client.unary(
      endpoint: endpoint, method: unary, requestJSON: request, deadlineMilliseconds: 5_000)
    XCTAssertTrue(unaryResult.responseJSON.contains(#""kind" : "RESULT_OK""#))
    XCTAssertTrue(
      unaryResult.responseJSON.contains(#""note" : "strict TLS and trailers verified""#))

    let authResult = try await client.unary(
      endpoint: endpoint,
      method: authenticated,
      requestJSON: request,
      metadata: [GRPCMetadataField(name: "authorization", value: authorization)],
      deadlineMilliseconds: 5_000)
    XCTAssertTrue(authResult.responseJSON.contains(#""kind" : "RESULT_AUTHENTICATED""#))
    XCTAssertEqual(
      authResult.trailingMetadata,
      [GRPCMetadataItem(name: "x-biu-acceptance", value: "auth-verified")])

    let importedResult = try await client.unary(
      endpoint: endpoint, method: imported, requestJSON: request, deadlineMilliseconds: 5_000)
    XCTAssertTrue(importedResult.responseJSON.contains(#""code" : 200"#))
    XCTAssertTrue(importedResult.responseJSON.contains(#""traceId" : "remote-1""#))

    do {
      _ = try await client.unary(
        endpoint: endpoint, method: invalid, requestJSON: request, deadlineMilliseconds: 5_000)
      XCTFail("Expected the TLS fixture to return INVALID_ARGUMENT")
    } catch let error as GRPCClientError {
      guard case .rpcFailure(let code, _) = error else {
        return XCTFail("Unexpected gRPC error: \(error)")
      }
      XCTAssertEqual(code, 3)
    }

    let received = AsyncStream<GRPCStreamingMessage>.makeStream()
    let requestTask = Task {
      try await client.serverStreaming(
        endpoint: endpoint,
        method: serverStream,
        requestJSON: request,
        deadlineMilliseconds: 10_000,
        onMessage: { message in
          received.continuation.yield(message)
        })
    }
    defer {
      requestTask.cancel()
      received.continuation.finish()
    }

    var iterator = received.stream.makeAsyncIterator()
    let firstMessage = await iterator.next()
    let secondMessage = await iterator.next()
    XCTAssertNotNil(firstMessage)
    XCTAssertNotNil(secondMessage)
    requestTask.cancel()
    do {
      _ = try await requestTask.value
      XCTFail("Expected the TLS server-streaming request to be cancelled")
    } catch is CancellationError {
      // Expected. The callback delivered messages before cancellation.
    }
  }

  func testGrpcbinDefaultTargetClientStreamingAcceptance() async throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["BIU_RUN_GRPC_REMOTE_ACCEPTANCE"] == "1",
      "Set BIU_RUN_GRPC_REMOTE_ACCEPTANCE=1 to run the external endpoint acceptance test")
    let endpoint = try remoteEndpoint()
    let protoPath = try remoteProtoPath()
    let resolver = GRPCSchemaResolver()
    let catalog = try await resolver.resolve(
      .localProto(files: [URL(fileURLWithPath: protoPath)]))
    let method = try catalog.method(
      service: "grpcbin.GRPCBin", method: "DummyClientStream")
    let client = GRPCDynamicClient(codec: GRPCDynamicMessageCodec(registry: catalog.registry))

    let result = try await client.clientStreaming(
      endpoint: endpoint,
      method: method,
      requestJSONs: (1...10).map { "{\"f_string\":\"biu-client-stream-\($0)\"}" },
      deadlineMilliseconds: 5_000)
    XCTAssertTrue(result.responseJSON.contains("biu-client-stream-10"))
  }

  func testGrpcbinPlaintextReflectionAndStreamingAcceptance() async throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["BIU_RUN_GRPC_REMOTE_ACCEPTANCE"] == "1",
      "Set BIU_RUN_GRPC_REMOTE_ACCEPTANCE=1 to run the external endpoint acceptance test")
    let endpoint = try remoteEndpoint()
    let protoPath = try remoteProtoPath()
    let resolver = GRPCSchemaResolver()
    let localCatalog = try await resolver.resolve(
      .localProto(files: [URL(fileURLWithPath: protoPath)]))
    let client = GRPCDynamicClient(codec: GRPCDynamicMessageCodec(registry: localCatalog.registry))

    let unary = try localCatalog.method(service: "grpcbin.GRPCBin", method: "DummyUnary")
    let serverStream = try localCatalog.method(
      service: "grpcbin.GRPCBin", method: "DummyServerStream")
    let clientStream = try localCatalog.method(
      service: "grpcbin.GRPCBin", method: "DummyClientStream")
    let request = """
      {
        "f_string": "biu-acceptance",
        "f_int32": 42,
        "f_enum": "ENUM_1",
        "f_sub": { "f_string": "nested" },
        "f_int32s": [1, 2, 3]
      }
      """

    let unaryResult = try await client.unary(
      endpoint: endpoint, method: unary, requestJSON: request, deadlineMilliseconds: 5_000)
    XCTAssertTrue(unaryResult.responseJSON.contains("biu-acceptance"))

    let serverResult = try await client.serverStreaming(
      endpoint: endpoint, method: serverStream, requestJSON: request, deadlineMilliseconds: 15_000)
    XCTAssertEqual(serverResult.responseMessages.count, 10)
    XCTAssertTrue(serverResult.responseMessages.allSatisfy { $0.json.contains("biu-acceptance") })

    let clientResult = try await client.clientStreaming(
      endpoint: endpoint,
      method: clientStream,
      requestJSONs: (1...10).map { "{\"f_string\":\"biu-acceptance-\($0)\"}" },
      deadlineMilliseconds: 5_000)
    XCTAssertTrue(clientResult.responseJSON.contains("biu-acceptance-10"))

    let reflectionConfiguration = GRPCRequestConfiguration(
      endpoint: endpoint.absoluteString, schemaKind: .serverReflection)
    let reflectionInput = try GRPCSchemaSourceLoader().input(
      for: reflectionConfiguration, workspaceRoot: nil)
    let reflectionCatalog = try await resolver.resolve(reflectionInput)
    XCTAssertNotNil(reflectionCatalog.service(named: "grpcbin.GRPCBin"))
  }

  func testReflectionFixtureSupportsTLSAuthenticationDeadlineAndCancellation() async throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["BIU_RUN_GRPC_REFLECTION_FIXTURE"] == "1",
      "Set BIU_RUN_GRPC_REFLECTION_FIXTURE=1 to run the TLS Reflection fixture acceptance test")
    let endpoint = try requiredURL("BIU_GRPC_REFLECTION_ENDPOINT")
    let authorization = try requiredEnvironment("BIU_GRPC_REFLECTION_AUTHORIZATION")
    let caBytes: Data?
    if let caPath = ProcessInfo.processInfo.environment["BIU_GRPC_REFLECTION_CA"] {
      caBytes = try Data(contentsOf: URL(fileURLWithPath: caPath))
    } else {
      // An omitted CA exercises the platform trust store with a publicly trusted certificate.
      caBytes = nil
    }
    let metadata = [GRPCMetadataField(name: "authorization", value: authorization)]
    let resolver = GRPCSchemaResolver()
    let reflectionInput = GRPCSchemaInput.serverReflection(
      endpoint: endpoint, metadata: metadata, deadlineMilliseconds: 2_000)
    let catalog = try await resolver.resolve(
      reflectionInput, customCACertificatePEM: caBytes, cache: nil)
    XCTAssertNotNil(catalog.service(named: "fixture.v1.EchoService"))
    XCTAssertNotNil(catalog.service(named: "fixture.v1.UtilityService"))

    let codec = GRPCDynamicMessageCodec(registry: catalog.registry)
    let client = GRPCDynamicClient(codec: codec, customCACertificatePEM: caBytes)
    let echo = try catalog.method(service: "fixture.v1.EchoService", method: "Echo")
    let stream = try catalog.method(service: "fixture.v1.EchoService", method: "Stream")
    let unaryResult = try await client.unary(
      endpoint: endpoint,
      method: echo,
      requestJSON: #"{"message":"biu-reflection-tls"}"#,
      metadata: metadata,
      deadlineMilliseconds: 2_000)
    XCTAssertTrue(unaryResult.responseJSON.contains("biu-reflection-tls"))
    XCTAssertTrue(
      unaryResult.initialMetadata.contains {
        $0.name == "x-fixture" && $0.value == "grpc-reflection"
      })

    let streamResult = try await client.serverStreaming(
      endpoint: endpoint,
      method: stream,
      requestJSON: #"{"message":"biu-reflection-stream","repeat":2}"#,
      metadata: metadata,
      deadlineMilliseconds: 2_000)
    XCTAssertEqual(streamResult.responseMessages.count, 2)

    do {
      _ = try await resolver.resolve(
        .serverReflection(endpoint: endpoint, deadlineMilliseconds: 2_000),
        customCACertificatePEM: caBytes,
        cache: nil)
      XCTFail("Expected Reflection without authorization metadata to fail")
    } catch let error as GRPCSchemaError {
      guard case .reflectionFailure(let code, _) = error else {
        return XCTFail("Unexpected Reflection error: \(error)")
      }
      XCTAssertEqual(code, 16)
    }

    do {
      _ = try await resolver.resolve(
        .serverReflection(
          endpoint: endpoint, metadata: metadata, deadlineMilliseconds: 50),
        customCACertificatePEM: caBytes,
        cache: nil)
      XCTFail("Expected the delayed Reflection request to exceed its deadline")
    } catch let error as GRPCSchemaError {
      guard case .reflectionFailure(let code, _) = error else {
        return XCTFail("Unexpected Reflection deadline error: \(error)")
      }
      XCTAssertEqual(code, 4)
    }

    let cancellationTask = Task {
      try await resolver.resolve(
        reflectionInput, customCACertificatePEM: caBytes, cache: nil)
    }
    try await Task.sleep(for: .milliseconds(50))
    cancellationTask.cancel()
    do {
      _ = try await cancellationTask.value
      XCTFail("Expected the Reflection request to be cancelled")
    } catch is CancellationError {
      // Expected.
    }
  }

  func testReflectionFixtureSchemaCacheHitAndReloadAcceptance() async throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["BIU_RUN_GRPC_REFLECTION_FIXTURE"] == "1",
      "Set BIU_RUN_GRPC_REFLECTION_FIXTURE=1 to run the TLS Reflection cache acceptance test")
    let endpoint = try requiredURL("BIU_GRPC_REFLECTION_ENDPOINT")
    let authorization = try requiredEnvironment("BIU_GRPC_REFLECTION_AUTHORIZATION")
    let caBytes: Data?
    if let caPath = ProcessInfo.processInfo.environment["BIU_GRPC_REFLECTION_CA"] {
      caBytes = try Data(contentsOf: URL(fileURLWithPath: caPath))
    } else {
      caBytes = nil
    }
    let metadata = [GRPCMetadataField(name: "authorization", value: authorization)]
    let input = GRPCSchemaInput.serverReflection(
      endpoint: endpoint, metadata: metadata, deadlineMilliseconds: 2_000)
    let cache = GRPCSchemaCache(maxEntries: 2, maxBytes: 2 * 1024 * 1024)
    let resolver = GRPCSchemaResolver()

    let initialCatalog = try await resolver.resolve(
      input,
      customCACertificatePEM: caBytes,
      cache: cache,
      cachePolicy: .reload)
    XCTAssertNotNil(initialCatalog.service(named: "fixture.v1.EchoService"))
    let initialEntryCount = await cache.entryCount
    XCTAssertEqual(initialEntryCount, 1)

    // The cache key intentionally excludes the deadline. A deliberately unusable deadline makes
    // this assertion fail if the second resolve accidentally opens a network request.
    let cachedInput = GRPCSchemaInput.serverReflection(
      endpoint: endpoint, metadata: metadata, deadlineMilliseconds: 0)
    let cachedCatalog = try await resolver.resolve(
      cachedInput,
      customCACertificatePEM: caBytes,
      cache: cache,
      cachePolicy: .useCache)
    XCTAssertEqual(cachedCatalog.fingerprint, initialCatalog.fingerprint)
    XCTAssertNotNil(cachedCatalog.service(named: "fixture.v1.UtilityService"))

    let reloadedCatalog = try await resolver.resolve(
      input,
      customCACertificatePEM: caBytes,
      cache: cache,
      cachePolicy: .reload)
    XCTAssertEqual(reloadedCatalog.fingerprint, initialCatalog.fingerprint)
    XCTAssertNotNil(reloadedCatalog.service(named: "fixture.v1.EchoService"))
    let finalEntryCount = await cache.entryCount
    XCTAssertEqual(finalEntryCount, 1)
  }

}
