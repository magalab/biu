import Foundation
import XCTest

@testable import BiuCore

final class HTTPTests: XCTestCase {
  func testHTTPTransportDoesNotAttachBodyToGET() throws {
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com")!,
      headers: [:], body: Data("stale".utf8))

    let urlRequest = try HTTPTransportSupport.makeURLRequest(
      from: request, timeout: 30, cookieJar: nil)

    XCTAssertNil(urlRequest.httpBody)
  }

  func testHTTPClientRejectsInvalidDirectHeaderNamesAndValues() async throws {
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com")!,
      headers: ["Bad Header": "value"], body: nil)

    do {
      _ = try await HTTPClient().send(request)
      XCTFail("Expected invalid header name to be rejected")
    } catch let error as BiuError {
      guard case .validation = error else {
        XCTFail("Expected validation error, got \(error)")
        return
      }
    }
  }

  func testSendsPreparedRequestThroughInjectedSession() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubURLProtocol.self]
    let session = URLSession(configuration: configuration)
    let request = PreparedRequest(
      id: BiuID.uuidv7(),
      method: .post,
      url: URL(string: "https://example.com/test")!,
      headers: ["Content-Type": "application/json"],
      body: Data(#"{"hello":"world"}"#.utf8))

    let response = try await HTTPClient(session: session).send(request)
    XCTAssertEqual(response.statusCode, 201)
    XCTAssertEqual(response.body, StubURLProtocol.responseData)
  }

  func testResponseBodyIsBoundedAndMarkedTruncated() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [LargeStubURLProtocol.self]
    let session = URLSession(configuration: configuration)
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/large")!,
      headers: [:], body: nil)

    let response = try await HTTPClient(maxResponseBytes: 16, session: session).send(request)

    XCTAssertEqual(response.body.count, 16)
    XCTAssertTrue(response.isTruncated)
  }

  func testTenMegabyteResponseSmokeIsBounded() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [LargeSmokeStubURLProtocol.self]
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/smoke")!,
      headers: [:], body: nil)

    let response = try await HTTPClient(configuration: configuration).send(request)

    XCTAssertEqual(response.body.count, 10 * 1024 * 1024)
    XCTAssertTrue(response.isTruncated)
  }

  func testExplicitFullResponseCaptureStreamsToFile() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [LargeSmokeStubURLProtocol.self]
    let output = directory.appendingPathComponent("response.body")
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/smoke")!,
      headers: [:], body: nil)

    let response = try await HTTPClient(
      maxResponseBytes: 16, configuration: configuration, fullResponseURL: output
    ).send(request)

    XCTAssertEqual(response.body.count, 16)
    XCTAssertTrue(response.isTruncated)
    XCTAssertEqual(try Data(contentsOf: output).count, 11 * 1024 * 1024)
    XCTAssertEqual(response.fullResponseURL, output)
  }

  func testMediaResponseStreamsToFileWithoutRaisingMemoryLimit() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [WAVStubURLProtocol.self]
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/audio")!,
      headers: [:], body: nil)

    let response = try await HTTPClient(
      maxResponseBytes: 16, configuration: configuration, mediaResponseDirectory: directory
    ).send(request)

    XCTAssertEqual(response.body.count, 16)
    XCTAssertEqual(response.totalBytes, 64)
    XCTAssertTrue(response.isTruncated)
    let output = try XCTUnwrap(response.fullResponseURL)
    XCTAssertEqual(output.pathExtension, "wav")
    XCTAssertEqual(try Data(contentsOf: output).count, 64)
  }

  func testImageResponseStreamsToFileForPreview() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [ImageStubURLProtocol.self]
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/image")!,
      headers: [:], body: nil)

    let response = try await HTTPClient(
      maxResponseBytes: 4, configuration: configuration, mediaResponseDirectory: directory
    ).send(request)

    let output = try XCTUnwrap(response.fullResponseURL)
    XCTAssertEqual(output.pathExtension, "png")
    XCTAssertEqual(try Data(contentsOf: output), ImageStubURLProtocol.responseData)
    XCTAssertTrue(response.isTruncated)
  }

  func testHundredMegabyteResponseDegradesHonestly() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [LargeSmokeStubURLProtocol.self]
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/hundred")!,
      headers: [:], body: nil)

    let response = try await HTTPClient(
      maxResponseBytes: 10 * 1024 * 1024, configuration: configuration
    )
    .send(request)

    XCTAssertEqual(response.body.count, 10 * 1024 * 1024)
    XCTAssertTrue(response.isTruncated)
  }

  func testProxyConfigurationIsAppliedToURLSessionConfiguration() {
    let configuration = URLSessionConfiguration.ephemeral
    _ = HTTPClient(
      configuration: configuration, proxy: HTTPProxyConfiguration(host: "127.0.0.1", port: 8080))

    let proxy = configuration.connectionProxyDictionary
    XCTAssertEqual(proxy?["HTTPProxy"] as? String, "127.0.0.1")
    XCTAssertEqual(proxy?["HTTPPort"] as? Int, 8080)
  }

  func testCookieJarMergesResponseCookiesAndBuildsRequestHeader() throws {
    let url = URL(string: "https://example.com/users")!
    let jar = CookieJar()

    jar.merge(
      responseHeaders: ["Set-Cookie": "session=abc123; Domain=example.com; Path=/"], for: url)

    XCTAssertEqual(jar.header(for: url), "session=abc123")
    XCTAssertNil(jar.header(for: URL(string: "https://other.example/users")!))
  }

  func testCookiePathMatchesSegmentBoundaries() throws {
    let jar = CookieJar()
    let url = URL(string: "https://example.com/api/users")!
    jar.merge(
      responseHeaders: ["Set-Cookie": "session=abc; Domain=example.com; Path=/api"], for: url)

    XCTAssertEqual(jar.header(for: URL(string: "https://example.com/api/items")!), "session=abc")
    XCTAssertNil(jar.header(for: URL(string: "https://example.com/apix/items")!))
  }

  func testCookieJarFiltersExpiredCookiesFromReadsAndSnapshots() throws {
    let expired = try XCTUnwrap(
      HTTPCookie(properties: [
        .domain: "example.com", .path: "/", .name: "expired", .value: "gone",
        .expires: Date(timeIntervalSinceNow: -60),
      ]))
    let live = try XCTUnwrap(
      HTTPCookie(properties: [
        .domain: "example.com", .path: "/", .name: "live", .value: "ok",
        .expires: Date(timeIntervalSinceNow: 60),
      ]))
    let jar = CookieJar(cookies: [expired, live])
    let url = URL(string: "https://example.com")!

    XCTAssertEqual(jar.header(for: url), "live=ok")
    XCTAssertEqual(jar.snapshot().map(\.name), ["live"])
    XCTAssertEqual(jar.snapshotNames(), ["live"])
  }

  func testCrossOriginRedirectDropsSSEAndWebSocketSensitiveHeaders() throws {
    let session = URLSession(configuration: .ephemeral)
    let task = session.dataTask(with: URL(string: "https://source.example")!)
    let response = try XCTUnwrap(
      HTTPURLResponse(
        url: URL(string: "https://source.example/start")!, statusCode: 302, httpVersion: nil,
        headerFields: nil))
    var request = URLRequest(url: URL(string: "https://other.example/target")!)
    request.setValue("Bearer token", forHTTPHeaderField: "Authorization")
    request.setValue("session=secret", forHTTPHeaderField: "Cookie")
    request.setValue("cursor-42", forHTTPHeaderField: "Last-Event-ID")
    request.setValue("secret-subprotocol", forHTTPHeaderField: "Sec-WebSocket-Protocol")
    request.setValue("keep", forHTTPHeaderField: "X-Request-ID")

    var redirectedRequest: URLRequest?
    SensitiveRedirectDelegate().urlSession(
      session, task: task, willPerformHTTPRedirection: response, newRequest: request
    ) { redirectedRequest = $0 }

    XCTAssertNil(redirectedRequest?.value(forHTTPHeaderField: "Authorization"))
    XCTAssertNil(redirectedRequest?.value(forHTTPHeaderField: "Cookie"))
    XCTAssertNil(redirectedRequest?.value(forHTTPHeaderField: "Last-Event-ID"))
    XCTAssertNil(redirectedRequest?.value(forHTTPHeaderField: "Sec-WebSocket-Protocol"))
    XCTAssertEqual(redirectedRequest?.value(forHTTPHeaderField: "X-Request-ID"), "keep")
  }

  func testResponseHeadersCanBeRedactedBeforePresentation() {
    let headers = [
      HTTPHeader(name: "Set-Cookie", value: "session=secret"),
      HTTPHeader(name: "X-Trace", value: "trace-secret"),
    ]

    let redacted = HTTPTransportSupport.redactedHeaderFields(
      from: headers, secretValues: ["trace-secret"])

    XCTAssertEqual(redacted[0].value, "<redacted>")
    XCTAssertEqual(redacted[1].value, "<redacted>")
  }

  func testConnectionTimeoutHelperReportsTimeout() async {
    do {
      _ = try await HTTPTransportSupport.withTimeout(0.01) {
        try await Task.sleep(for: .seconds(1))
        return true
      }
      XCTFail("Expected a connection timeout")
    } catch let error as BiuError {
      XCTAssertEqual(error.category, .timeout)
    } catch {
      XCTFail("Expected a BiuError timeout, got \(error)")
    }
  }

  func testHTTPClientCarriesCookieJarBetweenRuns() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [CookieStubURLProtocol.self]
    let jar = CookieJar()
    let setRequest = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/set")!,
      headers: [:], body: nil)
    let readRequest = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/read")!,
      headers: [:], body: nil)

    _ = try await HTTPClient(configuration: configuration, cookieJar: jar).send(setRequest)
    let response = try await HTTPClient(configuration: configuration, cookieJar: jar).send(
      readRequest)

    XCTAssertEqual(response.statusCode, 200)
  }

  func testCrossOriginRedirectDropsSensitiveHeaders() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [RedirectStubURLProtocol.self]
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://start.example/start")!,
      headers: [
        "Authorization": "Bearer secret", "Cookie": "session=abc", "X-Api-Key": "secret",
      ], body: nil)

    let response = try await HTTPClient(configuration: configuration).send(request)

    XCTAssertEqual(response.statusCode, 200)
  }

  func testCancellationSurfacesAsCancellationError() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [SlowStubURLProtocol.self]
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/slow")!,
      headers: [:], body: nil)
    let task = Task { try await HTTPClient(configuration: configuration).send(request) }
    try await Task.sleep(nanoseconds: 20_000_000)
    task.cancel()

    do {
      _ = try await task.value
      XCTFail("Expected cancellation")
    } catch is CancellationError {
      // Expected.
    }
  }

  func testURLSessionTimeoutIsClassifiedAsTimeout() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [TimeoutStubURLProtocol.self]
    let request = PreparedRequest(
      id: BiuID.uuidv7(), method: .get, url: URL(string: "https://example.com/timeout")!,
      headers: [:], body: nil)

    do {
      _ = try await HTTPClient(configuration: configuration).send(request)
      XCTFail("Expected a timeout")
    } catch let error as BiuError {
      XCTAssertEqual(error.category, .timeout)
      XCTAssertEqual(error.localizedDescription, URLError(.timedOut).localizedDescription)
    }
  }
}

