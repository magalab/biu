import Foundation
import XCTest

@testable import BiuCore

final class SSEClientTests: XCTestCase {
  override func tearDown() {
    SSEStubURLProtocol.reset()
    super.tearDown()
  }

  func testConnectsParsesEventsAndSendsLastEventID() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [SSEStubURLProtocol.self]
    let session = URLSession(configuration: configuration)
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/events")!,
      headers: ["Accept": "text/event-stream"], body: nil)

    let connection = try await SSEClient(session: session).connect(
      request, lastEventID: "42", connectionGeneration: 3)
    var events: [SSEEvent] = []
    for try await event in connection.events { events.append(event) }

    XCTAssertEqual(events.count, 2)
    XCTAssertEqual(events[0].event, "message")
    XCTAssertEqual(events[0].data, "hello")
    XCTAssertEqual(events[0].connectionGeneration, 3)
    XCTAssertEqual(events[1].id, "44")
    XCTAssertEqual(SSEStubURLProtocol.lastRequest?.value(forHTTPHeaderField: "Last-Event-ID"), "42")
    XCTAssertEqual(
      SSEStubURLProtocol.lastRequest?.value(forHTTPHeaderField: "Accept"), "text/event-stream")
  }

  func testOmitsEmptyLastEventIDHeader() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [SSEStubURLProtocol.self]
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/events")!,
      headers: [:], body: nil)

    let connection = try await SSEClient(session: URLSession(configuration: configuration)).connect(
      request, lastEventID: "")
    for try await _ in connection.events {}

    XCTAssertNil(SSEStubURLProtocol.lastRequest?.value(forHTTPHeaderField: "Last-Event-ID"))
  }

  func testRejectsNonEventStreamContentType() async throws {
    SSEStubURLProtocol.setResponseHeaders(["Content-Type": "application/json"])
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [SSEStubURLProtocol.self]
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/events")!,
      headers: [:], body: nil)

    do {
      _ = try await SSEClient(session: URLSession(configuration: configuration)).connect(request)
      XCTFail("Expected Content-Type validation failure")
    } catch let error as BiuError {
      XCTAssertEqual(error.category, .parse)
    }
  }

  func testSSERequestPreparationAddsAcceptAndRejectsBody() throws {
    let request = RequestDocument(
      name: "Events", protocolName: "sse", method: .get, url: "https://example.com/events")
    let prepared = try RequestPreparer().prepareSSE(request)
    XCTAssertEqual(prepared.headers["Accept"], "text/event-stream")

    let invalid = RequestDocument(
      name: "Invalid", protocolName: "sse", method: .get, url: "https://example.com/events",
      body: .text("not allowed", contentType: nil))
    XCTAssertThrowsError(try RequestPreparer().prepareSSE(invalid))
  }
}

private final class SSEStubURLProtocol: URLProtocol {
  private static let state = SSEStubState()

  static var lastRequest: URLRequest? { state.lastRequest }

  static func setResponseHeaders(_ headers: [String: String]) {
    state.setResponseHeaders(headers)
  }

  static func reset() {
    state.reset()
  }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    Self.state.record(request)
    let headers = Self.state.responseHeaders
    let response = HTTPURLResponse(
      url: request.url!, statusCode: 200, httpVersion: nil, headerFields: headers)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data("data: hello\n\nid: 44\ndata: world\n\n".utf8))
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}

private final class SSEStubState: @unchecked Sendable {
  private let lock = NSLock()
  private var storedHeaders = ["Content-Type": "text/event-stream; charset=utf-8"]
  private var storedRequest: URLRequest?

  var responseHeaders: [String: String] {
    lock.lock()
    defer { lock.unlock() }
    return storedHeaders
  }

  var lastRequest: URLRequest? {
    lock.lock()
    defer { lock.unlock() }
    return storedRequest
  }

  func setResponseHeaders(_ headers: [String: String]) {
    lock.lock()
    storedHeaders = headers
    lock.unlock()
  }

  func record(_ request: URLRequest) {
    lock.lock()
    storedRequest = request
    lock.unlock()
  }

  func reset() {
    lock.lock()
    storedHeaders = ["Content-Type": "text/event-stream; charset=utf-8"]
    storedRequest = nil
    lock.unlock()
  }
}
