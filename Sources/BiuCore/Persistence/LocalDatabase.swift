import Foundation
import GRDB

public struct RunSummary: Identifiable, Sendable {
  public let id: UUID
  public let requestID: UUID
  public let status: String
  public let startedAt: Date
  public let environment: String?
  public let summary: String?
  public let snapshot: ExecutionSnapshot?
  /// A redacted, pretty-printed JSON response retained for local comparisons.
  public let responseBody: String?
  public let responseContentType: String?

  public init(
    id: UUID, requestID: UUID, status: String, startedAt: Date, environment: String?,
    summary: String?, snapshot: ExecutionSnapshot? = nil, responseBody: String? = nil,
    responseContentType: String? = nil
  ) {
    self.id = id
    self.requestID = requestID
    self.status = status
    self.startedAt = startedAt
    self.environment = environment
    self.summary = summary
    self.snapshot = snapshot
    self.responseBody = responseBody
    self.responseContentType = responseContentType
  }
}

public struct DiagnosticsBundleExporter: Sendable {
  public init() {}

  public func writeRecentRuns(from database: LocalDatabase, to directory: URL) throws {
    try write(runs: database.recentRuns(limit: 100), to: directory)
  }

  public func write(runs: [RunSummary], to directory: URL) throws {
    struct Bundle: Codable {
      let schemaVersion: Int
      let generatedAt: Date
      let runs: [Run]
    }
    struct Run: Codable {
      let id: UUID
      let requestID: UUID
      let status: String
      let startedAt: Date
      let environment: String?
      let summary: String?
      let snapshot: ExecutionSnapshot?
    }
    let bundle = Bundle(
      schemaVersion: 1,
      generatedAt: .now,
      runs: runs.map {
        Run(
          id: $0.id, requestID: $0.requestID, status: $0.status, startedAt: $0.startedAt,
          environment: $0.environment, summary: $0.summary, snapshot: $0.snapshot)
      })
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(bundle)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try data.write(to: directory.appendingPathComponent("diagnostics.json"), options: .atomic)
  }
}

// DatabaseQueue serializes every database operation; this wrapper never exposes its connection.
public final class LocalDatabase: @unchecked Sendable {
  private let database: DatabaseQueue

