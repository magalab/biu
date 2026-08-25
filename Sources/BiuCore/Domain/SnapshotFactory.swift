import CryptoKit
import Foundation

public struct SnapshotFactory: Sendable {
  public init() {}

  public func make(for request: RequestDocument, environment: String? = nil) throws
    -> ExecutionSnapshot
  {
    try make(for: request, environmentName: environment)
  }

  public func make(
    for request: RequestDocument, preparedRequest: PreparedRequest? = nil,
    environment: Environment? = nil, environmentName: String? = nil,
    secretValues: [String] = [], cookieNames: [String] = [],
    transport: SnapshotTransportSettings = .init()
  ) throws -> ExecutionSnapshot {
    let data = try JSONEncoder().encode(request)
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    let environmentHash: String?
    if let environment {
      let environmentData = try JSONEncoder().encode(
        environment.values.sorted(by: { $0.key < $1.key }).map { [$0.key, $0.value] })
      environmentHash = Self.digest(environmentData)
    } else {
      environmentHash = nil
    }
    let resolvedRequest = preparedRequest.map {
      let redactor = Redactor()
      let headers = Dictionary(
        uniqueKeysWithValues: $0.headers.map { key, value in
          let sensitive = Self.isSensitiveHeader(key)
          return (
            key,
            sensitive ? "<redacted>" : redactor.redact(value, secrets: secretValues)
          )
        })
      return ResolvedRequestSnapshot(
        method: $0.method,
        url: Self.sanitizeURL($0.url.absoluteString, secretValues: secretValues),
        headers: headers,
        bodyByteCount: $0.body?.count ?? 0,
        bodySHA256: $0.body.map(Self.digest),
        contentType: $0.contentType)
    }
    return ExecutionSnapshot(
      requestID: request.id,
      requestHash: digest,
      method: request.method,
      url: Self.sanitizeURL(request.url, secretValues: secretValues),
      environment: environmentName,
      environmentHash: environmentHash,
      resolvedRequest: resolvedRequest,
      cookieNames: cookieNames.sorted(),
      transport: transport,
      appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        ?? BiuProductInfo.version)
  }

  private static func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  private static func digest(_ value: String) -> String {
    digest(Data(value.utf8))
  }

  private static func isSensitiveHeader(_ name: String) -> Bool {
    let normalized = name.lowercased()
    return normalized == "authorization" || normalized == "cookie"
      || normalized == "proxy-authorization" || normalized == "x-api-key"
      || normalized == "api-key" || normalized.hasPrefix("x-secret-")
  }

  private static func sanitizeURL(_ value: String, secretValues: [String]) -> String {
    var result = Redactor().redact(value, secrets: secretValues)
    guard var components = URLComponents(string: result) else { return result }
    let sensitiveNames = [
      "token", "key", "password", "secret", "api_key", "api-key", "access_token", "refresh_token",
    ]
    components.queryItems = components.queryItems?.map { item in
      sensitiveNames.contains(item.name.lowercased())
        ? URLQueryItem(name: item.name, value: "<redacted>")
        : item
    }
    result = components.string ?? result
    return result
  }
}
