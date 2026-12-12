import Foundation

public struct CurlExporter: Sendable {
  public init() {}

  public func export(
    _ request: RequestDocument, includeSecrets: Bool = false, secretValues: [String] = []
  ) throws -> String {
    try request.auth.validate()
    var arguments = ["curl", "--request", shellQuote(request.method.rawValue)]
    var url = documentURL(
      request, includeSecrets: includeSecrets, secretValues: secretValues)
    var exportedHeaders = request.headers.filter(\.enabled).map { header in
      let sensitive = Self.isSensitiveHeader(header.name)
      let value =
        includeSecrets || !sensitive
        ? sanitizeValue(header.value, includeSecrets: includeSecrets, secretValues: secretValues)
        : "<redacted>"
      return (name: header.name, value: value)
    }

    if request.auth.enabled {
      switch request.auth.kind.lowercased() {
      case "bearer":
        let token = includeSecrets ? request.auth.token ?? "" : "<redacted>"
        exportedHeaders.append(
          (
            "Authorization",
            "Bearer \(sanitizeValue(token, includeSecrets: includeSecrets, secretValues: secretValues))"
          ))
      case "basic":
        let username = includeSecrets ? request.auth.username ?? "" : "<redacted>"
        let password = includeSecrets ? request.auth.password ?? "" : "<redacted>"
        arguments += [
          "--user",
          shellQuote(
            "\(sanitizeValue(username, includeSecrets: includeSecrets, secretValues: secretValues)):\(sanitizeValue(password, includeSecrets: includeSecrets, secretValues: secretValues))"
          ),
        ]
      case "api-key":
        if let key = request.auth.key, let value = request.auth.value {
          let safeValue =
            includeSecrets
            ? sanitizeValue(value, includeSecrets: true, secretValues: secretValues)
            : "<redacted>"
          if request.auth.location?.lowercased() == "query",
            var components = URLComponents(string: url)
          {
            var queryItems = components.queryItems ?? []
            queryItems.append(URLQueryItem(name: key, value: safeValue))
            components.queryItems = queryItems
            url = components.string ?? url
          } else {
            exportedHeaders.append((key, safeValue))
          }
        }
      case "none": break
      default:
        throw BiuError.unsupported("Unsupported authorization type '\(request.auth.kind)'")
      }
    }

    let body: RequestBody
    if request.requestProtocol == .graphql, let graphql = request.graphql {
      exportedHeaders = exportedHeaders.filter {
        $0.name.caseInsensitiveCompare("Content-Type") != .orderedSame
          && $0.name.caseInsensitiveCompare("Accept") != .orderedSame
      }
      exportedHeaders += [
        (name: "Content-Type", value: "application/json"),
        (name: "Accept", value: "application/graphql-response+json, application/json"),
      ]
      let queryData = try JSONSerialization.data(
        withJSONObject: graphql.query, options: [.fragmentsAllowed, .sortedKeys])
      let queryLiteral = String(decoding: queryData, as: UTF8.self)
      let variables = graphql.variablesJSON.trimmingCharacters(in: .whitespacesAndNewlines)
      var fields = [
        "\"query\":\(queryLiteral)", "\"variables\":\(variables.isEmpty ? "{}" : variables)",
      ]
      if let operationName = graphql.operationName, !operationName.isEmpty {
        let operationData = try JSONSerialization.data(
          withJSONObject: operationName, options: [.fragmentsAllowed, .sortedKeys])
        fields.append("\"operationName\":\(String(decoding: operationData, as: UTF8.self))")
      }
      body = .json("{\(fields.joined(separator: ","))}")
    } else {
      body = request.body
    }
    for header in exportedHeaders {
      arguments += ["--header", shellQuote("\(header.name): \(header.value)")]
    }
    appendBody(
      body, to: &arguments, headers: exportedHeaders, includeSecrets: includeSecrets,
      secretValues: secretValues)
    arguments.append(shellQuote(url))
    return arguments.joined(separator: " ")
  }

