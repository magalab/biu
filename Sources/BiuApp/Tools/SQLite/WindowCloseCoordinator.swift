import Foundation

@MainActor
final class SQLiteWindowCloseCoordinator {
  static let shared = SQLiteWindowCloseCoordinator()

  private var applicationTerminationReply: ((Bool) -> Void)?
  private var requestClose: (() -> Void)?
  private(set) var hasPendingChanges = false

  var hasPendingTermination: Bool { applicationTerminationReply != nil }

  func update(hasPendingChanges: Bool, requestClose: @escaping () -> Void) {
    self.hasPendingChanges = hasPendingChanges
    self.requestClose = requestClose
  }

  func requestApplicationTermination(reply: @escaping (Bool) -> Void) -> Bool {
    guard hasPendingChanges, let requestClose else { return false }
    guard applicationTerminationReply == nil else {
      reply(false)
      return true
    }
    applicationTerminationReply = reply
    requestClose()
    return true
  }

  func finishApplicationTermination(allowed: Bool) {
    let reply = applicationTerminationReply
    applicationTerminationReply = nil
    reply?(allowed)
  }

  func clear() {
    requestClose = nil
    hasPendingChanges = false
    finishApplicationTermination(allowed: false)
  }
}
