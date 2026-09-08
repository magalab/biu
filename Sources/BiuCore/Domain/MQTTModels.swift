import Foundation

public enum MQTTProtocolVersion: String, Codable, CaseIterable, Hashable, Sendable {
  /// Selects MQTT 5.0 for QUIC and MQTT 3.1.1 for the other transports.
  case automatic = "automatic"
  case v311 = "3.1.1"
  case v5 = "5.0"

  public static var wireVersions: [Self] { [.v311, .v5] }

  public var displayName: String {
    switch self {
    case .automatic: return "Automatic (MQTT 5.0 for QUIC)"
    case .v311, .v5: return "MQTT \(rawValue)"
    }
  }

  public func effectiveVersion(for transport: MQTTEndpointTransport) -> Self {
    switch self {
    case .automatic:
      return transport == .quic ? .v5 : .v311
    case .v311, .v5:
      return self
    }
  }
}

public enum MQTTPayloadEncoding: String, Codable, CaseIterable, Hashable, Sendable {
  case utf8
  case base64

  public var displayName: String {
    switch self {
    case .utf8: return "UTF-8"
    case .base64: return "Base64"
    }
  }
}

public enum MQTTQoSLevel: Int, Codable, CaseIterable, Hashable, Sendable {
  case atMostOnce = 0
  case atLeastOnce = 1
  case exactlyOnce = 2

  public var displayName: String { "QoS \(rawValue)" }
}

/// The wire transport selected by an MQTT endpoint URL.
public enum MQTTEndpointTransport: String, CaseIterable, Hashable, Sendable {
  case tcp = "mqtt"
  case tls = "mqtts"
  case webSocket = "mqtt+ws"
  case secureWebSocket = "mqtt+wss"
  case quic = "mqtt+quic"

  public init?(scheme: String) {
    self.init(rawValue: scheme.lowercased())
  }

  public var defaultPort: Int {
    switch self {
    case .tcp: return 1883
    case .tls: return 8883
    case .webSocket: return 8083
    case .secureWebSocket: return 8084
    case .quic: return 14567
    }
  }

  public var usesWebSocket: Bool {
    switch self {
    case .tcp, .tls: return false
    case .webSocket, .secureWebSocket: return true
    case .quic: return false
    }
  }

  public var usesTLS: Bool {
    switch self {
    case .tcp, .webSocket: return false
    case .tls, .secureWebSocket, .quic: return true
    }
  }
}

/// TLS material is referenced through Keychain secrets and is never stored inline in a request.
/// Certificate secrets contain Base64-encoded DER bytes; the client identity secret contains a
/// Base64-encoded PKCS#12 archive.
public struct MQTTTLSConfiguration: Codable, Hashable, Sendable {
  public var serverName: String?
  public var caCertificate: String?
  public var clientIdentity: String?
  public var clientIdentityPassword: String?

  public init(
    serverName: String? = nil, caCertificate: String? = nil, clientIdentity: String? = nil,
    clientIdentityPassword: String? = nil
  ) {
    self.serverName = serverName
    self.caCertificate = caCertificate
    self.clientIdentity = clientIdentity
    self.clientIdentityPassword = clientIdentityPassword
  }
}

/// A bounded reconnect policy for a single MQTT request execution.
///
/// Reconnect is disabled when the request omits this table. Publishes queued while an outage is
/// being retried remain in memory only and are limited by `maximumQueuedPublishes`.
public struct MQTTReconnectConfiguration: Codable, Hashable, Sendable {
  public var maximumAttempts: Int
  public var initialDelaySeconds: Int
  public var maximumDelaySeconds: Int
  public var queuePublishesWhileReconnecting: Bool
  public var maximumQueuedPublishes: Int

  public init(
    maximumAttempts: Int = 3, initialDelaySeconds: Int = 1, maximumDelaySeconds: Int = 30,
    queuePublishesWhileReconnecting: Bool = false, maximumQueuedPublishes: Int = 20
  ) {
    self.maximumAttempts = maximumAttempts
    self.initialDelaySeconds = initialDelaySeconds
    self.maximumDelaySeconds = maximumDelaySeconds
    self.queuePublishesWhileReconnecting = queuePublishesWhileReconnecting
    self.maximumQueuedPublishes = maximumQueuedPublishes
  }

  public func delay(for attempt: Int) -> TimeInterval {
    let exponent = max(0, attempt - 1)
    let multiplier = pow(2.0, Double(min(exponent, 8)))
    return min(
      TimeInterval(maximumDelaySeconds), TimeInterval(initialDelaySeconds) * multiplier)
  }
}

