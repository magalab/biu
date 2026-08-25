import Foundation

public actor ExecutionLimiter {
  public static let shared = ExecutionLimiter(maximum: 4)

  public let maximum: Int
  private var active = 0
  private struct Waiter {
    let id: UUID
    let continuation: CheckedContinuation<Void, Error>
  }

  private var waiters: [Waiter] = []

  public init(maximum: Int = 4) {
    precondition(maximum > 0)
    self.maximum = maximum
  }

  public func acquire() async throws {
    try Task.checkCancellation()
    guard active >= maximum else {
      active += 1
      return
    }
    let id = UUID()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<Void, Error>) in
        if Task.isCancelled {
          continuation.resume(throwing: CancellationError())
        } else {
          waiters.append(Waiter(id: id, continuation: continuation))
        }
      }
    } onCancel: {
      Task { await self.cancelWaiter(id) }
    }
  }

  public func release() {
    if let waiter = waiters.first {
      waiters.removeFirst()
      waiter.continuation.resume()
    } else {
      active -= 1
    }
  }

  private func cancelWaiter(_ id: UUID) {
    guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
    let waiter = waiters.remove(at: index)
    waiter.continuation.resume(throwing: CancellationError())
  }
}
