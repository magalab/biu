import BiuCore
import MQTT
import Network
import XCTest

@testable import BiuCoreMQTT

final class MQTTClientSessionTests: XCTestCase {
  func testReasonCodesExposePacketKindStandardNameAndUnknownValue() {
    let accepted = MQTTReasonCode(kind: .connection, rawValue: 0)
    XCTAssertEqual(accepted.name, "Connection accepted")
    XCTAssertTrue(accepted.isSuccess)
    XCTAssertEqual(accepted.displayValue, "Connection accepted (0)")

    let rejected = MQTTReasonCode(kind: .subscription, rawValue: 0x87)
    XCTAssertEqual(rejected.name, "Not authorized")
    XCTAssertFalse(rejected.isSuccess)

    let unknown = MQTTReasonCode(kind: .publish, rawValue: 0xFE)
    XCTAssertEqual(unknown.name, "Unknown reason (0xFE)")
    XCTAssertFalse(unknown.isSuccess)
  }

  func testPropertyDetailsCarryRedactionMetadataWithoutSensitiveValues() {
    let details = MQTTPropertyDetail(
      name: "User property", value: "<redacted>", isSensitive: true)
    XCTAssertEqual(details.name, "User property")
    XCTAssertEqual(details.value, "<redacted>")
    XCTAssertTrue(details.isSensitive)
    XCTAssertFalse(details.id.uuidString.isEmpty)
  }

  func testAdapterPropertyProjectionRedactsSensitiveConnackValues() {
    let properties: Properties = [
      .receiveMaximum(20),
      .reasonString("broker accepted the connection"),
      .authenticationData(Data("secret-auth-data".utf8)),
      .userProperty("secret-key", "secret-value"),
    ]
    let details = MQTTClientSession.propertyDetails(properties.connack())

    XCTAssertTrue(details.contains { $0.name == "Receive maximum" && $0.value == "20" })
    XCTAssertTrue(
      details.contains {
        $0.name == "Authentication data" && $0.value == "<redacted>" && $0.isSensitive
      })
    XCTAssertTrue(
      details.contains {
        $0.name == "User property" && $0.value == "<redacted>" && $0.isSensitive
      })
    XCTAssertFalse(
      details.contains { $0.value == "secret-auth-data" || $0.value == "secret-value" })
  }

  func testAdapterMapsServerDisconnectReasonToStructuredDetails() {
    let details = MQTTClientSession.disconnectDetails(
      for: .serverClose(.sessionTakenOver))
    XCTAssertEqual(details.source, .server)
    XCTAssertEqual(details.reason?.kind, .disconnect)
    XCTAssertEqual(details.reason?.rawValue, 0x8E)
  }

  func testAdapterMapsTransportDisconnectSources() {
    XCTAssertEqual(MQTTClientSession.disconnectDetails(for: .pingTimeout).source, .timeout)
    XCTAssertEqual(MQTTClientSession.disconnectDetails(for: .unsatisfied).source, .network)
    XCTAssertEqual(
      MQTTClientSession.disconnectDetails(for: .networkError(.posix(.ECONNRESET))).source,
      .network)
    XCTAssertEqual(
      MQTTClientSession.disconnectDetails(
        for: .otherError(
          NSError(domain: "test", code: 1)
        )
      ).source,
      .error)
    XCTAssertEqual(
      MQTTClientSession.disconnectDetails(for: .mqttError(.timeout)).source,
      .timeout)
  }

  func testSubscriptionResultsUseUniqueIDsForDuplicateFilters() {
    let first = MQTTSubscriptionResult(
      topicFilter: "biu/events", requestedQoS: .atLeastOnce, reasonCode: 1)
    let second = MQTTSubscriptionResult(
      topicFilter: "biu/events", requestedQoS: .atLeastOnce, reasonCode: 1)

    XCTAssertNotEqual(first.id, second.id)
  }

  func testDisconnectDetailsCanBeDeliveredAsAnEvent() async {
    let stream = MQTTEventStream()
    let details = MQTTDisconnectDetails(source: .server, reasonCode: 0x8E)
    stream.send(.disconnect(details))
    stream.finish()

    var iterator = stream.makeAsyncIterator()
    guard case .disconnect(let eventDetails) = await iterator.next() else {
      return XCTFail("Expected a structured disconnect event")
    }
    XCTAssertEqual(eventDetails.source, .server)
    XCTAssertEqual(eventDetails.reason?.name, "Session taken over")
  }

  func testEventStreamEnforcesPayloadByteBudget() async {
    let stream = MQTTEventStream(maximumEvents: 1_000, maximumBytes: 10)
    stream.send(
      .message(
        BiuCore.MQTTMessage(direction: .incoming, payload: Data(repeating: 1, count: 6))))
    stream.send(
      .message(
        BiuCore.MQTTMessage(direction: .incoming, payload: Data(repeating: 2, count: 6))))

    XCTAssertEqual(stream.droppedCount, 1)
    var iterator = stream.makeAsyncIterator()
    let event = await iterator.next()
    guard case .message(let message) = event else {
      return XCTFail("Expected the newest message to remain in the stream")
    }
    XCTAssertEqual(message.payload, Data(repeating: 2, count: 6))

    stream.finish()
  }

  func testEventStreamDropsOversizedPayloadBeforeQueueing() async {
    let stream = MQTTEventStream(maximumEvents: 10, maximumBytes: 10)
    stream.send(
      .message(
        BiuCore.MQTTMessage(direction: .incoming, payload: Data(repeating: 1, count: 11))))

    XCTAssertEqual(stream.droppedCount, 1)
    stream.finish()
    var iterator = stream.makeAsyncIterator()
    let event = await iterator.next()
    XCTAssertNil(event)
  }

