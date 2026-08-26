import BiuCore
import Foundation
import Observation

@MainActor
@Observable
final class WebSocketSessionService {
  private(set) var state = WebSocketSessionState.idle
  private(set) var metadata = WebSocketSessionMetadata()
  private(set) var messages: [WebSocketMessage] = []
  private(set) var statusMessage = "Ready"

  var automaticHeartbeat = false {
    didSet { refreshHeartbeatTask() }
  }
  var heartbeatIntervalSeconds: Double = 30 {
    didSet { refreshHeartbeatTask() }
  }

  var isActive: Bool {
    state == .connecting || state == .connected
  }

  var canSend: Bool {
    state == .connected && connection != nil
  }

  var canPing: Bool {
    state == .connected && !isPingInFlight
  }

  @ObservationIgnored private var runTask: Task<Void, Never>?
  @ObservationIgnored private var connection: WebSocketConnection?
  @ObservationIgnored private var configuration: Configuration?
  @ObservationIgnored private var sessionStats = WebSocketSessionStats()
  @ObservationIgnored private var messageBuffer = WebSocketMessageBuffer()
  @ObservationIgnored private var secretValues: [String] = []
  @ObservationIgnored private var historyState: WebSocketSessionHistoryState?
  @ObservationIgnored fileprivate var runToken = UUID()
  @ObservationIgnored private var heartbeatTask: Task<Void, Never>?
  @ObservationIgnored private var pingTask: Task<Void, Never>?
  @ObservationIgnored private var isPingInFlight = false

  private struct Configuration: Sendable {
    let preparedRequest: PreparedRequest
    let snapshot: ExecutionSnapshot
    let secretValues: [String]
    let cookieJar: CookieJar
    let proxy: HTTPProxyConfiguration?
    let timeout: Double
    let database: LocalDatabase?
    let stats: WebSocketSessionStats
    let historyState: WebSocketSessionHistoryState
  }

  func start(
    request: RequestDocument, environment: BiuCore.Environment?, environmentName: String,
    manifest: WorkspaceManifest?, workspaceRoot: URL?, proxy: HTTPProxyConfiguration?,
    cookieJar: CookieJar, timeout: Double
  ) {
    cancelCurrentTask()
    let token = UUID()
    runToken = token
    messageBuffer = WebSocketMessageBuffer()
    messages = messageBuffer.messages
    historyState = nil
    metadata = WebSocketSessionMetadata(state: .connecting)
    state = .connecting
    statusMessage = "Preparing WebSocket…"

    do {
      let keychain = KeychainSecretStore()
      let secretCollector = SecretValueCollector()
      let prepared = try RequestPreparer().prepareWebSocket(
        request, environment: environment,
        secretLookup: { name in
          guard let manifest, !environmentName.isEmpty else { return nil }
          return secretCollector.lookup(name) {
            keychain.get(workspaceID: manifest.id, environment: environmentName, name: $0)
          }
        }, fileBaseURL: workspaceRoot)
      let snapshot = try SnapshotFactory().make(
        for: request, preparedRequest: prepared, environment: environment,
        environmentName: environmentName.isEmpty ? nil : environmentName,
        secretValues: secretCollector.values, cookieNames: cookieJar.snapshotNames(),
        transport: SnapshotTransportSettings(
          timeout: timeout, proxyHost: proxy?.host, proxyPort: proxy?.port))
      let database = try workspaceRoot.map {
        try LocalDatabase(path: $0.appendingPathComponent(".biu/local.sqlite"))
      }
      secretValues = secretCollector.values
      let historyState = WebSocketSessionHistoryState(metadata: metadata)
      let stats = WebSocketSessionStats()
      configuration = Configuration(
        preparedRequest: prepared, snapshot: snapshot, secretValues: secretCollector.values,
        cookieJar: cookieJar, proxy: proxy, timeout: timeout, database: database,
        stats: stats, historyState: historyState)
      sessionStats = stats
      self.historyState = historyState
      launch(configuration!, token: token)
    } catch {
      state = .failed
      metadata.state = .failed
      metadata.endReason = error.localizedDescription
      statusMessage = error.localizedDescription
      configuration = nil
    }
  }

  @discardableResult
  func sendText(_ value: String) -> Bool {
    let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, let connection, canSend else { return false }
    let token = runToken
    let stats = sessionStats
    Task { [weak self] in
      do {
        try await connection.send(.text(text))
        guard let self, self.runToken == token else { return }
        self.metadata.sentCount = stats.incrementSent()
        self.appendMessage(
          WebSocketMessage(
            direction: .outgoing,
            frame: .text(Redactor().redact(text, secrets: self.secretValues))))
        self.statusMessage = "Connected · sent \(self.metadata.sentCount) messages"
      } catch is CancellationError {
      } catch {
        guard let self, self.runToken == token else { return }
        self.statusMessage = "Send failed: \(error.localizedDescription)"
      }
    }
    return true
  }

