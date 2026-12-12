import CryptoKit
import Foundation

public enum GraphQLSchemaKind: String, Codable, CaseIterable, Hashable, Sendable {
  case localSDL = "local_sdl"
  case introspection

  public var displayName: String {
    switch self {
    case .localSDL: return "Local SDL"
    case .introspection: return "Endpoint introspection"
    }
  }
}

public struct GraphQLSchemaConfiguration: Codable, Hashable, Sendable {
  public var kind: GraphQLSchemaKind
  public var path: String?
  public var fingerprint: String?

  public init(
    kind: GraphQLSchemaKind = .localSDL, path: String? = nil, fingerprint: String? = nil
  ) {
    self.kind = kind
    self.path = path
    self.fingerprint = fingerprint
  }

  public func validate() throws {
    switch kind {
    case .localSDL:
      guard let path, !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw BiuError.validation("A local GraphQL SDL path is required")
      }
    case .introspection:
      guard path == nil else {
        throw BiuError.validation("Introspection schemas cannot contain a local file path")
      }
    }
    if let fingerprint {
      guard fingerprint.count == 64,
        fingerprint.allSatisfy({ $0.isHexDigit })
      else {
        throw BiuError.validation("GraphQL schema fingerprint is invalid")
      }
    }
  }
}

public enum GraphQLSchemaTypeKind: String, Codable, Hashable, Sendable {
  case scalar
  case object
  case interface
  case union
  case enumeration
  case inputObject
}

public struct GraphQLSchemaArgumentDefinition: Codable, Hashable, Sendable {
  public let name: String
  public let type: GraphQLTypeReference
  public let description: String?
  public let defaultValue: String?

  public init(
    name: String, type: GraphQLTypeReference, description: String? = nil,
    defaultValue: String? = nil
  ) {
    self.name = name
    self.type = type
    self.description = description
    self.defaultValue = defaultValue
  }
}

public struct GraphQLSchemaFieldDefinition: Codable, Hashable, Sendable {
  public let name: String
  public let type: GraphQLTypeReference
  public let description: String?
  public let arguments: [GraphQLSchemaArgumentDefinition]
  public let deprecationReason: String?

  public init(
    name: String, type: GraphQLTypeReference, description: String? = nil,
    arguments: [GraphQLSchemaArgumentDefinition] = [], deprecationReason: String? = nil
  ) {
    self.name = name
    self.type = type
    self.description = description
    self.arguments = arguments
    self.deprecationReason = deprecationReason
  }
}

public struct GraphQLSchemaEnumValue: Codable, Hashable, Sendable {
  public let name: String
  public let description: String?
  public let deprecationReason: String?

  public init(
    name: String, description: String? = nil, deprecationReason: String? = nil
  ) {
    self.name = name
    self.description = description
    self.deprecationReason = deprecationReason
  }
}

public struct GraphQLSchemaTypeDefinition: Codable, Hashable, Sendable, Identifiable {
  public var id: String { name }
  public let name: String
  public let kind: GraphQLSchemaTypeKind
  public let description: String?
  public let fields: [GraphQLSchemaFieldDefinition]
  public let inputFields: [GraphQLSchemaArgumentDefinition]
  public let enumValues: [GraphQLSchemaEnumValue]
  public let interfaces: [String]
  public let possibleTypes: [String]
  private let fieldIndices: [String: Int]

  private enum CodingKeys: String, CodingKey {
    case name, kind, description, fields, inputFields, enumValues, interfaces, possibleTypes
  }

  public init(
    name: String, kind: GraphQLSchemaTypeKind, description: String? = nil,
    fields: [GraphQLSchemaFieldDefinition] = [],
    inputFields: [GraphQLSchemaArgumentDefinition] = [],
    enumValues: [GraphQLSchemaEnumValue] = [], interfaces: [String] = [],
    possibleTypes: [String] = []
  ) {
    self.name = name
    self.kind = kind
    self.description = description
    self.fields = fields
    self.inputFields = inputFields
    self.enumValues = enumValues
    self.interfaces = interfaces
    self.possibleTypes = possibleTypes
    self.fieldIndices = Self.buildFieldIndices(fields)
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.name = try container.decode(String.self, forKey: .name)
    self.kind = try container.decode(GraphQLSchemaTypeKind.self, forKey: .kind)
    self.description = try container.decodeIfPresent(String.self, forKey: .description)
    self.fields = try container.decode([GraphQLSchemaFieldDefinition].self, forKey: .fields)
    self.inputFields = try container.decode(
      [GraphQLSchemaArgumentDefinition].self, forKey: .inputFields)
    self.enumValues = try container.decode([GraphQLSchemaEnumValue].self, forKey: .enumValues)
    self.interfaces = try container.decode([String].self, forKey: .interfaces)
    self.possibleTypes = try container.decode([String].self, forKey: .possibleTypes)
    self.fieldIndices = Self.buildFieldIndices(self.fields)
  }

  public func field(named name: String) -> GraphQLSchemaFieldDefinition? {
    fieldIndices[name].map { fields[$0] }
  }

  private static func buildFieldIndices(_ fields: [GraphQLSchemaFieldDefinition]) -> [String: Int] {
    var indices: [String: Int] = [:]
    indices.reserveCapacity(fields.count)
    for (index, field) in fields.enumerated() where indices[field.name] == nil {
      indices[field.name] = index
    }
    return indices
  }
}

public struct GraphQLSchemaDirectiveDefinition: Codable, Hashable, Sendable, Identifiable {
  public var id: String { name }
  public let name: String
  public let description: String?
  public let arguments: [GraphQLSchemaArgumentDefinition]
  public let locations: [String]
  public let isRepeatable: Bool

  public init(
    name: String, description: String? = nil,
    arguments: [GraphQLSchemaArgumentDefinition] = [], locations: [String] = [],
    isRepeatable: Bool = false
  ) {
    self.name = name
    self.description = description
    self.arguments = arguments
    self.locations = locations
    self.isRepeatable = isRepeatable
  }
}

