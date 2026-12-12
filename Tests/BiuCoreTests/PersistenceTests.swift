import XCTest

@testable import BiuCore

final class PersistenceTests: XCTestCase {
  func testDatabaseStartsEmptyAndStoresRun() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let database = try LocalDatabase(path: directory.appendingPathComponent("local.sqlite"))
    XCTAssertEqual(try database.runCount(), 0)
    try database.recordRun(
      runID: UUID(), requestID: UUID(), status: "completed", startedAt: .now,
      environment: "development")
    XCTAssertEqual(try database.runCount(), 1)
    XCTAssertEqual(try database.recentRuns().count, 1)
    XCTAssertEqual(try database.recentRuns().first?.environment, "development")
  }

  func testPurgeRunsRemovesOnlyExpiredHistory() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let database = try LocalDatabase(path: directory.appendingPathComponent("local.sqlite"))
    try database.recordRun(
      runID: UUID(), requestID: UUID(), status: "completed",
      startedAt: Date(timeIntervalSinceNow: -86_400))
    try database.recordRun(runID: UUID(), requestID: UUID(), status: "completed", startedAt: .now)

    XCTAssertEqual(try database.purgeRuns(olderThan: Date(timeIntervalSinceNow: -3_600)), 1)
    XCTAssertEqual(try database.runCount(), 1)
  }

  func testCorruptDatabaseIsBackedUpAndRebuilt() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let path = directory.appendingPathComponent("local.sqlite")
    try Data("not a sqlite database".utf8).write(to: path)

    let database = try LocalDatabase(path: path)

    XCTAssertEqual(try database.runCount(), 0)
    let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    XCTAssertTrue(files.contains { $0.hasPrefix("local.sqlite.corrupt-") })
  }

  func testRunStoresRedactedExecutionSnapshot() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let database = try LocalDatabase(path: directory.appendingPathComponent("local.sqlite"))
    let requestID = UUID()
    let snapshot = ExecutionSnapshot(
      requestID: requestID,
      requestHash: "hash",
      method: .get,
      url: "https://example.com",
      environment: "dev",
      cookieNames: ["session"])

    try database.recordRun(
      runID: snapshot.runID, requestID: requestID, status: "completed", startedAt: .now,
      environment: "dev", snapshot: snapshot)

    XCTAssertEqual(try database.recentRuns().first?.snapshot?.cookieNames, ["session"])
    XCTAssertEqual(try database.recentRuns().first?.snapshot?.requestHash, "hash")
  }

  func testRunResponseCanBeStoredAndFilteredByRequest() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let database = try LocalDatabase(path: directory.appendingPathComponent("local.sqlite"))
    let requestID = UUID()
    let otherRequestID = UUID()
    let runID = UUID()
    try database.recordRun(
      runID: runID, requestID: requestID, status: "completed", startedAt: .now)
    try database.recordRun(
      runID: UUID(), requestID: otherRequestID, status: "completed", startedAt: .now)

    try database.storeResponse(
      runID: runID, body: "{\"name\":\"Biu\"}", contentType: "application/json")

    let runs = try database.recentRuns(for: requestID)
    XCTAssertEqual(runs.count, 1)
    XCTAssertEqual(runs.first?.responseBody, "{\"name\":\"Biu\"}")
    XCTAssertEqual(runs.first?.responseContentType, "application/json")
    XCTAssertTrue((try database.recentRuns(for: otherRequestID)).first?.responseBody == nil)
  }

  func testOversizedRunResponseIsNotStored() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let database = try LocalDatabase(path: directory.appendingPathComponent("local.sqlite"))
    let requestID = UUID()
    let runID = UUID()
    try database.recordRun(
      runID: runID, requestID: requestID, status: "completed", startedAt: .now)

    try database.storeResponse(
      runID: runID, body: String(repeating: "x", count: 2 * 1024 * 1024 + 1),
      contentType: "application/json")

    XCTAssertNil(try database.recentRuns(for: requestID).first?.responseBody)
  }

  func testDiagnosticsBundleExportsOnlyRunMetadataAndSnapshots() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let database = try LocalDatabase(path: directory.appendingPathComponent("local.sqlite"))
    let snapshot = ExecutionSnapshot(
      requestID: UUID(), requestHash: "safe-hash", method: .get, url: "https://example.com",
      environment: "dev")
    try database.recordRun(
      runID: snapshot.runID, requestID: snapshot.requestID, status: "completed", startedAt: .now,
      environment: "dev", summary: "execution failed", snapshot: snapshot)

    let bundleURL = directory.appendingPathComponent("bundle")
    try DiagnosticsBundleExporter().writeRecentRuns(from: database, to: bundleURL)
    let data = try Data(contentsOf: bundleURL.appendingPathComponent("diagnostics.json"))
    let text = String(decoding: data, as: UTF8.self)

    XCTAssertTrue(text.contains("safe-hash"))
    XCTAssertFalse(text.contains("Authorization"))
  }

  func testRecordRunPreservesStoredResponseBody() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let database = try LocalDatabase(path: directory.appendingPathComponent("local.sqlite"))
    let runID = UUID()
    let requestID = UUID()
    let startedAt = Date.now

    try database.recordRun(
      runID: runID, requestID: requestID, status: "running", startedAt: startedAt)
    try database.storeResponse(
      runID: runID, body: #"{"ok":true}"#, contentType: "application/json")
    try database.recordRun(
      runID: runID, requestID: requestID, status: "completed", startedAt: startedAt,
      finishedAt: .now, summary: "200")

    let run = try XCTUnwrap(database.recentRuns(for: requestID).first)
    XCTAssertEqual(run.status, "completed")
    XCTAssertEqual(run.responseBody, #"{"ok":true}"#)
    XCTAssertEqual(run.responseContentType, "application/json")
  }
}
