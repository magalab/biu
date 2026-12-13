import Foundation
import SwiftUI

struct JSONSyntaxText: View {
  let text: String
  let accent: Color

  @State private var highlightedText: AttributedString?

  nonisolated private static let tokenRegex = try? NSRegularExpression(
    pattern:
      #""(?:\\.|[^"\\])*"|-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?|\b(?:true|false|null)\b"#
  )

  var body: some View {
    Group {
      if let highlightedText {
        Text(highlightedText)
      } else {
        Text(text)
      }
    }
    .task(id: text) {
      let sourceText = text
      let accentColor = accent
      let rendered = await Task.detached(priority: .userInitiated) {
        Self.highlight(sourceText, accent: accentColor)
      }.value
      guard !Task.isCancelled else { return }
      highlightedText = rendered
    }
  }

  nonisolated private static func highlight(_ text: String, accent: Color) -> AttributedString {
    var result = AttributedString()
    let source = text as NSString
    let length = source.length
    let range = NSRange(location: 0, length: length)
    var cursor = 0
    for match in tokenRegex?.matches(in: text, range: range) ?? [] {
      if match.range.location > cursor {
        result.append(
          AttributedString(
            source.substring(
              with: NSRange(
                location: cursor, length: match.range.location - cursor))))
      }
      let token = source.substring(with: match.range)
      var styled = AttributedString(token)
      let nextPosition = NSMaxRange(match.range)
      styled.foregroundColor = tokenColor(
        token,
        isKey: token.hasPrefix("\"") && nextNonWhitespaceIsColon(in: source, from: nextPosition),
        accent: accent)
      result.append(styled)
      cursor = nextPosition
    }
    if cursor < length {
      result.append(AttributedString(source.substring(from: cursor)))
    }
    return result
  }

  nonisolated private static func nextNonWhitespaceIsColon(
    in source: NSString, from index: Int
  ) -> Bool {
    var cursor = index
    let length = source.length
    while cursor < length {
      let unit = source.character(at: cursor)
      // Space (0x20), Tab (0x09), LF (0x0A), CR (0x0D)
      if unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D {
        cursor += 1
        continue
      }
      return unit == 0x3A  // ':'
    }
    return false
  }

  nonisolated private static func tokenColor(
    _ token: String, isKey: Bool, accent: Color
  ) -> Color {
    if token.hasPrefix("\"") {
      return isKey ? accent : .green
    }
    if token == "true" || token == "false" || token == "null" { return .purple }
    return .orange
  }
}
