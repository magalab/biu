import XCTest

@testable import BiuCore

final class DomainTests: XCTestCase {
  func testVariableResolutionUsesRequestThenEnvironment() throws {
    let resolver = VariableResolver()
    let value = try resolver.resolve(
      "{{local}}/{{base}}", scopes: [["local": "users"], ["base": "https://example.com"]])
    XCTAssertEqual(value, "users/https://example.com")
  }

  func testMissingVariableReportsName() {
    XCTAssertThrowsError(try VariableResolver().resolve("{{missing}}", scopes: [[:]])) { error in
      XCTAssertTrue(String(describing: error).contains("missing"))
    }
  }

  func testCyclicVariableReportsChainWithoutRecursingForever() {
    XCTAssertThrowsError(
      try VariableResolver().resolve(
        "{{a}}", scopes: [["a": "{{b}}", "b": "{{a}}"]])
    ) { error in
      guard case .cyclicVariable(let chain) = error as? BiuError else {
        XCTFail("Expected a cyclic variable error, got \(error)")
        return
      }
      XCTAssertEqual(chain, ["a", "b", "a"])
    }
  }

  func testErrorsExposeSharedCategoriesAndInvalidJSONIsRejected() throws {
    XCTAssertEqual(BiuError.missingVariable("token", chain: ["token"]).category, .variable)
    XCTAssertEqual(BiuError.storage("database").category, .storage)

    XCTAssertThrowsError(
      try RequestPreparer().prepare(
        RequestDocument(
          name: "Invalid JSON", method: .post, url: "https://example.com", body: .json("{bad")))
    ) { error in
      XCTAssertEqual((error as? BiuError)?.category, .validation)
    }
  }

  func testRequestPreparerValidatesHeaderTokenAndContentTypeCaseInsensitively() throws {
    let request = RequestDocument(
      name: "Headers", method: .post, url: "https://example.com",
      headers: [HeaderField(name: "content-type", value: "application/custom")],
      body: .json("{}"))

    let prepared = try RequestPreparer().prepare(request)

    XCTAssertEqual(prepared.headers.count, 2)
    XCTAssertEqual(prepared.headers["content-type"], "application/custom")
    XCTAssertEqual(prepared.headers["Accept"], RequestHeaderDefaults.acceptValue)
    XCTAssertThrowsError(
      try RequestPreparer().prepare(
        RequestDocument(
          name: "Invalid header", url: "https://example.com",
          headers: [HeaderField(name: "invalid header", value: "value")])))
  }

  func testHTTPPreparationUsesFixedAcceptHeader() throws {
    let request = RequestDocument(
      name: "Accept", url: "https://example.com",
      headers: [HeaderField(name: "accept", value: "application/json")])

    let prepared = try RequestPreparer().prepare(request)

    XCTAssertEqual(prepared.headers["Accept"], RequestHeaderDefaults.acceptValue)
    XCTAssertNil(prepared.headers["accept"])
  }

  func testHTTPGetPreparationDoesNotIncludeRequestBody() throws {
    let request = RequestDocument(
      name: "GET body", method: .get, url: "https://example.com", body: .json("{\"stale\":true}"))

    let prepared = try RequestPreparer().prepare(request)

    XCTAssertNil(prepared.body)
    XCTAssertNil(prepared.contentType)
  }

  func testBearerAuthOverridesAuthorizationHeaderCaseInsensitively() throws {
    let request = RequestDocument(
      name: "Bearer", url: "https://example.com",
      headers: [HeaderField(name: "authorization", value: "manual")],
      auth: AuthDefinition(kind: "bearer", token: "generated"))

    let prepared = try RequestPreparer().prepare(request)
    let authorizationHeaders = prepared.headers.filter {
      $0.key.caseInsensitiveCompare("authorization") == .orderedSame
    }

    XCTAssertEqual(authorizationHeaders.count, 1)
    XCTAssertEqual(prepared.headers["Authorization"], "Bearer generated")
  }

