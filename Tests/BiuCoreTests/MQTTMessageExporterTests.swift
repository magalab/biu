import Foundation
import XCTest

@testable import BiuCore

final class MQTTMessageExporterTests: XCTestCase {
  func testFilterMatchesTopicPayloadAndMetadata() {
    let incoming = MQTTMessage(
      direction: .incoming, topic: "biu/events", payload: Data("hello".utf8), qos: .atLeastOnce)
    let payloadMentionsRetain = MQTTMessage(
      direction: .incoming, topic: "biu/other", payload: Data("retain".utf8))
    let outgoing = MQTTMessage(
      direction: .outgoing, topic: "biu/other", payload: Data([0, 255]), retain: true)

    XCTAssertEqual(
      MQTTMessageFilter(query: "events").filter([incoming, payloadMentionsRetain, outgoing]).count,
      1)
    XCTAssertEqual(
      MQTTMessageFilter(query: "base64").filter([incoming, payloadMentionsRetain, outgoing]).count,
      1)
    XCTAssertEqual(
      MQTTMessageFilter(query: "retain").filter([incoming, payloadMentionsRetain, outgoing]).count,
      1)
    XCTAssertEqual(
      MQTTMessageFilter(query: "payload:retain").filter([incoming, payloadMentionsRetain, outgoing])
        .count,
      1)
    XCTAssertEqual(
      MQTTMessageFilter(query: "").filter([incoming, payloadMentionsRetain, outgoing]).count, 3)
  }

  func testExporterEscapesCSVAndPreservesBinaryAsBase64InJSON() throws {
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    let text = MQTTMessage(
      direction: .incoming,
      topic: "biu/events",
      payload: Data("hello, \"world\"\nnext".utf8),
      timestamp: date)
    let binary = MQTTMessage(
      direction: .outgoing, topic: "biu/binary", payload: Data([0, 255]), timestamp: date)

    let csv = MQTTMessageExporter.csv([text, binary])
    XCTAssertTrue(
      csv.hasPrefix(
        "\u{FEFF}id,timestamp,direction,topic,qos,retain,payload_encoding,payload,error\r\n"))
    XCTAssertTrue(csv.contains("\"hello, \"\"world\"\"\nnext\""))
    XCTAssertTrue(csv.contains("base64,AP8="))
    XCTAssertTrue(csv.contains("2023-11-14T22:13:20.000Z"))

    let json = try JSONSerialization.jsonObject(with: MQTTMessageExporter.json([text, binary]))
    guard let rows = json as? [[String: Any]] else {
      return XCTFail("Expected an array of exported messages")
    }
    XCTAssertEqual(rows.count, 2)
    XCTAssertEqual(rows[0]["id"] as? String, text.id.uuidString.lowercased())
    XCTAssertEqual(rows[0]["payload_encoding"] as? String, "utf8")
    XCTAssertEqual(rows[0]["payload"] as? String, "hello, \"world\"\nnext")
    XCTAssertEqual(rows[1]["payload_encoding"] as? String, "base64")
    XCTAssertEqual(rows[1]["payload"] as? String, "AP8=")
  }

  func testExporterUsesFractionalTimestampsAndBase64ForUnsafeUTF8() {
    let date = Date(timeIntervalSince1970: 1_700_000_000.125)
    let unsafeText = MQTTMessage(
      direction: .incoming, topic: "biu/binary", payload: Data([0, 1, 2, 27]), timestamp: date)

    let csv = MQTTMessageExporter.csv([unsafeText])

    XCTAssertTrue(csv.contains("2023-11-14T22:13:20.125Z"))
    XCTAssertTrue(csv.contains("base64,AAECGw=="))
  }

  func testFilterSearchesTheCompletePayload() {
    let payload = Data((String(repeating: "x", count: 16 * 1024) + "needle").utf8)
    let message = MQTTMessage(direction: .incoming, topic: "biu/events", payload: payload)

    XCTAssertTrue(MQTTMessageFilter(query: "needle").matches(message))
  }
}
