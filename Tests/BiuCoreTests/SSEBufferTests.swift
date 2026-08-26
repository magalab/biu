import XCTest

@testable import BiuCore

final class SSEBufferTests: XCTestCase {
  func testDropsOldestEventWhenCountLimitIsReached() {
    var buffer = SSEEventBuffer(maximumEvents: 2, maximumBytes: 10_000)
    _ = buffer.append(SSEEvent(event: "message", data: "one", id: "1"))
    _ = buffer.append(SSEEvent(event: "message", data: "two", id: "2"))
    let result = buffer.append(SSEEvent(event: "message", data: "three", id: "3"))

    XCTAssertTrue(result.retained)
    XCTAssertEqual(buffer.events.map(\.id), ["2", "3"])
    XCTAssertEqual(buffer.droppedCount, 1)
  }

  func testRejectsEventLargerThanByteLimitWithoutGrowingBuffer() {
    var buffer = SSEEventBuffer(maximumEvents: 10, maximumBytes: 4)
    let result = buffer.append(SSEEvent(event: "message", data: "too large", id: nil))

    XCTAssertFalse(result.retained)
    XCTAssertTrue(buffer.events.isEmpty)
    XCTAssertEqual(buffer.currentBytes, 0)
    XCTAssertEqual(buffer.droppedCount, 1)
  }

  func testHighFrequencyProducerRemainsBounded() {
    var buffer = SSEEventBuffer(maximumEvents: 128, maximumBytes: 64 * 1024)
    for index in 0..<50_000 {
      _ = buffer.append(
        SSEEvent(event: "message", data: String(repeating: "x", count: 80), id: "\(index)"))
    }

    XCTAssertLessThanOrEqual(buffer.events.count, 128)
    XCTAssertLessThanOrEqual(buffer.currentBytes, 64 * 1024)
    XCTAssertGreaterThan(buffer.droppedCount, 0)
  }
}