  func testAPIKeyAuthOverridesHeaderCaseInsensitively() throws {
    let request = RequestDocument(
      name: "API key", url: "https://example.com",
      headers: [HeaderField(name: "x-api-key", value: "manual")],
      auth: AuthDefinition(kind: "api-key", key: "X-API-Key", value: "generated"))

    let prepared = try RequestPreparer().prepare(request)
    let apiKeyHeaders = prepared.headers.filter {
      $0.key.caseInsensitiveCompare("x-api-key") == .orderedSame
    }

    XCTAssertEqual(apiKeyHeaders.count, 1)
    XCTAssertEqual(prepared.headers["X-API-Key"], "generated")
  }

  func testSSERequestPreparationRejectsNonHTTPURLSchemes() {
    let request = RequestDocument(
      name: "Invalid SSE", protocolName: "sse", method: .get,
      url: "ws://example.com/events")

    XCTAssertThrowsError(try RequestPreparer().prepareSSE(request))
  }

  func testUnknownRequestProtocolIsNotSilentlyMappedToHTTP() {
    let request = RequestDocument(
      name: "Future", protocolName: "future", url: "https://example.com")

    XCTAssertNil(request.requestProtocol)
  }

  func testGRPCPreparationResolvesEndpointAndMetadataSecrets() throws {
    let request = RequestDocument(
      name: "Greeter", protocolName: "grpc", url: "http://unused",
      grpc: GRPCRequestConfiguration(
        endpoint: "https://{{host}}:443",
        requestJSON: "{\"name\":\"{{name}}\"}",
        deadlineMilliseconds: 5000,
        metadata: [GRPCMetadataField(name: "authorization", value: "Bearer {{secret:token}}")]))

    let prepared = try RequestPreparer().prepareGRPC(
      request,
      environment: Environment(
        name: "dev", values: ["host": "grpc.example.test", "name": "Biu"]),
      secretLookup: { name in name == "token" ? "secret-value" : nil })

    XCTAssertEqual(prepared.endpoint.absoluteString, "https://grpc.example.test:443")
    XCTAssertEqual(prepared.requestJSON, "{\"name\":\"Biu\"}")
    XCTAssertEqual(prepared.metadata.first?.value, "Bearer secret-value")
    XCTAssertEqual(prepared.deadlineMilliseconds, 5000)
  }

  func testGRPCPreparationResolvesCustomCAPathAndRequiresHTTPS() throws {
    let request = RequestDocument(
      name: "Secure Greeter", protocolName: "grpc", url: "http://unused",
      grpc: GRPCRequestConfiguration(
        endpoint: "https://grpc.example.test:443",
        tls: GRPCTLSConfiguration(caCertificatePath: "certs/{{ca_file}}")))

    let prepared = try RequestPreparer().prepareGRPC(
      request, environment: Environment(name: "dev", values: ["ca_file": "root.pem"]))
    XCTAssertEqual(prepared.tls?.caCertificatePath, "certs/root.pem")

    let insecureRequest = RequestDocument(
      name: "Insecure custom CA", protocolName: "grpc", url: "http://unused",
      grpc: GRPCRequestConfiguration(
        endpoint: "http://grpc.example.test:80",
        tls: GRPCTLSConfiguration(caCertificatePath: "root.pem")))
    XCTAssertThrowsError(try RequestPreparer().prepareGRPC(insecureRequest))
  }

  func testGRPCPreparationKeepsEmptyCustomCATLSStateForEditing() throws {
    let request = RequestDocument(
      name: "Pending custom CA", protocolName: "grpc", url: "http://unused",
      grpc: GRPCRequestConfiguration(
        endpoint: "https://grpc.example.test:443", tls: GRPCTLSConfiguration()))

    let prepared = try RequestPreparer().prepareGRPC(request)

    XCTAssertNotNil(prepared.tls)
    XCTAssertNil(prepared.tls?.caCertificatePath)
    XCTAssertThrowsError(try request.grpc!.validate())
  }