public struct GraphQLSchema: Codable, Hashable, Sendable {
  public let queryTypeName: String?
  public let mutationTypeName: String?
  public let subscriptionTypeName: String?
  public let types: [GraphQLSchemaTypeDefinition]
  public let directives: [GraphQLSchemaDirectiveDefinition]
  public let kind: GraphQLSchemaKind
  public let fingerprint: String
  public let sourceByteCount: Int
  private let typeIndices: [String: Int]
  private let directiveIndices: [String: Int]

  private enum CodingKeys: String, CodingKey {
    case queryTypeName, mutationTypeName, subscriptionTypeName, types, directives, kind,
      fingerprint, sourceByteCount
  }

  public init(
    queryTypeName: String?, mutationTypeName: String?, subscriptionTypeName: String?,
    types: [GraphQLSchemaTypeDefinition], directives: [GraphQLSchemaDirectiveDefinition] = [],
    kind: GraphQLSchemaKind, fingerprint: String, sourceByteCount: Int
  ) {
    self.queryTypeName = queryTypeName
    self.mutationTypeName = mutationTypeName
    self.subscriptionTypeName = subscriptionTypeName
    self.types = types
    self.directives = directives
    self.kind = kind
    self.fingerprint = fingerprint
    self.sourceByteCount = max(0, sourceByteCount)
    self.typeIndices = Self.buildTypeIndices(types)
    self.directiveIndices = Self.buildDirectiveIndices(directives)
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.queryTypeName = try container.decodeIfPresent(String.self, forKey: .queryTypeName)
    self.mutationTypeName = try container.decodeIfPresent(String.self, forKey: .mutationTypeName)
    self.subscriptionTypeName = try container.decodeIfPresent(
      String.self, forKey: .subscriptionTypeName)
    self.types = try container.decode([GraphQLSchemaTypeDefinition].self, forKey: .types)
    self.directives = try container.decode(
      [GraphQLSchemaDirectiveDefinition].self, forKey: .directives)
    self.kind = try container.decode(GraphQLSchemaKind.self, forKey: .kind)
    self.fingerprint = try container.decode(String.self, forKey: .fingerprint)
    self.sourceByteCount = max(0, try container.decode(Int.self, forKey: .sourceByteCount))
    self.typeIndices = Self.buildTypeIndices(self.types)
    self.directiveIndices = Self.buildDirectiveIndices(self.directives)
  }

  public func type(named name: String) -> GraphQLSchemaTypeDefinition? {
    typeIndices[name].map { types[$0] }
  }

  public func directive(named name: String) -> GraphQLSchemaDirectiveDefinition? {
    directiveIndices[name].map { directives[$0] }
  }

  private static func buildTypeIndices(_ types: [GraphQLSchemaTypeDefinition]) -> [String: Int] {
    var indices: [String: Int] = [:]
    indices.reserveCapacity(types.count)
    for (index, type) in types.enumerated() where indices[type.name] == nil {
      indices[type.name] = index
    }
    return indices
  }

  private static func buildDirectiveIndices(
    _ directives: [GraphQLSchemaDirectiveDefinition]
  ) -> [String: Int] {
    var indices: [String: Int] = [:]
    indices.reserveCapacity(directives.count)
    for (index, directive) in directives.enumerated() where indices[directive.name] == nil {
      indices[directive.name] = index
    }
    return indices
  }

  public func rootType(for operation: GraphQLOperationKind) -> GraphQLSchemaTypeDefinition? {
    let name: String?
    switch operation {
    case .query: name = queryTypeName
    case .mutation: name = mutationTypeName
    case .subscription: name = subscriptionTypeName
    }
    return name.flatMap(type(named:))
  }
}

public enum GraphQLSchemaDiagnosticSeverity: String, Codable, Hashable, Sendable {
  case error
  case warning
  case info
}

public struct GraphQLSchemaDiagnostic: Codable, Hashable, Sendable, Identifiable {
  public let id: UUID
  public let message: String
  public let severity: GraphQLSchemaDiagnosticSeverity
  public let location: GraphQLSourceLocation?
  public let code: String

  public init(
    id: UUID = BiuID.uuidv7(), message: String,
    severity: GraphQLSchemaDiagnosticSeverity = .error,
    location: GraphQLSourceLocation? = nil, code: String = "schema"
  ) {
    self.id = id
    self.message = message
    self.severity = severity
    self.location = location
    self.code = code
  }
}

public struct GraphQLCompletionItem: Codable, Hashable, Sendable, Identifiable {
  public var id: String { label }
  public let label: String
  public let detail: String
  public let documentation: String?
  public let deprecated: Bool

  public init(
    label: String, detail: String, documentation: String? = nil, deprecated: Bool = false
  ) {
    self.label = label
    self.detail = detail
    self.documentation = documentation
    self.deprecated = deprecated
  }
}

public struct GraphQLSchemaLoader: Sendable {
  public static let maximumSchemaBytes = 16 * 1024 * 1024

  public init() {}

