import Foundation

public enum WebSocketFrame: Sendable, Hashable {
  case text(String)
  case binary(Data)

  public var kind: String {
    switch self {
    case .text: return "text"
    case .binary: return "binary"
    }
  }

  public var byteCount: Int {
    switch self {
    case .text(let value): return value.utf8.count
    case .binary(let value): return value.count
    }
  }
}

public enum WebSocketMessageDirection: String, Sendable, Hashable {
  case incoming
  case outgoing
}

public struct WebSocketMessage: Sendable, Hashable, Identifiable {
  public let id: UUID
  public let direction: WebSocketMessageDirection
  public let frame: WebSocketFrame
  public let createdAt: Date

  public init(
    id: UUID = BiuID.uuidv7(), direction: WebSocketMessageDirection, frame: WebSocketFrame,
    createdAt: Date = .now
  ) {
    self.id = id
    self.direction = direction
    self.frame = frame
    self.createdAt = createdAt
  }
}

public struct WebSocketMessageBufferAppendResult: Sendable, Hashable {
  public let retained: Bool
  public let droppedCount: Int

  public init(retained: Bool, droppedCount: Int) {
    self.retained = retained
    self.droppedCount = droppedCount
  }
}

public struct WebSocketMessageBuffer: Sendable {
  public let maximumMessages: Int
  public let maximumBytes: Int
  private(set) public var messages: [WebSocketMessage] = []
  private(set) public var currentBytes = 0
  private(set) public var droppedCount = 0

  public init(maximumMessages: Int = 1_000, maximumBytes: Int = 5 * 1024 * 1024) {
    self.maximumMessages = max(1, maximumMessages)
    self.maximumBytes = max(1, maximumBytes)
  }

  @discardableResult
  public mutating func append(_ message: WebSocketMessage) -> WebSocketMessageBufferAppendResult {
    let messageBytes = message.frame.byteCount
    guard messageBytes <= maximumBytes else {
      droppedCount += 1
      return WebSocketMessageBufferAppendResult(retained: false, droppedCount: droppedCount)
    }
    messages.append(message)
    currentBytes += messageBytes
    while messages.count > maximumMessages || currentBytes > maximumBytes {
      let removed = messages.removeFirst()
      currentBytes -= removed.frame.byteCount
      droppedCount += 1
    }
    return WebSocketMessageBufferAppendResult(retained: true, droppedCount: droppedCount)
  }

  public mutating func removeAll() {
    messages.removeAll(keepingCapacity: true)
    currentBytes = 0
  }
}

public enum WebSocketSessionState: String, Sendable, Hashable {
  case idle
  case connecting
  case connected
  case completed
  case failed
  case cancelled
}

public struct WebSocketHandshake: Sendable, Hashable {
  public let statusCode: Int
  public let headers: [HTTPHeader]

  public init(statusCode: Int, headers: [HTTPHeader] = []) {
    self.statusCode = statusCode
    self.headers = headers
  }
}

public struct WebSocketCloseMetadata: Sendable, Hashable {
  public let code: Int
  public let reason: String?

  public init(code: Int, reason: String? = nil) {
    self.code = code
    self.reason = reason
  }
}

public struct WebSocketPingResult: Sendable, Hashable {
  public let latency: TimeInterval

  public init(latency: TimeInterval) {
    self.latency = max(0, latency)
  }

  public var latencyMilliseconds: Int {
    Int((latency * 1_000).rounded())
  }
}

public struct WebSocketSessionMetadata: Sendable, Hashable {
  public var state: WebSocketSessionState
  public var receivedCount: Int
  public var sentCount: Int
  public var droppedCount: Int
  public var closeCode: Int?
  public var closeReason: String?
  public var endReason: String?
  public var negotiatedSubprotocol: String?
  public var handshake: WebSocketHandshake?
  public var pingCount: Int
  public var lastPingLatencyMilliseconds: Int?
  public var lastPongAt: Date?
  public var lastPingError: String?

  public init(
    state: WebSocketSessionState = .idle, receivedCount: Int = 0, sentCount: Int = 0,
    droppedCount: Int = 0,
    closeCode: Int? = nil, closeReason: String? = nil, endReason: String? = nil,
    negotiatedSubprotocol: String? = nil, handshake: WebSocketHandshake? = nil,
    pingCount: Int = 0, lastPingLatencyMilliseconds: Int? = nil, lastPongAt: Date? = nil,
    lastPingError: String? = nil
  ) {
    self.state = state
    self.receivedCount = receivedCount
    self.sentCount = sentCount
    self.droppedCount = droppedCount
    self.closeCode = closeCode
    self.closeReason = closeReason
    self.endReason = endReason
    self.negotiatedSubprotocol = negotiatedSubprotocol
    self.handshake = handshake
    self.pingCount = pingCount
    self.lastPingLatencyMilliseconds = lastPingLatencyMilliseconds
    self.lastPongAt = lastPongAt
    self.lastPingError = lastPingError
  }

  public var historySummary: String {
    [
      "protocol=websocket",
      "state=\(state.rawValue)",
      "received=\(receivedCount)",
      "sent=\(sentCount)",
      "dropped=\(droppedCount)",
      "close_code=\(closeCode.map(String.init) ?? "")",
      "close_reason=\(Self.redactedCloseReason(closeReason ?? endReason))",
      "subprotocol=\(Redactor().redactOpaque(negotiatedSubprotocol) ?? "")",
    ].joined(separator: " ")
  }

  private static func redactedCloseReason(_ value: String?) -> String {
    guard let value, !value.isEmpty else { return "" }
    switch value {
    case "user stopped", "cancelled", "remote close":
      return value
    default:
      return Redactor().redactOpaque(value) ?? ""
    }
  }
}

public struct WebSocketConnection: Sendable {
  public let url: URL
  public let negotiatedSubprotocol: String?
  public let handshake: WebSocketHandshake?
  public let send: @Sendable (WebSocketFrame) async throws -> Void
  public let receive: @Sendable () async throws -> WebSocketFrame
  public let ping: @Sendable () async throws -> WebSocketPingResult
  public let close: @Sendable (Int, String?) -> Void
  public let cancel: @Sendable () -> Void
  public let closeMetadata: @Sendable () -> WebSocketCloseMetadata?

  public init(
    url: URL,
    negotiatedSubprotocol: String? = nil,
    handshake: WebSocketHandshake? = nil,
    send: @escaping @Sendable (WebSocketFrame) async throws -> Void,
    receive: @escaping @Sendable () async throws -> WebSocketFrame,
    ping: @escaping @Sendable () async throws -> WebSocketPingResult,
    close: @escaping @Sendable (Int, String?) -> Void,
    cancel: @escaping @Sendable () -> Void,
    closeMetadata: @escaping @Sendable () -> WebSocketCloseMetadata? = { nil }
  ) {
    self.url = url
    self.negotiatedSubprotocol = negotiatedSubprotocol
    self.handshake = handshake
    self.send = send
    self.receive = receive
    self.ping = ping
    self.close = close
    self.cancel = cancel
    self.closeMetadata = closeMetadata
  }
}
