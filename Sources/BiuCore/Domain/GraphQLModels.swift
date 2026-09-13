import Foundation

public enum GraphQLOperationKind: String, Codable, Hashable, Sendable {
  case query
  case mutation
  case subscription
}

public struct GraphQLOperation: Codable, Hashable, Sendable {
  public let kind: GraphQLOperationKind
  public let name: String?

  public init(kind: GraphQLOperationKind, name: String?) {
    self.kind = kind
    self.name = name
  }
}

public struct GraphQLDocumentInfo: Codable, Hashable, Sendable {
  public let operations: [GraphQLOperation]

  public init(operations: [GraphQLOperation]) {
    self.operations = operations
  }

  public func operation(named name: String?) throws -> GraphQLOperation {
    let requestedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let requestedName, !requestedName.isEmpty {
      guard let operation = operations.first(where: { $0.name == requestedName }) else {
        throw BiuError.validation("GraphQL operation '\(requestedName)' was not found")
      }
      return operation
    }
    guard operations.count == 1, let operation = operations.first else {
      throw BiuError.validation(
        "A GraphQL operation name is required when the document contains multiple operations")
    }
    return operation
  }
}

public struct GraphQLRequestConfiguration: Codable, Hashable, Sendable {
  public static let maximumQueryBytes = 1 * 1024 * 1024
  public static let maximumVariablesBytes = 1 * 1024 * 1024

  public var query: String
  public var variablesJSON: String
  public var operationName: String?
  public var schema: GraphQLSchemaConfiguration?
  public var subscriptionURL: String?
  public var connectionInitPayloadJSON: String?

  public init(
    query: String = "{ __typename }",
    variablesJSON: String = "{}",
    operationName: String? = nil,
    schema: GraphQLSchemaConfiguration? = nil,
    subscriptionURL: String? = nil,
    connectionInitPayloadJSON: String? = nil
  ) {
    self.query = query
    self.variablesJSON = variablesJSON
    self.operationName = operationName
    self.schema = schema
    self.subscriptionURL = subscriptionURL
    self.connectionInitPayloadJSON = connectionInitPayloadJSON
  }

  private enum CodingKeys: String, CodingKey {
    case query, variablesJSON, operationName, schema, subscriptionURL, connectionInitPayloadJSON
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    query = try container.decode(String.self, forKey: .query)
    variablesJSON = try container.decodeIfPresent(String.self, forKey: .variablesJSON) ?? "{}"
    operationName = try container.decodeIfPresent(String.self, forKey: .operationName)
    schema = try container.decodeIfPresent(GraphQLSchemaConfiguration.self, forKey: .schema)
    subscriptionURL = try container.decodeIfPresent(String.self, forKey: .subscriptionURL)
    connectionInitPayloadJSON = try container.decodeIfPresent(
      String.self, forKey: .connectionInitPayloadJSON)
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(query, forKey: .query)
    try container.encode(variablesJSON, forKey: .variablesJSON)
    try container.encodeIfPresent(operationName, forKey: .operationName)
    try container.encodeIfPresent(schema, forKey: .schema)
    try container.encodeIfPresent(subscriptionURL, forKey: .subscriptionURL)
    try container.encodeIfPresent(connectionInitPayloadJSON, forKey: .connectionInitPayloadJSON)
  }

