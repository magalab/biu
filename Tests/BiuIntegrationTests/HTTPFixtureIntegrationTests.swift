import Compression
import CryptoKit
import Foundation
import Network
import XCTest

@testable import BiuApp
@testable import BiuCore

final class HTTPFixtureIntegrationTests: XCTestCase {
  func testURLSessionRedirectAndCookieFixture() async throws {
    let server = try LocalHTTPFixtureServer()
    let baseURL = try await server.start()
    defer { server.stop() }
    let jar = CookieJar()

    let redirect = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: baseURL.appendingPathComponent("redirect"),
      headers: [:], body: nil)
    let echo = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: baseURL.appendingPathComponent("echo-cookie"),
      headers: [:], body: nil)

    let redirected = try await HTTPClient(cookieJar: jar).send(redirect)
    let echoed = try await HTTPClient(cookieJar: jar).send(echo)

    XCTAssertEqual(redirected.statusCode, 200)
    XCTAssertEqual(echoed.statusCode, 200)
  }

  func testFixturePreservesHTTPFailureAndSupportsCancellation() async throws {
    let server = try LocalHTTPFixtureServer()
    let baseURL = try await server.start()
    defer { server.stop() }

    let failure = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: baseURL.appendingPathComponent("failure"),
      headers: [:], body: nil)
    let slow = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: baseURL.appendingPathComponent("slow"),
      headers: [:], body: nil)

    let response = try await HTTPClient().send(failure)
    XCTAssertEqual(response.statusCode, 503)

    let task = Task { try await HTTPClient().send(slow) }
    try await Task.sleep(nanoseconds: 20_000_000)
    task.cancel()
    do {
      _ = try await task.value
      XCTFail("Expected fixture request cancellation")
    } catch is CancellationError {
      // Expected.
    }
  }

  func testFixtureCoversCompressedMultipartAndMalformedJSON() async throws {
    let server = try LocalHTTPFixtureServer()
    let baseURL = try await server.start()
    defer { server.stop() }

    let compressed = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: baseURL.appendingPathComponent("compressed"),
      headers: [:], body: nil)
    let multipart = try RequestPreparer().prepare(
      RequestDocument(
        name: "Upload", method: .post, url: baseURL.appendingPathComponent("upload").absoluteString,
        body: .multipart([MultipartPart(name: "message", value: "hello")])))
    let malformed = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: baseURL.appendingPathComponent("malformed-json"),
      headers: [:], body: nil)

    let compressedResponse = try await HTTPClient().send(compressed)
    let uploadResponse = try await HTTPClient().send(multipart)
    let malformedResponse = try await HTTPClient().send(malformed)

    XCTAssertEqual(String(decoding: compressedResponse.body, as: UTF8.self), "compressed")
    XCTAssertEqual(uploadResponse.statusCode, 201)
    XCTAssertEqual(String(decoding: malformedResponse.body, as: UTF8.self), "{not-json")
  }

  func testGraphQLHTTPFixtureCoversPartialErrorsAndHTTPFailure() async throws {
    let server = try LocalHTTPFixtureServer()
    let baseURL = try await server.start()
    defer { server.stop() }

    let cases: [(String, Int, Bool, Bool)] = [
      ("/graphql-partial", 200, true, true),
      ("/graphql-errors", 200, false, true),
      ("/graphql-failure", 400, false, true),
    ]
    for (path, statusCode, isPartial, hasErrors) in cases {
      let request = PreparedRequest(
        id: BiuID.uuidv7(), method: .post, url: baseURL.appendingPathComponent(path),
        headers: ["Content-Type": "application/json"],
        body: Data(#"{"query":"{ viewer { id } }"}"#.utf8))
      let response = try await HTTPClient().send(request)
      XCTAssertEqual(response.statusCode, statusCode)
      let analysis = try XCTUnwrap(GraphQLResponseAnalyzer.analyze(response.body))
      XCTAssertEqual(analysis.isPartialData, isPartial)
      XCTAssertEqual(!analysis.errors.isEmpty, hasErrors)
    }
  }

  func testURLSessionUsesWorkspaceProxyFixture() async throws {
    let server = try LocalHTTPFixtureServer()
    let proxyURL = try await server.start()
    defer { server.stop() }
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "http://fixture.invalid/proxy")!,
      headers: [:], body: nil)

    let response = try await HTTPClient(
      proxy: HTTPProxyConfiguration(host: "127.0.0.1", port: proxyURL.port!)
    ).send(request)

    XCTAssertEqual(response.statusCode, 200)
    XCTAssertEqual(String(decoding: response.body, as: UTF8.self), "proxied")
  }

  func testSSEFixtureStreamsEventsAndReconnectsWithLastEventID() async throws {
    let server = try LocalSSEFixtureServer()
    let baseURL = try await server.start()
    defer { server.stop() }
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: baseURL.appendingPathComponent("events"),
      headers: [:], body: nil)
    let configuration = SSEReconnectPolicy(
      automatic: true, maximumAttempts: 1, initialDelay: .milliseconds(1),
      maximumDelay: .milliseconds(1), jitterFraction: 0)

    let result = try await SSESessionRunner().run(
      request: request, policy: configuration, onUpdate: { _ in })

    XCTAssertEqual(result.eventCount, 4)
    XCTAssertEqual(result.reconnectCount, 1)
    XCTAssertEqual(server.lastEventIDHeaders, [nil, "two"])
  }

  func testSSEFixtureSupportsCancellationOfAnOpenStream() async throws {
    let server = try LocalSSEFixtureServer()
    let baseURL = try await server.start()
    defer { server.stop() }
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: baseURL.appendingPathComponent("hold"),
      headers: [:], body: nil)
    let task = Task {
      try await SSESessionRunner().run(
        request: request, onUpdate: { _ in await Task.yield() })
    }

    try await Task.sleep(nanoseconds: 50_000_000)
    task.cancel()
    do {
      _ = try await task.value
      XCTFail("Expected SSE cancellation")
    } catch is CancellationError {
      // Expected.
    }
  }

  func testWebSocketFixtureSendsAndReceivesTextAndBinaryFrames() async throws {
    let server = try LocalWebSocketFixtureServer()
    let url = try await server.start()
    defer { server.stop() }
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: url,
      headers: [:], body: nil)
    let connection = try await WebSocketClient().connect(request)

    try await connection.send(.text("hello"))
    let text = try await connection.receive()
    XCTAssertEqual(text, .text("echo:hello"))

    let binary = Data([1, 2, 3, 4])
    try await connection.send(.binary(binary))
    let echoedBinary = try await connection.receive()
    XCTAssertEqual(echoedBinary, .binary(binary))

    connection.close(1000, "done")
  }

  func testWebSocketFixtureNegotiatesSubprotocol() async throws {
    let server = try LocalWebSocketFixtureServer(acceptedSubprotocol: "chat")
    let url = try await server.start()
    defer { server.stop() }
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: url, headers: [:], body: nil,
      webSocketSubprotocols: ["chat", "superchat"])

    let cookieJar = CookieJar()
    let connection = try await WebSocketClient(cookieJar: cookieJar).connect(request)

    XCTAssertEqual(connection.negotiatedSubprotocol, "chat")
    XCTAssertEqual(server.requestedSubprotocolHeader, "chat, superchat")
    XCTAssertEqual(connection.handshake?.statusCode, 101)
    XCTAssertEqual(
      connection.handshake?.headers.first(where: { $0.name == "X-Fixture-Handshake" })?.value,
      "accepted")
    XCTAssertEqual(
      connection.handshake?.headers.first(where: { $0.name == "Set-Cookie" })?.value,
      "<redacted>")
    XCTAssertEqual(cookieJar.header(for: url), "ws_session=fixture")
    connection.close(1000, "done")
  }

  func testWebSocketFixtureRespondsToPing() async throws {
    let server = try LocalWebSocketFixtureServer()
    let url = try await server.start()
    defer { server.stop() }
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: url, headers: [:], body: nil)
    let connection = try await WebSocketClient().connect(request)

    let result = try await connection.ping()

    XCTAssertGreaterThanOrEqual(result.latency, 0)
    XCTAssertGreaterThanOrEqual(result.latencyMilliseconds, 0)
    connection.close(1000, "done")
  }

  func testWebSocketPingTimesOutWithoutPong() async throws {
    let server = try LocalWebSocketFixtureServer(respondsToPing: false)
    let url = try await server.start()
    defer { server.stop() }
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: url, headers: [:], body: nil)
    let connection = try await WebSocketClient(pingTimeout: 0.05).connect(request)

    do {
      _ = try await connection.ping()
      XCTFail("Expected the ping to time out")
    } catch let error as BiuError {
      XCTAssertEqual(error.category, .timeout)
    }
    connection.close(1000, "done")
  }

  func testWebSocketFixtureReportsServerCloseMetadata() async throws {
    let server = try LocalWebSocketFixtureServer()
    let url = try await server.start()
    defer { server.stop() }
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: url, headers: [:], body: nil)
    let connection = try await WebSocketClient().connect(request)

    server.sendClose(code: 1000, reason: "server done")
    do {
      _ = try await connection.receive()
      XCTFail("Expected the server close to end receive")
    } catch {
      // URLSession surfaces a remote close through receive().
    }

    XCTAssertEqual(connection.closeMetadata()?.code, 1000)
    XCTAssertEqual(connection.closeMetadata()?.reason, "server done")
  }

  func testGraphQLTransportFixtureRunsAckNextAndCompleteSequence() async throws {
    let server = try LocalWebSocketFixtureServer(
      acceptedSubprotocol: "graphql-transport-ws", graphqlTransport: true)
    let url = try await server.start()
    defer { server.stop() }
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: url, headers: [:], body: nil,
      webSocketSubprotocols: ["graphql-transport-ws"])
    let connection = try await WebSocketClient().connect(request)
    XCTAssertEqual(connection.negotiatedSubprotocol, "graphql-transport-ws")

    var machine = GraphQLSubscriptionStateMachine(operationID: "1")
    _ = machine.start()
    try await connection.send(
      .text(
        String(
          decoding: try GraphQLTransportWSMessage(type: .connectionInit).encodedData(),
          as: UTF8.self)))
    let ackFrame = try await connection.receive()
    guard case .text(let ackText) = ackFrame else { return XCTFail("Expected an ack text frame") }
    XCTAssertEqual(
      try machine.receive(GraphQLTransportWSMessage.decode(Data(ackText.utf8))).count, 1)

    try await connection.send(
      .text(
        String(
          decoding: try GraphQLTransportWSMessage(type: .subscribe, id: "1").encodedData(),
          as: UTF8.self)))
    let nextFrame = try await connection.receive()
    guard case .text(let nextText) = nextFrame else {
      return XCTFail("Expected a next text frame")
    }
    let nextActions = try machine.receive(GraphQLTransportWSMessage.decode(Data(nextText.utf8)))
    XCTAssertTrue(
      nextActions.contains {
        if case .event(let event) = $0 { return event.kind == .next }
        return false
      })

    let completeFrame = try await connection.receive()
    guard case .text(let completeText) = completeFrame else {
      return XCTFail("Expected a complete text frame")
    }
    _ = try machine.receive(GraphQLTransportWSMessage.decode(Data(completeText.utf8)))
    XCTAssertEqual(machine.state, .completed)
    connection.close(1000, "done")
  }
}