  @discardableResult
  func sendBinary(_ value: Data) -> Bool {
    guard !value.isEmpty, let connection, canSend else { return false }
    let token = runToken
    let stats = sessionStats
    Task { [weak self] in
      do {
        try await connection.send(.binary(value))
        guard let self, self.runToken == token else { return }
        self.metadata.sentCount = stats.incrementSent()
        self.appendMessage(
          WebSocketMessage(direction: .outgoing, frame: .binary(value)))
        self.statusMessage = "Connected · sent \(self.metadata.sentCount) messages"
      } catch is CancellationError {
      } catch {
        guard let self, self.runToken == token else { return }
        self.statusMessage = "Send failed: \(error.localizedDescription)"
      }
    }
    return true
  }

  func clearMessages() {
    messageBuffer.removeAll()
    messages = messageBuffer.messages
  }

  func ping() {
    guard canPing, let connection else { return }
    let token = runToken
    pingTask?.cancel()
    pingTask = Task { [weak self] in
      await self?.performPing(connection: connection, token: token)
    }
  }

  func stop() {
    runToken = UUID()
    state = .cancelled
    metadata.state = .cancelled
    metadata.closeCode = 1000
    metadata.closeReason = "user stopped"
    metadata.endReason = "user stopped"
    statusMessage = "Stopped"
    historyState?.update(metadata)
    connection?.close(1000, "user stopped")
    cancelCurrentTask()
    connection = nil
  }

  private func launch(_ configuration: Configuration, token: UUID) {
    let service = self
    let relay = WebSocketSessionRelay(service: self, token: token, secretValues: secretValues)
    runTask = Task { [weak service] in
      do {
        let result = try await ExecutionCoordinator(database: configuration.database).run(
          configuration.snapshot,
          operation: {
            let connection = try await WebSocketClient(
              timeout: configuration.timeout, cookieJar: configuration.cookieJar,
              proxy: configuration.proxy
            ).connect(configuration.preparedRequest)
            await relay.connected(connection)
            var receivedCount = 0
            do {
              try await withTaskCancellationHandler(
                operation: {
                  while true {
                    try Task.checkCancellation()
                    let frame = try await connection.receive()
                    receivedCount += 1
                    await relay.receive(frame)
                  }
                },
                onCancel: {
                  connection.cancel()
                })
            } catch {
              if !Task.isCancelled,
                let closeMetadata = connection.closeMetadata(),
                [1000, 1001].contains(closeMetadata.code)
              {
                return WebSocketSessionMetadata(
                  state: .completed, receivedCount: receivedCount,
                  sentCount: configuration.stats.sentCount,
                  droppedCount: configuration.stats.droppedCount,
                  closeCode: closeMetadata.code, closeReason: closeMetadata.reason,
                  endReason: "remote close",
                  negotiatedSubprotocol: connection.negotiatedSubprotocol,
                  handshake: connection.handshake)
              }
              throw error
            }
            return WebSocketSessionMetadata(
              state: .completed, receivedCount: receivedCount,
              sentCount: configuration.stats.sentCount,
              droppedCount: configuration.stats.droppedCount,
              negotiatedSubprotocol: connection.negotiatedSubprotocol,
              handshake: connection.handshake)
          },
          snapshotForResult: { _ in configuration.snapshot },
          summaryForResult: { result in result.historySummary },
          summaryForCancellation: { configuration.historyState.summary() },
          summaryForFailure: { configuration.historyState.summary() })
        guard let service, service.runToken == token else { return }
        let sessionMetadata = service.metadata
        let closeMetadata = service.connection?.closeMetadata()
        service.metadata = result
        service.metadata.sentCount = max(result.sentCount, sessionMetadata.sentCount)
        service.metadata.droppedCount = max(result.droppedCount, sessionMetadata.droppedCount)
        service.metadata.pingCount = sessionMetadata.pingCount
        service.metadata.lastPingLatencyMilliseconds =
          sessionMetadata.lastPingLatencyMilliseconds
        service.metadata.lastPongAt = sessionMetadata.lastPongAt
        service.metadata.lastPingError = sessionMetadata.lastPingError
        service.metadata.negotiatedSubprotocol = service.redactedMetadataValue(
          service.metadata.negotiatedSubprotocol)
        service.metadata.closeReason = service.redactedMetadataValue(service.metadata.closeReason)
        service.applyCloseMetadata(closeMetadata)
        service.state = .completed
        service.statusMessage = "Completed · received \(result.receivedCount) messages"
        service.historyState?.update(service.metadata)
        service.cancelHeartbeatTask()
        service.connection = nil
        service.runTask = nil
      } catch is CancellationError {
        guard let service, service.runToken == token else { return }
        service.state = .cancelled
        service.metadata.state = .cancelled
        service.metadata.endReason = "cancelled"
        service.statusMessage = "Cancelled"
        service.historyState?.update(service.metadata)
        service.cancelHeartbeatTask()
        service.connection = nil
        service.runTask = nil
      } catch {
        guard let service, service.runToken == token else { return }
        let closeMetadata = service.connection?.closeMetadata()
        if let closeMetadata, [1000, 1001].contains(closeMetadata.code) {
          service.state = .completed
          service.metadata.state = .completed
          service.applyCloseMetadata(closeMetadata)
          service.metadata.endReason = "remote close"
          service.statusMessage =
            "Completed · received \(service.metadata.receivedCount) messages"
          service.historyState?.update(service.metadata)
          service.cancelHeartbeatTask()
          service.connection = nil
          service.runTask = nil
          return
        }
        service.state = .failed
        service.metadata.state = .failed
        service.applyCloseMetadata(closeMetadata)
        service.metadata.endReason = error.localizedDescription
        service.statusMessage = error.localizedDescription
        service.historyState?.update(service.metadata)
        service.cancelHeartbeatTask()
        service.connection = nil
        service.runTask = nil
      }
    }
  }

