import BiuCore
import BiuCoreMQTT
import Foundation
import Observation

typealias MQTTSessionTransportFactory =
  @Sendable (
    _ prepared: PreparedMQTTRequest, _ timeout: TimeInterval
  ) throws -> any MQTTSessionTransport

typealias MQTTKeychainSecretLookup =
  @Sendable (
    _ workspaceID: UUID, _ environment: String, _ name: String
  ) -> String?

enum MQTTSessionStatus: Equatable {
  case ready
  case preparing
  case reconnecting(attempt: Int, delay: TimeInterval)
  case subscribing
  case connected
  case published
  case subscriptionRejected
  case received(messageCount: Int)
  case publishFailed(String)
  case publishQueued(count: Int)
  case disconnected
  case failed(String)

  var summary: String {
    switch self {
    case .ready:
      return "Ready"
    case .preparing:
      return "Preparing MQTT…"
    case .reconnecting(let attempt, let delay):
      return "Reconnecting · attempt \(attempt) · \(Self.format(delay))"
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
    case .publishQueued(let count):
      return "Queued · \(count) message\(count == 1 ? "" : "s")"
    case .disconnected:
      return "Disconnected"
    case .failed(let message):
      return message
    }
  }

  private static func format(_ duration: TimeInterval) -> String {
    String(format: "%.1fs", duration)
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
  private(set) var protocolVersion = MQTTProtocolVersion.automatic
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
  private(set) var assertionEvaluations: [AssertionEvaluation] = []
  private(set) var assertionMessageCount = 0

  var composerTopic = "biu/test"
  var composerPayload = "hello from Biu"
  var composerPayloadEncoding: MQTTPayloadEncoding = .utf8
  var composerQoS: MQTTQoSLevel = .atMostOnce
  var composerRetain = false

  var isActive: Bool {
    state == .connecting || state == .reconnecting || state == .connected || state == .subscribed
      || state == .stopping
  }

  var canPublish: Bool {
    if (state == .connected || state == .subscribed) && transport != nil {
      return true
    }
    guard state == .reconnecting, let reconnectConfiguration,
      reconnectConfiguration.queuePublishesWhileReconnecting
    else {
      return false
    }
    return queuedPublishes.count < reconnectConfiguration.maximumQueuedPublishes
  }

  var queuesPublishesWhileReconnecting: Bool {
    state == .reconnecting && reconnectConfiguration?.queuePublishesWhileReconnecting == true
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
  @ObservationIgnored private var reconnectConfiguration: MQTTReconnectConfiguration?
  @ObservationIgnored private var reconnectTimeout: TimeInterval = 30
  @ObservationIgnored private var queuedPublishes: [PendingPublish] = []
  @ObservationIgnored private var connectionGeneration = 0
  @ObservationIgnored private var mqttAssertions: [Assertion] = []
  @ObservationIgnored private var assertionAccumulators: [UUID: MQTTAssertionAccumulator] = [:]
  @ObservationIgnored private var assertionEvaluationTasks: [Int: Task<Void, Never>] = [:]
  @ObservationIgnored private var pendingAssertionEvaluations: [Int: [AssertionEvaluation]] = [:]
  @ObservationIgnored private var nextAssertionMessageNumber = 1
  @ObservationIgnored private var messageBytes = 0
  @ObservationIgnored private var transportDroppedCount = 0
  @ObservationIgnored private var historyCoordinator: ExecutionCoordinator?
  @ObservationIgnored private var historySnapshot: ExecutionSnapshot?
  @ObservationIgnored private var historyState: MQTTSessionHistoryState?

  private struct PendingPublish {
    let id: UUID
    let message: PreparedMQTTPublish
    let displayTopic: String
    let displayPayload: Data
  }

  private struct MQTTAssertionAccumulator {
    let assertion: Assertion
    var evaluatedCount = 0
    var firstFailureMessage: String?
  }

  private enum ConnectionOutcome {
    case transientFailure(
      message: String?, attemptedInitialPublish: Bool, connectionEstablished: Bool)
    case publishFailure(String)
    case permanentFailure
  }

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
    protocolVersion = .automatic
    clientID = ""
    connectionDetails = nil
    subscriptionResults = []
    lastPublishDetails = nil
    lastDisconnectDetails = nil
    subscriptionResultAccepted = nil
    receivedCount = 0
    sentCount = 0
    droppedCount = 0
    assertionEvaluations = []
    assertionMessageCount = 0
    transportDroppedCount = 0
    reconnectConfiguration = nil
    reconnectTimeout = timeout
    queuedPublishes = []
    mqttAssertions = []
    assertionAccumulators = [:]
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
      reconnectConfiguration = prepared.reconnect
      mqttAssertions = request.assertions
      guard Set(request.assertions.map(\.id)).count == request.assertions.count else {
        throw BiuError.validation("MQTT assertions must have unique IDs")
      }
      assertionAccumulators = Dictionary(
        uniqueKeysWithValues: request.assertions.map {
          ($0.id, MQTTAssertionAccumulator(assertion: $0))
        })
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
    guard var configuration = composerConfiguration else { return }
    if let confirmedForSessionID {
      guard confirmedForSessionID == sessionID, isProductionSession else { return }
    }
    guard canPublish else {
      if state == .reconnecting {
        if reconnectConfiguration?.queuePublishesWhileReconnecting != true {
          status = .publishFailed("Publish queueing is disabled while reconnecting.")
        } else if let maximum = reconnectConfiguration?.maximumQueuedPublishes,
          queuedPublishes.count >= maximum
        {
          status = .publishFailed("Publish queue is full while reconnecting.")
        }
      }
      return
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
    let message = PreparedMQTTPublish(
      topic: topic, payload: payload, qos: qos, retain: retain, isSensitive: isSensitive)
    let pending = makePendingPublish(message)
    if state == .reconnecting {
      guard let reconnectConfiguration else {
        status = .publishFailed("Publish queueing is unavailable while reconnecting.")
        return
      }
      guard reconnectConfiguration.queuePublishesWhileReconnecting else {
        status = .publishFailed("Publish queueing is disabled while reconnecting.")
        return
      }
      guard queuedPublishes.count < reconnectConfiguration.maximumQueuedPublishes else {
        status = .publishFailed("Publish queue is full while reconnecting.")
        return
      }
      queuedPublishes.append(pending)
      status = .publishQueued(count: queuedPublishes.count)
      return
    }
    guard let transport, canPublish else { return }
    startPublish(pending, transport: transport, generation: connectionGeneration)
  }

  private func startPublish(
    _ pending: PendingPublish, transport: any MQTTSessionTransport, generation: Int
  ) {
    let token = runToken
    let task = Task { [weak self, transport] in
      do {
        try Task.checkCancellation()
        let publishDetails = try await transport.publish(pending.message)
        try Task.checkCancellation()
        guard let self else { return }
        self.publishTasks[pending.id] = nil
        guard self.runToken == token, self.connectionGeneration == generation else { return }
        self.applyPublished(pending, details: publishDetails)
      } catch is CancellationError {
        self?.publishTasks[pending.id] = nil
      } catch {
        guard let self else { return }
        self.publishTasks[pending.id] = nil
        guard self.runToken == token, self.connectionGeneration == generation else { return }
        self.status = .publishFailed(
          Redactor().redact(error.localizedDescription, secrets: self.secretValues))
      }
    }
    publishTasks[pending.id] = task
  }

  private func applyPublished(
    _ pending: PendingPublish, details: MQTTPublishDetails?
  ) {
    let safePublishDetails = details.map(redactedPublishDetails)
    lastPublishDetails = safePublishDetails
    historyState?.recordPublish(safePublishDetails)
    recordOutgoing(
      pending.message, displayTopic: pending.displayTopic, displayPayload: pending.displayPayload)
    status = .published
  }

  private func displayPayload(payload: Data, isSensitive: Bool) -> Data {
    if isSensitive {
      return Data("<redacted>".utf8)
    }
    let value = String(data: payload, encoding: .utf8) ?? payload.base64EncodedString()
    return Data(Redactor().redact(value, secrets: secretValues).utf8)
  }

  private func makePendingPublish(_ message: PreparedMQTTPublish) -> PendingPublish {
    PendingPublish(
      id: UUID(), message: message,
      displayTopic: Redactor().redact(message.topic, secrets: secretValues),
      displayPayload: displayPayload(payload: message.payload, isSensitive: message.isSensitive))
  }

  func clearMessages() {
    messages = []
    messageBytes = 0
  }

  func resetForRequestSwitch() {
    stop()
    clearMessages()
    broker = ""
    protocolVersion = .automatic
    clientID = ""
    connectionDetails = nil
    subscriptionResults = []
    lastPublishDetails = nil
    lastDisconnectDetails = nil
    receivedCount = 0
    sentCount = 0
    droppedCount = 0
    assertionEvaluations = []
    assertionMessageCount = 0
    transportDroppedCount = 0
    reconnectConfiguration = nil
    queuedPublishes = []
    mqttAssertions = []
    assertionAccumulators = [:]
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
    reconnectConfiguration = nil
    queuedPublishes = []
    // Keep the last protocol details visible after a user-initiated stop so the session panel can
    // explain the final connection state. A new request or request switch clears them.
  }

  private func run(
    client initialClient: any MQTTSessionTransport, prepared: PreparedMQTTRequest, token: UUID
  ) async {
    var client: (any MQTTSessionTransport)? = initialClient
    var reconnectAttempts = 0
    var hasEstablishedConnection = false
    var publishOnConnect = prepared.publish != nil
    var lastFailureMessage: String?

    while runToken == token {
      if let currentClient = client {
        connectionGeneration += 1
        transport = currentClient
        transportDroppedCount = 0
        let outcome: ConnectionOutcome
        do {
          outcome = try await runConnection(
            client: currentClient, prepared: prepared, token: token,
            publishOnConnect: publishOnConnect)
        } catch is CancellationError {
          recordTransportDrops(from: currentClient)
          return
        } catch {
          recordTransportDrops(from: currentClient)
          finishRun(
            errorMessage: Redactor().redact(error.localizedDescription, secrets: secretValues))
          await currentClient.disconnect()
          return
        }
        client = nil
        guard runToken == token else { return }
        recordTransportDrops(from: currentClient)

        switch outcome {
        case .permanentFailure:
          await currentClient.disconnect()
          transport = nil
          finishSubscriptionFailure()
          return
        case .publishFailure(let message):
          await currentClient.disconnect()
          transport = nil
          finishRun(errorMessage: message)
          return
        case .transientFailure(
          let message, let attemptedInitialPublish, let connectionEstablished):
          lastFailureMessage = message
          hasEstablishedConnection = hasEstablishedConnection || connectionEstablished
          if attemptedInitialPublish { publishOnConnect = false }
          cancelPublishTasks()
          connectionGeneration += 1
          let shouldAttemptReconnect = hasEstablishedConnection || connectionEstablished
          if shouldAttemptReconnect {
            state = .reconnecting
            transport = nil
          }
          await currentClient.disconnect()
        }
      }

      guard hasEstablishedConnection, let reconnectConfiguration else {
        finishRun(errorMessage: lastFailureMessage)
        return
      }
      guard reconnectAttempts < reconnectConfiguration.maximumAttempts else {
        finishRun(errorMessage: lastFailureMessage)
        return
      }

      reconnectAttempts += 1
      let delay = reconnectConfiguration.delay(for: reconnectAttempts)
      state = .reconnecting
      status = .reconnecting(attempt: reconnectAttempts, delay: delay)
      do {
        try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
      } catch is CancellationError {
        return
      } catch {
        return
      }
      guard runToken == token else { return }

      do {
        client = try transportFactory(prepared, reconnectTimeout)
      } catch {
        lastFailureMessage = Redactor().redact(error.localizedDescription, secrets: secretValues)
      }
    }
  }

  private func runConnection(
    client: any MQTTSessionTransport, prepared: PreparedMQTTRequest, token: UUID,
    publishOnConnect: Bool
  ) async throws -> ConnectionOutcome {
    var transportErrorMessage: String?
    var connectionEstablished = false
    var attemptedInitialPublish = false

    do {
      let connectionDetails = try await client.connect()
      try Task.checkCancellation()
      guard runToken == token else { throw CancellationError() }
      connectionEstablished = true
      let safeConnectionDetails = redactedConnectionDetails(connectionDetails)
      self.connectionDetails = safeConnectionDetails
      historyState?.recordConnection(safeConnectionDetails)
      state = .connected
      status = .subscribing

      let subscriptionResults = try await client.subscribe()
      try Task.checkCancellation()
      guard runToken == token else { throw CancellationError() }
      let safeSubscriptionResults = subscriptionResults.map(redactedSubscriptionResult)
      self.subscriptionResults = safeSubscriptionResults
      historyState?.recordSubscriptions(safeSubscriptionResults)
      let allSubscriptionsAccepted = safeSubscriptionResults.allSatisfy(\.isAccepted)
      subscriptionResultAccepted = safeSubscriptionResults.isEmpty ? nil : allSubscriptionsAccepted
      guard allSubscriptionsAccepted else {
        state = .failed
        status = .subscriptionRejected
        return .permanentFailure
      }

      state = subscriptionResults.isEmpty ? .connected : .subscribed
      status = .connected
      if publishOnConnect, let publish = prepared.publish {
        try Task.checkCancellation()
        attemptedInitialPublish = true
        do {
          let publishDetails = try await client.publish(publish)
          try Task.checkCancellation()
          guard runToken == token else { throw CancellationError() }
          applyPublished(makePendingPublish(publish), details: publishDetails)
        } catch is CancellationError {
          throw CancellationError()
        } catch {
          let message = Redactor().redact(error.localizedDescription, secrets: secretValues)
          // A publish may have reached the broker before its acknowledgement failed. Do not
          // resend it automatically, but fail the session explicitly so the user can retry it.
          return .publishFailure(message)
        }
      }
      try await flushQueuedPublishes(client: client, token: token)

      for await event in client.events {
        guard runToken == token else { throw CancellationError() }
        recordTransportDrops(from: client)
        switch event {
        case .status(.opening), .status(.opened):
          break
        case .status(.closing):
          state = .stopping
        case .status(.closed):
          return .transientFailure(
            message: transportErrorMessage, attemptedInitialPublish: attemptedInitialPublish,
            connectionEstablished: connectionEstablished)
        case .disconnect(let details):
          let safeDetails = redactedDisconnectDetails(details)
          lastDisconnectDetails = safeDetails
          historyState?.recordDisconnect(safeDetails)
        case .message(let message):
          receivedCount += 1
          evaluateAssertions(for: message)
          append(redactedMessage(message))
          historyState?.incrementReceived()
          status = .received(messageCount: messages.count)
        case .error(let message):
          transportErrorMessage = Redactor().redact(message, secrets: secretValues)
          status = .failed(transportErrorMessage ?? message)
        }
      }
      return .transientFailure(
        message: transportErrorMessage, attemptedInitialPublish: attemptedInitialPublish,
        connectionEstablished: connectionEstablished)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      guard runToken == token else { throw CancellationError() }
      return .transientFailure(
        message: Redactor().redact(error.localizedDescription, secrets: secretValues),
        attemptedInitialPublish: attemptedInitialPublish,
        connectionEstablished: connectionEstablished)
    }
  }

  private func flushQueuedPublishes(
    client: any MQTTSessionTransport, token: UUID
  ) async throws {
    while !queuedPublishes.isEmpty {
      try Task.checkCancellation()
      let pending = queuedPublishes.removeFirst()
      do {
        let details = try await client.publish(pending.message)
        try Task.checkCancellation()
        guard runToken == token else { throw CancellationError() }
        applyPublished(pending, details: details)
      } catch is CancellationError {
        queuedPublishes.insert(pending, at: 0)
        throw CancellationError()
      } catch {
        guard runToken == token else { throw CancellationError() }
        status = .publishFailed(
          Redactor().redact(error.localizedDescription, secrets: secretValues))
        queuedPublishes.insert(pending, at: 0)
        throw error
      }
    }
  }

  private func finishSubscriptionFailure() {
    queuedPublishes.removeAll()
    finishHistory(status: "failed")
    invalidateSessionOperations()
    transport = nil
  }

  private func finishRun(errorMessage: String?) {
    queuedPublishes.removeAll()
    finishHistory(status: errorMessage == nil ? "completed" : "failed")
    invalidateSessionOperations()
    transport = nil
    if let errorMessage {
      state = .failed
      status = .failed(errorMessage)
    } else {
      state = .idle
      status = .disconnected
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
    var dropCount = 0
    while (messages.count - dropCount) > maxMessages || messageBytes > maxBytes {
      guard dropCount < messages.count else { break }
      messageBytes -= messages[dropCount].payload.count
      dropCount += 1
    }
    if dropCount > 0 {
      messages.removeFirst(dropCount)
      droppedCount += dropCount
      for _ in 0..<dropCount {
        historyState?.incrementDropped()
      }
    }
  }

  private func evaluateAssertions(for message: BiuCore.MQTTMessage) {
    guard !mqttAssertions.isEmpty else { return }
    assertionMessageCount += 1
    let messageNumber = assertionMessageCount
    let assertions = mqttAssertions
    let secrets = secretValues
    let token = runToken
    let task = Task { @MainActor [weak self] in
      let evaluations = await Task.detached(priority: .userInitiated) {
        let redactor = Redactor()
        return AssertionEvaluator().evaluateMQTT(assertions, message: message).map {
          $0.redacted(using: redactor, secrets: secrets)
        }
      }.value
      guard !Task.isCancelled, let self, self.runToken == token else { return }
      self.pendingAssertionEvaluations[messageNumber] = evaluations
      while let next = self.pendingAssertionEvaluations.removeValue(
        forKey: self.nextAssertionMessageNumber)
      {
        self.applyAssertionEvaluations(next, messageNumber: self.nextAssertionMessageNumber)
        self.nextAssertionMessageNumber += 1
      }
      self.assertionEvaluationTasks[messageNumber] = nil
    }
    assertionEvaluationTasks[messageNumber] = task
  }

  private func applyAssertionEvaluations(
    _ evaluations: [AssertionEvaluation], messageNumber: Int
  ) {
    for evaluation in evaluations {
      guard var accumulator = assertionAccumulators[evaluation.assertion.id] else { continue }
      accumulator.evaluatedCount += 1
      if !evaluation.passed && accumulator.firstFailureMessage == nil {
        accumulator.firstFailureMessage =
          "message \(messageNumber): \(evaluation.message)"
      }
      assertionAccumulators[evaluation.assertion.id] = accumulator
    }
    let updatedEvaluations: [AssertionEvaluation] = mqttAssertions.compactMap { assertion in
      guard let accumulator = assertionAccumulators[assertion.id], accumulator.evaluatedCount > 0
      else { return nil }
      return AssertionEvaluation(
        assertion: assertion,
        passed: accumulator.firstFailureMessage == nil,
        message: accumulator.firstFailureMessage
          ?? "passed for all \(accumulator.evaluatedCount) messages")
    }
    if assertionEvaluations != updatedEvaluations {
      assertionEvaluations = updatedEvaluations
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
    connectionGeneration += 1
    cancelPublishTasks()
    for task in assertionEvaluationTasks.values {
      task.cancel()
    }
    assertionEvaluationTasks.removeAll()
    pendingAssertionEvaluations.removeAll()
    nextAssertionMessageNumber = 1
  }

  private func cancelPublishTasks() {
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
