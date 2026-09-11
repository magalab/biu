import XCTest

@testable import BiuCore

final class WorkspaceTests: XCTestCase {
  func testRequestRoundTrip() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("request.toml")
    let request = RequestDocument(
      name: "Ping", method: .post, url: "https://example.com/ping",
      headers: [HeaderField(name: "Accept", value: "application/json")],
      assertions: [Assertion(target: "status", operatorName: "equals", value: "200")])
    try WorkspaceStore().writeRequest(request, to: url)
    let loaded = try WorkspaceStore().loadRequest(from: url)
    XCTAssertEqual(loaded.id, request.id)
    XCTAssertEqual(loaded.headers.first?.name, "Accept")
    XCTAssertEqual(loaded.assertions.first?.value, "200")
  }

  func testRenderedRequestIsStableAndCanBeRedactedForComparison() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("request.toml")
    let request = RequestDocument(
      name: "Safe comparison", method: .post,
      url: "https://example.com/items?token=secret-token",
      queryParameters: [QueryParameter(name: "token", value: "secret-token")],
      headers: [HeaderField(name: "Authorization", value: "Bearer secret-token")],
      auth: AuthDefinition(kind: "bearer", token: "secret-token"),
      body: .json(#"{"token":"secret-token"}"#), variables: ["token": "secret-token"])
    let store = WorkspaceStore()

    try store.writeRequest(request, to: url)
    let loaded = try store.loadRequest(from: url)

    XCTAssertEqual(store.renderRequest(request), store.renderRequest(loaded))
    let safe = store.renderRequest(request, redacted: true)
    XCTAssertFalse(safe.contains("secret-token"))
    XCTAssertEqual(safe, store.renderRequest(loaded, redacted: true))
  }

  func testRedactedMQTTConfigurationMasksSecretReferences() {
    let request = RequestDocument(
      name: "MQTT", protocolName: "mqtt", url: "mqtt://broker.example.test:1883",
      mqtt: MQTTRequestConfiguration(
        protocolVersion: .v5,
        clientID: "client-{{secret:client_id}}",
        sessionExpirySeconds: 120,
        subscriptions: [MQTTSubscription(topicFilter: "devices/{{secret:device_id}}/events")],
        publish: MQTTPublishConfiguration(topic: "devices/{{secret:device_id}}/commands"),
        will: MQTTWillConfiguration(
          topic: "devices/{{secret:device_id}}/status", payload: "offline", retain: true),
        tls: MQTTTLSConfiguration(
          serverName: "broker.example.test", caCertificate: "{{secret:mqtt_ca}}")))

    let rendered = WorkspaceStore().renderRequest(request, redacted: true)

    XCTAssertFalse(rendered.contains("{{secret:"))
    XCTAssertTrue(rendered.contains("session_expiry_seconds = 120"))
    XCTAssertTrue(rendered.contains("[mqtt.will]"))
    XCTAssertTrue(rendered.contains("[mqtt.tls]"))
    XCTAssertTrue(rendered.contains("ca_certificate = \"<redacted>\""))
    XCTAssertTrue(rendered.contains("<redacted>"))
  }

  func testMQTTTLSConfigurationRoundTripPreservesKeychainReferences() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("secure-mqtt.toml")
    let configuration = MQTTRequestConfiguration(
      protocolVersion: .v5,
      subscriptions: [MQTTSubscription(topicFilter: "events/#")],
      publish: nil,
      tls: MQTTTLSConfiguration(
        serverName: "broker.example.test", caCertificate: "{{secret:mqtt-ca}}",
        clientIdentity: "{{secret:mqtt-identity}}",
        clientIdentityPassword: "{{secret:mqtt-password}}"),
      reconnect: MQTTReconnectConfiguration(
        maximumAttempts: 4, initialDelaySeconds: 2, maximumDelaySeconds: 5,
        queuePublishesWhileReconnecting: true, maximumQueuedPublishes: 7))
    let request = RequestDocument(
      name: "Secure MQTT", protocolName: "mqtt", url: "mqtt+wss://broker.example.test/mqtt",
      mqtt: configuration)

    try WorkspaceStore().writeRequest(request, to: url)
    let loaded = try WorkspaceStore().loadRequest(from: url)
    XCTAssertEqual(loaded.mqtt, configuration)
    XCTAssertTrue(
      WorkspaceStore().renderRequest(request).contains("[mqtt.reconnect]"))
  }

  func testMQTTReconnectConfigurationRejectsInvalidScalarTypes() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("invalid-mqtt.toml")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let request = RequestDocument(
      name: "Invalid MQTT", protocolName: "mqtt", url: "mqtt://broker.example.test:1883",
      mqtt: MQTTRequestConfiguration(
        subscriptions: [MQTTSubscription(topicFilter: "events/#")], publish: nil,
        reconnect: MQTTReconnectConfiguration()))
    let store = WorkspaceStore()

    for replacement in [
      ("maximum_attempts = 3", "maximum_attempts = \"abc\""),
      (
        "queue_publishes_while_reconnecting = false", "queue_publishes_while_reconnecting = \"yes\""
      ),
    ] {
      let rendered = store.renderRequest(request).replacingOccurrences(
        of: replacement.0, with: replacement.1)
      try Data(rendered.utf8).write(to: url, options: .atomic)

      XCTAssertThrowsError(try store.loadRequest(from: url)) { error in
        XCTAssertEqual(
          (error as? BiuError)?.localizedDescription,
          "Invalid MQTT reconnect configuration")
      }
    }
  }

  func testMQTTRequestWithoutOptionalR5TablesRemainsReadable() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("legacy-mqtt.toml")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let request = RequestDocument(
      name: "Legacy MQTT", protocolName: "mqtt", url: "mqtt://broker.example.test:1883",
      mqtt: MQTTRequestConfiguration(
        protocolVersion: .v5, subscriptions: [MQTTSubscription(topicFilter: "events/#")],
        publish: nil))

    let store = WorkspaceStore()
    try Data(store.renderRequest(request).utf8).write(to: url, options: .atomic)
    let loaded = try store.loadRequest(from: url)

    XCTAssertEqual(loaded.mqtt, request.mqtt)
    XCTAssertNil(loaded.mqtt?.tls)
    XCTAssertNil(loaded.mqtt?.reconnect)
  }

  func testSSERequestRoundTripPreservesProtocol() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("events.toml")
    let request = RequestDocument(
      name: "Events", protocolName: "sse", method: .get, url: "https://example.com/events")

    try WorkspaceStore().writeRequest(request, to: url)
    let loaded = try WorkspaceStore().loadRequest(from: url)

    XCTAssertEqual(loaded.protocolName, "sse")
    XCTAssertEqual(loaded.requestProtocol, .sse)
  }

  func testWebSocketRequestRoundTripPreservesProtocol() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("socket.toml")
    let request = RequestDocument(
      name: "Chat", protocolName: "websocket", method: .get, url: "wss://example.com/socket",
      webSocketSubprotocols: ["chat", "superchat"])

    try WorkspaceStore().writeRequest(request, to: url)
    let loaded = try WorkspaceStore().loadRequest(from: url)

    XCTAssertEqual(loaded.protocolName, "websocket")
    XCTAssertEqual(loaded.requestProtocol, .websocket)
    XCTAssertEqual(loaded.webSocketSubprotocols, ["chat", "superchat"])
  }

  func testGRPCRequestRoundTripPreservesSchemaAndMetadata() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("greeter.toml")
    let configuration = GRPCRequestConfiguration(
      endpoint: "https://grpc.example.test:443",
      protoFiles: ["proto/hello,world.proto"],
      importPaths: ["proto/imports,shared", "vendor/protos"],
      service: "demo.Greeter",
      method: "SayHello",
      requestJSON: "{\n  \"path\": \"C:\\\\tmp\\\\proto\",\n  \"message\": \"line\\nnext\"\n}",
      deadlineMilliseconds: 2500,
      metadata: [
        GRPCMetadataField(name: "authorization", value: "{{secret:token}}"),
        GRPCMetadataField(name: "trace-bin", value: "AQI=", isBinary: true),
      ],
      callType: .unary,
      schemaFingerprint: "fingerprint",
      tls: GRPCTLSConfiguration(caCertificatePath: "certificates/company-root.pem"))
    let request = RequestDocument(
      name: "Greeter", protocolName: "grpc", url: configuration.endpoint,
      grpc: configuration)
    let store = WorkspaceStore()

    try store.writeRequest(request, to: url)
    let loaded = try store.loadRequest(from: url)

    XCTAssertEqual(loaded.requestProtocol, .grpc)
    XCTAssertEqual(loaded.grpc, configuration)
    let redacted = store.renderRequest(request, redacted: true)
    XCTAssertFalse(redacted.contains("{{secret:token}}"))
    XCTAssertFalse(redacted.contains("AQI="))
    XCTAssertTrue(redacted.contains("<redacted>"))
    XCTAssertTrue(
      store.renderRequest(request).contains(
        "ca_certificate_path = \"certificates/company-root.pem\""))
  }

  func testGRPCTLSRoundTripAndRedactionPreserveCAPath() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("tls.toml")
    let configuration = GRPCRequestConfiguration(
      endpoint: "https://grpc.example.test:443",
      protoFiles: ["proto/hello.proto"],
      service: "demo.Greeter",
      method: "SayHello",
      tls: GRPCTLSConfiguration(caCertificatePath: "certificates/{{secret:ca_path}}"))
    let request = RequestDocument(
      name: "TLS", protocolName: "grpc", url: configuration.endpoint, grpc: configuration)
    let store = WorkspaceStore()

    try store.writeRequest(request, to: url)
    let loaded = try store.loadRequest(from: url)

    XCTAssertEqual(loaded.grpc?.tls, configuration.tls)
    let redacted = store.renderRequest(request, redacted: true)
    XCTAssertFalse(redacted.contains("{{secret:ca_path}}"))
    XCTAssertTrue(redacted.contains("ca_certificate_path = \"certificates/<redacted>\""))
  }

  func testUnknownRequestProtocolIsRejectedWhenLoading() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("future.toml")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let text = """
      id = "00000000-0000-7000-8000-000000000001"
      name = "Future"
      protocol = "future"
      method = "GET"
      url = "https://example.com"
      """
    try Data(text.utf8).write(to: url)

    XCTAssertThrowsError(try WorkspaceStore().loadRequest(from: url)) { error in
      XCTAssertTrue(String(describing: error).contains("Unsupported request protocol"))
    }
  }

  func testRequestRoundTripPreservesVariablesAndMultipartBody() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("upload.toml")
    let request = RequestDocument(
      name: "Upload", method: .post, url: "{{base_url}}/upload",
      body: .multipart([
        MultipartPart(name: "title", value: "{{title}}"),
        MultipartPart(
          name: "file", filePath: "fixtures/photo.png", contentType: "image/png"),
      ]), variables: ["title": "demo"])

    try WorkspaceStore().writeRequest(request, to: url)
    let loaded = try WorkspaceStore().loadRequest(from: url)

    XCTAssertEqual(loaded.variables, request.variables)
    XCTAssertEqual(loaded.body, request.body)
  }

  func testRequestRoundTripQuotesNonBareVariableKeys() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("variables.toml")
    let request = RequestDocument(
      name: "Variables", url: "https://example.com",
      variables: ["needs space": "one", "quote\"key": "two"])

    try WorkspaceStore().writeRequest(request, to: url)

    XCTAssertEqual(try WorkspaceStore().loadRequest(from: url).variables, request.variables)
  }

  func testRequestRoundTripPreservesMultilineJSONBody() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("json.toml")
    let body = "{\n  \"name\": \"Biu\",\n  \"enabled\": true\n}"
    let request = RequestDocument(
      name: "JSON", method: .post, url: "https://example.com", body: .json(body))

    try WorkspaceStore().writeRequest(request, to: url)

    XCTAssertEqual(try WorkspaceStore().loadRequest(from: url).body, .json(body))
  }

  func testRequestRoundTripPreservesQueryMetadataAndOrderedFormFields() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("form.toml")
    let request = RequestDocument(
      name: "Form", method: .post, url: "https://example.com/search?tag=one",
      queryParameters: [
        QueryParameter(name: "tag", value: "one", description: "first tag"),
        QueryParameter(name: "tag", value: "two", enabled: false),
      ],
      headers: [HeaderField(name: "X-Disabled", value: "yes", enabled: false)],
      body: .form([
        FormField(name: "tag", value: "one"),
        FormField(name: "tag", value: "two"),
      ]))

    try WorkspaceStore().writeRequest(request, to: url)
    let loaded = try WorkspaceStore().loadRequest(from: url)

    XCTAssertEqual(loaded.queryParameters, request.queryParameters)
    XCTAssertEqual(loaded.headers, request.headers)
    XCTAssertEqual(loaded.body, request.body)
  }

  func testWorkspaceSettingsRoundTrip() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let settings = WorkspaceSettings(proxyHost: "127.0.0.1", proxyPort: 8080)

    try WorkspaceStore().writeSettings(settings, to: root)

    XCTAssertEqual(try WorkspaceStore().loadSettings(from: root), settings)
  }

  func testEnvironmentCanBeCreatedAndRoundTripped() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try WorkspaceStore().createWorkspace(at: root, name: "Environment Test")

    let environmentURL = try WorkspaceStore().createEnvironment(in: root, name: "dev")
    let environment = Environment(
      name: "dev", values: ["base_url": "https://dev.example.com", "token": "{{secret:dev_token}}"])
    try WorkspaceStore().writeEnvironment(environment, to: environmentURL)

    XCTAssertEqual(
      try WorkspaceStore().loadEnvironment(from: environmentURL), environment)

    try WorkspaceStore().deleteEnvironment(in: root, name: "dev")
    XCTAssertFalse(FileManager.default.fileExists(atPath: environmentURL.path))
  }

  func testRecoveryCopyPreservesExternalContent() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let requestURL = root.appendingPathComponent("request.toml")
    let original = "name = \"theirs\"\n"
    let recovery = try WorkspaceStore().writeRecoveryCopy(content: original, for: requestURL)

    XCTAssertTrue(recovery.lastPathComponent.contains("recovery"))
    XCTAssertEqual(try String(contentsOf: recovery, encoding: .utf8), original)
  }
}
