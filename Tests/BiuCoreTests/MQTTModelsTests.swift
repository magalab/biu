import XCTest

@testable import BiuCore

final class MQTTModelsTests: XCTestCase {
  func testMQTTEndpointTransportsExposeSchemesPortsAndSecurity() {
    XCTAssertEqual(MQTTEndpointTransport(scheme: "MQTT+WSS"), .secureWebSocket)
    XCTAssertEqual(MQTTEndpointTransport.webSocket.defaultPort, 8083)
    XCTAssertEqual(MQTTEndpointTransport.secureWebSocket.defaultPort, 8084)
    XCTAssertEqual(MQTTEndpointTransport.quic.defaultPort, 14567)
    XCTAssertTrue(MQTTEndpointTransport.webSocket.usesWebSocket)
    XCTAssertTrue(MQTTEndpointTransport.secureWebSocket.usesTLS)
    XCTAssertTrue(MQTTEndpointTransport.quic.usesTLS)
    XCTAssertFalse(MQTTEndpointTransport.quic.usesWebSocket)
    XCTAssertFalse(MQTTEndpointTransport.tcp.usesWebSocket)
    XCTAssertEqual(MQTTEndpointTransport(scheme: "MQTT+QUIC"), .quic)
    XCTAssertNil(MQTTEndpointTransport(scheme: "http"))
  }

  func testMQTTProtocolVersionMetadata() {
    XCTAssertEqual(MQTTProtocolVersion.wireVersions, [.v311, .v5])
    XCTAssertEqual(MQTTProtocolVersion.automatic.displayName, "Automatic (MQTT 5.0 for QUIC)")
    XCTAssertEqual(MQTTProtocolVersion.v311.displayName, "MQTT 3.1.1")
    XCTAssertEqual(MQTTProtocolVersion.v5.displayName, "MQTT 5.0")
  }

  func testMQTTWebSocketEndpointValidationAcceptsDefaultAndCustomPaths() throws {
    let configuration = MQTTRequestConfiguration(
      subscriptions: [MQTTSubscription(topicFilter: "events/#")], publish: nil)
    try configuration.validate(endpoint: "mqtt+ws://localhost")
    try configuration.validate(endpoint: "mqtt+wss://localhost:9443/mqtt/v5")
    try configuration.validate(endpoint: "mqtt+quic://localhost")
  }

  func testAutomaticMQTTVersionUsesV5OnlyForQUIC() throws {
    let configuration = MQTTRequestConfiguration(
      subscriptions: [MQTTSubscription(topicFilter: "events/#")], publish: nil)

    XCTAssertEqual(configuration.protocolVersion, .automatic)
    let endpoints: [(String, MQTTProtocolVersion)] = [
      ("mqtt://localhost", .v311),
      ("mqtts://localhost", .v311),
      ("mqtt+ws://localhost", .v311),
      ("mqtt+wss://localhost", .v311),
      ("mqtt+quic://localhost", .v5),
    ]
    for (endpoint, expectedVersion) in endpoints {
      XCTAssertEqual(configuration.effectiveProtocolVersion(for: endpoint), expectedVersion)
      let prepared = try configuration.prepared(endpoint: endpoint)
      XCTAssertEqual(prepared.protocolVersion, expectedVersion)
    }

    let explicitV311 = MQTTRequestConfiguration(
      protocolVersion: .v311,
      subscriptions: [MQTTSubscription(topicFilter: "events/#")], publish: nil)
    let explicitQuic = try explicitV311.prepared(endpoint: "mqtt+quic://localhost")
    XCTAssertEqual(explicitQuic.protocolVersion, .v311)
  }

  func testMQTTValidationRejectsPathsOnTCPAndTLSEndpoints() {
    let configuration = MQTTRequestConfiguration(subscriptions: [], publish: nil)
    for endpoint in ["mqtt://localhost/mqtt", "mqtts://localhost:8883/mqtt"] {
      XCTAssertThrowsError(try configuration.validate(endpoint: endpoint)) { error in
        XCTAssertEqual(
          (error as? BiuError)?.localizedDescription,
          "MQTT TCP/TLS endpoints cannot contain a path; use an MQTT WebSocket endpoint for paths"
        )
      }
    }
  }