  /// Exports the request after variable expansion has already been applied.
  ///
  /// This is intentionally separate from the document exporter: a request document contains
  /// templates, while a prepared request is the exact URL, headers, and body sent over the wire.
  public func export(
    _ request: PreparedRequest, includeSecrets: Bool = false, secretValues: [String] = []
  ) -> String {
    var arguments = ["curl", "--request", shellQuote(request.method.rawValue)]
    let url = sanitizedURL(
      request.url.absoluteString, includeSecrets: includeSecrets, secretValues: secretValues)
    let exportedHeaders = request.headers.keys.sorted().map { name in
      let value = request.headers[name] ?? ""
      let sensitive = Self.isSensitiveHeader(name)
      let safeValue =
        includeSecrets || !sensitive
        ? sanitizeValue(value, includeSecrets: includeSecrets, secretValues: secretValues)
        : "<redacted>"
      return (name: name, value: safeValue)
    }

    for header in exportedHeaders {
      arguments += ["--header", shellQuote("\(header.name): \(header.value)")]
    }

    if let body = request.body {
      let bodyText = String(decoding: body, as: UTF8.self)
      arguments += [
        "--data-raw",
        shellQuote(
          sanitizeValue(bodyText, includeSecrets: includeSecrets, secretValues: secretValues)),
      ]
    }

    arguments.append(shellQuote(url))
    return arguments.joined(separator: " ")
  }

  private func appendBody(
    _ body: RequestBody, to arguments: inout [String], headers: [(name: String, value: String)],
    includeSecrets: Bool, secretValues: [String]
  ) {
    switch body {
    case .none:
      break
    case .json(let value):
      appendContentTypeIfNeeded("application/json", to: &arguments, headers: headers)
      arguments += [
        "--data-raw",
        shellQuote(
          sanitizeValue(value, includeSecrets: includeSecrets, secretValues: secretValues)),
      ]
    case .form(let fields):
      appendContentTypeIfNeeded(
        "application/x-www-form-urlencoded", to: &arguments, headers: headers)
      for field in fields where field.enabled && !field.name.isEmpty {
        let pair =
          "\(field.name)=\(sanitizeValue(field.value, includeSecrets: includeSecrets, secretValues: secretValues))"
        arguments += ["--data-urlencode", shellQuote(pair)]
      }
    case .multipart(let parts):
      for part in parts where part.enabled && !part.name.isEmpty {
        let value: String
        if let filePath = part.filePath {
          value =
            "@\(sanitizeValue(filePath, includeSecrets: includeSecrets, secretValues: secretValues))"
        } else {
          value = sanitizeValue(
            part.value ?? "", includeSecrets: includeSecrets, secretValues: secretValues)
        }
        arguments += ["--form", shellQuote("\(part.name)=\(value)")]
      }
    }
  }

  private func appendContentTypeIfNeeded(
    _ value: String, to arguments: inout [String], headers: [(name: String, value: String)]
  ) {
    guard
      !headers.contains(where: { $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame })
    else { return }
    arguments += ["--header", shellQuote("Content-Type: \(value)")]
  }

  private func sanitizedURL(_ value: String, includeSecrets: Bool, secretValues: [String]) -> String
  {
    guard !includeSecrets else { return value }
    return Redactor().redactURL(value, secrets: secretValues)
  }

  private func documentURL(
    _ request: RequestDocument, includeSecrets: Bool, secretValues: [String]
  ) -> String {
    guard !request.queryParameters.isEmpty,
      var components = URLComponents(string: request.url)
    else {
      return sanitizedURL(request.url, includeSecrets: includeSecrets, secretValues: secretValues)
    }
    components.queryItems = request.queryParameters.filter(\.enabled).map {
      URLQueryItem(name: $0.name, value: $0.value)
    }
    return sanitizedURL(
      components.string ?? request.url, includeSecrets: includeSecrets, secretValues: secretValues)
  }

  private func sanitizeValue(_ value: String, includeSecrets: Bool, secretValues: [String])
    -> String
  {
    guard !includeSecrets else { return value }
    var result = Redactor().redact(value, secrets: secretValues)
    let pattern = #"\{\{secret:[^{}]+\}\}"#
    if let regex = try? NSRegularExpression(pattern: pattern) {
      let range = NSRange(result.startIndex..<result.endIndex, in: result)
      result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "<redacted>")
    }
    return result
  }

  private static func isSensitiveHeader(_ name: String) -> Bool {
    let normalized = name.lowercased()
    return normalized == "authorization" || normalized == "cookie" || normalized == "set-cookie"
      || normalized == "proxy-authorization" || normalized == "x-api-key" || normalized == "api-key"
      || normalized.contains("password") || normalized.hasPrefix("x-secret-")
  }

  private func shellQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\\"'\\\"'") + "'"
  }
}
