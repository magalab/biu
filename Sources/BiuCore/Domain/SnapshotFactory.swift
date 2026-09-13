import CryptoKit
import Foundation

public struct SnapshotFactory: Sendable {
  public init() {}

  public func make(for request: RequestDocument, environment: String? = nil) throws
    -> ExecutionSnapshot
  {
    try make(for: request, environmentName: environment)
  }

  public func make(
    for request: RequestDocument, preparedRequest: PreparedRequest? = nil,
    preparedMQTTRequest: PreparedMQTTRequest? = nil,
    environment: Environment? = nil, environmentName: String? = nil,
    secretValues: [String] = [], cookieNames: [String] = [],
    transport: SnapshotTransportSettings = .init()
  ) throws -> ExecutionSnapshot {
    let data = try JSONEncoder().encode(request)
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    let environmentHash: String?
    if let environment {
      let environmentData = try JSONEncoder().encode(
        environment.values.sorted(by: { $0.key < $1.key }).map { [$0.key, $0.value] })
      environmentHash = Self.digest(environmentData)
    } else {
      environmentHash = nil
    }
    let snapshotMethod = request.requestProtocol == .grpc ? .get : request.method
    let mqttSnapshot: MQTTExecutionSnapshot?
    if let preparedMQTTRequest {
      let publish = preparedMQTTRequest.publish
      let will = preparedMQTTRequest.will
      mqttSnapshot = MQTTExecutionSnapshot(
        protocolVersion: preparedMQTTRequest.protocolVersion,
        clientID: Redactor().redact(preparedMQTTRequest.clientID, secrets: secretValues),
        subscriptionCount: preparedMQTTRequest.subscriptions.count,
        publishTopic: publish.map {
          Redactor().redact($0.topic, secrets: secretValues)
        },
        publishPayloadByteCount: publish?.payload.count,
        publishPayloadSHA256: publish.map { Self.digest($0.payload) },
        cleanSession: preparedMQTTRequest.cleanSession,
        sessionExpirySeconds: preparedMQTTRequest.sessionExpirySeconds,
        willTopic: will.map { Redactor().redact($0.topic, secrets: secretValues) },
        willPayloadByteCount: will?.payload.count,
        willPayloadSHA256: will.map { Self.digest($0.payload) },
        willRetain: will?.retain)
    } else if request.requestProtocol == .mqtt, let configuration = request.mqtt {
      let protocolVersion =
        // This fallback only covers an invalid intermediate request; runtime execution supplies
        // a prepared request with a resolved protocol version.
        configuration.effectiveProtocolVersion(for: request.url)
        ?? configuration.protocolVersion
      let publish = configuration.publish
      let will = configuration.will
      let willPayload = will.flatMap {
        Self.payloadData($0.payload, encoding: $0.payloadEncoding)
      }
      mqttSnapshot = MQTTExecutionSnapshot(
        protocolVersion: protocolVersion,
        clientID: Redactor().redact(configuration.clientID, secrets: secretValues),
        subscriptionCount: configuration.subscriptions.filter(\.enabled).count,
        publishTopic: publish.map {
          Redactor().redact($0.topic, secrets: secretValues)
        },
        publishPayloadByteCount: publish.map { Data($0.payload.utf8).count },
        publishPayloadSHA256: publish.map { Self.digest($0.payload) },
        cleanSession: configuration.cleanSession,
        sessionExpirySeconds: configuration.sessionExpirySeconds,
        willTopic: will.map { Redactor().redact($0.topic, secrets: secretValues) },
        willPayloadByteCount: willPayload?.count,
        willPayloadSHA256: willPayload.map(Self.digest),
        willRetain: will?.retain)
    } else {
      mqttSnapshot = nil
    }
    let resolvedRequest = preparedRequest.map {
      let redactor = Redactor()
      let headers = Dictionary(
        uniqueKeysWithValues: $0.headers.map { key, value in
          let sensitive = Self.isSensitiveHeader(key)
          return (
            key,
            sensitive ? "<redacted>" : redactor.redact(value, secrets: secretValues)
          )
        })
      return ResolvedRequestSnapshot(
        method: $0.method,
        url: Self.sanitizeURL($0.url.absoluteString, secretValues: secretValues),
        headers: headers,
        bodyByteCount: $0.body?.count ?? 0,
        bodySHA256: $0.body.map(Self.digest),
        contentType: $0.contentType)
    }
    return ExecutionSnapshot(
      requestID: request.id,
      requestHash: digest,
      protocolName: request.protocolName,
      method: snapshotMethod,
      url: Self.sanitizeURL(request.url, secretValues: secretValues),
      rpcService: request.grpc?.service,
      rpcMethod: request.grpc?.method,
      schemaFingerprint: request.grpc?.schemaFingerprint ?? request.graphql?.schema?.fingerprint,
      environment: environmentName,
      environmentHash: environmentHash,
      resolvedRequest: resolvedRequest,
      cookieNames: cookieNames.sorted(),
      transport: transport,
      appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        ?? BiuProductInfo.version,
      mqtt: mqttSnapshot)
  }

  private static func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  private static func digest(_ value: String) -> String {
    digest(Data(value.utf8))
  }

  private static func payloadData(_ value: String, encoding: MQTTPayloadEncoding) -> Data? {
    switch encoding {
    case .utf8:
      return Data(value.utf8)
    case .base64:
      return Data(base64Encoded: value)
    }
  }

  private static func isSensitiveHeader(_ name: String) -> Bool {
    let normalized = name.lowercased()
    return normalized == "authorization" || normalized == "cookie"
      || normalized == "proxy-authorization" || normalized == "x-api-key"
      || normalized == "api-key" || normalized.hasPrefix("x-secret-")
  }

  private static func sanitizeURL(_ value: String, secretValues: [String]) -> String {
    Redactor().redactURL(value, secrets: secretValues)
  }
}