  public func fingerprint(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  public func loadSDL(_ data: Data) throws -> GraphQLSchema {
    guard data.count <= Self.maximumSchemaBytes else {
      throw BiuError.validation("GraphQL SDL exceeds the 16 MiB limit")
    }
    guard String(data: data, encoding: .utf8) != nil else {
      throw BiuError.validation("GraphQL SDL must be UTF-8 text")
    }
    return try GraphQLSDLParser.parse(
      data, fingerprint: fingerprint(data), sourceByteCount: data.count)
  }

  public func loadSDL(from url: URL, workspaceRoot: URL?) throws -> GraphQLSchema {
    try loadSDL(readSDLData(from: url, workspaceRoot: workspaceRoot))
  }

  public func readSDLData(from url: URL, workspaceRoot: URL?) throws -> Data {
    guard let workspaceRoot else {
      throw BiuError.validation("A workspace is required for a GraphQL SDL path")
    }
    let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
    let selected = url.standardizedFileURL.resolvingSymlinksInPath()
    let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
    guard selected.path.hasPrefix(rootPath) else {
      throw BiuError.validation("GraphQL SDL path escapes the workspace")
    }
    let relativePath = String(selected.path.dropFirst(rootPath.count))
    let resolved = try Self.resolveLocalURL(relativePath, workspaceRoot: workspaceRoot)
    guard FileManager.default.fileExists(atPath: resolved.path) else {
      throw BiuError.storage("GraphQL SDL file does not exist")
    }
    let attributes = try FileManager.default.attributesOfItem(atPath: resolved.path)
    if let size = (attributes[.size] as? NSNumber)?.intValue,
      size > Self.maximumSchemaBytes
    {
      throw BiuError.validation("GraphQL SDL exceeds the 16 MiB limit")
    }
    return try Data(contentsOf: resolved, options: .mappedIfSafe)
  }

  public func loadIntrospection(_ data: Data) throws -> GraphQLSchema {
    guard data.count <= Self.maximumSchemaBytes else {
      throw BiuError.validation("GraphQL introspection response exceeds the 16 MiB limit")
    }
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw BiuError.validation("GraphQL introspection response is not valid JSON")
    }
    let schemaObject: [String: Any]
    if let dataObject = root["data"] as? [String: Any],
      let nestedSchema = dataObject["__schema"] as? [String: Any]
    {
      schemaObject = nestedSchema
    } else if let nestedSchema = root["__schema"] as? [String: Any] {
      schemaObject = nestedSchema
    } else {
      throw BiuError.validation("GraphQL introspection response does not contain __schema")
    }
    return try GraphQLIntrospectionParser.parse(
      schemaObject, fingerprint: fingerprint(data), sourceByteCount: data.count)
  }

  public static func resolveLocalURL(_ path: String, workspaceRoot: URL?) throws -> URL {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw BiuError.validation("GraphQL SDL path is empty") }
    guard !trimmed.hasPrefix("/") else {
      throw BiuError.validation("GraphQL SDL paths must be relative to the workspace")
    }
    guard let workspaceRoot else {
      throw BiuError.validation("A workspace is required for a GraphQL SDL path")
    }
    let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
    let resolved = root.appendingPathComponent(trimmed).standardizedFileURL
      .resolvingSymlinksInPath()
    let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
    guard resolved.path.hasPrefix(rootPath) else {
      throw BiuError.validation("GraphQL SDL path escapes the workspace")
    }
    return resolved
  }
}

public actor GraphQLSchemaCache {
  public static let shared = GraphQLSchemaCache()

  public let maximumEntries: Int
  public let maximumBytes: Int
  private var entries: [GraphQLSchemaCacheKey: GraphQLSchema] = [:]
  private var order: [GraphQLSchemaCacheKey] = []
  private var totalBytes = 0

  public init(maximumEntries: Int = 16, maximumBytes: Int = 64 * 1024 * 1024) {
    self.maximumEntries = max(1, maximumEntries)
    self.maximumBytes = max(1, maximumBytes)
  }

  public func schema(for key: GraphQLSchemaCacheKey) -> GraphQLSchema? {
    guard let schema = entries[key] else { return nil }
    touch(key)
    return schema
  }

  public func insert(_ schema: GraphQLSchema, for key: GraphQLSchemaCacheKey) {
    if let previous = entries.updateValue(schema, forKey: key) {
      totalBytes -= previous.sourceByteCount
    }
    totalBytes += schema.sourceByteCount
    touch(key)
    trim()
  }

  public func removeAll(workspaceRoot: URL? = nil) {
    guard let workspaceRoot else {
      entries.removeAll()
      order.removeAll()
      totalBytes = 0
      return
    }
    let path = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath().path
    for key in order where key.workspacePath == path {
      if let removed = entries.removeValue(forKey: key) { totalBytes -= removed.sourceByteCount }
    }
    order.removeAll { $0.workspacePath == path }
  }

  private func touch(_ key: GraphQLSchemaCacheKey) {
    order.removeAll { $0 == key }
    order.append(key)
  }

  private func trim() {
    while entries.count > maximumEntries || totalBytes > maximumBytes {
      guard let oldest = order.first else { break }
      order.removeFirst()
      if let removed = entries.removeValue(forKey: oldest) {
        totalBytes -= removed.sourceByteCount
      }
    }
  }
}

public struct GraphQLSchemaCacheKey: Hashable, Sendable {
  public let workspacePath: String
  public let endpoint: String
  public let kind: GraphQLSchemaKind
  public let fingerprint: String

  public init(
    workspaceRoot: URL?, endpoint: URL, kind: GraphQLSchemaKind, fingerprint: String
  ) {
    workspacePath =
      workspaceRoot?.standardizedFileURL.resolvingSymlinksInPath().path ?? "<scratch>"
    self.endpoint = endpoint.absoluteString
    self.kind = kind
    self.fingerprint = fingerprint
  }
}

private enum GraphQLSchemaTokenKind: Hashable {
  case name(String)
  case string(String)
  case integer(String)
  case float(String)
  case punctuation(Character)
  case eof
}

private struct GraphQLSchemaToken: Hashable {
  let kind: GraphQLSchemaTokenKind
  let location: GraphQLSourceLocation
}

private struct GraphQLSchemaLexer {
  let characters: [Character]
  var index = 0
  var line = 1
  var column = 1

  init(_ source: String) {
    characters = Array(source)
  }

