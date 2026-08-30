import Foundation

public enum HTTPMethod: String, Codable, CaseIterable, Sendable {
  case get = "GET"
  case post = "POST"
  case put = "PUT"
  case patch = "PATCH"
  case delete = "DELETE"
  case head = "HEAD"
  case options = "OPTIONS"
}

public enum RequestProtocol: String, Codable, CaseIterable, Hashable, Sendable {
  case http
  case sse
  case websocket
  case grpc

  public var displayName: String {
    switch self {
    case .http: return "HTTP"
    case .sse: return "SSE"
    case .websocket: return "WebSocket"
    case .grpc: return "gRPC"
    }
  }

}

public enum BiuID {
  public static func uuidv7(now: Date = .now) -> UUID {
    var bytes = [UInt8](repeating: 0, count: 16)
    var milliseconds = UInt64(max(0, now.timeIntervalSince1970 * 1000))
    for index in stride(from: 5, through: 0, by: -1) {
      bytes[index] = UInt8(milliseconds & 0xff)
      milliseconds >>= 8
    }
    var generator = SystemRandomNumberGenerator()
    for index in 6..<16 { bytes[index] = UInt8.random(in: 0...255, using: &generator) }
    bytes[6] = (bytes[6] & 0x0f) | 0x70
    bytes[8] = (bytes[8] & 0x3f) | 0x80
    return UUID(
      uuid: (
        bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8],
        bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
      ))
  }
}

public struct HeaderField: Identifiable, Codable, Hashable, Sendable {
  public let id: UUID
  public var name: String
  public var value: String
  public var enabled: Bool

  public init(id: UUID = BiuID.uuidv7(), name: String, value: String, enabled: Bool = true) {
    self.id = id
    self.name = name
    self.value = value
    self.enabled = enabled
  }

  private enum CodingKeys: String, CodingKey { case id, name, value, enabled }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? BiuID.uuidv7()
    name = try container.decode(String.self, forKey: .name)
    value = try container.decode(String.self, forKey: .value)
    enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encode(name, forKey: .name)
    try container.encode(value, forKey: .value)
    try container.encode(enabled, forKey: .enabled)
  }
}

public enum RequestHeaderDefaults {
  public static let acceptName = "Accept"
  public static let acceptValue = "*/*"
  public static let userAgentName = "User-Agent"

  public static func isAccept(_ name: String) -> Bool {
    name.trimmingCharacters(in: .whitespacesAndNewlines)
      .caseInsensitiveCompare(acceptName) == .orderedSame
  }

  public static func isUserAgent(_ name: String) -> Bool {
    name.trimmingCharacters(in: .whitespacesAndNewlines)
      .caseInsensitiveCompare(userAgentName) == .orderedSame
  }
}

public struct FormField: Identifiable, Codable, Hashable, Sendable {
  public let id: UUID
  public var name: String
  public var value: String
  public var enabled: Bool

  public init(
    id: UUID = BiuID.uuidv7(), name: String, value: String = "", enabled: Bool = true
  ) {
    self.id = id
    self.name = name
    self.value = value
    self.enabled = enabled
  }

  private enum CodingKeys: String, CodingKey { case id, name, value, enabled }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? BiuID.uuidv7()
    name = try container.decode(String.self, forKey: .name)
    value = try container.decodeIfPresent(String.self, forKey: .value) ?? ""
    enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encode(name, forKey: .name)
    try container.encode(value, forKey: .value)
    try container.encode(enabled, forKey: .enabled)
  }
}

public enum RequestBody: Codable, Hashable, Sendable {
  case none
  case text(String, contentType: String?)
  case json(String)
  case form([FormField])
  case multipart([MultipartPart])

