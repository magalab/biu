import Foundation

public struct PreparedRequest: Sendable {
  public var id: UUID
  public var method: HTTPMethod
  public var url: URL
  public var headers: [String: String]
  public var body: Data?
  public var contentType: String?
  public var webSocketSubprotocols: [String]

  public init(
    id: UUID, method: HTTPMethod, url: URL, headers: [String: String], body: Data?,
    contentType: String? = nil, webSocketSubprotocols: [String] = []
  ) {
    self.id = id
    self.method = method
    self.url = url
    self.headers = headers
    self.body = body
    self.contentType = contentType
    self.webSocketSubprotocols = webSocketSubprotocols
  }
}

public struct ResolvedRequestSnapshot: Codable, Hashable, Sendable {
  public let method: HTTPMethod
  public let url: String
  public let headers: [String: String]
  public let bodyByteCount: Int
  public let bodySHA256: String?
  public let contentType: String?

  public init(
    method: HTTPMethod, url: String, headers: [String: String], bodyByteCount: Int,
    bodySHA256: String?, contentType: String?
  ) {
    self.method = method
    self.url = url
    self.headers = headers
    self.bodyByteCount = bodyByteCount
    self.bodySHA256 = bodySHA256
    self.contentType = contentType
  }
}

public struct SnapshotTransportSettings: Codable, Hashable, Sendable {
  public let timeout: TimeInterval
  public let proxyHost: String?
  public let proxyPort: Int?
  public let redirectPolicy: String
  public let tlsPolicy: String

  public init(
    timeout: TimeInterval = 30, proxyHost: String? = nil, proxyPort: Int? = nil,
    redirectPolicy: String = "follow", tlsPolicy: String = "system"
  ) {
    self.timeout = timeout
    self.proxyHost = proxyHost
    self.proxyPort = proxyPort
    self.redirectPolicy = redirectPolicy
    self.tlsPolicy = tlsPolicy
  }
}

public struct MQTTExecutionSnapshot: Codable, Hashable, Sendable {
  public let protocolVersion: MQTTProtocolVersion
  public let clientID: String
  public let subscriptionCount: Int
  public let publishTopic: String?
  public let publishPayloadByteCount: Int?
  public let publishPayloadSHA256: String?
  public let cleanSession: Bool?
  public let sessionExpirySeconds: UInt32?
  public let willTopic: String?
  public let willPayloadByteCount: Int?
  public let willPayloadSHA256: String?
  public let willRetain: Bool?

  public init(
    protocolVersion: MQTTProtocolVersion, clientID: String, subscriptionCount: Int,
    publishTopic: String?, publishPayloadByteCount: Int?, publishPayloadSHA256: String?,
    cleanSession: Bool? = nil, sessionExpirySeconds: UInt32? = nil,
    willTopic: String? = nil, willPayloadByteCount: Int? = nil,
    willPayloadSHA256: String? = nil, willRetain: Bool? = nil
  ) {
    self.protocolVersion = protocolVersion
    self.clientID = clientID
    self.subscriptionCount = subscriptionCount
    self.publishTopic = publishTopic
    self.publishPayloadByteCount = publishPayloadByteCount
    self.publishPayloadSHA256 = publishPayloadSHA256
    self.cleanSession = cleanSession
    self.sessionExpirySeconds = sessionExpirySeconds
    self.willTopic = willTopic
    self.willPayloadByteCount = willPayloadByteCount
    self.willPayloadSHA256 = willPayloadSHA256
    self.willRetain = willRetain
  }
}

public struct ExecutionSnapshot: Codable, Hashable, Sendable {
  public var runID: UUID
  public var attemptID: UUID
  public var requestID: UUID
  public var requestHash: String
  public var protocolName: String
  public var method: HTTPMethod
  public var url: String
  public var rpcService: String?
  public var rpcMethod: String?
  public var schemaFingerprint: String?
  public var environment: String?
  public var environmentHash: String?
  public var resolvedRequest: ResolvedRequestSnapshot?
  public var cookieNames: [String]
  public var transport: SnapshotTransportSettings
  public var appVersion: String
  public var responseIsTruncated: Bool
  public var startedAt: Date
  public var mqtt: MQTTExecutionSnapshot?

  public init(
    runID: UUID = BiuID.uuidv7(), attemptID: UUID = BiuID.uuidv7(), requestID: UUID,
    requestHash: String, protocolName: String = "http", method: HTTPMethod, url: String,
    rpcService: String? = nil, rpcMethod: String? = nil, schemaFingerprint: String? = nil,
    environment: String?,
    environmentHash: String? = nil, resolvedRequest: ResolvedRequestSnapshot? = nil,
    cookieNames: [String] = [], transport: SnapshotTransportSettings = .init(),
    appVersion: String = BiuProductInfo.version, responseIsTruncated: Bool = false,
    startedAt: Date = .now, mqtt: MQTTExecutionSnapshot? = nil
  ) {
    self.runID = runID
    self.attemptID = attemptID
    self.requestID = requestID
    self.requestHash = requestHash
    self.protocolName = protocolName
    self.method = method
    self.url = url
    self.rpcService = rpcService
    self.rpcMethod = rpcMethod
    self.schemaFingerprint = schemaFingerprint
    self.environment = environment
    self.environmentHash = environmentHash
    self.resolvedRequest = resolvedRequest
    self.cookieNames = cookieNames
    self.transport = transport
    self.appVersion = appVersion
    self.responseIsTruncated = responseIsTruncated
    self.startedAt = startedAt
    self.mqtt = mqtt
  }

  private enum CodingKeys: String, CodingKey {
    case runID, attemptID, requestID, requestHash, protocolName, method, url, rpcService, rpcMethod,
      schemaFingerprint, environment, environmentHash
    case resolvedRequest, cookieNames, transport, appVersion, responseIsTruncated, startedAt
    case mqtt
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    runID = try container.decode(UUID.self, forKey: .runID)
    attemptID = try container.decode(UUID.self, forKey: .attemptID)
    requestID = try container.decode(UUID.self, forKey: .requestID)
    requestHash = try container.decode(String.self, forKey: .requestHash)
    protocolName = try container.decode(String.self, forKey: .protocolName)
    method = try container.decode(HTTPMethod.self, forKey: .method)
    url = try container.decode(String.self, forKey: .url)
    rpcService = try container.decodeIfPresent(String.self, forKey: .rpcService)
    rpcMethod = try container.decodeIfPresent(String.self, forKey: .rpcMethod)
    schemaFingerprint = try container.decodeIfPresent(String.self, forKey: .schemaFingerprint)
    environment = try container.decodeIfPresent(String.self, forKey: .environment)
    environmentHash = try container.decodeIfPresent(String.self, forKey: .environmentHash)
    resolvedRequest = try container.decodeIfPresent(
      ResolvedRequestSnapshot.self, forKey: .resolvedRequest)
    cookieNames = try container.decode([String].self, forKey: .cookieNames)
    transport = try container.decode(SnapshotTransportSettings.self, forKey: .transport)
    appVersion = try container.decode(String.self, forKey: .appVersion)
    responseIsTruncated = try container.decode(Bool.self, forKey: .responseIsTruncated)
    startedAt = try container.decode(Date.self, forKey: .startedAt)
    mqtt = try container.decodeIfPresent(MQTTExecutionSnapshot.self, forKey: .mqtt)
  }

  public func withResponseTruncated(_ value: Bool) -> ExecutionSnapshot {
    var copy = self
    copy.responseIsTruncated = value
    return copy
  }
}
