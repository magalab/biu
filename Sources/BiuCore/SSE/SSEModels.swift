import Foundation

public struct SSEEvent: Sendable, Hashable, Identifiable {
  public let eventID: UUID
  public let event: String
  public let data: String
  public let id: String?
  public let receivedAt: Date
  public let connectionGeneration: Int

  public init(
    event: String, data: String, id: String?, receivedAt: Date = .now,
    connectionGeneration: Int = 0, eventID: UUID = BiuID.uuidv7()
  ) {
    self.eventID = eventID
    self.event = event
    self.data = data
    self.id = id
    self.receivedAt = receivedAt
    self.connectionGeneration = connectionGeneration
  }

  public var identity: UUID { eventID }

  public var idForDisplay: String {
    guard let id, !id.isEmpty else { return "—" }
    return "<redacted>"
  }
}

public struct SSEParsedEvent: Sendable, Hashable {
  public let event: String
  public let data: String
  public let id: String?
  public let receivedAt: Date

  public init(event: String, data: String, id: String?, receivedAt: Date) {
    self.event = event
    self.data = data
    self.id = id
    self.receivedAt = receivedAt
  }
}

public enum SSEParserOutput: Sendable, Hashable {
  case event(SSEParsedEvent)
  case lastEventID(String?)
  case retry(milliseconds: Int)
}

public struct SSEResponseMetadata: Sendable, Hashable {
  public let statusCode: Int
  public let headers: [HTTPHeader]
  public let url: URL
  public let contentType: String
  public let connectedAt: Date

  public init(
    statusCode: Int, headers: [HTTPHeader], url: URL, contentType: String, connectedAt: Date = .now
  ) {
    self.statusCode = statusCode
    self.headers = headers
    self.url = url
    self.contentType = contentType
    self.connectedAt = connectedAt
  }

  public var headerValues: [String: String] {
    Dictionary(uniqueKeysWithValues: headers.map { ($0.name, $0.value) })
  }
}

public struct SSEConnection: Sendable {
  public let metadata: SSEResponseMetadata
  public let events: AsyncThrowingStream<SSEEvent, Error>
  public let retryDelay: @Sendable () -> Duration?
  public let droppedEventCount: @Sendable () -> Int
  public let lastEventID: @Sendable () -> String?
  public let cancel: @Sendable () -> Void

  public init(
    metadata: SSEResponseMetadata, events: AsyncThrowingStream<SSEEvent, Error>,
    retryDelay: @escaping @Sendable () -> Duration? = { nil },
    droppedEventCount: @escaping @Sendable () -> Int = { 0 },
    lastEventID: @escaping @Sendable () -> String? = { nil },
    cancel: @escaping @Sendable () -> Void
  ) {
    self.metadata = metadata
    self.events = events
    self.retryDelay = retryDelay
    self.droppedEventCount = droppedEventCount
    self.lastEventID = lastEventID
    self.cancel = cancel
  }
}

public struct SSEReconnectPolicy: Sendable, Hashable {
  public let automatic: Bool
  public let maximumAttempts: Int
  public let initialDelay: Duration
  public let maximumDelay: Duration
  public let jitterFraction: Double

  public init(
    automatic: Bool = false, maximumAttempts: Int = 5,
    initialDelay: Duration = .seconds(1), maximumDelay: Duration = .seconds(30),
    jitterFraction: Double = 0.2
  ) {
    self.automatic = automatic
    self.maximumAttempts = max(0, maximumAttempts)
    self.initialDelay = initialDelay
    self.maximumDelay = maximumDelay
    self.jitterFraction = min(max(0, jitterFraction), 1)
  }
}

public enum SSESessionState: String, Sendable, Hashable {
  case idle
  case connecting
  case connected
  case reconnecting
  case completed
  case failed
  case cancelled
}

public struct SSESessionMetadata: Sendable, Hashable {
  public var state: SSESessionState
  public var statusCode: Int?
  public var contentType: String?
  public var connectionGeneration: Int
  public var eventCount: Int
  public var reconnectCount: Int
  public var droppedCount: Int
  public var lastEventID: String?
  public var endReason: String?

  public init(
    state: SSESessionState = .idle, statusCode: Int? = nil, contentType: String? = nil,
    connectionGeneration: Int = 0, eventCount: Int = 0, reconnectCount: Int = 0,
    droppedCount: Int = 0, lastEventID: String? = nil, endReason: String? = nil
  ) {
    self.state = state
    self.statusCode = statusCode
    self.contentType = contentType
    self.connectionGeneration = connectionGeneration
    self.eventCount = eventCount
    self.reconnectCount = reconnectCount
    self.droppedCount = droppedCount
    self.lastEventID = lastEventID
    self.endReason = endReason
  }

  public var historySummary: String {
    [
      "protocol=sse",
      "state=\(state.rawValue)",
      "events=\(eventCount)",
      "reconnects=\(reconnectCount)",
      "dropped=\(droppedCount)",
      "last_event_id=\(Self.redactedEventID(lastEventID))",
      "end_reason=\(endReason ?? "")",
    ].joined(separator: " ")
  }

  private static func redactedEventID(_ value: String?) -> String {
    guard let value, !value.isEmpty else { return "" }
    return "<redacted>"
  }
}

public struct SSEBufferAppendResult: Sendable, Hashable {
  public let retained: Bool
  public let droppedCount: Int

  public init(retained: Bool, droppedCount: Int) {
    self.retained = retained
    self.droppedCount = droppedCount
  }
}

public struct SSEEventBuffer: Sendable {
  public let maximumEvents: Int
  public let maximumBytes: Int
  private(set) public var events: [SSEEvent] = []
  private(set) public var currentBytes = 0
  private(set) public var droppedCount = 0

  public init(maximumEvents: Int = 1_000, maximumBytes: Int = 5 * 1024 * 1024) {
    self.maximumEvents = max(1, maximumEvents)
    self.maximumBytes = max(1, maximumBytes)
  }

  @discardableResult
  public mutating func append(_ event: SSEEvent) -> SSEBufferAppendResult {
    let eventBytes = Self.byteCount(of: event)
    guard eventBytes <= maximumBytes else {
      droppedCount += 1
      return SSEBufferAppendResult(retained: false, droppedCount: droppedCount)
    }
    events.append(event)
    currentBytes += eventBytes
    while events.count > maximumEvents || currentBytes > maximumBytes {
      let removed = events.removeFirst()
      currentBytes -= Self.byteCount(of: removed)
      droppedCount += 1
    }
    return SSEBufferAppendResult(retained: true, droppedCount: droppedCount)
  }

  public mutating func removeAll() {
    events.removeAll(keepingCapacity: true)
    currentBytes = 0
  }

  private static func byteCount(of event: SSEEvent) -> Int {
    event.event.utf8.count + event.data.utf8.count + (event.id?.utf8.count ?? 0)
  }
}