  public func validate() throws {
    guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw BiuError.validation("GraphQL query cannot be empty")
    }
    guard query.utf8.count <= Self.maximumQueryBytes else {
      throw BiuError.validation("GraphQL query exceeds the 1 MiB limit")
    }
    guard variablesJSON.utf8.count <= Self.maximumVariablesBytes else {
      throw BiuError.validation("GraphQL variables exceed the 1 MiB limit")
    }
    if let operationName {
      let trimmed = operationName.trimmingCharacters(in: .whitespacesAndNewlines)
      guard trimmed.isEmpty || trimmed.contains("{{") || Self.isValidName(trimmed) else {
        throw BiuError.validation("GraphQL operation name is invalid")
      }
    }
    try schema?.validate()
    if let subscriptionURL {
      guard subscriptionURL.utf8.count <= 8 * 1024 else {
        throw BiuError.validation("GraphQL subscription URL is too long")
      }
    }
    if let connectionInitPayloadJSON {
      guard connectionInitPayloadJSON.utf8.count <= Self.maximumVariablesBytes else {
        throw BiuError.validation("GraphQL connection init payload exceeds the 1 MiB limit")
      }
    }
  }

  private static func isValidName(_ value: String) -> Bool {
    guard let first = value.first, first == "_" || first.isLetter else { return false }
    return value.dropFirst().allSatisfy { $0 == "_" || $0.isLetter || $0.isNumber }
  }

  public static func isValidOperationName(_ value: String) -> Bool {
    isValidName(value)
  }
}

public struct PreparedGraphQLRequest: Sendable {
  public let request: PreparedRequest
  public let operation: GraphQLOperation
  public let document: String
  public let variablesJSON: String

  public init(
    request: PreparedRequest, operation: GraphQLOperation, document: String,
    variablesJSON: String
  ) {
    self.request = request
    self.operation = operation
    self.document = document
    self.variablesJSON = variablesJSON
  }
}

public struct GraphQLError: Codable, Hashable, Sendable {
  public let message: String
  public let path: String?

  public init(message: String, path: String? = nil) {
    self.message = message
    self.path = path
  }
}

public struct GraphQLResponseAnalysis: Codable, Hashable, Sendable {
  public let hasData: Bool
  public let errors: [GraphQLError]
  public let isValidResponse: Bool

  public var isPartialData: Bool {
    isValidResponse && hasData && !errors.isEmpty
  }

  public init(hasData: Bool, errors: [GraphQLError], isValidResponse: Bool) {
    self.hasData = hasData
    self.errors = errors
    self.isValidResponse = isValidResponse
  }
}

public enum GraphQLResponseAnalyzer {
  public static func analyze(_ data: Data) -> GraphQLResponseAnalysis? {
    guard let root = try? JSONSerialization.jsonObject(with: data),
      let object = root as? [String: Any]
    else {
      return nil
    }

    let hasData = object["data"] is [String: Any]
    let hasErrorsField = object.keys.contains("errors")
    var errors = [GraphQLError]()
    var isValid = hasData || hasErrorsField

    if let rawData = object["data"], !(rawData is NSNull || rawData is [String: Any]) {
      isValid = false
    }
    if hasErrorsField {
      guard let rawErrors = object["errors"] as? [Any] else {
        isValid = false
        return GraphQLResponseAnalysis(
          hasData: hasData, errors: [], isValidResponse: false)
      }
      if rawErrors.isEmpty {
        isValid = false
      }
      for rawError in rawErrors {
        guard let errorObject = rawError as? [String: Any],
          let message = errorObject["message"] as? String
        else {
          isValid = false
          continue
        }
        let path: String?
        if let rawPath = errorObject["path"] {
          guard let pathValues = rawPath as? [Any],
            pathValues.allSatisfy({ $0 is String || $0 is NSNumber })
          else {
            isValid = false
            path = nil
            errors.append(GraphQLError(message: message))
            continue
          }
          path = pathValues.map { String(describing: $0) }.joined(separator: ".")
        } else {
          path = nil
        }
        errors.append(GraphQLError(message: message, path: path))
      }
    }
    return GraphQLResponseAnalysis(
      hasData: hasData, errors: errors, isValidResponse: isValid)
  }
}

public struct GraphQLRequestPreparer: Sendable {
  public init() {}

  public func parse(_ document: String) throws -> GraphQLDocumentInfo {
    try parseDocument(document).info
  }

  public func parseDocument(_ document: String) throws -> GraphQLExecutableDocument {
    try GraphQLExecutableDocumentParser.parse(document)
  }

