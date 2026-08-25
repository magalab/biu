import XCTest

@testable import BiuCore

final class ExecutionTests: XCTestCase {
  func testLimiterTransfersPermitToWaitingExecution() async throws {
    let limiter = ExecutionLimiter(maximum: 1)
    try await limiter.acquire()
    let waiter = Task {
      do {
        try await limiter.acquire()
        return true
      } catch {
        return false
      }
    }
    try await Task.sleep(nanoseconds: 20_000_000)
    XCTAssertFalse(waiter.isCancelled)

    await limiter.release()
    let acquired = await waiter.value
    XCTAssertTrue(acquired)
    await limiter.release()
  }

  func testCancelledLimiterWaiterIsRemoved() async throws {
    let limiter = ExecutionLimiter(maximum: 1)
    try await limiter.acquire()
    let waiter = Task {
      do {
        try await limiter.acquire()
        return false
      } catch is CancellationError {
        return true
      }
    }
    try await Task.sleep(nanoseconds: 20_000_000)
    waiter.cancel()
    let wasCancelled = try await waiter.value
    XCTAssertTrue(wasCancelled)
    await limiter.release()
  }

  func testCoordinatorUsesResultSnapshotForCompletion() async throws {
    let snapshot = ExecutionSnapshot(
      requestID: UUID(), requestHash: "hash", method: .get, url: "https://example.com",
      environment: nil)
    let result = try await ExecutionCoordinator().run(
      snapshot,
      operation: { true },
      snapshotForResult: { _ in snapshot.withResponseTruncated(true) })

    XCTAssertTrue(result)
  }
}
