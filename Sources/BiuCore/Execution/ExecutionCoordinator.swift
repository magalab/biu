import Foundation

public struct ExecutionCoordinator: Sendable {
  private let database: LocalDatabase?
  private let limiter: ExecutionLimiter

  public init(
    database: LocalDatabase? = nil, limiter: ExecutionLimiter = .shared
  ) {
    self.database = database
    self.limiter = limiter
  }

  public func start(_ snapshot: ExecutionSnapshot) {
    guard let database else { return }
    do {
      try database.recordRun(
        runID: snapshot.runID, requestID: snapshot.requestID, status: "running",
        startedAt: snapshot.startedAt, environment: snapshot.environment, snapshot: snapshot)
    } catch {
      BiuLogger(category: .execution).error(
        "history start record failed: \(error.localizedDescription)")
    }
  }

  public func finish(_ snapshot: ExecutionSnapshot, status: String, summary: String? = nil) {
    guard let database else { return }
    do {
      try database.recordRun(
        runID: snapshot.runID, requestID: snapshot.requestID, status: status,
        startedAt: snapshot.startedAt, finishedAt: .now, environment: snapshot.environment,
        summary: summary, snapshot: snapshot)
    } catch {
      BiuLogger(category: .execution).error(
        "history finish record failed: \(error.localizedDescription)")
    }
  }

  public func run<T: Sendable>(
    _ snapshot: ExecutionSnapshot,
    operation: @Sendable () async throws -> T,
    snapshotForResult: (@Sendable (T) -> ExecutionSnapshot)? = nil,
    summaryForResult: (@Sendable (T) -> String?)? = nil,
    summaryForCancellation: (@Sendable () -> String?)? = nil,
    summaryForFailure: (@Sendable () -> String?)? = nil
  ) async throws -> T {
    let logger = BiuLogger(category: .execution)
    try await limiter.acquire()
    logger.debug("run started")
    start(snapshot)
    do {
      let result = try await operation()
      finish(
        snapshotForResult?(result) ?? snapshot, status: "completed",
        summary: summaryForResult?(result))
      logger.debug("run completed")
      await limiter.release()
      return result
    } catch is CancellationError {
      finish(snapshot, status: "cancelled", summary: summaryForCancellation?())
      logger.debug("run cancelled")
      await limiter.release()
      throw CancellationError()
    } catch {
      finish(snapshot, status: "failed", summary: summaryForFailure?() ?? "execution failed")
      logger.error("run failed")
      await limiter.release()
      throw error
    }
  }
}
