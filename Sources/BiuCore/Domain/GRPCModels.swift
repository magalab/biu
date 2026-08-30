import Foundation

public enum GRPCSchemaKind: String, Codable, CaseIterable, Hashable, Sendable {
  case localProto = "local_proto"
  case descriptorSet = "descriptor_set"
  case serverReflection = "server_reflection"

  /// Descriptor sets remain readable for backward compatibility, but are not a user-facing
  /// schema source. Proto files and server reflection are the two supported request-panel flows.
  public static var allCases: [GRPCSchemaKind] { [.localProto, .serverReflection] }

  public var displayName: String {
    switch self {
    case .localProto: return "Proto files"
    case .descriptorSet: return "Descriptor set"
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
    id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? BiuID.uuidv7()
    name = try container.decode(String.self, forKey: .name)
    value = try container.decodeIfPresent(String.self, forKey: .value) ?? ""
    enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    isBinary = try container.decodeIfPresent(Bool.self, forKey: .isBinary) ?? name.hasSuffix("-bin")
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

public struct GRPCRequestConfiguration: Codable, Hashable, Sendable {
  public var endpoint: String
  public var schemaKind: GRPCSchemaKind
  public var protoFiles: [String]
  public var importPaths: [String]
  public var descriptorSetPath: String?
  public var service: String?
  public var method: String?
  public var requestJSON: String
  public var deadlineMilliseconds: Int?
  public var metadata: [GRPCMetadataField]
  public var callType: GRPCCallType?
  public var schemaFingerprint: String?

  public init(
    endpoint: String = "http://localhost:50051",
    schemaKind: GRPCSchemaKind = .localProto,
    protoFiles: [String] = [],
    importPaths: [String] = [],
    descriptorSetPath: String? = nil,
    service: String? = nil,
    method: String? = nil,
    requestJSON: String = "{}",
    deadlineMilliseconds: Int? = 10_000,
    metadata: [GRPCMetadataField] = [],
    callType: GRPCCallType? = nil,
    schemaFingerprint: String? = nil
  ) {
    self.endpoint = endpoint
    self.schemaKind = schemaKind
    self.protoFiles = protoFiles
    self.importPaths = importPaths
    self.descriptorSetPath = descriptorSetPath
    self.service = service
    self.method = method
    self.requestJSON = requestJSON
    self.deadlineMilliseconds = deadlineMilliseconds
    self.metadata = metadata
    self.callType = callType
    self.schemaFingerprint = schemaFingerprint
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
    switch schemaKind {
    case .localProto:
      guard !protoFiles.isEmpty else {
        throw BiuError.validation("At least one local proto file is required")
      }
    case .descriptorSet:
      guard let descriptorSetPath, !descriptorSetPath.isEmpty else {
        throw BiuError.validation("A descriptor set path is required")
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

public struct PreparedGRPCRequest: Sendable {
  public let endpoint: URL
  public let service: String?
  public let method: String?
  public let requestJSON: String
  public let metadata: [GRPCMetadataField]
  public let deadlineMilliseconds: Int?

  public init(
    endpoint: URL, service: String?, method: String?, requestJSON: String,
    metadata: [GRPCMetadataField], deadlineMilliseconds: Int?
  ) {
    self.endpoint = endpoint
    self.service = service
    self.method = method
    self.requestJSON = requestJSON
    self.metadata = metadata
    self.deadlineMilliseconds = deadlineMilliseconds
  }
}