public struct MQTTSubscription: Identifiable, Codable, Hashable, Sendable {
  public let id: UUID
  public var topicFilter: String
  public var qos: MQTTQoSLevel
  public var enabled: Bool

  public init(
    id: UUID = BiuID.uuidv7(), topicFilter: String, qos: MQTTQoSLevel = .atMostOnce,
    enabled: Bool = true
  ) {
    self.id = id
    self.topicFilter = topicFilter
    self.qos = qos
    self.enabled = enabled
  }
}

public struct MQTTPublishConfiguration: Codable, Hashable, Sendable {
  public var topic: String
  public var payload: String
  public var payloadEncoding: MQTTPayloadEncoding
  public var qos: MQTTQoSLevel
  public var retain: Bool

  public init(
    topic: String = "biu/test", payload: String = "hello from Biu",
    payloadEncoding: MQTTPayloadEncoding = .utf8, qos: MQTTQoSLevel = .atMostOnce,
    retain: Bool = false
  ) {
    self.topic = topic
    self.payload = payload
    self.payloadEncoding = payloadEncoding
    self.qos = qos
    self.retain = retain
  }
}

/// The MQTT Last Will published by the broker after an unexpected disconnect.
///
/// swift-mqtt 1.5.2 exposes Last Will QoS as QoS 0, so this configuration intentionally keeps
/// the supported surface to topic, payload, encoding, and retain.
public struct MQTTWillConfiguration: Codable, Hashable, Sendable {
  public var topic: String
  public var payload: String
  public var payloadEncoding: MQTTPayloadEncoding
  public var retain: Bool

  public init(
    topic: String = "biu/status",
    payload: String = "offline",
    payloadEncoding: MQTTPayloadEncoding = .utf8,
    retain: Bool = false
  ) {
    self.topic = topic
    self.payload = payload
    self.payloadEncoding = payloadEncoding
    self.retain = retain
  }
}

public struct MQTTRequestConfiguration: Codable, Hashable, Sendable {
  public var protocolVersion: MQTTProtocolVersion
  public var clientID: String
  public var keepAliveSeconds: Int
  public var cleanSession: Bool
  /// MQTT 5 session expiry for a clean-start session.
  public var sessionExpirySeconds: UInt32?
  public var username: String?
  public var password: String?
  public var subscriptions: [MQTTSubscription]
  public var publish: MQTTPublishConfiguration?
  public var will: MQTTWillConfiguration?
  public var tls: MQTTTLSConfiguration?
  public var reconnect: MQTTReconnectConfiguration?

  public init(
    protocolVersion: MQTTProtocolVersion = .automatic,
    clientID: String = "biu-client",
    keepAliveSeconds: Int = 60,
    cleanSession: Bool = true,
    sessionExpirySeconds: UInt32? = nil,
    username: String? = nil,
    password: String? = nil,
    subscriptions: [MQTTSubscription] = [MQTTSubscription(topicFilter: "biu/events")],
    publish: MQTTPublishConfiguration? = MQTTPublishConfiguration(),
    will: MQTTWillConfiguration? = nil,
    tls: MQTTTLSConfiguration? = nil,
    reconnect: MQTTReconnectConfiguration? = nil
  ) {
    self.protocolVersion = protocolVersion
    self.clientID = clientID
    self.keepAliveSeconds = keepAliveSeconds
    self.cleanSession = cleanSession
    self.sessionExpirySeconds = sessionExpirySeconds
    self.username = username
    self.password = password
    self.subscriptions = subscriptions
    self.publish = publish
    self.will = will
    self.tls = tls
    self.reconnect = reconnect
  }

  /// Resolves the wire protocol selected by this configuration for an endpoint.
  /// Returns nil when the endpoint scheme is missing or is not an MQTT transport.
  public func effectiveProtocolVersion(for endpoint: String) -> MQTTProtocolVersion? {
    guard let scheme = URL(string: endpoint)?.scheme,
      let transport = MQTTEndpointTransport(scheme: scheme)
    else {
      return nil
    }
    return protocolVersion.effectiveVersion(for: transport)
  }

