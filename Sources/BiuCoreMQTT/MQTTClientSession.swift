import BiuCore
import Foundation
import MQTT
import os.lock

public enum MQTTTransportStatus: Sendable, Equatable {
  case opening
  case opened
  case closing
  case closed
}

public enum MQTTTransportEvent: Sendable {
  case status(MQTTTransportStatus)
  case message(BiuCore.MQTTMessage)
  case error(String)
}

/// A single-consumer event stream with both count and payload-byte limits.
public struct MQTTEventStream: AsyncSequence, Sendable {
  public typealias Element = MQTTTransportEvent

  public struct Iterator: AsyncIteratorProtocol, Sendable {
    fileprivate let buffer: MQTTEventBuffer

    public mutating func next() async -> MQTTTransportEvent? {
      await buffer.next()
    }
  }

  fileprivate let buffer: MQTTEventBuffer

  public init(maximumEvents: Int = 1_000, maximumBytes: Int = 5 * 1024 * 1024) {
    buffer = MQTTEventBuffer(
      maximumEvents: Swift.max(1, maximumEvents), maximumBytes: Swift.max(1, maximumBytes))
  }

  public func makeAsyncIterator() -> Iterator {
    Iterator(buffer: buffer)
  }

  /// The number of events discarded because the bounded buffer was full or the payload was too large.
  public var droppedCount: Int {
    buffer.droppedCount
  }

  /// Enqueues an event for the stream's consumer.
  public func send(_ event: MQTTTransportEvent) {
    buffer.yield(event)
  }

  /// Finishes the stream. Calling this more than once is safe.
  public func finish() {
    buffer.finish()
  }
}

public struct MQTTSubscriptionResult: Sendable, Hashable {
  public let topicFilter: String
  public let requestedQoS: MQTTQoSLevel
  public let reasonCode: UInt8

  public var isAccepted: Bool {
    reasonCode <= 2
  }

  public init(topicFilter: String, requestedQoS: MQTTQoSLevel, reasonCode: UInt8) {
    self.topicFilter = topicFilter
    self.requestedQoS = requestedQoS
    self.reasonCode = reasonCode
  }
}

/// Adapts EMQX swift-mqtt's delegate and Promise APIs to an async event stream.
///
/// The client is deliberately kept behind this target so SwiftUI and BiuCore do not depend on
/// the third-party MQTT packet types. It also leaves TLS verification at the system default.
public final class MQTTClientSession: MQTTSessionTransport, @unchecked Sendable {
  public let events: MQTTEventStream

  private let prepared: PreparedMQTTRequest
  private let client: MQTTClient
  private let delegate: MQTTDelegateBridge
  private let eventStream: MQTTEventStream
  private let operationQueue = DispatchQueue(label: "com.biu.mqtt.session")
  private let timeout: TimeInterval
  private let stateLock = OSAllocatedUnfairLock(initialState: LifecycleState())

  public var droppedEventCount: Int {
    eventStream.droppedCount
  }

  public convenience init(prepared: PreparedMQTTRequest, timeout: TimeInterval = 30) throws {
    try self.init(prepared: prepared, timeout: timeout, tlsOptions: nil)
  }

  init(
    prepared: PreparedMQTTRequest, timeout: TimeInterval = 30, tlsOptions: TLSOptions?
  ) throws {
    guard let host = prepared.endpoint.host, !host.isEmpty else {
      throw BiuError.invalidURL(prepared.endpoint.absoluteString)
    }
    guard prepared.keepAliveSeconds > 0 else {
      throw BiuError.unsupported("MQTT keep-alive 0 is not supported by swift-mqtt")
    }
    let portValue =
      prepared.endpoint.port
      ?? (prepared.endpoint.scheme?.lowercased() == "mqtt" ? 1883 : 8883)
    guard (1...65_535).contains(portValue), let port = UInt16(exactly: portValue) else {
      throw BiuError.validation("MQTT endpoint port must be between 1 and 65535")
    }
    let endpoint: Endpoint
    switch prepared.endpoint.scheme?.lowercased() {
    case "mqtt":
      endpoint = .tcp(host: host, port: port)
    case "mqtts":
      endpoint = .tls(host: host, port: port, tls: tlsOptions)
    default:
      throw BiuError.validation("MQTT endpoint must use mqtt:// or mqtts://")
    }

    switch prepared.protocolVersion {
    case .v311:
      client = MQTTClient.V3(endpoint)
    case .v5:
      client = MQTTClient.V5(endpoint)
    }
    self.prepared = prepared
    self.timeout = timeout.isFinite && timeout > 0 ? timeout : 30
    // The MVP owns reconnect policy at the session layer. Do not allow a future
    // swift-mqtt default to reconnect behind the service and duplicate publishes.
    client.stopRetrier()
    let stream = MQTTEventStream()
    events = stream
    eventStream = stream
    delegate = MQTTDelegateBridge(stream: stream)
    client.delegateQueue = operationQueue
    client.delegate = delegate
    client.config.keepAlive = UInt16(prepared.keepAliveSeconds)
    client.config.connectTimeout = self.timeout
    client.config.publishTimeout = min(self.timeout, 30)
  }

