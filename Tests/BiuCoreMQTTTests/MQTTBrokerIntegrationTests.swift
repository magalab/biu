import BiuCore
import Foundation
import MQTT
import XCTest

@testable import BiuCoreMQTT

final class MQTTBrokerIntegrationTests: XCTestCase {
  func testLocalBrokerSupportsMQTTVersionsAndQoS() async throws {
    let fixture = try MQTTBrokerFixture()
    defer { fixture.stop() }

    for version in MQTTProtocolVersion.wireVersions {
      let topic = "biu/r4/qos/\(UUID().uuidString.lowercased())"
      let binaryTopic = "\(topic)/binary"
      let base64Topic = "\(topic)/base64"
      let subscriber = try makeSession(
        endpoint: fixture.tcpEndpoint, version: version,
        clientID: "biu-r4-sub-\(version.rawValue.replacingOccurrences(of: ".", with: "-"))",
        subscriptions: [
          PreparedMQTTSubscription(topicFilter: topic, qos: .exactlyOnce),
          PreparedMQTTSubscription(topicFilter: binaryTopic, qos: .atLeastOnce),
          PreparedMQTTSubscription(topicFilter: base64Topic, qos: .atLeastOnce),
        ])
      let connectionDetails = try await subscriber.connect()
      XCTAssertEqual(connectionDetails.reason.kind, .connection)
      XCTAssertTrue(connectionDetails.reason.isSuccess)
      let results = try await subscriber.subscribe()
      XCTAssertEqual(results.count, 3)
      XCTAssertTrue(results.allSatisfy(\.isAccepted))
      XCTAssertTrue(results.allSatisfy { $0.reason.kind == .subscription })
      XCTAssertTrue(results.allSatisfy { $0.reasonCode <= 2 })

      for qos in MQTTQoSLevel.allCases {
        let payload = Data("qos-\(qos.rawValue)".utf8)
        let publisher = try makeSession(
          endpoint: fixture.tcpEndpoint, version: version,
          clientID:
            "biu-r4-pub-\(version.rawValue.replacingOccurrences(of: ".", with: "-"))-\(qos.rawValue)"
        )
        _ = try await publisher.connect()
        let publishDetails = try await publisher.publish(
          PreparedMQTTPublish(
            topic: topic, payload: payload, qos: qos, retain: false))
        if version == .v5 && qos != .atMostOnce {
          XCTAssertEqual(publishDetails?.reason.kind, .publish)
          XCTAssertTrue(publishDetails?.reason.isSuccess == true)
        }
        let message = try await Self.waitForMessage(from: subscriber.events, topic: topic)
        XCTAssertEqual(message.payload, payload)
        XCTAssertEqual(message.topic, topic)
        XCTAssertEqual(message.qos, qos)
        await publisher.disconnect()
      }

      let binaryPayload = Data([0, 1, 2, 127, 128, 255])
      let binaryPublisher = try makeSession(
        endpoint: fixture.tcpEndpoint, version: version,
        clientID:
          "biu-r4-binary-\(version.rawValue.replacingOccurrences(of: ".", with: "-"))")
      _ = try await binaryPublisher.connect()
      _ = try await binaryPublisher.publish(
        PreparedMQTTPublish(
          topic: binaryTopic, payload: binaryPayload, qos: .atLeastOnce, retain: false))
      let binaryMessage = try await Self.waitForMessage(
        from: subscriber.events, topic: binaryTopic)
      XCTAssertEqual(binaryMessage.payload, binaryPayload)
      XCTAssertEqual(binaryMessage.qos, .atLeastOnce)
      await binaryPublisher.disconnect()

      let base64Payload = Data([0, 1, 2, 127, 128, 255])
      let base64Request = RequestDocument(
        name: "MQTT Base64 integration",
        protocolName: "mqtt",
        url: fixture.tcpEndpoint.absoluteString,
        mqtt: MQTTRequestConfiguration(
          protocolVersion: version,
          clientID: "biu-r4-base64-\(version.rawValue.replacingOccurrences(of: ".", with: "-"))",
          subscriptions: [],
          publish: MQTTPublishConfiguration(
            topic: base64Topic,
            payload: base64Payload.base64EncodedString(),
            payloadEncoding: .base64)))
      let preparedBase64Request = try RequestPreparer().prepareMQTT(base64Request)
      guard let preparedBase64Publish = preparedBase64Request.publish else {
        return XCTFail("Expected a prepared Base64 publish")
      }
      XCTAssertEqual(preparedBase64Publish.payload, base64Payload)
      let base64Publisher = try makeSession(
        endpoint: fixture.tcpEndpoint, version: version,
        clientID:
          "biu-r4-base64-pub-\(version.rawValue.replacingOccurrences(of: ".", with: "-"))")
      _ = try await base64Publisher.connect()
      _ = try await base64Publisher.publish(preparedBase64Publish)
      let base64Message = try await Self.waitForMessage(
        from: subscriber.events, topic: base64Topic)
      XCTAssertEqual(base64Message.payload, base64Payload)
      await base64Publisher.disconnect()

      await subscriber.disconnect()
      try await waitForClosedStatus(from: subscriber.events)
    }
  }

