import Foundation
import XCTest

@testable import BiuCore

final class SSESessionRunnerTests: XCTestCase {
  override func tearDown() {
    SSERunnerStubURLProtocol.reset()
    super.tearDown()
  }

  func testManualRunReturnsEventsAndMetadata() async throws {
    let session = makeSession()
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/events")!,
      headers: [:], body: nil)
    let collector = SSEUpdateCollector()

    let result = try await SSESessionRunner().run(
      request: request, session: session, policy: SSEReconnectPolicy(),
      onUpdate: { update in await collector.append(update) })

    XCTAssertEqual(result.state, .completed)
    XCTAssertEqual(result.eventCount, 2)
    XCTAssertEqual(result.lastEventID, "2")
    XCTAssertEqual(result.reconnectCount, 0)
    let collectedEventCount = await collector.eventCount
    XCTAssertEqual(collectedEventCount, 2)
  }

  func testAutomaticReconnectUsesLastEventIDAndIncrementsGeneration() async throws {
    let session = makeSession()
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/events")!,
      headers: [:], body: nil)
    let policy = SSEReconnectPolicy(
      automatic: true, maximumAttempts: 1, initialDelay: .milliseconds(1),
      maximumDelay: .milliseconds(1), jitterFraction: 0)

    let result = try await SSESessionRunner().run(
      request: request, session: session, policy: policy,
      onUpdate: { _ in await Task.yield() })

    XCTAssertGreaterThanOrEqual(result.eventCount, 2)
    XCTAssertEqual(result.reconnectCount, 1)
    XCTAssertEqual(result.lastEventID, "2")
    XCTAssertEqual(SSERunnerStubURLProtocol.requests.count, 2)
    XCTAssertEqual(
      SSERunnerStubURLProtocol.requests[1].value(forHTTPHeaderField: "Last-Event-ID"), "2")
  }

  func testReconnectPolicyProviderReadsChangesDuringRun() async throws {
    let session = makeSession()
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/events")!,
      headers: [:], body: nil)
    let policy = SSEReconnectPolicy(
      automatic: true, maximumAttempts: 3, initialDelay: .milliseconds(1),
      maximumDelay: .milliseconds(1), jitterFraction: 0)
    let provider = SSEPolicyProvider(policy: policy)

    let result = try await SSESessionRunner().run(
      request: request, session: session, policy: policy,
      policyProvider: { await provider.policy },
      onUpdate: { update in
        if case .reconnecting = update {
          await provider.setPolicy(SSEReconnectPolicy())
        }
      })

    XCTAssertEqual(result.state, .completed)
    XCTAssertEqual(result.reconnectCount, 1)
    XCTAssertEqual(SSERunnerStubURLProtocol.requests.count, 1)
  }

  func testAutomaticReconnectUsesIDOnlyEventAsLastEventID() async throws {
    SSERunnerStubURLProtocol.setIDOnlyFirstResponse(true)
    let session = makeSession()
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/events")!,
      headers: [:], body: nil)
    let policy = SSEReconnectPolicy(
      automatic: true, maximumAttempts: 1, initialDelay: .milliseconds(1),
      maximumDelay: .milliseconds(1), jitterFraction: 0)

    _ = try await SSESessionRunner().run(
      request: request, session: session, policy: policy,
      onUpdate: { _ in await Task.yield() })

    XCTAssertEqual(SSERunnerStubURLProtocol.requests.count, 2)
    XCTAssertEqual(
      SSERunnerStubURLProtocol.requests[1].value(forHTTPHeaderField: "Last-Event-ID"), "cursor-1")
  }

  func testInitialDroppedCountIsPreservedInMetadata() async throws {
    let session = makeSession()
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/events")!,
      headers: [:], body: nil)

    let result = try await SSESessionRunner().run(
      request: request, session: session, initialDroppedCount: 7,
      onUpdate: { _ in await Task.yield() })

    XCTAssertEqual(result.droppedCount, 7)
  }

  private func makeSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [SSERunnerStubURLProtocol.self]
    return URLSession(configuration: configuration)
  }
}

private actor SSEUpdateCollector {
  private(set) var updates: [SSESessionUpdate] = []

  var eventCount: Int {
    updates.reduce(into: 0) { count, update in
      if case .event = update { count += 1 }
    }
  }

  func append(_ update: SSESessionUpdate) {
    updates.append(update)
  }
}

private actor SSEPolicyProvider {
  private(set) var policy: SSEReconnectPolicy

  init(policy: SSEReconnectPolicy) {
    self.policy = policy
  }

  func setPolicy(_ policy: SSEReconnectPolicy) {
    self.policy = policy
  }
}

private final class SSERunnerStubURLProtocol: URLProtocol {
  private static let state = SSERunnerStubState()

  static var requests: [URLRequest] { state.requests }

  static func setIDOnlyFirstResponse(_ value: Bool) { state.idOnlyFirstResponse = value }

  static func reset() { state.reset() }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    Self.state.append(request)
    let response = HTTPURLResponse(
      url: request.url!, statusCode: 200, httpVersion: nil,
      headerFields: ["Content-Type": "text/event-stream"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    let body: String
    if Self.state.consumeIDOnlyFirstResponse() {
      body = "id: cursor-1\n\n"
    } else {
      body = "id: 1\ndata: first\n\nid: 2\ndata: second\n\n"
    }
    client?.urlProtocol(self, didLoad: Data(body.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}

private final class SSERunnerStubState: @unchecked Sendable {
  private let lock = NSLock()
  private var storedRequests: [URLRequest] = []
  private var storedIDOnlyFirstResponse = false

  var requests: [URLRequest] {
    lock.lock()
    defer { lock.unlock() }
    return storedRequests
  }

  func append(_ request: URLRequest) {
    lock.lock()
    storedRequests.append(request)
    lock.unlock()
  }

  var idOnlyFirstResponse: Bool {
    get {
      lock.lock()
      defer { lock.unlock() }
      return storedIDOnlyFirstResponse
    }
    set {
      lock.lock()
      storedIDOnlyFirstResponse = newValue
      lock.unlock()
    }
  }

  func consumeIDOnlyFirstResponse() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard storedIDOnlyFirstResponse, storedRequests.count == 1 else { return false }
    storedIDOnlyFirstResponse = false
    return true
  }

  func reset() {
    lock.lock()
    storedRequests.removeAll()
    storedIDOnlyFirstResponse = false
    lock.unlock()
  }
}
