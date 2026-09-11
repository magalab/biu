import Foundation

public enum GRPCSchemaKind: String, Codable, CaseIterable, Hashable, Sendable {
  case localProto = "local_proto"
  case serverReflection = "server_reflection"

  public var displayName: String {
    switch self {
    case .localProto: return "Proto files"
    case .serverReflection: return "Server Reflection"
    }
  }
}

public enum GRPCCallType: String, Codable, CaseIterable, Hashable, Sendable {
  case unary
  case clientStreaming = "client_streaming"
  case serverStreaming = "server_streaming"
  case bidirectionalStreaming = "bidirectional_streaming"

  public var isRequestStreaming: Bool {
    self == .clientStreaming || self == .bidirectionalStreaming
  }

  public var isResponseStreaming: Bool {
    self == .serverStreaming || self == .bidirectionalStreaming
  }

  public var isSupportedByCurrentClient: Bool {
    // Keep the product's currently executable RPC surface in one place so the editor and
    // execution coordinator cannot drift apart when another call type is added.
    switch self {
    case .unary, .clientStreaming, .serverStreaming:
      true
    case .bidirectionalStreaming:
      false
    }
  }
}

public struct GRPCMetadataField: Identifiable, Codable, Hashable, Sendable {
  public let id: UUID
  public var name: String
  public var value: String
  public var enabled: Bool
  public var isBinary: Bool

  public init(
    id: UUID = BiuID.uuidv7(), name: String, value: String = "", enabled: Bool = true,
    isBinary: Bool = false
  ) {
    self.id = id
    self.name = name
    self.value = value
    self.enabled = enabled
    self.isBinary = isBinary
  }

  private enum CodingKeys: String, CodingKey { case id, name, value, enabled, isBinary }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    name = try container.decode(String.self, forKey: .name)
    value = try container.decode(String.self, forKey: .value)
    enabled = try container.decode(Bool.self, forKey: .enabled)
    isBinary = try container.decode(Bool.self, forKey: .isBinary)
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encode(name, forKey: .name)
    try container.encode(value, forKey: .value)
    try container.encode(enabled, forKey: .enabled)
    try container.encode(isBinary, forKey: .isBinary)
  }
}

/// Optional gRPC server trust configuration.
///
/// A missing value means that HTTPS uses the operating system trust store. When a custom CA is
/// configured, the path points to a PEM certificate bundle selected by the user or stored
/// relative to the workspace. Certificate bytes are loaded only at execution time and are never
/// persisted in the request, snapshot, or history.
public struct GRPCTLSConfiguration: Codable, Hashable, Sendable {
  public var caCertificatePath: String?

  public init(caCertificatePath: String? = nil) {
    self.caCertificatePath = caCertificatePath
  }

  public func validate() throws {
    guard let path = caCertificatePath?.trimmingCharacters(in: .whitespacesAndNewlines),
      !path.isEmpty
    else {
      throw BiuError.validation("A custom gRPC CA certificate path is required")
    }
    guard !path.contains("\0"), !path.contains("\r"), !path.contains("\n") else {
      throw BiuError.validation("The custom gRPC CA certificate path is invalid")
    }
  }
}

public struct GRPCRequestConfiguration: Codable, Hashable, Sendable {
  public var endpoint: String
  public var schemaKind: GRPCSchemaKind
  public var protoFiles: [String]
  public var importPaths: [String]
  public var service: String?
  public var method: String?
  public var requestJSON: String
  public var deadlineMilliseconds: Int?
  public var metadata: [GRPCMetadataField]
  public var callType: GRPCCallType?
  public var schemaFingerprint: String?
  public var tls: GRPCTLSConfiguration?