  func testLocalBrokerSupportsTLSAndRetainedMessages() async throws {
    let fixture = try MQTTBrokerFixture()
    defer { fixture.stop() }

    let topic = "biu/r4/retained/\(UUID().uuidString.lowercased())"
    let publisher = try makeSession(
      endpoint: fixture.tlsEndpoint, version: .v5, clientID: "biu-r4-tls-publisher",
      tlsOptions: .trustAll())
    _ = try await publisher.connect()
    _ = try await publisher.publish(
      PreparedMQTTPublish(
        topic: topic, payload: Data("retained".utf8), qos: .atLeastOnce, retain: true))
    await publisher.disconnect()

    let subscriber = try makeSession(
      endpoint: fixture.tlsEndpoint, version: .v5, clientID: "biu-r4-tls-subscriber",
      tlsOptions: .trustAll(),
      subscriptions: [
        PreparedMQTTSubscription(topicFilter: topic, qos: .atLeastOnce)
      ])
    _ = try await subscriber.connect()
    let results = try await subscriber.subscribe()
    XCTAssertEqual(results.count, 1)
    XCTAssertTrue(results[0].isAccepted)
    let message = try await Self.waitForMessage(from: subscriber.events, topic: topic)
    XCTAssertEqual(message.payload, Data("retained".utf8))
    XCTAssertTrue(message.retain)
    await subscriber.disconnect()
  }

  func testLocalBrokerSupportsWebSocketAndSecureWebSocketTransports() async throws {
    let fixture = try MQTTBrokerFixture()
    defer { fixture.stop() }

    let endpoints: [(URL, TLSOptions?)] = [
      (fixture.webSocketEndpoint, nil),
      (fixture.secureWebSocketEndpoint, .trustAll()),
    ]
    for (endpoint, tlsOptions) in endpoints {
      for version in MQTTProtocolVersion.wireVersions {
        let suffix =
          "\(version.rawValue.replacingOccurrences(of: ".", with: "-"))-\(UUID().uuidString.lowercased())"
        let topic = "biu/r5/websocket/\(suffix)"
        let subscriber = try makeSession(
          endpoint: endpoint, version: version, clientID: "biu-r5-ws-sub-\(suffix)",
          tlsOptions: tlsOptions,
          subscriptions: [
            PreparedMQTTSubscription(topicFilter: topic, qos: .atLeastOnce)
          ])
        _ = try await subscriber.connect()
        let subscriptionResults = try await subscriber.subscribe()
        XCTAssertEqual(subscriptionResults.count, 1)
        XCTAssertTrue(subscriptionResults[0].isAccepted)

        let publisher = try makeSession(
          endpoint: endpoint, version: version, clientID: "biu-r5-ws-pub-\(suffix)",
          tlsOptions: tlsOptions)
        _ = try await publisher.connect()
        let payload = Data("websocket-\(version.rawValue)".utf8)
        _ = try await publisher.publish(
          PreparedMQTTPublish(topic: topic, payload: payload, qos: .atLeastOnce, retain: false))
        let message = try await Self.waitForMessage(from: subscriber.events, topic: topic)
        XCTAssertEqual(message.payload, payload)
        XCTAssertEqual(message.topic, topic)
        await publisher.disconnect()
        await subscriber.disconnect()
      }
    }
  }

