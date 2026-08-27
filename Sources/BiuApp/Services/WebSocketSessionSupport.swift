import BiuCore
import Foundation

final class WebSocketSessionHistoryState: @unchecked Sendable {
  private let lock = NSLock()
  private var storedMetadata: WebSocketSessionMetadata

  init(metadata: WebSocketSessionMetadata) {
    storedMetadata = metadata
  }

  func update(_ metadata: WebSocketSessionMetadata) {
    lock.lock()
    storedMetadata = metadata
    lock.unlock()
  }

  func summary() -> String {
    lock.lock()
    defer { lock.unlock() }
    return storedMetadata.historySummary
  }
}

@MainActor
final class WebSocketSessionRelay: @unchecked Sendable {
  weak var service: WebSocketSessionService?
  let token: UUID
  let secretValues: [String]

  init(service: WebSocketSessionService, token: UUID, secretValues: [String]) {
    self.service = service
    self.token = token
    self.secretValues = secretValues
  }

  func connected(_ connection: WebSocketConnection) {
    guard let service, service.runToken == token else { return }
    service.applyConnected(connection)
  }

  func receive(_ frame: WebSocketFrame) {
    guard let service, service.runToken == token else { return }
    service.applyIncoming(frame, secretValues: secretValues)
  }
}

final class WebSocketSessionStats: @unchecked Sendable {
  private let lock = NSLock()
  private var storedSentCount = 0
  private var storedDroppedCount = 0

  var sentCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return storedSentCount
  }

  func incrementSent() -> Int {
    lock.lock()
    storedSentCount += 1
    let value = storedSentCount
    lock.unlock()
    return value
  }

  var droppedCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return storedDroppedCount
  }

  func setDroppedCount(_ value: Int) {
    lock.lock()
    storedDroppedCount = max(storedDroppedCount, value)
    lock.unlock()
  }
}
