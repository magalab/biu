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

      message Request {}
      message Reply { string value = 1; }

      service Echo {
        rpc Unary(Request) returns (Reply);
        rpc Stream(Request) returns (stream Reply);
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
    dependencies: [String] = []
  ) -> Google_Protobuf_FileDescriptorProto {
    var request = Google_Protobuf_DescriptorProto()
    request.name = "Request"
    var reply = Google_Protobuf_DescriptorProto()
    reply.name = "Reply"

    var method = Google_Protobuf_MethodDescriptorProto()
    method.name = "Unary"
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

private struct StubCallExecutor: GRPCCallExecutor {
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
    maxResponseBytes: Int
  ) async throws -> GRPCRawStreamingResult {
    guard let streamingResult else { throw TestExecutorError.unexpectedCall }
    return streamingResult
  }

  func bidirectionalStreaming(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> [Data] {
    throw TestExecutorError.unexpectedCall
  }
}

private struct DelayingCallExecutor: GRPCCallExecutor {
  func unary(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawUnaryResult {
    try await Task.sleep(for: .seconds(3600))
    return GRPCRawUnaryResult(
      response: [], initialMetadata: Metadata(), trailingMetadata: Metadata())
  }

  func serverStreaming(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawStreamingResult {
    throw TestExecutorError.unexpectedCall
  }

  func bidirectionalStreaming(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> [Data] {
    throw TestExecutorError.unexpectedCall
  }
}

private actor OptionsCapturingCallExecutor: GRPCCallExecutor {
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

  func serverStreaming(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawStreamingResult {
    throw TestExecutorError.unexpectedCall
  }

  func bidirectionalStreaming(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> [Data] {
    throw TestExecutorError.unexpectedCall
  }
}

private actor ReflectionStubExecutor: GRPCCallExecutor {
  let firstResponse: Data
  let secondResponse: Data
  private(set) var requestCount = 0

  init(firstResponse: Data, secondResponse: Data) {
    self.firstResponse = firstResponse
    self.secondResponse = secondResponse
  }

  func unary(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawUnaryResult {
    throw TestExecutorError.unexpectedCall
  }

  func serverStreaming(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawStreamingResult {
    throw TestExecutorError.unexpectedCall
  }

  func bidirectionalStreaming(
    descriptor: MethodDescriptor, request: Data, metadata: Metadata, options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> [Data] {
    requestCount += 1
    return requestCount == 1 ? [firstResponse] : [secondResponse]
  }
}