  deinit {
    eventStream.finish()
  }

  public func connect() async throws {
    let identity = Identity(
      prepared.clientID, username: prepared.username, password: prepared.password)
    stateLock.withLock { state in
      state.connectStarted = true
      state.disconnectRequested = false
    }

    do {
      try Task.checkCancellation()
      switch client {
      case let client as MQTTClient.V3:
        _ = try await waitForPromise(client.open(identity, cleanStart: prepared.cleanSession))
      case let client as MQTTClient.V5:
        _ = try await waitForPromise(client.open(identity, cleanStart: prepared.cleanSession))
      default:
        throw BiuError.unsupported("Unsupported MQTT protocol version")
      }
      try Task.checkCancellation()
      let wasDisconnected = stateLock.withLock { state in
        if !state.disconnectRequested {
          state.hasConnected = true
        }
        return state.disconnectRequested
      }
      if wasDisconnected {
        throw CancellationError()
      }
    } catch {
      if Task.isCancelled {
        abortConnection()
        throw CancellationError()
      }
      throw error
    }
  }

  public func subscribe() async throws -> [MQTTSubscriptionResult] {
    guard isConnected else { throw BiuError.transport("MQTT client is not connected") }
    var results: [MQTTSubscriptionResult] = []
    for subscription in prepared.subscriptions {
      try Task.checkCancellation()
      let qos = MQTTQoS(rawValue: UInt8(subscription.qos.rawValue)) ?? .atMostOnce
      let reasonCodes: [UInt8]
      switch client {
      case let client as MQTTClient.V3:
        let response = try await waitForPromise(
          client.subscribe(to: subscription.topicFilter, qos: qos))
        reasonCodes = response.codes.map(\.rawValue)
      case let client as MQTTClient.V5:
        let response = try await waitForPromise(
          client.subscribe(to: subscription.topicFilter, qos: qos))
        reasonCodes = response.codes.map(\.rawValue)
      default:
        throw BiuError.unsupported("Unsupported MQTT protocol version")
      }
      results.append(
        MQTTSubscriptionResult(
          topicFilter: subscription.topicFilter, requestedQoS: subscription.qos,
          reasonCode: reasonCodes.first ?? 0xFF))
    }
    try Task.checkCancellation()
    return results
  }

  public func publish(_ message: PreparedMQTTPublish) async throws {
    guard isConnected else { throw BiuError.transport("MQTT client is not connected") }
    try Task.checkCancellation()
    let qos = MQTTQoS(rawValue: UInt8(message.qos.rawValue)) ?? .atMostOnce
    switch client {
    case let client as MQTTClient.V3:
      _ = try await waitForPromise(
        client.publish(
          to: message.topic, payload: message.payload, qos: qos, retain: message.retain))
    case let client as MQTTClient.V5:
      _ = try await waitForPromise(
        client.publish(
          to: message.topic, payload: message.payload, qos: qos, retain: message.retain))
    default:
      throw BiuError.unsupported("Unsupported MQTT protocol version")
    }
    try Task.checkCancellation()
  }

  public func disconnect() async {
    let shouldDisconnect = stateLock.withLock { state in
      let shouldDisconnect = state.connectStarted && !state.disconnectRequested
      state.disconnectRequested = true
      state.hasConnected = false
      return shouldDisconnect
    }
    guard shouldDisconnect else { return }

    eventStream.send(.status(.closing))
    do {
      try await waitForPromise(closeUnderlying())
    } catch {
      eventStream.send(.error(String(describing: error)))
    }
    eventStream.send(.status(.closed))
  }

  private var isConnected: Bool {
    stateLock.withLock { $0.hasConnected && !$0.disconnectRequested }
  }

  private func abortConnection() {
    let shouldClose = stateLock.withLock { state in
      let shouldClose = state.connectStarted && !state.disconnectRequested
      state.disconnectRequested = true
      state.hasConnected = false
      return shouldClose
    }
    guard shouldClose else { return }
    _ = closeUnderlying()
  }

  private func waitForPromise<Value: Sendable>(_ promise: Promise<Value>) async throws -> Value {
    let waiter = PromiseWaiter<Value>()
    return try await withTaskCancellationHandler(
      operation: {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
          waiter.install(continuation)
          promise.finally { result in
            waiter.resolve(result)
          }
        }
      },
      onCancel: {
        waiter.resolve(.failure(CancellationError()))
        self.abortConnection()
      })
  }

  private func closeUnderlying() -> Promise<Void> {
    switch client {
    case let client as MQTTClient.V3:
      return client.close()
    case let client as MQTTClient.V5:
      return client.close()
    default:
      return .init(())
    }
  }

  static func isExpectedClientClose(_ reason: CloseReason) -> Bool {
    switch reason {
    case .clientClose:
      return true
    case .mqttError(let error):
      if case .clientClose = error { return true }
      return false
    default:
      return false
    }
  }
}

