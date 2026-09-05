import XCTest

@testable import BiuCore

final class MQTTModelsTests: XCTestCase {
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
        retain: true))
    let request = RequestDocument(
      name: "Telemetry", protocolName: "mqtt", url: "mqtts://broker.example.test:8883",
      mqtt: configuration)

    try WorkspaceStore().writeRequest(request, to: url)
    let loaded = try WorkspaceStore().loadRequest(from: url)

    XCTAssertEqual(loaded.requestProtocol, .mqtt)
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
  }

  func testPrepareMQTTResolvesSessionExpiryAndLastWill() throws {
    let configuration = MQTTRequestConfiguration(
      protocolVersion: .v5,
      cleanSession: true,
      sessionExpirySeconds: 120,
      subscriptions: [],
      publish: nil,
      will: MQTTWillConfiguration(
        topic: "devices/{{device}}/status", payload: "{{secret:will}}", retain: true))

    let prepared = try configuration.prepared(
      endpoint: "mqtt://broker.example.test:1883",
      requestVariables: ["device": "one"],
      secretLookup: { name in name == "will" ? "offline" : nil })

    XCTAssertEqual(prepared.sessionExpirySeconds, 120)
    XCTAssertEqual(prepared.will?.topic, "devices/one/status")
    XCTAssertEqual(prepared.will?.payload, Data("offline".utf8))
    XCTAssertTrue(prepared.will?.isSensitive == true)
    XCTAssertTrue(prepared.will?.retain == true)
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
