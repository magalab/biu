import Foundation
import SwiftUI

struct JSONSyntaxText: View {
  let text: String
  let accent: Color

  var body: some View {
    Text(highlightedText)
  }

  private var highlightedText: AttributedString {
    var result = AttributedString()
    let source = text as NSString
    let pattern =
      #""(?:\\.|[^"\\])*"|-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?|\b(?:true|false|null)\b"#
    let regex = try? NSRegularExpression(pattern: pattern)
    let range = NSRange(location: 0, length: source.length)
    var cursor = 0
    for match in regex?.matches(in: text, range: range) ?? [] {
      if match.range.location > cursor {
        result.append(
          AttributedString(
            source.substring(
              with: NSRange(
                location: cursor, length: match.range.location - cursor))))
      }
      let token = source.substring(with: match.range)
      var styled = AttributedString(token)
      styled.foregroundColor = tokenColor(
        token, suffix: source.substring(from: NSMaxRange(match.range)))
      result.append(styled)
      cursor = NSMaxRange(match.range)
    }
    if cursor < source.length {
      result.append(AttributedString(source.substring(from: cursor)))
    }
    return result
  }

  private func tokenColor(_ token: String, suffix: String) -> Color {
    if token.hasPrefix("\"") {
      return suffix.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(":")
        ? accent : .green
    }
    if token == "true" || token == "false" || token == "null" { return .purple }
    return .orange
  }
}