  public func resolveDocument(
    _ request: RequestDocument, environment: Environment? = nil,
    workspaceDefaults: [String: String] = [:], runtimeOverrides: [String: String] = [:],
    secretLookup: @escaping VariableResolver.SecretLookup = { _ in nil }
  ) throws -> String {
    guard request.requestProtocol == .graphql,
      let configuration = request.graphql
    else {
      throw BiuError.validation("Request does not contain a GraphQL configuration")
    }
    guard request.method == .post else {
      throw BiuError.validation("GraphQL requests must use POST")
    }
    guard case .none = request.body else {
      throw BiuError.validation("GraphQL requests cannot contain a generic HTTP body")
    }
    try configuration.validate()

    let resolver = VariableResolver()
    let scopes = [
      runtimeOverrides, request.variables, environment?.values ?? [:], workspaceDefaults,
    ]
    let document = try resolver.resolve(
      configuration.query, scopes: scopes, secretLookup: secretLookup)
    guard document.utf8.count <= GraphQLRequestConfiguration.maximumQueryBytes else {
      throw BiuError.validation("Resolved GraphQL query exceeds the 1 MiB limit")
    }
    return document
  }

  public func resolveOperation(
    _ request: RequestDocument, environment: Environment? = nil,
    workspaceDefaults: [String: String] = [:], runtimeOverrides: [String: String] = [:],
    secretLookup: @escaping VariableResolver.SecretLookup = { _ in nil }
  ) throws -> GraphQLOperation {
    guard let configuration = request.graphql else {
      throw BiuError.validation("Request does not contain a GraphQL configuration")
    }
    let document = try resolveDocument(
      request, environment: environment, workspaceDefaults: workspaceDefaults,
      runtimeOverrides: runtimeOverrides, secretLookup: secretLookup)
    let resolver = VariableResolver()
    let scopes = [
      runtimeOverrides, request.variables, environment?.values ?? [:], workspaceDefaults,
    ]
    let operationName = try configuration.operationName.map {
      let resolved = try resolver.resolve($0, scopes: scopes, secretLookup: secretLookup)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard resolved.isEmpty || GraphQLRequestConfiguration.isValidOperationName(resolved) else {
        throw BiuError.validation("GraphQL operation name is invalid")
      }
      return resolved
    }
    let operation = try parseDocument(document).operation(named: operationName)
    return GraphQLOperation(kind: operation.kind, name: operation.name)
  }

  public func resolveVariables(
    _ request: RequestDocument, environment: Environment? = nil,
    workspaceDefaults: [String: String] = [:], runtimeOverrides: [String: String] = [:],
    secretLookup: @escaping VariableResolver.SecretLookup = { _ in nil }
  ) throws -> String {
    guard request.requestProtocol == .graphql,
      let configuration = request.graphql
    else {
      throw BiuError.validation("Request does not contain a GraphQL configuration")
    }
    let resolver = VariableResolver()
    let scopes = [
      runtimeOverrides, request.variables, environment?.values ?? [:], workspaceDefaults,
    ]
    return try resolver.resolve(
      configuration.variablesJSON, scopes: scopes, secretLookup: secretLookup)
  }