  fileprivate func applyConnected(_ connection: WebSocketConnection) {
    self.connection = connection
    state = .connected
    metadata.state = .connected
    metadata.negotiatedSubprotocol = redactedMetadataValue(connection.negotiatedSubprotocol)
    metadata.handshake = connection.handshake
    statusMessage = "Connected"
    historyState?.update(metadata)
    refreshHeartbeatTask()
  }

  fileprivate func applyIncoming(_ frame: WebSocketFrame, secretValues: [String]) {
    metadata.receivedCount += 1
    let redacted: WebSocketFrame
    switch frame {
    case .text(let value): redacted = .text(Redactor().redact(value, secrets: secretValues))
    case .binary: redacted = frame
    }
    appendMessage(WebSocketMessage(direction: .incoming, frame: redacted))
    statusMessage = "Connected · received \(metadata.receivedCount) messages"
  }

  private func appendMessage(_ message: WebSocketMessage) {
    let result = messageBuffer.append(message)
    metadata.droppedCount = result.droppedCount
    sessionStats.setDroppedCount(result.droppedCount)
    messages = messageBuffer.messages
    historyState?.update(metadata)
  }

  private func applyCloseMetadata(_ closeMetadata: WebSocketCloseMetadata?) {
    guard let closeMetadata else { return }
    metadata.closeCode = closeMetadata.code
    metadata.closeReason = redactedMetadataValue(closeMetadata.reason)
  }

  private func redactedMetadataValue(_ value: String?) -> String? {
    Redactor().redactOpaque(value, secrets: secretValues)
  }

  private func performPing(connection: WebSocketConnection, token: UUID) async {
    guard runToken == token, self.connection != nil, !isPingInFlight else { return }
    isPingInFlight = true
    defer { isPingInFlight = false }

    do {
      let result = try await connection.ping()
      guard runToken == token, self.connection != nil else { return }
      metadata.pingCount += 1
      metadata.lastPingLatencyMilliseconds = result.latencyMilliseconds
      metadata.lastPongAt = .now
      metadata.lastPingError = nil
      statusMessage = "Connected · pong " + String(result.latencyMilliseconds) + " ms"
      historyState?.update(metadata)
    } catch is CancellationError {
    } catch {
      guard runToken == token, self.connection != nil else { return }
      metadata.lastPingError = error.localizedDescription
      statusMessage = "Ping failed"
      historyState?.update(metadata)
    }
  }

  private func refreshHeartbeatTask() {
    heartbeatTask?.cancel()
    heartbeatTask = nil
    guard automaticHeartbeat, state == .connected, let connection else { return }

    let token = runToken
    let interval = max(1, heartbeatIntervalSeconds)
    heartbeatTask = Task { [weak self] in
      do {
        while true {
          try await Task.sleep(for: .seconds(interval))
          guard !Task.isCancelled else { return }
          guard let self else { return }
          await self.performPing(connection: connection, token: token)
        }
      } catch is CancellationError {
      } catch {
      }
    }
  }

  private func cancelCurrentTask() {
    runTask?.cancel()
    runTask = nil
    cancelHeartbeatTask()
    pingTask?.cancel()
    pingTask = nil
    isPingInFlight = false
    connection?.cancel()
  }

  private func cancelHeartbeatTask() {
    heartbeatTask?.cancel()
    heartbeatTask = nil
  }
}

private final class WebSocketSessionHistoryState: @unchecked Sendable {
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
private final class WebSocketSessionRelay: @unchecked Sendable {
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

private final class WebSocketSessionStats: @unchecked Sendable {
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