  mutating func lex() throws -> [GraphQLSchemaToken] {
    var tokens = [GraphQLSchemaToken]()
    while index < characters.count {
      let character = characters[index]
      if character == "\u{FEFF}" || character == " " || character == "\t"
        || character == "\n" || character == "\r" || character == ","
      {
        advance(character)
        continue
      }
      if character == "#" {
        while index < characters.count, characters[index] != "\n" {
          advance(characters[index])
        }
        continue
      }
      let location = GraphQLSourceLocation(line: line, column: column)
      if character == "\"" {
        tokens.append(try lexString(at: location))
        continue
      }
      if character == "-" || character.isNumber {
        tokens.append(try lexNumber(at: location))
        continue
      }
      if "!$():=@[]{|}&".contains(character) {
        advance(character)
        tokens.append(GraphQLSchemaToken(kind: .punctuation(character), location: location))
        continue
      }
      if character == "_" || isNameStart(character) {
        var value = ""
        while index < characters.count {
          let current = characters[index]
          guard current == "_" || isNameStart(current) || current.isNumber else { break }
          value.append(current)
          advance(current)
        }
        tokens.append(GraphQLSchemaToken(kind: .name(value), location: location))
        continue
      }
      throw failure("unexpected character '\(character)'", at: location)
    }
    tokens.append(
      GraphQLSchemaToken(
        kind: .eof, location: GraphQLSourceLocation(line: line, column: column)))
    return tokens
  }

  private mutating func lexString(at location: GraphQLSourceLocation) throws
    -> GraphQLSchemaToken
  {
    if index + 2 < characters.count, characters[index + 1] == "\"",
      characters[index + 2] == "\""
    {
      advance("\"")
      advance("\"")
      advance("\"")
      var value = ""
      while index < characters.count {
        if index + 2 < characters.count, characters[index] == "\"",
          characters[index + 1] == "\"", characters[index + 2] == "\""
        {
          advance("\"")
          advance("\"")
          advance("\"")
          return GraphQLSchemaToken(kind: .string(value), location: location)
        }
        value.append(characters[index])
        advance(characters[index])
      }
      throw failure("unterminated block string", at: location)
    }

    advance("\"")
    var value = ""
    while index < characters.count {
      let character = characters[index]
      if character == "\"" {
        advance(character)
        return GraphQLSchemaToken(kind: .string(value), location: location)
      }
      guard character != "\n", character != "\r" else {
        throw failure("newline is not allowed in a string", at: location)
      }
      if character == "\\" {
        advance(character)
        guard index < characters.count else { break }
        let escaped = characters[index]
        if escaped == "u" {
          advance(escaped)
          value.append(try lexUnicodeEscape(at: location))
        } else {
          value.append(try decodeEscape(escaped, at: location))
          advance(escaped)
        }
      } else {
        value.append(character)
        advance(character)
      }
    }
    throw failure("unterminated string", at: location)
  }

  private mutating func lexNumber(at location: GraphQLSourceLocation) throws
    -> GraphQLSchemaToken
  {
    var value = ""
    if characters[index] == "-" {
      value.append("-")
      advance("-")
    }
    guard index < characters.count, characters[index].isNumber else {
      throw failure("invalid number", at: location)
    }
    if characters[index] == "0" {
      value.append("0")
      advance("0")
      if index < characters.count, characters[index].isNumber {
        throw failure("leading zero is not allowed", at: location)
      }
    } else {
      while index < characters.count, characters[index].isNumber {
        value.append(characters[index])
        advance(characters[index])
      }
    }
    var isFloat = false
    if index < characters.count, characters[index] == "." {
      isFloat = true
      value.append(".")
      advance(".")
      guard index < characters.count, characters[index].isNumber else {
        throw failure("invalid fractional number", at: location)
      }
      while index < characters.count, characters[index].isNumber {
        value.append(characters[index])
        advance(characters[index])
      }
    }
    if index < characters.count, characters[index] == "e" || characters[index] == "E" {
      isFloat = true
      value.append(characters[index])
      advance(characters[index])
      if index < characters.count, characters[index] == "+" || characters[index] == "-" {
        value.append(characters[index])
        advance(characters[index])
      }
      guard index < characters.count, characters[index].isNumber else {
        throw failure("invalid number exponent", at: location)
      }
      while index < characters.count, characters[index].isNumber {
        value.append(characters[index])
        advance(characters[index])
      }
    }
    return GraphQLSchemaToken(
      kind: isFloat ? .float(value) : .integer(value), location: location)
  }

  private func isNameStart(_ character: Character) -> Bool {
    ("a"..."z").contains(character) || ("A"..."Z").contains(character)
  }

  private func decodeEscape(_ character: Character, at location: GraphQLSourceLocation) throws
    -> Character
  {
    switch character {
    case "\"": return "\""
    case "\\": return "\\"
    case "/": return "/"
    case "b": return "\u{8}"
    case "f": return "\u{c}"
    case "n": return "\n"
    case "r": return "\r"
    case "t": return "\t"
    default: throw failure("unsupported escape sequence", at: location)
    }
  }

  private mutating func lexUnicodeEscape(at location: GraphQLSourceLocation) throws -> Character {
    guard index + 3 < characters.count else {
      throw failure("incomplete unicode escape", at: location)
    }
    let digits = String(characters[index...index + 3])
    guard let scalarValue = UInt32(digits, radix: 16) else {
      throw failure("invalid unicode escape", at: location)
    }
    for _ in 0..<4 { advance(characters[index]) }
    if (0xD800...0xDBFF).contains(scalarValue) {
      guard index + 5 < characters.count, characters[index] == "\\", characters[index + 1] == "u"
      else { throw failure("unpaired unicode surrogate", at: location) }
      let lowDigits = String(characters[index + 2...index + 5])
      guard let lowValue = UInt32(lowDigits, radix: 16), (0xDC00...0xDFFF).contains(lowValue)
      else { throw failure("invalid unicode surrogate pair", at: location) }
      for _ in 0..<6 { advance(characters[index]) }
      let combined = 0x1_0000 + ((scalarValue - 0xD800) << 10) + (lowValue - 0xDC00)
      guard let scalar = UnicodeScalar(combined) else {
        throw failure("invalid unicode scalar", at: location)
      }
      return Character(scalar)
    }
    guard let scalar = UnicodeScalar(scalarValue), !(0xDC00...0xDFFF).contains(scalarValue) else {
      throw failure("invalid unicode escape", at: location)
    }
    return Character(scalar)
  }