  public func prepare(
    _ request: RequestDocument, environment: Environment? = nil,
    workspaceDefaults: [String: String] = [:], runtimeOverrides: [String: String] = [:],
    secretLookup: @escaping VariableResolver.SecretLookup = { _ in nil },
    fileBaseURL: URL? = nil
  ) throws -> PreparedGraphQLRequest {
    guard request.requestProtocol == .graphql,
      let configuration = request.graphql
    else {
      throw BiuError.validation("Request does not contain a GraphQL configuration")
    }
    let document = try resolveDocument(
      request, environment: environment, workspaceDefaults: workspaceDefaults,
      runtimeOverrides: runtimeOverrides, secretLookup: secretLookup)
    let resolver = VariableResolver()
    let scopes = [
      runtimeOverrides, request.variables, environment?.values ?? [:], workspaceDefaults,
    ]
    let info = try parse(document)
    let operationName = try configuration.operationName.map {
      let resolved = try resolver.resolve($0, scopes: scopes, secretLookup: secretLookup)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard resolved.isEmpty || GraphQLRequestConfiguration.isValidOperationName(resolved) else {
        throw BiuError.validation("GraphQL operation name is invalid")
      }
      return resolved
    }
    let operation = try info.operation(named: operationName)
    guard operation.kind != .subscription else {
      throw BiuError.unsupported(
        "GraphQL subscriptions require a WebSocket session")
    }

    let variablesJSON = try resolver.resolve(
      configuration.variablesJSON, scopes: scopes, secretLookup: secretLookup)
    guard variablesJSON.utf8.count <= GraphQLRequestConfiguration.maximumVariablesBytes else {
      throw BiuError.validation("Resolved GraphQL variables exceed the 1 MiB limit")
    }
    let variablesData = Data(variablesJSON.utf8)
    guard let variables = try? JSONSerialization.jsonObject(with: variablesData),
      let variablesObject = variables as? [String: Any],
      JSONSerialization.isValidJSONObject(variablesObject)
    else {
      throw BiuError.validation("GraphQL variables must be a JSON object")
    }

    var httpRequest = request
    httpRequest.protocolName = RequestProtocol.http.rawValue
    httpRequest.method = .post
    httpRequest.body = .none
    var prepared = try RequestPreparer().prepare(
      httpRequest, environment: environment, workspaceDefaults: workspaceDefaults,
      runtimeOverrides: runtimeOverrides, secretLookup: secretLookup, fileBaseURL: fileBaseURL)

    var envelope: [String: Any] = [
      "query": document,
      "variables": variablesObject,
    ]
    if let operationName, !operationName.isEmpty {
      envelope["operationName"] = operationName
    }
    guard JSONSerialization.isValidJSONObject(envelope) else {
      throw BiuError.validation("GraphQL request envelope could not be serialized")
    }
    prepared.body = try JSONSerialization.data(
      withJSONObject: envelope, options: [.sortedKeys])
    prepared.contentType = "application/json"
    var headersToRemove = [String]()
    for key in prepared.headers.keys
    where key.caseInsensitiveCompare("Content-Type") == .orderedSame
      || key.caseInsensitiveCompare("Accept") == .orderedSame
    {
      headersToRemove.append(key)
    }
    for key in headersToRemove {
      prepared.headers.removeValue(forKey: key)
    }
    prepared.headers["Content-Type"] = "application/json"
    prepared.headers["Accept"] = "application/graphql-response+json, application/json"
    return PreparedGraphQLRequest(
      request: prepared, operation: operation, document: document, variablesJSON: variablesJSON)
  }
}

private enum GraphQLDocumentParser {
  private struct Token {
    enum Kind {
      case name(String)
      case string
      case number
      case punctuation(Character)
      case spread
    }

    let kind: Kind
    let line: Int
    let column: Int
  }

  static func parse(_ document: String) throws -> GraphQLDocumentInfo {
    var lexer = Lexer(document)
    let tokens = try lexer.lex()
    var parser = Parser(tokens: tokens)
    return try parser.parseDocument()
  }

  private struct Lexer {
    let characters: [Character]
    var index = 0
    var line = 1
    var column = 1

    init(_ document: String) {
      characters = Array(document)
    }

