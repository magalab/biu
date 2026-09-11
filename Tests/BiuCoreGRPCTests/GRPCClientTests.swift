import BiuCore
import Foundation
import GRPCCore
import SwiftProtobuf
import XCTest

@testable import BiuCoreGRPC

final class GRPCClientTests: XCTestCase {
  func testUnaryUsesInjectedExecutorAndDecodesResponseAndMetadata() async throws {
    let (root, catalog) = try await makeCatalog()
    defer { try? FileManager.default.removeItem(at: root) }

    let method = try catalog.method(service: "demo.Echo", method: "Unary")
    let codec = GRPCDynamicMessageCodec(registry: catalog.registry)
    let response = try await codec.decodeJSON(
      #"{"value":"ok"}"#, using: method.responseDescriptor)
    let responseBytes = try codec.encodeBinary(response)
    var initialMetadata = Metadata()
    initialMetadata.addString("trace-123", forKey: "x-trace-id")
    let executor = StubCallExecutor(
      unaryResult: GRPCRawUnaryResult(
        response: Array(responseBytes), initialMetadata: initialMetadata,
        trailingMetadata: Metadata()))
    let client = GRPCDynamicClient(codec: codec, executorFactory: { _ in executor })

    let result = try await client.unary(
      endpoint: URL(string: "http://localhost:50051")!, method: method, requestJSON: "{}")

    XCTAssertEqual(result.responseBytes, responseBytes)
    XCTAssertEqual(result.responseJSON, "{\n  \"value\" : \"ok\"\n}")
    XCTAssertEqual(
      result.initialMetadata, [GRPCMetadataItem(name: "x-trace-id", value: "trace-123")])
  }

  func testServerStreamingUsesInjectedExecutorAndPreservesMessageOrder() async throws {
    let (root, catalog) = try await makeCatalog()
    defer { try? FileManager.default.removeItem(at: root) }

    let method = try catalog.method(service: "demo.Echo", method: "Stream")
    let codec = GRPCDynamicMessageCodec(registry: catalog.registry)
    let first = try await responseBytes(value: "first", method: method, codec: codec)
    let second = try await responseBytes(value: "second", method: method, codec: codec)
    let executor = StubCallExecutor(
      streamingResult: GRPCRawStreamingResult(
        responses: [first, second], initialMetadata: Metadata(), trailingMetadata: Metadata()))
    let client = GRPCDynamicClient(codec: codec, executorFactory: { _ in executor })

    let result = try await client.serverStreaming(
      endpoint: URL(string: "http://localhost:50051")!, method: method, requestJSON: "{}")

    XCTAssertEqual(result.responseMessages.map(\.bytes), [first, second])
    XCTAssertEqual(
      result.responseMessages.map(\.json),
      ["{\n  \"value\" : \"first\"\n}", "{\n  \"value\" : \"second\"\n}"])
  }

  func testServerStreamingForwardsDecodedMessagesThroughInjectedExecutor() async throws {
    let (root, catalog) = try await makeCatalog()
    defer { try? FileManager.default.removeItem(at: root) }

    let method = try catalog.method(service: "demo.Echo", method: "Stream")
    let codec = GRPCDynamicMessageCodec(registry: catalog.registry)
    let first = try await responseBytes(value: "first", method: method, codec: codec)
    let second = try await responseBytes(value: "second", method: method, codec: codec)
    let executor = StubCallExecutor(
      streamingResult: GRPCRawStreamingResult(
        responses: [first, second], initialMetadata: Metadata(), trailingMetadata: Metadata()))
    let client = GRPCDynamicClient(codec: codec, executorFactory: { _ in executor })
    let received = MessageCollector()

    let result = try await client.serverStreaming(
      endpoint: URL(string: "http://localhost:50051")!, method: method, requestJSON: "{}",
      onMessage: { message in
        received.append(message)
      })

    XCTAssertEqual(received.messages.map(\.responseBytes), [first, second])
    XCTAssertEqual(
      received.messages.map(\.responseJSON),
      ["{\n  \"value\" : \"first\"\n}", "{\n  \"value\" : \"second\"\n}"])
    XCTAssertEqual(result.responseMessages.map { $0.bytes }, [first, second])
  }

  func testClientStreamingUsesInjectedExecutorAndEncodesEveryRequest() async throws {
    let (root, catalog) = try await makeCatalog()
    defer { try? FileManager.default.removeItem(at: root) }

    let method = try catalog.method(service: "demo.Echo", method: "Collect")
    let codec = GRPCDynamicMessageCodec(registry: catalog.registry)
    let response = try await codec.decodeJSON(
      #"{"value":"collected"}"#, using: method.responseDescriptor)
    let executor = ClientStreamingStubExecutor(
      result: GRPCRawUnaryResult(
        response: Array(try codec.encodeBinary(response)),
        initialMetadata: Metadata(), trailingMetadata: Metadata()))
    let client = GRPCDynamicClient(codec: codec, executorFactory: { _ in executor })

    let result = try await client.clientStreaming(
      endpoint: URL(string: "http://localhost:50051")!, method: method,
      requestJSONs: [#"{"value":"one"}"#, #"{"value":"two"}"#])

    XCTAssertEqual(result.responseJSON, "{\n  \"value\" : \"collected\"\n}")
    let requests = await executor.requests
    XCTAssertEqual(requests.count, 2)
    XCTAssertTrue(requests.allSatisfy { !$0.isEmpty })
  }

  func testClientStreamingCancellationPropagatesThroughInjectedExecutor() async throws {
    let (root, catalog) = try await makeCatalog()
    defer { try? FileManager.default.removeItem(at: root) }

    let method = try catalog.method(service: "demo.Echo", method: "Collect")
    let client = GRPCDynamicClient(
      codec: GRPCDynamicMessageCodec(registry: catalog.registry),
      executorFactory: { _ in DelayingClientStreamingCallExecutor() })
    let task = Task {
      try await client.clientStreaming(
        endpoint: URL(string: "http://localhost:50051")!, method: method,
        requestJSONs: [#"{"value":"one"}"#])
    }

    try await Task.sleep(for: .milliseconds(20))
    task.cancel()

    do {
      _ = try await task.value
      XCTFail("Expected client-streaming cancellation to propagate")
    } catch is CancellationError {
      // Expected.
    } catch {
      XCTFail("Unexpected error: \(error)")
    }
  }

  func testClientPassesResponseLimitToCallOptions() async throws {
    let (root, catalog) = try await makeCatalog()
    defer { try? FileManager.default.removeItem(at: root) }

    let method = try catalog.method(service: "demo.Echo", method: "Unary")
    let executor = OptionsCapturingCallExecutor(
      result: GRPCRawUnaryResult(
        response: [], initialMetadata: Metadata(), trailingMetadata: Metadata()))
    let client = GRPCDynamicClient(
      codec: GRPCDynamicMessageCodec(registry: catalog.registry), executorFactory: { _ in executor }
    )

    _ = try await client.unary(
      endpoint: URL(string: "http://localhost:50051")!, method: method, requestJSON: "{}",
      maxResponseBytes: 123)

    let options = await executor.options
    let forwardedLimit = await executor.maxResponseBytes
    XCTAssertEqual(options?.maxResponseMessageBytes, 123)
    XCTAssertEqual(forwardedLimit, 123)
  }

  func testTransportDefaultsPlaintextEndpointsToPort80() {
    XCTAssertEqual(
      GRPCNIOCallExecutor.defaultPort(for: URL(string: "http://localhost")!), 80)
    XCTAssertEqual(
      GRPCNIOCallExecutor.defaultPort(for: URL(string: "https://localhost")!), 443)
  }

  func testSharedTransportPayloadLimitUsesResponseLimitWhenRequestLimitIsUnset() {
    var options = CallOptions.defaults
    options.maxRequestMessageBytes = nil

    XCTAssertEqual(
      GRPCNIOCallExecutor.sharedPayloadLimit(
        options: options, maxResponseBytes: 10 * 1024 * 1024),
      10 * 1024 * 1024)
  }

  func testSharedTransportPayloadLimitPreservesLargerRequestLimit() {
    var options = CallOptions.defaults
    options.maxRequestMessageBytes = 100 * 1024 * 1024

    XCTAssertEqual(
      GRPCNIOCallExecutor.sharedPayloadLimit(
        options: options, maxResponseBytes: 10 * 1024 * 1024),
      100 * 1024 * 1024)
  }

  func testUnaryRejectsResponseLargerThanConfiguredLimit() async throws {
    let (root, catalog) = try await makeCatalog()
    defer { try? FileManager.default.removeItem(at: root) }

    let method = try catalog.method(service: "demo.Echo", method: "Unary")
    let codec = GRPCDynamicMessageCodec(registry: catalog.registry)
    let executor = StubCallExecutor(
      unaryResult: GRPCRawUnaryResult(
        response: [1, 2], initialMetadata: Metadata(), trailingMetadata: Metadata()))
    let client = GRPCDynamicClient(codec: codec, executorFactory: { _ in executor })

    do {
      _ = try await client.unary(
        endpoint: URL(string: "http://localhost:50051")!, method: method, requestJSON: "{}",
        maxResponseBytes: 1)
      XCTFail("Expected the response size limit to be enforced")
    } catch let error as GRPCClientError {
      guard case .responseTooLarge(let actual, let limit) = error else {
        return XCTFail("Unexpected gRPC error: \(error)")
      }
      XCTAssertEqual(actual, 2)
      XCTAssertEqual(limit, 1)
    }
  }

  func testServerStreamingRejectsResponsesBeyondConfiguredLimit() async throws {
    let (root, catalog) = try await makeCatalog()
    defer { try? FileManager.default.removeItem(at: root) }

    let method = try catalog.method(service: "demo.Echo", method: "Stream")
    let executor = StubCallExecutor(
      streamingResult: GRPCRawStreamingResult(
        responses: [Data([1]), Data([2])], initialMetadata: Metadata(),
        trailingMetadata: Metadata()))
    let client = GRPCDynamicClient(
      codec: GRPCDynamicMessageCodec(registry: catalog.registry),
      executorFactory: { _ in executor })

    do {
      _ = try await client.serverStreaming(
        endpoint: URL(string: "http://localhost:50051")!, method: method, requestJSON: "{}",
        maxResponseBytes: 1)
      XCTFail("Expected the response size limit to be enforced")
    } catch let error as GRPCClientError {
      guard case .responseTooLarge(let actual, let limit) = error else {
        return XCTFail("Unexpected gRPC error: \(error)")
      }
      XCTAssertEqual(actual, 2)
      XCTAssertEqual(limit, 1)
    }
  }

  func testUnaryRejectsReservedMetadataBeforeOpeningTransport() async throws {
    let (root, catalog) = try await makeCatalog()
    defer { try? FileManager.default.removeItem(at: root) }

    let method = try catalog.method(service: "demo.Echo", method: "Unary")
    let executor = StubCallExecutor(
      unaryResult: GRPCRawUnaryResult(
        response: [], initialMetadata: Metadata(), trailingMetadata: Metadata()))
    let client = GRPCDynamicClient(
      codec: GRPCDynamicMessageCodec(registry: catalog.registry),
      executorFactory: { _ in executor })

    do {
      _ = try await client.unary(
        endpoint: URL(string: "http://localhost:50051")!, method: method, requestJSON: "{}",
        metadata: [GRPCMetadataField(name: "grpc-timeout", value: "1")])
      XCTFail("Expected reserved metadata to be rejected")
    } catch let error as GRPCClientError {
      guard case .invalidMetadata = error else {
        return XCTFail("Unexpected gRPC error: \(error)")
      }
    }
  }

  func testUnaryCancellationPropagatesThroughInjectedExecutor() async throws {
    let (root, catalog) = try await makeCatalog()
    defer { try? FileManager.default.removeItem(at: root) }

    let method = try catalog.method(service: "demo.Echo", method: "Unary")
    let client = GRPCDynamicClient(
      codec: GRPCDynamicMessageCodec(registry: catalog.registry),
      executorFactory: { _ in DelayingCallExecutor() })
    let task = Task {
      try await client.unary(
        endpoint: URL(string: "http://localhost:50051")!, method: method, requestJSON: "{}")
    }

    try await Task.sleep(for: .milliseconds(20))
    task.cancel()

    do {
      _ = try await task.value
      XCTFail("Expected cancellation to propagate")
    } catch is CancellationError {
      // Expected.
    } catch {
      XCTFail("Unexpected error: \(error)")
    }
  }

  func testReflectionUsesInjectedExecutorForServiceAndDescriptorRequests() async throws {
    let descriptorData = try makeDescriptor().serializedData()
    let listResponse = serviceListResponse("demo.Echo")
    let descriptorResponse = fileDescriptorResponse(descriptorData)
    let executor = ReflectionStubExecutor(
      firstResponse: listResponse, secondResponse: descriptorResponse)
    let client = GRPCReflectionClient(executorFactory: { _ in executor })

    let descriptorSet = try await client.fetchDescriptorSet(
      endpoint: URL(string: "http://localhost:50051")!)

    XCTAssertEqual(descriptorSet.file.map(\.name), ["echo.proto"])
    let requestCount = await executor.requestCount
    XCTAssertEqual(requestCount, 2)
  }

  func testReflectionForwardsMetadataAndDeadline() async throws {
    let descriptorData = try makeDescriptor().serializedData()
    let executor = ReflectionStubExecutor(
      firstResponse: serviceListResponse("demo.Echo"),
      secondResponse: fileDescriptorResponse(descriptorData))
    let client = GRPCReflectionClient(executorFactory: { _ in executor })

    _ = try await client.fetchDescriptorSet(
      endpoint: URL(string: "https://localhost:50051")!,
      metadata: [GRPCMetadataField(name: "authorization", value: "Bearer fixture-token")],
      deadlineMilliseconds: 321)

    let metadata = await executor.metadata
    XCTAssertEqual(metadata?.first?.key, "authorization")
    XCTAssertEqual(metadata?.first?.value.encoded(), "Bearer fixture-token")
    let timeout = await executor.options?.timeout
    XCTAssertEqual(timeout?.components.seconds, 0)
    XCTAssertEqual(timeout?.components.attoseconds, 321_000_000_000_000_000)
  }

  func testReflectionMapsExecutorRPCFailureToSchemaFailure() async throws {
    let client = GRPCReflectionClient(executorFactory: { _ in
      ReflectionFailureExecutor(error: .rpcFailure(code: 16, message: "authentication required"))
    })

    do {
      _ = try await client.fetchDescriptorSet(endpoint: URL(string: "http://localhost:50051")!)
      XCTFail("Expected the Reflection RPC failure to be mapped")
    } catch let error as GRPCSchemaError {
      XCTAssertEqual(
        error,
        .reflectionFailure(
          code: 16, message: "list_services: authentication required"))
    }
  }

  func testReflectionSchemaReloadBypassesCacheAndReplacesDescriptor() async throws {
    let initialDescriptor = try makeDescriptor(methodName: "Unary").serializedData()
    let refreshedDescriptor = try makeDescriptor(methodName: "Updated").serializedData()
    let executor = ReflectionSequenceExecutor(
      responses: [
        [serviceListResponse("demo.Echo")],
        [fileDescriptorResponse(initialDescriptor)],
        [serviceListResponse("demo.Echo")],
        [fileDescriptorResponse(refreshedDescriptor)],
      ])
    let reflectionClient = GRPCReflectionClient(executorFactory: { _ in executor })
    let resolver = GRPCSchemaResolver(reflectionClientFactory: { _ in reflectionClient })
    let cache = GRPCSchemaCache(maxEntries: 2, maxBytes: 1024 * 1024)
    let endpoint = URL(string: "http://localhost:50051")!
    let input = GRPCSchemaInput.serverReflection(endpoint: endpoint)

    let initial = try await resolver.resolve(input, cache: cache)
    _ = try initial.method(service: "demo.Echo", method: "Unary")
    let cached = try await resolver.resolve(input, cache: cache)
    _ = try cached.method(service: "demo.Echo", method: "Unary")
    let cachedRequestCount = await executor.requestCount
    XCTAssertEqual(cachedRequestCount, 2)

    let refreshed = try await resolver.resolve(
      input, cache: cache, cachePolicy: .reload)
    _ = try refreshed.method(service: "demo.Echo", method: "Updated")
    XCTAssertThrowsError(try refreshed.method(service: "demo.Echo", method: "Unary"))
    let refreshedRequestCount = await executor.requestCount
    XCTAssertEqual(refreshedRequestCount, 4)

    let refreshedFromCache = try await resolver.resolve(input, cache: cache)
    _ = try refreshedFromCache.method(service: "demo.Echo", method: "Updated")
    let finalRequestCount = await executor.requestCount
    XCTAssertEqual(finalRequestCount, 4)
  }

  func testReflectionCancellationPropagatesFromTheTransport() async throws {
    let client = GRPCReflectionClient(executorFactory: { _ in CancellationReflectionExecutor() })
    let task = Task {
      try await client.fetchDescriptorSet(endpoint: URL(string: "http://localhost:50051")!)
    }
    try await Task.sleep(for: .milliseconds(20))
    task.cancel()

    do {
      _ = try await task.value
      XCTFail("Expected the reflection request to be cancelled")
    } catch is CancellationError {
      // Expected.
    }
  }

  func testReflectionDeduplicatesServicesBeforeFetchingDescriptors() async throws {
    let descriptorData = try makeDescriptor().serializedData()
    let listResponse = serviceListResponse(["demo.Echo", "demo.Echo"])
    let executor = ReflectionStubExecutor(
      firstResponse: listResponse, secondResponse: fileDescriptorResponse(descriptorData))
    let client = GRPCReflectionClient(executorFactory: { _ in executor })

    _ = try await client.fetchDescriptorSet(endpoint: URL(string: "http://localhost:50051")!)

    let requestCount = await executor.requestCount
    XCTAssertEqual(requestCount, 2)
  }

  func testReflectionEnforcesServiceAndPendingFileLimits() async throws {
    let descriptorData = try makeDescriptor(
      dependencies: (0...2).map { "dependency\($0).proto" }
    ).serializedData()
    let executor = ReflectionStubExecutor(
      firstResponse: serviceListResponse("demo.Echo"),
      secondResponse: fileDescriptorResponse(descriptorData))
    let limits = GRPCReflectionLimits(
      maxServices: 2, maxDescriptors: 10, maxPendingFiles: 2, maxDescriptorBytes: 1024,
      maxRequests: 10)
    let client = GRPCReflectionClient(executorFactory: { _ in executor }, limits: limits)

    do {
      _ = try await client.fetchDescriptorSet(endpoint: URL(string: "http://localhost:50051")!)
      XCTFail("Expected the pending file limit to be enforced")
    } catch let error as GRPCSchemaError {
      XCTAssertEqual(
        error, .reflectionLimitExceeded(resource: "pending file count", limit: 2))
    }
  }

  func testReflectionEnforcesServiceLimitBeforeFetchingDescriptors() async throws {
    let executor = ReflectionStubExecutor(
      firstResponse: serviceListResponse(["demo.One", "demo.Two", "demo.Three"]),
      secondResponse: Data())
    let limits = GRPCReflectionLimits(
      maxServices: 2, maxDescriptors: 10, maxPendingFiles: 10, maxDescriptorBytes: 1024,
      maxRequests: 10)
    let client = GRPCReflectionClient(executorFactory: { _ in executor }, limits: limits)

    do {
      _ = try await client.fetchDescriptorSet(endpoint: URL(string: "http://localhost:50051")!)
      XCTFail("Expected the service limit to be enforced")
    } catch let error as GRPCSchemaError {
      XCTAssertEqual(error, .reflectionLimitExceeded(resource: "service count", limit: 2))
    }
    let requestCount = await executor.requestCount
    XCTAssertEqual(requestCount, 1)
  }

  func testReflectionEnforcesDescriptorByteLimit() async throws {
    let descriptorData = try makeDescriptor().serializedData()
    let executor = ReflectionStubExecutor(
      firstResponse: serviceListResponse("demo.Echo"),
      secondResponse: fileDescriptorResponse(descriptorData))
    let limits = GRPCReflectionLimits(
      maxServices: 10, maxDescriptors: 10, maxPendingFiles: 10,
      maxDescriptorBytes: descriptorData.count - 1, maxRequests: 10)
    let client = GRPCReflectionClient(executorFactory: { _ in executor }, limits: limits)

    do {
      _ = try await client.fetchDescriptorSet(endpoint: URL(string: "http://localhost:50051")!)
      XCTFail("Expected the descriptor byte limit to be enforced")
    } catch let error as GRPCSchemaError {
      XCTAssertEqual(
        error,
        .reflectionLimitExceeded(resource: "descriptor bytes", limit: descriptorData.count - 1))
    }
  }

  func testReflectionEnforcesResponseLimit() async throws {
    let executor = ReflectionStubExecutor(firstResponse: Data([1, 2]), secondResponse: Data())
    let client = GRPCReflectionClient(executorFactory: { _ in executor })

    do {
      _ = try await client.fetchDescriptorSet(
        endpoint: URL(string: "http://localhost:50051")!, maxResponseBytes: 1)
      XCTFail("Expected the reflection response size limit to be enforced")
    } catch let error as GRPCClientError {
      guard case .responseTooLarge(let actual, let limit) = error else {
        return XCTFail("Unexpected gRPC error: \(error)")
      }
      XCTAssertEqual(actual, 2)
      XCTAssertEqual(limit, 1)
    }
  }

  private func makeCatalog() async throws -> (URL, GRPCSchemaCatalog) {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-grpc-client-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let proto = root.appendingPathComponent("echo.proto")
    try Data(
      """
      syntax = "proto3";
      package demo;

      message Request { string value = 1; }
      message Reply { string value = 1; }

      service Echo {
        rpc Unary(Request) returns (Reply);
        rpc Stream(Request) returns (stream Reply);
        rpc Collect(stream Request) returns (Reply);
      }
      """.utf8
    ).write(to: proto)
    return (root, try await GRPCSchemaResolver().resolve(.localProto(files: [proto])))
  }

  private func responseBytes(
    value: String, method: GRPCMethodDescriptor, codec: GRPCDynamicMessageCodec
  ) async throws -> Data {
    let response = try await codec.decodeJSON(
      "{\"value\":\"\(value)\"}", using: method.responseDescriptor)
    return try codec.encodeBinary(response)
  }

  private func makeDescriptor(
    methodName: String = "Unary", dependencies: [String] = []
  ) -> Google_Protobuf_FileDescriptorProto {
    var request = Google_Protobuf_DescriptorProto()
    request.name = "Request"
    var reply = Google_Protobuf_DescriptorProto()
    reply.name = "Reply"

    var method = Google_Protobuf_MethodDescriptorProto()
    method.name = methodName
    method.inputType = ".demo.Request"
    method.outputType = ".demo.Reply"
    var service = Google_Protobuf_ServiceDescriptorProto()
    service.name = "Echo"
    service.method = [method]

    var file = Google_Protobuf_FileDescriptorProto()
    file.name = "echo.proto"
    file.package = "demo"
    file.messageType = [request, reply]
    file.service = [service]
    file.dependency = dependencies
    return file
  }

  private func serviceListResponse(_ serviceName: String) -> Data {
    serviceListResponse([serviceName])
  }

  private func serviceListResponse(_ serviceNames: [String]) -> Data {
    let listServicesResponse = serviceNames.map { serviceName in
      let name = lengthDelimitedField(number: 1, value: Data(serviceName.utf8))
      let serviceResponse = lengthDelimitedField(number: 1, value: name)
      return lengthDelimitedField(number: 1, value: serviceResponse)
    }.reduce(into: Data()) { result, serviceResponse in
      result.append(serviceResponse)
    }
    return lengthDelimitedField(number: 6, value: listServicesResponse)
  }

  private func fileDescriptorResponse(_ descriptor: Data) -> Data {
    let descriptorEntry = lengthDelimitedField(number: 1, value: descriptor)
    return lengthDelimitedField(number: 4, value: descriptorEntry)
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

private enum TestExecutorError: Error, Sendable {
  case unexpectedCall
}

private final class MessageCollector: @unchecked Sendable {
  private let lock = NSLock()
  private var storage = [GRPCStreamingMessage]()

  var messages: [GRPCStreamingMessage] {
    lock.lock()
    defer { lock.unlock() }
    return storage
  }

  func append(_ message: GRPCStreamingMessage) {
    lock.lock()
    storage.append(message)
    lock.unlock()
  }
}

private protocol GRPCExecutorStubBase: GRPCCallExecutor {}

extension GRPCExecutorStubBase {
  fileprivate func unary(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawUnaryResult {
    throw TestExecutorError.unexpectedCall
  }

  fileprivate func serverStreaming(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int, onMessage: @escaping @Sendable (Data) async throws -> Void
  ) async throws -> GRPCRawStreamingResult {
    throw TestExecutorError.unexpectedCall
  }

  fileprivate func clientStreaming(
    descriptor: MethodDescriptor, requests: [Data], metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawUnaryResult {
    throw TestExecutorError.unexpectedCall
  }

  fileprivate func bidirectionalStreaming(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> [Data] {
    throw TestExecutorError.unexpectedCall
  }
}

private struct StubCallExecutor: GRPCExecutorStubBase {
  let unaryResult: GRPCRawUnaryResult?
  let streamingResult: GRPCRawStreamingResult?

  init(
    unaryResult: GRPCRawUnaryResult? = nil,
    streamingResult: GRPCRawStreamingResult? = nil
  ) {
    self.unaryResult = unaryResult
    self.streamingResult = streamingResult
  }

  func unary(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawUnaryResult {
    guard let unaryResult else { throw TestExecutorError.unexpectedCall }
    return unaryResult
  }

  func serverStreaming(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int, onMessage: @escaping @Sendable (Data) async throws -> Void
  ) async throws -> GRPCRawStreamingResult {
    guard let streamingResult else { throw TestExecutorError.unexpectedCall }
    for response in streamingResult.responses {
      try await onMessage(response)
    }
    return streamingResult
  }

}

private struct DelayingCallExecutor: GRPCExecutorStubBase {
  func unary(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawUnaryResult {
    try await Task.sleep(for: .seconds(3600))
    return GRPCRawUnaryResult(
      response: [], initialMetadata: Metadata(), trailingMetadata: Metadata())
  }

}

private actor OptionsCapturingCallExecutor: GRPCExecutorStubBase {
  let result: GRPCRawUnaryResult
  private(set) var options: CallOptions?
  private(set) var maxResponseBytes: Int?

  init(result: GRPCRawUnaryResult) {
    self.result = result
  }

  func unary(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawUnaryResult {
    self.options = options
    self.maxResponseBytes = maxResponseBytes
    return result
  }

}

private actor ReflectionStubExecutor: GRPCExecutorStubBase {
  let firstResponse: Data
  let secondResponse: Data
  private(set) var requestCount = 0
  private(set) var metadata: Metadata?
  private(set) var options: CallOptions?

  init(firstResponse: Data, secondResponse: Data) {
    self.firstResponse = firstResponse
    self.secondResponse = secondResponse
  }

  func bidirectionalStreaming(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> [Data] {
    requestCount += 1
    self.metadata = metadata
    self.options = options
    return requestCount == 1 ? [firstResponse] : [secondResponse]
  }
}

private actor ReflectionSequenceExecutor: GRPCExecutorStubBase {
  let responses: [[Data]]
  private(set) var requestCount = 0

  init(responses: [[Data]]) {
    self.responses = responses
  }

  func bidirectionalStreaming(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> [Data] {
    guard requestCount < responses.count else { throw TestExecutorError.unexpectedCall }
    defer { requestCount += 1 }
    return responses[requestCount]
  }
}

private struct ReflectionFailureExecutor: GRPCExecutorStubBase {
  let error: GRPCClientError

  func bidirectionalStreaming(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> [Data] {
    throw error
  }
}

private struct CancellationReflectionExecutor: GRPCExecutorStubBase {
  func bidirectionalStreaming(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> [Data] {
    try await Task.sleep(for: .seconds(60))
    return []
  }
}

private actor ClientStreamingStubExecutor: GRPCExecutorStubBase {
  let result: GRPCRawUnaryResult
  private(set) var requests = [Data]()

  init(result: GRPCRawUnaryResult) {
    self.result = result
  }

  func clientStreaming(
    descriptor: MethodDescriptor, requests: [Data], metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawUnaryResult {
    self.requests = requests
    return result
  }

}

private struct DelayingClientStreamingCallExecutor: GRPCExecutorStubBase {
  func clientStreaming(
    descriptor: MethodDescriptor, requests: [Data], metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawUnaryResult {
    try await Task.sleep(for: .seconds(60))
    return GRPCRawUnaryResult(
      response: [], initialMetadata: Metadata(), trailingMetadata: Metadata())
  }
}