  private mutating func advance(_ character: Character) {
    index += 1
    if character == "\n" {
      line += 1
      column = 1
    } else {
      column += 1
    }
  }

  private func failure(_ message: String, at location: GraphQLSourceLocation) -> BiuError {
    .validation(
      "Invalid GraphQL SDL at line \(location.line), column \(location.column): \(message)")
  }
}

private struct GraphQLSDLParser {
  private struct FieldBuilder {
    var name: String
    var type: GraphQLTypeReference
    var description: String?
    var arguments: [GraphQLSchemaArgumentDefinition]
    var deprecationReason: String?
  }

  private struct TypeBuilder {
    var name: String
    var kind: GraphQLSchemaTypeKind
    var description: String?
    var fields: [String: FieldBuilder] = [:]
    var inputFields: [String: GraphQLSchemaArgumentDefinition] = [:]
    var enumValues: [String: GraphQLSchemaEnumValue] = [:]
    var interfaces: [String] = []
    var possibleTypes: [String] = []
  }

  private let tokens: [GraphQLSchemaToken]
  private var index = 0
  private var types: [String: TypeBuilder] = [:]
  private var directives: [String: GraphQLSchemaDirectiveDefinition] = [:]
  private var rootTypes: [GraphQLOperationKind: String] = [:]

  private init(tokens: [GraphQLSchemaToken]) {
    self.tokens = tokens
  }

  static func parse(_ data: Data, fingerprint: String, sourceByteCount: Int) throws
    -> GraphQLSchema
  {
    guard let source = String(data: data, encoding: .utf8) else {
      throw BiuError.validation("GraphQL SDL must be UTF-8 text")
    }
    var lexer = GraphQLSchemaLexer(source)
    let tokens = try lexer.lex()
    var parser = GraphQLSDLParser(tokens: tokens)
    try parser.parseDocument()
    let defaultRoots = [
      (GraphQLOperationKind.query, "Query"),
      (.mutation, "Mutation"),
      (.subscription, "Subscription"),
    ]
    for (operation, name) in defaultRoots where parser.rootTypes[operation] == nil {
      if parser.types[name] != nil { parser.rootTypes[operation] = name }
    }
    return GraphQLSchema(
      queryTypeName: parser.rootTypes[.query],
      mutationTypeName: parser.rootTypes[.mutation],
      subscriptionTypeName: parser.rootTypes[.subscription],
      types: parser.types.values.sorted { $0.name < $1.name }.map(parser.buildType),
      directives: parser.directives.values.sorted { $0.name < $1.name },
      kind: .localSDL, fingerprint: fingerprint, sourceByteCount: sourceByteCount)
  }

  private mutating func parseDocument() throws {
    while !isAtEnd {
      let description = consumeDescription()
      let keyword = try expectName()
      switch keyword.value {
      case "schema": try parseSchemaDefinition()
      case "type":
        try parseObjectDefinition(kind: .object, description: description, isExtension: false)
      case "interface":
        try parseObjectDefinition(kind: .interface, description: description, isExtension: false)
      case "input": try parseInputDefinition(description: description, isExtension: false)
      case "enum": try parseEnumDefinition(description: description, isExtension: false)
      case "union": try parseUnionDefinition(description: description, isExtension: false)
      case "scalar": try parseScalarDefinition(description: description, isExtension: false)
      case "directive": try parseDirectiveDefinition(description: description)
      case "extend": try parseExtension(description: description)
      default: throw error("unexpected SDL definition '\(keyword.value)'")
      }
    }
  }

  private mutating func parseExtension(description: String?) throws {
    let keyword = try expectName()
    switch keyword.value {
    case "schema": try parseSchemaDefinition(isExtension: true)
    case "type":
      try parseObjectDefinition(kind: .object, description: description, isExtension: true)
    case "interface":
      try parseObjectDefinition(kind: .interface, description: description, isExtension: true)
    case "input": try parseInputDefinition(description: description, isExtension: true)
    case "enum": try parseEnumDefinition(description: description, isExtension: true)
    case "union": try parseUnionDefinition(description: description, isExtension: true)
    case "scalar": try parseScalarDefinition(description: description, isExtension: true)
    default: throw error("unsupported SDL extension '\(keyword.value)'")
    }
  }

  private mutating func parseSchemaDefinition(isExtension: Bool = false) throws {
    _ = try parseDirectives()
    guard isPunctuation("{") else {
      guard isExtension else { throw error("schema definition is missing an operation block") }
      return
    }
    try expectPunctuation("{")
    while !isPunctuation("}") {
      let operation = try expectName()
      guard let kind = GraphQLOperationKind(rawValue: operation.value) else {
        throw error("invalid schema operation '\(operation.value)'")
      }
      try expectPunctuation(":")
      rootTypes[kind] = try expectName().value
    }
    try expectPunctuation("}")
  }

