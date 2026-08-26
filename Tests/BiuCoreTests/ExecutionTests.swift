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

  func testCoordinatorAcceptsCancellationSummary() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let database = try LocalDatabase(path: directory.appendingPathComponent("runs.sqlite"))
    let snapshot = ExecutionSnapshot(
      requestID: UUID(), requestHash: "hash", method: .get, url: "https://example.com",
      environment: nil)
    let task = Task {
      try await ExecutionCoordinator(database: database).run(
        snapshot,
        operation: {
          try await Task.sleep(for: .seconds(10))
        },
        summaryForCancellation: { "protocol=sse state=cancelled events=3 dropped=2" })
    }
    try await Task.sleep(for: .milliseconds(20))
    task.cancel()

    do {
      _ = try await task.value
      XCTFail("Expected cancellation")
    } catch is CancellationError {
    }

    let runs = try database.recentRuns()
    XCTAssertEqual(runs.count, 1)
    XCTAssertEqual(runs[0].status, "cancelled")
    XCTAssertEqual(runs[0].summary, "protocol=sse state=cancelled events=3 dropped=2")
  }

  func testCoordinatorAcceptsFailureSummary() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let database = try LocalDatabase(path: directory.appendingPathComponent("runs.sqlite"))
    let snapshot = ExecutionSnapshot(
      requestID: UUID(), requestHash: "hash", method: .get, url: "https://example.com",
      environment: nil)
    let failure = NSError(domain: "test", code: 1)

    do {
      _ = try await ExecutionCoordinator(database: database).run(
        snapshot,
        operation: { throw failure },
        summaryForFailure: { "protocol=websocket state=failed received=2 sent=1 dropped=3" })
      XCTFail("Expected failure")
    } catch {
      XCTAssertEqual((error as NSError).domain, failure.domain)
    }

    let runs = try database.recentRuns()
    XCTAssertEqual(runs.count, 1)
    XCTAssertEqual(runs[0].status, "failed")
    XCTAssertEqual(
      runs[0].summary, "protocol=websocket state=failed received=2 sent=1 dropped=3")
  }
}
