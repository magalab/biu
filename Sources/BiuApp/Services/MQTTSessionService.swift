import BiuCore
import BiuCoreMQTT
import Foundation
import Observation

typealias MQTTSessionTransportFactory = @Sendable (
  _ prepared: PreparedMQTTRequest, _ timeout: TimeInterval
) throws -> any MQTTSessionTransport

typealias MQTTKeychainSecretLookup = @Sendable (
  _ workspaceID: UUID, _ environment: String, _ name: String
) -> String?

enum MQTTSessionStatus: Equatable {
  case ready
  case preparing
  case subscribing
  case connected
  case published
  case subscriptionRejected
  case received(messageCount: Int)
  case publishFailed(String)
  case disconnected
  case failed(String)

  var summary: String {
    switch self {
    case .ready:
      return "Ready"
    case .preparing:
      return "Preparing MQTT…"
    case .subscribing:
      return "Connected · subscribing"
    case .connected:
      return "Connected"
    case .published:
      return "Connected · published"
    case .subscriptionRejected:
      return "Subscription rejected"
    case .received(let messageCount):
      return "Connected · received \(messageCount) messages"
    case .publishFailed(let message):
      return "Publish failed: \(message)"
    case .disconnected:
      return "Disconnected"
    case .failed(let message):
      return message
    }
  }
}

@MainActor
@Observable
final class MQTTSessionService {
  private(set) var state = MQTTSessionState.idle
  private(set) var messages: [BiuCore.MQTTMessage] = []
  private(set) var status = MQTTSessionStatus.ready
  var statusMessage: String { status.summary }
  private(set) var broker = ""
  private(set) var protocolVersion = MQTTProtocolVersion.v311
  private(set) var clientID = ""
  private(set) var sessionEnvironmentName: String?
  private(set) var sessionID = UUID()
  private(set) var connectionDetails: MQTTConnectionDetails?
  private(set) var subscriptionResults: [MQTTSubscriptionResult] = []
  private(set) var lastPublishDetails: MQTTPublishDetails?
  private(set) var lastDisconnectDetails: MQTTDisconnectDetails?
  private(set) var subscriptionResultAccepted: Bool?
  private(set) var receivedCount = 0
  private(set) var sentCount = 0
  private(set) var droppedCount = 0

  var composerTopic = "biu/test"
  var composerPayload = "hello from Biu"
  var composerPayloadEncoding: MQTTPayloadEncoding = .utf8
  var composerQoS: MQTTQoSLevel = .atMostOnce
  var composerRetain = false

  var isActive: Bool {
    state == .connecting || state == .connected || state == .subscribed || state == .stopping
  }

  var canPublish: Bool {
    (state == .connected || state == .subscribed) && transport != nil
  }

  var isProductionSession: Bool {
    EnvironmentSafety().isProduction(sessionEnvironmentName)
  }

  var hasProtocolDetails: Bool {
    connectionDetails != nil || !subscriptionResults.isEmpty || lastPublishDetails != nil
      || lastDisconnectDetails != nil
  }

  @ObservationIgnored private var runTask: Task<Void, Never>?
  @ObservationIgnored private var publishTasks: [UUID: Task<Void, Never>] = [:]
  @ObservationIgnored private var transport: (any MQTTSessionTransport)?
  @ObservationIgnored private let transportFactory: MQTTSessionTransportFactory
  @ObservationIgnored private let keychainSecretLookup: MQTTKeychainSecretLookup
  @ObservationIgnored private var runToken = UUID()
  @ObservationIgnored private var secretValues: [String] = []
  @ObservationIgnored private var secretCollector: SecretValueCollector?
  @ObservationIgnored private var composerConfiguration: MQTTRequestConfiguration?
  @ObservationIgnored private var composerEndpoint = ""
  @ObservationIgnored private var composerEnvironment: BiuCore.Environment?
  @ObservationIgnored private var composerRequestVariables: [String: String] = [:]
  @ObservationIgnored private var composerSecretLookup: VariableResolver.SecretLookup = { _ in nil }
  @ObservationIgnored private var messageBytes = 0
  @ObservationIgnored private var transportDroppedCount = 0
  @ObservationIgnored private var historyCoordinator: ExecutionCoordinator?
  @ObservationIgnored private var historySnapshot: ExecutionSnapshot?
  @ObservationIgnored private var historyState: MQTTSessionHistoryState?

  init() {
    transportFactory = { prepared, timeout in
      try MQTTClientSession(prepared: prepared, timeout: timeout)
    }
    keychainSecretLookup = { workspaceID, environment, name in
      KeychainSecretStore().get(
        workspaceID: workspaceID, environment: environment, name: name)
    }
  }