private final class StubURLProtocol: URLProtocol {
  static let responseData = Data(#"{"ok":true}"#.utf8)

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let response = HTTPURLResponse(
      url: request.url!, statusCode: 201, httpVersion: nil,
      headerFields: ["Content-Type": "application/json"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Self.responseData)
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

private final class LargeStubURLProtocol: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let response = HTTPURLResponse(
      url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(repeating: 0x41, count: 64))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

private final class WAVStubURLProtocol: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let response = HTTPURLResponse(
      url: request.url!, statusCode: 200, httpVersion: nil,
      headerFields: ["Content-Type": "audio/wav"])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(repeating: 0x41, count: 64))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

private final class ImageStubURLProtocol: URLProtocol {
  static let responseData = Data(repeating: 0x89, count: 64)

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let response = HTTPURLResponse(
      url: request.url!, statusCode: 200, httpVersion: nil,
      headerFields: ["Content-Type": "image/png"]
    )!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Self.responseData)
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

private final class RedirectStubURLProtocol: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    if request.url?.path == "/start" {
      let redirected = URLRequest(url: URL(string: "https://other.example/final")!)
      let response = HTTPURLResponse(
        url: request.url!, statusCode: 302, httpVersion: nil,
        headerFields: ["Location": redirected.url!.absoluteString])!
      client?.urlProtocol(self, wasRedirectedTo: redirected, redirectResponse: response)
      return
    }

    let sensitiveHeaderPresent =
      request.value(forHTTPHeaderField: "Authorization") != nil
      || request.value(forHTTPHeaderField: "Cookie") != nil
      || request.value(forHTTPHeaderField: "X-Api-Key") != nil
    let response = HTTPURLResponse(
      url: request.url!, statusCode: sensitiveHeaderPresent ? 418 : 200,
      httpVersion: nil, headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data("ok".utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

private final class SlowStubURLProtocol: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {}
  override func stopLoading() {}
}

private final class TimeoutStubURLProtocol: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
  }
  override func stopLoading() {}
}

private final class CookieStubURLProtocol: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let isRead = request.url?.path == "/read"
    let hasCookie = request.value(forHTTPHeaderField: "Cookie")?.contains("session=abc") == true
    let response = HTTPURLResponse(
      url: request.url!, statusCode: isRead && !hasCookie ? 400 : 200,
      httpVersion: nil,
      headerFields: isRead ? nil : ["Set-Cookie": "session=abc; Domain=example.com; Path=/"]
    )!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data("ok".utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

private final class LargeSmokeStubURLProtocol: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let response = HTTPURLResponse(
      url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    let size = request.url?.path == "/hundred" ? 100 * 1024 * 1024 : 11 * 1024 * 1024
    client?.urlProtocol(self, didLoad: Data(repeating: 0x42, count: size))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}
