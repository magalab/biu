import Foundation

public struct EnvironmentSafety: Sendable {
  public init() {}

  public func isProduction(_ environmentName: String?) -> Bool {
    guard let environmentName else { return false }
    let normalized =
      environmentName
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    let tokens = normalized.split { $0 == "-" || $0 == "_" || $0 == "." || $0 == " " }
    let productionTokens = ["production", "prod", "live", "线上", "生产", "正式"]
    return tokens.contains { productionTokens.contains(String($0)) }
  }

  public func requiresConfirmation(
    environmentName: String?, method: HTTPMethod
  ) -> Bool {
    isProduction(environmentName) && method != .get && method != .head && method != .options
  }
}