  init(
    transportFactory: @escaping MQTTSessionTransportFactory,
    keychainSecretLookup: @escaping MQTTKeychainSecretLookup
  ) {
    self.transportFactory = transportFactory
    self.keychainSecretLookup = keychainSecretLookup
  }

  func start(
    request: RequestDocument, environment: BiuCore.Environment?, environmentName: String,
    manifest: WorkspaceManifest?, workspaceRoot: URL?, proxy: HTTPProxyConfiguration?,
    timeout: Double
  ) {
    stop()
    let token = UUID()
    runToken = token
    sessionID = token
    sessionEnvironmentName = environmentName.isEmpty ? nil : environmentName
    state = .connecting
    status = .preparing
    messages = []
    messageBytes = 0
    broker = ""
    protocolVersion = .v311
    clientID = ""
    connectionDetails = nil
    subscriptionResults = []
    lastPublishDetails = nil
    lastDisconnectDetails = nil
    subscriptionResultAccepted = nil
    receivedCount = 0
    sentCount = 0
    droppedCount = 0
    transportDroppedCount = 0
    secretValues = []
    secretCollector = nil

    let secretCollector = SecretValueCollector()
    self.secretCollector = secretCollector
    do {
      if proxy != nil {
        throw BiuError.unsupported("MQTT connections do not support the configured HTTP proxy")
      }
      let keychainSecretLookup = keychainSecretLookup
      let secretLookup: VariableResolver.SecretLookup = { name in
        guard let manifest, !environmentName.isEmpty else { return nil }
        return secretCollector.lookup(name) {
          keychainSecretLookup(manifest.id, environmentName, $0)
        }
      }
      let prepared = try RequestPreparer().prepareMQTT(
        request, environment: environment, secretLookup: secretLookup)
      let client = try transportFactory(prepared, timeout)
      let redactor = Redactor()
      broker = redactor.redactURL(prepared.endpoint.absoluteString, secrets: secretCollector.values)
      protocolVersion = prepared.protocolVersion
      clientID = redactor.redact(prepared.clientID, secrets: secretCollector.values)
      let snapshot = try SnapshotFactory().make(
        for: request,
        preparedMQTTRequest: prepared,
        environment: environment,
        environmentName: environmentName.isEmpty ? nil : environmentName,
        secretValues: secretCollector.values,
        transport: SnapshotTransportSettings(
          timeout: timeout, proxyHost: proxy?.host, proxyPort: proxy?.port))
      let database = try workspaceRoot.map {
        try LocalDatabase(path: $0.appendingPathComponent(".biu/local.sqlite"))
      }
      let coordinator = ExecutionCoordinator(database: database)
      coordinator.start(snapshot)
      historyCoordinator = coordinator
      historySnapshot = snapshot
      historyState = MQTTSessionHistoryState(subscriptionCount: prepared.subscriptions.count)
      transport = client
      secretValues = secretCollector.values
      composerConfiguration = request.mqtt
      composerEndpoint = request.url
      composerEnvironment = environment
      composerRequestVariables = request.variables
      composerSecretLookup = secretLookup
      if let publish = request.mqtt?.publish {
        composerTopic = publish.topic
        composerPayload = publish.payload
        composerPayloadEncoding = publish.payloadEncoding
        composerQoS = publish.qos
        composerRetain = publish.retain
      }
      runTask = Task { [weak self] in
        await self?.run(client: client, prepared: prepared, token: token)
      }
    } catch {
      let secrets = secretCollector.values
      secretValues = secrets
      state = .failed
      status = .failed(Redactor().redact(error.localizedDescription, secrets: secrets))
      transport = nil
    }
  }

  func publishComposerMessage(confirmedForSessionID: UUID? = nil) {
    guard canPublish, var configuration = composerConfiguration else { return }
    if let confirmedForSessionID {
      guard confirmedForSessionID == sessionID, isProductionSession else { return }
    }
    configuration.publish = MQTTPublishConfiguration(
      topic: composerTopic, payload: composerPayload, payloadEncoding: composerPayloadEncoding,
      qos: composerQoS, retain: composerRetain)
    do {
      let prepared = try configuration.prepared(
        endpoint: composerEndpoint, environment: composerEnvironment,
        requestVariables: composerRequestVariables, secretLookup: composerSecretLookup)
      guard let preparedPublish = prepared.publish else { return }
      secretValues = secretCollector?.values ?? secretValues
      publish(
        topic: preparedPublish.topic, payload: preparedPublish.payload, qos: preparedPublish.qos,
        retain: preparedPublish.retain, isSensitive: preparedPublish.isSensitive)
    } catch {
      let secrets = secretCollector?.values ?? secretValues
      secretValues = secrets
      status = .publishFailed(
        Redactor().redact(error.localizedDescription, secrets: secrets))
    }
  }