private struct LifecycleState: Sendable {
  var connectStarted = false
  var hasConnected = false
  var disconnectRequested = false
}

private final class MQTTDelegateBridge: MQTTDelegate, @unchecked Sendable {
  private let stream: MQTTEventStream

  init(stream: MQTTEventStream) {
    self.stream = stream
  }

  func mqtt(_ mqtt: MQTTClient, didUpdate status: Status, prev: Status) {
    switch status {
    case .opening:
      stream.send(.status(.opening))
    case .opened:
      stream.send(.status(.opened))
    case .closing:
      stream.send(.status(.closing))
    case .closed(let reason):
      if let reason, !isExpectedClientClose(reason) {
        stream.send(.error(reason.description))
      }
      stream.send(.status(.closed))
    }
  }

  func mqtt(_ mqtt: MQTTClient, didReceive message: Message) {
    let qos = MQTTQoSLevel(rawValue: Int(message.qos.rawValue))
    stream.send(
      .message(
        BiuCore.MQTTMessage(
          direction: .incoming, topic: message.topic, payload: message.payload, qos: qos,
          retain: message.retain)))
  }

  func mqtt(_ mqtt: MQTTClient, didReceive error: any Error) {
    stream.send(.error(String(describing: error)))
  }

  private func isExpectedClientClose(_ reason: CloseReason) -> Bool {
    MQTTClientSession.isExpectedClientClose(reason)
  }
}

private final class MQTTEventBuffer: @unchecked Sendable {
  private let lock = NSLock()
  private let maximumEvents: Int
  private let maximumBytes: Int
  private var queuedEvents: [MQTTTransportEvent] = []
  private var queuedBytes = 0
  private var waitingContinuation: CheckedContinuation<MQTTTransportEvent?, Never>?
  private var isFinished = false
  private var isCancelled = false
  private var droppedEvents = 0

  init(maximumEvents: Int, maximumBytes: Int) {
    self.maximumEvents = maximumEvents
    self.maximumBytes = maximumBytes
  }

  var droppedCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return droppedEvents
  }

  func yield(_ event: MQTTTransportEvent) {
    let eventBytes = event.payloadByteCount
    lock.lock()
    guard !isFinished, !isCancelled else {
      lock.unlock()
      return
    }
    guard eventBytes <= maximumBytes else {
      droppedEvents += 1
      lock.unlock()
      return
    }
    if let continuation = waitingContinuation {
      waitingContinuation = nil
      lock.unlock()
      continuation.resume(returning: event)
      return
    }

    queuedEvents.append(event)
    queuedBytes += eventBytes
    while queuedEvents.count > maximumEvents || queuedBytes > maximumBytes {
      let removed = queuedEvents.removeFirst()
      queuedBytes -= removed.payloadByteCount
      droppedEvents += 1
    }
    lock.unlock()
  }

  func next() async -> MQTTTransportEvent? {
    await withTaskCancellationHandler(
      operation: {
        await withCheckedContinuation { continuation in
          lock.lock()
          if isCancelled {
            lock.unlock()
            continuation.resume(returning: nil)
          } else if !queuedEvents.isEmpty {
            let event = queuedEvents.removeFirst()
            queuedBytes -= event.payloadByteCount
            lock.unlock()
            continuation.resume(returning: event)
          } else if isFinished {
            lock.unlock()
            continuation.resume(returning: nil)
          } else {
            waitingContinuation = continuation
            lock.unlock()
          }
        }
      },
      onCancel: { cancelWait() })
  }

  func finish() {
    lock.lock()
    guard !isFinished else {
      lock.unlock()
      return
    }
    isFinished = true
    let continuation = waitingContinuation
    waitingContinuation = nil
    lock.unlock()
    continuation?.resume(returning: nil)
  }

  private func cancelWait() {
    lock.lock()
    isCancelled = true
    queuedEvents.removeAll(keepingCapacity: false)
    queuedBytes = 0
    let continuation = waitingContinuation
    waitingContinuation = nil
    lock.unlock()
    continuation?.resume(returning: nil)
  }
}

extension MQTTTransportEvent {
  fileprivate var payloadByteCount: Int {
    switch self {
    case .message(let message): return message.payload.count
    case .status, .error: return 0
    }
  }
}

private final class PromiseWaiter<Value: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Value, Error>?
  private var result: Result<Value, Error>?

  func install(_ continuation: CheckedContinuation<Value, Error>) {
    lock.lock()
    if let result {
      lock.unlock()
      continuation.resume(with: result)
    } else {
      self.continuation = continuation
      lock.unlock()
    }
  }

  func resolve(_ result: Result<Value, Error>) {
    lock.lock()
    guard self.result == nil else {
      lock.unlock()
      return
    }
    self.result = result
    let continuation = self.continuation
    self.continuation = nil
    lock.unlock()
    continuation?.resume(with: result)
  }
}