  func testMQTTTLSConfigurationUsesSecretReferencesAndPreparesKeychainData() throws {
    let caCertificate = Data([1, 2, 3]).base64EncodedString()
    let clientIdentity = Data([4, 5, 6]).base64EncodedString()
    let configuration = MQTTRequestConfiguration(
      subscriptions: [MQTTSubscription(topicFilter: "events/#")], publish: nil,
      tls: MQTTTLSConfiguration(
        serverName: "broker.example.test", caCertificate: "{{secret:mqtt-ca}}",
        clientIdentity: "{{secret:mqtt-identity}}",
        clientIdentityPassword: "{{secret:mqtt-identity-password}}"))

    let prepared = try configuration.prepared(
      endpoint: "mqtt+wss://broker.example.test:8443/mqtt",
      secretLookup: { name in
        [
          "mqtt-ca": caCertificate,
          "mqtt-identity": clientIdentity,
          "mqtt-identity-password": "password",
        ][name]
      })

    XCTAssertEqual(prepared.tls?.serverName, "broker.example.test")
    XCTAssertEqual(prepared.tls?.caCertificate, Data([1, 2, 3]))
    XCTAssertEqual(prepared.tls?.clientIdentity, Data([4, 5, 6]))
    XCTAssertEqual(prepared.tls?.clientIdentityPassword, "password")

    let quicPrepared = try configuration.prepared(
      endpoint: "mqtt+quic://broker.example.test",
      secretLookup: { name in
        [
          "mqtt-ca": caCertificate,
          "mqtt-identity": clientIdentity,
          "mqtt-identity-password": "password",
        ][name]
      })
    XCTAssertEqual(quicPrepared.tls?.serverName, "broker.example.test")
  }

  func testMQTTTLSConfigurationRejectsInlineMaterialAndInsecureEndpoints() {
    let inline = MQTTRequestConfiguration(
      subscriptions: [MQTTSubscription(topicFilter: "events/#")], publish: nil,
      tls: MQTTTLSConfiguration(caCertificate: "AQID"))
    XCTAssertThrowsError(try inline.validate(endpoint: "mqtt+wss://localhost/mqtt"))

    let insecure = MQTTRequestConfiguration(
      subscriptions: [MQTTSubscription(topicFilter: "events/#")], publish: nil,
      tls: MQTTTLSConfiguration(caCertificate: "{{secret:mqtt-ca}}"))
    XCTAssertThrowsError(try insecure.validate(endpoint: "mqtt+ws://localhost/mqtt"))

    let secure = MQTTRequestConfiguration(
      subscriptions: [MQTTSubscription(topicFilter: "events/#")], publish: nil,
      tls: MQTTTLSConfiguration(caCertificate: "{{secret:mqtt-ca}}"))
    XCTAssertNoThrow(try secure.validate(endpoint: "mqtt+quic://localhost"))
  }

  func testMQTTReconnectConfigurationUsesBoundedExponentialBackoff() {
    let configuration = MQTTReconnectConfiguration(
      maximumAttempts: 4, initialDelaySeconds: 2, maximumDelaySeconds: 5,
      queuePublishesWhileReconnecting: true, maximumQueuedPublishes: 7)

    XCTAssertEqual(configuration.delay(for: 1), 2)
    XCTAssertEqual(configuration.delay(for: 2), 4)
    XCTAssertEqual(configuration.delay(for: 3), 5)
    XCTAssertEqual(configuration.delay(for: 0), 2)

    for invalid in [
      MQTTReconnectConfiguration(maximumAttempts: 0),
      MQTTReconnectConfiguration(initialDelaySeconds: 0),
      MQTTReconnectConfiguration(initialDelaySeconds: 10, maximumDelaySeconds: 5),
      MQTTReconnectConfiguration(maximumQueuedPublishes: 101),
    ] {
      XCTAssertThrowsError(
        try MQTTRequestConfiguration(
          subscriptions: [MQTTSubscription(topicFilter: "events/#")], publish: nil,
          reconnect: invalid
        ).validate(endpoint: "mqtt://localhost:1883"))
    }
  }

  func testMQTTRequestRoundTripPreservesConnectionAndMessages() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("telemetry.toml")
    let configuration = MQTTRequestConfiguration(
      protocolVersion: .v5,
      clientID: "biu-telemetry",
      keepAliveSeconds: 30,
      cleanSession: true,
      sessionExpirySeconds: 300,
      username: "{{mqtt_user}}",
      password: "{{secret:mqtt_password}}",
      subscriptions: [
        MQTTSubscription(topicFilter: "devices/+/events", qos: .atLeastOnce),
        MQTTSubscription(topicFilter: "devices/#", qos: .atMostOnce, enabled: false),
      ],
      publish: MQTTPublishConfiguration(
        topic: "devices/one/commands", payload: "AQI=", payloadEncoding: .base64,
        qos: .exactlyOnce, retain: true),
      will: MQTTWillConfiguration(
        topic: "devices/one/status", payload: "b2ZmbGluZQ==", payloadEncoding: .base64,
        retain: true),
      reconnect: MQTTReconnectConfiguration(
        maximumAttempts: 4, initialDelaySeconds: 2, maximumDelaySeconds: 5,
        queuePublishesWhileReconnecting: true, maximumQueuedPublishes: 7))
    let request = RequestDocument(
      name: "Telemetry", protocolName: "mqtt", url: "mqtts://broker.example.test:8883",
      mqtt: configuration)