  func testGRPCPreparationUsesMetadataAndRPCIdentity() throws {
    let request = RequestDocument(
      name: "Greeter", protocolName: "grpc", url: "http://unused",
      grpc: GRPCRequestConfiguration(
        endpoint: "https://grpc.example.test:443",
        service: "{{service}}", method: "{{method}}",
        metadata: [
          GRPCMetadataField(name: "x-request-id", value: "{{request}}"),
          GRPCMetadataField(name: "x-trace-id", value: "{{trace}}"),
        ]))

    let prepared = try RequestPreparer().prepareGRPC(
      request,
      environment: Environment(
        name: "dev",
        values: [
          "trace": "trace-123", "request": "request-456", "service": "demo.Greeter",
          "method": "SayHello",
        ]),
      secretLookup: { name in name == "token" ? "secret-value" : nil })

    XCTAssertEqual(prepared.service, "demo.Greeter")
    XCTAssertEqual(prepared.method, "SayHello")
    XCTAssertEqual(
      prepared.metadata.map { "\($0.name)=\($0.value)" },
      [
        "x-request-id=request-456",
        "x-trace-id=trace-123",
      ])
  }

  func testGRPCPreparationRejectsTopLevelHTTPHeaders() {
    let request = RequestDocument(
      name: "HTTP headers on gRPC", protocolName: "grpc", url: "http://localhost:50051",
      headers: [HeaderField(name: "x-trace-id", value: "trace-123")],
      grpc: GRPCRequestConfiguration(endpoint: "http://localhost:50051"))

    XCTAssertThrowsError(try RequestPreparer().prepareGRPC(request))
  }

  func testGRPCMetadataValidationRejectsTransportOwnedNames() {
    for name in ["host", "content-type", "connection", "te", "transfer-encoding", "upgrade"] {
      XCTAssertThrowsError(
        try GRPCRequestConfiguration.validateMetadataName(name),
        "Expected \(name) to be rejected as transport-owned metadata")
    }
    XCTAssertNoThrow(try GRPCRequestConfiguration.validateMetadataName("authorization"))
  }

  func testGRPCPreparationRejectsTransportOwnedMetadata() {
    let request = RequestDocument(
      name: "Reserved metadata", protocolName: "grpc", url: "http://localhost:50051",
      grpc: GRPCRequestConfiguration(
        endpoint: "http://localhost:50051",
        metadata: [GRPCMetadataField(name: "content-type", value: "application/grpc")]))

    XCTAssertThrowsError(try RequestPreparer().prepareGRPC(request))
  }

  func testStreamingPreparationUsesExplicitHeadersInsteadOfAuthDefinition() throws {
    let auth = AuthDefinition(kind: "bearer", token: "should-not-be-used")
    let sseRequest = RequestDocument(
      name: "Events", protocolName: "sse", url: "https://example.com/events",
      headers: [HeaderField(name: "Authorization", value: "manual")], auth: auth)
    let ssePrepared = try RequestPreparer().prepareSSE(sseRequest)

    XCTAssertEqual(ssePrepared.headers["Authorization"], "manual")
    XCTAssertEqual(ssePrepared.headers["Accept"], "text/event-stream")

    let webSocketRequest = RequestDocument(
      name: "Socket", protocolName: "websocket", url: "wss://example.com/socket",
      headers: [HeaderField(name: "Authorization", value: "manual")], auth: auth)
    let webSocketPrepared = try RequestPreparer().prepareWebSocket(webSocketRequest)

    XCTAssertEqual(webSocketPrepared.headers["Authorization"], "manual")
  }

  func testGRPCSnapshotCapturesRPCIdentityAndSchemaFingerprint() throws {
    let request = RequestDocument(
      name: "Greeter", protocolName: "grpc", method: .post, url: "http://localhost:50051",
      grpc: GRPCRequestConfiguration(
        endpoint: "http://localhost:50051", service: "demo.Greeter", method: "SayHello",
        schemaFingerprint: "schema-fingerprint"))

    let snapshot = try SnapshotFactory().make(for: request, environment: "dev")

    XCTAssertEqual(snapshot.protocolName, "grpc")
    XCTAssertEqual(snapshot.rpcService, "demo.Greeter")
    XCTAssertEqual(snapshot.rpcMethod, "SayHello")
    XCTAssertEqual(snapshot.schemaFingerprint, "schema-fingerprint")
    XCTAssertEqual(snapshot.method, .get)
  }

