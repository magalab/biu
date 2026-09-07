import BiuCore
import BiuCoreMQTT
import Foundation
import SwiftUI
import XCTest

@testable import BiuApp

@MainActor
final class MQTTSessionServiceTests: XCTestCase {
  func testSessionServiceIsolatesMessagesAcrossRequestSwitchAndPanelCanBeConstructed() async {
    let factory = FakeMQTTTransportFactory()
    let service = MQTTSessionService(
      transportFactory: { prepared, _ in factory.make(for: prepared) },
      keychainSecretLookup: { _, _, _ in nil })
    let firstRequest = Self.makeRequest(topic: "biu/first")

    service.start(
      request: firstRequest, environment: nil, environmentName: "", manifest: nil,
      workspaceRoot: nil, proxy: nil, timeout: 1)
    await waitUntil { service.state == .subscribed }
    XCTAssertEqual(service.connectionDetails?.reason.kind, .connection)
    XCTAssertTrue(service.connectionDetails?.reason.isSuccess == true)
    XCTAssertEqual(service.subscriptionResults.first?.reason.kind, .subscription)
    XCTAssertEqual(service.subscriptionResults.first?.reasonCode, 0)

    guard let firstTransport = factory.transport(at: 0) else {
      return XCTFail("The first transport was not created")
    }
    firstTransport.emit(
      .message(
        BiuCore.MQTTMessage(
          direction: .incoming, topic: "biu/first", payload: Data("first".utf8))))
    await waitUntil { service.receivedCount == 1 }
    XCTAssertEqual(service.messages.map(\.topic), ["biu/first"])

    _ =
      MQTTSessionPanelView(
        service: service, surface: .black, surfaceRaised: .gray, accent: .blue,
        onPublish: {}
      )
      .body
    service.clearMessages()
    XCTAssertTrue(service.messages.isEmpty)

    service.resetForRequestSwitch()
    await waitUntil { firstTransport.disconnectCount == 1 }
    firstTransport.emit(
      .message(
        BiuCore.MQTTMessage(
          direction: .incoming, topic: "biu/old", payload: Data("old".utf8))))
    firstTransport.emit(.status(.opened))
    await Task.yield()
    XCTAssertTrue(service.messages.isEmpty)
    XCTAssertEqual(service.receivedCount, 0)

    let secondRequest = Self.makeRequest(topic: "biu/second")
    service.start(
      request: secondRequest, environment: nil, environmentName: "", manifest: nil,
      workspaceRoot: nil, proxy: nil, timeout: 1)
    await waitUntil { service.state == .subscribed }
    guard let secondTransport = factory.transport(at: 1) else {
      return XCTFail("The second transport was not created")
    }
    secondTransport.emit(
      .message(
        BiuCore.MQTTMessage(
          direction: .incoming, topic: "biu/second", payload: Data("second".utf8))))
    await waitUntil { service.receivedCount == 1 }

    XCTAssertEqual(service.messages.map(\.topic), ["biu/second"])
    XCTAssertEqual(service.status, .received(messageCount: 1))

    service.stop()
    await waitUntil { secondTransport.disconnectCount == 1 }
  }

