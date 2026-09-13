import BiuCore
import Foundation
import Observation

@MainActor
@Observable
final class GraphQLSubscriptionSessionService {
  private(set) var state = GraphQLSubscriptionSessionState.idle
  private(set) var events: [GraphQLSubscriptionEvent] = []
  private(set) var statusMessage = String(localized: "Ready")
  private(set) var droppedCount = 0
  private(set) var negotiatedSubprotocol: String?
  private(set) var dataEventCount = 0

  var isActive: Bool {
    switch state {
    case .connecting, .awaitingConnectionAck, .active: return true
    default: return false
    }
  }

  @ObservationIgnored private var runTask: Task<Void, Never>?
  @ObservationIgnored private var connection: WebSocketConnection?
  @ObservationIgnored private var runToken = UUID()
  @ObservationIgnored private var buffer = GraphQLSubscriptionEventBuffer()
  @ObservationIgnored private var secretValues: [String] = []

  func start(
    request: RequestDocument, environment: BiuCore.Environment?, environmentName: String,
    manifest: WorkspaceManifest?, workspaceRoot: URL?, proxy: HTTPProxyConfiguration?,
    cookieJar: CookieJar, timeout: Double, limits: GraphQLSubscriptionLimits = .default
  ) {
    stop()
    let token = UUID()
    runToken = token
    buffer = GraphQLSubscriptionEventBuffer(limits: limits)
    events = []
    droppedCount = 0
    negotiatedSubprotocol = nil
    dataEventCount = 0
    secretValues = []
    state = .connecting
    statusMessage = String(localized: "Preparing GraphQL subscription…")

    let collector = SecretValueCollector()
    do {
      let keychain = KeychainSecretStore()
      let prepared = try GraphQLSubscriptionPreparer().prepare(
        request, environment: environment,
        secretLookup: { name in
          guard let manifest, !environmentName.isEmpty else { return nil }
          return collector.lookup(name) {
            keychain.get(workspaceID: manifest.id, environment: environmentName, name: $0)
          }
        }, fileBaseURL: workspaceRoot)
      secretValues = collector.values
      append(
        GraphQLSubscriptionEvent(
          kind: .status,
          message: String(
            format: String(localized: "Subscription %@"),
            prepared.operation.name ?? String(localized: "anonymous"))))
      state = .awaitingConnectionAck
      launch(
        prepared: prepared, timeout: timeout, cookieJar: cookieJar, proxy: proxy, token: token,
        limits: limits)
    } catch {
      secretValues = collector.values
      state = .failed
      statusMessage = redacted(error.localizedDescription)
      append(GraphQLSubscriptionEvent(kind: .error, message: statusMessage))
    }
  }

  func stop() {
    runToken = UUID()
    connection?.close(1000, "user stopped")
    connection?.cancel()
    connection = nil
    runTask?.cancel()
    runTask = nil
    if state != .idle {
      state = .cancelled
      statusMessage = String(localized: "Cancelled")
      append(
        GraphQLSubscriptionEvent(
          kind: .status, message: String(localized: "Subscription cancelled")))
    }
  }

  func clearEvents() {
    buffer.removeAll()
    events = []
    droppedCount = 0
    dataEventCount = 0
  }

  private func launch(
    prepared: PreparedGraphQLSubscription, timeout: Double, cookieJar: CookieJar,
    proxy: HTTPProxyConfiguration?, token: UUID, limits: GraphQLSubscriptionLimits
  ) {
    let service = self
    runTask = Task { @MainActor [weak service] in
      var openedConnection: WebSocketConnection?
      var closeCode = 1000
      var closeReason = "GraphQL subscription ended"
      defer {
        openedConnection?.close(closeCode, closeReason)
        openedConnection?.cancel()
        if let service, service.runToken == token {
          service.connection = nil
          service.runTask = nil
        }
      }
      do {
        let connection = try await WebSocketClient(
          timeout: timeout, cookieJar: cookieJar, proxy: proxy
        ).connect(prepared.request)
        openedConnection = connection
        guard let service, service.runToken == token else {
          return
        }
        guard connection.negotiatedSubprotocol == "graphql-transport-ws" else {
          throw BiuError.transport("Server negotiated an unsupported GraphQL WebSocket protocol")
        }
        service.connection = connection
        service.negotiatedSubprotocol = connection.negotiatedSubprotocol
        service.state = .awaitingConnectionAck
        service.statusMessage = String(localized: "Connected · waiting for acknowledgement")
        var machine = GraphQLSubscriptionStateMachine(operationID: "1", limits: limits)
        machine.didSendConnectionInit()
        try await Self.send(
          GraphQLTransportWSMessage(
            type: .connectionInit, payloadJSON: prepared.connectionInitPayloadJSON),
          over: connection)
        guard service.runToken == token else {
          return
        }
        service.append(
          GraphQLSubscriptionEvent(
            kind: .connectionInit, payloadJSON: prepared.connectionInitPayloadJSON))

        let ackDeadline =
          timeout.isFinite && timeout > 0 ? Date().addingTimeInterval(timeout) : nil
        while true {
          try Task.checkCancellation()
          let frame: WebSocketFrame
          if machine.state == .awaitingConnectionAck, let ackDeadline {
            let remaining = ackDeadline.timeIntervalSinceNow
            guard remaining > 0 else { throw Self.connectionAckTimeout() }
            frame = try await Self.receiveWithTimeout(from: connection, timeout: remaining)
          } else {
            frame = try await connection.receive()
          }
          guard case .text(let text) = frame else {
            throw BiuError.transport("GraphQL WebSocket messages must be text frames")
          }
          let message = try GraphQLTransportWSMessage.decode(Data(text.utf8))
          let actions = try machine.receive(message)
          for action in actions {
            switch action {
            case .send(let outgoing):
              try await Self.send(outgoing, over: connection)
              guard service.runToken == token else {
                return
              }
              service.append(service.event(for: outgoing))
            case .event(let event):
              guard service.runToken == token else {
                return
              }
              service.append(event)
              if event.kind == .connectionAck {
                service.state = .active
                let subscribe = GraphQLTransportWSMessage(
                  type: .subscribe, id: machine.operationID,
                  payloadJSON: prepared.subscribePayloadJSON)
                machine.didSendSubscribe()
                try await Self.send(subscribe, over: connection)
                guard service.runToken == token else {
                  return
                }
                service.append(
                  GraphQLSubscriptionEvent(
                    kind: .subscribe, payloadJSON: prepared.subscribePayloadJSON))
                service.statusMessage = String(localized: "Subscribed · waiting for data")
              } else if event.kind == .next {
                service.dataEventCount += 1
                service.statusMessage = String(
                  format: String(localized: "Subscribed · %lld data events"),
                  Int64(service.dataEventCount))
              } else if event.kind == .error {
                guard service.runToken == token else {
                  return
                }
                service.state = .failed
                service.statusMessage = service.errorMessage(from: event.payloadJSON)
                closeCode = 4400
                closeReason = service.statusMessage
                return
              }
            case .completed:
              guard service.runToken == token else {
                return
              }
              service.state = .completed
              service.statusMessage = String(
                format: String(localized: "Completed · %lld data events"),
                Int64(service.dataEventCount))
              return
            }
          }
        }
      } catch is CancellationError {
        guard let service, service.runToken == token else { return }
        service.state = .cancelled
        service.statusMessage = String(localized: "Cancelled")
      } catch {
        guard let service, service.runToken == token else { return }
        service.state = .failed
        service.statusMessage = service.redacted(error.localizedDescription)
        service.append(GraphQLSubscriptionEvent(kind: .error, message: service.statusMessage))
      }
    }
  }