  func testSSEEventIDsAreRedactedForDisplayAndHistory() {
    let event = SSEEvent(event: "message", data: "hello", id: "cursor-secret")
    XCTAssertEqual(event.idForDisplay, "<redacted>")

    let metadata = SSESessionMetadata(lastEventID: "cursor-secret")
    XCTAssertTrue(metadata.historySummary.contains("last_event_id=<redacted>"))
    XCTAssertFalse(metadata.historySummary.contains("cursor-secret"))
  }

  func testWebSocketOpaqueMetadataIsRedactedForHistory() {
    let metadata = WebSocketSessionMetadata(
      closeReason: "close-token", negotiatedSubprotocol: "Bearer secret-token")

    XCTAssertTrue(metadata.historySummary.contains("close_reason=<redacted>"))
    XCTAssertTrue(metadata.historySummary.contains("subprotocol=<redacted>"))
    XCTAssertFalse(metadata.historySummary.contains("close-token"))
    XCTAssertFalse(metadata.historySummary.contains("secret-token"))
  }

  func testGeneratedIDsUseUUIDv7VersionBits() {
    let id = BiuID.uuidv7()
    let text = id.uuidString.split(separator: "-")
    XCTAssertEqual(text[2].first, "7")
    XCTAssertTrue(["8", "9", "a", "b"].contains(text[3].first?.lowercased()))
  }