  private mutating func parseObjectDefinition(
    kind: GraphQLSchemaTypeKind, description: String?, isExtension: Bool
  ) throws {
    let name = try expectName()
    var existing = types[name.value]
    if existing == nil {
      existing = TypeBuilder(name: name.value, kind: kind, description: description)
    } else if existing?.kind != kind {
      throw error("type '\(name.value)' is declared with conflicting kinds")
    } else if !isExtension, existing?.fields.isEmpty == false {
      throw error("type '\(name.value)' is declared more than once")
    } else if existing?.description == nil {
      existing?.description = description
    }
    var builder = existing!
    if consumeNameIfPresent("implements") {
      if isPunctuation("&") { _ = consume() }
      repeat {
        builder.interfaces.append(try expectName().value)
        guard isPunctuation("&") else { break }
        _ = consume()
      } while true
    }
    _ = try parseDirectives()
    if isPunctuation("{") {
      try expectPunctuation("{")
      while !isPunctuation("}") {
        let fieldDescription = consumeDescription()
        let fieldName = try expectName()
        let arguments = isPunctuation("(") ? try parseInputValueDefinitions() : []
        try expectPunctuation(":")
        let fieldType = try parseTypeReference()
        let parsedDirectives = try parseDirectives()
        let field = FieldBuilder(
          name: fieldName.value, type: fieldType, description: fieldDescription,
          arguments: arguments, deprecationReason: deprecationReason(from: parsedDirectives))
        builder.fields[field.name] = field
      }
      try expectPunctuation("}")
    }
    types[name.value] = builder
  }

  private mutating func parseInputDefinition(description: String?, isExtension: Bool) throws {
    let name = try expectName()
    var builder = types[name.value]
    if builder == nil {
      builder = TypeBuilder(name: name.value, kind: .inputObject, description: description)
    } else if builder?.kind != .inputObject {
      throw error("type '\(name.value)' is declared with a conflicting kind")
    } else if !isExtension, builder?.inputFields.isEmpty == false {
      throw error("input object '\(name.value)' is declared more than once")
    }
    var result = builder!
    _ = try parseDirectives()
    if isPunctuation("{") {
      try expectPunctuation("{")
      while !isPunctuation("}") {
        let fieldDescription = consumeDescription()
        let fieldName = try expectName()
        try expectPunctuation(":")
        let type = try parseTypeReference()
        let defaultValue = try parseDefaultValueIfPresent()
        _ = try parseDirectives()
        result.inputFields[fieldName.value] = GraphQLSchemaArgumentDefinition(
          name: fieldName.value, type: type, description: fieldDescription,
          defaultValue: defaultValue.map(graphQLValueString))
      }
      try expectPunctuation("}")
    }
    types[name.value] = result
  }

  private mutating func parseEnumDefinition(description: String?, isExtension: Bool) throws {
    let name = try expectName()
    var builder = types[name.value]
    if builder == nil {
      builder = TypeBuilder(name: name.value, kind: .enumeration, description: description)
    } else if builder?.kind != .enumeration {
      throw error("type '\(name.value)' is declared with a conflicting kind")
    } else if !isExtension, builder?.enumValues.isEmpty == false {
      throw error("enum '\(name.value)' is declared more than once")
    }
    var result = builder!
    _ = try parseDirectives()
    try expectPunctuation("{")
    while !isPunctuation("}") {
      let valueDescription = consumeDescription()
      let value = try expectName()
      let parsedDirectives = try parseDirectives()
      result.enumValues[value.value] = GraphQLSchemaEnumValue(
        name: value.value, description: valueDescription,
        deprecationReason: deprecationReason(from: parsedDirectives))
    }
    try expectPunctuation("}")
    types[name.value] = result
  }

  private mutating func parseUnionDefinition(description: String?, isExtension: Bool) throws {
    let name = try expectName()
    var builder = types[name.value]
    if builder == nil {
      builder = TypeBuilder(name: name.value, kind: .union, description: description)
    } else if builder?.kind != .union {
      throw error("type '\(name.value)' is declared with a conflicting kind")
    } else if !isExtension, builder?.possibleTypes.isEmpty == false {
      throw error("union '\(name.value)' is declared more than once")
    }
    var result = builder!
    _ = try parseDirectives()
    if isPunctuation("=") { _ = consume() }
    if isPunctuation("|") { _ = consume() }
    while case .name = peek.kind {
      result.possibleTypes.append(try expectName().value)
      guard isPunctuation("|") else { break }
      _ = consume()
    }
    types[name.value] = result
  }

  private mutating func parseScalarDefinition(description: String?, isExtension: Bool) throws {
    let name = try expectName()
    if types[name.value] != nil, !isExtension {
      throw error("scalar '\(name.value)' is declared more than once")
    }
    if types[name.value] == nil {
      types[name.value] = TypeBuilder(name: name.value, kind: .scalar, description: description)
    }
    _ = try parseDirectives()
  }

  private mutating func parseDirectiveDefinition(description: String?) throws {
    try expectPunctuation("@")
    let name = try expectName()
    let arguments = isPunctuation("(") ? try parseInputValueDefinitions() : []
    let isRepeatable = consumeNameIfPresent("repeatable")
    guard consumeNameIfPresent("on") else { throw error("directive is missing 'on'") }
    var locations = [String]()
    while case .name(let value) = peek.kind,
      !Self.definitionKeywords.contains(value)
    {
      locations.append(try expectName().value)
      if isPunctuation("|") { _ = consume() } else if case .name = peek.kind { continue }
    }
    directives[name.value] = GraphQLSchemaDirectiveDefinition(
      name: name.value, description: description, arguments: arguments, locations: locations,
      isRepeatable: isRepeatable)
  }

  private static let definitionKeywords: Set<String> = [
    "schema", "type", "interface", "input", "enum", "union", "scalar", "directive", "extend",
  ]

  private mutating func parseInputValueDefinitions() throws -> [GraphQLSchemaArgumentDefinition] {
    try expectPunctuation("(")
    var arguments = [GraphQLSchemaArgumentDefinition]()
    while !isPunctuation(")") {
      let description = consumeDescription()
      let name = try expectName()
      try expectPunctuation(":")
      let type = try parseTypeReference()
      let defaultValue = try parseDefaultValueIfPresent()
      _ = try parseDirectives()
      arguments.append(
        GraphQLSchemaArgumentDefinition(
          name: name.value, type: type, description: description,
          defaultValue: defaultValue.map(graphQLValueString)))
    }
    try expectPunctuation(")")
    return arguments
  }

