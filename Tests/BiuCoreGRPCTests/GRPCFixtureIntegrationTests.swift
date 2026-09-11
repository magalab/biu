import BiuCore
import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2Posix
import NIOSSL
import SwiftProtoReflect
import XCTest

@testable import BiuCoreGRPC

final class GRPCFixtureIntegrationTests: XCTestCase {
  func testLoopbackFixtureCoversUnaryStreamingMetadataAndStatus() async throws {
    let (root, catalog) = try await makeCatalog()
    defer { try? FileManager.default.removeItem(at: root) }

    try await withFixtureServer { endpoint in
      let codec = GRPCDynamicMessageCodec(registry: catalog.registry)
      let client = GRPCDynamicClient(codec: codec)
      let unary = try catalog.method(service: "fixture.Echo", method: "Echo")
      let stream = try catalog.method(service: "fixture.Echo", method: "Stream")
      let fail = try catalog.method(service: "fixture.Echo", method: "Fail")
      let unauthenticated = try catalog.method(
        service: "fixture.Echo", method: "Unauthenticated")
      let internalFailure = try catalog.method(service: "fixture.Echo", method: "Internal")
      let malformed = try catalog.method(service: "fixture.Echo", method: "Malformed")
      let collect = try catalog.method(service: "fixture.Echo", method: "Collect")

      do {
        _ = try await client.unary(
          endpoint: endpoint, method: unary, requestJSON: "{\"message\":")
        XCTFail("Expected malformed request JSON to fail before transport")
      } catch is GRPCCodecError {
        // Request validation happens before the fixture receives an RPC.
      }

      let unaryResult = try await client.unary(
        endpoint: endpoint,
        method: unary,
        requestJSON: #"{"message":"hello"}"#,
        metadata: [GRPCMetadataField(name: "x-request-id", value: "fixture-1")])
      XCTAssertTrue(unaryResult.responseJSON.contains(#""message" : "hello""#))
      XCTAssertTrue(unaryResult.responseJSON.contains(#""sequence" : 1"#))
      XCTAssertTrue(unaryResult.responseJSON.contains(#""kind" : "KIND_OK""#))
      XCTAssertTrue(unaryResult.responseJSON.contains(#""attributes" : {"#))
      XCTAssertTrue(unaryResult.responseJSON.contains(#""note" : "fixture note""#))
      XCTAssertTrue(unaryResult.responseJSON.contains(#""nested" : {"#))
      XCTAssertTrue(
        unaryResult.initialMetadata.contains {
          $0.name == "x-fixture" && $0.value == "grpc"
        })
      XCTAssertEqual(
        unaryResult.trailingMetadata,
        [GRPCMetadataItem(name: "x-fixture-status", value: "ok")])

      let collectedResult = try await client.clientStreaming(
        endpoint: endpoint,
        method: collect,
        requestJSONs: [#"{"message":"one"}"#, #"{"message":"two"}"#])
      XCTAssertTrue(collectedResult.responseJSON.contains(#""message" : "received 2""#))
      XCTAssertEqual(
        collectedResult.trailingMetadata,
        [GRPCMetadataItem(name: "x-fixture-status", value: "ok")])

      let streamResult = try await client.serverStreaming(
        endpoint: endpoint,
        method: stream,
        requestJSON: #"{"message":"hello","repeat":3}"#)
      XCTAssertEqual(streamResult.responseMessages.count, 3)
      XCTAssertTrue(streamResult.responseMessages[0].json.contains(#""sequence" : 1"#))
      XCTAssertTrue(streamResult.responseMessages[2].json.contains(#""sequence" : 3"#))
      XCTAssertTrue(
        streamResult.initialMetadata.contains {
          $0.name == "x-fixture" && $0.value == "grpc"
        })
      XCTAssertEqual(
        streamResult.trailingMetadata,
        [GRPCMetadataItem(name: "x-fixture-status", value: "ok")])

      do {
        _ = try await client.unary(
          endpoint: endpoint, method: fail, requestJSON: "{}")
        XCTFail("Expected the fixture to return INVALID_ARGUMENT")
      } catch let error as GRPCClientError {
        guard case .rpcFailure(let code, let message) = error else {
          return XCTFail("Unexpected gRPC error: \(error)")
        }
        XCTAssertEqual(code, 3)
        XCTAssertEqual(message, "fixture requested INVALID_ARGUMENT")
      }

      for (method, code, message) in [
        (unauthenticated, 16, "fixture requires authentication"),
        (internalFailure, 13, "fixture internal failure"),
      ] {
        do {
          _ = try await client.unary(endpoint: endpoint, method: method, requestJSON: "{}")
          XCTFail("Expected the fixture to return status \(code)")
        } catch let error as GRPCClientError {
          guard case .rpcFailure(let actualCode, let actualMessage) = error else {
            return XCTFail("Unexpected gRPC error: \(error)")
          }
          XCTAssertEqual(actualCode, code)
          XCTAssertEqual(actualMessage, message)
        }
      }

      do {
        _ = try await client.unary(endpoint: endpoint, method: malformed, requestJSON: "{}")
        XCTFail("Expected the fixture to return malformed response bytes")
      } catch let error as DeserializationError {
        XCTAssertEqual(error, .truncatedVarint)
      }
    }
  }

  func testLoopbackServerStreamingDeliversMessagesBeforeCancellation() async throws {
    let (root, catalog) = try await makeCatalog()
    defer { try? FileManager.default.removeItem(at: root) }

    try await withFixtureServer { endpoint in
      let method = try catalog.method(service: "fixture.Echo", method: "SlowStream")
      let client = GRPCDynamicClient(
        codec: GRPCDynamicMessageCodec(registry: catalog.registry))
      let received = AsyncStream<GRPCStreamingMessage>.makeStream()
      let request = Task {
        try await client.serverStreaming(
          endpoint: endpoint,
          method: method,
          requestJSON: "{}",
          deadlineMilliseconds: 2_000,
          onMessage: { message in
            received.continuation.yield(message)
          })
      }

      var iterator = received.stream.makeAsyncIterator()
      let first = await iterator.next()
      let second = await iterator.next()
      XCTAssertEqual(first?.responseJSON.contains(#""message" : "slow-1""#), true)
      XCTAssertEqual(second?.responseJSON.contains(#""message" : "slow-2""#), true)
      request.cancel()
      received.continuation.finish()

      do {
        _ = try await request.value
        XCTFail("Expected the server-streaming request to be cancelled")
      } catch is CancellationError {
        // Expected. The callback has already delivered the received messages.
      }
    }
  }

  func testLoopbackFixtureHonorsDeadline() async throws {
    let (root, catalog) = try await makeCatalog()
    defer { try? FileManager.default.removeItem(at: root) }

    try await withFixtureServer { endpoint in
      let codec = GRPCDynamicMessageCodec(registry: catalog.registry)
      let client = GRPCDynamicClient(codec: codec)
      let slow = try catalog.method(service: "fixture.Echo", method: "Slow")

      do {
        _ = try await client.unary(
          endpoint: endpoint,
          method: slow,
          requestJSON: "{}",
          deadlineMilliseconds: 25)
        XCTFail("Expected the fixture deadline to expire")
      } catch let error as GRPCClientError {
        guard case .rpcFailure(let code, _) = error else {
          return XCTFail("Unexpected gRPC deadline error: \(error)")
        }
        XCTAssertEqual(code, 4)
      }
    }
  }

  func testLoopbackFixtureCancelsAnAcceptedRequest() async throws {
    let (root, catalog) = try await makeCatalog()
    defer { try? FileManager.default.removeItem(at: root) }
    let accepted = AsyncStream<Void>.makeStream()
    defer { accepted.continuation.finish() }
    try await withFixtureServer(
      onSlowRequest: { accepted.continuation.yield(()) },
      body: { endpoint in
        let client = GRPCDynamicClient(
          codec: GRPCDynamicMessageCodec(registry: catalog.registry))
        let slow = try catalog.method(service: "fixture.Echo", method: "Slow")
        let request = Task {
          defer { accepted.continuation.finish() }
          return try await client.unary(
            endpoint: endpoint, method: slow, requestJSON: "{}", deadlineMilliseconds: 2_000)
        }
        defer { request.cancel() }
        var events = accepted.stream.makeAsyncIterator()
        let received: Void? = await events.next()
        XCTAssertNotNil(received, "The server must receive the request before cancellation")
        request.cancel()

        do {
          _ = try await request.value
          XCTFail("Expected the fixture request to be cancelled")
        } catch is CancellationError {
          // The task was cancelled before the transport completed.
        } catch {
          XCTFail("Unexpected gRPC cancellation error: \(error)")
        }
      })
  }

  func testLoopbackClientStreamingCancellationStopsInFlightRequest() async throws {
    let (root, catalog) = try await makeCatalog()
    defer { try? FileManager.default.removeItem(at: root) }
    let accepted = AsyncStream<Void>.makeStream()
    defer { accepted.continuation.finish() }

    try await withFixtureServer(
      onSlowRequest: { accepted.continuation.yield(()) },
      body: { endpoint in
        let client = GRPCDynamicClient(
          codec: GRPCDynamicMessageCodec(registry: catalog.registry))
        let slowCollect = try catalog.method(
          service: "fixture.Echo", method: "SlowCollect")
        let request = Task {
          try await client.clientStreaming(
            endpoint: endpoint,
            method: slowCollect,
            requestJSONs: [#"{"message":"one"}"#],
            deadlineMilliseconds: 2_000)
        }
        defer { request.cancel() }

        var events = accepted.stream.makeAsyncIterator()
        let received: Void? = await events.next()
        XCTAssertNotNil(received, "The server must receive the streaming request first")
        request.cancel()

        do {
          _ = try await request.value
          XCTFail("Expected the client-streaming request to be cancelled")
        } catch is CancellationError {
          // The task was cancelled while the server was delaying its response.
        } catch {
          XCTFail("Unexpected client-streaming cancellation error: \(error)")
        }
      })
  }

  func testTLSFixtureAcceptsTrustedCertificateAndRejectsUnknownCAAndWrongALPN() async throws {
    let (root, catalog) = try await makeCatalog()
    defer { try? FileManager.default.removeItem(at: root) }
    let certificate = root.appendingPathComponent("server.pem")
    let key = root.appendingPathComponent("server-key.pem")
    let config = root.appendingPathComponent("openssl.cnf")
    try """
    [req]
    distinguished_name = dn
    x509_extensions = extensions
    prompt = no
    [dn]
    CN = localhost
    [extensions]
    subjectAltName = IP:127.0.0.1,DNS:localhost
    basicConstraints = critical,CA:TRUE
    keyUsage = critical,digitalSignature,keyEncipherment,keyCertSign
    extendedKeyUsage = serverAuth
    """.write(to: config, atomically: true, encoding: .utf8)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
    process.arguments = [
      "req", "-x509", "-sha256", "-newkey", "rsa:2048", "-nodes", "-days", "1",
      "-config", config.path, "-keyout", key.path, "-out", certificate.path,
    ]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    XCTAssertEqual(process.terminationStatus, 0)
    let certificateBytes = Array(try Data(contentsOf: certificate))
    let keyBytes = Array(try Data(contentsOf: key))
    let security = HTTP2ServerTransport.Posix.TransportSecurity.tls(
      certificateChain: [.bytes(certificateBytes, format: .pem)],
      privateKey: .bytes(keyBytes, format: .pem),
      configure: { $0.requireALPN = true })

    try await withFixtureServer(security: security, scheme: "https", host: "localhost") {
      endpoint in
      let codec = GRPCDynamicMessageCodec(registry: catalog.registry)
      let method = try catalog.method(service: "fixture.Echo", method: "Echo")
      let trusted = GRPCDynamicClient(
        codec: codec, customCACertificatePEM: Data(certificateBytes))
      let response = try await trusted.unary(
        endpoint: endpoint, method: method, requestJSON: "{}",
        deadlineMilliseconds: 2_000)
      XCTAssertFalse(response.responseBytes.isEmpty)

      var tls = TLSConfiguration.makeClientConfiguration()
      tls.trustRoots = .certificates([
        try NIOSSLCertificate(bytes: certificateBytes, format: .pem)
      ])
      tls.applicationProtocols = ["http/1.1"]
      let sslContext = try NIOSSLContext(configuration: tls)
      let wrongALPN = GRPCDynamicClient(
        codec: codec,
        executorFactory: { endpoint in
          let transport = try HTTP2ClientTransport.Posix(
            target: .dns(host: "localhost", port: endpoint.port),
            transportSecurity: .customSecure,
            config: .defaults {
              $0.channelDebuggingCallbacks.onCreateTCPConnection = { channel in
                channel.eventLoop.makeCompletedFuture {
                  let handler = try NIOSSLClientHandler(
                    context: sslContext, serverHostname: "localhost")
                  try channel.pipeline.syncOperations.addHandler(handler, position: .first)
                }
              }
            })
          return GRPCNIOCallExecutor(transport: transport)
        })
      do {
        _ = try await wrongALPN.unary(
          endpoint: endpoint, method: method, requestJSON: "{}",
          deadlineMilliseconds: 1_000)
        XCTFail("A trusted TLS connection without gRPC ALPN must not execute an RPC")
      } catch let error as GRPCClientError {
        guard case .rpcFailure(let code, _) = error else { throw error }
        XCTAssertTrue([4, 14].contains(code))
      }

      do {
        _ = try await GRPCDynamicClient(codec: codec).unary(
          endpoint: endpoint, method: method, requestJSON: "{}",
          deadlineMilliseconds: 1_000)
        XCTFail("System trust must reject the fixture's private CA")
      } catch let error as GRPCClientError {
        guard case .rpcFailure(let code, _) = error else { throw error }
        // A failed TLS connection can report UNAVAILABLE or exhaust the call deadline.
        XCTAssertTrue([4, 14].contains(code))
      }
    }
  }

  private func withFixtureServer(
    security: HTTP2ServerTransport.Posix.TransportSecurity = .plaintext,
    scheme: String = "http",
    host: String = "127.0.0.1",
    onSlowRequest: @escaping @Sendable () -> Void = {},
    body: (URL) async throws -> Void
  ) async throws {
    let transport = HTTP2ServerTransport.Posix.http2NIOPosix(
      address: .ipv4(host: "127.0.0.1", port: 0), transportSecurity: security)
    let result: Result<Void, any Error> = try await withGRPCServer(
      transport: transport,
      services: [GRPCFixtureService(onSlowRequest: onSlowRequest)]
    ) { server in
      let address = try await server.listeningAddress
      let ipv4 = try XCTUnwrap(address?.ipv4)
      do {
        try await body(URL(string: "\(scheme)://\(host):\(ipv4.port)")!)
        return .success(())
      } catch {
        // Let the server shut down gracefully without masking the original test error.
        return .failure(error)
      }
    }
    try result.get()
  }

  private func makeCatalog() async throws -> (URL, GRPCSchemaCatalog) {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-grpc-fixture-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let proto = root.appendingPathComponent("fixture.proto")
    try Data(
      """
      syntax = "proto3";
      package fixture;

      message EchoRequest {
        string message = 1;
        int32 repeat = 2;
      }

      message EchoResponse {
        string message = 1;
        int32 sequence = 2;
        repeated string tags = 3;
        enum Kind {
          KIND_UNSPECIFIED = 0;
          KIND_OK = 1;
        }
        Kind kind = 4;
        map<string, string> attributes = 5;
        oneof detail {
          string note = 6;
          int32 retry_count = 7;
        }
        message Nested {
          string value = 1;
        }
        Nested nested = 8;
      }

      service Echo {
        rpc Echo(EchoRequest) returns (EchoResponse);
        rpc Stream(EchoRequest) returns (stream EchoResponse);
        rpc Fail(EchoRequest) returns (EchoResponse);
        rpc Unauthenticated(EchoRequest) returns (EchoResponse);
        rpc Internal(EchoRequest) returns (EchoResponse);
        rpc Malformed(EchoRequest) returns (EchoResponse);
        rpc Collect(stream EchoRequest) returns (EchoResponse);
        rpc SlowCollect(stream EchoRequest) returns (EchoResponse);
        rpc Slow(EchoRequest) returns (EchoResponse);
        rpc SlowStream(EchoRequest) returns (stream EchoResponse);
      }
      """.utf8
    ).write(to: proto)
    return (root, try await GRPCSchemaResolver().resolve(.localProto(files: [proto])))
  }
}

private struct GRPCFixtureService: RegistrableRPCService {
  var onSlowRequest: @Sendable () -> Void = {}
  private static let serviceName = "fixture.Echo"
  private static let echo = MethodDescriptor(
    fullyQualifiedService: serviceName, method: "Echo")
  private static let stream = MethodDescriptor(
    fullyQualifiedService: serviceName, method: "Stream")
  private static let fail = MethodDescriptor(
    fullyQualifiedService: serviceName, method: "Fail")
  private static let slow = MethodDescriptor(
    fullyQualifiedService: serviceName, method: "Slow")
  private static let slowStream = MethodDescriptor(
    fullyQualifiedService: serviceName, method: "SlowStream")
  private static let unauthenticated = MethodDescriptor(
    fullyQualifiedService: serviceName, method: "Unauthenticated")
  private static let internalFailure = MethodDescriptor(
    fullyQualifiedService: serviceName, method: "Internal")
  private static let malformed = MethodDescriptor(
    fullyQualifiedService: serviceName, method: "Malformed")
  private static let collect = MethodDescriptor(
    fullyQualifiedService: serviceName, method: "Collect")
  private static let slowCollect = MethodDescriptor(
    fullyQualifiedService: serviceName, method: "SlowCollect")

  func registerMethods<Transport: ServerTransport>(with router: inout RPCRouter<Transport>) {
    let serializer = GRPCBytesSerializer()
    let deserializer = GRPCBytesDeserializer()

    router.registerHandler(
      forMethod: Self.echo, deserializer: deserializer, serializer: serializer
    ) { request, _ in
      _ = try await ServerRequest(stream: request)
      return StreamingServerResponse(
        of: [UInt8].self,
        metadata: Self.initialMetadata
      ) { writer in
        try await writer.write(Array(Self.response(message: "hello", sequence: 1)))
        return Self.trailingMetadata
      }
    }

    router.registerHandler(
      forMethod: Self.stream, deserializer: deserializer, serializer: serializer
    ) { request, _ in
      _ = try await ServerRequest(stream: request)
      return StreamingServerResponse(
        of: [UInt8].self,
        metadata: Self.initialMetadata
      ) { writer in
        for sequence in 1...3 {
          try await writer.write(
            Array(Self.response(message: "hello", sequence: Int32(sequence))))
        }
        return Self.trailingMetadata
      }
    }

    router.registerHandler(
      forMethod: Self.fail, deserializer: deserializer, serializer: serializer
    ) { _, _ in
      StreamingServerResponse(
        of: [UInt8].self,
        error: RPCError(
          code: .invalidArgument,
          message: "fixture requested INVALID_ARGUMENT"))
    }

    router.registerHandler(
      forMethod: Self.slow, deserializer: deserializer, serializer: serializer
    ) { request, _ in
      _ = try await ServerRequest(stream: request)
      onSlowRequest()
      return StreamingServerResponse(
        of: [UInt8].self,
        metadata: Self.initialMetadata
      ) { writer in
        try await Task.sleep(for: .milliseconds(200))
        try await writer.write(Array(Self.response(message: "slow", sequence: 1)))
        return Self.trailingMetadata
      }
    }

    router.registerHandler(
      forMethod: Self.slowStream, deserializer: deserializer, serializer: serializer
    ) { request, _ in
      _ = try await ServerRequest(stream: request)
      return StreamingServerResponse(
        of: [UInt8].self,
        metadata: Self.initialMetadata
      ) { writer in
        for sequence in 1...3 {
          try await Task.sleep(for: .milliseconds(100))
          try await writer.write(
            Array(Self.response(message: "slow-\(sequence)", sequence: Int32(sequence))))
        }
        return Self.trailingMetadata
      }
    }

    router.registerHandler(
      forMethod: Self.unauthenticated, deserializer: deserializer, serializer: serializer
    ) { _, _ in
      StreamingServerResponse(
        of: [UInt8].self,
        error: RPCError(code: .unauthenticated, message: "fixture requires authentication"))
    }

    router.registerHandler(
      forMethod: Self.internalFailure, deserializer: deserializer, serializer: serializer
    ) { _, _ in
      StreamingServerResponse(
        of: [UInt8].self,
        error: RPCError(code: .internalError, message: "fixture internal failure"))
    }

    router.registerHandler(
      forMethod: Self.malformed, deserializer: deserializer, serializer: serializer
    ) { request, _ in
      _ = try await ServerRequest(stream: request)
      return StreamingServerResponse(
        of: [UInt8].self,
        metadata: Self.initialMetadata
      ) { writer in
        try await writer.write([0x80])
        return Self.trailingMetadata
      }
    }

    router.registerHandler(
      forMethod: Self.collect, deserializer: deserializer, serializer: serializer
    ) { request, _ in
      var count = 0
      for try await _ in request.messages {
        count += 1
      }
      let response = Self.response(message: "received \(count)", sequence: Int32(count))
      return StreamingServerResponse(
        of: [UInt8].self,
        metadata: Self.initialMetadata
      ) { writer in
        try await writer.write(Array(response))
        return Self.trailingMetadata
      }
    }

    router.registerHandler(
      forMethod: Self.slowCollect, deserializer: deserializer, serializer: serializer
    ) { request, _ in
      var count = 0
      for try await _ in request.messages {
        count += 1
      }
      onSlowRequest()
      try await Task.sleep(for: .milliseconds(200))
      let response = Self.response(message: "received (count)", sequence: Int32(count))
      return StreamingServerResponse(
        of: [UInt8].self,
        metadata: Self.initialMetadata
      ) { writer in
        try await writer.write(Array(response))
        return Self.trailingMetadata
      }
    }
  }

  private static var initialMetadata: Metadata {
    var metadata = Metadata()
    metadata.addString("grpc", forKey: "x-fixture")
    return metadata
  }

  private static var trailingMetadata: Metadata {
    var metadata = Metadata()
    metadata.addString("ok", forKey: "x-fixture-status")
    return metadata
  }

  private static func response(message: String, sequence: Int32) -> Data {
    var data = Data()
    data.append(lengthDelimitedField(number: 1, value: Data(message.utf8)))
    data.append(varintField(number: 2, value: UInt64(sequence)))
    data.append(lengthDelimitedField(number: 3, value: Data("fixture".utf8)))
    data.append(varintField(number: 4, value: 1))
    var attributesEntry = Data()
    attributesEntry.append(lengthDelimitedField(number: 1, value: Data("source".utf8)))
    attributesEntry.append(lengthDelimitedField(number: 2, value: Data("fixture".utf8)))
    data.append(lengthDelimitedField(number: 5, value: attributesEntry))
    data.append(lengthDelimitedField(number: 6, value: Data("fixture note".utf8)))
    data.append(
      lengthDelimitedField(
        number: 8,
        value: lengthDelimitedField(number: 1, value: Data("nested value".utf8))))
    return data
  }

  private static func lengthDelimitedField(number: Int, value: Data) -> Data {
    var data = Data([UInt8(number << 3 | 2)])
    data.append(varint(UInt64(value.count)))
    data.append(value)
    return data
  }

  private static func varintField(number: Int, value: UInt64) -> Data {
    var data = Data([UInt8(number << 3)])
    data.append(varint(value))
    return data
  }

  private static func varint(_ value: UInt64) -> Data {
    var value = value
    var data = Data()
    repeat {
      var byte = UInt8(value & 0x7F)
      value >>= 7
      if value != 0 { byte |= 0x80 }
      data.append(byte)
    } while value != 0
    return data
  }
}