  func testAssertionsEvaluateStatusHeaderAndJSONPointer() {
    let assertions = [
      Assertion(target: "status", operatorName: "equals", value: "200"),
      Assertion(target: "header", path: "Content-Type", operatorName: "contains", value: "json"),
      Assertion(target: "json", path: "/id", operatorName: "equals", value: "42"),
    ]
    let result = AssertionEvaluator().evaluate(
      assertions,
      statusCode: 200,
      headers: ["content-type": "application/json"],
      body: Data(#"{"id":42}"#.utf8))
    XCTAssertEqual(result.count, 3)
    XCTAssertTrue(result.allSatisfy(\.passed))
  }

  func testTruncatedJSONBodyCannotSatisfyAssertion() {
    let result = AssertionEvaluator().evaluate(
      [Assertion(target: "json", path: "/id", operatorName: "exists", value: "")],
      statusCode: 200, headers: [:], body: Data(#"{"id":42}"#.utf8), bodyIsTruncated: true)

    XCTAssertFalse(result[0].passed)
    XCTAssertTrue(result[0].message.contains("truncated"))
  }

  func testAssertionEvaluationCanBeRedactedBeforePresentation() {
    let result = AssertionEvaluator().evaluate(
      [Assertion(target: "json", path: "/token", operatorName: "equals", value: "expected")],
      statusCode: 200,
      headers: [:],
      body: Data(#"{"token":"secret-value"}"#.utf8))

    let redacted = result[0].redacted(using: Redactor(), secrets: ["secret-value"])

    XCTAssertFalse(redacted.passed)
    XCTAssertFalse(redacted.message.contains("secret-value"))
    XCTAssertTrue(redacted.message.contains("<redacted>"))
  }

  func testMQTTAssertionsEvaluateMessageFieldsAndJSONPayloads() {
    let message = MQTTMessage(
      direction: .incoming,
      topic: "biu/events",
      payload: Data(#"{"ok":true}"#.utf8),
      qos: .atLeastOnce,
      retain: true)
    let assertions = [
      Assertion(target: "topic", operatorName: "contains", value: "events"),
      Assertion(target: "payload", operatorName: "contains", value: "true"),
      Assertion(target: "json", path: "/ok", operatorName: "equals", value: "true"),
      Assertion(target: "qos", operatorName: "equals", value: "1"),
      Assertion(target: "retain", operatorName: "equals", value: "true"),
    ]

    let evaluations = AssertionEvaluator().evaluateMQTT(assertions, message: message)

    XCTAssertEqual(evaluations.count, assertions.count)
    XCTAssertTrue(evaluations.allSatisfy(\.passed))
  }

  func testRequestPreparerUsesRuntimeOverrideAndWorkspaceFileBase() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("payload".utf8).write(to: root.appendingPathComponent("upload.txt"))
    let request = RequestDocument(
      name: "Upload", method: .post, url: "{{base}}/upload",
      body: .multipart([MultipartPart(name: "file", filePath: "upload.txt")]))

    let prepared = try RequestPreparer().prepare(
      request, environment: Environment(name: "dev", values: ["base": "https://dev.example"]),
      runtimeOverrides: ["base": "https://override.example"], fileBaseURL: root)

    XCTAssertEqual(prepared.url.absoluteString, "https://override.example/upload")
    XCTAssertTrue(String(decoding: prepared.body ?? Data(), as: UTF8.self).contains("payload"))
  }

  func testRequestPreparerResolvesVariablesInsideQueryParameters() throws {
    let request = RequestDocument(
      name: "Templated query", url: "https://example.com/search?name={{name}}",
      queryParameters: [QueryParameter(name: "name", value: "{{name}}")],
      variables: ["name": "luna"])

    let prepared = try RequestPreparer().prepare(request)

    XCTAssertEqual(prepared.url.query, "name=luna")
  }

  func testRequestPreparerUsesIndependentQueryParameters() throws {
    let request = RequestDocument(
      name: "Independent query", url: "https://example.com/search",
      queryParameters: [
        QueryParameter(name: "name", value: "{{name}}"),
        QueryParameter(name: "disabled", value: "yes", enabled: false),
      ], variables: ["name": "luna"])

    let prepared = try RequestPreparer().prepare(request)

    XCTAssertEqual(prepared.url.query, "name=luna")
  }

  func testFormBodyUsesFormEncodingForReservedCharacters() throws {
    let request = RequestDocument(
      name: "Form", method: .post, url: "https://example.com",
      body: .form([
        FormField(name: "message", value: "hello world"),
        FormField(name: "tag", value: "a&b=c"),
        FormField(name: "message", value: "second", enabled: true),
        FormField(name: "ignored", value: "no", enabled: false),
      ]))

    let prepared = try RequestPreparer().prepare(request)

    XCTAssertEqual(
      String(decoding: prepared.body ?? Data(), as: UTF8.self),
      "message=hello+world&tag=a%26b%3Dc&message=second")
    XCTAssertEqual(prepared.headers["Content-Type"], "application/x-www-form-urlencoded")
  }

  func testAPIKeyCanBePlacedInHeaderOrQuery() throws {
    let headerRequest = RequestDocument(
      name: "Header key", url: "https://example.com",
      auth: AuthDefinition(
        kind: "api-key", key: "X-Api-Key", value: "{{secret:key}}", location: "header"))
    let headerPrepared = try RequestPreparer().prepare(
      headerRequest, secretLookup: { _ in "secret-value" })
    XCTAssertEqual(headerPrepared.headers["X-Api-Key"], "secret-value")
    XCTAssertFalse(headerPrepared.url.absoluteString.contains("secret-value"))

    let queryRequest = RequestDocument(
      name: "Query key", url: "https://example.com",
      auth: AuthDefinition(
        kind: "api-key", key: "api_key", value: "{{secret:key}}", location: "query"))
    let queryPrepared = try RequestPreparer().prepare(
      queryRequest, secretLookup: { _ in "secret-value" })
    XCTAssertEqual(queryPrepared.url.query, "api_key=secret-value")
    XCTAssertNil(queryPrepared.headers["api_key"])
  }

  func testDisabledAuthDoesNotModifyPreparedRequest() throws {
    let request = RequestDocument(
      name: "Disabled auth", url: "https://example.com",
      auth: AuthDefinition(kind: "bearer", token: "secret", enabled: false))

    let prepared = try RequestPreparer().prepare(request)

    XCTAssertNil(prepared.headers["Authorization"])
    XCTAssertEqual(prepared.url.absoluteString, "https://example.com")
  }

  func testSecretValuesAreCollectedAndRedacted() {
    let collector = SecretValueCollector()
    XCTAssertEqual(collector.lookup("token", using: { _ in "super-secret" }), "super-secret")
    XCTAssertEqual(collector.lookup("token", using: { _ in "super-secret" }), "super-secret")

    XCTAssertEqual(
      Redactor().redact("Authorization: super-secret", secrets: collector.values),
      "Authorization: <redacted>")
  }

  func testURLRedactionPreservesURLStructure() throws {
    let redacted = Redactor().redactURL(
      "https://example.com/abcdef?next=abc&token=abc", secrets: ["abc"])
    let components = try XCTUnwrap(URLComponents(string: redacted))

    XCTAssertEqual(components.host, "example.com")
    XCTAssertEqual(components.path, "/<redacted>def")
    XCTAssertEqual(components.queryItems?[0].value, "<redacted>")
    XCTAssertEqual(components.queryItems?[1].value, "<redacted>")
    XCTAssertFalse(redacted.contains("abc"))
  }

  func testURLRedactionMasksSecretsInHost() throws {
    let redacted = Redactor().redactURL(
      "mqtt://broker-secret.example:1883", secrets: ["broker-secret"])
    let components = try XCTUnwrap(URLComponents(string: redacted))

    XCTAssertEqual(components.host, "redacted.example")
    XCTAssertFalse(redacted.contains("broker-secret"))
  }

  func testSnapshotContainsSafeResolvedRequestMetadata() throws {
    let request = RequestDocument(
      name: "Snapshot", method: .post, url: "https://example.com?token={{secret:token}}",
      headers: [HeaderField(name: "Authorization", value: "{{secret:token}}")],
      body: .json("{}"))
    let prepared = try RequestPreparer().prepare(
      request, secretLookup: { _ in "super-secret" })
    let snapshot = try SnapshotFactory().make(
      for: request,
      preparedRequest: prepared,
      environment: Environment(name: "dev", values: ["base": "https://example.com"]),
      environmentName: "dev",
      secretValues: ["super-secret"],
      cookieNames: ["session"],
      transport: SnapshotTransportSettings(timeout: 12, proxyHost: "127.0.0.1", proxyPort: 8080))

    XCTAssertEqual(snapshot.environment, "dev")
    XCTAssertEqual(snapshot.cookieNames, ["session"])
    XCTAssertEqual(snapshot.transport.timeout, 12)
    XCTAssertEqual(snapshot.resolvedRequest?.bodyByteCount, 2)
    XCTAssertEqual(snapshot.resolvedRequest?.headers["Authorization"], "<redacted>")
    XCTAssertFalse(snapshot.resolvedRequest?.url.contains("super-secret") == true)
    XCTAssertFalse(snapshot.resolvedRequest?.url.contains("{{secret:") == true)
    XCTAssertFalse(snapshot.url.contains("super-secret"))
    XCTAssertFalse(snapshot.url.contains("token=plain-secret"))
  }

  func testMQTTSnapshotContainsOnlyRedactedMetadata() throws {
    let request = RequestDocument(
      name: "MQTT snapshot",
      protocolName: "mqtt",
      url: "mqtt://{{secret:broker}}:1883",
      mqtt: MQTTRequestConfiguration(
        protocolVersion: .v5,
        clientID: "{{secret:client_id}}",
        sessionExpirySeconds: 300,
        subscriptions: [
          MQTTSubscription(topicFilter: "devices/{{secret:device_id}}/events")
        ],
        publish: MQTTPublishConfiguration(
          topic: "devices/{{secret:device_id}}/commands",
          payload: "{{secret:mqtt_payload}}", payloadEncoding: .base64),
        will: MQTTWillConfiguration(
          topic: "devices/{{secret:device_id}}/status", payload: "{{secret:will_payload}}")))
    let secrets = [
      "broker-secret", "client-secret", "device-secret", "c2VjcmV0", "will-secret",
    ]
    let prepared = try RequestPreparer().prepareMQTT(
      request,
      secretLookup: { name in
        [
          "broker": "broker-secret",
          "client_id": "client-secret",
          "device_id": "device-secret",
          "mqtt_payload": "c2VjcmV0",
          "will_payload": "will-secret",
        ][name]
      })
    let snapshot = try SnapshotFactory().make(
      for: request, preparedMQTTRequest: prepared, secretValues: secrets)

    let encoded = try JSONEncoder().encode(snapshot)
    let serialized = String(decoding: encoded, as: UTF8.self)
    XCTAssertFalse(serialized.contains("broker-secret"))
    XCTAssertFalse(serialized.contains("client-secret"))
    XCTAssertFalse(serialized.contains("device-secret"))
    XCTAssertFalse(serialized.contains("c2VjcmV0"))
    XCTAssertEqual(snapshot.mqtt?.publishPayloadByteCount, 6)
    XCTAssertNotNil(snapshot.mqtt?.publishPayloadSHA256)
    XCTAssertEqual(snapshot.mqtt?.cleanSession, true)
    XCTAssertEqual(snapshot.mqtt?.sessionExpirySeconds, 300)
    XCTAssertEqual(snapshot.mqtt?.willTopic, "devices/<redacted>/status")
    XCTAssertEqual(snapshot.mqtt?.willPayloadByteCount, 11)
    XCTAssertNotNil(snapshot.mqtt?.willPayloadSHA256)
  }

  func testJSONBuilderRoundTripsScalarObjectAndNestedValues() {
    let builder = JSONBodyBuilder()
    let items = builder.parse(#"{"active":true,"name":"Biu","count":2,"empty":null}"#)

    XCTAssertNotNil(items)
    XCTAssertEqual(builder.render(items ?? [])?.contains("\"active\" : true"), true)
    let nested = builder.parse(#"{"nested":{"id":1}}"#)
    XCTAssertEqual(nested?.first?.type, .object)
    XCTAssertEqual(nested?.first?.children.first?.key, "id")
    XCTAssertTrue(builder.render(nested ?? [])?.contains("\"id\" : 1") == true)
    XCTAssertNil(
      builder.render([JSONBuilderItem(key: "count", value: "not-a-number", type: .number)]))
  }

  func testDiagnosticsSanitizeKnownSecrets() {
    XCTAssertEqual(
      BiuLogger.sanitize("request token=super-secret", secrets: ["super-secret"]),
      "request token=<redacted>")
    XCTAssertEqual(BiuLogCategory.allCases.count, 8)
  }

  func testRedactorMasksSecretReferencesInOpaqueValues() {
    XCTAssertEqual(
      Redactor().redact("devices/{{secret:device_id}}/events"),
      "devices/<redacted>/events")
  }

  func testQueryParametersPreserveOrderDuplicatesAndTemplates() {
    let editor = URLQueryEditor()
    let document = editor.parse(
      "https://example.com/items?tag=first&tag=hello%20world&token={{secret:token}}#results")

    XCTAssertEqual(document.baseURL, "https://example.com/items")
    XCTAssertEqual(document.fragment, "#results")
    XCTAssertEqual(document.parameters.map(\.name), ["tag", "tag", "token"])
    XCTAssertEqual(document.parameters[1].value, "hello world")
    XCTAssertEqual(
      editor.render(document),
      "https://example.com/items?tag=first&tag=hello%20world&token={{secret:token}}#results")
  }

  func testQueryParametersCanBeDisabledWithoutChangingBaseURL() {
    let editor = URLQueryEditor()
    var document = editor.parse("https://example.com/search?q=swift&page=2")
    document.parameters[1].enabled = false

    XCTAssertEqual(editor.render(document), "https://example.com/search?q=swift")
  }

  func testProductionEnvironmentGuardOnlyConfirmsMutatingRequests() {
    let guardrail = EnvironmentSafety()

    XCTAssertTrue(guardrail.isProduction("Production"))
    XCTAssertTrue(guardrail.isProduction("prod"))
    XCTAssertTrue(guardrail.isProduction("production-cn"))
    XCTAssertTrue(guardrail.isProduction("线上"))
    XCTAssertTrue(guardrail.requiresConfirmation(environmentName: "production", method: .post))
    XCTAssertFalse(guardrail.requiresConfirmation(environmentName: "production", method: .get))
    XCTAssertFalse(guardrail.requiresConfirmation(environmentName: "staging", method: .delete))
  }

  func testProductionEnvironmentGuardUsesProtocolSemanticsForRPCRequests() {
    let guardrail = EnvironmentSafety()
    let grpcRequest = RequestDocument(
      name: "Update user", protocolName: "grpc", url: "http://localhost:50051",
      grpc: GRPCRequestConfiguration(
        endpoint: "http://localhost:50051", service: "users.UserService", method: "UpdateUser"))
    let sseRequest = RequestDocument(
      name: "Events", protocolName: "sse", url: "https://example.com/events")
    let httpRequest = RequestDocument(
      name: "Read", protocolName: "http", method: .get, url: "https://example.com")

    XCTAssertTrue(
      guardrail.requiresConfirmation(environmentName: "production", request: grpcRequest))
    XCTAssertFalse(
      guardrail.requiresConfirmation(environmentName: "production", request: sseRequest))
    XCTAssertFalse(
      guardrail.requiresConfirmation(environmentName: "production", request: httpRequest))
    XCTAssertFalse(
      guardrail.requiresConfirmation(environmentName: "staging", request: grpcRequest))
  }

  func testProductionEnvironmentGuardConfirmsMQTTPublishButNotConnectionOnly() {
    let guardrail = EnvironmentSafety()
    let publishRequest = RequestDocument(
      name: "Publish", protocolName: "mqtt", url: "mqtt://localhost:1883",
      mqtt: MQTTRequestConfiguration(subscriptions: [], publish: MQTTPublishConfiguration()))
    let subscribeRequest = RequestDocument(
      name: "Subscribe", protocolName: "mqtt", url: "mqtt://localhost:1883",
      mqtt: MQTTRequestConfiguration(
        subscriptions: [MQTTSubscription(topicFilter: "events/#")], publish: nil))

    XCTAssertTrue(
      guardrail.requiresConfirmation(environmentName: "production", request: publishRequest))
    XCTAssertFalse(
      guardrail.requiresConfirmation(environmentName: "production", request: subscribeRequest))
  }

  func testRedactorReplacesLongerSecretBeforeSubstring() {
    let redactor = Redactor()
    let redacted = redactor.redact("token=abcdef", secrets: ["abc", "abcdef"])
    XCTAssertEqual(redacted, "token=<redacted>")
  }

  func testHTTPHeaderValidationRejectsControlCharacters() {
    XCTAssertTrue(HTTPHeaderValidation.isValidValue("application/json; charset=utf-8"))
    XCTAssertTrue(HTTPHeaderValidation.isValidValue("tab\tallowed"))
    XCTAssertFalse(HTTPHeaderValidation.isValidValue("bad\0null"))
    XCTAssertFalse(HTTPHeaderValidation.isValidValue("bad\r\nheader"))
    XCTAssertFalse(HTTPHeaderValidation.isValidValue("bad\u{7F}del"))
  }

  func testEnvironmentSafetyMatchesProductionVariants() {
    let guardrail = EnvironmentSafety()
    XCTAssertTrue(guardrail.isProduction("prod1"))
    XCTAssertTrue(guardrail.isProduction("生产环境"))
    XCTAssertTrue(guardrail.isProduction("线上环境"))
    XCTAssertFalse(guardrail.isProduction("product"))
    XCTAssertFalse(guardrail.isProduction("staging"))
  }

  func testRequestPreparerRejectsMultipartPathEscapingWorkspace() {
    let workspace = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-multipart-\(UUID().uuidString)", isDirectory: true)
    let request = RequestDocument(
      name: "Upload",
      method: .post,
      url: "https://example.com/upload",
      body: .multipart([MultipartPart(name: "file", filePath: "../../etc/passwd")]))
    XCTAssertThrowsError(
      try RequestPreparer().prepare(request, fileBaseURL: workspace)
    ) { error in
      XCTAssertTrue(error.localizedDescription.contains("escapes the workspace"))
    }
  }

  func testRequestPreparerRedactsSecretsInInvalidURLError() {
    let request = RequestDocument(
      name: "Invalid",
      method: .get,
      url: "not-a-valid-url/{{secret:api_key}}")
    XCTAssertThrowsError(
      try RequestPreparer().prepare(
        request,
        secretLookup: { name in name == "api_key" ? "super-secret-token" : nil })
    ) { error in
      XCTAssertFalse(error.localizedDescription.contains("super-secret-token"))
      XCTAssertTrue(
        error.localizedDescription.contains("<redacted>")
          || error.localizedDescription.contains("%3Credacted%3E"))
    }
  }
}