  private func publish(
    topic: String, payload: Data, qos: MQTTQoSLevel, retain: Bool, isSensitive: Bool
  ) {
    guard let transport, canPublish else { return }
    let token = runToken
    let safeTopic = Redactor().redact(topic, secrets: secretValues)
    let safePayload: String
    if isSensitive {
      safePayload = "<redacted>"
    } else {
      safePayload = Redactor().redact(
        String(data: payload, encoding: .utf8) ?? payload.base64EncodedString(),
        secrets: secretValues)
    }
    let publishID = UUID()
    let message = PreparedMQTTPublish(
      topic: topic, payload: payload, qos: qos, retain: retain, isSensitive: isSensitive)
    let task = Task { [weak self, transport] in
      do {
        try Task.checkCancellation()
        let publishDetails = try await transport.publish(message)
        try Task.checkCancellation()
        guard let self else { return }
        self.publishTasks[publishID] = nil
        guard self.runToken == token else { return }
        let safePublishDetails = publishDetails.map(redactedPublishDetails)
        self.lastPublishDetails = safePublishDetails
        self.historyState?.recordPublish(safePublishDetails)
        self.recordOutgoing(
          message, displayTopic: safeTopic, displayPayload: Data(safePayload.utf8))
        self.status = .published
      } catch is CancellationError {
        self?.publishTasks[publishID] = nil
      } catch {
        guard let self else { return }
        self.publishTasks[publishID] = nil
        guard self.runToken == token else { return }
        self.status = .publishFailed(
          Redactor().redact(error.localizedDescription, secrets: self.secretValues))
      }
    }
    publishTasks[publishID] = task
  }

  func clearMessages() {
    messages = []
    messageBytes = 0
  }

  func resetForRequestSwitch() {
    stop()
    clearMessages()
    broker = ""
    protocolVersion = .v311
    clientID = ""
    connectionDetails = nil
    subscriptionResults = []
    lastPublishDetails = nil
    lastDisconnectDetails = nil
    receivedCount = 0
    sentCount = 0
    droppedCount = 0
    transportDroppedCount = 0
    secretValues = []
    secretCollector = nil
    composerConfiguration = nil
    composerEndpoint = ""
    composerEnvironment = nil
    composerRequestVariables = [:]
    composerSecretLookup = { _ in nil }
    sessionEnvironmentName = nil
    composerTopic = "biu/test"
    composerPayload = "hello from Biu"
    composerPayloadEncoding = .utf8
    composerQoS = .atMostOnce
    composerRetain = false
    status = .ready
  }

  func stop() {
    finishHistory(status: "cancelled")
    invalidateSessionOperations()
    runTask?.cancel()
    runTask = nil
    let currentTransport = transport
    transport = nil
    if currentTransport != nil {
      Task { await currentTransport?.disconnect() }
    }
    if state != .idle {
      state = .idle
      status = .disconnected
    }
    // Keep the last protocol details visible after a user-initiated stop so the session panel can
    // explain the final connection state. A new request or request switch clears them.
  }