    mutating func lex() throws -> [Token] {
      var tokens = [Token]()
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
        let tokenLine = line
        let tokenColumn = column
        if character == "." {
          guard index + 2 < characters.count, characters[index + 1] == ".",
            characters[index + 2] == "."
          else {
            throw failure("expected a spread operator", line: tokenLine, column: tokenColumn)
          }
          advance(".")
          advance(".")
          advance(".")
          tokens.append(Token(kind: .spread, line: tokenLine, column: tokenColumn))
          continue
        }
        if "{}!$():=@[]{|}&".contains(character) {
          advance(character)
          tokens.append(Token(kind: .punctuation(character), line: tokenLine, column: tokenColumn))
          continue
        }
        if character == "\"" {
          try lexString(into: &tokens, line: tokenLine, column: tokenColumn)
          continue
        }
        if character == "-" || character.isNumber {
          try lexNumber(into: &tokens, line: tokenLine, column: tokenColumn)
          continue
        }
        if character == "_" || character.isLetter {
          var value = ""
          while index < characters.count {
            let current = characters[index]
            guard current == "_" || current.isLetter || current.isNumber else { break }
            value.append(current)
            advance(current)
          }
          tokens.append(Token(kind: .name(value), line: tokenLine, column: tokenColumn))
          continue
        }
        throw failure(
          "unexpected character '\(character)'", line: tokenLine, column: tokenColumn)
      }
      return tokens
    }

    private mutating func lexString(
      into tokens: inout [Token], line tokenLine: Int, column tokenColumn: Int
    ) throws {
      if index + 2 < characters.count, characters[index + 1] == "\"",
        characters[index + 2] == "\""
      {
        advance("\"")
        advance("\"")
        advance("\"")
        var closed = false
        while index < characters.count {
          if index + 2 < characters.count, characters[index] == "\"",
            characters[index + 1] == "\"", characters[index + 2] == "\""
          {
            advance("\"")
            advance("\"")
            advance("\"")
            closed = true
            break
          }
          advance(characters[index])
        }
        guard closed else {
          throw failure("unterminated block string", line: tokenLine, column: tokenColumn)
        }
      } else {
        advance("\"")
        var closed = false
        while index < characters.count {
          let current = characters[index]
          if current == "\"" {
            advance(current)
            closed = true
            break
          }
          guard current != "\n", current != "\r" else {
            throw failure("newline is not allowed in a string", line: line, column: column)
          }
          if current == "\\" {
            advance(current)
            guard index < characters.count else { break }
            advance(characters[index])
          } else {
            advance(current)
          }
        }
        guard closed else {
          throw failure("unterminated string", line: tokenLine, column: tokenColumn)
        }
      }
      tokens.append(Token(kind: .string, line: tokenLine, column: tokenColumn))
    }

    private mutating func lexNumber(
      into tokens: inout [Token], line tokenLine: Int, column tokenColumn: Int
    ) throws {
      if characters[index] == "-" { advance("-") }
      guard index < characters.count, characters[index].isNumber else {
        throw failure("invalid number", line: tokenLine, column: tokenColumn)
      }
      while index < characters.count, characters[index].isNumber {
        advance(characters[index])
      }
      if index < characters.count, characters[index] == "." {
        advance(".")
        guard index < characters.count, characters[index].isNumber else {
          throw failure("invalid number", line: line, column: column)
        }
        while index < characters.count, characters[index].isNumber {
          advance(characters[index])
        }
      }
      if index < characters.count
        && (characters[index] == "e" || characters[index] == "E")
      {
        advance(characters[index])
        if index < characters.count, characters[index] == "+" || characters[index] == "-" {
          advance(characters[index])
        }
        guard index < characters.count, characters[index].isNumber else {
          throw failure("invalid number exponent", line: line, column: column)
        }
        while index < characters.count, characters[index].isNumber {
          advance(characters[index])
        }
      }
      tokens.append(Token(kind: .number, line: tokenLine, column: tokenColumn))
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

    private func failure(_ message: String, line: Int, column: Int) -> BiuError {
      .validation("Invalid GraphQL document at line \(line), column \(column): \(message)")
    }
  }

  private struct Parser {
    let tokens: [Token]
    var index = 0