  func testLocalBrokerSupportsCustomCATrustAndMutualTLS() async throws {
    let fixture = try MQTTBrokerFixture()
    defer { fixture.stop() }

    let customCATLS = PreparedMQTTTLSConfiguration(
      serverName: "localhost", caCertificate: fixture.caCertificateDER)
    let customCATopic = "biu/r5/custom-ca/\(UUID().uuidString.lowercased())"
    let customCASession = try makeSession(
      endpoint: fixture.secureWebSocketEndpoint, version: .v5,
      clientID: "biu-r5-custom-ca", preparedTLS: customCATLS,
      subscriptions: [
        PreparedMQTTSubscription(topicFilter: customCATopic, qos: .atLeastOnce)
      ])
    _ = try await customCASession.connect()
    let customCASubscriptionResults = try await customCASession.subscribe()
    XCTAssertTrue(customCASubscriptionResults.allSatisfy(\.isAccepted))

    let customCAPublisher = try makeSession(
      endpoint: fixture.secureWebSocketEndpoint, version: .v5,
      clientID: "biu-r5-custom-ca-publisher", preparedTLS: customCATLS)
    _ = try await customCAPublisher.connect()
    let customCAPayload = Data("custom-ca".utf8)
    _ = try await customCAPublisher.publish(
      PreparedMQTTPublish(
        topic: customCATopic, payload: customCAPayload, qos: .atLeastOnce, retain: false))
    let customCAMessage = try await Self.waitForMessage(
      from: customCASession.events, topic: customCATopic)
    XCTAssertEqual(customCAMessage.payload, customCAPayload)
    await customCAPublisher.disconnect()
    await customCASession.disconnect()

    let mutualTLS = PreparedMQTTTLSConfiguration(
      serverName: "localhost", caCertificate: fixture.caCertificateDER,
      clientIdentity: fixture.clientIdentityPKCS12,
      clientIdentityPassword: fixture.clientIdentityPassword)
    let mutualTopic = "biu/r5/mtls/\(UUID().uuidString.lowercased())"
    let mutualSession = try makeSession(
      endpoint: fixture.mutualTLSEndpoint, version: .v5,
      clientID: "biu-r5-mtls", preparedTLS: mutualTLS,
      subscriptions: [
        PreparedMQTTSubscription(topicFilter: mutualTopic, qos: .atLeastOnce)
      ])
    _ = try await mutualSession.connect()
    let mutualSubscriptionResults = try await mutualSession.subscribe()
    XCTAssertTrue(mutualSubscriptionResults.allSatisfy(\.isAccepted))

    let mutualPublisher = try makeSession(
      endpoint: fixture.mutualTLSEndpoint, version: .v5,
      clientID: "biu-r5-mtls-publisher", preparedTLS: mutualTLS)
    _ = try await mutualPublisher.connect()
    let mutualPayload = Data("mutual-tls".utf8)
    _ = try await mutualPublisher.publish(
      PreparedMQTTPublish(
        topic: mutualTopic, payload: mutualPayload, qos: .atLeastOnce, retain: false))
    let mutualMessage = try await Self.waitForMessage(
      from: mutualSession.events, topic: mutualTopic)
    XCTAssertEqual(mutualMessage.payload, mutualPayload)
    await mutualPublisher.disconnect()
    await mutualSession.disconnect()

    let noClientCertificate = try makeSession(
      endpoint: fixture.mutualTLSEndpoint, version: .v5,
      clientID: "biu-r5-mtls-without-client-certificate",
      preparedTLS: PreparedMQTTTLSConfiguration(
        serverName: "localhost", caCertificate: fixture.caCertificateDER))
    do {
      _ = try await noClientCertificate.connect()
      XCTFail("The mutual-TLS broker should reject a client without a certificate")
    } catch {
      XCTAssertFalse(error.localizedDescription.isEmpty)
    }
    await noClientCertificate.disconnect()
  }

