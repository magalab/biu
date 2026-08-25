import Foundation

public struct ResponseTextSearch: Sendable {
  public init() {}

  public func filter(_ content: String, query: String) -> String {
    let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalizedQuery.isEmpty else { return content }
    let matches = content.components(separatedBy: .newlines).filter {
      $0.localizedCaseInsensitiveContains(normalizedQuery)
    }
    return matches.isEmpty ? "No matching response text" : matches.joined(separator: "\n")
  }
}
