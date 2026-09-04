import BiuCore
import Foundation
import SwiftUI

enum SQLiteSQLFormatter {
  static func splitStatements(_ sql: String) -> [String] {
    let characters = Array(sql)
    var statements: [String] = []
    var statement = ""
    var quote: Character?
    var index = 0

    func appendStatement() {
      let trimmed = statement.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        statements.append(trimmed)
      }
      statement = ""
    }

    while index < characters.count {
      let character = characters[index]
      statement.append(character)

      if let activeQuote = quote {
        if character == activeQuote {
          if index + 1 < characters.count, characters[index + 1] == activeQuote {
            statement.append(characters[index + 1])
            index += 1
          } else {
            quote = nil
          }
        }
      } else if character == "'" || character == "\"" || character == "\u{60}" {
        quote = character
      } else if character == ";" {
        statement.removeLast()
        appendStatement()
      }

      index += 1
    }

    appendStatement()
    return statements
  }

  static func format(_ sql: String) -> String {
    let characters = Array(sql.trimmingCharacters(in: .whitespacesAndNewlines))
    var output = ""
    var pendingSpace = false
    var parentheses = 0
    var index = 0

    func appendPendingSpace() {
      guard pendingSpace, !output.isEmpty, output.last != "\n" else {
        pendingSpace = false
        return
      }
      output.append(" ")
      pendingSpace = false
    }

    func trimTrailingWhitespace() {
      while output.last == " " || output.last == "\n" {
        output.removeLast()
      }
    }

    while index < characters.count {
      let character = characters[index]

      if character == "'" || character == "\"" || character == "\u{60}" {
        appendPendingSpace()
        output.append(character)
        index += 1
        while index < characters.count {
          let quotedCharacter = characters[index]
          output.append(quotedCharacter)
          index += 1
          if quotedCharacter == character {
            if index < characters.count, characters[index] == character {
              output.append(characters[index])
              index += 1
            } else {
              break
            }
          }
        }
        continue
      }

      if character.isWhitespace {
        pendingSpace = true
        index += 1
        continue
      }

      if character == "(" {
        appendPendingSpace()
        output.append(character)
        parentheses += 1
        if parentheses == 1 {
          output.append("\n  ")
        }
        index += 1
        continue
      }

      if character == ")" {
        trimTrailingWhitespace()
        parentheses = max(parentheses - 1, 0)
        if parentheses == 0 {
          output.append("\n)")
        } else {
          output.append(character)
        }
        index += 1
        continue
      }

      if character == "," && parentheses == 1 {
        trimTrailingWhitespace()
        output.append(",\n  ")
        index += 1
        continue
      }

      appendPendingSpace()
      output.append(character)
      index += 1
    }

    return output.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

struct SQLiteSQLCodeView: View {
  let title: LocalizedStringKey
  let sqls: [String]

  init(sql: String?, title: LocalizedStringKey = "CREATE SQL") {
    self.title = title
    self.sqls = sql.map { [$0] } ?? []
  }

  init(sqls: [String], title: LocalizedStringKey) {
    self.title = title
    self.sqls = sqls
  }

  private var statements: [String] {
    sqls.flatMap(SQLiteSQLFormatter.splitStatements)
  }

  private var combinedSQL: String {
    statements
      .map { sql in
        let formatted = SQLiteSQLFormatter.format(sql)
        return formatted.hasSuffix(";") ? formatted : "\(formatted);"
      }
      .joined(separator: "\n\n")
  }

  private var copyableSQL: String {
    statements
      .map { sql in
        let trimmed = sql.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix(";") ? trimmed : "\(trimmed);"
      }
      .joined(separator: "\n\n")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(title)
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
        Spacer()
        if !statements.isEmpty {
          SQLiteCopySQLButton(sql: copyableSQL)
        }
      }

      if statements.isEmpty {
        Text("No CREATE SQL available.")
          .foregroundStyle(.secondary)
          .frame(minHeight: 84, alignment: .topLeading)
      } else {
        ScrollView(.vertical) {
          Text(verbatim: combinedSQL)
            .font(.system(.callout, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .frame(minHeight: 84, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(.rect(cornerRadius: 8))
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        }
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
  }
}

private struct SQLiteCopySQLButton: View {
  let sql: String
  @State private var didCopy = false
  @State private var copyGeneration = 0

  private var label: LocalizedStringKey {
    didCopy ? "Copied" : "Copy CREATE SQL"
  }

  var body: some View {
    Button {
      copyDeveloperText(sql)
      didCopy = true
      copyGeneration += 1
    } label: {
      ZStack {
        Image(systemName: "doc.on.doc")
          .opacity(didCopy ? 0 : 1)
        Image(systemName: "checkmark")
          .opacity(didCopy ? 1 : 0)
      }
      .frame(width: 16, height: 16)
    }
    .buttonStyle(.borderless)
    .frame(width: 24, height: 24)
    .help(label)
    .accessibilityLabel(label)
    .onChange(of: sql) { _, _ in
      didCopy = false
      copyGeneration += 1
    }
    .task(id: copyGeneration) {
      guard copyGeneration > 0, didCopy else { return }
      try? await Task.sleep(for: .seconds(1.5))
      guard !Task.isCancelled else { return }
      didCopy = false
    }
  }
}