  func testEventStreamFinishesIdempotentlyForSingleConsumer() async {
    let stream = MQTTEventStream()
    stream.send(.status(.opened))
    stream.finish()
    stream.finish()

    var iterator = stream.makeAsyncIterator()
    let firstEvent = await iterator.next()
    let secondEvent = await iterator.next()
    let thirdEvent = await iterator.next()
    XCTAssertNotNil(firstEvent)
    XCTAssertNil(secondEvent)
    XCTAssertNil(thirdEvent)
  }

  func testAllEndpointTransportsCanBeConstructedWithoutDisablingTrust() throws {
    let request = PreparedMQTTRequest(
      endpoint: URL(string: "mqtt://localhost:1883")!,
      protocolVersion: .v311,
      clientID: "test-client",
      keepAliveSeconds: 60,
      cleanSession: true,
      username: nil,
      password: nil,
      subscriptions: [PreparedMQTTSubscription(topicFilter: "events/#", qos: .atMostOnce)],
      publish: nil)
    _ = try MQTTClientSession(prepared: request, timeout: 1)

    let secureRequest = PreparedMQTTRequest(
      endpoint: URL(string: "mqtts://localhost:8883")!,
      protocolVersion: .v5,
      clientID: "test-client",
      keepAliveSeconds: 60,
      cleanSession: true,
      username: nil,
      password: nil,
      subscriptions: [],
      publish: PreparedMQTTPublish(
        topic: "events/test", payload: Data("hello".utf8), qos: .atMostOnce, retain: false))
    _ = try MQTTClientSession(prepared: secureRequest, timeout: 1)

    for (endpoint, protocolVersion, tlsOptions) in [
      (URL(string: "mqtt+ws://localhost:8083/mqtt")!, MQTTProtocolVersion.v311, nil),
      (
        URL(string: "mqtt+wss://localhost:8084/mqtt")!, MQTTProtocolVersion.v5,
        TLSOptions.trustAll()
      ),
      (URL(string: "mqtt+quic://localhost:14567")!, MQTTProtocolVersion.v5, nil),
    ] as [(URL, MQTTProtocolVersion, TLSOptions?)] {
      let request = PreparedMQTTRequest(
        endpoint: endpoint,
        protocolVersion: protocolVersion,
        clientID: "test-client",
        keepAliveSeconds: 60,
        cleanSession: true,
        username: nil,
        password: nil,
        subscriptions: [],
        publish: nil)
      _ = try MQTTClientSession(prepared: request, timeout: 1, tlsOptions: tlsOptions)
    }

    let customTrustRequest = PreparedMQTTRequest(
      endpoint: URL(string: "mqtt+wss://localhost:8084/mqtt")!,
      protocolVersion: .v5,
      clientID: "test-client",
      keepAliveSeconds: 60,
      cleanSession: true,
      username: nil,
      password: nil,
      subscriptions: [],
      publish: nil,
      tls: PreparedMQTTTLSConfiguration(serverName: "localhost"))
    _ = try MQTTClientSession(prepared: customTrustRequest, timeout: 1)

    let invalidCertificateRequest = PreparedMQTTRequest(
      endpoint: URL(string: "mqtt+wss://localhost:8084/mqtt")!,
      protocolVersion: .v5,
      clientID: "test-client",
      keepAliveSeconds: 60,
      cleanSession: true,
      username: nil,
      password: nil,
      subscriptions: [],
      publish: nil,
      tls: PreparedMQTTTLSConfiguration(caCertificate: Data([1, 2, 3])))
    XCTAssertThrowsError(try MQTTClientSession(prepared: invalidCertificateRequest, timeout: 1))
  }

  func testRequestPreparerResolvesAutomaticProtocolBeforeSessionConstruction() throws {
    let configuration = MQTTRequestConfiguration(
      protocolVersion: .automatic,
      subscriptions: [MQTTSubscription(topicFilter: "events/#")], publish: nil)
    let endpoints: [(String, MQTTProtocolVersion)] = [
      ("mqtt://localhost:1883", .v311),
      ("mqtts://localhost:8883", .v311),
      ("mqtt+ws://localhost:8083/mqtt", .v311),
      ("mqtt+wss://localhost:8084/mqtt", .v311),
      ("mqtt+quic://localhost:14567", .v5),
    ]

    for (endpoint, expectedVersion) in endpoints {
      let request = RequestDocument(
        name: "Automatic", protocolName: "mqtt", url: endpoint, mqtt: configuration)
      let prepared = try RequestPreparer().prepareMQTT(request)
      XCTAssertEqual(prepared.protocolVersion, expectedVersion)
      _ = try MQTTClientSession(prepared: prepared, timeout: 1)
    }
  }

  func testZeroKeepAliveIsRejectedByTheEMQXAdapter() {
    let request = PreparedMQTTRequest(
      endpoint: URL(string: "mqtt://localhost:1883")!,
      protocolVersion: .v311,
      clientID: "test-client",
      keepAliveSeconds: 0,
      cleanSession: true,
      username: nil,
      password: nil,
      subscriptions: [],
      publish: nil)
    XCTAssertThrowsError(try MQTTClientSession(prepared: request))
  }

  func testExpectedClientCloseIncludesSwiftMQTTWrappedReason() {
    XCTAssertTrue(MQTTClientSession.isExpectedClientClose(.clientClose(.normal)))
    XCTAssertTrue(
      MQTTClientSession.isExpectedClientClose(.mqttError(.clientClose(.normal))))
    XCTAssertFalse(
      MQTTClientSession.isExpectedClientClose(.mqttError(.serverClose(.normal))))
  }
}