  public func validate(endpoint: String) throws {
    guard let url = URL(string: endpoint), let scheme = url.scheme,
      let endpointTransport = MQTTEndpointTransport(scheme: scheme), let host = url.host,
      !host.isEmpty
    else {
      throw BiuError.invalidURL(endpoint)
    }
    guard url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
      throw BiuError.validation("MQTT endpoint cannot contain credentials, query, or a fragment")
    }
    if endpointTransport.usesWebSocket {
      guard url.path.isEmpty || url.path == "/" || url.path.hasPrefix("/") else {
        throw BiuError.validation("MQTT WebSocket endpoint path must start with '/'")
      }
    } else {
      guard url.path.isEmpty || url.path == "/" else {
        throw BiuError.validation(
          "MQTT TCP/TLS endpoints cannot contain a path; use an MQTT WebSocket endpoint for paths"
        )
      }
    }
    if let port = url.port, !(1...65_535).contains(port) {
      throw BiuError.validation("MQTT endpoint port must be between 1 and 65535")
    }
    if let tls {
      guard endpointTransport.usesTLS else {
        throw BiuError.validation(
          "MQTT TLS settings require mqtts://, mqtt+wss://, or mqtt+quic://")
      }
      try Self.validateSecretReference(tls.caCertificate, name: "MQTT CA certificate")
      try Self.validateSecretReference(tls.clientIdentity, name: "MQTT client identity")
      try Self.validateSecretReference(
        tls.clientIdentityPassword, name: "MQTT client identity password")
      guard tls.clientIdentity != nil || tls.clientIdentityPassword == nil else {
        throw BiuError.validation("MQTT client identity password requires a client identity")
      }
      try Self.validateTLSServerName(tls.serverName)
    }
    if let reconnect {
      guard (1...10).contains(reconnect.maximumAttempts) else {
        throw BiuError.validation("MQTT reconnect attempts must be between 1 and 10")
      }
      guard (1...60).contains(reconnect.initialDelaySeconds) else {
        throw BiuError.validation("MQTT reconnect delay must be between 1 and 60 seconds")
      }
      guard (1...300).contains(reconnect.maximumDelaySeconds),
        reconnect.maximumDelaySeconds >= reconnect.initialDelaySeconds
      else {
        throw BiuError.validation(
          "MQTT maximum reconnect delay must be 1–300 seconds and at least the initial delay")
      }
      guard (1...100).contains(reconnect.maximumQueuedPublishes) else {
        throw BiuError.validation("MQTT queued publishes must be between 1 and 100")
      }
    }
    guard !clientID.isEmpty, !clientID.contains("\0"), clientID.utf8.count <= 65_535 else {
      throw BiuError.validation("MQTT client ID must contain 1–65535 UTF-8 bytes")
    }
    guard (1...65_535).contains(keepAliveSeconds) else {
      throw BiuError.validation("MQTT keep-alive must be between 1 and 65535 seconds")
    }
    let effectiveProtocolVersion = protocolVersion.effectiveVersion(for: endpointTransport)
    if effectiveProtocolVersion == .v311, sessionExpirySeconds != nil {
      throw BiuError.validation("MQTT session expiry requires MQTT 5.0")
    }
    if effectiveProtocolVersion == .v5, !cleanSession, sessionExpirySeconds != nil {
      throw BiuError.validation(
        "MQTT persistent sessions use maximum expiry; enable clean start to set a custom expiry")
    }
    if let username { try Self.validateUTF8Field(username, name: "MQTT username") }
    if let password { try Self.validateUTF8Field(password, name: "MQTT password") }