@MainActor
final class GraphQLSessionIntegrationTests: XCTestCase {
  func testSchemaSessionIntrospectsAgainstLoopbackFixture() async throws {
    let server = try LocalHTTPFixtureServer()
    let baseURL = try await server.start()
    defer { server.stop() }

    let request = RequestDocument(
      name: "GraphQL schema", protocolName: "graphql", method: .post,
      url: baseURL.appendingPathComponent("graphql-introspection").absoluteString,
      headers: [HeaderField(name: "X-Test-Tenant", value: "integration")],
      auth: AuthDefinition(kind: "bearer", token: "integration-token"),
      graphql: GraphQLRequestConfiguration(query: "query Viewer { viewer { id } }"))
    let service = GraphQLSchemaSessionService()

    service.introspect(
      request: request, environment: nil, environmentName: "", manifest: nil,
      workspaceRoot: nil, proxy: nil, cookieJar: CookieJar(), timeout: 1)
    await waitUntil { !service.isLoading }

    XCTAssertEqual(service.schema?.queryTypeName, "Query")
    XCTAssertEqual(
      service.schema?.type(named: "Query")?.field(named: "viewer")?.type.namedType, "User")
    XCTAssertNil(service.loadedPath)
    XCTAssertFalse(service.diagnostics.contains { $0.severity == .error })
    XCTAssertTrue(service.statusMessage.contains("Loaded endpoint schema"))
  }

