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
    let productionTokens: Set<String> = ["production", "prod", "live", "线上", "生产", "正式"]
    let chineseProductionSubstrings = ["线上", "生产", "正式"]
    return tokens.contains { rawToken in
      let token = String(rawToken)
      if productionTokens.contains(token) {
        return true
      }
      if token.hasPrefix("prod"), token.dropFirst(4).allSatisfy(\.isNumber) {
        return true
      }
      return chineseProductionSubstrings.contains { token.contains($0) }
    }
  }

  public func requiresConfirmation(
    environmentName: String?, method: HTTPMethod
  ) -> Bool {
    isProduction(environmentName) && method != .get && method != .head && method != .options
  }

  /// Returns whether a request should be confirmed before it runs in a production environment.
  ///
  /// HTTP methods are meaningful only for HTTP requests. gRPC calls use an RPC service and method;
  /// their HTTP/2 transport details must not decide whether the user gets a production warning.
  public func requiresConfirmation(
    environmentName: String?, request: RequestDocument
  ) -> Bool {
    guard isProduction(environmentName) else { return false }
    switch request.requestProtocol {
    case .http:
      return requiresConfirmation(environmentName: environmentName, method: request.method)
    case .sse:
      return false
    case .grpc:
      // RPC names do not reliably encode whether a call mutates server state. Default to the safe
      // behavior until the request model has an explicit read-only/mutating classification.
      return true
    case .websocket:
      // The request send action opens the connection; individual messages are sent later from the
      // session panel and need a separate, message-level confirmation policy.
      return false
    case .mqtt:
      // Connecting is non-mutating, but an MQTT request may publish automatically after it has
      // subscribed. The session panel applies the same policy to manual publishes.
      return request.mqtt?.publish != nil
    case .graphql:
      guard let configuration = request.graphql,
        let operation = try? GraphQLRequestPreparer().parseDocument(configuration.query)
          .operation(
            named: configuration.operationName?.contains("{{") == true
              ? nil : configuration.operationName)
      else {
        // An unparseable GraphQL document is safer to treat as mutating until the editor reports
        // the validation error and the user fixes it.
        return true
      }
      return operation.kind != .query
    case nil:
      return requiresConfirmation(environmentName: environmentName, method: request.method)
    }
  }
}
