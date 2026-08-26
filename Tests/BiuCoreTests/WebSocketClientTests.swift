import Foundation
import XCTest

@testable import BiuCore

final class WebSocketClientTests: XCTestCase {
  func testWebSocketRequestPreparationPreservesHeadersAndRejectsHTTPURL() throws {
    let request = RequestDocument(
      name: "Chat", protocolName: "websocket", method: .get, url: "wss://example.com/socket",
      headers: [HeaderField(name: "Authorization", value: "Bearer token")],
      webSocketSubprotocols: ["chat", "superchat"])

    let prepared = try RequestPreparer().prepareWebSocket(request)

    XCTAssertEqual(prepared.url.absoluteString, "wss://example.com/socket")
    XCTAssertEqual(prepared.headers["Authorization"], "Bearer token")
    XCTAssertNil(prepared.body)
    XCTAssertEqual(prepared.webSocketSubprotocols, ["chat", "superchat"])

    let invalid = RequestDocument(
      name: "Invalid", protocolName: "websocket", method: .get, url: "https://example.com/socket")
    XCTAssertThrowsError(try RequestPreparer().prepareWebSocket(invalid))
  }

  func testWebSocketRequestPreparationRejectsMethodAndBody() {
    let method = RequestDocument(
      name: "Invalid method", protocolName: "websocket", method: .post,
      url: "wss://example.com/socket")
    XCTAssertThrowsError(try RequestPreparer().prepareWebSocket(method))

    let body = RequestDocument(
      name: "Invalid body", protocolName: "websocket", method: .get,
      url: "wss://example.com/socket", body: .text("hello", contentType: nil))
    XCTAssertThrowsError(try RequestPreparer().prepareWebSocket(body))
  }

  func testWebSocketRequestPreparationResolvesAndValidatesSubprotocols() throws {
    let request = RequestDocument(
      name: "Chat", protocolName: "websocket", method: .get, url: "wss://example.com/socket",
      variables: ["protocol": "chat"], webSocketSubprotocols: ["{{protocol}}"])

    let prepared = try RequestPreparer().prepareWebSocket(request)
    XCTAssertEqual(prepared.webSocketSubprotocols, ["chat"])

    let invalid = RequestDocument(
      name: "Invalid", protocolName: "websocket", method: .get, url: "wss://example.com/socket",
      webSocketSubprotocols: ["chat, superchat"])
    XCTAssertThrowsError(try RequestPreparer().prepareWebSocket(invalid))

    let duplicate = RequestDocument(
      name: "Duplicate", protocolName: "websocket", method: .get,
      url: "wss://example.com/socket", webSocketSubprotocols: ["chat", "chat"])
    XCTAssertThrowsError(try RequestPreparer().prepareWebSocket(duplicate))
  }
}