  public init(path: URL) throws {
    try FileManager.default.createDirectory(
      at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
    do {
      database = try Self.openDatabase(at: path)
    } catch {
      guard Self.shouldAttemptCorruptRecovery(for: error) else {
        throw BiuError.storage("Unable to open local database: \(error.localizedDescription)")
      }
      let recoveryURL = path.deletingLastPathComponent().appendingPathComponent(
        "\(path.lastPathComponent).corrupt-\(Int(Date().timeIntervalSince1970)).sqlite")
      if FileManager.default.fileExists(atPath: path.path) {
        try? FileManager.default.copyItem(at: path, to: recoveryURL)
        try? FileManager.default.removeItem(at: path)
      }
      for sidecarSuffix in ["-wal", "-shm"] {
        let sidecarURL = URL(fileURLWithPath: path.path + sidecarSuffix)
        if FileManager.default.fileExists(atPath: sidecarURL.path) {
          try? FileManager.default.removeItem(at: sidecarURL)
        }
      }
      do {
        database = try Self.openDatabase(at: path)
      } catch {
        throw BiuError.storage(
          "Unable to open local database; recovery copy: \(recoveryURL.path)")
      }
    }
  }

  public func purgeRuns(olderThan date: Date) throws -> Int {
    try database.write { db in
      try db.execute(sql: "DELETE FROM runs WHERE started_at < ?", arguments: [date])
      return db.changesCount
    }
  }

  private static func shouldAttemptCorruptRecovery(for error: Error) -> Bool {
    guard let databaseError = error as? DatabaseError else {
      return false
    }
    switch databaseError.resultCode {
    case .SQLITE_BUSY, .SQLITE_LOCKED, .SQLITE_PERM, .SQLITE_READONLY, .SQLITE_CANTOPEN,
      .SQLITE_FULL, .SQLITE_NOMEM:
      return false
    default:
      return true
    }
  }

  private static func openDatabase(at path: URL) throws -> DatabaseQueue {
    var configuration = Configuration()
    configuration.busyMode = .timeout(5.0)
    let database = try DatabaseQueue(path: path.path, configuration: configuration)
    var migrator = DatabaseMigrator()
    migrator.registerMigration("v1") { db in
      try db.create(table: "runs") { table in
        table.autoIncrementedPrimaryKey("row_id")
        table.column("run_id", .text).notNull().unique()
        table.column("request_id", .text).notNull()
        table.column("status", .text).notNull()
        table.column("started_at", .datetime).notNull()
        table.column("finished_at", .datetime)
        table.column("summary", .text)
      }
    }
    migrator.registerMigration("v2") { db in
      try db.alter(table: "runs") { table in
        table.add(column: "environment", .text)
      }
    }
    migrator.registerMigration("v3") { db in
      try db.alter(table: "runs") { table in
        table.add(column: "snapshot_json", .text)
      }
    }
    migrator.registerMigration("v4") { db in
      try db.alter(table: "runs") { table in
        table.add(column: "response_body", .text)
        table.add(column: "response_content_type", .text)
      }
    }
    migrator.registerMigration("v5") { db in
      try db.execute(
        sql:
          "CREATE INDEX IF NOT EXISTS idx_runs_request_started ON runs (request_id, started_at DESC)"
      )
      try db.execute(
        sql: "CREATE INDEX IF NOT EXISTS idx_runs_started ON runs (started_at DESC)")
    }
    try migrator.migrate(database)
    return database
  }

  public func recordRun(
    runID: UUID, requestID: UUID, status: String, startedAt: Date, finishedAt: Date? = nil,
    environment: String? = nil, summary: String? = nil, snapshot: ExecutionSnapshot? = nil
  ) throws {
    let snapshotJSON = snapshot.flatMap { snapshot in
      try? String(
        data: JSONEncoder().encode(snapshot),
        encoding: .utf8)
    }
    try database.write { db in
      try db.execute(
        sql: """
          INSERT INTO runs (run_id, request_id, status, started_at, finished_at, environment, summary, snapshot_json)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT(run_id) DO UPDATE SET
            request_id = excluded.request_id,
            status = excluded.status,
            started_at = excluded.started_at,
            finished_at = excluded.finished_at,
            environment = excluded.environment,
            summary = excluded.summary,
            snapshot_json = COALESCE(excluded.snapshot_json, runs.snapshot_json)
          """,
        arguments: [
          runID.uuidString, requestID.uuidString, status, startedAt, finishedAt, environment,
          summary, snapshotJSON,
        ])
    }
  }

  public func runCount() throws -> Int {
    try database.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM runs") ?? 0 }
  }

  public func recentRuns(limit: Int = 20) throws -> [RunSummary] {
    try fetchRuns(requestID: nil, limit: limit)
  }

  public func recentRuns(for requestID: UUID, limit: Int = 20) throws -> [RunSummary] {
    try fetchRuns(requestID: requestID, limit: limit)
  }

  public func storeResponse(
    runID: UUID, body: String, contentType: String
  ) throws {
    guard body.utf8.count <= 2 * 1024 * 1024 else { return }
    try database.write { db in
      try db.execute(
        sql:
          "UPDATE runs SET response_body = ?, response_content_type = ? WHERE run_id = ?",
        arguments: [body, contentType, runID.uuidString])
    }
  }

  private func fetchRuns(requestID: UUID?, limit: Int) throws -> [RunSummary] {
    try database.read { db in
      if let requestID {
        let rows = try Row.fetchAll(
          db,
          sql:
            "SELECT run_id, request_id, status, started_at, environment, summary, snapshot_json, response_body, response_content_type FROM runs WHERE request_id = ? ORDER BY started_at DESC LIMIT ?",
          arguments: [requestID.uuidString, limit])
        return rows.compactMap(Self.runSummary(from:))
      }
      let rows = try Row.fetchAll(
        db,
        sql:
          "SELECT run_id, request_id, status, started_at, environment, summary, snapshot_json, response_body, response_content_type FROM runs ORDER BY started_at DESC LIMIT ?",
        arguments: [limit])
      return rows.compactMap(Self.runSummary(from:))
    }
  }

  private static func runSummary(from row: Row) -> RunSummary? {
    guard let idString: String = row["run_id"],
      let requestIDString: String = row["request_id"],
      let id = UUID(uuidString: idString),
      let requestID = UUID(uuidString: requestIDString),
      let startedAt: Date = row["started_at"]
    else { return nil }
    let snapshot: ExecutionSnapshot?
    if let json: String = row["snapshot_json"] {
      snapshot = try? JSONDecoder().decode(ExecutionSnapshot.self, from: Data(json.utf8))
    } else {
      snapshot = nil
    }
    return RunSummary(
      id: id, requestID: requestID, status: row["status"], startedAt: startedAt,
      environment: row["environment"], summary: row["summary"], snapshot: snapshot,
      responseBody: row["response_body"], responseContentType: row["response_content_type"])
  }
}
