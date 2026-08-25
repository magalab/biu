import Foundation

struct ResponseHeaderRow: Identifiable, Hashable, Sendable {
  let id: String
  let name: String
  let value: String
}

struct ResponseCookieRow: Identifiable, Hashable, Sendable {
  let id: String
  let name: String
  let value: String
  let domain: String
  let path: String
  let expires: Date?
  let isSecure: Bool
  let isHTTPOnly: Bool
}