    try WorkspaceStore().writeRequest(request, to: url)
    let loaded = try WorkspaceStore().loadRequest(from: url)

    XCTAssertEqual(loaded.requestProtocol, .mqtt)
    XCTAssertEqual(loaded.mqtt, configuration)
  }

  func testMQTTAutomaticProtocolVersionRoundTripsThroughWorkspace() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("automatic.toml")
    let configuration = MQTTRequestConfiguration(
      protocolVersion: .automatic,
      subscriptions: [MQTTSubscription(topicFilter: "events/#")], publish: nil)
    let request = RequestDocument(
      name: "Automatic", protocolName: "mqtt", url: "mqtt+quic://broker.example.test",
      mqtt: configuration)

    try WorkspaceStore().writeRequest(request, to: url)
    let loaded = try WorkspaceStore().loadRequest(from: url)

    XCTAssertEqual(loaded.mqtt, configuration)
  }

  func testMQTTValidationRejectsUnsupportedSessionExpiryCombinations() {
    XCTAssertThrowsError(
      try MQTTRequestConfiguration(
        protocolVersion: .v311, sessionExpirySeconds: 60, subscriptions: [], publish: nil
      ).validate(endpoint: "mqtt://localhost:1883")
    )
    XCTAssertThrowsError(
      try MQTTRequestConfiguration(
        protocolVersion: .v5, cleanSession: false, sessionExpirySeconds: 60,
        subscriptions: [], publish: nil
      ).validate(endpoint: "mqtt://localhost:1883")
    )

    let automatic = MQTTRequestConfiguration(
      protocolVersion: .automatic, sessionExpirySeconds: 60,
      subscriptions: [MQTTSubscription(topicFilter: "events/#")], publish: nil)
    for endpoint in [
      "mqtt://localhost:1883",
      "mqtts://localhost:8883",
      "mqtt+ws://localhost:8083/mqtt",
      "mqtt+wss://localhost:8084/mqtt",
    ] {
      XCTAssertThrowsError(try automatic.validate(endpoint: endpoint))
    }
    XCTAssertNoThrow(try automatic.validate(endpoint: "mqtt+quic://localhost:14567"))
  }

  func testPrepareMQTTResolvesSessionExpiryAndLastWill() throws {
    let reconnect = MQTTReconnectConfiguration(maximumAttempts: 4)
    let configuration = MQTTRequestConfiguration(
      protocolVersion: .v5,
      cleanSession: true,
      sessionExpirySeconds: 120,
      subscriptions: [],
      publish: nil,
      will: MQTTWillConfiguration(
        topic: "devices/{{device}}/status", payload: "{{secret:will}}", retain: true),
      reconnect: reconnect)

    let prepared = try configuration.prepared(
      endpoint: "mqtt://broker.example.test:1883",
      requestVariables: ["device": "one"],
      secretLookup: { name in name == "will" ? "offline" : nil })

    XCTAssertEqual(prepared.sessionExpirySeconds, 120)
    XCTAssertEqual(prepared.will?.topic, "devices/one/status")
    XCTAssertEqual(prepared.will?.payload, Data("offline".utf8))
    XCTAssertTrue(prepared.will?.isSensitive == true)
    XCTAssertTrue(prepared.will?.retain == true)
    XCTAssertEqual(prepared.reconnect, reconnect)
  }

  func testMQTTValidationRejectsInvalidLastWillPayload() {
    XCTAssertThrowsError(
      try MQTTRequestConfiguration(
        subscriptions: [], publish: nil,
        will: MQTTWillConfiguration(payload: "not-base64", payloadEncoding: .base64)
      ).validate(endpoint: "mqtt://localhost:1883")
    ) { error in
      XCTAssertEqual(
        (error as? BiuError)?.localizedDescription,
        "MQTT Last Will payload is not valid Base64")
    }
  }

  func testPrepareMQTTResolvesVariablesAndDecodesPayload() throws {
    let request = RequestDocument(
      name: "Publish", protocolName: "mqtt", url: "mqtt://{{host}}:1883",
      variables: ["host": "broker.example.test", "topic": "devices/one/commands"],
      mqtt: MQTTRequestConfiguration(
        clientID: "client-{{host}}",
        username: "{{mqtt_user}}",
        password: "{{secret:mqtt_password}}",
        subscriptions: [MQTTSubscription(topicFilter: "devices/+/events")],
        publish: MQTTPublishConfiguration(
          topic: "{{topic}}", payload: "AQI=", payloadEncoding: .base64)))

    let prepared = try RequestPreparer().prepareMQTT(
      request,
      environment: Environment(name: "dev", values: ["mqtt_user": "alice"]),
      secretLookup: { name in name == "mqtt_password" ? "password" : nil })

    XCTAssertEqual(prepared.endpoint.absoluteString, "mqtt://broker.example.test:1883")
    XCTAssertEqual(prepared.clientID, "client-broker.example.test")
    XCTAssertEqual(prepared.username, "alice")
    XCTAssertEqual(prepared.password, "password")
    XCTAssertEqual(prepared.subscriptions.first?.topicFilter, "devices/+/events")
    XCTAssertEqual(prepared.publish?.topic, "devices/one/commands")
    XCTAssertEqual(prepared.publish?.payload, Data([1, 2]))
  }

  func testPrepareMQTTMarksBase64SecretPayloadSensitive() throws {
    let configuration = MQTTRequestConfiguration(
      subscriptions: [],
      publish: MQTTPublishConfiguration(
        payload: "{{secret:mqtt_payload}}", payloadEncoding: .base64))

    let prepared = try configuration.prepared(
      endpoint: "mqtt://broker.example.test:1883",
      secretLookup: { name in name == "mqtt_payload" ? "c2VjcmV0" : nil })

    XCTAssertTrue(prepared.publish?.isSensitive == true)
    XCTAssertEqual(prepared.publish?.payload, Data("secret".utf8))
  }

  func testMQTTValidationRejectsInvalidWildcardsAndMissingActions() {
    XCTAssertThrowsError(
      try MQTTRequestConfiguration(
        subscriptions: [MQTTSubscription(topicFilter: "devices/#/events")], publish: nil
      )
      .validate(endpoint: "mqtt://localhost:1883"))
    XCTAssertThrowsError(
      try MQTTRequestConfiguration(subscriptions: [], publish: nil)
        .validate(endpoint: "mqtt://localhost:1883"))
  }

  func testMQTTValidationRejectsSubscriptionFilterWithBoundaryWhitespace() {
    for filter in [" events/#", "events/# ", "\nevents/#\t"] {
      XCTAssertThrowsError(
        try MQTTRequestConfiguration(
          subscriptions: [MQTTSubscription(topicFilter: filter)], publish: nil
        ).validate(endpoint: "mqtt://localhost:1883")
      ) { error in
        XCTAssertEqual(
          (error as? BiuError)?.localizedDescription,
          "MQTT subscription filter cannot start or end with whitespace")
      }
    }
  }

  func testMQTTPreparationRejectsBoundaryWhitespaceAfterVariableResolution() {
    let request = RequestDocument(
      name: "Whitespace filter", protocolName: "mqtt", url: "mqtt://localhost:1883",
      variables: ["filter": "events/# "],
      mqtt: MQTTRequestConfiguration(
        subscriptions: [MQTTSubscription(topicFilter: "{{filter}}")], publish: nil))

    XCTAssertThrowsError(try RequestPreparer().prepareMQTT(request)) { error in
      XCTAssertEqual(
        (error as? BiuError)?.localizedDescription,
        "MQTT subscription filter cannot start or end with whitespace")
    }
  }

  func testMQTTValidationRejectsZeroKeepAlive() {
    XCTAssertThrowsError(
      try MQTTRequestConfiguration(
        keepAliveSeconds: 0, subscriptions: [], publish: nil
      ).validate(endpoint: "mqtt://localhost:1883")
    ) { error in
      XCTAssertEqual(
        (error as? BiuError)?.localizedDescription,
        "MQTT keep-alive must be between 1 and 65535 seconds")
    }
  }

  func testMQTTValidationRejectsNULInClientID() {
    XCTAssertThrowsError(
      try MQTTRequestConfiguration(
        clientID: "client\0id", subscriptions: [], publish: nil
      ).validate(endpoint: "mqtt://localhost:1883")
    ) { error in
      XCTAssertEqual(
        (error as? BiuError)?.localizedDescription,
        "MQTT client ID must contain 1–65535 UTF-8 bytes")
    }
  }

  func testMQTTPreparationRejectsStructuredQueryParameters() {
    let request = RequestDocument(
      name: "Invalid query", protocolName: "mqtt", url: "mqtt://localhost:1883",
      queryParameters: [QueryParameter(name: "token", value: "value")],
      mqtt: MQTTRequestConfiguration(subscriptions: [], publish: nil))

    XCTAssertThrowsError(try RequestPreparer().prepareMQTT(request)) { error in
      XCTAssertEqual(
        (error as? BiuError)?.localizedDescription,
        "MQTT requests cannot contain query parameters")
    }
  }
}