  func testLocalBrokerRejectsInvalidCredentials() async throws {
    let fixture = try MQTTBrokerFixture()
    defer { fixture.stop() }

    let session = try makeSession(
      endpoint: fixture.authenticatedEndpoint, version: .v5, clientID: "biu-r4-invalid-auth",
      username: "biu-r4", password: "wrong-password")
    do {
      _ = try await session.connect()
      XCTFail("The broker should reject invalid credentials")
    } catch {
      guard let mqttError = error as? MQTTError else {
        return XCTFail("Expected an MQTT connection rejection, got \(error)")
      }
      guard case .connectFailed(let resultCode) = mqttError else {
        return XCTFail("Expected an MQTT connection rejection, got \(mqttError)")
      }
      guard case .some(.connect(let connectCode)) = resultCode else {
        return XCTFail(
          "Expected an MQTT 5 connection rejection, got \(String(describing: resultCode))")
      }
      XCTAssertTrue(
        [.badUsernameOrPassword, .notAuthorized].contains(connectCode),
        "Expected an authentication rejection, got \(connectCode)")
    }
    await session.disconnect()
  }

  func testLocalBrokerReportsAnActiveDisconnect() async throws {
    let fixture = try MQTTBrokerFixture()
    defer { fixture.stop() }

    let session = try makeSession(
      endpoint: fixture.tcpEndpoint, version: .v5, clientID: "biu-r4-active-disconnect")
    _ = try await session.connect()

    fixture.terminateBroker()

    try await waitForClosedStatus(from: session.events)
  }

  func testPublishingDuringDisconnectIsCancelled() async throws {
    let fixture = try MQTTBrokerFixture()
    defer { fixture.stop() }

    let session = try makeSession(
      endpoint: fixture.tcpEndpoint, version: .v5,
      clientID: "biu-r5-closing-publish-\(UUID().uuidString.lowercased())")
    _ = try await session.connect()

    let disconnectTask = Task {
      await session.disconnect(publishWill: false)
    }
    var iterator = session.events.makeAsyncIterator()
    while let event = await iterator.next() {
      if case .status(.closing) = event {
        break
      }
    }

    do {
      _ = try await session.publish(
        PreparedMQTTPublish(
          topic: "biu/r5/closing", payload: Data("ignored".utf8), qos: .atLeastOnce,
          retain: false))
      XCTFail("Publishing during disconnect should be cancelled")
    } catch is CancellationError {
      // Expected: the transport has entered its closing phase.
    } catch {
      XCTFail("Expected CancellationError, got \(error)")
    }

    await disconnectTask.value
  }