  private func run(
    client: any MQTTSessionTransport, prepared: PreparedMQTTRequest, token: UUID
  ) async {
    var transportErrorMessage: String?
    do {
      let connectionDetails = try await client.connect()
      guard runToken == token else { return }
      let safeConnectionDetails = redactedConnectionDetails(connectionDetails)
      self.connectionDetails = safeConnectionDetails
      historyState?.recordConnection(safeConnectionDetails)
      state = .connected
      status = .subscribing
      let subscriptionResults = try await client.subscribe()
      guard runToken == token else { return }
      let safeSubscriptionResults = subscriptionResults.map(redactedSubscriptionResult)
      self.subscriptionResults = safeSubscriptionResults
      historyState?.recordSubscriptions(safeSubscriptionResults)
      let allSubscriptionsAccepted = safeSubscriptionResults.allSatisfy(\.isAccepted)
      subscriptionResultAccepted = safeSubscriptionResults.isEmpty ? nil : allSubscriptionsAccepted
      guard allSubscriptionsAccepted else {
        invalidateSessionOperations()
        state = .failed
        status = .subscriptionRejected
        finishHistory(status: "failed")
        await client.disconnect()
        transport = nil
        return
      }
      state = subscriptionResults.isEmpty ? .connected : .subscribed
      status = .connected
      if let publish = prepared.publish {
        try Task.checkCancellation()
        let publishDetails = try await client.publish(publish)
        guard runToken == token, canPublish else { return }
        let safePublishDetails = publishDetails.map(redactedPublishDetails)
        self.lastPublishDetails = safePublishDetails
        historyState?.recordPublish(safePublishDetails)
        recordOutgoing(publish)
        status = .published
      }
      for await event in client.events {
        guard runToken == token else { return }
        recordTransportDrops(from: client)
        switch event {
        case .status(.opening):
          break
        case .status(.opened):
          break
        case .status(.closing):
          state = .stopping
        case .status(.closed):
          invalidateSessionOperations()
          let historyStatus = transportErrorMessage == nil ? "completed" : "failed"
          if let transportErrorMessage {
            state = .failed
            status = .failed(transportErrorMessage)
          } else {
            state = .idle
            status = .disconnected
          }
          finishHistory(status: historyStatus)
          transport = nil
          sessionEnvironmentName = nil
          return
        case .disconnect(let details):
          let safeDetails = redactedDisconnectDetails(details)
          lastDisconnectDetails = safeDetails
          historyState?.recordDisconnect(safeDetails)
        case .message(let message):
          receivedCount += 1
          append(redactedMessage(message))
          historyState?.incrementReceived()
          status = .received(messageCount: messages.count)
        case .error(let message):
          transportErrorMessage = Redactor().redact(message, secrets: secretValues)
          status = .failed(transportErrorMessage ?? message)
        }
      }
      recordTransportDrops(from: client)
      invalidateSessionOperations()
      if let transportErrorMessage {
        state = .failed
        status = .failed(transportErrorMessage)
      }
      finishHistory(status: transportErrorMessage == nil ? "completed" : "failed")
    } catch is CancellationError {
      recordTransportDrops(from: client)
    } catch {
      guard runToken == token else { return }
      recordTransportDrops(from: client)
      invalidateSessionOperations()
      state = .failed
      status = .failed(Redactor().redact(error.localizedDescription, secrets: secretValues))
      finishHistory(status: "failed")
      await client.disconnect()
      transport = nil
    }
  }

  private func append(_ message: BiuCore.MQTTMessage) {
    let maxMessages = 1_000
    let maxBytes = 5 * 1024 * 1024
    guard message.payload.count <= maxBytes else {
      droppedCount += 1
      historyState?.incrementDropped()
      return
    }
    messages.append(message)
    messageBytes += message.payload.count
    while messages.count > maxMessages || messageBytes > maxBytes {
      guard let removed = messages.first else { break }
      messages.removeFirst()
      messageBytes -= removed.payload.count
      droppedCount += 1
      historyState?.incrementDropped()
    }
  }

  private func recordTransportDrops(from client: any MQTTSessionTransport) {
    let newDrops = client.droppedEventCount
    let additionalDrops = newDrops - transportDroppedCount
    guard additionalDrops > 0 else { return }
    transportDroppedCount = newDrops
    droppedCount += additionalDrops
    for _ in 0..<additionalDrops {
      historyState?.incrementDropped()
    }
  }

  private func redactedProperties(_ properties: [MQTTPropertyDetail]) -> [MQTTPropertyDetail] {
    let redactor = Redactor()
    return properties.map { property in
      MQTTPropertyDetail(
        name: redactor.redact(property.name, secrets: secretValues),
        value: property.isSensitive
          ? "<redacted>" : redactor.redact(property.value, secrets: secretValues),
        isSensitive: property.isSensitive, id: property.id)
    }
  }

  private func redactedConnectionDetails(_ details: MQTTConnectionDetails) -> MQTTConnectionDetails
  {
    MQTTConnectionDetails(
      reasonCode: details.reasonCode, sessionPresent: details.sessionPresent,
      properties: redactedProperties(details.properties))
  }

  private func redactedSubscriptionResult(_ result: MQTTSubscriptionResult)
    -> MQTTSubscriptionResult
  {
    MQTTSubscriptionResult(
      topicFilter: Redactor().redact(result.topicFilter, secrets: secretValues),
      requestedQoS: result.requestedQoS, reasonCode: result.reasonCode,
      properties: redactedProperties(result.properties), id: result.id)
  }

  private func redactedPublishDetails(_ details: MQTTPublishDetails) -> MQTTPublishDetails {
    MQTTPublishDetails(
      reasonCode: details.reasonCode, properties: redactedProperties(details.properties))
  }

  private func redactedDisconnectDetails(_ details: MQTTDisconnectDetails) -> MQTTDisconnectDetails
  {
    MQTTDisconnectDetails(
      source: details.source, reasonCode: details.reasonCode,
      properties: redactedProperties(details.properties))
  }

