import Foundation
import XCTest

@testable import BiuCore

final class WebSocketMessageBufferTests: XCTestCase {
  func testDropsOldestMessagesWhenCountLimitIsReached() {
    var buffer = WebSocketMessageBuffer(maximumMessages: 2, maximumBytes: 10_000)
    _ = buffer.append(message("one"))
    _ = buffer.append(message("two"))
    let result = buffer.append(message("three"))

    XCTAssertTrue(result.retained)
    XCTAssertEqual(buffer.messages.compactMap { frameText($0.frame) }, ["two", "three"])
    XCTAssertEqual(buffer.droppedCount, 1)
  }

  func testRejectsOversizedBinaryMessageWithoutGrowingBuffer() {
    var buffer = WebSocketMessageBuffer(maximumMessages: 10, maximumBytes: 4)
    let result = buffer.append(
      WebSocketMessage(direction: .incoming, frame: .binary(Data([1, 2, 3, 4, 5]))))

    XCTAssertFalse(result.retained)
    XCTAssertTrue(buffer.messages.isEmpty)
    XCTAssertEqual(buffer.currentBytes, 0)
    XCTAssertEqual(buffer.droppedCount, 1)
  }

  func testHighFrequencyMessagesRemainBounded() {
    var buffer = WebSocketMessageBuffer(maximumMessages: 128, maximumBytes: 64 * 1024)
    for index in 0..<50_000 {
      _ = buffer.append(message(String(repeating: "x", count: 80) + "-\(index)"))
    }

    XCTAssertLessThanOrEqual(buffer.messages.count, 128)
    XCTAssertLessThanOrEqual(buffer.currentBytes, 64 * 1024)
    XCTAssertGreaterThan(buffer.droppedCount, 0)
  }

  private func message(_ text: String) -> WebSocketMessage {
    WebSocketMessage(direction: .incoming, frame: .text(text))
  }

  private func frameText(_ frame: WebSocketFrame) -> String? {
    guard case .text(let value) = frame else { return nil }
    return value
  }
}