  public init(
    endpoint: String = "http://localhost:50051",
    schemaKind: GRPCSchemaKind = .localProto,
    protoFiles: [String] = [],
    importPaths: [String] = [],
    service: String? = nil,
    method: String? = nil,
    requestJSON: String = "{}",
    deadlineMilliseconds: Int? = 10_000,
    metadata: [GRPCMetadataField] = [],
    callType: GRPCCallType? = nil,
    schemaFingerprint: String? = nil,
    tls: GRPCTLSConfiguration? = nil
  ) {
    self.endpoint = endpoint
    self.schemaKind = schemaKind
    self.protoFiles = protoFiles
    self.importPaths = importPaths
    self.service = service
    self.method = method
    self.requestJSON = requestJSON
    self.deadlineMilliseconds = deadlineMilliseconds
    self.metadata = metadata
    self.callType = callType
    self.schemaFingerprint = schemaFingerprint
    self.tls = tls
  }

  public var methodPath: String? {
    guard let service, !service.isEmpty, let method, !method.isEmpty else { return nil }
    return "/\(service)/\(method)"
  }

  public func validate() throws {
    guard let url = URL(string: endpoint), let scheme = url.scheme?.lowercased(),
      ["http", "https"].contains(scheme), url.host != nil
    else {
      throw BiuError.invalidURL(endpoint)
    }
    if let tls {
      try tls.validate()
      guard scheme == "https" else {
        throw BiuError.validation("Custom gRPC CA trust requires an https endpoint")
      }
    }
    switch schemaKind {
    case .localProto:
      guard !protoFiles.isEmpty else {
        throw BiuError.validation("At least one local proto file is required")
      }
    case .serverReflection:
      break
    }
    if let deadlineMilliseconds, deadlineMilliseconds <= 0 {
      throw BiuError.validation("gRPC deadline must be greater than zero")
    }
    for metadata in metadata where metadata.enabled {
      try Self.validateMetadataName(metadata.name, isBinary: metadata.isBinary)
      guard !metadata.value.contains("\r"), !metadata.value.contains("\n") else {
        throw BiuError.validation("gRPC metadata values cannot contain newlines")
      }
    }
  }

  public static func validateMetadataName(_ name: String, isBinary: Bool = false) throws {
    let normalized = name.lowercased()
    guard !normalized.isEmpty,
      normalized.unicodeScalars.allSatisfy({ scalar in
        scalar.value == 45 || scalar.value == 95 || scalar.value == 46
          || scalar.value >= 48 && scalar.value <= 57
          || scalar.value >= 97 && scalar.value <= 122
      }), !normalized.hasPrefix(":")
    else {
      throw BiuError.validation("Invalid gRPC metadata key '\(name)'")
    }
    if isBinary && !normalized.hasSuffix("-bin") {
      throw BiuError.validation("Binary gRPC metadata keys must end in -bin")
    }
    if !isBinary && normalized.hasSuffix("-bin") {
      throw BiuError.validation("Metadata keys ending in -bin must use binary values")
    }
    if normalized.hasPrefix("grpc-") {
      throw BiuError.validation("gRPC metadata keys beginning with grpc- are reserved")
    }
    guard !reservedTransportMetadataNames.contains(normalized) else {
      throw BiuError.validation("The gRPC transport metadata '\(name)' is reserved")
    }
  }

  public static let reservedTransportMetadataNames: Set<String> = [
    "connection", "content-type", "grpc-accept-encoding", "grpc-encoding", "grpc-message",
    "grpc-status", "grpc-status-details-bin", "grpc-timeout", "host", "keep-alive",
    "proxy-connection", "te", "transfer-encoding", "upgrade",
  ]
}

public enum GRPCStreamingLimits {
  /// Prevent an unbounded stream of small messages from overwhelming the response UI.
  public static let maximumResponseMessages = 10_000
}

public struct PreparedGRPCRequest: Sendable {
  public let endpoint: URL
  public let service: String?
  public let method: String?
  public let requestJSON: String
  public let metadata: [GRPCMetadataField]
  public let deadlineMilliseconds: Int?
  public let tls: GRPCTLSConfiguration?

  public init(
    endpoint: URL, service: String?, method: String?, requestJSON: String,
    metadata: [GRPCMetadataField], deadlineMilliseconds: Int?,
    tls: GRPCTLSConfiguration? = nil
  ) {
    self.endpoint = endpoint
    self.service = service
    self.method = method
    self.requestJSON = requestJSON
    self.metadata = metadata
    self.deadlineMilliseconds = deadlineMilliseconds
    self.tls = tls
  }
}