  func testSessionServiceUsesInjectedSecretsForPreparationButKeepsUIAndHistoryRedacted()
    async
    throws
  {
    let factory = FakeMQTTTransportFactory(
      includeProtocolDetails: true, protocolDetailValue: "password-secret")
    let secrets = [
      "client-id": "client-secret",
      "username": "user-secret",
      "password": "password-secret",
      "topic": "topic-secret",
      "payload": "payload-secret",
    ]
    let service = MQTTSessionService(
      transportFactory: { prepared, _ in factory.make(for: prepared) },
      keychainSecretLookup: { _, _, name in secrets[name] })
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-mqtt-service-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let manifest = WorkspaceManifest(name: "MQTT test")
    let requestID = UUID()
    let request = RequestDocument(
      id: requestID, name: "Secret MQTT", protocolName: "mqtt",
      url: "mqtt://broker.example:1883",
      mqtt: MQTTRequestConfiguration(
        clientID: "{{secret:client-id}}", username: "{{secret:username}}",
        password: "{{secret:password}}",
        subscriptions: [
          MQTTSubscription(topicFilter: "biu/{{secret:topic}}")
        ],
        publish: MQTTPublishConfiguration(
          topic: "biu/{{secret:topic}}", payload: "{{secret:payload}}")))

    service.start(
      request: request, environment: Environment(name: "staging"), environmentName: "staging",
      manifest: manifest, workspaceRoot: root, proxy: nil, timeout: 1)
    await waitUntil { service.status == .published }

    XCTAssertEqual(service.clientID, "<redacted>")
    XCTAssertEqual(service.connectionDetails?.properties.first?.value, "<redacted>")
    XCTAssertEqual(service.subscriptionResults.first?.properties.first?.value, "<redacted>")
    XCTAssertTrue(
      service.connectionDetails?.properties.contains {
        $0.isSensitive && $0.value == "<redacted>"
      } == true)
    XCTAssertTrue(
      service.subscriptionResults.first?.properties.contains {
        $0.isSensitive && $0.value == "<redacted>"
      } == true)
    XCTAssertFalse(service.broker.contains("client-secret"))
    guard let transport = factory.transport(at: 0) else {
      return XCTFail("The transport was not created")
    }
    XCTAssertEqual(transport.publishedMessages.count, 1)
    XCTAssertEqual(transport.publishedMessages[0].payload, Data("payload-secret".utf8))

    transport.emit(
      .message(
        BiuCore.MQTTMessage(
          direction: .incoming, topic: "biu/topic-secret",
          payload: Data("payload-secret".utf8))))
    await waitUntil { service.receivedCount == 1 }
    XCTAssertEqual(service.messages[0].payload, Data("<redacted>".utf8))

    service.stop()
    await waitUntil { transport.disconnectCount == 1 }

    let database = try LocalDatabase(path: root.appendingPathComponent(".biu/local.sqlite"))
    let runs = try database.recentRuns(for: requestID)
    XCTAssertEqual(runs.count, 1)
    XCTAssertTrue(runs[0].summary?.contains("sent=1") == true)
    XCTAssertTrue(runs[0].summary?.contains("received=1") == true)
    XCTAssertFalse(runs[0].summary?.contains("password-secret") == true)
    XCTAssertFalse(
      String(decoding: try JSONEncoder().encode(runs[0].snapshot), as: UTF8.self)
        .contains("payload-secret"))
  }

  func testSessionServiceExposesProtocolDetailsAndDisconnectReason() async {
    let factory = FakeMQTTTransportFactory(includeProtocolDetails: true)
    let service = MQTTSessionService(
      transportFactory: { prepared, _ in factory.make(for: prepared) },
      keychainSecretLookup: { _, _, _ in nil })
    service.start(
      request: Self.makeRequest(topic: "biu/details"), environment: nil, environmentName: "",
      manifest: nil, workspaceRoot: nil, proxy: nil, timeout: 1)
    await waitUntil { service.state == .subscribed }

    XCTAssertEqual(service.connectionDetails?.reason.name, "Connection accepted")
    XCTAssertEqual(service.connectionDetails?.properties.first?.value, "accepted")
    XCTAssertEqual(service.subscriptionResults.first?.properties.first?.name, "Reason string")

    guard let transport = factory.transport(at: 0) else {
      return XCTFail("The transport was not created")
    }
    transport.emit(.disconnect(MQTTDisconnectDetails(source: .server, reasonCode: 0x8E)))
    transport.emit(.status(.closed))
    await waitUntil { service.status == .disconnected }

    XCTAssertEqual(service.lastDisconnectDetails?.source, .server)
    XCTAssertEqual(service.lastDisconnectDetails?.reason?.name, "Session taken over")
  }