    var hasEnabledSubscription = false
    var subscriptionFilters = Set<String>()
    for subscription in subscriptions where subscription.enabled {
      let filter = subscription.topicFilter.trimmingCharacters(in: .whitespacesAndNewlines)
      guard filter == subscription.topicFilter else {
        throw BiuError.validation("MQTT subscription filter cannot start or end with whitespace")
      }
      try Self.validateTopicFilter(filter)
      guard subscriptionFilters.insert(filter).inserted else {
        throw BiuError.validation("Duplicate MQTT subscription filter '\(filter)'")
      }
      hasEnabledSubscription = true
    }
    if let publish {
      try Self.validateTopicName(publish.topic)
      if publish.payloadEncoding == .base64 && Data(base64Encoded: publish.payload) == nil {
        throw BiuError.validation("MQTT publish payload is not valid Base64")
      }
    }
    if let will {
      try Self.validateTopicName(will.topic)
      if will.payloadEncoding == .base64 && Data(base64Encoded: will.payload) == nil {
        throw BiuError.validation("MQTT Last Will payload is not valid Base64")
      }
    }
    guard hasEnabledSubscription || publish != nil || will != nil else {
      throw BiuError.validation(
        "MQTT request must contain a subscription, publish message, or Last Will")
    }
  }

  public func prepared(
    endpoint: String, environment: Environment? = nil,
    requestVariables: [String: String] = [:],
    workspaceDefaults: [String: String] = [:], runtimeOverrides: [String: String] = [:],
    secretLookup: @escaping VariableResolver.SecretLookup = { _ in nil }
  ) throws -> PreparedMQTTRequest {
    let resolver = VariableResolver()
    let scopes = [
      runtimeOverrides, requestVariables, environment?.values ?? [:], workspaceDefaults,
    ]
    let resolvedEndpoint = try resolver.resolve(
      endpoint, scopes: scopes, secretLookup: secretLookup)
    var resolved = self
    resolved.clientID = try resolver.resolve(clientID, scopes: scopes, secretLookup: secretLookup)
    resolved.username = try username.map {
      try resolver.resolve($0, scopes: scopes, secretLookup: secretLookup)
    }
    resolved.password = try password.map {
      try resolver.resolve($0, scopes: scopes, secretLookup: secretLookup)
    }
    resolved.subscriptions = try subscriptions.map { subscription in
      var resolvedSubscription = subscription
      resolvedSubscription.topicFilter = try resolver.resolve(
        subscription.topicFilter, scopes: scopes, secretLookup: secretLookup)
      return resolvedSubscription
    }
    var publishContainsSecret = false
    resolved.publish = try publish.map { publish in
      var resolvedPublish = publish
      resolvedPublish.topic = try resolver.resolve(
        publish.topic, scopes: scopes, secretLookup: secretLookup)
      let resolvedPayload = try resolver.resolveWithSecretUsage(
        publish.payload, scopes: scopes, secretLookup: secretLookup)
      resolvedPublish.payload = resolvedPayload.value
      publishContainsSecret = resolvedPayload.containsSecret
      return resolvedPublish
    }
    var willContainsSecret = false
    resolved.will = try will.map { will in
      var resolvedWill = will
      resolvedWill.topic = try resolver.resolve(
        will.topic, scopes: scopes, secretLookup: secretLookup)
      let resolvedPayload = try resolver.resolveWithSecretUsage(
        will.payload, scopes: scopes, secretLookup: secretLookup)
      resolvedWill.payload = resolvedPayload.value
      willContainsSecret = resolvedPayload.containsSecret
      return resolvedWill
    }
    try resolved.validate(endpoint: resolvedEndpoint)

    let preparedSubscriptions = resolved.subscriptions.filter(\.enabled).map {
      PreparedMQTTSubscription(topicFilter: $0.topicFilter, qos: $0.qos)
    }
    let preparedPublish = try resolved.publish.map { publish in
      let payload: Data
      switch publish.payloadEncoding {
      case .utf8:
        payload = Data(publish.payload.utf8)
      case .base64:
        guard let decoded = Data(base64Encoded: publish.payload) else {
          throw BiuError.validation("MQTT publish payload is not valid Base64")
        }
        payload = decoded
      }
      return PreparedMQTTPublish(
        topic: publish.topic, payload: payload, qos: publish.qos, retain: publish.retain,
        isSensitive: publishContainsSecret)
    }
    let preparedWill = try resolved.will.map { will in
      let payload: Data
      switch will.payloadEncoding {
      case .utf8:
        payload = Data(will.payload.utf8)
      case .base64:
        guard let decoded = Data(base64Encoded: will.payload) else {
          throw BiuError.validation("MQTT Last Will payload is not valid Base64")
        }
        payload = decoded
      }
      return PreparedMQTTWill(
        topic: will.topic, payload: payload, retain: will.retain, isSensitive: willContainsSecret)
    }
    let preparedTLS = try tls.map { tls in
      let caCertificate = try Self.resolveTLSSecretData(
        tls.caCertificate, name: "MQTT CA certificate", resolver: resolver, scopes: scopes,
        secretLookup: secretLookup)
      let clientIdentity = try Self.resolveTLSSecretData(
        tls.clientIdentity, name: "MQTT client identity", resolver: resolver, scopes: scopes,
        secretLookup: secretLookup)
      let clientIdentityPassword = try tls.clientIdentityPassword.map {
        try resolver.resolveWithSecretUsage($0, scopes: scopes, secretLookup: secretLookup).value
      }
      let serverName = try tls.serverName.map {
        try resolver.resolveWithSecretUsage($0, scopes: scopes, secretLookup: secretLookup).value
      }
      try Self.validateTLSServerName(serverName)
      return PreparedMQTTTLSConfiguration(
        serverName: serverName, caCertificate: caCertificate, clientIdentity: clientIdentity,
        clientIdentityPassword: clientIdentityPassword)
    }
    guard let endpointURL = URL(string: resolvedEndpoint),
      let endpointScheme = endpointURL.scheme,
      let endpointTransport = MQTTEndpointTransport(scheme: endpointScheme)
    else {
      throw BiuError.invalidURL(resolvedEndpoint)
    }
    let effectiveProtocolVersion = resolved.protocolVersion.effectiveVersion(
      for: endpointTransport)
    return PreparedMQTTRequest(
      endpoint: endpointURL, protocolVersion: effectiveProtocolVersion,
      clientID: resolved.clientID, keepAliveSeconds: resolved.keepAliveSeconds,
      cleanSession: resolved.cleanSession, sessionExpirySeconds: resolved.sessionExpirySeconds,
      username: resolved.username, password: resolved.password,
      subscriptions: preparedSubscriptions, publish: preparedPublish, will: preparedWill,
      tls: preparedTLS, reconnect: resolved.reconnect)
  }

  private static func validateSecretReference(_ value: String?, name: String) throws {
    guard let value else { return }
    let prefix = "{{secret:"
    guard value.hasPrefix(prefix), value.hasSuffix("}}") else {
      throw BiuError.validation("\(name) must use a Keychain secret reference")
    }
    let secretName = value.dropFirst(prefix.count).dropLast(2)
    guard !secretName.isEmpty, !secretName.contains("{") && !secretName.contains("}") else {
      throw BiuError.validation("\(name) must use a valid Keychain secret reference")
    }
  }

  private static func validateTLSServerName(_ value: String?) throws {
    guard let value else { return }
    guard !value.isEmpty, !value.contains("\0"), value.utf8.count <= 255 else {
      throw BiuError.validation("MQTT TLS server name must contain 1–255 UTF-8 bytes")
    }
  }

  private static func resolveTLSSecretData(
    _ reference: String?, name: String, resolver: VariableResolver, scopes: [[String: String]],
    secretLookup: @escaping VariableResolver.SecretLookup
  ) throws -> Data? {
    guard let reference else { return nil }
    let resolved = try resolver.resolveWithSecretUsage(
      reference, scopes: scopes, secretLookup: secretLookup
    ).value
    guard let data = Data(base64Encoded: resolved) else {
      throw BiuError.validation("\(name) Keychain value must be Base64-encoded data")
    }
    return data
  }

  private static func validateUTF8Field(_ value: String, name: String) throws {
    guard !value.contains("\0"), value.utf8.count <= 65_535 else {
      throw BiuError.validation("\(name) must contain at most 65535 UTF-8 bytes")
    }
  }

  private static func validateTopicName(_ topic: String) throws {
    guard !topic.isEmpty, !topic.contains("\0"), !topic.contains("+"), !topic.contains("#"),
      topic.utf8.count <= 65_535
    else {
      throw BiuError.validation("MQTT publish topic must be a non-wildcard topic name")
    }
  }

  private static func validateTopicFilter(_ filter: String) throws {
    guard !filter.isEmpty, !filter.contains("\0"), filter.utf8.count <= 65_535 else {
      throw BiuError.validation("MQTT subscription filter is invalid")
    }
    let levels = filter.split(separator: "/", omittingEmptySubsequences: false)
    for (index, level) in levels.enumerated() {
      if level == "#" {
        guard index == levels.count - 1 else {
          throw BiuError.validation("MQTT '#' wildcard must be the final topic level")
        }
      } else if level.contains("+") || level.contains("#") {
        guard level == "+" else {
          throw BiuError.validation("MQTT wildcards must occupy a complete topic level")
        }
      }
    }
  }
}

