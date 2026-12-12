import Foundation
import XCTest

@testable import BiuCore

final class DeveloperToolsTests: XCTestCase {
  func testJSONFormattingCompactingEscapingAndQuery() throws {
    let source = #"{"user":{"name":"Biu","roles":["admin","reader"]}}"#

    XCTAssertEqual(
      try JSONDeveloperTools.format(source, indentation: .fourSpaces),
      """
      {
          "user": {
              "name": "Biu",
              "roles": [
                  "admin",
                  "reader"
              ]
          }
      }
      """)
    XCTAssertEqual(
      try JSONDeveloperTools.compact("{ \"b\": 2, \"a\": 1 }"),
      #"{"a":1,"b":2}"#)
    XCTAssertEqual(try JSONDeveloperTools.escapeString("line\n\"quoted\""), #""line\n\"quoted\"""#)
    XCTAssertEqual(try JSONDeveloperTools.unescapeString(#"line\n\"quoted\""#), "line\n\"quoted\"")

    let matches = try JSONDeveloperTools.query(source, path: "$.user.roles[*]")
    XCTAssertEqual(matches.map(\.path), ["$.user.roles[0]", "$.user.roles[1]"])
    XCTAssertEqual(matches.map(\.value), [#""admin""#, #""reader""#])
  }

  func testJSONDiffReportsNestedChanges() throws {
    let entries = try JSONDeveloperTools.diff(
      #"{"same":true,"removed":"x","nested":{"value":1}}"#,
      #"{"same":true,"added":"y","nested":{"value":2}}"#)

    XCTAssertEqual(entries.map(\.path), ["$.added", "$.nested.value", "$.removed"])
    XCTAssertEqual(entries.map(\.kind), [.added, .changed, .removed])
  }

  func testBase64URLAndURLEncodingRoundTrip() throws {
    let value = "hello / 世界"
    let encoded = EncodingDeveloperTools.encodeBase64(value, variant: .url)
    XCTAssertFalse(encoded.contains("="))
    XCTAssertEqual(try EncodingDeveloperTools.decodeBase64String(encoded, variant: .url), value)

    let urlEncoded = EncodingDeveloperTools.urlEncode("hello world&name=Biu")
    XCTAssertEqual(urlEncoded, "hello%20world%26name%3DBiu")
    XCTAssertEqual(try EncodingDeveloperTools.urlDecode(urlEncoded), "hello world&name=Biu")
  }

  func testHashAndHMACKnownVectors() {
    let data = Data("abc".utf8)
    XCTAssertEqual(
      HashDeveloperTools.digest(data, algorithm: .sha256),
      "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    XCTAssertEqual(
      HashDeveloperTools.hmac(data, key: Data("key".utf8), algorithm: .sha256),
      "9c196e32dc0175f86f4b1cb89289d6619de6bee699e4c378e68309ed97a1a6ab")
  }

  func testJWTEncodeInspectAndVerify() throws {
    let token = try JWTDeveloperTools.encodeHMAC(
      headerJSON: #"{"typ":"JWT"}"#,
      payloadJSON: #"{"sub":"biu","exp":4102444800}"#,
      key: "secret",
      algorithm: .sha256)

    let inspection = try JWTDeveloperTools.inspect(
      token, now: Date(timeIntervalSince1970: 1_700_000_000))
    XCTAssertEqual(inspection.algorithm, "HS256")
    let payload = try XCTUnwrap(try JSONDeveloperTools.parse(inspection.payload) as? [String: Any])
    XCTAssertEqual(payload["sub"] as? String, "biu")
    XCTAssertFalse(inspection.isExpired)
    XCTAssertTrue(try JWTDeveloperTools.verifyHMAC(token, key: "secret"))
    XCTAssertFalse(try JWTDeveloperTools.verifyHMAC(token, key: "wrong"))
  }

  func testTimeAndIDs() throws {
    let inspection = try TimeAndIDDeveloperTools.inspect("1700000000123")
    XCTAssertEqual(inspection.unixMilliseconds, "1700000000123")
    XCTAssertEqual(inspection.unixSeconds, "1700000000.123")
    XCTAssertEqual(
      try TimeAndIDDeveloperTools.inspect(inspection.iso8601).unixMilliseconds,
      inspection.unixMilliseconds)

    let threshold = try TimeAndIDDeveloperTools.inspect("10000000000")
    XCTAssertEqual(threshold.unixSeconds, "10000000")
    XCTAssertEqual(threshold.unixMilliseconds, "10000000000")

    let uuid = TimeAndIDDeveloperTools.uuidV7(now: Date(timeIntervalSince1970: 1_700_000_000))
    XCTAssertEqual(uuid.split(separator: "-")[2].first, "7")
    let ulid = TimeAndIDDeveloperTools.ulid(now: Date(timeIntervalSince1970: 1_700_000_000))
    XCTAssertEqual(ulid.count, 26)
    XCTAssertTrue(ulid.allSatisfy("0123456789ABCDEFGHJKMNPQRSTVWXYZ".contains))
  }

  func testURLInspection() throws {
    let inspection = try URLDeveloperTools.inspect(
      "https://api.example.test:8443/users?active=true&tag=swift#results")
    XCTAssertEqual(inspection.scheme, "https")
    XCTAssertEqual(inspection.host, "api.example.test")
    XCTAssertEqual(inspection.port, 8443)
    XCTAssertEqual(inspection.path, "/users")
    XCTAssertEqual(
      inspection.queryItems,
      [URLQueryPair(name: "active", value: "true"), URLQueryPair(name: "tag", value: "swift")])
  }

  func testURLInspectionAcceptsOpaqueURLsWithScheme() throws {
    XCTAssertEqual(try URLDeveloperTools.inspect("mailto:foo@bar.com").scheme, "mailto")
    XCTAssertEqual(try URLDeveloperTools.inspect("data:text/plain,hello").scheme, "data")
    XCTAssertEqual(try URLDeveloperTools.inspect("custom:").scheme, "custom")
  }

  func testCurlImporterParsesJSONHeadersAndBasicAuth() throws {
    let request = try CurlImporter.parse(
      """
      curl --request POST 'https://api.example.test/users' \\
        --header 'Content-Type: application/json' \\
        --header 'X-Trace: abc' \\
        --user 'alice:password' \\
        --data-raw '{"name":"Biu"}'
      """)

    XCTAssertEqual(request.method, .post)
    XCTAssertEqual(request.url, "https://api.example.test/users")
    XCTAssertEqual(request.headers.map(\.name), ["Content-Type", "X-Trace"])
    XCTAssertEqual(request.auth.kind, "basic")
    XCTAssertEqual(request.auth.username, "alice")
    XCTAssertEqual(request.auth.password, "password")
    XCTAssertEqual(request.body, .json(#"{"name":"Biu"}"#))
  }

  func testCurlImporterParsesGetFormDataAndMultipart() throws {
    let getRequest = try CurlImporter.parse(
      "curl -G 'https://api.example.test/search' --data-urlencode 'q=hello world'")
    XCTAssertEqual(getRequest.method, .get)
    XCTAssertEqual(getRequest.url, "https://api.example.test/search?q=hello%20world")

    let multipartRequest = try CurlImporter.parse(
      "curl -F 'avatar=@/tmp/avatar.png;type=image/png' -F 'name=Biu' https://api.example.test/upload"
    )
    XCTAssertEqual(multipartRequest.method, .post)
    guard case .multipart(let parts) = multipartRequest.body else {
      return XCTFail("Expected multipart body")
    }
    XCTAssertEqual(parts[0].filePath, "/tmp/avatar.png")
    XCTAssertEqual(parts[0].contentType, "image/png")
    XCTAssertEqual(parts[1].value, "Biu")

    let fileWithoutType = try CurlImporter.parse(
      "curl -F 'avatar=@/tmp/avatar.png' https://api.example.test/upload")
    guard case .multipart(let parts) = fileWithoutType.body else {
      return XCTFail("Expected multipart body")
    }
    XCTAssertEqual(parts.count, 1)
    XCTAssertEqual(parts[0].filePath, "/tmp/avatar.png")
    XCTAssertNil(parts[0].contentType)
  }

  func testCurlImporterPreservesProtocolFromURLScheme() throws {
    let webSocket = try CurlImporter.parse("curl wss://socket.example.test/chat")
    XCTAssertEqual(webSocket.protocolName, RequestProtocol.websocket.rawValue)
    XCTAssertEqual(webSocket.requestProtocol, .websocket)

    let mqtt = try CurlImporter.parse("curl mqtt://broker.example.test:1883")
    XCTAssertEqual(mqtt.protocolName, RequestProtocol.mqtt.rawValue)
    XCTAssertEqual(mqtt.requestProtocol, .mqtt)
    XCTAssertNotNil(mqtt.mqtt)
    XCTAssertTrue(mqtt.headers.isEmpty)

    let mqttWebSocket = try CurlImporter.parse(
      "curl mqtt+wss://broker.example.test:8084/mqtt")
    XCTAssertEqual(mqttWebSocket.protocolName, RequestProtocol.mqtt.rawValue)
    XCTAssertEqual(mqttWebSocket.requestProtocol, .mqtt)
    XCTAssertNotNil(mqttWebSocket.mqtt)

    let mqttQUIC = try CurlImporter.parse("curl mqtt+quic://broker.example.test:14567")
    XCTAssertEqual(mqttQUIC.requestProtocol, .mqtt)
    XCTAssertNotNil(mqttQUIC.mqtt)
  }

  func testCurlImporterMapsMQTTPublishAndCredentialsIntoConnectionSettings() throws {
    let request = try CurlImporter.parse(
      "curl --user alice:secret --data-raw '{\"ok\":true}' mqtt+wss://broker.example.test:8084/mqtt"
    )

    XCTAssertEqual(request.method, .get)
    XCTAssertEqual(request.mqtt?.username, "alice")
    XCTAssertEqual(request.mqtt?.password, "secret")
    XCTAssertEqual(request.mqtt?.publish?.payload, #"{"ok":true}"#)
    XCTAssertEqual(request.body, .none)
    XCTAssertTrue(request.headers.isEmpty)
  }

  func testHARImporterParsesAPIEntriesAndSanitizesCredentials() throws {
    let result = try HARImporter.parse(
      #"""
      {
        "log": {
          "version": "1.2",
          "title": "Biu capture",
          "entries": [
            {
              "_resourceType": "xhr",
              "comment": "List users",
              "request": {
                "method": "GET",
                "url": "https://api.example.test/users?active=true",
                "headers": [
                  {"name": "Accept", "value": "application/json"},
                  {"name": "Authorization", "value": "Bearer secret-token"},
                  {"name": "X-Trace", "value": "abc"}
                ],
                "queryString": [
                  {"name": "active", "value": "true"}
                ],
                "cookies": [
                  {"name": "session", "value": "cookie-secret"}
                ]
              },
              "response": {
                "status": 200,
                "content": {"mimeType": "application/json"}
              }
            },
            {
              "_resourceType": "image",
              "request": {
                "method": "GET",
                "url": "https://api.example.test/logo.png",
                "headers": [],
                "queryString": [],
                "cookies": []
              },
              "response": {
                "status": 200,
                "content": {"mimeType": "image/png"}
              }
            },
            {
              "_resourceType": "fetch",
              "request": {
                "method": "POST",
                "url": "https://api.example.test/graphql",
                "headers": [
                  {"name": "Content-Type", "value": "application/json"}
                ],
                "queryString": [],
                "cookies": [],
                "postData": {
                  "mimeType": "application/json; charset=UTF-8",
                  "text": "{\"query\":\"query Viewer { viewer { id } }\"}"
                }
              },
              "response": {
                "status": 200,
                "content": {"mimeType": "application/json"}
              }
            }
          ]
        }
      }
      """#)

    XCTAssertEqual(result.title, "Biu capture")
    XCTAssertEqual(result.entries.count, 3)
    XCTAssertEqual(result.likelyAPIEntries.map(\.request.name), ["List users", "POST graphql"])
    XCTAssertEqual(result.entries[0].responseStatus, 200)
    XCTAssertEqual(result.entries[0].request.url, "https://api.example.test/users")
    XCTAssertEqual(result.entries[0].request.queryParameters.map(\.name), ["active"])
    XCTAssertEqual(result.entries[0].request.auth.kind, "bearer")
    XCTAssertTrue(result.entries[0].containsSensitiveFields)

    let sanitized = result.entries[0].sanitizedRequest()
    XCTAssertEqual(sanitized.auth.kind, "none")
    XCTAssertEqual(sanitized.headers.map(\.name), ["Accept", "X-Trace"])
    XCTAssertEqual(sanitized.queryParameters.map(\.name), ["active"])

    guard case .json(let body) = result.entries[2].request.body else {
      return XCTFail("Expected JSON body")
    }
    XCTAssertEqual(body, #"{"query":"query Viewer { viewer { id } }"}"#)
  }

  func testHARImporterRecoversQueryParametersWhenHAROmitsQueryString() throws {
    let result = try HARImporter.parse(
      #"{"log":{"entries":[{"request":{"method":"GET","url":"https://api.example.test/users?token=secret&active=true","headers":[]}}]}}"#
    )

    let entry = try XCTUnwrap(result.entries.first)
    XCTAssertEqual(entry.request.url, "https://api.example.test/users")
    XCTAssertEqual(entry.request.queryParameters.map(\.name), ["token", "active"])
    XCTAssertEqual(entry.sanitizedRequest().queryParameters.map(\.name), ["active"])
  }

  func testHARImporterMapsFormAndMultipartBodiesAndReportsUnsupportedEntries() throws {
    let result = try HARImporter.parse(
      #"""
      {
        "log": {
          "version": "1.2",
          "entries": [
            {
              "request": {
                "method": "POST",
                "url": "https://api.example.test/search",
                "headers": [],
                "queryString": [],
                "cookies": [],
                "postData": {
                  "mimeType": "application/x-www-form-urlencoded",
                  "params": [
                    {"name": "q", "value": "hello world"},
                    {"name": "page", "value": "2"}
                  ]
                }
              }
            },
            {
              "request": {
                "method": "POST",
                "url": "https://api.example.test/upload",
                "headers": [],
                "queryString": [],
                "cookies": [],
                "postData": {
                  "mimeType": "multipart/form-data; boundary=abc",
                  "params": [
                    {"name": "name", "value": "Biu"},
                    {"name": "avatar", "fileName": "avatar.png", "contentType": "image/png"}
                  ]
                }
              }
            },
            {
              "request": {
                "method": "GET",
                "url": "file:///tmp/logo.png",
                "headers": [],
                "queryString": [],
                "cookies": []
              }
            }
          ]
        }
      }
      """#)

    XCTAssertEqual(result.entries.count, 2)
    XCTAssertEqual(result.warnings.count, 1)
    guard case .form(let fields) = result.entries[0].request.body else {
      return XCTFail("Expected form body")
    }
    XCTAssertEqual(fields.map(\.value), ["hello world", "2"])
    guard case .multipart(let parts) = result.entries[1].request.body else {
      return XCTFail("Expected multipart body")
    }
    XCTAssertEqual(parts[0].value, "Biu")
    XCTAssertEqual(parts[1].valueKind, "file")
    XCTAssertNil(parts[1].filePath)
    XCTAssertTrue(result.entries[1].warnings.contains { $0.contains("local file") })
  }

  func testHARImporterRejectsInvalidRootAndOversizedDocument() {
    XCTAssertThrowsError(try HARImporter.parse(#"{"version":"1.2"}"#)) { error in
      XCTAssertEqual(
        error as? DeveloperToolError,
        .invalidJSON("The HAR document must contain a log object."))
    }
    let oversized = Data(repeating: 0x20, count: 50 * 1024 * 1024 + 1)
    XCTAssertThrowsError(try HARImporter.parse(oversized)) { error in
      XCTAssertEqual(
        error as? DeveloperToolError,
        .unsupported("The HAR file exceeds the 50 MiB limit."))
    }
  }

  func testTimeInspectionRejectsNonFiniteAndOutOfRangeValues() {
    XCTAssertThrowsError(try TimeAndIDDeveloperTools.inspect("inf"))
    XCTAssertThrowsError(try TimeAndIDDeveloperTools.inspect("nan"))
    XCTAssertThrowsError(try TimeAndIDDeveloperTools.inspect("1e25"))
  }
}
