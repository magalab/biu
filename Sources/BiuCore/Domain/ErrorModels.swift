import Foundation

public enum BiuErrorCategory: String, CaseIterable, Codable, Sendable {
  case validation
  case variable
  case dns
  case tcp
  case tls
  case proxy
  case timeout
  case http
  case parse
  case assertion
  case cancelled
  case storage
  case transport
}

public enum BiuError: Error, LocalizedError, Sendable, Equatable {
  case validation(String)
  case missingVariable(String, chain: [String])
  case cyclicVariable([String])
  case invalidURL(String)
  case unsupported(String)
  case classified(BiuErrorCategory, String)
  case transport(String)
  case storage(String)

  public var category: BiuErrorCategory {
    switch self {
    case .validation, .invalidURL, .unsupported: return .validation
    case .missingVariable, .cyclicVariable: return .variable
    case .classified(let category, _): return category
    case .transport: return .transport
    case .storage: return .storage
    }
  }

  public var errorDescription: String? {
    switch self {
    case .validation(let message): return message
    case .missingVariable(let name, let chain):
      return "Missing variable \(name) (chain: \(chain.joined(separator: " → ")))"
    case .cyclicVariable(let chain):
      return "Cyclic variable reference: \(chain.joined(separator: " → "))"
    case .invalidURL(let value): return "Invalid URL: \(value)"
    case .unsupported(let message): return message
    case .classified(_, let message): return message
    case .transport(let message): return message
    case .storage(let message): return message
    }
  }
}