public struct PreparedMQTTSubscription: Sendable, Hashable {
  public let topicFilter: String
  public let qos: MQTTQoSLevel

  public init(topicFilter: String, qos: MQTTQoSLevel) {
    self.topicFilter = topicFilter
    self.qos = qos
  }
}

public struct PreparedMQTTPublish: Sendable, Hashable {
  public let topic: String
  public let payload: Data
  public let qos: MQTTQoSLevel
  public let retain: Bool
  public let isSensitive: Bool

  public init(
    topic: String, payload: Data, qos: MQTTQoSLevel, retain: Bool, isSensitive: Bool
  ) {
    self.topic = topic
    self.payload = payload
    self.qos = qos
    self.retain = retain
    self.isSensitive = isSensitive
  }

  public init(topic: String, payload: Data, qos: MQTTQoSLevel, retain: Bool) {
    self.init(topic: topic, payload: payload, qos: qos, retain: retain, isSensitive: false)
  }
}

public struct PreparedMQTTWill: Sendable, Hashable {
  public let topic: String
  public let payload: Data
  public let retain: Bool
  public let isSensitive: Bool

  public init(topic: String, payload: Data, retain: Bool, isSensitive: Bool = false) {
    self.topic = topic
    self.payload = payload
    self.retain = retain
    self.isSensitive = isSensitive
  }
}

