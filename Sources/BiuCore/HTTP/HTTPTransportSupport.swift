import Foundation

enum HTTPTransportSupport {
  static func makeSession(
    session: URLSession?, configuration: URLSessionConfiguration?, cookieJar: CookieJar?,
    proxy: HTTPProxyConfiguration?, delegate: URLSessionDelegate? = nil
  ) -> URLSession {
    if let session { return session }
    let configuration = configuration ?? URLSessionConfiguration.ephemeral
    if let cookieJar {
      let storage = HTTPCookieStorage()
      for cookie in cookieJar.snapshot() { storage.setCookie(cookie) }
      configuration.httpCookieStorage = storage
      configuration.httpShouldSetCookies = true
      configuration.httpCookieAcceptPolicy = .always
    }
    if let proxy {
      configuration.connectionProxyDictionary = [
        "HTTPEnable": 1, "HTTPProxy": proxy.host, "HTTPPort": proxy.port,
        "HTTPSEnable": 1, "HTTPSProxy": proxy.host, "HTTPSPort": proxy.port,
      ]
    }
    return URLSession(
      configuration: configuration, delegate: delegate ?? SensitiveRedirectDelegate(),
      delegateQueue: nil)
  }

  static func makeURLRequest(
    from request: PreparedRequest, timeout: TimeInterval, cookieJar: CookieJar?,
    lastEventID: String? = nil
  ) throws -> URLRequest {
    var urlRequest = URLRequest(url: request.url)
    urlRequest.httpMethod = request.method.rawValue
    urlRequest.timeoutInterval = timeout
    for (name, value) in request.headers {
      guard HTTPHeaderValidation.isValidName(name), HTTPHeaderValidation.isValidValue(value) else {
        throw BiuError.validation("Invalid request header")
      }
      urlRequest.setValue(value, forHTTPHeaderField: name)
    }
    if let lastEventID, !lastEventID.isEmpty {
      guard HTTPHeaderValidation.isValidValue(lastEventID) else {
        throw BiuError.validation("Invalid SSE Last-Event-ID")
      }
      urlRequest.setValue(lastEventID, forHTTPHeaderField: "Last-Event-ID")
    }
    if let cookieJar, urlRequest.value(forHTTPHeaderField: "Cookie") == nil,
      let cookieHeader = cookieJar.header(for: request.url)
    {
      urlRequest.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
    }
    if request.method != .get {
      urlRequest.httpBody = request.body
    }
    return urlRequest
  }

  static func headerFields(from response: HTTPURLResponse) -> [HTTPHeader] {
    response.allHeaderFields.flatMap { key, value -> [HTTPHeader] in
      let name = String(describing: key)
      if let values = value as? [String] {
        return values.map { HTTPHeader(name: name, value: $0) }
      }
      if let values = value as? [Any] {
        return values.map { HTTPHeader(name: name, value: String(describing: $0)) }
      }
      return [HTTPHeader(name: name, value: String(describing: value))]
    }
  }

  static func redactedHeaderFields(
    from headers: [HTTPHeader], secretValues: [String] = []
  ) -> [HTTPHeader] {
    let redactor = Redactor()
    return headers.map { header in
      let value =
        isSensitiveResponseHeader(header.name)
        ? "<redacted>" : redactor.redact(header.value, secrets: secretValues)
      return HTTPHeader(name: header.name, value: value)
    }
  }

  static func withTimeout<T: Sendable>(
    _ timeout: TimeInterval,
    operation: @escaping @Sendable () async throws -> T
  ) async throws -> T {
    guard timeout.isFinite, timeout > 0 else { return try await operation() }
    return try await withThrowingTaskGroup(of: T.self) { group in
      group.addTask { try await operation() }
      group.addTask {
        try await Task.sleep(for: .seconds(timeout))
        throw BiuError.classified(.timeout, "Connection timed out")
      }
      defer { group.cancelAll() }
      guard let result = try await group.next() else {
        throw BiuError.classified(.timeout, "Connection timed out")
      }
      return result
    }
  }

  private static func isSensitiveResponseHeader(_ name: String) -> Bool {
    let normalized = name.lowercased()
    return [
      "authorization", "proxy-authorization", "cookie", "set-cookie", "www-authenticate",
      "x-api-key", "api-key", "last-event-id", "sec-websocket-protocol",
    ].contains(normalized) || normalized.hasPrefix("x-secret-")
  }

  static func category(for code: URLError.Code, proxyConfigured: Bool) -> BiuErrorCategory {
    switch code {
    case .cannotFindHost, .dnsLookupFailed:
      return .dns
    case .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet,
      .resourceUnavailable:
      return proxyConfigured ? .proxy : .tcp
    case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
      .serverCertificateHasUnknownRoot, .clientCertificateRejected,
      .appTransportSecurityRequiresSecureConnection:
      return .tls
    case .timedOut:
      return .timeout
    case .cannotParseResponse, .badServerResponse:
      return .parse
    default:
      return .transport
    }
  }
}

class SensitiveRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    guard let from = response.url, let to = newRequest.url, Self.origin(from) != Self.origin(to)
    else {
      completionHandler(newRequest)
      return
    }
    var safeRequest = newRequest
    for (name, _) in newRequest.allHTTPHeaderFields ?? [:]
    where Self.isSensitiveHeader(name) {
      safeRequest.setValue(nil, forHTTPHeaderField: name)
    }
    completionHandler(safeRequest)
  }

  private static func origin(_ url: URL) -> String {
    "\(url.scheme?.lowercased() ?? "")://\(url.host?.lowercased() ?? ""):\(url.port ?? defaultPort(for: url.scheme))"
  }

  private static func defaultPort(for scheme: String?) -> Int {
    ["https", "wss"].contains(scheme?.lowercased() ?? "") ? 443 : 80
  }

  private static func isSensitiveHeader(_ name: String) -> Bool {
    let normalized = name.lowercased()
    return normalized == "authorization" || normalized == "cookie"
      || normalized == "proxy-authorization" || normalized == "x-api-key"
      || normalized == "api-key" || normalized.hasPrefix("x-secret-")
      || normalized == "last-event-id" || normalized == "sec-websocket-protocol"
  }

}