  func testSchemaSessionKeepsPreviousSchemaWhenIntrospectionReturnsGraphQLError() async throws {
    let server = try LocalHTTPFixtureServer()
    let baseURL = try await server.start()
    defer { server.stop() }
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent(
        "biu-graphql-introspection-error-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let schemaURL = root.appendingPathComponent("schema.graphql")
    try Data("type Query { viewer: String }".utf8).write(to: schemaURL)

    let service = GraphQLSchemaSessionService()
    service.loadLocal(from: schemaURL, workspaceRoot: root, endpoint: nil)
    await waitUntil { !service.isLoading }
    XCTAssertEqual(service.schema?.queryTypeName, "Query")

    let request = RequestDocument(
      name: "GraphQL schema", protocolName: "graphql", method: .post,
      url: baseURL.appendingPathComponent("graphql-introspection-errors").absoluteString,
      graphql: GraphQLRequestConfiguration(query: "query Viewer { viewer { id } }"))
    service.introspect(
      request: request, environment: nil, environmentName: "", manifest: nil,
      workspaceRoot: nil, proxy: nil, cookieJar: CookieJar(), timeout: 1)
    await waitUntil { !service.isLoading }

    XCTAssertEqual(service.schema?.queryTypeName, "Query")
    XCTAssertEqual(service.loadedPath, "schema.graphql")
    XCTAssertTrue(service.diagnostics.contains { $0.severity == .error })
    XCTAssertTrue(service.statusMessage.contains("introspection denied"))
  }

  func testSchemaSessionCancellationDoesNotPublishSlowResponse() async throws {
    let server = try LocalHTTPFixtureServer()
    let baseURL = try await server.start()
    defer { server.stop() }

    let request = RequestDocument(
      name: "Slow GraphQL schema", protocolName: "graphql", method: .post,
      url: baseURL.appendingPathComponent("slow").absoluteString,
      graphql: GraphQLRequestConfiguration(query: "query Viewer { viewer { id } }"))
    let service = GraphQLSchemaSessionService()

    service.introspect(
      request: request, environment: nil, environmentName: "", manifest: nil,
      workspaceRoot: nil, proxy: nil, cookieJar: CookieJar(), timeout: 5)
    await waitUntil { service.isLoading }
    service.cancel()
    await waitUntil { !service.isLoading }
    try await Task.sleep(for: .milliseconds(50))

    XCTAssertNil(service.schema)
    XCTAssertTrue(service.diagnostics.isEmpty)
    XCTAssertEqual(service.statusMessage, "Schema loading cancelled")
  }

  func testSubscriptionSessionRunsLoopbackTransportLifecycle() async throws {
    let server = try LocalWebSocketFixtureServer(
      acceptedSubprotocol: "graphql-transport-ws", graphqlTransport: true)
    let url = try await server.start()
    defer { server.stop() }

    let service = GraphQLSubscriptionSessionService()
    service.start(
      request: Self.subscriptionRequest(url: url), environment: nil, environmentName: "",
      manifest: nil, workspaceRoot: nil, proxy: nil, cookieJar: CookieJar(), timeout: 1)
    await waitUntil { service.state == .completed }

    XCTAssertEqual(service.negotiatedSubprotocol, "graphql-transport-ws")
    XCTAssertEqual(service.dataEventCount, 1)
    XCTAssertEqual(
      service.events.map(\.kind),
      [.status, .connectionInit, .connectionAck, .subscribe, .next, .complete])
    XCTAssertTrue(service.events.contains { $0.payloadJSON?.contains("fixture") == true })
  }

  func testSubscriptionSessionStopClosesLoopbackConnection() async throws {
    let server = try LocalWebSocketFixtureServer(
      acceptedSubprotocol: "graphql-transport-ws", graphqlTransport: true,
      holdsGraphQLSubscription: true)
    let url = try await server.start()
    defer { server.stop() }

    let service = GraphQLSubscriptionSessionService()
    service.start(
      request: Self.subscriptionRequest(url: url), environment: nil, environmentName: "",
      manifest: nil, workspaceRoot: nil, proxy: nil, cookieJar: CookieJar(), timeout: 1)
    await waitUntil { service.state == .active }

    service.stop()
    await waitUntil { service.state == .cancelled }
    await waitUntil { server.isConnectionClosed }
    let eventCount = service.events.count
    try await Task.sleep(for: .milliseconds(50))

    XCTAssertEqual(service.state, .cancelled)
    XCTAssertEqual(service.events.count, eventCount)
    XCTAssertEqual(service.statusMessage, "Cancelled")
  }

  func testSubscriptionSessionReportsProtocolErrorAndClosesLoopbackConnection() async throws {
    let server = try LocalWebSocketFixtureServer(
      acceptedSubprotocol: "graphql-transport-ws", graphqlTransport: true,
      sendsGraphQLError: true)
    let url = try await server.start()
    defer { server.stop() }

    let service = GraphQLSubscriptionSessionService()
    service.start(
      request: Self.subscriptionRequest(url: url), environment: nil, environmentName: "",
      manifest: nil, workspaceRoot: nil, proxy: nil, cookieJar: CookieJar(), timeout: 1)
    await waitUntil { service.state == .failed }
    await waitUntil { server.isConnectionClosed }

    XCTAssertTrue(service.statusMessage.contains("fixture rejected"))
    XCTAssertTrue(
      service.events.contains {
        $0.kind == .error && $0.payloadJSON?.contains("fixture rejected") == true
      })
  }

  private static func subscriptionRequest(url: URL) -> RequestDocument {
    RequestDocument(
      name: "GraphQL events", protocolName: "graphql", method: .post, url: url.absoluteString,
      graphql: GraphQLRequestConfiguration(
        query: "subscription Events { events { id } }", variablesJSON: "{}",
        operationName: "Events"))
  }

  private func waitUntil(
    _ condition: @escaping @MainActor () -> Bool,
    file: StaticString = #filePath,
    line: UInt = #line
  ) async {
    for _ in 0..<500 {
      if condition() { return }
      try? await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("Timed out waiting for GraphQL session state", file: file, line: line)
  }
}

// NWListener callbacks run on the private queue; the fixture is only shared through that queue.
private final class LocalHTTPFixtureServer: @unchecked Sendable {
  private let listener: NWListener
  private let queue = DispatchQueue(label: "biu.fixture.http")

  init() throws { listener = try NWListener(using: .tcp, on: .any) }

  func start() async throws -> URL {
    try await withCheckedThrowingContinuation { continuation in
      listener.stateUpdateHandler = { [listener] state in
        switch state {
        case .ready:
          guard let port = listener.port else {
            continuation.resume(throwing: FixtureError.noPort)
            return
          }
          continuation.resume(returning: URL(string: "http://127.0.0.1:\(port.rawValue)")!)
        case .failed(let error): continuation.resume(throwing: error)
        default: break
        }
      }
      listener.newConnectionHandler = { [weak self] connection in
        self?.handle(connection)
      }
      listener.start(queue: queue)
    }
  }

  func stop() { listener.cancel() }

  private func handle(_ connection: NWConnection) {
    connection.start(queue: queue)
    receiveRequest(on: connection, buffer: Data())
  }

  private func receiveRequest(on connection: NWConnection, buffer: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
      [weak self, weak connection] data, _, _, _ in
      guard let self, let connection, let data else {
        connection?.cancel()
        return
      }
      var buffer = buffer
      buffer.append(data)
      let requestPrefix = String(decoding: buffer, as: UTF8.self)
      guard let headerEnd = requestPrefix.range(of: "\r\n\r\n") else {
        self.receiveRequest(on: connection, buffer: buffer)
        return
      }
      let headerText = String(requestPrefix[..<headerEnd.lowerBound])
      let contentLength =
        headerText.components(separatedBy: "\r\n").first {
          $0.lowercased().hasPrefix("content-length:")
        }.flatMap {
          Int(
            $0.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces) ?? "")
        } ?? 0
      let bodyStart = requestPrefix.distance(
        from: requestPrefix.startIndex, to: headerEnd.upperBound)
      guard buffer.count >= bodyStart + contentLength else {
        self.receiveRequest(on: connection, buffer: buffer)
        return
      }
      let request = String(decoding: buffer, as: UTF8.self)
      let path = request.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
      if path == "/slow" { return }
      let response = self.response(for: path, request: request)
      connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }
  }

