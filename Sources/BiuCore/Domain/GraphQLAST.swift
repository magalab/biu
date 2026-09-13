import Foundation

public struct GraphQLSourceLocation: Codable, Hashable, Sendable {
  public let line: Int
  public let column: Int

  public init(line: Int, column: Int) {
    self.line = max(1, line)
    self.column = max(1, column)
  }
}

public indirect enum GraphQLTypeReference: Codable, Hashable, Sendable {
  case named(String)
  case list(GraphQLTypeReference)
  case nonNull(GraphQLTypeReference)

  public var namedType: String {
    switch self {
    case .named(let name): return name
    case .list(let element), .nonNull(let element): return element.namedType
    }
  }

  public var isNonNull: Bool {
    if case .nonNull = self { return true }
    return false
  }

  public var displayName: String {
    switch self {
    case .named(let name): return name
    case .list(let element): return "[\(element.displayName)]"
    case .nonNull(let element): return "\(element.displayName)!"
    }
  }
}

public struct GraphQLVariableDefinition: Codable, Hashable, Sendable {
  public let name: String
  public let type: GraphQLTypeReference
  public let defaultValue: GraphQLValue?
  public let directives: [GraphQLDirective]
  public let location: GraphQLSourceLocation

  public init(
    name: String, type: GraphQLTypeReference, defaultValue: GraphQLValue? = nil,
    directives: [GraphQLDirective] = [], location: GraphQLSourceLocation = .init(line: 1, column: 1)
  ) {
    self.name = name
    self.type = type
    self.defaultValue = defaultValue
    self.directives = directives
    self.location = location
  }
}

public struct GraphQLArgument: Codable, Hashable, Sendable {
  public let name: String
  public let value: GraphQLValue
  public let location: GraphQLSourceLocation

  public init(
    name: String, value: GraphQLValue, location: GraphQLSourceLocation = .init(line: 1, column: 1)
  ) {
    self.name = name
    self.value = value
    self.location = location
  }
}

public struct GraphQLDirective: Codable, Hashable, Sendable {
  public let name: String
  public let arguments: [GraphQLArgument]
  public let location: GraphQLSourceLocation

  public init(
    name: String, arguments: [GraphQLArgument] = [],
    location: GraphQLSourceLocation = .init(line: 1, column: 1)
  ) {
    self.name = name
    self.arguments = arguments
    self.location = location
  }
}

public struct GraphQLObjectField: Codable, Hashable, Sendable {
  public let name: String
  public let value: GraphQLValue
  public let location: GraphQLSourceLocation

  public init(
    name: String, value: GraphQLValue, location: GraphQLSourceLocation = .init(line: 1, column: 1)
  ) {
    self.name = name
    self.value = value
    self.location = location
  }
}

public indirect enum GraphQLValue: Codable, Hashable, Sendable {
  case variable(String)
  case null
  case boolean(Bool)
  case integer(Int64)
  case float(Double)
  case string(String)
  case enumValue(String)
  case list([GraphQLValue])
  case object([GraphQLObjectField])
}

public struct GraphQLFieldSelection: Codable, Hashable, Sendable {
  public let name: String
  public let alias: String?
  public let arguments: [GraphQLArgument]
  public let directives: [GraphQLDirective]
  public let selectionSet: [GraphQLSelection]
  public let location: GraphQLSourceLocation

  public init(
    name: String, alias: String? = nil, arguments: [GraphQLArgument] = [],
    directives: [GraphQLDirective] = [], selectionSet: [GraphQLSelection] = [],
    location: GraphQLSourceLocation = .init(line: 1, column: 1)
  ) {
    self.name = name
    self.alias = alias
    self.arguments = arguments
    self.directives = directives
    self.selectionSet = selectionSet
    self.location = location
  }
}

public struct GraphQLInlineFragment: Codable, Hashable, Sendable {
  public let typeCondition: String?
  public let directives: [GraphQLDirective]
  public let selectionSet: [GraphQLSelection]
  public let location: GraphQLSourceLocation

  public init(
    typeCondition: String? = nil, directives: [GraphQLDirective] = [],
    selectionSet: [GraphQLSelection], location: GraphQLSourceLocation = .init(line: 1, column: 1)
  ) {
    self.typeCondition = typeCondition
    self.directives = directives
    self.selectionSet = selectionSet
    self.location = location
  }
}

public indirect enum GraphQLSelection: Codable, Hashable, Sendable {
  case field(GraphQLFieldSelection)
  case fragmentSpread(name: String, directives: [GraphQLDirective], location: GraphQLSourceLocation)
  case inlineFragment(GraphQLInlineFragment)
}

