import Compression
import Foundation
import Network
import XCTest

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

private enum FixtureError: Error { case noPort }
