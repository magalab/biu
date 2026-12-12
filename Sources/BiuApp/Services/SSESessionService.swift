import BiuCore
import Foundation
import Observation

@MainActor
@Observable
final class SSESessionService {
  private(set) var state = SSESessionState.idle
  private(set) var metadata = SSESessionMetadata()
  private(set) var events: [SSEEvent] = []
  private(set) var statusMessage = "Ready"
  var isPaused = false
  var automaticReconnect = false

  var canReconnect: Bool {
    guard configuration != nil else { return false }
    return state != .connecting && state != .connected && state != .reconnecting
  }

  var isActive: Bool {
    state == .connecting || state == .connected || state == .reconnecting
  }

  @ObservationIgnored private var buffer = SSEEventBuffer()
  @ObservationIgnored private var networkDroppedCount = 0
  @ObservationIgnored private var resumeEventID: String?
  @ObservationIgnored private var runTask: Task<Void, Never>?
  @ObservationIgnored private var configuration: Configuration?
  @ObservationIgnored private var historyState: SSESessionHistoryState?
  @ObservationIgnored fileprivate var runToken = UUID()

  private struct Configuration: Sendable {
    let preparedRequest: PreparedRequest
    let snapshot: ExecutionSnapshot
    let secretValues: [String]
    let cookieJar: CookieJar
    let proxy: HTTPProxyConfiguration?
    let timeout: Double
    let database: LocalDatabase?
    let historyState: SSESessionHistoryState
  }

  func start(
    request: RequestDocument, environment: BiuCore.Environment?, environmentName: String,
    manifest: WorkspaceManifest?, workspaceRoot: URL?, proxy: HTTPProxyConfiguration?,
    cookieJar: CookieJar, timeout: Double, maximumEvents: Int = 1_000,
    maximumBytes: Int = 5 * 1024 * 1024
  ) {
    cancelCurrentTask()
    let token = UUID()
    runToken = token
    buffer = SSEEventBuffer(maximumEvents: maximumEvents, maximumBytes: maximumBytes)
    networkDroppedCount = 0
    resumeEventID = nil
    historyState = nil
    events = []
    metadata = SSESessionMetadata(state: .connecting)
    state = .connecting
    statusMessage = "Preparing SSE…"

    do {
      let secretLookup = WorkspaceSecretLookup.make(
        manifest: manifest, environmentName: environmentName)
      let secretValues = secretLookup.collector
      let prepared: PreparedRequest
      do {
        prepared = try RequestPreparer().prepareSSE(
          request, environment: environment, secretLookup: secretLookup.lookup,
          fileBaseURL: workspaceRoot)
      } catch {
        throw BiuError.validation(
          Redactor().redact(error.localizedDescription, secrets: secretValues.values))
      }
      let snapshot = try SnapshotFactory().make(
        for: request, preparedRequest: prepared, environment: environment,
        environmentName: environmentName.isEmpty ? nil : environmentName,
        secretValues: secretValues.values, cookieNames: cookieJar.snapshotNames(),
        transport: SnapshotTransportSettings(
          timeout: timeout, proxyHost: proxy?.host, proxyPort: proxy?.port))
      let database = try workspaceRoot.map {
        try LocalDatabase(path: $0.appendingPathComponent(".biu/local.sqlite"))
      }
      let historyState = SSESessionHistoryState(metadata: metadata)
      configuration = Configuration(
        preparedRequest: prepared, snapshot: snapshot, secretValues: secretValues.values,
        cookieJar: cookieJar, proxy: proxy, timeout: timeout, database: database,
        historyState: historyState)
      self.historyState = historyState
      launch(configuration!, token: token, lastEventID: nil, initialGeneration: 1)
    } catch {
      let message = Redactor().redact(error.localizedDescription)
      state = .failed
      metadata.state = .failed
      metadata.endReason = message
      statusMessage = message
      configuration = nil
    }
  }

  func reconnect() {
    guard let configuration, state != .connecting, state != .connected else { return }
    cancelCurrentTask()
    let token = UUID()
    runToken = token
    state = .reconnecting
    metadata.state = .reconnecting
    statusMessage = "Reconnecting…"
    launch(
      configuration, token: token, lastEventID: resumeEventID,
      initialGeneration: max(1, metadata.connectionGeneration + 1),
      initialDroppedCount: networkDroppedCount)
  }

  func stop() {
    runToken = UUID()
    state = .cancelled
    metadata.state = .cancelled
    metadata.endReason = "user stopped"
    statusMessage = "Stopped"
    historyState?.update(metadata)
    cancelCurrentTask()
  }

  func setPaused(_ paused: Bool) {
    isPaused = paused
    if !paused { events = buffer.events }
  }

  func clearEvents() {
    buffer.removeAll()
    events = []
  }