  func testLocalBrokerSupportsLastWillPersistentSessionsAndSessionExpiry() async throws {
    let fixture = try MQTTBrokerFixture()
    defer { fixture.stop() }

    let willTopic = "biu/r5/will/\(UUID().uuidString.lowercased())"
    let observer = try makeSession(
      endpoint: fixture.tcpEndpoint, version: .v5, clientID: "biu-r5-will-observer",
      subscriptions: [PreparedMQTTSubscription(topicFilter: willTopic, qos: .atLeastOnce)])
    _ = try await observer.connect()
    _ = try await observer.subscribe()

    let willPublisher = try makeSession(
      endpoint: fixture.tcpEndpoint, version: .v5, clientID: "biu-r5-will-publisher",
      will: PreparedMQTTWill(
        topic: willTopic, payload: Data("offline".utf8), retain: true))
    _ = try await willPublisher.connect()
    await willPublisher.disconnect(publishWill: true)

    let willMessage = try await Self.waitForMessage(from: observer.events, topic: willTopic)
    XCTAssertEqual(willMessage.payload, Data("offline".utf8))
    XCTAssertTrue(willMessage.retain)
    await observer.disconnect()

    let persistentClientID = "biu-r5-persistent-\(UUID().uuidString.lowercased())"
    let firstSession = try makeSession(
      endpoint: fixture.tcpEndpoint, version: .v5, clientID: persistentClientID,
      subscriptions: [
        PreparedMQTTSubscription(topicFilter: "biu/r5/persistent/#", qos: .atLeastOnce)
      ], cleanSession: false)
    _ = try await firstSession.connect()
    _ = try await firstSession.subscribe()
    await firstSession.disconnect()

    let resumedSession = try makeSession(
      endpoint: fixture.tcpEndpoint, version: .v5, clientID: persistentClientID,
      cleanSession: false)
    let resumedDetails = try await resumedSession.connect()
    XCTAssertTrue(resumedDetails.sessionPresent)
    await resumedSession.disconnect()

    let expiringClientID = "biu-r5-expiring-\(UUID().uuidString.lowercased())"
    let expiringSession = try makeSession(
      endpoint: fixture.tcpEndpoint, version: .v5, clientID: expiringClientID,
      sessionExpirySeconds: 1)
    _ = try await expiringSession.connect()
    await expiringSession.disconnect()
    // Mosquitto's expiry check is asynchronous; leave a full second of scheduling slack.
    try await Task.sleep(nanoseconds: 2_000_000_000)

    let expiredSession = try makeSession(
      endpoint: fixture.tcpEndpoint, version: .v5, clientID: expiringClientID,
      cleanSession: false)
    let expiredDetails = try await expiredSession.connect()
    XCTAssertFalse(expiredDetails.sessionPresent)
    await expiredSession.disconnect()
  }

  private func makeSession(
    endpoint: URL, version: MQTTProtocolVersion, clientID: String,
    tlsOptions: TLSOptions? = nil,
    preparedTLS: PreparedMQTTTLSConfiguration? = nil,
    subscriptions: [PreparedMQTTSubscription] = [], username: String? = nil,
    password: String? = nil, cleanSession: Bool = true,
    sessionExpirySeconds: UInt32? = nil, will: PreparedMQTTWill? = nil
  ) throws -> MQTTClientSession {
    let request = PreparedMQTTRequest(
      endpoint: endpoint, protocolVersion: version, clientID: clientID,
      keepAliveSeconds: 30, cleanSession: cleanSession,
      sessionExpirySeconds: sessionExpirySeconds, username: username, password: password,
      subscriptions: subscriptions, publish: nil, will: will, tls: preparedTLS)
    if let tlsOptions {
      return try MQTTClientSession(prepared: request, timeout: 5, tlsOptions: tlsOptions)
    }
    return try MQTTClientSession(prepared: request, timeout: 5)
  }

  private static func waitForMessage(
    from stream: MQTTEventStream, topic: String
  ) async throws -> BiuCore.MQTTMessage {
    try await withThrowingTaskGroup(of: BiuCore.MQTTMessage.self) { group in
      group.addTask {
        var iterator = stream.makeAsyncIterator()
        while let event = await iterator.next() {
          if case .message(let message) = event, message.topic == topic {
            return message
          }
        }
        throw MQTTIntegrationTestError.messageStreamFinished
      }
      group.addTask {
        try await Task.sleep(nanoseconds: 5_000_000_000)
        throw MQTTIntegrationTestError.timeout
      }
      defer { group.cancelAll() }
      return try await group.next()!
    }
  }

  private func waitForClosedStatus(from stream: MQTTEventStream) async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask {
        var iterator = stream.makeAsyncIterator()
        while let event = await iterator.next() {
          if case .status(.closed) = event { return }
        }
        throw MQTTIntegrationTestError.messageStreamFinished
      }
      group.addTask {
        try await Task.sleep(nanoseconds: 5_000_000_000)
        throw MQTTIntegrationTestError.timeout
      }
      defer { group.cancelAll() }
      try await group.next()!
    }
  }
}

private enum MQTTIntegrationTestError: Error {
  case messageStreamFinished
  case timeout
}