    mutating func parseDocument() throws -> GraphQLDocumentInfo {
      var operations = [GraphQLOperation]()
      while !isAtEnd {
        guard case .name(let name) = peek.kind else {
          if isPunctuation("{") {
            try consumeSelectionSet()
            operations.append(GraphQLOperation(kind: .query, name: nil))
            continue
          }
          throw error("expected query, mutation, subscription, fragment, or selection set")
        }
        switch name {
        case "query", "mutation", "subscription":
          operations.append(try parseOperation(kind: GraphQLOperationKind(rawValue: name)!))
        case "fragment":
          try parseFragment()
        default:
          throw error("unexpected definition '\(name)'")
        }
      }
      guard !operations.isEmpty else {
        throw error("document does not contain an operation")
      }
      let namedOperations = operations.compactMap(\.name)
      guard Set(namedOperations).count == namedOperations.count else {
        throw error("operation names must be unique")
      }
      guard !operations.contains(where: { $0.name == nil }) || operations.count == 1 else {
        throw error("an anonymous operation cannot be combined with other operations")
      }
      return GraphQLDocumentInfo(operations: operations)
    }

    private mutating func parseOperation(kind: GraphQLOperationKind) throws -> GraphQLOperation {
      _ = consume()
      let name: String?
      if case .name(let value) = peek.kind {
        name = value
        _ = consume()
      } else {
        name = nil
      }
      while !isPunctuation("{") {
        guard !isAtEnd else { throw error("operation is missing a selection set") }
        if isPunctuation("(") {
          try consumeBalanced(open: "(", close: ")")
        } else if isPunctuation("[") {
          try consumeBalanced(open: "[", close: "]")
        } else {
          _ = consume()
        }
      }
      try consumeSelectionSet()
      return GraphQLOperation(kind: kind, name: name)
    }

    private mutating func parseFragment() throws {
      _ = consume()
      guard case .name = peek.kind else { throw error("fragment name is missing") }
      _ = consume()
      guard case .name("on") = peek.kind else {
        throw error("fragment must contain an 'on' type condition")
      }
      _ = consume()
      guard case .name = peek.kind else { throw error("fragment type condition is missing") }
      _ = consume()
      while !isPunctuation("{") {
        guard !isAtEnd else { throw error("fragment is missing a selection set") }
        if isPunctuation("(") {
          try consumeBalanced(open: "(", close: ")")
        } else if isPunctuation("[") {
          try consumeBalanced(open: "[", close: "]")
        } else {
          _ = consume()
        }
      }
      try consumeSelectionSet()
    }

    private mutating func consumeSelectionSet() throws {
      try consumeExpected("{")
      var depth = 1
      while depth > 0 {
        guard !isAtEnd else { throw error("selection set is not closed") }
        if isPunctuation("{") {
          depth += 1
        } else if isPunctuation("}") {
          depth -= 1
        }
        _ = consume()
      }
    }

    private mutating func consumeBalanced(open: Character, close: Character) throws {
      try consumeExpected(open)
      var depth = 1
      while depth > 0 {
        guard !isAtEnd else {
          throw error("expected '\(close)' before the end of the document")
        }
        if isPunctuation(open) {
          depth += 1
        } else if isPunctuation(close) {
          depth -= 1
        }
        _ = consume()
      }
    }

    private mutating func consumeExpected(_ punctuation: Character) throws {
      guard isPunctuation(punctuation) else {
        throw error("expected '\(punctuation)'")
      }
      _ = consume()
    }

    private var isAtEnd: Bool { index >= tokens.count }

    private var peek: Token {
      guard !tokens.isEmpty else {
        return Token(kind: .name(""), line: 1, column: 1)
      }
      return tokens[min(index, tokens.count - 1)]
    }

    private func isPunctuation(_ punctuation: Character) -> Bool {
      guard !isAtEnd else { return false }
      if case .punctuation(punctuation) = peek.kind { return true }
      return false
    }

    @discardableResult
    private mutating func consume() -> Token {
      let token = peek
      index += 1
      return token
    }

    private func error(_ message: String) -> BiuError {
      let token = isAtEnd ? tokens.last : peek
      return .validation(
        "Invalid GraphQL document at line \(token?.line ?? 1), column \(token?.column ?? 1): \(message)"
      )
    }
  }
}