  private func response(for path: String, request: String) -> Data {
    switch path {
    case "/redirect":
      return makeResponse(
        status: "302 Found", headers: ["Location: /set-cookie"], body: "redirect")
    case "/set-cookie":
      return makeResponse(
        status: "200 OK", headers: ["Set-Cookie: session=fixture; Path=/"], body: "set")
    case "/echo-cookie":
      let status =
        request.localizedCaseInsensitiveContains("Cookie: session=fixture")
        ? "200 OK" : "400 Bad Request"
      return makeResponse(status: status, headers: [], body: "echo")
    case "/failure":
      return makeResponse(status: "503 Service Unavailable", headers: [], body: "failure")
    case "/compressed":
      return makeResponseData(
        status: "200 OK", headers: ["Content-Encoding: deflate"],
        body: compressed(Data("compressed".utf8)))
    case "/upload":
      let status =
        request.contains("Content-Disposition: form-data; name=\"message\"")
          && request.contains("hello") ? "201 Created" : "400 Bad Request"
      return makeResponse(status: status, headers: [], body: "upload")
    case "/malformed-json":
      return makeResponse(
        status: "200 OK", headers: ["Content-Type: application/json"], body: "{not-json")
    case "/graphql-partial":
      return makeResponse(
        status: "200 OK", headers: ["Content-Type: application/json"],
        body: #"{"data":{"viewer":null},"errors":[{"message":"viewer failed","path":["viewer"]}]}"#)
    case "/graphql-errors":
      return makeResponse(
        status: "200 OK", headers: ["Content-Type: application/json"],
        body: #"{"errors":[{"message":"unauthorized"}]}"#)
    case "/graphql-failure":
      return makeResponse(
        status: "400 Bad Request", headers: ["Content-Type: application/json"],
        body: #"{"errors":[{"message":"bad query"}]}"#)
    case "/graphql-introspection":
      let validRequest =
        request.contains("X-Test-Tenant: integration")
        && request.contains("Authorization: Bearer integration-token")
        && request.contains("query IntrospectionQuery")
      let body =
        #"{"data":{"__schema":{"queryType":{"name":"Query"},"mutationType":null,"subscriptionType":null,"types":[{"kind":"OBJECT","name":"Query","description":null,"fields":[{"name":"viewer","description":null,"args":[],"type":{"kind":"OBJECT","name":"User","ofType":null},"isDeprecated":false,"deprecationReason":null}],"interfaces":[],"possibleTypes":[],"enumValues":null,"inputFields":null},{"kind":"OBJECT","name":"User","description":null,"fields":[{"name":"id","description":null,"args":[],"type":{"kind":"NON_NULL","name":null,"ofType":{"kind":"SCALAR","name":"ID","ofType":null}},"isDeprecated":false,"deprecationReason":null}],"interfaces":[],"possibleTypes":[],"enumValues":null,"inputFields":null}],"directives":[]}}}"#
      return makeResponse(
        status: validRequest ? "200 OK" : "400 Bad Request",
        headers: ["Content-Type: application/json"],
        body: validRequest ? body : #"{"errors":[{"message":"invalid introspection request"}]}"#)
    case "/graphql-introspection-errors":
      return makeResponse(
        status: "200 OK", headers: ["Content-Type: application/json"],
        body: #"{"errors":[{"message":"introspection denied"}]}"#)
    case let path where path.contains("/proxy"):
      return makeResponse(status: "200 OK", headers: [], body: "proxied")
    default: return makeResponse(status: "404 Not Found", headers: [], body: "missing")
    }
  }

  private func makeResponse(status: String, headers: [String], body: String) -> Data {
    makeResponseData(status: status, headers: headers, body: Data(body.utf8))
  }

  private func makeResponseData(status: String, headers: [String], body: Data) -> Data {
    let headerText =
      ([
        "HTTP/1.1 \(status)", "Content-Length: \(body.count)", "Connection: close",
      ] + headers).joined(separator: "\r\n")
    var result = Data("\(headerText)\r\n\r\n".utf8)
    result.append(body)
    return result
  }

  private func compressed(_ data: Data) -> Data {
    var result = Data(repeating: 0, count: max(128, data.count * 2))
    let capacity = result.count
    let count = result.withUnsafeMutableBytes { destination in
      data.withUnsafeBytes { source in
        compression_encode_buffer(
          destination.bindMemory(to: UInt8.self).baseAddress!, capacity,
          source.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
      }
    }
    result.removeSubrange(count..<result.count)
    return result
  }
}

private enum FixtureError: Error {
  case connectionClosed
  case invalidFrame
  case noPort
}

private final class LocalSSEFixtureServer: @unchecked Sendable {
  private let listener: NWListener
  private let queue = DispatchQueue(label: "biu.fixture.sse")
  private let lock = NSLock()
  private var storedLastEventIDHeaders: [String?] = []

  init() throws { listener = try NWListener(using: .tcp, on: .any) }

  var lastEventIDHeaders: [String?] {
    lock.lock()
    defer { lock.unlock() }
    return storedLastEventIDHeaders
  }

  func start() async throws -> URL {
    try await withCheckedThrowingContinuation { continuation in
      listener.stateUpdateHandler = { [listener] state in
        switch state {
        case .ready:
          guard let port = listener.port else {
            continuation.resume(throwing: FixtureError.noPort)
            return
          }
          continuation.resume(returning: URL(string: "http://127.0.0.1:\(port.rawValue)")!)
        case .failed(let error):
          continuation.resume(throwing: error)
        default:
          break
        }
      }
      listener.newConnectionHandler = { [weak self] connection in
        self?.handle(connection)
      }
      listener.start(queue: queue)
    }
  }

  func stop() { listener.cancel() }

  private func handle(_ connection: NWConnection) {
    connection.start(queue: queue)
    receiveRequest(on: connection, buffer: Data())
  }

  private func receiveRequest(on connection: NWConnection, buffer: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
      [weak self, weak connection] data, _, _, _ in
      guard let self, let connection, let data else {
        connection?.cancel()
        return
      }
      var buffer = buffer
      buffer.append(data)
      let request = String(decoding: buffer, as: UTF8.self)
      guard request.range(of: "\r\n\r\n") != nil else {
        self.receiveRequest(on: connection, buffer: buffer)
        return
      }
      let lastEventID = request.split(separator: "\r\n").first {
        $0.lowercased().hasPrefix("last-event-id:")
      }.map {
        String($0.split(separator: ":", maxSplits: 1).last ?? "")
          .trimmingCharacters(in: .whitespaces)
      }
      self.lock.lock()
      self.storedLastEventIDHeaders.append(lastEventID)
      let reconnect = self.storedLastEventIDHeaders.count > 1
      self.lock.unlock()
      let eventChunks =
        reconnect
        ? [Data("id: three\ndata: replayed\n\n".utf8), Data("id: four\ndata: fourth\n\n".utf8)]
        : [Data("id: one\ndata: first\n\n".utf8), Data("id: two\ndata: second\n\n".utf8)]
      if request.split(separator: " ").dropFirst().first == "/hold" {
        let response = Data(
          "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: keep-alive\r\n\r\n"
            .utf8)
        connection.send(content: response, completion: .contentProcessed { _ in })
        return
      }
      let headers = Data(
        "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n"
          .utf8)
      let connectionForBody = connection
      connection.send(
        content: headers,
        completion: .contentProcessed { [weak self] _ in
          guard let self else { return }
          self.queue.asyncAfter(deadline: .now() + 0.02) {
            self.sendEventChunks(eventChunks, on: connectionForBody, index: 0)
          }
        })
    }
  }

  private func sendEventChunks(_ chunks: [Data], on connection: NWConnection, index: Int) {
    guard chunks.indices.contains(index) else {
      connection.cancel()
      return
    }
    let connectionForSend = connection
    connectionForSend.send(
      content: chunks[index],
      completion: .contentProcessed { [weak self] _ in
        let nextIndex = index + 1
        guard nextIndex < chunks.count else {
          connectionForSend.cancel()
          return
        }
        guard let self else { return }
        self.queue.asyncAfter(deadline: .now() + 0.02) {
          self.sendEventChunks(chunks, on: connectionForSend, index: nextIndex)
        }
      })
  }
}

private final class LocalWebSocketFixtureServer: @unchecked Sendable {
  private let listener: NWListener
  private let queue = DispatchQueue(label: "biu.fixture.websocket")
  private let lock = NSLock()
  private var connection: NWConnection?
  private let acceptedSubprotocol: String?
  private let respondsToPing: Bool
  private let graphqlTransport: Bool
  private let holdsGraphQLSubscription: Bool
  private let sendsGraphQLError: Bool
  private var requestedSubprotocolHeaderValue: String?
  private var connectionClosed = false

  init(
    acceptedSubprotocol: String? = nil, respondsToPing: Bool = true,
    graphqlTransport: Bool = false, holdsGraphQLSubscription: Bool = false,
    sendsGraphQLError: Bool = false
  ) throws {
    listener = try NWListener(using: .tcp, on: .any)
    self.acceptedSubprotocol = acceptedSubprotocol
    self.respondsToPing = respondsToPing
    self.graphqlTransport = graphqlTransport
    self.holdsGraphQLSubscription = holdsGraphQLSubscription
    self.sendsGraphQLError = sendsGraphQLError
  }

  var requestedSubprotocolHeader: String? {
    lock.lock()
    defer { lock.unlock() }
    return requestedSubprotocolHeaderValue
  }

  var isConnectionClosed: Bool {
    lock.lock()
    defer { lock.unlock() }
    return connectionClosed
  }

  func start() async throws -> URL {
    try await withCheckedThrowingContinuation { continuation in
      listener.stateUpdateHandler = { [listener] state in
        switch state {
        case .ready:
          guard let port = listener.port else {
            continuation.resume(throwing: FixtureError.noPort)
            return
          }
          continuation.resume(returning: URL(string: "ws://127.0.0.1:\(port.rawValue)")!)
        case .failed(let error): continuation.resume(throwing: error)
        default: break
        }
      }
      listener.newConnectionHandler = { [weak self] connection in
        self?.store(connection)
        self?.handle(connection)
      }
      listener.start(queue: queue)
    }
  }

  func stop() {
    listener.cancel()
    lock.lock()
    let connection = self.connection
    self.connection = nil
    lock.unlock()
    connection?.cancel()
  }

  func sendClose(code: Int, reason: String) {
    guard (0...Int(UInt16.max)).contains(code) else { return }
    lock.lock()
    let connection = self.connection
    lock.unlock()
    guard let connection else { return }
    var payload = Data([UInt8(code >> 8), UInt8(code & 0xff)])
    payload.append(Data(reason.utf8))
    sendFrame(on: connection, opcode: 0x8, payload: payload)
  }

  private func store(_ connection: NWConnection) {
    lock.lock()
    self.connection = connection
    lock.unlock()
  }

  private func handle(_ connection: NWConnection) {
    connection.stateUpdateHandler = { [weak self] state in
      switch state {
      case .cancelled, .failed:
        self?.markConnectionClosed()
      default:
        break
      }
    }
    connection.start(queue: queue)
    receiveHandshake(on: connection, buffer: Data())
  }

  private func markConnectionClosed() {
    lock.lock()
    connectionClosed = true
    lock.unlock()
  }

  private func receiveHandshake(on connection: NWConnection, buffer: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
      [weak self, weak connection] data, _, _, error in
      guard let self, let connection, let data else {
        connection?.cancel()
        return
      }
      var buffer = buffer
      buffer.append(data)
      let delimiter = Data("\r\n\r\n".utf8)
      guard let delimiterRange = buffer.range(of: delimiter) else {
        self.receiveHandshake(on: connection, buffer: buffer)
        return
      }
      let headerData = buffer.subdata(in: 0..<delimiterRange.upperBound)
      let request = String(decoding: headerData, as: UTF8.self)
      guard
        let key = request.components(separatedBy: "\r\n").first(where: {
          $0.lowercased().hasPrefix("sec-websocket-key:")
        })?.split(separator: ":", maxSplits: 1).last.map({
          $0.trimmingCharacters(in: .whitespaces)
        })
      else {
        connection.cancel()
        return
      }
      let requestedProtocols = request.components(separatedBy: "\r\n").first(where: {
        $0.lowercased().hasPrefix("sec-websocket-protocol:")
      })?.split(separator: ":", maxSplits: 1).last.map {
        String($0).trimmingCharacters(in: .whitespaces)
      }
      lock.lock()
      requestedSubprotocolHeaderValue = requestedProtocols
      lock.unlock()
      let selectedSubprotocol = acceptedSubprotocol.flatMap { accepted in
        requestedProtocols?.split(separator: ",").map {
          $0.trimmingCharacters(in: .whitespaces)
        }.contains(accepted) == true ? accepted : nil
      }
      let magic = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
      let digest = Insecure.SHA1.hash(data: Data("\(key)\(magic)".utf8))
      let accept = Data(digest).base64EncodedString()
      let protocolHeader =
        selectedSubprotocol.map { "Sec-WebSocket-Protocol: \($0)\r\n" } ?? ""
      let response = Data(
        "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\nSet-Cookie: ws_session=fixture; Path=/\r\nX-Fixture-Handshake: accepted\r\n\(protocolHeader)\r\n"
          .utf8)
      connection.send(
        content: response,
        completion: .contentProcessed { error in
          guard error == nil else {
            connection.cancel()
            return
          }
          self.receiveFrame(on: connection)
        })
    }
  }

  private func receiveFrame(on connection: NWConnection) {
    receiveExactly(on: connection, count: 2) { [weak self, weak connection] result in
      guard let self, let connection else { return }
      do {
        let header = try result.get()
        let first = header[header.startIndex]
        let second = header[header.index(after: header.startIndex)]
        let opcode = first & 0x0f
        let masked = second & 0x80 != 0
        let baseLength = Int(second & 0x7f)
        let extendedLength = baseLength == 126 ? 2 : baseLength == 127 ? 8 : 0
        self.receiveExactly(on: connection, count: extendedLength) { [weak self] result in
          guard let self else { return }
          do {
            let length = try self.payloadLength(baseLength: baseLength, extended: result.get())
            guard length <= 1_000_000 else {
              connection.cancel()
              return
            }
            let remaining = (masked ? 4 : 0) + length
            self.receiveExactly(on: connection, count: remaining) { [weak self] result in
              guard let self else { return }
              do {
                let payload = try self.unmask(try result.get(), masked: masked, length: length)
                switch opcode {
                case 0x1:
                  if self.graphqlTransport {
                    self.handleGraphQLMessage(payload, on: connection)
                  } else {
                    self.sendFrame(
                      on: connection, opcode: 0x1,
                      payload: Data("echo:\(String(decoding: payload, as: UTF8.self))".utf8))
                  }
                case 0x2:
                  self.sendFrame(on: connection, opcode: 0x2, payload: payload)
                case 0x8:
                  self.markConnectionClosed()
                  connection.cancel()
                case 0x9:
                  if self.respondsToPing {
                    self.sendFrame(on: connection, opcode: 0xA, payload: payload)
                  } else {
                    self.receiveFrame(on: connection)
                  }
                default:
                  self.receiveFrame(on: connection)
                }
              } catch {
                connection.cancel()
              }
            }
          } catch {
            connection.cancel()
          }
        }
      } catch {
        connection.cancel()
      }
    }
  }

  private func handleGraphQLMessage(_ payload: Data, on connection: NWConnection) {
    guard let message = try? GraphQLTransportWSMessage.decode(payload) else {
      connection.cancel()
      return
    }
    switch message.type {
    case .connectionInit:
      sendFrameSequence(
        on: connection,
        messages: [GraphQLTransportWSMessage(type: .connectionAck)])
    case .subscribe:
      if holdsGraphQLSubscription {
        receiveFrame(on: connection)
        return
      }
      if sendsGraphQLError {
        sendFrameSequence(
          on: connection,
          messages: [
            GraphQLTransportWSMessage(
              type: .error, id: message.id,
              payloadJSON: #"[{"message":"fixture rejected"}]"#)
          ])
        return
      }
      sendFrameSequence(
        on: connection,
        messages: [
          GraphQLTransportWSMessage(
            type: .next, id: message.id, payloadJSON: #"{"data":{"value":"fixture"}}"#),
          GraphQLTransportWSMessage(type: .complete, id: message.id),
        ])
    case .complete:
      sendFrame(on: connection, opcode: 0x8, payload: Data([0x03, 0xE8]))
    default:
      receiveFrame(on: connection)
    }
  }

  private func sendFrameSequence(
    on connection: NWConnection, messages: [GraphQLTransportWSMessage], index: Int = 0
  ) {
    guard index < messages.count, let payload = try? messages[index].encodedData() else {
      connection.cancel()
      return
    }
    var frame = Data([0x81])
    if payload.count < 126 {
      frame.append(UInt8(payload.count))
    } else if payload.count <= UInt16.max {
      frame.append(126)
      let length = UInt16(payload.count)
      frame.append(UInt8(length >> 8))
      frame.append(UInt8(length & 0xff))
    } else {
      frame.append(127)
      let length = UInt64(payload.count)
      for shift in stride(from: 56, through: 0, by: -8) {
        frame.append(UInt8((length >> UInt64(shift)) & 0xff))
      }
    }
    frame.append(payload)
    connection.send(
      content: frame,
      completion: .contentProcessed { [weak self, weak connection] error in
        guard let self, let connection, error == nil else {
          connection?.cancel()
          return
        }
        if index + 1 < messages.count {
          self.sendFrameSequence(on: connection, messages: messages, index: index + 1)
        } else {
          self.receiveFrame(on: connection)
        }
      })
  }

  private func receiveExactly(
    on connection: NWConnection, count: Int, buffer: Data = Data(),
    completion: @escaping @Sendable (Result<Data, Error>) -> Void
  ) {
    guard buffer.count < count else {
      completion(.success(buffer))
      return
    }
    connection.receive(minimumIncompleteLength: 1, maximumLength: count - buffer.count) {
      [weak self, weak connection] data, _, _, error in
      guard let self, let connection, let data else {
        completion(.failure(error ?? FixtureError.connectionClosed))
        return
      }
      var buffer = buffer
      buffer.append(data)
      self.receiveExactly(on: connection, count: count, buffer: buffer, completion: completion)
    }
  }

  private func payloadLength(baseLength: Int, extended: Data) throws -> Int {
    if baseLength < 126 { return baseLength }
    if baseLength == 126 {
      guard extended.count == 2 else { throw FixtureError.invalidFrame }
      return Int(extended[0]) << 8 | Int(extended[1])
    }
    guard extended.count == 8 else { throw FixtureError.invalidFrame }
    var value: UInt64 = 0
    for byte in extended { value = (value << 8) | UInt64(byte) }
    guard value <= UInt64(Int.max) else { throw FixtureError.invalidFrame }
    return Int(value)
  }

  private func unmask(_ data: Data, masked: Bool, length: Int) throws -> Data {
    guard data.count == length + (masked ? 4 : 0) else { throw FixtureError.invalidFrame }
    guard masked else { return data }
    let mask = Array(data.prefix(4))
    return Data(
      data.dropFirst(4).enumerated().map { index, byte in
        byte ^ mask[index % 4]
      })
  }

  private func sendFrame(on connection: NWConnection, opcode: UInt8, payload: Data) {
    var frame = Data([0x80 | opcode])
    if payload.count < 126 {
      frame.append(UInt8(payload.count))
    } else if payload.count <= UInt16.max {
      frame.append(126)
      let length = UInt16(payload.count)
      frame.append(UInt8(length >> 8))
      frame.append(UInt8(length & 0xff))
    } else {
      frame.append(127)
      let length = UInt64(payload.count)
      for shift in stride(from: 56, through: 0, by: -8) {
        frame.append(UInt8((length >> UInt64(shift)) & 0xff))
      }
    }
    frame.append(payload)
    connection.send(
      content: frame,
      completion: .contentProcessed { [weak self, weak connection] error in
        guard let self, let connection, error == nil else {
          connection?.cancel()
          return
        }
        self.receiveFrame(on: connection)
      })
  }
}