  private enum CodingKeys: String, CodingKey { case kind, value, contentType, fields, parts }
  private enum Kind: String, Codable { case none, text, json, form, multipart }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    switch try c.decode(Kind.self, forKey: .kind) {
    case .none: self = .none
    case .text:
      self = .text(
        try c.decode(String.self, forKey: .value),
        contentType: try c.decodeIfPresent(String.self, forKey: .contentType))
    case .json: self = .json(try c.decode(String.self, forKey: .value))
    case .form:
      if let fields = try? c.decode([FormField].self, forKey: .fields) {
        self = .form(fields)
      } else {
        let legacy = try c.decode([String: String].self, forKey: .fields)
        self = .form(
          legacy.map { FormField(name: $0.key, value: $0.value) }
            .sorted { $0.name < $1.name })
      }
    case .multipart: self = .multipart(try c.decode([MultipartPart].self, forKey: .parts))
    }
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .none: try c.encode(Kind.none, forKey: .kind)
    case .text(let value, let contentType):
      try c.encode(Kind.text, forKey: .kind)
      try c.encode(value, forKey: .value)
      try c.encodeIfPresent(contentType, forKey: .contentType)
    case .json(let value):
      try c.encode(Kind.json, forKey: .kind)
      try c.encode(value, forKey: .value)
    case .form(let fields):
      try c.encode(Kind.form, forKey: .kind)
      try c.encode(fields, forKey: .fields)
    case .multipart(let parts):
      try c.encode(Kind.multipart, forKey: .kind)
      try c.encode(parts, forKey: .parts)
    }
  }
}

public struct MultipartPart: Identifiable, Codable, Hashable, Sendable {
  public let id: UUID
  public var name: String
  public var value: String?
  public var filePath: String?
  public var contentType: String?
  public var valueKind: String?
  public var enabled: Bool

  public init(
    id: UUID = BiuID.uuidv7(), name: String, value: String? = nil, filePath: String? = nil,
    contentType: String? = nil,
    valueKind: String? = nil, enabled: Bool = true
  ) {
    self.id = id
    self.name = name
    self.value = value
    self.filePath = filePath
    self.contentType = contentType
    self.valueKind = valueKind
    self.enabled = enabled
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, value, filePath, contentType, valueKind, enabled
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? BiuID.uuidv7()
    name = try container.decode(String.self, forKey: .name)
    value = try container.decodeIfPresent(String.self, forKey: .value)
    filePath = try container.decodeIfPresent(String.self, forKey: .filePath)
    contentType = try container.decodeIfPresent(String.self, forKey: .contentType)
    valueKind = try container.decodeIfPresent(String.self, forKey: .valueKind)
    enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encode(name, forKey: .name)
    try container.encodeIfPresent(value, forKey: .value)
    try container.encodeIfPresent(filePath, forKey: .filePath)
    try container.encodeIfPresent(contentType, forKey: .contentType)
    try container.encodeIfPresent(valueKind, forKey: .valueKind)
    try container.encode(enabled, forKey: .enabled)
  }
}

public struct AuthDefinition: Codable, Hashable, Sendable {
  private enum CodingKeys: String, CodingKey {
    case kind, token, username, password, key, value, location, enabled
  }

  public var kind: String
  public var token: String?
  public var username: String?
  public var password: String?
  public var key: String?
  public var value: String?
  public var location: String?
  public var enabled: Bool

  public init(
    kind: String = "none", token: String? = nil, username: String? = nil, password: String? = nil,
    key: String? = nil, value: String? = nil, location: String? = nil, enabled: Bool = true
  ) {
    self.kind = kind
    self.token = token
    self.username = username
    self.password = password
    self.key = key
    self.value = value
    self.location = location
    self.enabled = enabled
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? "none"
    token = try container.decodeIfPresent(String.self, forKey: .token)
    username = try container.decodeIfPresent(String.self, forKey: .username)
    password = try container.decodeIfPresent(String.self, forKey: .password)
    key = try container.decodeIfPresent(String.self, forKey: .key)
    value = try container.decodeIfPresent(String.self, forKey: .value)
    location = try container.decodeIfPresent(String.self, forKey: .location)
    enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(kind, forKey: .kind)
    try container.encodeIfPresent(token, forKey: .token)
    try container.encodeIfPresent(username, forKey: .username)
    try container.encodeIfPresent(password, forKey: .password)
    try container.encodeIfPresent(key, forKey: .key)
    try container.encodeIfPresent(value, forKey: .value)
    try container.encodeIfPresent(location, forKey: .location)
    try container.encode(enabled, forKey: .enabled)
  }
}