private final class MQTTBrokerFixture {
  let tcpEndpoint: URL
  let tlsEndpoint: URL
  let authenticatedEndpoint: URL
  let webSocketEndpoint: URL
  let secureWebSocketEndpoint: URL
  let mutualTLSEndpoint: URL
  let caCertificateDER: Data
  let clientIdentityPKCS12: Data
  let clientIdentityPassword = "client-password"

  private let docker: String
  private let containerName: String
  private let root: URL

  init() throws {
    let environment = ProcessInfo.processInfo.environment
    if environment["BIU_SKIP_MQTT_BROKER_TESTS"] == "1"
      || environment["BIU_SKIP_MQTT_BROKER_TESTS"]?.lowercased() == "true"
    {
      throw XCTSkip("MQTT broker integration tests disabled by BIU_SKIP_MQTT_BROKER_TESTS")
    }
    guard let docker = Self.findExecutable(named: "docker") else {
      throw XCTSkip("Docker is required for MQTT broker integration tests")
    }
    let info = try Self.run(docker, arguments: ["info"])
    guard info.status == 0 else {
      throw XCTSkip("Docker daemon is unavailable for MQTT broker integration tests")
    }

    self.docker = docker
    containerName = "biu-mqtt-r4-\(UUID().uuidString.lowercased())"
    root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-mqtt-r4-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    do {
      try Self.writeBrokerFiles(to: root, docker: docker)
      let start = try Self.run(
        docker,
        arguments: [
          "run", "--pull=missing", "--detach", "--rm", "--name", containerName,
          "--publish", "127.0.0.1::1883/tcp", "--publish", "127.0.0.1::8883/tcp",
          "--publish", "127.0.0.1::1884/tcp", "--publish", "127.0.0.1::8083/tcp",
          "--publish", "127.0.0.1::8084/tcp", "--publish", "127.0.0.1::8085/tcp",
          "--volume", "\(root.path):/mosquitto/config:ro", "eclipse-mosquitto:2",
        ])
      guard start.status == 0 else {
        throw XCTSkip("Could not start the local Mosquitto broker")
      }
      guard let tcpPort = try Self.publishedPort(docker, container: containerName, port: 1883),
        let tlsPort = try Self.publishedPort(docker, container: containerName, port: 8883),
        let authenticatedPort = try Self.publishedPort(
          docker, container: containerName, port: 1884),
        let webSocketPort = try Self.publishedPort(docker, container: containerName, port: 8083),
        let secureWebSocketPort = try Self.publishedPort(
          docker, container: containerName, port: 8084),
        let mutualTLSPort = try Self.publishedPort(docker, container: containerName, port: 8085)
      else {
        throw XCTSkip("Could not resolve the local Mosquitto ports")
      }
      self.tcpEndpoint = URL(string: "mqtt://127.0.0.1:\(tcpPort)")!
      self.tlsEndpoint = URL(string: "mqtts://127.0.0.1:\(tlsPort)")!
      self.authenticatedEndpoint = URL(string: "mqtt://127.0.0.1:\(authenticatedPort)")!
      self.webSocketEndpoint = URL(string: "mqtt+ws://127.0.0.1:\(webSocketPort)/mqtt")!
      self.secureWebSocketEndpoint = URL(
        string: "mqtt+wss://127.0.0.1:\(secureWebSocketPort)/mqtt")!
      self.mutualTLSEndpoint = URL(string: "mqtt+wss://127.0.0.1:\(mutualTLSPort)/mqtt")!
      let certDirectory = root.appendingPathComponent("certs", isDirectory: true)
      self.caCertificateDER = try Data(contentsOf: certDirectory.appendingPathComponent("ca.der"))
      self.clientIdentityPKCS12 = try Data(
        contentsOf: certDirectory.appendingPathComponent("client.p12"))
    } catch {
      Self.cleanup(docker: docker, containerName: containerName, root: root)
      throw error
    }
  }

  func stop() {
    Self.cleanup(docker: docker, containerName: containerName, root: root)
  }

  func terminateBroker() {
    _ = try? Self.run(docker, arguments: ["kill", containerName])
  }