public struct GraphQLOperationDefinition: Codable, Hashable, Sendable {
  public let kind: GraphQLOperationKind
  public let name: String?
  public let variables: [GraphQLVariableDefinition]
  public let directives: [GraphQLDirective]
  public let selectionSet: [GraphQLSelection]
  public let location: GraphQLSourceLocation

  public init(
    kind: GraphQLOperationKind, name: String? = nil,
    variables: [GraphQLVariableDefinition] = [], directives: [GraphQLDirective] = [],
    selectionSet: [GraphQLSelection], location: GraphQLSourceLocation = .init(line: 1, column: 1)
  ) {
    self.kind = kind
    self.name = name
    self.variables = variables
    self.directives = directives
    self.selectionSet = selectionSet
    self.location = location
  }
}

public struct GraphQLFragmentDefinition: Codable, Hashable, Sendable {
  public let name: String
  public let typeCondition: String
  public let directives: [GraphQLDirective]
  public let selectionSet: [GraphQLSelection]
  public let location: GraphQLSourceLocation

  public init(
    name: String, typeCondition: String, directives: [GraphQLDirective] = [],
    selectionSet: [GraphQLSelection], location: GraphQLSourceLocation = .init(line: 1, column: 1)
  ) {
    self.name = name
    self.typeCondition = typeCondition
    self.directives = directives
    self.selectionSet = selectionSet
    self.location = location
  }
}

public struct GraphQLExecutableDocument: Codable, Hashable, Sendable {
  public let operations: [GraphQLOperationDefinition]
  public let fragments: [GraphQLFragmentDefinition]

  public init(
    operations: [GraphQLOperationDefinition], fragments: [GraphQLFragmentDefinition] = []
  ) {
    self.operations = operations
    self.fragments = fragments
  }

  public var info: GraphQLDocumentInfo {
    GraphQLDocumentInfo(
      operations: operations.map { GraphQLOperation(kind: $0.kind, name: $0.name) })
  }

