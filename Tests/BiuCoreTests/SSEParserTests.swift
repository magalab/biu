import Foundation
import XCTest

@testable import BiuCore

final class SSEParserTests: XCTestCase {
  func testParsesMultilineEventsAndKeepsLastEventID() throws {
    var parser = SSEParser()
    let output = try parser.feed(
      Data("id: 42\nevent: update\ndata: hello\ndata: world\n\n".utf8),
      receivedAt: Date(timeIntervalSince1970: 10))

    guard case .event(let event) = try XCTUnwrap(output.first) else {
      return XCTFail("Expected an event")
    }
    XCTAssertEqual(event.event, "update")
    XCTAssertEqual(event.data, "hello\nworld")
    XCTAssertEqual(event.id, "42")
    XCTAssertEqual(event.receivedAt, Date(timeIntervalSince1970: 10))

    let next = try parser.feed(Data("data: next\n\n".utf8))
    guard case .event(let nextEvent) = try XCTUnwrap(next.first) else {
      return XCTFail("Expected a second event")
    }
    XCTAssertEqual(nextEvent.event, "message")
    XCTAssertEqual(nextEvent.data, "next")
    XCTAssertEqual(nextEvent.id, "42")
  }

  func testSupportsLineEndingsCommentsBOMAndUnknownFields() throws {
    var parser = SSEParser()
    let output = try parser.feed(
      Data("\u{FEFF}: comment\r\nevent: named\rdata: value\r\nunknown: ignored\r\n\r".utf8))

    guard case .event(let event) = try XCTUnwrap(output.first) else {
      return XCTFail("Expected an event")
    }
    XCTAssertEqual(event.event, "named")
    XCTAssertEqual(event.data, "value")
  }

  func testRetryIsReportedAndInvalidRetryIsIgnored() throws {
    var parser = SSEParser()
    let output = try parser.feed(Data("retry: 1500\nretry: no\ndata: ready\n\n".utf8))

    XCTAssertEqual(output.count, 2)
    guard case .retry(milliseconds: 1500) = output[0] else {
      return XCTFail("Expected retry output")
    }
    guard case .event(let event) = output[1] else {
      return XCTFail("Expected event output")
    }
    XCTAssertEqual(event.data, "ready")
  }

  func testIDContainingNullIsIgnoredAndEmptyIDResetsIt() throws {
    var parser = SSEParser()
    _ = try parser.feed(Data("id: keep\ndata: one\n\n".utf8))
    let ignored = try parser.feed(Data("id: bad\u{0000}value\ndata: two\n\n".utf8))
    let reset = try parser.feed(Data("id:\ndata: three\n\n".utf8))

    guard case .event(let ignoredEvent) = try XCTUnwrap(ignored.first),
      case .event(let resetEvent) = try XCTUnwrap(reset.first)
    else { return XCTFail("Expected events") }
    XCTAssertEqual(ignoredEvent.id, "keep")
    XCTAssertEqual(resetEvent.id, "")
  }

  func testIDOnlyEventUpdatesReconnectCursorWithoutEmittingEvent() throws {
    var parser = SSEParser()
    let output = try parser.feed(Data("id: cursor-42\n\n".utf8))

    XCTAssertEqual(output, [.lastEventID("cursor-42")])
    let next = try parser.feed(Data("data: resumed\n\n".utf8))
    guard case .event(let event) = try XCTUnwrap(next.first) else {
      return XCTFail("Expected an event")
    }
    XCTAssertEqual(event.id, "cursor-42")
  }

  func testRejectsOversizedLineAndEvent() {
    var lineParser = SSEParser(maximumLineBytes: 4, maximumEventBytes: 100)
    XCTAssertThrowsError(try lineParser.feed(Data("data: too long\n".utf8))) { error in
      XCTAssertEqual((error as? BiuError)?.category, .parse)
    }

    var eventParser = SSEParser(maximumLineBytes: 100, maximumEventBytes: 5)
    XCTAssertThrowsError(try eventParser.feed(Data("data: 12345\n".utf8))) { error in
      XCTAssertEqual((error as? BiuError)?.category, .parse)
    }
  }

  func testIncompleteUTF8AcrossChunksIsDecodedAtLineBoundary() throws {
    var parser = SSEParser()
    let value = Array("data: café\n\n".utf8)
    let split = value.firstIndex(of: 0xA9)!
    _ = try parser.feed(Data(value[..<split]))
    let output = try parser.feed(Data(value[split...]))

    guard case .event(let event) = try XCTUnwrap(output.first) else {
      return XCTFail("Expected an event")
    }
    XCTAssertEqual(event.data, "café")
  }

  func testInvalidUTF8IsAParseError() {
    var parser = SSEParser()
    XCTAssertThrowsError(try parser.feed(Data([0x64, 0x61, 0x74, 0x61, 0x3A, 0x20, 0xFF, 0x0A]))) {
      error in
      guard case BiuError.classified(.parse, _) = error else {
        return XCTFail("Expected parse error, got \(error)")
      }
    }
  }
}