  private static func cleanup(docker: String, containerName: String, root: URL) {
    _ = try? run(docker, arguments: ["rm", "--force", containerName])
    try? FileManager.default.removeItem(at: root)
  }

  private static func writeBrokerFiles(to root: URL, docker: String) throws {
    let certDirectory = root.appendingPathComponent("certs", isDirectory: true)
    try FileManager.default.createDirectory(at: certDirectory, withIntermediateDirectories: true)
    let config = """
      per_listener_settings true
      listener 1883 0.0.0.0
      allow_anonymous true
      listener 8883 0.0.0.0
      allow_anonymous true
      certfile /mosquitto/config/certs/server.crt
      keyfile /mosquitto/config/certs/server.key
      listener 1884 0.0.0.0
      allow_anonymous false
      password_file /mosquitto/config/passwords
      listener 8083 0.0.0.0
      protocol websockets
      allow_anonymous true
      listener 8084 0.0.0.0
      protocol websockets
      allow_anonymous true
      certfile /mosquitto/config/certs/server.crt
      keyfile /mosquitto/config/certs/server.key
      listener 8085 0.0.0.0
      protocol websockets
      allow_anonymous true
      certfile /mosquitto/config/certs/server.crt
      keyfile /mosquitto/config/certs/server.key
      cafile /mosquitto/config/certs/ca.crt
      require_certificate true
      """
    try Data(config.utf8).write(to: root.appendingPathComponent("mosquitto.conf"))
    let passwordFile = root.appendingPathComponent("passwords")
    let passwordResult = try run(
      docker,
      arguments: [
        "run", "--pull=missing", "--rm", "--entrypoint", "mosquitto_passwd",
        "--volume", "\(root.path):/mosquitto/config", "eclipse-mosquitto:2",
        "-b", "-c", "/mosquitto/config/passwords", "biu-r4", "integration-password",
      ])
    guard passwordResult.status == 0,
      FileManager.default.fileExists(atPath: passwordFile.path)
    else {
      throw XCTSkip("Could not generate the local MQTT password file")
    }
    let caConfig = """
      [req]
      distinguished_name = req_distinguished_name
      x509_extensions = v3_ca
      prompt = no

      [req_distinguished_name]
      CN = Biu MQTT Test CA

      [v3_ca]
      basicConstraints = critical,CA:TRUE
      keyUsage = critical,keyCertSign,cRLSign
      subjectKeyIdentifier = hash
      """
    let serverConfig = """
      [req]
      distinguished_name = req_distinguished_name
      req_extensions = v3_req
      prompt = no

      [req_distinguished_name]
      CN = localhost

      [v3_req]
      subjectAltName = @alt_names
      basicConstraints = CA:FALSE
      keyUsage = digitalSignature, keyEncipherment
      extendedKeyUsage = serverAuth

      [alt_names]
      DNS.1 = localhost
      IP.1 = 127.0.0.1
      """
    let clientConfig = """
      [req]
      distinguished_name = req_distinguished_name
      req_extensions = v3_req
      prompt = no

      [req_distinguished_name]
      CN = biu-mqtt-client

      [v3_req]
      basicConstraints = CA:FALSE
      keyUsage = digitalSignature, keyEncipherment
      extendedKeyUsage = clientAuth
      """
    let caConfigURL = root.appendingPathComponent("ca.cnf")
    let serverConfigURL = root.appendingPathComponent("server.cnf")
    let clientConfigURL = root.appendingPathComponent("client.cnf")
    try Data(caConfig.utf8).write(to: caConfigURL)
    try Data(serverConfig.utf8).write(to: serverConfigURL)
    try Data(clientConfig.utf8).write(to: clientConfigURL)
    guard let openssl = findExecutable(named: "openssl") else {
      throw XCTSkip("OpenSSL is required for MQTT TLS integration tests")
    }
    let caResult = try run(
      openssl,
      arguments: [
        "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
        "-keyout", certDirectory.appendingPathComponent("ca.key").path,
        "-out", certDirectory.appendingPathComponent("ca.crt").path,
        "-config", caConfigURL.path,
      ])
    guard caResult.status == 0 else {
      throw XCTSkip("Could not generate the local MQTT TLS certificate")
    }
    let serverKey = certDirectory.appendingPathComponent("server.key")
    let serverCSR = certDirectory.appendingPathComponent("server.csr")
    let serverCertificate = certDirectory.appendingPathComponent("server.crt")
    let serverKeyResult = try run(
      openssl,
      arguments: [
        "req", "-new", "-newkey", "rsa:2048", "-nodes", "-keyout", serverKey.path,
        "-out", serverCSR.path, "-config", serverConfigURL.path,
      ])
    let serverCertificateResult = try run(
      openssl,
      arguments: [
        "x509", "-req", "-in", serverCSR.path, "-CA",
        certDirectory.appendingPathComponent("ca.crt").path,
        "-CAkey", certDirectory.appendingPathComponent("ca.key").path, "-CAcreateserial",
        "-out", serverCertificate.path, "-days", "1", "-sha256", "-extfile", serverConfigURL.path,
        "-extensions", "v3_req",
      ])
    let clientKey = certDirectory.appendingPathComponent("client.key")
    let clientCSR = certDirectory.appendingPathComponent("client.csr")
    let clientCertificate = certDirectory.appendingPathComponent("client.crt")
    let clientKeyResult = try run(
      openssl,
      arguments: [
        "req", "-new", "-newkey", "rsa:2048", "-nodes", "-keyout", clientKey.path,
        "-out", clientCSR.path, "-config", clientConfigURL.path,
      ])
    let clientCertificateResult = try run(
      openssl,
      arguments: [
        "x509", "-req", "-in", clientCSR.path, "-CA",
        certDirectory.appendingPathComponent("ca.crt").path,
        "-CAkey", certDirectory.appendingPathComponent("ca.key").path, "-CAcreateserial",
        "-out", clientCertificate.path, "-days", "1", "-sha256", "-extfile", clientConfigURL.path,
        "-extensions", "v3_req",
      ])
    let derResult = try run(
      openssl,
      arguments: [
        "x509", "-in", certDirectory.appendingPathComponent("ca.crt").path, "-outform", "der",
        "-out", certDirectory.appendingPathComponent("ca.der").path,
      ])
    let p12Result = try run(
      openssl,
      arguments: [
        "pkcs12", "-export", "-out", certDirectory.appendingPathComponent("client.p12").path,
        "-inkey", clientKey.path, "-in", clientCertificate.path, "-certfile",
        certDirectory.appendingPathComponent("ca.crt").path, "-passout", "pass:client-password",
        "-name", "biu-mqtt-client",
      ])
    guard
      [
        serverKeyResult, serverCertificateResult, clientKeyResult, clientCertificateResult,
        derResult, p12Result,
      ].allSatisfy({ $0.status == 0 })
    else {
      throw XCTSkip("Could not generate the local MQTT client certificate")
    }
  }

  private static func publishedPort(
    _ docker: String, container: String, port: Int
  ) throws -> Int? {
    for _ in 0..<50 {
      let result = try run(docker, arguments: ["port", container, "\(port)/tcp"])
      if result.status == 0,
        let value = result.output.split(separator: ":").last,
        let published = Int(value.trimmingCharacters(in: .whitespacesAndNewlines))
      {
        return published
      }
      Thread.sleep(forTimeInterval: 0.1)
    }
    return nil
  }

  private static func findExecutable(named name: String) -> String? {
    let candidates: [String]
    switch name {
    case "docker":
      candidates = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", "/usr/bin/docker"]
    case "openssl":
      candidates = ["/usr/bin/openssl", "/usr/local/bin/openssl", "/opt/homebrew/bin/openssl"]
    default:
      candidates = []
    }
    return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
  }

  private static func run(_ executable: String, arguments: [String]) throws -> CommandResult {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    let output = Pipe()
    process.standardOutput = output
    process.standardError = output
    try process.run()
    process.waitUntilExit()
    return CommandResult(
      status: process.terminationStatus,
      output: String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
  }
}

private struct CommandResult {
  let status: Int32
  let output: String
}