  private static func send(
    _ message: GraphQLTransportWSMessage, over connection: WebSocketConnection
  ) async throws {
    try await connection.send(.text(String(decoding: try message.encodedData(), as: UTF8.self)))
  }

  static func receiveWithTimeout(
    from connection: WebSocketConnection, timeout: TimeInterval
  ) async throws -> WebSocketFrame {
    guard timeout.isFinite, timeout > 0 else { return try await connection.receive() }
    do {
      return try await withThrowingTaskGroup(of: WebSocketFrame.self) { group in
        group.addTask {
          try await withTaskCancellationHandler(
            operation: { try await connection.receive() },
            onCancel: { connection.cancel() })
        }
        group.addTask {
          try await Task.sleep(for: .seconds(timeout))
          throw Self.connectionAckTimeout()
        }
        defer { group.cancelAll() }
        guard let frame = try await group.next() else {
          throw Self.connectionAckTimeout()
        }
        return frame
      }
    } catch {
      if let biuError = error as? BiuError, biuError.category == .timeout {
        connection.cancel()
      }
      throw error
    }
  }

  nonisolated private static func connectionAckTimeout() -> BiuError {
    .classified(.timeout, String(localized: "GraphQL connection acknowledgement timed out"))
  }

  private func event(for message: GraphQLTransportWSMessage) -> GraphQLSubscriptionEvent {
    GraphQLSubscriptionEvent(
      kind: Self.eventKind(message.type), payloadJSON: message.payloadJSON)
  }

  private func redacted(_ event: GraphQLSubscriptionEvent) -> GraphQLSubscriptionEvent {
    GraphQLSubscriptionEvent(
      id: event.id, kind: event.kind,
      payloadJSON: event.payloadJSON.map { redacted($0) }, message: event.message.map(redacted),
      createdAt: event.createdAt)
  }

  private func append(_ event: GraphQLSubscriptionEvent) {
    guard buffer.append(redacted(event)) else {
      droppedCount = buffer.droppedCount
      return
    }
    droppedCount = buffer.droppedCount
    events = buffer.events
  }

  private func redacted(_ value: String) -> String {
    Redactor().redact(value, secrets: secretValues)
  }

  private func errorMessage(from payloadJSON: String?) -> String {
    guard let payloadJSON, let data = payloadJSON.data(using: .utf8),
      let payload = try? JSONSerialization.jsonObject(with: data)
    else { return String(localized: "GraphQL subscription failed") }
    let errors: [[String: Any]]
    if let array = payload as? [Any] {
      errors = array.compactMap { $0 as? [String: Any] }
    } else if let object = payload as? [String: Any] {
      // Accept the legacy {"errors": [...]} shape as well as graphql-transport-ws' error array.
      errors = object["errors"] as? [[String: Any]] ?? []
    } else {
      errors = []
    }
    let message = errors.compactMap { $0["message"] as? String }.joined(separator: "; ")
    return message.isEmpty ? String(localized: "GraphQL subscription failed") : redacted(message)
  }

  private static func eventKind(_ type: GraphQLTransportWSMessageType)
    -> GraphQLSubscriptionEventKind
  {
    switch type {
    case .connectionInit: return .connectionInit
    case .connectionAck: return .connectionAck
    case .ping: return .ping
    case .pong: return .pong
    case .subscribe: return .subscribe
    case .next: return .next
    case .error: return .error
    case .complete: return .complete
    }
  }
}
