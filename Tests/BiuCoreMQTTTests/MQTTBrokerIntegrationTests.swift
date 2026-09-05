import BiuCore
import Foundation
import MQTT
import XCTest

@testable import BiuCoreMQTT

final class MQTTBrokerIntegrationTests: XCTestCase {
  func testLocalBrokerSupportsMQTTVersionsAndQoS() async throws {
    let fixture = try MQTTBrokerFixture()
    defer { fixture.stop() }

    for version in MQTTProtocolVersion.allCases {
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
      try await subscriber.connect()
      let results = try await subscriber.subscribe()
      XCTAssertEqual(results.count, 3)
      XCTAssertTrue(results.allSatisfy(\.isAccepted))

      for qos in MQTTQoSLevel.allCases {
        let payload = Data("qos-\(qos.rawValue)".utf8)
        let publisher = try makeSession(
          endpoint: fixture.tcpEndpoint, version: version,
          clientID:
            "biu-r4-pub-\(version.rawValue.replacingOccurrences(of: ".", with: "-"))-\(qos.rawValue)"
        )
        try await publisher.connect()
        try await publisher.publish(
          PreparedMQTTPublish(
            topic: topic, payload: payload, qos: qos, retain: false))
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
      try await binaryPublisher.connect()
      try await binaryPublisher.publish(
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
      try await base64Publisher.connect()
      try await base64Publisher.publish(preparedBase64Publish)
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
    try await publisher.connect()
    try await publisher.publish(
      PreparedMQTTPublish(
        topic: topic, payload: Data("retained".utf8), qos: .atLeastOnce, retain: true))
    await publisher.disconnect()

    let subscriber = try makeSession(
      endpoint: fixture.tlsEndpoint, version: .v5, clientID: "biu-r4-tls-subscriber",
      tlsOptions: .trustAll(),
      subscriptions: [
        PreparedMQTTSubscription(topicFilter: topic, qos: .atLeastOnce)
      ])
    try await subscriber.connect()
    let results = try await subscriber.subscribe()
    XCTAssertEqual(results.count, 1)
    XCTAssertTrue(results[0].isAccepted)
    let message = try await Self.waitForMessage(from: subscriber.events, topic: topic)
    XCTAssertEqual(message.payload, Data("retained".utf8))
    XCTAssertTrue(message.retain)
    await subscriber.disconnect()
  }

  func testLocalBrokerRejectsInvalidCredentials() async throws {
    let fixture = try MQTTBrokerFixture()
    defer { fixture.stop() }

    let session = try makeSession(
      endpoint: fixture.authenticatedEndpoint, version: .v5, clientID: "biu-r4-invalid-auth",
      username: "biu-r4", password: "wrong-password")
    do {
      try await session.connect()
      XCTFail("The broker should reject invalid credentials")
    } catch {
      XCTAssertFalse(error.localizedDescription.isEmpty)
    }
    await session.disconnect()
  }

  func testLocalBrokerReportsAnActiveDisconnect() async throws {
    let fixture = try MQTTBrokerFixture()
    defer { fixture.stop() }

    let session = try makeSession(
      endpoint: fixture.tcpEndpoint, version: .v5, clientID: "biu-r4-active-disconnect")
    try await session.connect()

    fixture.terminateBroker()

    try await waitForClosedStatus(from: session.events)
  }

  private func makeSession(
    endpoint: URL, version: MQTTProtocolVersion, clientID: String,
    tlsOptions: TLSOptions? = nil,
    subscriptions: [PreparedMQTTSubscription] = [], username: String? = nil,
    password: String? = nil
  ) throws -> MQTTClientSession {
    let request = PreparedMQTTRequest(
      endpoint: endpoint, protocolVersion: version, clientID: clientID,
      keepAliveSeconds: 30, cleanSession: true, username: username, password: password,
      subscriptions: subscriptions, publish: nil)
    return try MQTTClientSession(prepared: request, timeout: 5, tlsOptions: tlsOptions)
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

  private let docker: String
  private let containerName: String
  private let root: URL

  init() throws {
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
          "--publish", "127.0.0.1::1884/tcp",
          "--volume", "\(root.path):/mosquitto/config:ro", "eclipse-mosquitto:2",
        ])
      guard start.status == 0 else {
        throw XCTSkip("Could not start the local Mosquitto broker")
      }
      guard let tcpPort = try Self.publishedPort(docker, container: containerName, port: 1883),
        let tlsPort = try Self.publishedPort(docker, container: containerName, port: 8883),
        let authenticatedPort = try Self.publishedPort(
          docker, container: containerName, port: 1884)
      else {
        throw XCTSkip("Could not resolve the local Mosquitto ports")
      }
      self.tcpEndpoint = URL(string: "mqtt://127.0.0.1:\(tcpPort)")!
      self.tlsEndpoint = URL(string: "mqtts://127.0.0.1:\(tlsPort)")!
      self.authenticatedEndpoint = URL(string: "mqtt://127.0.0.1:\(authenticatedPort)")!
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
    let opensslConfig = """
      [req]
      distinguished_name = req_distinguished_name
      x509_extensions = v3_req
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
    let opensslConfigURL = root.appendingPathComponent("openssl.cnf")
    try Data(opensslConfig.utf8).write(to: opensslConfigURL)
    guard let openssl = findExecutable(named: "openssl") else {
      throw XCTSkip("OpenSSL is required for MQTT TLS integration tests")
    }
    let result = try run(
      openssl,
      arguments: [
        "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
        "-keyout", certDirectory.appendingPathComponent("server.key").path,
        "-out", certDirectory.appendingPathComponent("server.crt").path,
        "-config", opensslConfigURL.path,
      ])
    guard result.status == 0 else {
      throw XCTSkip("Could not generate the local MQTT TLS certificate")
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
