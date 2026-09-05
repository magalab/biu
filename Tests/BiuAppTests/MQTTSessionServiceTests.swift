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

  private static func makeRequest(topic: String) -> RequestDocument {
    RequestDocument(
      name: "MQTT test", protocolName: "mqtt", url: "mqtt://broker.example:1883",
      mqtt: MQTTRequestConfiguration(
        clientID: "test-client",
        subscriptions: [MQTTSubscription(topicFilter: topic)], publish: nil))
  }

  private func waitUntil(
    _ condition: @escaping @MainActor () -> Bool,
    file: StaticString = #filePath,
    line: UInt = #line
  ) async {
    for _ in 0..<100 {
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
  private let includeProtocolDetails: Bool
  private let protocolDetailValue: String
  private var transports: [FakeMQTTTransport] = []

  init(
    maximumEvents: Int = 1_000, maximumBytes: Int = 5 * 1024 * 1024,
    connectWaitsForCancellation: Bool = false, includeProtocolDetails: Bool = false,
    protocolDetailValue: String = "accepted"
  ) {
    self.maximumEvents = maximumEvents
    self.maximumBytes = maximumBytes
    self.connectWaitsForCancellation = connectWaitsForCancellation
    self.includeProtocolDetails = includeProtocolDetails
    self.protocolDetailValue = protocolDetailValue
  }

  func make(for prepared: PreparedMQTTRequest) -> any MQTTSessionTransport {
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
    connectWaitsForCancellation: Bool, connectionDetails: MQTTConnectionDetails
  ) {
    self.subscriptionResults = subscriptionResults
    self.connectWaitsForCancellation = connectWaitsForCancellation
    self.connectionDetails = connectionDetails
    events = MQTTEventStream(maximumEvents: maximumEvents, maximumBytes: maximumBytes)
  }

  func connect() async throws -> MQTTConnectionDetails {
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
    lock.withLock {
      _publishedMessages.append(message)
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