  private func recordOutgoing(
    _ message: PreparedMQTTPublish, displayTopic: String? = nil, displayPayload: Data? = nil
  ) {
    let payload =
      displayPayload
      ?? (message.isSensitive ? Data("<redacted>".utf8) : message.payload)
    sentCount += 1
    append(
      redactedMessage(
        BiuCore.MQTTMessage(
          direction: .outgoing,
          topic: displayTopic ?? message.topic,
          payload: payload,
          qos: message.qos,
          retain: message.retain)))
    historyState?.incrementSent()
  }

  private func redactedMessage(_ message: BiuCore.MQTTMessage) -> BiuCore.MQTTMessage {
    let redactor = Redactor()
    let payload: Data
    if let text = String(data: message.payload, encoding: .utf8) {
      payload = Data(redactor.redact(text, secrets: secretValues).utf8)
    } else {
      payload = message.payload
    }
    return BiuCore.MQTTMessage(
      id: message.id,
      direction: message.direction,
      topic: message.topic.map { redactor.redact($0, secrets: secretValues) },
      payload: payload,
      qos: message.qos,
      retain: message.retain,
      timestamp: message.timestamp,
      errorMessage: message.errorMessage.map { redactor.redact($0, secrets: secretValues) })
  }

  private func finishHistory(status: String) {
    guard let coordinator = historyCoordinator, let snapshot = historySnapshot else { return }
    coordinator.finish(snapshot, status: status, summary: historyState?.summary(status: status))
    historyCoordinator = nil
    historySnapshot = nil
    historyState = nil
  }

  private func invalidateSessionOperations() {
    let invalidatedSessionID = UUID()
    runToken = invalidatedSessionID
    sessionID = invalidatedSessionID
    sessionEnvironmentName = nil
    for task in publishTasks.values {
      task.cancel()
    }
    publishTasks.removeAll()
  }
}

private final class MQTTSessionHistoryState: @unchecked Sendable {
  private let lock = NSLock()
  private let subscriptionCount: Int
  private var received = 0
  private var sent = 0
  private var dropped = 0
  private var connectionReason: UInt8?
  private var connectionPropertyCount = 0
  private var subscriptionReasons: [UInt8] = []
  private var subscriptionPropertyCount = 0
  private var publishReason: UInt8?
  private var publishPropertyCount = 0
  private var disconnectReason: UInt8?
  private var disconnectPropertyCount = 0

  init(subscriptionCount: Int) {
    self.subscriptionCount = subscriptionCount
  }

  func incrementReceived() {
    lock.lock()
    received += 1
    lock.unlock()
  }

  func incrementSent() {
    lock.lock()
    sent += 1
    lock.unlock()
  }

  func incrementDropped() {
    lock.lock()
    dropped += 1
    lock.unlock()
  }

  func recordConnection(_ details: MQTTConnectionDetails) {
    lock.lock()
    connectionReason = details.reasonCode
    connectionPropertyCount = details.properties.count
    lock.unlock()
  }

  func recordSubscriptions(_ results: [MQTTSubscriptionResult]) {
    lock.lock()
    subscriptionReasons = results.map(\.reasonCode)
    subscriptionPropertyCount = results.reduce(0) { $0 + $1.properties.count }
    lock.unlock()
  }

  func recordPublish(_ details: MQTTPublishDetails?) {
    guard let details else { return }
    lock.lock()
    publishReason = details.reasonCode
    publishPropertyCount = details.properties.count
    lock.unlock()
  }

  func recordDisconnect(_ details: MQTTDisconnectDetails) {
    lock.lock()
    disconnectReason = details.reasonCode
    disconnectPropertyCount = details.properties.count
    lock.unlock()
  }

  func summary(status: String) -> String {
    lock.lock()
    defer { lock.unlock() }
    var details =
      "protocol=mqtt state=\(status) subscribed=\(subscriptionCount) received=\(received) sent=\(sent) dropped=\(dropped)"
    if let connectionReason {
      details += " connect_reason=\(connectionReason) connect_properties=\(connectionPropertyCount)"
    }
    if !subscriptionReasons.isEmpty {
      details +=
        " subscription_reasons=\(subscriptionReasons.map(String.init).joined(separator: ",")) subscription_properties=\(subscriptionPropertyCount)"
    }
    if let publishReason {
      details += " publish_reason=\(publishReason) publish_properties=\(publishPropertyCount)"
    }
    if let disconnectReason {
      details +=
        " disconnect_reason=\(disconnectReason) disconnect_properties=\(disconnectPropertyCount)"
    }
    return details
  }
}