  private func launch(
    _ configuration: Configuration, token: UUID, lastEventID: String?, initialGeneration: Int,
    initialDroppedCount: Int = 0
  ) {
    let service = self
    let dropCounter = SSEDropCounter()
    let relay = SSEUpdateRelay(
      service: self, token: token, secretValues: configuration.secretValues,
      dropCounter: dropCounter)
    let reconnectPolicyProvider: @Sendable () async -> SSEReconnectPolicy = { [weak service] in
      guard let service else { return SSEReconnectPolicy() }
      return await service.currentReconnectPolicy()
    }
    runTask = Task { [weak service] in
      do {
        let result = try await ExecutionCoordinator(database: configuration.database).run(
          configuration.snapshot,
          operation: {
            try await SSESessionRunner().run(
              request: configuration.preparedRequest, timeout: configuration.timeout,
              cookieJar: configuration.cookieJar, proxy: configuration.proxy,
              policy: SSEReconnectPolicy(),
              policyProvider: reconnectPolicyProvider,
              lastEventID: lastEventID, initialGeneration: initialGeneration,
              initialDroppedCount: initialDroppedCount,
              onUpdate: { [relay] update in
                await relay.receive(update)
              })
          },
          snapshotForResult: { _ in configuration.snapshot },
          summaryForResult: { result in
            var summarized = result
            summarized.droppedCount = max(dropCounter.value, result.droppedCount)
            return summarized.historySummary
          },
          summaryForCancellation: { configuration.historyState.summary() },
          summaryForFailure: { configuration.historyState.summary() })
        guard let service, service.runToken == token else { return }
        var finalized = result
        finalized.lastEventID = redactedSSEEventID(result.lastEventID)
        service.metadata = finalized
        service.metadata.droppedCount = service.networkDroppedCount + service.buffer.droppedCount
        service.state = .completed
        service.statusMessage = "Completed · \(result.eventCount) events"
        service.events = service.buffer.events
        service.historyState?.update(service.metadata)
        service.runTask = nil
      } catch is CancellationError {
        guard let service, service.runToken == token else { return }
        service.state = .cancelled
        service.metadata.state = .cancelled
        service.metadata.endReason = "cancelled"
        service.statusMessage = "Cancelled"
        service.historyState?.update(service.metadata)
        service.runTask = nil
      } catch {
        guard let service, service.runToken == token else { return }
        service.state = .failed
        service.metadata.state = .failed
        service.metadata.endReason = error.localizedDescription
        service.statusMessage = error.localizedDescription
        service.historyState?.update(service.metadata)
        service.runTask = nil
      }
    }
  }

  @MainActor
  private func currentReconnectPolicy() -> SSEReconnectPolicy {
    SSEReconnectPolicy(automatic: automaticReconnect)
  }

  fileprivate func apply(_ update: SSESessionUpdate, secretValues: [String]) {
    switch update {
    case .connecting(let generation):
      state = .connecting
      metadata.state = .connecting
      metadata.connectionGeneration = generation
      statusMessage = "Connecting · generation \(generation)…"
    case .connected(let response, let generation):
      state = .connected
      metadata.state = .connected
      metadata.statusCode = response.statusCode
      metadata.contentType = response.contentType
      metadata.connectionGeneration = generation
      statusMessage = "Connected · generation \(generation)"
    case .lastEventID(let id):
      resumeEventID = id
      metadata.lastEventID = redactedSSEEventID(id)
    case .event(let event):
      if let id = event.id { resumeEventID = id }
      let redacted = SSEEvent(
        event: event.event,
        data: Redactor().redact(event.data, secrets: secretValues),
        id: redactedSSEEventID(event.id),
        receivedAt: event.receivedAt,
        connectionGeneration: event.connectionGeneration,
        eventID: event.eventID)
      let result = buffer.append(redacted)
      metadata.eventCount += 1
      metadata.lastEventID = redacted.id ?? metadata.lastEventID
      metadata.droppedCount = networkDroppedCount + result.droppedCount
      if !isPaused { events = buffer.events }
      statusMessage = "Connected · \(metadata.eventCount) events"
    case .eventsDropped(let count):
      networkDroppedCount = count
      metadata.droppedCount = networkDroppedCount + buffer.droppedCount
      statusMessage = "Connected · dropped \(metadata.droppedCount) events"
    case .reconnecting(let attempt, let delay):
      state = .reconnecting
      metadata.state = .reconnecting
      metadata.reconnectCount = attempt
      statusMessage = "Reconnecting · attempt \(attempt) · \(Self.format(delay))"
    case .completed:
      state = .completed
      metadata.state = .completed
      statusMessage = "Completed · \(metadata.eventCount) events"
    }
    historyState?.update(metadata)
  }

  private func cancelCurrentTask() {
    runTask?.cancel()
    runTask = nil
  }

  private static func format(_ duration: Duration) -> String {
    let seconds =
      Double(duration.components.seconds)
      + Double(duration.components.attoseconds) / 1e18
    return String(format: "%.1fs", seconds)
  }
}

private func redactedSSEEventID(_ value: String?) -> String? {
  guard let value, !value.isEmpty else { return value }
  return "<redacted>"
}

private final class SSESessionHistoryState: @unchecked Sendable {
  private let lock = NSLock()
  private var storedMetadata: SSESessionMetadata

  init(metadata: SSESessionMetadata) {
    storedMetadata = metadata
  }

  func update(_ metadata: SSESessionMetadata) {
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
private final class SSEUpdateRelay: @unchecked Sendable {
  weak var service: SSESessionService?
  let token: UUID
  let secretValues: [String]
  let dropCounter: SSEDropCounter

  init(
    service: SSESessionService, token: UUID, secretValues: [String], dropCounter: SSEDropCounter
  ) {
    self.service = service
    self.token = token
    self.secretValues = secretValues
    self.dropCounter = dropCounter
  }

  func receive(_ update: SSESessionUpdate) async {
    guard let service, service.runToken == token else { return }
    service.apply(update, secretValues: secretValues)
    dropCounter.value = service.metadata.droppedCount
    if case .event = update {
      // Let SwiftUI commit this event before the next high-frequency update arrives.
      await Task.yield()
    }
  }
}

private final class SSEDropCounter: @unchecked Sendable {
  private let lock = NSLock()
  private var storedValue = 0

  var value: Int {
    get {
      lock.lock()
      defer { lock.unlock() }
      return storedValue
    }
    set {
      lock.lock()
      storedValue = newValue
      lock.unlock()
    }
  }
}