  private mutating func parseTypeReference() throws -> GraphQLTypeReference {
    let type: GraphQLTypeReference
    if isPunctuation("[") {
      _ = consume()
      type = .list(try parseTypeReference())
      try expectPunctuation("]")
    } else {
      type = .named(try expectName().value)
    }
    if isPunctuation("!") {
      _ = consume()
      return .nonNull(type)
    }
    return type
  }

  private mutating func parseDefaultValueIfPresent() throws -> GraphQLValue? {
    guard isPunctuation("=") else { return nil }
    _ = consume()
    return try parseValue()
  }

  private mutating func parseValue() throws -> GraphQLValue {
    switch peek.kind {
    case .string(let value):
      _ = consume()
      return .string(value)
    case .integer(let value):
      _ = consume()
      guard let integer = Int64(value) else { throw error("invalid integer default value") }
      return .integer(integer)
    case .float(let value):
      _ = consume()
      guard let number = Double(value) else { throw error("invalid float default value") }
      return .float(number)
    case .name(let value):
      _ = consume()
      if value == "null" { return .null }
      if value == "true" { return .boolean(true) }
      if value == "false" { return .boolean(false) }
      return .enumValue(value)
    case .punctuation("["):
      _ = consume()
      var values = [GraphQLValue]()
      while !isPunctuation("]") { values.append(try parseValue()) }
      try expectPunctuation("]")
      return .list(values)
    case .punctuation("{"):
      _ = consume()
      var fields = [GraphQLObjectField]()
      while !isPunctuation("}") {
        let name = try expectName()
        try expectPunctuation(":")
        fields.append(
          GraphQLObjectField(name: name.value, value: try parseValue(), location: name.location))
      }
      try expectPunctuation("}")
      return .object(fields)
    default: throw error("expected a default value")
    }
  }

  private mutating func parseDirectives() throws -> [GraphQLDirective] {
    var result = [GraphQLDirective]()
    while isPunctuation("@") {
      let location = consume().location
      let name = try expectName()
      result.append(
        GraphQLDirective(
          name: name.value,
          arguments: isPunctuation("(") ? try parseGraphQLArguments() : [], location: location))
    }
    return result
  }

  private mutating func parseGraphQLArguments() throws -> [GraphQLArgument] {
    try expectPunctuation("(")
    var result = [GraphQLArgument]()
    while !isPunctuation(")") {
      let name = try expectName()
      try expectPunctuation(":")
      result.append(
        GraphQLArgument(name: name.value, value: try parseValue(), location: name.location))
    }
    try expectPunctuation(")")
    return result
  }

  private func deprecationReason(from directives: [GraphQLDirective]) -> String? {
    guard let deprecated = directives.last(where: { $0.name == "deprecated" }) else { return nil }
    guard let reason = deprecated.arguments.first(where: { $0.name == "reason" })?.value else {
      return "No longer supported"
    }
    if case .string(let value) = reason { return value }
    return "No longer supported"
  }

  private func graphQLValueString(_ value: GraphQLValue) -> String {
    switch value {
    case .variable(let name): return "$\(name)"
    case .null: return "null"
    case .boolean(let value): return value ? "true" : "false"
    case .integer(let value): return String(value)
    case .float(let value): return String(value)
    case .string(let value):
      return "\"" + value.replacingOccurrences(of: "\"", with: "\\\"") + "\""
    case .enumValue(let value): return value
    case .list(let values):
      return "[" + values.map(graphQLValueString).joined(separator: ", ") + "]"
    case .object(let fields):
      return "{"
        + fields.map { "\($0.name): \(graphQLValueString($0.value))" }.joined(separator: ", ") + "}"
    }
  }

  private mutating func consumeDescription() -> String? {
    guard case .string(let value) = peek.kind else { return nil }
    _ = consume()
    return value
  }

  private mutating func consumeNameIfPresent(_ value: String) -> Bool {
    guard case .name(value) = peek.kind else { return false }
    _ = consume()
    return true
  }

  private var isAtEnd: Bool {
    if case .eof = peek.kind { return true }
    return false
  }

  private var peek: GraphQLSchemaToken { tokens[min(index, tokens.count - 1)] }

  private func isPunctuation(_ value: Character) -> Bool {
    if case .punctuation(value) = peek.kind { return true }
    return false
  }

  private mutating func expectName() throws -> (value: String, location: GraphQLSourceLocation) {
    guard case .name(let value) = peek.kind else { throw error("expected a name") }
    let location = consume().location
    return (value, location)
  }

  private mutating func expectPunctuation(_ value: Character) throws {
    guard isPunctuation(value) else { throw error("expected '\(value)'") }
    _ = consume()
  }

  @discardableResult
  private mutating func consume() -> GraphQLSchemaToken {
    let token = peek
    index += 1
    return token
  }

  private func buildType(_ builder: TypeBuilder) -> GraphQLSchemaTypeDefinition {
    GraphQLSchemaTypeDefinition(
      name: builder.name, kind: builder.kind, description: builder.description,
      fields: builder.fields.values.sorted { $0.name < $1.name }.map {
        GraphQLSchemaFieldDefinition(
          name: $0.name, type: $0.type, description: $0.description,
          arguments: $0.arguments, deprecationReason: $0.deprecationReason)
      },
      inputFields: builder.inputFields.values.sorted { $0.name < $1.name },
      enumValues: builder.enumValues.values.sorted { $0.name < $1.name },
      interfaces: Array(Set(builder.interfaces)).sorted(),
      possibleTypes: Array(Set(builder.possibleTypes)).sorted())
  }

  private func error(_ message: String) -> BiuError {
    .validation(
      "Invalid GraphQL SDL at line \(peek.location.line), column \(peek.location.column): \(message)"
    )
  }
}

