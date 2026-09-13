import Foundation

/// Canonicalizes a GraphQL executable document for display in the query editor.
///
/// Formatting is intentionally syntax-preserving: it keeps comments and the original spelling
/// of literals while normalizing whitespace and indentation. The executable parser runs first so
/// an invalid document is never partially rewritten.
public enum GraphQLQueryFormatter {
  public static func format(_ source: String) throws -> String {
    _ = try GraphQLExecutableDocumentParser.parse(source)
    var lexer = GraphQLFormattingLexer(source)
    let tokens = try lexer.lex()
    return GraphQLFormattingWriter(tokens: tokens).render()
  }
}

private struct GraphQLFormatToken {
  enum Kind: Equatable {
    case name(String)
    case string(String)
    case number(String)
    case punctuation(Character)
    case spread
    case comma
    case comment(String)
  }

  let kind: Kind
}

private struct GraphQLFormattingLexer {
  let characters: [Character]
  var index = 0

  init(_ source: String) {
    characters = Array(source)
  }

  mutating func lex() throws -> [GraphQLFormatToken] {
    var tokens = [GraphQLFormatToken]()
    while index < characters.count {
      let character = characters[index]
      if character == "\u{FEFF}" || character == " " || character == "\t"
        || character == "\n" || character == "\r"
      {
        index += 1
        continue
      }
      if character == "," {
        index += 1
        tokens.append(GraphQLFormatToken(kind: .comma))
        continue
      }
      if character == "#" {
        var value = "#"
        index += 1
        while index < characters.count, characters[index] != "\n" {
          value.append(characters[index])
          index += 1
        }
        tokens.append(GraphQLFormatToken(kind: .comment(value)))
        continue
      }
      if character == "." {
        guard index + 2 < characters.count,
          characters[index + 1] == ".", characters[index + 2] == "."
        else {
          throw BiuError.validation("Invalid GraphQL spread operator")
        }
        index += 3
        tokens.append(GraphQLFormatToken(kind: .spread))
        continue
      }
      if "!$():=@[]{|}&".contains(character) {
        index += 1
        tokens.append(GraphQLFormatToken(kind: .punctuation(character)))
        continue
      }
      if character == "\"" {
        tokens.append(GraphQLFormatToken(kind: .string(try lexString())))
        continue
      }
      if character == "-" || character.isNumber {
        tokens.append(GraphQLFormatToken(kind: .number(lexNumber())))
        continue
      }
      if character == "_" || isASCIINameStart(character) {
        var value = ""
        while index < characters.count {
          let current = characters[index]
          guard current == "_" || isASCIINameStart(current) || current.isNumber else { break }
          value.append(current)
          index += 1
        }
        tokens.append(GraphQLFormatToken(kind: .name(value)))
        continue
      }
      throw BiuError.validation("Invalid GraphQL character '\(character)'")
    }
    return tokens
  }

  private mutating func lexString() throws -> String {
    let start = index
    let isBlockString =
      index + 2 < characters.count
      && characters[index + 1] == "\"" && characters[index + 2] == "\""
    if isBlockString {
      index += 3
      while index + 2 < characters.count {
        if characters[index] == "\"", characters[index + 1] == "\"",
          characters[index + 2] == "\""
        {
          index += 3
          return String(characters[start..<index])
        }
        index += 1
      }
      throw BiuError.validation("Invalid GraphQL block string")
    }

    index += 1
    var escaped = false
    while index < characters.count {
      let character = characters[index]
      index += 1
      if escaped {
        escaped = false
      } else if character == "\\" {
        escaped = true
      } else if character == "\"" {
        return String(characters[start..<index])
      }
    }
    throw BiuError.validation("Invalid GraphQL string")
  }

  private mutating func lexNumber() -> String {
    let start = index
    while index < characters.count {
      let character = characters[index]
      guard character.isNumber || ".eE+-".contains(character) else { break }
      index += 1
    }
    return String(characters[start..<index])
  }

  private func isASCIINameStart(_ character: Character) -> Bool {
    ("a"..."z").contains(character) || ("A"..."Z").contains(character)
  }
}

private struct GraphQLFormattingWriter {
  private enum BraceContext {
    case selection
    case value
  }

  let tokens: [GraphQLFormatToken]
  var output = ""
  var indent = 0
  var atLineStart = true
  var previous: GraphQLFormatToken.Kind?
  var parenthesesDepth = 0
  var bracketsDepth = 0
  private var braceContexts = [BraceContext]()
  var spreadPhase = 0

