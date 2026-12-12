import BiuCore
import Foundation
import MQTT
import Security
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
  case disconnect(MQTTDisconnectDetails)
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

public struct MQTTSubscriptionResult: Sendable, Hashable, Identifiable {
  public let id: String
  public let topicFilter: String
  public let requestedQoS: MQTTQoSLevel
  public let reason: MQTTReasonCode
  public let properties: [MQTTPropertyDetail]

  /// The raw SUBACK reason code. Kept as a compatibility accessor for existing consumers.
  public var reasonCode: UInt8 { reason.rawValue }

  public var isAccepted: Bool {
    reason.kind == .subscription && reason.rawValue <= 2
  }

  public init(
    topicFilter: String, requestedQoS: MQTTQoSLevel, reasonCode: UInt8,
    properties: [MQTTPropertyDetail] = [], id: String = UUID().uuidString
  ) {
    self.id = id
    self.topicFilter = topicFilter
    self.requestedQoS = requestedQoS
    reason = MQTTReasonCode(kind: .subscription, rawValue: reasonCode)
    self.properties = properties
  }
}

/// Adapts EMQX swift-mqtt's delegate and Promise APIs to an async event stream.
///
/// The client is deliberately kept behind this target so SwiftUI and BiuCore do not depend on
/// the third-party MQTT packet types. TLS uses the system trust chain by default and can accept
/// a caller-provided CA or client identity without exposing Security framework types publicly.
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
    try self.init(
      prepared: prepared, timeout: timeout, tlsOptions: Self.makeTLSOptions(for: prepared.tls))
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
    guard let scheme = prepared.endpoint.scheme,
      let endpointTransport = MQTTEndpointTransport(scheme: scheme)
    else {
      throw BiuError.validation(
        "MQTT endpoint must use mqtt://, mqtts://, mqtt+ws://, mqtt+wss://, or mqtt+quic://")
    }
    guard prepared.tls == nil || endpointTransport.usesTLS else {
      throw BiuError.validation(
        "MQTT TLS settings require mqtts://, mqtt+wss://, or mqtt+quic://")
    }
    let portValue = prepared.endpoint.port ?? endpointTransport.defaultPort
    guard (1...65_535).contains(portValue), let port = UInt16(exactly: portValue) else {
      throw BiuError.validation("MQTT endpoint port must be between 1 and 65535")
    }
    let endpoint: Endpoint
    switch endpointTransport {
    case .tcp:
      endpoint = .tcp(host: host, port: port)
    case .tls:
      endpoint = .tls(host: host, port: port, tls: tlsOptions)
    case .webSocket:
      endpoint = .ws(host: Self.webSocketHost(host), port: port, path: Self.webSocketPath(prepared))
    case .secureWebSocket:
      endpoint = .wss(
        host: Self.webSocketHost(host), port: port, path: Self.webSocketPath(prepared),
        tls: tlsOptions)
    case .quic:
      endpoint = .quic(host: host, port: port, tls: tlsOptions)
    }

    let effectiveProtocolVersion = prepared.protocolVersion.effectiveVersion(for: endpointTransport)
    switch effectiveProtocolVersion {
    case .automatic:
      // Prepared requests are normalized before reaching the session. This arm is retained for
      // exhaustive defensive handling if a manually constructed request bypasses that boundary.
      client = MQTTClient.V5(endpoint)
    case .v311:
      client = MQTTClient.V3(endpoint)
    case .v5:
      client = MQTTClient.V5(endpoint)
    }
    self.prepared = prepared
    self.timeout = timeout.isFinite && timeout > 0 ? timeout : 30
    // The Biu session service owns reconnect policy. Do not allow swift-mqtt's
    // default retrier to reconnect behind the service and duplicate publishes.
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
    client.delegate = nil
    eventStream.finish()
  }

  private static func makeTLSOptions(
    for configuration: PreparedMQTTTLSConfiguration?
  ) throws -> TLSOptions? {
    guard let configuration else { return nil }
    var options = TLSOptions()
    options.serverName = configuration.serverName
    if let caCertificate = configuration.caCertificate {
      guard let anchorCertificate = SecCertificateCreateWithData(nil, caCertificate as CFData)
      else {
        throw BiuError.validation("MQTT CA certificate is not a valid DER certificate")
      }
      struct SendableCertificate: @unchecked Sendable {
        let value: SecCertificate
      }
      let anchor = SendableCertificate(value: anchorCertificate)
      options.trust = .trustBlock { trust in
        SecTrustSetAnchorCertificates(trust, [anchor.value] as CFArray)
        SecTrustSetAnchorCertificatesOnly(trust, true)
        var error: CFError?
        return SecTrustEvaluateWithError(trust, &error)
      }
    }
    if let clientIdentity = configuration.clientIdentity {
      do {
        options.credential = try TLSOptions.Credential.create(
          from: clientIdentity, passwd: configuration.clientIdentityPassword ?? "")
      } catch {
        throw BiuError.validation("MQTT client identity is not a valid PKCS#12 archive")
      }
    }
    return options
  }

  private static func webSocketHost(_ host: String) -> String {
    guard host.contains(":"), !host.hasPrefix("[") else { return host }
    return "[\(host)]"
  }

  private static func webSocketPath(_ request: PreparedMQTTRequest) -> String {
    guard
      let encodedPath = URLComponents(
        url: request.endpoint, resolvingAgainstBaseURL: false
      )?.percentEncodedPath, !encodedPath.isEmpty
    else {
      return "/mqtt"
    }
    return encodedPath
  }

  public func connect() async throws -> MQTTConnectionDetails {
    let identity = Identity(
      prepared.clientID, username: prepared.username, password: prepared.password)
    stateLock.withLock { state in
      state.connectStarted = true
      state.phase = .connecting
    }

    do {
      try Task.checkCancellation()
      let connectionDetails: MQTTConnectionDetails
      switch client {
      case let client as MQTTClient.V3:
        let sessionPresent = try await waitForPromise(
          client.open(
            identity,
            will: prepared.will.map {
              (topic: $0.topic, payload: $0.payload, retain: $0.retain)
            },
            cleanStart: prepared.cleanSession),
          abortOnCancel: true)
        // swift-mqtt's MQTT 3.1.1 API returns only sessionPresent. A successful open means the
        // broker accepted the connection, so 0 is the only available CONNACK code.
        connectionDetails = MQTTConnectionDetails(
          reasonCode: 0, sessionPresent: sessionPresent)
      case let client as MQTTClient.V5:
        var connectProperties: Properties = []
        if prepared.cleanSession, let sessionExpirySeconds = prepared.sessionExpirySeconds {
          connectProperties.append(.sessionExpiryInterval(sessionExpirySeconds))
        }
        let response = try await waitForPromise(
          client.open(
            identity,
            will: prepared.will.map {
              (topic: $0.topic, payload: $0.payload, retain: $0.retain, properties: [])
            },
            cleanStart: prepared.cleanSession,
            properties: connectProperties),
          abortOnCancel: true)
        connectionDetails = MQTTConnectionDetails(
          reasonCode: response.code.rawValue, sessionPresent: response.sessionPresent,
          properties: Self.propertyDetails(response.properties))
      default:
        throw BiuError.unsupported("Unsupported MQTT protocol version")
      }
      try Task.checkCancellation()
      let wasDisconnected = stateLock.withLock { state in
        switch state.phase {
        case .closing, .closed:
          return true
        case .idle, .connecting, .connected:
          state.phase = .connected
          return false
        }
      }
      if wasDisconnected {
        throw CancellationError()
      }
      return connectionDetails
    } catch {
      if Task.isCancelled {
        abortConnection()
        throw CancellationError()
      }
      throw error
    }
  }

  public func subscribe() async throws -> [MQTTSubscriptionResult] {
    try ensureCanOperate()
    var results: [MQTTSubscriptionResult] = []
    for subscription in prepared.subscriptions {
      try Task.checkCancellation()
      let qos = MQTTQoS(rawValue: UInt8(subscription.qos.rawValue)) ?? .atMostOnce
      let result: MQTTSubscriptionResult
      switch client {
      case let client as MQTTClient.V3:
        let response = try await waitForPromise(
          client.subscribe(to: subscription.topicFilter, qos: qos))
        result = MQTTSubscriptionResult(
          topicFilter: subscription.topicFilter, requestedQoS: subscription.qos,
          reasonCode: response.codes.first?.rawValue ?? 0xFF)
      case let client as MQTTClient.V5:
        let response = try await waitForPromise(
          client.subscribe(to: subscription.topicFilter, qos: qos))
        result = MQTTSubscriptionResult(
          topicFilter: subscription.topicFilter, requestedQoS: subscription.qos,
          reasonCode: response.codes.first?.rawValue ?? 0xFF,
          properties: Self.propertyDetails(response.properties))
      default:
        throw BiuError.unsupported("Unsupported MQTT protocol version")
      }
      try ensureCanOperate()
      results.append(result)
    }
    try Task.checkCancellation()
    return results
  }

  public func publish(_ message: PreparedMQTTPublish) async throws -> MQTTPublishDetails? {
    try ensureCanOperate()
    try Task.checkCancellation()
    let qos = MQTTQoS(rawValue: UInt8(message.qos.rawValue)) ?? .atMostOnce
    let publishDetails: MQTTPublishDetails?
    switch client {
    case let client as MQTTClient.V3:
      _ = try await waitForPromise(
        client.publish(
          to: message.topic, payload: message.payload, qos: qos, retain: message.retain))
      publishDetails = nil
    case let client as MQTTClient.V5:
      let response = try await waitForPromise(
        client.publish(
          to: message.topic, payload: message.payload, qos: qos, retain: message.retain))
      publishDetails = response.map {
        MQTTPublishDetails(
          reasonCode: $0.code.rawValue, properties: Self.propertyDetails($0.properties))
      }
    default:
      throw BiuError.unsupported("Unsupported MQTT protocol version")
    }
    try Task.checkCancellation()
    try ensureCanOperate()
    return publishDetails
  }

  public func disconnect() async {
    await disconnect(publishWill: false)
  }

  private func ensureCanOperate() throws {
    let phase = stateLock.withLock { $0.phase }
    switch phase {
    case .idle, .connecting:
      throw BiuError.transport("MQTT client is not connected")
    case .closing, .closed:
      throw CancellationError()
    case .connected:
      return
    }
  }

  private func abortConnection() {
    let shouldClose = stateLock.withLock { state in
      guard state.connectStarted, state.phase != .closing, state.phase != .closed else {
        return false
      }
      state.phase = .closing
      return true
    }
    guard shouldClose else { return }
    _ = closeUnderlying()
  }

  private func waitForPromise<Value: Sendable>(
    _ promise: Promise<Value>, abortOnCancel: Bool = false
  ) async throws -> Value {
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
        if abortOnCancel {
          self.abortConnection()
        }
      })
  }

  private func waitForDisconnectPromise(_ promise: Promise<Void>) async throws {
    let waiter = PromiseWaiter<Void>()
    try await withCheckedThrowingContinuation { continuation in
      waiter.install(continuation)
      promise.finally { result in
        waiter.resolve(result)
      }
    }
  }

  private func closeUnderlying() -> Promise<Void> {
    closeUnderlying(publishWill: false)
  }

  private func closeUnderlying(publishWill: Bool) -> Promise<Void> {
    switch client {
    case let client as MQTTClient.V3:
      return client.close(publishWill ? .disconnectWithWill : .normal)
    case let client as MQTTClient.V5:
      return client.close(publishWill ? .disconnectWithWill : .normal)
    default:
      return .init(())
    }
  }

  /// Closes with MQTT's disconnect-with-will reason for broker integration tests and diagnostics.
  /// The normal user stop path intentionally sends a normal DISCONNECT and suppresses the Will.
  func disconnect(publishWill: Bool) async {
    let shouldDisconnect = stateLock.withLock { state in
      guard state.connectStarted, state.phase != .closing, state.phase != .closed else {
        return false
      }
      state.phase = .closing
      return true
    }
    guard shouldDisconnect else { return }

    eventStream.send(.status(.closing))
    do {
      try await waitForDisconnectPromise(closeUnderlying(publishWill: publishWill))
    } catch {
      eventStream.send(.error(String(describing: error)))
    }
    stateLock.withLock { $0.phase = .closed }
    eventStream.send(.status(.closed))
  }

  static func propertyDetails(_ properties: Property.Connack?) -> [MQTTPropertyDetail] {
    guard let properties else { return [] }
    var details: [MQTTPropertyDetail] = []
    func append(_ name: String, _ value: String?, sensitive: Bool = false) {
      guard let value else { return }
      details.append(MQTTPropertyDetail(name: name, value: value, isSensitive: sensitive))
    }

    append("Session expiry interval", properties.sessionExpiryInterval.map(String.init))
    append("Receive maximum", properties.receiveMaximum.map(String.init))
    append("Maximum QoS", properties.maximumQoS.map { String($0.rawValue) })
    append("Retain available", properties.retainAvailable.map(String.init))
    append("Maximum packet size", properties.maximumPacketSize.map(String.init))
    append("Assigned client identifier", properties.assignedClientIdentifier)
    append("Topic alias maximum", properties.topicAliasMaximum.map(String.init))
    append("Reason string", properties.reasonString)
    if let userProperty = properties.userProperty {
      for _ in userProperty {
        append("User property", "<redacted>", sensitive: true)
      }
    }
    append(
      "Wildcard subscriptions available", properties.wildcardSubscriptionAvailable.map(String.init))
    append(
      "Subscription identifiers available",
      properties.subscriptionIdentifiersAvailable.map(String.init))
    append(
      "Shared subscriptions available", properties.sharedSubscriptionAvailable.map(String.init))
    append("Server keep alive", properties.serverKeepAlive.map(String.init))
    append("Response information", properties.responseInformation)
    append("Server reference", properties.serverReference)
    append("Authentication method", properties.authenticationMethod)
    if properties.authenticationData != nil {
      append("Authentication data", "<redacted>", sensitive: true)
    }
    return details
  }

  static func propertyDetails(_ properties: Property.ACK?) -> [MQTTPropertyDetail] {
    guard let properties else { return [] }
    var details: [MQTTPropertyDetail] = []
    if let reasonString = properties.reasonString {
      details.append(MQTTPropertyDetail(name: "Reason string", value: reasonString))
    }
    if let userProperty = properties.userProperty {
      for _ in userProperty {
        details.append(
          MQTTPropertyDetail(name: "User property", value: "<redacted>", isSensitive: true))
      }
    }
    return details
  }

  static func disconnectDetails(for reason: CloseReason) -> MQTTDisconnectDetails {
    switch reason {
    case .pingTimeout:
      return MQTTDisconnectDetails(source: .timeout)
    case .unsatisfied:
      return MQTTDisconnectDetails(source: .network)
    case .serverClose(let code):
      return MQTTDisconnectDetails(source: .server, reasonCode: code.rawValue)
    case .clientClose(let code):
      return MQTTDisconnectDetails(source: .client, reasonCode: code.rawValue)
    case .mqttError(let error):
      switch error {
      case .serverClose(let code):
        return MQTTDisconnectDetails(source: .server, reasonCode: code.rawValue)
      case .clientClose(let code):
        return MQTTDisconnectDetails(source: .client, reasonCode: code.rawValue)
      case .timeout:
        return MQTTDisconnectDetails(source: .timeout)
      default:
        return MQTTDisconnectDetails(source: .error)
      }
    case .otherError:
      return MQTTDisconnectDetails(source: .error)
    case .networkError:
      return MQTTDisconnectDetails(source: .network)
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
  var phase: LifecyclePhase = .idle
}

private enum LifecyclePhase: Sendable {
  case idle
  case connecting
  case connected
  case closing
  case closed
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
      if let reason {
        stream.send(.disconnect(MQTTClientSession.disconnectDetails(for: reason)))
        if !isExpectedClientClose(reason) {
          stream.send(.error(reason.description))
        }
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
  private var queuedHead = 0
  private var queuedBytes = 0
  private var waitingContinuation: CheckedContinuation<MQTTTransportEvent?, Never>?
  private var isFinished = false
  private var isCancelled = false
  private var droppedEvents = 0

  init(maximumEvents: Int, maximumBytes: Int) {
    self.maximumEvents = maximumEvents
    self.maximumBytes = maximumBytes
  }

  private var queuedCount: Int {
    queuedEvents.count - queuedHead
  }

  private func popFirstLocked() -> MQTTTransportEvent {
    let event = queuedEvents[queuedHead]
    queuedHead += 1
    if queuedHead == queuedEvents.count {
      queuedEvents.removeAll(keepingCapacity: true)
      queuedHead = 0
    } else if queuedHead >= 64 && queuedHead * 2 >= queuedEvents.count {
      queuedEvents.removeFirst(queuedHead)
      queuedHead = 0
    }
    return event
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
    while queuedCount > maximumEvents || queuedBytes > maximumBytes {
      let removed = popFirstLocked()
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
          } else if queuedCount > 0 {
            let event = popFirstLocked()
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
    queuedHead = 0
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
    case .status, .disconnect, .error: return 0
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