private enum GraphQLIntrospectionParser {
  static func parse(_ object: [String: Any], fingerprint: String, sourceByteCount: Int) throws
    -> GraphQLSchema
  {
    let queryTypeName = try rootTypeName(object["queryType"], label: "query")
    let mutationTypeName = optionalRootTypeName(object["mutationType"])
    let subscriptionTypeName = optionalRootTypeName(object["subscriptionType"])
    guard let rawTypes = object["types"] as? [[String: Any]] else {
      throw BiuError.validation("GraphQL introspection schema is missing types")
    }
    var types = [GraphQLSchemaTypeDefinition]()
    for rawType in rawTypes {
      guard let name = rawType["name"] as? String, !name.isEmpty,
        let kindName = rawType["kind"] as? String,
        let kind = schemaKind(kindName)
      else { continue }
      let fields = try parseFields(rawType["fields"] as? [[String: Any]])
      let inputFields = try parseArguments(rawType["inputFields"] as? [[String: Any]])
      let enumValues = parseEnumValues(rawType["enumValues"] as? [[String: Any]])
      let interfaces = names(from: rawType["interfaces"] as? [[String: Any]])
      let possibleTypes = names(from: rawType["possibleTypes"] as? [[String: Any]])
      types.append(
        GraphQLSchemaTypeDefinition(
          name: name, kind: kind, description: rawType["description"] as? String,
          fields: fields, inputFields: inputFields, enumValues: enumValues,
          interfaces: interfaces, possibleTypes: possibleTypes))
    }
    let directives = try parseDirectives(object["directives"] as? [[String: Any]])
    return GraphQLSchema(
      queryTypeName: queryTypeName, mutationTypeName: mutationTypeName,
      subscriptionTypeName: subscriptionTypeName, types: types, directives: directives,
      kind: .introspection, fingerprint: fingerprint, sourceByteCount: sourceByteCount)
  }

  private static func parseFields(_ rawFields: [[String: Any]]?) throws
    -> [GraphQLSchemaFieldDefinition]
  {
    guard let rawFields else { return [] }
    return try rawFields.compactMap { field in
      guard let name = field["name"] as? String, let rawType = field["type"] as? [String: Any]
      else {
        return nil
      }
      let type = try parseTypeReference(rawType)
      let args = try parseArguments(field["args"] as? [[String: Any]])
      return GraphQLSchemaFieldDefinition(
        name: name, type: type, description: field["description"] as? String,
        arguments: args, deprecationReason: deprecationReason(field))
    }
  }

  private static func parseArguments(_ rawArguments: [[String: Any]]?) throws
    -> [GraphQLSchemaArgumentDefinition]
  {
    guard let rawArguments else { return [] }
    return try rawArguments.compactMap { argument in
      guard let name = argument["name"] as? String,
        let rawType = argument["type"] as? [String: Any]
      else { return nil }
      return GraphQLSchemaArgumentDefinition(
        name: name, type: try parseTypeReference(rawType),
        description: argument["description"] as? String,
        defaultValue: argument["defaultValue"] as? String)
    }
  }

  private static func parseEnumValues(_ rawValues: [[String: Any]]?) -> [GraphQLSchemaEnumValue] {
    (rawValues ?? []).compactMap { value in
      guard let name = value["name"] as? String else { return nil }
      return GraphQLSchemaEnumValue(
        name: name, description: value["description"] as? String,
        deprecationReason: deprecationReason(value))
    }
  }

  private static func parseDirectives(_ rawDirectives: [[String: Any]]?) throws
    -> [GraphQLSchemaDirectiveDefinition]
  {
    try (rawDirectives ?? []).compactMap { directive in
      guard let name = directive["name"] as? String else { return nil }
      return GraphQLSchemaDirectiveDefinition(
        name: name, description: directive["description"] as? String,
        arguments: try parseArguments(directive["args"] as? [[String: Any]]),
        locations: directive["locations"] as? [String] ?? [],
        isRepeatable: directive["isRepeatable"] as? Bool ?? false)
    }
  }

  private static func parseTypeReference(_ object: [String: Any]) throws -> GraphQLTypeReference {
    guard let kind = object["kind"] as? String else {
      throw BiuError.validation("GraphQL introspection type reference is missing kind")
    }
    switch kind {
    case "NON_NULL":
      guard let nested = object["ofType"] as? [String: Any] else {
        throw BiuError.validation("GraphQL introspection non-null type is incomplete")
      }
      return .nonNull(try parseTypeReference(nested))
    case "LIST":
      guard let nested = object["ofType"] as? [String: Any] else {
        throw BiuError.validation("GraphQL introspection list type is incomplete")
      }
      return .list(try parseTypeReference(nested))
    default:
      guard let name = object["name"] as? String else {
        throw BiuError.validation("GraphQL introspection named type is missing name")
      }
      return .named(name)
    }
  }

  private static func schemaKind(_ value: String) -> GraphQLSchemaTypeKind? {
    switch value {
    case "SCALAR": return .scalar
    case "OBJECT": return .object
    case "INTERFACE": return .interface
    case "UNION": return .union
    case "ENUM": return .enumeration
    case "INPUT_OBJECT": return .inputObject
    default: return nil
    }
  }

  private static func rootTypeName(_ value: Any?, label: String) throws -> String? {
    guard let object = value as? [String: Any], let name = object["name"] as? String else {
      throw BiuError.validation("GraphQL introspection schema is missing the \(label) root type")
    }
    return name
  }

  private static func optionalRootTypeName(_ value: Any?) -> String? {
    (value as? [String: Any])?["name"] as? String
  }

  private static func names(from values: [[String: Any]]?) -> [String] {
    (values ?? []).compactMap { $0["name"] as? String }
  }

  private static func deprecationReason(_ object: [String: Any]) -> String? {
    guard object["isDeprecated"] as? Bool == true else { return nil }
    return object["deprecationReason"] as? String ?? "No longer supported"
  }
}