  public func operation(named name: String?) throws -> GraphQLOperationDefinition {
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

public enum GraphQLExecutableDocumentParser {
  public static func parse(_ document: String) throws -> GraphQLExecutableDocument {
    var lexer = GraphQLTokenLexer(document)
    let tokens = try lexer.lex()
    var parser = GraphQLExecutableParser(tokens: tokens)
    return try parser.parseDocument()
  }
}

private struct GraphQLSyntaxToken: Sendable, Hashable {
  enum Kind: Sendable, Hashable {
    case name(String)
    case string(String)
    case integer(String)
    case float(String)
    case punctuation(Character)
    case spread
  }

  let kind: Kind
  let location: GraphQLSourceLocation
}

private struct GraphQLTokenLexer {
  let characters: [Character]
  var index = 0
  var line = 1
  var column = 1

  init(_ document: String) {
    characters = Array(document)
  }

  mutating func lex() throws -> [GraphQLSyntaxToken] {
    var tokens = [GraphQLSyntaxToken]()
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
      if character == "." {
        guard index + 2 < characters.count, characters[index + 1] == ".",
          characters[index + 2] == "."
        else { throw failure("expected a spread operator", at: location) }
        advance(".")
        advance(".")
        advance(".")
        tokens.append(GraphQLSyntaxToken(kind: .spread, location: location))
        continue
      }
      if "!$():=@[]{|}&".contains(character) {
        advance(character)
        tokens.append(GraphQLSyntaxToken(kind: .punctuation(character), location: location))
        continue
      }
      if character == "\"" {
        tokens.append(try lexString(at: location))
        continue
      }
      if character == "-" || character.isNumber {
        tokens.append(try lexNumber(at: location))
        continue
      }
      if character == "_" || isASCIINameStart(character) {
        var value = ""
        while index < characters.count {
          let current = characters[index]
          guard current == "_" || isASCIINameStart(current) || current.isNumber else { break }
          value.append(current)
          advance(current)
        }
        tokens.append(GraphQLSyntaxToken(kind: .name(value), location: location))
        continue
      }
      throw failure("unexpected character '\(character)'", at: location)
    }
    return tokens
  }

  private mutating func lexString(at location: GraphQLSourceLocation) throws -> GraphQLSyntaxToken {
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
          return GraphQLSyntaxToken(kind: .string(value), location: location)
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
        return GraphQLSyntaxToken(kind: .string(value), location: location)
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

  private mutating func lexNumber(at location: GraphQLSourceLocation) throws -> GraphQLSyntaxToken {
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
    return GraphQLSyntaxToken(kind: isFloat ? .float(value) : .integer(value), location: location)
  }

  private func decodeEscape(
    _ escaped: Character, at location: GraphQLSourceLocation
  ) throws -> Character {
    switch escaped {
    case "\"": return "\""
    case "\\": return "\\"
    case "/": return "/"
    case "b": return "\u{8}"
    case "f": return "\u{c}"
    case "n": return "\n"
    case "r": return "\r"
    case "t": return "\t"
    default:
      throw failure("unsupported escape sequence", at: location)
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

  private func isASCIINameStart(_ character: Character) -> Bool {
    ("a"..."z").contains(character) || ("A"..."Z").contains(character)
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
      "Invalid GraphQL document at line \(location.line), column \(location.column): \(message)")
  }
}

private struct GraphQLExecutableParser {
  let tokens: [GraphQLSyntaxToken]
  var index = 0

  mutating func parseDocument() throws -> GraphQLExecutableDocument {
    var operations = [GraphQLOperationDefinition]()
    var fragments = [GraphQLFragmentDefinition]()
    var fragmentNames = Set<String>()
    while !isAtEnd {
      if isPunctuation("{") {
        let location = peek.location
        operations.append(
          GraphQLOperationDefinition(
            kind: .query, selectionSet: try parseSelectionSet(), location: location))
        continue
      }
      let definitionName = try expectName()
      switch definitionName.value {
      case "query", "mutation", "subscription":
        let kind = GraphQLOperationKind(rawValue: definitionName.value)!
        operations.append(try parseOperation(kind: kind, location: definitionName.location))
      case "fragment":
        let fragment = try parseFragment(location: definitionName.location)
        guard fragmentNames.insert(fragment.name).inserted else {
          throw error("fragment names must be unique")
        }
        fragments.append(fragment)
      default:
        throw error("unexpected definition '\(definitionName.value)'")
      }
    }
    guard !operations.isEmpty else { throw error("document does not contain an operation") }
    let namedOperations = operations.compactMap(\.name)
    guard Set(namedOperations).count == namedOperations.count else {
      throw error("operation names must be unique")
    }
    guard !operations.contains(where: { $0.name == nil }) || operations.count == 1 else {
      throw error("an anonymous operation cannot be combined with other operations")
    }
    return GraphQLExecutableDocument(operations: operations, fragments: fragments)
  }

  private mutating func parseOperation(
    kind: GraphQLOperationKind, location: GraphQLSourceLocation
  ) throws -> GraphQLOperationDefinition {
    let name: String?
    if case .name(let value) = peek.kind {
      name = value
      _ = consume()
    } else {
      name = nil
    }
    let variables = isPunctuation("(") ? try parseVariableDefinitions() : []
    let directives = try parseDirectives()
    guard isPunctuation("{") else { throw error("operation is missing a selection set") }
    return GraphQLOperationDefinition(
      kind: kind, name: name, variables: variables, directives: directives,
      selectionSet: try parseSelectionSet(), location: location)
  }

  private mutating func parseFragment(location: GraphQLSourceLocation) throws
    -> GraphQLFragmentDefinition
  {
    let name = try expectName()
    guard name.value != "on" else { throw error("fragment name is missing") }
    let on = try expectName()
    guard on.value == "on" else { throw error("fragment must contain an 'on' type condition") }
    let typeCondition = try expectName()
    let directives = try parseDirectives()
    guard isPunctuation("{") else { throw error("fragment is missing a selection set") }
    return GraphQLFragmentDefinition(
      name: name.value, typeCondition: typeCondition.value, directives: directives,
      selectionSet: try parseSelectionSet(), location: location)
  }

  private mutating func parseVariableDefinitions() throws -> [GraphQLVariableDefinition] {
    try expectPunctuation("(")
    var definitions = [GraphQLVariableDefinition]()
    while !isPunctuation(")") {
      guard !isAtEnd else { throw error("variable definitions are not closed") }
      try expectPunctuation("$")
      let name = try expectName()
      try expectPunctuation(":")
      let type = try parseTypeReference()
      var defaultValue: GraphQLValue?
      if isPunctuation("=") {
        _ = consume()
        defaultValue = try parseValue()
      } else {
        defaultValue = nil
      }
      let directives = try parseDirectives()
      definitions.append(
        GraphQLVariableDefinition(
          name: name.value, type: type, defaultValue: defaultValue, directives: directives,
          location: name.location))
    }
    try expectPunctuation(")")
    return definitions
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
    return isPunctuation("!") ? .nonNull(consumeAndReturn(type)) : type
  }

  private mutating func consumeAndReturn(_ value: GraphQLTypeReference) -> GraphQLTypeReference {
    _ = consume()
    return value
  }

  private mutating func parseSelectionSet() throws -> [GraphQLSelection] {
    try expectPunctuation("{")
    var selections = [GraphQLSelection]()
    while !isPunctuation("}") {
      guard !isAtEnd else { throw error("selection set is not closed") }
      selections.append(try parseSelection())
    }
    try expectPunctuation("}")
    guard !selections.isEmpty else { throw error("selection set cannot be empty") }
    return selections
  }

  private mutating func parseSelection() throws -> GraphQLSelection {
    if case .spread = peek.kind {
      let location = consume().location
      if case .name("on") = peek.kind {
        _ = consume()
        let typeCondition = try expectName().value
        let directives = try parseDirectives()
        return .inlineFragment(
          GraphQLInlineFragment(
            typeCondition: typeCondition, directives: directives,
            selectionSet: try parseSelectionSet(), location: location))
      }
      if case .punctuation("@") = peek.kind {
        return .inlineFragment(
          GraphQLInlineFragment(
            directives: try parseDirectives(), selectionSet: try parseSelectionSet(),
            location: location))
      }
      let name = try expectName()
      return .fragmentSpread(
        name: name.value, directives: try parseDirectives(), location: location)
    }

    let first = try expectName()
    let alias: String?
    let fieldName: String
    if isPunctuation(":") {
      _ = consume()
      alias = first.value
      fieldName = try expectName().value
    } else {
      alias = nil
      fieldName = first.value
    }
    let arguments = isPunctuation("(") ? try parseArguments() : []
    let directives = try parseDirectives()
    let selectionSet = isPunctuation("{") ? try parseSelectionSet() : []
    return .field(
      GraphQLFieldSelection(
        name: fieldName, alias: alias, arguments: arguments, directives: directives,
        selectionSet: selectionSet, location: first.location))
  }

  private mutating func parseArguments() throws -> [GraphQLArgument] {
    try expectPunctuation("(")
    var arguments = [GraphQLArgument]()
    while !isPunctuation(")") {
      guard !isAtEnd else { throw error("argument list is not closed") }
      let name = try expectName()
      try expectPunctuation(":")
      arguments.append(
        GraphQLArgument(name: name.value, value: try parseValue(), location: name.location))
    }
    try expectPunctuation(")")
    return arguments
  }

  private mutating func parseDirectives() throws -> [GraphQLDirective] {
    var directives = [GraphQLDirective]()
    while isPunctuation("@") {
      let location = consume().location
      let name = try expectName()
      directives.append(
        GraphQLDirective(
          name: name.value, arguments: isPunctuation("(") ? try parseArguments() : [],
          location: location))
    }
    return directives
  }

  private mutating func parseValue() throws -> GraphQLValue {
    switch peek.kind {
    case .punctuation("$"):
      _ = consume()
      return .variable(try expectName().value)
    case .punctuation("["):
      _ = consume()
      var values = [GraphQLValue]()
      while !isPunctuation("]") {
        guard !isAtEnd else { throw error("list value is not closed") }
        values.append(try parseValue())
      }
      try expectPunctuation("]")
      return .list(values)
    case .punctuation("{"):
      _ = consume()
      var fields = [GraphQLObjectField]()
      while !isPunctuation("}") {
        guard !isAtEnd else { throw error("input object is not closed") }
        let name = try expectName()
        try expectPunctuation(":")
        fields.append(
          GraphQLObjectField(name: name.value, value: try parseValue(), location: name.location))
      }
      try expectPunctuation("}")
      return .object(fields)
    case .string(let value):
      _ = consume()
      return .string(value)
    case .integer(let value):
      _ = consume()
      guard let integer = Int64(value) else { throw error("invalid integer value") }
      return .integer(integer)
    case .float(let value):
      _ = consume()
      guard let number = Double(value) else { throw error("invalid floating-point value") }
      return .float(number)
    case .name(let name):
      _ = consume()
      if name == "null" { return .null }
      if name == "true" { return .boolean(true) }
      if name == "false" { return .boolean(false) }
      return .enumValue(name)
    default:
      throw error("expected a GraphQL value")
    }
  }

  private var isAtEnd: Bool { index >= tokens.count }

  private var peek: GraphQLSyntaxToken {
    guard index < tokens.count else {
      return GraphQLSyntaxToken(
        kind: .name(""), location: tokens.last?.location ?? .init(line: 1, column: 1))
    }
    return tokens[index]
  }

  private func isPunctuation(_ value: Character) -> Bool {
    guard !isAtEnd else { return false }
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
  private mutating func consume() -> GraphQLSyntaxToken {
    let token = peek
    index += 1
    return token
  }

  private func error(_ message: String) -> BiuError {
    .validation(
      "Invalid GraphQL document at line \(peek.location.line), column \(peek.location.column): \(message)"
    )
  }
}