  func testSessionServiceAggregatesMQTTAssertionsAcrossIncomingMessages() async {
    let factory = FakeMQTTTransportFactory()
    let service = MQTTSessionService(
      transportFactory: { prepared, _ in factory.make(for: prepared) },
      keychainSecretLookup: { _, _, _ in nil })
    let assertions = [
      Assertion(target: "topic", operatorName: "contains", value: "expected"),
      Assertion(target: "json", path: "/ok", operatorName: "equals", value: "true"),
    ]
    service.start(
      request: Self.makeRequest(topic: "biu/assertions", assertions: assertions),
      environment: nil, environmentName: "", manifest: nil, workspaceRoot: nil, proxy: nil,
      timeout: 1)
    await waitUntil { service.state == .subscribed }

    guard let transport = factory.transport(at: 0) else {
      return XCTFail("The transport was not created")
    }
    transport.emit(
      .message(
        BiuCore.MQTTMessage(
          direction: .incoming, topic: "biu/expected", payload: Data(#"{"ok":true}"#.utf8))))
    transport.emit(
      .message(
        BiuCore.MQTTMessage(
          direction: .incoming, topic: "biu/other", payload: Data(#"{"ok":true}"#.utf8))))
    await waitUntil { service.assertionMessageCount == 2 }

    XCTAssertEqual(service.assertionEvaluations.count, 2)
    XCTAssertFalse(service.assertionEvaluations[0].passed)
    XCTAssertTrue(service.assertionEvaluations[0].message.contains("message 2"))
    XCTAssertTrue(service.assertionEvaluations[1].passed)

    service.stop()
    await waitUntil { transport.disconnectCount == 1 }
  }

  func testSessionServiceRejectsDuplicateMQTTAssertionIDsWithoutCrashing() async {
    let factory = FakeMQTTTransportFactory()
    let service = MQTTSessionService(
      transportFactory: { prepared, _ in factory.make(for: prepared) },
      keychainSecretLookup: { _, _, _ in nil })
    let assertionID = UUID()
    let assertions = [
      Assertion(id: assertionID, target: "topic", operatorName: "exists", value: ""),
      Assertion(id: assertionID, target: "payload", operatorName: "exists", value: ""),
    ]

    service.start(
      request: Self.makeRequest(topic: "biu/duplicate-assertions", assertions: assertions),
      environment: nil, environmentName: "", manifest: nil, workspaceRoot: nil, proxy: nil,
      timeout: 1)
    await waitUntil { service.state == .failed }

    guard case .failed(let message) = service.status else {
      return XCTFail("Expected duplicate assertion IDs to be rejected")
    }
    XCTAssertTrue(message.contains("unique IDs"))
    XCTAssertNil(factory.transport(at: 0))
  }

  func testSessionServiceRecordsTransportAndAppDropsAndStopsTransport() async {
    let factory = FakeMQTTTransportFactory(
      maximumEvents: 16, maximumBytes: 6 * 1024 * 1024)
    let service = MQTTSessionService(
      transportFactory: { prepared, _ in factory.make(for: prepared) },
      keychainSecretLookup: { _, _, _ in nil })
    service.start(
      request: Self.makeRequest(topic: "biu/drop"), environment: nil, environmentName: "",
      manifest: nil, workspaceRoot: nil, proxy: nil, timeout: 1)
    await waitUntil { service.state == .subscribed }

    guard let transport = factory.transport(at: 0) else {
      return XCTFail("The transport was not created")
    }
    transport.emit(
      .message(
        BiuCore.MQTTMessage(
          direction: .incoming,
          topic: "biu/drop/app",
          payload: Data(repeating: 1, count: 5 * 1024 * 1024 + 1))))
    transport.emit(
      .message(
        BiuCore.MQTTMessage(
          direction: .incoming,
          topic: "biu/drop/transport",
          payload: Data(repeating: 2, count: 6 * 1024 * 1024 + 1))))
    await waitUntil { service.droppedCount == 2 }
    XCTAssertEqual(transport.droppedEventCount, 1)
    XCTAssertTrue(service.messages.isEmpty)

    service.stop()
    await waitUntil { transport.disconnectCount == 1 }
    XCTAssertEqual(service.state, .idle)
  }

  func testSessionServiceCancelsAConnectionInProgressAndDisconnectsTheTransport() async {
    let factory = FakeMQTTTransportFactory(connectWaitsForCancellation: true)
    let service = MQTTSessionService(
      transportFactory: { prepared, _ in factory.make(for: prepared) },
      keychainSecretLookup: { _, _, _ in nil })
    service.start(
      request: Self.makeRequest(topic: "biu/cancel"), environment: nil, environmentName: "",
      manifest: nil, workspaceRoot: nil, proxy: nil, timeout: 1)
    await waitUntil { service.state == .connecting }

    guard let transport = factory.transport(at: 0) else {
      return XCTFail("The transport was not created")
    }
    service.stop()

    await waitUntil { transport.disconnectCount == 1 }
    XCTAssertEqual(service.state, .idle)
  }

  func testSessionServiceReconnectsAndFlushesBoundedQueuedPublishes() async {
    let factory = FakeMQTTTransportFactory()
    let service = MQTTSessionService(
      transportFactory: { prepared, _ in factory.make(for: prepared) },
      keychainSecretLookup: { _, _, _ in nil })
    let reconnect = MQTTReconnectConfiguration(
      maximumAttempts: 1, initialDelaySeconds: 1, maximumDelaySeconds: 1,
      queuePublishesWhileReconnecting: true, maximumQueuedPublishes: 1)

    service.start(
      request: Self.makeRequest(topic: "biu/reconnect", reconnect: reconnect), environment: nil,
      environmentName: "", manifest: nil, workspaceRoot: nil, proxy: nil, timeout: 1)
    await waitUntil { service.state == .subscribed }

    guard let firstTransport = factory.transport(at: 0) else {
      return XCTFail("The first transport was not created")
    }
    firstTransport.emit(.status(.closed))
    await waitUntil { service.state == .reconnecting }
    XCTAssertTrue(service.canPublish)

    service.composerTopic = "biu/reconnect/manual"
    service.composerPayload = "queued"
    service.publishComposerMessage()
    XCTAssertEqual(service.status, .publishQueued(count: 1))
    XCTAssertEqual(firstTransport.publishedMessages.count, 0)

    await waitUntil { factory.transport(at: 1) != nil }
    guard let secondTransport = factory.transport(at: 1) else {
      return XCTFail("The reconnect transport was not created")
    }
    await waitUntil { service.state == .subscribed }
    await waitUntil { secondTransport.publishedMessages.count == 1 }

    XCTAssertEqual(secondTransport.publishedMessages.first?.topic, "biu/reconnect/manual")
    XCTAssertEqual(secondTransport.publishedMessages.first?.payload, Data("queued".utf8))
    XCTAssertEqual(service.status, .published)

    service.stop()
    await waitUntil { secondTransport.disconnectCount == 1 }
  }

  func testSessionServiceRequeuesAFlushFailureAndSendsItAfterTheNextReconnect() async {
    let factory = FakeMQTTTransportFactory(failFirstPublishOnTransportIndex: 1)
    let service = MQTTSessionService(
      transportFactory: { prepared, _ in factory.make(for: prepared) },
      keychainSecretLookup: { _, _, _ in nil })
    let reconnect = MQTTReconnectConfiguration(
      maximumAttempts: 2, initialDelaySeconds: 1, maximumDelaySeconds: 1,
      queuePublishesWhileReconnecting: true, maximumQueuedPublishes: 1)

    service.start(
      request: Self.makeRequest(topic: "biu/reconnect-flush", reconnect: reconnect),
      environment: nil, environmentName: "", manifest: nil, workspaceRoot: nil, proxy: nil,
      timeout: 1)
    await waitUntil { service.state == .subscribed }
    guard let firstTransport = factory.transport(at: 0) else {
      return XCTFail("The first transport was not created")
    }

    firstTransport.emit(.status(.closed))
    await waitUntil { service.state == .reconnecting }
    service.composerTopic = "biu/reconnect-flush/manual"
    service.composerPayload = "requeued"
    service.publishComposerMessage()
    XCTAssertEqual(service.status, .publishQueued(count: 1))

    await waitUntil { factory.transport(at: 2) != nil }
    guard let failedTransport = factory.transport(at: 1),
      let recoveredTransport = factory.transport(at: 2)
    else {
      return XCTFail("Expected the failed and recovered reconnect transports")
    }
    XCTAssertTrue(failedTransport.publishedMessages.isEmpty)
    await waitUntil { recoveredTransport.publishedMessages.count == 1 }
    XCTAssertEqual(recoveredTransport.publishedMessages.first?.topic, "biu/reconnect-flush/manual")
    XCTAssertEqual(recoveredTransport.publishedMessages.first?.payload, Data("requeued".utf8))

    service.stop()
    await waitUntil { recoveredTransport.disconnectCount == 1 }
  }

  func testSessionServiceFailsExplicitlyWhenInitialPublishFails() async {
    let factory = FakeMQTTTransportFactory(failFirstPublishOnTransportIndex: 0)
    let service = MQTTSessionService(
      transportFactory: { prepared, _ in factory.make(for: prepared) },
      keychainSecretLookup: { _, _, _ in nil })

    service.start(
      request: Self.makeRequest(
        topic: "biu/initial-publish", publish: MQTTPublishConfiguration(payload: "initial")),
      environment: nil, environmentName: "", manifest: nil, workspaceRoot: nil, proxy: nil,
      timeout: 1)
    await waitUntil { service.state == .failed }

    guard case .failed(let message) = service.status else {
      return XCTFail("Expected an explicit initial publish failure")
    }
    XCTAssertTrue(message.contains("simulated publish failure"))
    XCTAssertNil(factory.transport(at: 1))
  }

  func testSessionServiceStopsAfterTheConfiguredReconnectAttemptLimit() async {
    let factory = FakeMQTTTransportFactory(failReconnectConnections: true)
    let service = MQTTSessionService(
      transportFactory: { prepared, _ in factory.make(for: prepared) },
      keychainSecretLookup: { _, _, _ in nil })
    let reconnect = MQTTReconnectConfiguration(
      maximumAttempts: 1, initialDelaySeconds: 1, maximumDelaySeconds: 1)

    service.start(
      request: Self.makeRequest(topic: "biu/reconnect-limit", reconnect: reconnect),
      environment: nil, environmentName: "", manifest: nil, workspaceRoot: nil, proxy: nil,
      timeout: 1)
    await waitUntil { service.state == .subscribed }
    guard let firstTransport = factory.transport(at: 0) else {
      return XCTFail("The first transport was not created")
    }

    firstTransport.emit(.status(.closed))
    await waitUntil { service.state == .failed }
    guard case .failed(let message) = service.status else {
      return XCTFail("Expected the session to report the reconnect failure")
    }
    XCTAssertTrue(message.contains("simulated reconnect failure"))
    guard let reconnectTransport = factory.transport(at: 1) else {
      return XCTFail("The reconnect transport was not created")
    }
    XCTAssertEqual(reconnectTransport.disconnectCount, 1)
    XCTAssertNil(factory.transport(at: 2))
  }

  private static func makeRequest(
    topic: String, reconnect: MQTTReconnectConfiguration? = nil,
    assertions: [Assertion] = [], publish: MQTTPublishConfiguration? = nil
  ) -> RequestDocument {
    RequestDocument(
      name: "MQTT test", protocolName: "mqtt", url: "mqtt://broker.example:1883",
      assertions: assertions,
      mqtt: MQTTRequestConfiguration(
        clientID: "test-client",
        subscriptions: [MQTTSubscription(topicFilter: topic)], publish: publish,
        reconnect: reconnect))
  }

  private func waitUntil(
    _ condition: @escaping @MainActor () -> Bool,
    file: StaticString = #filePath,
    line: UInt = #line
  ) async {
    for _ in 0..<500 {
      if condition() { return }
      try? await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTFail("Timed out waiting for MQTT session state", file: file, line: line)
  }
}

private final class FakeMQTTTransportFactory: @unchecked Sendable {
  private let lock = NSLock()
  private let maximumEvents: Int
  private let maximumBytes: Int
  private let connectWaitsForCancellation: Bool
  private let failReconnectConnections: Bool
  private let failFirstPublishOnTransportIndex: Int?
  private let includeProtocolDetails: Bool
  private let protocolDetailValue: String
  private var transports: [FakeMQTTTransport] = []

  init(
    maximumEvents: Int = 1_000, maximumBytes: Int = 5 * 1024 * 1024,
    connectWaitsForCancellation: Bool = false, includeProtocolDetails: Bool = false,
    protocolDetailValue: String = "accepted", failReconnectConnections: Bool = false,
    failFirstPublishOnTransportIndex: Int? = nil
  ) {
    self.maximumEvents = maximumEvents
    self.maximumBytes = maximumBytes
    self.connectWaitsForCancellation = connectWaitsForCancellation
    self.failReconnectConnections = failReconnectConnections
    self.failFirstPublishOnTransportIndex = failFirstPublishOnTransportIndex
    self.includeProtocolDetails = includeProtocolDetails
    self.protocolDetailValue = protocolDetailValue
  }

  func make(for prepared: PreparedMQTTRequest) -> any MQTTSessionTransport {
    lock.lock()
    let transportIndex = transports.count
    let shouldFailConnect = failReconnectConnections && transportIndex > 0
    lock.unlock()
    let transport = FakeMQTTTransport(
      subscriptionResults: prepared.subscriptions.map {
        MQTTSubscriptionResult(
          topicFilter: $0.topicFilter, requestedQoS: $0.qos,
          reasonCode: UInt8($0.qos.rawValue),
          properties: includeProtocolDetails
            ? [
              MQTTPropertyDetail(name: "Reason string", value: protocolDetailValue),
              MQTTPropertyDetail(name: "User property", value: "<redacted>", isSensitive: true),
            ]
            : [])
      }, maximumEvents: maximumEvents, maximumBytes: maximumBytes,
      connectWaitsForCancellation: connectWaitsForCancellation,
      failConnect: shouldFailConnect,
      failFirstPublish: transportIndex == failFirstPublishOnTransportIndex,
      connectionDetails: MQTTConnectionDetails(
        reasonCode: 0, sessionPresent: false,
        properties: includeProtocolDetails
          ? [
            MQTTPropertyDetail(name: "Receive maximum", value: protocolDetailValue),
            MQTTPropertyDetail(name: "Authentication data", value: "<redacted>", isSensitive: true),
          ]
          : []))
    lock.lock()
    transports.append(transport)
    lock.unlock()
    return transport
  }

  func transport(at index: Int) -> FakeMQTTTransport? {
    lock.lock()
    defer { lock.unlock() }
    guard transports.indices.contains(index) else { return nil }
    return transports[index]
  }
}

private final class FakeMQTTTransport: MQTTSessionTransport, @unchecked Sendable {
  let events: MQTTEventStream
  private let subscriptionResults: [MQTTSubscriptionResult]
  private let connectWaitsForCancellation: Bool
  private let failConnect: Bool
  private var failNextPublish: Bool
  private let connectionDetails: MQTTConnectionDetails
  private let lock = NSLock()
  private var _disconnectCount = 0
  private var _publishedMessages: [PreparedMQTTPublish] = []

  var droppedEventCount: Int { events.droppedCount }
  var disconnectCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return _disconnectCount
  }
  var publishedMessages: [PreparedMQTTPublish] {
    lock.lock()
    defer { lock.unlock() }
    return _publishedMessages
  }

  init(
    subscriptionResults: [MQTTSubscriptionResult], maximumEvents: Int, maximumBytes: Int,
    connectWaitsForCancellation: Bool, failConnect: Bool, failFirstPublish: Bool,
    connectionDetails: MQTTConnectionDetails
  ) {
    self.subscriptionResults = subscriptionResults
    self.connectWaitsForCancellation = connectWaitsForCancellation
    self.failConnect = failConnect
    failNextPublish = failFirstPublish
    self.connectionDetails = connectionDetails
    events = MQTTEventStream(maximumEvents: maximumEvents, maximumBytes: maximumBytes)
  }

  func connect() async throws -> MQTTConnectionDetails {
    if failConnect {
      throw BiuError.transport("simulated reconnect failure")
    }
    if connectWaitsForCancellation {
      try await Task.sleep(nanoseconds: 60_000_000_000)
      return connectionDetails
    }
    events.send(.status(.opening))
    events.send(.status(.opened))
    return connectionDetails
  }

  func subscribe() async throws -> [MQTTSubscriptionResult] {
    subscriptionResults
  }

  func publish(_ message: PreparedMQTTPublish) async throws -> MQTTPublishDetails? {
    let shouldFail = lock.withLock { () -> Bool in
      if failNextPublish {
        failNextPublish = false
        return true
      }
      _publishedMessages.append(message)
      return false
    }
    if shouldFail {
      throw BiuError.transport("simulated publish failure")
    }
    return message.qos == .atMostOnce ? nil : MQTTPublishDetails(reasonCode: 0)
  }

  func disconnect() async {
    lock.withLock {
      _disconnectCount += 1
    }
    events.send(.status(.closing))
    events.send(.status(.closed))
  }

  func emit(_ event: MQTTTransportEvent) {
    events.send(event)
  }
}
