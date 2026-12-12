import Foundation
import GRDB

enum SQLStatementPolicy {
  static func validateReadOnly(statement: Statement, sql: String) throws {
    guard statement.columnCount > 0 else {
      throw SQLiteInspectorError.statementMustBeReadOnly
    }
    guard statement.isReadonly else {
      throw SQLiteInspectorError.statementMustBeReadOnly
    }
    let tokens = SQLTokenScanner.tokens(in: sql)
    if tokens.contains("LOAD_EXTENSION") || tokens.contains("ATTACH") || tokens.contains("DETACH") {
      throw SQLiteInspectorError.unsupportedStatement("external database or extension access")
    }
    if tokens.first == "PRAGMA" && !isAllowedReadOnlyPragma(tokens) {
      throw SQLiteInspectorError.unsupportedStatement("this PRAGMA")
    }
  }

  static func validateMutation(statement: Statement, sql: String) throws {
    guard !statement.isReadonly else {
      throw SQLiteInspectorError.unsupportedStatement("read-only SQL in direct edit mode")
    }
    try validateMutation(sql: sql)
  }

  static func validateMutation(sql: String) throws {
    let tokens = SQLTokenScanner.tokens(in: sql)
    let blocked: Set<String> = [
      "ATTACH", "DETACH", "LOAD_EXTENSION", "VACUUM", "BEGIN", "COMMIT", "ROLLBACK",
      "SAVEPOINT", "RELEASE", "PRAGMA",
    ]
    if let token = tokens.first(where: blocked.contains) {
      throw SQLiteInspectorError.unsupportedStatement(token)
    }
  }

  private static func isAllowedReadOnlyPragma(_ tokens: [String]) -> Bool {
    guard tokens.count >= 2 else { return false }
    let allowed: Set<String> = [
      "TABLE_INFO", "TABLE_XINFO", "INDEX_LIST", "INDEX_INFO", "INDEX_XINFO",
      "FOREIGN_KEY_LIST", "SCHEMA_VERSION", "USER_VERSION", "PAGE_COUNT", "FREELIST_COUNT",
      "INTEGRITY_CHECK", "QUICK_CHECK",
    ]
    return allowed.contains(tokens[1])
  }
}

enum SQLTokenScanner {
  static func tokens(in sql: String) -> [String] {
    let characters = Array(sql.utf8)
    var tokens: [String] = []
    var index = 0

    while index < characters.count {
      let byte = characters[index]
      if byte == 45, index + 1 < characters.count, characters[index + 1] == 45 {
        index += 2
        while index < characters.count && characters[index] != 10 { index += 1 }
        continue
      }
      if byte == 47, index + 1 < characters.count, characters[index + 1] == 42 {
        index += 2
        while index + 1 < characters.count {
          if characters[index] == 42 && characters[index + 1] == 47 {
            index += 2
            break
          }
          index += 1
        }
        continue
      }
      if byte == 39 || byte == 34 || byte == 96 {
        let quote = byte
        index += 1
        while index < characters.count {
          if characters[index] == quote {
            if index + 1 < characters.count && characters[index + 1] == quote {
              index += 2
            } else {
              index += 1
              break
            }
          } else {
            index += 1
          }
        }
        continue
      }
      if byte == 91 {
        index += 1
        while index < characters.count && characters[index] != 93 { index += 1 }
        if index < characters.count { index += 1 }
        continue
      }
      if isWordByte(byte) {
        let start = index
        index += 1
        while index < characters.count && isWordByte(characters[index]) { index += 1 }
        tokens.append(String(decoding: characters[start..<index], as: UTF8.self).uppercased())
      } else {
        index += 1
      }
    }
    return tokens
  }

  private static func isWordByte(_ byte: UInt8) -> Bool {
    (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57)
      || byte == 95
  }
}