public struct Assertion: Codable, Hashable, Identifiable, Sendable {
  public let id: UUID
  public var target: String
  public var path: String?
  public var operatorName: String
  public var value: String

  public init(
    id: UUID = BiuID.uuidv7(), target: String, path: String? = nil, operatorName: String,
    value: String
  ) {
    self.id = id
    self.target = target
    self.path = path
    self.operatorName = operatorName
    self.value = value
  }

  private enum CodingKeys: String, CodingKey { case id, target, path, operatorName, value }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? BiuID.uuidv7()
    target = try container.decode(String.self, forKey: .target)
    path = try container.decodeIfPresent(String.self, forKey: .path)
    operatorName = try container.decode(String.self, forKey: .operatorName)
    value = try container.decode(String.self, forKey: .value)
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encode(target, forKey: .target)
    try container.encodeIfPresent(path, forKey: .path)
    try container.encode(operatorName, forKey: .operatorName)
    try container.encode(value, forKey: .value)
  }
}

public struct RequestDocument: Codable, Hashable, Sendable {
  public var id: UUID
  public var name: String
  public var protocolName: String
  public var method: HTTPMethod
  public var url: String
  public var queryParameters: [QueryParameter]
  public var headers: [HeaderField]
  public var auth: AuthDefinition
  public var body: RequestBody
  public var variables: [String: String]
  public var assertions: [Assertion]
  public var webSocketSubprotocols: [String]
  public var grpc: GRPCRequestConfiguration?

  public var requestProtocol: RequestProtocol? {
    RequestProtocol(rawValue: protocolName.lowercased())
  }

  public init(
    id: UUID = BiuID.uuidv7(), name: String, protocolName: String = "http",
    method: HTTPMethod = .get, url: String,
    queryParameters: [QueryParameter] = [], headers: [HeaderField] = [],
    auth: AuthDefinition = .init(), body: RequestBody = .none,
    variables: [String: String] = [:], assertions: [Assertion] = [],
    webSocketSubprotocols: [String] = [], grpc: GRPCRequestConfiguration? = nil
  ) {
    self.id = id
    self.name = name
    self.protocolName = protocolName.lowercased()
    self.method = method
    self.url = url
    self.queryParameters = queryParameters
    self.headers = headers
    self.auth = auth
    self.body = body
    self.variables = variables
    self.assertions = assertions
    self.webSocketSubprotocols = webSocketSubprotocols
    self.grpc = grpc
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, protocolName, method, url, queryParameters, headers, auth, body, variables,
      assertions, webSocketSubprotocols, grpc
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    name = try container.decode(String.self, forKey: .name)
    protocolName = try container.decode(String.self, forKey: .protocolName)
    method = try container.decode(HTTPMethod.self, forKey: .method)
    url = try container.decode(String.self, forKey: .url)
    queryParameters = try container.decode([QueryParameter].self, forKey: .queryParameters)
    headers = try container.decode([HeaderField].self, forKey: .headers)
    auth = try container.decode(AuthDefinition.self, forKey: .auth)
    body = try container.decode(RequestBody.self, forKey: .body)
    variables = try container.decode([String: String].self, forKey: .variables)
    assertions = try container.decode([Assertion].self, forKey: .assertions)
    webSocketSubprotocols =
      try container.decodeIfPresent([String].self, forKey: .webSocketSubprotocols) ?? []
    grpc = try container.decodeIfPresent(GRPCRequestConfiguration.self, forKey: .grpc)
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encode(name, forKey: .name)
    try container.encode(protocolName, forKey: .protocolName)
    try container.encode(method, forKey: .method)
    try container.encode(url, forKey: .url)
    try container.encode(queryParameters, forKey: .queryParameters)
    try container.encode(headers, forKey: .headers)
    try container.encode(auth, forKey: .auth)
    try container.encode(body, forKey: .body)
    try container.encode(variables, forKey: .variables)
    try container.encode(assertions, forKey: .assertions)
    try container.encode(webSocketSubprotocols, forKey: .webSocketSubprotocols)
    try container.encodeIfPresent(grpc, forKey: .grpc)
  }
}