public struct PreparedMQTTTLSConfiguration: Sendable, Hashable {
  public let serverName: String?
  public let caCertificate: Data?
  public let clientIdentity: Data?
  public let clientIdentityPassword: String?

  public init(
    serverName: String? = nil, caCertificate: Data? = nil, clientIdentity: Data? = nil,
    clientIdentityPassword: String? = nil
  ) {
    self.serverName = serverName
    self.caCertificate = caCertificate
    self.clientIdentity = clientIdentity
    self.clientIdentityPassword = clientIdentityPassword
  }
}

public struct PreparedMQTTRequest: Sendable, Hashable {
  public let endpoint: URL
  public let protocolVersion: MQTTProtocolVersion
  public let clientID: String
  public let keepAliveSeconds: Int
  public let cleanSession: Bool
  public let sessionExpirySeconds: UInt32?
  public let username: String?
  public let password: String?
  public let subscriptions: [PreparedMQTTSubscription]
  public let publish: PreparedMQTTPublish?
  public let will: PreparedMQTTWill?
  public let tls: PreparedMQTTTLSConfiguration?
  public let reconnect: MQTTReconnectConfiguration?

  public init(
    endpoint: URL, protocolVersion: MQTTProtocolVersion, clientID: String, keepAliveSeconds: Int,
    cleanSession: Bool, sessionExpirySeconds: UInt32? = nil,
    username: String?, password: String?,
    subscriptions: [PreparedMQTTSubscription], publish: PreparedMQTTPublish?,
    will: PreparedMQTTWill? = nil, tls: PreparedMQTTTLSConfiguration? = nil,
    reconnect: MQTTReconnectConfiguration? = nil
  ) {
    self.endpoint = endpoint
    self.protocolVersion = protocolVersion
    self.clientID = clientID
    self.keepAliveSeconds = keepAliveSeconds
    self.cleanSession = cleanSession
    self.sessionExpirySeconds = sessionExpirySeconds
    self.username = username
    self.password = password
    self.subscriptions = subscriptions
    self.publish = publish
    self.will = will
    self.tls = tls
    self.reconnect = reconnect
  }
}

public enum MQTTMessageDirection: String, Codable, Hashable, Sendable {
  case incoming
  case outgoing
  case system
}

public struct MQTTMessage: Identifiable, Codable, Hashable, Sendable {
  public let id: UUID
  public let direction: MQTTMessageDirection
  public let topic: String?
  public let payload: Data
  public let qos: MQTTQoSLevel?
  public let retain: Bool
  public let timestamp: Date
  public let errorMessage: String?

  public init(
    id: UUID = BiuID.uuidv7(), direction: MQTTMessageDirection, topic: String? = nil,
    payload: Data = Data(), qos: MQTTQoSLevel? = nil, retain: Bool = false,
    timestamp: Date = .now, errorMessage: String? = nil
  ) {
    self.id = id
    self.direction = direction
    self.topic = topic
    self.payload = payload
    self.qos = qos
    self.retain = retain
    self.timestamp = timestamp
    self.errorMessage = errorMessage
  }

  public var payloadPreview: String {
    let previewLimit = 16 * 1024
    let isTruncated = payload.count > previewLimit
    let previewData = Data(payload.prefix(previewLimit))
    let preview = String(data: previewData, encoding: .utf8) ?? previewData.base64EncodedString()
    return isTruncated ? "\(preview)\n… (\(payload.count) bytes total)" : preview
  }
}

public enum MQTTSessionState: String, Codable, Hashable, Sendable {
  case idle
  case connecting
  case reconnecting
  case connected
  case subscribed
  case stopping
  case failed
}