  init(tokens: [GraphQLFormatToken]) {
    self.tokens = tokens
  }

  func render() -> String {
    var writer = self
    for index in tokens.indices {
      writer.write(tokens[index], next: index + 1 < tokens.count ? tokens[index + 1] : nil)
    }
    return writer.output.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var isAtSelectionLevel: Bool {
    braceContexts.last == .selection && parenthesesDepth == 0 && bracketsDepth == 0
  }

  private mutating func write(_ token: GraphQLFormatToken, next: GraphQLFormatToken?) {
    switch token.kind {
    case .comment(let value):
      if !atLineStart { newline() }
      writeRaw(value)
      newline()
    case .name(let value):
      if isAtSelectionLevel && shouldStartSelectionLine {
        newline()
      } else if shouldSeparateWord {
        ensureSpace()
      }
      writeRaw(value)
      if spreadPhase == 1 {
        spreadPhase = value == "on" ? 2 : 0
      } else if spreadPhase == 2 {
        spreadPhase = 0
      }
    case .string(let value), .number(let value):
      if shouldSeparateWord { ensureSpace() }
      writeRaw(value)
    case .spread:
      if isAtSelectionLevel && !atLineStart { newline() }
      writeRaw("...")
      spreadPhase = 1
    case .comma:
      trimTrailingSpaces()
      writeRaw(",")
      if isAtSelectionLevel { newline() } else { writeRaw(" ") }
    case .punctuation(let value):
      writePunctuation(value, next: next)
    }
    previous = token.kind
  }

  private var shouldStartSelectionLine: Bool {
    guard !atLineStart else { return false }
    if spreadPhase != 0 { return false }
    switch previous {
    case .name, .punctuation(")"):
      return true
    default:
      return false
    }
  }

  private var shouldSeparateWord: Bool {
    switch previous {
    case .name, .string, .number, .comma, .punctuation(")"), .punctuation("]"):
      return true
    case .spread:
      return false
    default:
      return false
    }
  }

  private mutating func writePunctuation(_ value: Character, next: GraphQLFormatToken?) {
    switch value {
    case "{":
      if isValueBrace {
        writeRaw("{")
      } else {
        ensureSpace()
        writeRaw("{")
        indent += 1
        newline()
      }
      braceContexts.append(isValueBrace ? .value : .selection)
    case "}":
      let context = braceContexts.popLast() ?? .selection
      if context == .selection {
        newline()
        indent = max(0, indent - 1)
        writeRaw("}")
        if next != nil { newline() }
      } else {
        trimTrailingSpaces()
        writeRaw("}")
      }
    case "(":
      writeRaw("(")
      parenthesesDepth += 1
    case ")":
      trimTrailingSpaces()
      writeRaw(")")
      parenthesesDepth = max(0, parenthesesDepth - 1)
    case "[":
      writeRaw("[")
      bracketsDepth += 1
    case "]":
      trimTrailingSpaces()
      writeRaw("]")
      bracketsDepth = max(0, bracketsDepth - 1)
    case ":":
      trimTrailingSpaces()
      writeRaw(": ")
    case "=":
      trimTrailingSpaces()
      writeRaw(" = ")
    case "!":
      trimTrailingSpaces()
      writeRaw("!")
    case "$":
      writeRaw("$")
    case "@":
      ensureSpace()
      writeRaw("@")
    case "|", "&":
      trimTrailingSpaces()
      ensureSpace()
      writeRaw(String(value))
      writeRaw(" ")
    default:
      writeRaw(String(value))
    }
  }

  private var isValueBrace: Bool {
    switch previous {
    case .punctuation(":"), .punctuation("="), .punctuation("["), .comma:
      return true
    default:
      return false
    }
  }

  private mutating func writeRaw(_ value: String) {
    if atLineStart {
      output += String(repeating: "  ", count: indent)
      atLineStart = false
    }
    output += value
    atLineStart = value.last == "\n"
  }

  private mutating func ensureSpace() {
    guard !atLineStart, !output.hasSuffix(" "), !output.hasSuffix("\n") else { return }
    output.append(" ")
  }

  private mutating func trimTrailingSpaces() {
    while output.last == " " { output.removeLast() }
  }

  private mutating func newline() {
    trimTrailingSpaces()
    guard !atLineStart else { return }
    output.append("\n")
    atLineStart = true
  }
}
