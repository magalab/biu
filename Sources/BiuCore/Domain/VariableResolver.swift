import Foundation

public struct VariableResolver: Sendable {
  public typealias SecretLookup = @Sendable (String) -> String?

  public init() {}

  public func resolve(
    _ input: String, scopes: [[String: String]], secretLookup: SecretLookup = { _ in nil }
  ) throws -> String {
    let pattern = try NSRegularExpression(pattern: #"\{\{([^{}]+)\}\}"#)
    func expand(_ value: String, chain: [String]) throws -> String {
      var result = value
      for _ in 0..<32 {
        let range = NSRange(result.startIndex..<result.endIndex, in: result)
        guard let match = pattern.firstMatch(in: result, range: range),
          let tokenRange = Range(match.range(at: 1), in: result),
          let fullRange = Range(match.range, in: result)
        else { return result }
        let token = String(result[tokenRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        let replacement: String
        if token.hasPrefix("secret:") {
          let name = String(token.dropFirst("secret:".count))
          guard let secret = secretLookup(name) else {
            throw BiuError.missingVariable(token, chain: chain + [token])
          }
          replacement = secret
        } else {
          guard let found = scopes.lazy.compactMap({ $0[token] }).first else {
            throw BiuError.missingVariable(token, chain: chain + [token])
          }
          if chain.contains(token) { throw BiuError.cyclicVariable(chain + [token]) }
          replacement = try expand(found, chain: chain + [token])
        }
        result.replaceSubrange(fullRange, with: replacement)
      }
      throw BiuError.validation("Variable expansion exceeded 32 passes")
    }
    return try expand(input, chain: [])
  }
}

public struct RequestPreparer: Sendable {
  private static let maxMultipartFileBytes = 100 * 1024 * 1024

  public init() {}

  public func prepareSSE(
    _ request: RequestDocument, environment: Environment? = nil,
    workspaceDefaults: [String: String] = [:], runtimeOverrides: [String: String] = [:],
    secretLookup: @escaping VariableResolver.SecretLookup = { _ in nil },
    fileBaseURL: URL? = nil
  ) throws -> PreparedRequest {
    guard let requestProtocol = request.requestProtocol, requestProtocol == .sse else {
      throw BiuError.validation("Request protocol is not SSE")
    }
    guard request.method == .get else {
      throw BiuError.validation("SSE requests must use GET")
    }
    guard case .none = request.body else {
      throw BiuError.validation("SSE requests cannot contain a request body")
    }
    var prepared = try prepare(
      request, environment: environment, workspaceDefaults: workspaceDefaults,
      runtimeOverrides: runtimeOverrides, secretLookup: secretLookup, fileBaseURL: fileBaseURL,
      includeAuthentication: false)
    guard let scheme = prepared.url.scheme?.lowercased(), scheme == "http" || scheme == "https"
    else {
      throw BiuError.validation("SSE URL must use http:// or https://")
    }
    if !prepared.headers.keys.contains(where: {
      $0.caseInsensitiveCompare("Accept") == .orderedSame
    }) {
      prepared.headers["Accept"] = "text/event-stream"
    }
    return prepared
  }

  public func prepareGRPC(
    _ request: RequestDocument, environment: Environment? = nil,
    workspaceDefaults: [String: String] = [:], runtimeOverrides: [String: String] = [:],
    secretLookup: @escaping VariableResolver.SecretLookup = { _ in nil }
  ) throws -> PreparedGRPCRequest {
    guard request.requestProtocol == .grpc, let configuration = request.grpc else {
      throw BiuError.validation("Request does not contain a gRPC configuration")
    }
    let resolver = VariableResolver()
    let scopes = [
      runtimeOverrides, request.variables, environment?.values ?? [:], workspaceDefaults,
    ]
    let endpointValue = try resolver.resolve(
      configuration.endpoint, scopes: scopes, secretLookup: secretLookup)
    guard let endpoint = URL(string: endpointValue), let scheme = endpoint.scheme?.lowercased(),
      ["http", "https"].contains(scheme), endpoint.host != nil
    else {
      throw BiuError.invalidURL(endpointValue)
    }
    let requestJSON = try resolver.resolve(
      configuration.requestJSON, scopes: scopes, secretLookup: secretLookup)
    var metadata = try configuration.metadata.filter(\.enabled).map { field in
      var resolved = field
      resolved.name = try resolver.resolve(field.name, scopes: scopes, secretLookup: secretLookup)
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
      resolved.value = try resolver.resolve(field.value, scopes: scopes, secretLookup: secretLookup)
      try GRPCRequestConfiguration.validateMetadataName(
        resolved.name, isBinary: resolved.isBinary)
      guard !resolved.value.contains("\r"), !resolved.value.contains("\n") else {
        throw BiuError.validation("gRPC metadata values cannot contain newlines")
      }
      return resolved
    }
    for header in request.headers where header.enabled {
      let name = header.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      guard HTTPHeaderValidation.isValidName(name) else {
        throw BiuError.validation("Invalid gRPC metadata name")
      }
      try GRPCRequestConfiguration.validateMetadataName(name, isBinary: name.hasSuffix("-bin"))
      let value = try resolver.resolve(
        header.value, scopes: scopes, secretLookup: secretLookup)
      guard HTTPHeaderValidation.isValidValue(value) else {
        throw BiuError.validation("Invalid gRPC metadata value for '\(name)'")
      }
      metadata.append(
        GRPCMetadataField(name: name, value: value, isBinary: name.hasSuffix("-bin")))
    }
    let service = try configuration.service.map {
      try resolver.resolve($0, scopes: scopes, secretLookup: secretLookup)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let method = try configuration.method.map {
      try resolver.resolve($0, scopes: scopes, secretLookup: secretLookup)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return PreparedGRPCRequest(
      endpoint: endpoint, service: service, method: method,
      requestJSON: requestJSON, metadata: metadata,
      deadlineMilliseconds: configuration.deadlineMilliseconds)
  }

  public func prepareWebSocket(
    _ request: RequestDocument, environment: Environment? = nil,
    workspaceDefaults: [String: String] = [:], runtimeOverrides: [String: String] = [:],
    secretLookup: @escaping VariableResolver.SecretLookup = { _ in nil },
    fileBaseURL: URL? = nil
  ) throws -> PreparedRequest {
    guard let requestProtocol = request.requestProtocol, requestProtocol == .websocket else {
      throw BiuError.validation("Request protocol is not WebSocket")
    }
    guard request.method == .get else {
      throw BiuError.validation("WebSocket requests must use GET")
    }
    guard case .none = request.body else {
      throw BiuError.validation("WebSocket requests cannot contain a request body")
    }
    var prepared = try prepare(
      request, environment: environment, workspaceDefaults: workspaceDefaults,
      runtimeOverrides: runtimeOverrides, secretLookup: secretLookup, fileBaseURL: fileBaseURL,
      includeAuthentication: false)
    guard let scheme = prepared.url.scheme?.lowercased(), scheme == "ws" || scheme == "wss" else {
      throw BiuError.validation("WebSocket URL must use ws:// or wss://")
    }
    let resolver = VariableResolver()
    let scopes = [
      runtimeOverrides, request.variables, environment?.values ?? [:], workspaceDefaults,
    ]
    var protocols = [String]()
    var seen = Set<String>()
    for rawProtocol in request.webSocketSubprotocols {
      let value = try resolver.resolve(rawProtocol, scopes: scopes, secretLookup: secretLookup)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard HTTPHeaderValidation.isValidName(value) else {
        throw BiuError.validation("Invalid WebSocket subprotocol")
      }
      guard seen.insert(value).inserted else {
        throw BiuError.validation("Duplicate WebSocket subprotocol: \(value)")
      }
      protocols.append(value)
    }
    prepared.webSocketSubprotocols = protocols
    return prepared
  }

  public func prepare(
    _ request: RequestDocument, environment: Environment? = nil,
    workspaceDefaults: [String: String] = [:], runtimeOverrides: [String: String] = [:],
    secretLookup: @escaping VariableResolver.SecretLookup = { _ in nil },
    fileBaseURL: URL? = nil
  ) throws -> PreparedRequest {
    try prepare(
      request, environment: environment, workspaceDefaults: workspaceDefaults,
      runtimeOverrides: runtimeOverrides, secretLookup: secretLookup, fileBaseURL: fileBaseURL,
      includeAuthentication: true)
  }

  private func prepare(
    _ request: RequestDocument, environment: Environment? = nil,
    workspaceDefaults: [String: String] = [:], runtimeOverrides: [String: String] = [:],
    secretLookup: @escaping VariableResolver.SecretLookup = { _ in nil },
    fileBaseURL: URL? = nil, includeAuthentication: Bool
  ) throws -> PreparedRequest {
    let resolver = VariableResolver()
    let scopes = [
      runtimeOverrides, request.variables, environment?.values ?? [:], workspaceDefaults,
    ]
    let urlString = try resolver.resolve(request.url, scopes: scopes, secretLookup: secretLookup)
    guard let url = URL(string: urlString), url.scheme != nil, url.host != nil else {
      throw BiuError.invalidURL(urlString)
    }
    var preparedURL = url
    if !request.queryParameters.isEmpty {
      guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
        throw BiuError.invalidURL(urlString)
      }
      let queryItems = try request.queryParameters.filter(\.enabled).map { parameter in
        let name = try resolver.resolve(parameter.name, scopes: scopes, secretLookup: secretLookup)
        guard !name.isEmpty else { throw BiuError.validation("Query parameter name is empty") }
        let value = try resolver.resolve(
          parameter.value, scopes: scopes, secretLookup: secretLookup)
        return URLQueryItem(name: name, value: value)
      }
      components.queryItems = queryItems
      guard let updatedURL = components.url else { throw BiuError.invalidURL(urlString) }
      preparedURL = updatedURL
    }
    var headers: [String: String] = [:]
    for header in request.headers where header.enabled {
      let name = header.name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard HTTPHeaderValidation.isValidName(name) else {
        throw BiuError.validation("Invalid request header name")
      }
      if request.requestProtocol == .http && RequestHeaderDefaults.isAccept(name) {
        continue
      }
      let value = try resolver.resolve(
        header.value, scopes: scopes, secretLookup: secretLookup)
      guard HTTPHeaderValidation.isValidValue(value) else {
        throw BiuError.validation("Invalid request header value for \(name)")
      }
      headers[name] = value
    }
    if request.requestProtocol == .http {
      headers = headers.filter { !RequestHeaderDefaults.isAccept($0.key) }
      headers[RequestHeaderDefaults.acceptName] = RequestHeaderDefaults.acceptValue
    }
    var body: Data?
    var contentType: String?
    switch request.body {
    case .none: body = nil
    case .text(let value, let type):
      body = try resolver.resolve(value, scopes: scopes, secretLookup: secretLookup).data(
        using: .utf8)
      contentType = type
    case .json(let value):
      let resolved = try resolver.resolve(value, scopes: scopes, secretLookup: secretLookup)
      guard let jsonData = resolved.data(using: .utf8),
        (try? JSONSerialization.jsonObject(with: jsonData, options: [.fragmentsAllowed])) != nil
      else {
        throw BiuError.validation("Invalid JSON request body")
      }
      body = jsonData
      contentType = "application/json"
    case .form(let fields):
      let pairs = try fields.filter { $0.enabled && !$0.name.isEmpty }.map { field in
        "\(Self.formEncode(field.name))=\(Self.formEncode(try resolver.resolve(field.value, scopes: scopes, secretLookup: secretLookup)))"
      }
      body = pairs.joined(separator: "&").data(using: .utf8)
      contentType = "application/x-www-form-urlencoded"
    case .multipart(let parts):
      let boundary = "BiuBoundary-\(UUID().uuidString)"
      var data = Data()
      for part in parts where part.enabled && !part.name.isEmpty {
        let partName = try resolver.resolve(part.name, scopes: scopes, secretLookup: secretLookup)
        guard Self.isValidMultipartHeaderValue(partName) else {
          throw BiuError.validation("Multipart field name is invalid")
        }
        data.append(Data("--\(boundary)\r\n".utf8))
        if let filePath = part.filePath {
          let resolvedPath = try resolver.resolve(
            filePath, scopes: scopes, secretLookup: secretLookup)
          let fileURL: URL
          if resolvedPath.hasPrefix("/") {
            fileURL = URL(fileURLWithPath: resolvedPath)
          } else if let fileBaseURL {
            fileURL = fileBaseURL.appendingPathComponent(resolvedPath)
          } else {
            fileURL = URL(fileURLWithPath: resolvedPath)
          }
          let filename = fileURL.lastPathComponent
          guard Self.isValidMultipartHeaderValue(filename)
          else {
            throw BiuError.validation("Multipart field name or filename is invalid")
          }
          if let type = part.contentType, !Self.isValidMultipartHeaderValue(type) {
            throw BiuError.validation("Multipart content type is invalid")
          }
          let fileSize =
            try FileManager.default.attributesOfItem(atPath: fileURL.path)[
              .size] as? NSNumber
          guard let fileSize, fileSize.int64Value >= 0,
            fileSize.int64Value <= Int64(Self.maxMultipartFileBytes)
          else {
            throw BiuError.validation("Multipart file exceeds the 100 MB limit")
          }
          data.append(
            Data(
              "Content-Disposition: form-data; name=\"\(partName)\"; filename=\"\(filename)\"\r\n"
                .utf8))
          if let type = part.contentType { data.append(Data("Content-Type: \(type)\r\n".utf8)) }
          data.append(Data("\r\n".utf8))
          data.append(try Data(contentsOf: fileURL))
          data.append(Data("\r\n".utf8))
        } else {
          data.append(Data("Content-Disposition: form-data; name=\"\(partName)\"\r\n\r\n".utf8))
          data.append(
            Data(
              try resolver.resolve(part.value ?? "", scopes: scopes, secretLookup: secretLookup)
                .utf8))
          data.append(Data("\r\n".utf8))
        }
      }
      data.append(Data("--\(boundary)--\r\n".utf8))
      body = data
      contentType = "multipart/form-data; boundary=\(boundary)"
    }
    if includeAuthentication && request.auth.enabled {
      switch request.auth.kind.lowercased() {
      case "bearer":
        if let token = request.auth.token {
          headers["Authorization"] =
            "Bearer \(try resolver.resolve(token, scopes: scopes, secretLookup: secretLookup))"
        }
      case "basic":
        let username = try resolver.resolve(
          request.auth.username ?? "", scopes: scopes, secretLookup: secretLookup)
        let password = try resolver.resolve(
          request.auth.password ?? "", scopes: scopes, secretLookup: secretLookup)
        headers["Authorization"] =
          "Basic \(Data("\(username):\(password)".utf8).base64EncodedString())"
      case "api-key":
        guard let key = request.auth.key, let value = request.auth.value else {
          throw BiuError.validation("API key auth requires key and value")
        }
        let headerName = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard HTTPHeaderValidation.isValidName(headerName) else {
          throw BiuError.validation("Invalid API key header name")
        }
        let resolvedValue = try resolver.resolve(value, scopes: scopes, secretLookup: secretLookup)
        if request.auth.location?.lowercased() == "query" {
          var components = URLComponents(url: preparedURL, resolvingAgainstBaseURL: false)
          var items = components?.queryItems ?? []
          items.append(URLQueryItem(name: key, value: resolvedValue))
          components?.queryItems = items
          guard let updated = components?.url else { throw BiuError.invalidURL(urlString) }
          preparedURL = updated
        } else {
          guard HTTPHeaderValidation.isValidValue(resolvedValue) else {
            throw BiuError.validation("Invalid API key header value")
          }
          headers[headerName] = resolvedValue
        }
      default: break
      }
    }
    if let contentType,
      !headers.keys.contains(where: { $0.caseInsensitiveCompare("Content-Type") == .orderedSame })
    {
      headers["Content-Type"] = contentType
    }
    for (name, value) in headers {
      guard HTTPHeaderValidation.isValidName(name), HTTPHeaderValidation.isValidValue(value) else {
        throw BiuError.validation("Invalid request header")
      }
    }
    return PreparedRequest(
      id: request.id, method: request.method, url: preparedURL, headers: headers, body: body,
      contentType: contentType)
  }

  private static func formEncode(_ value: String) -> String {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._*"))
    return (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)
      .replacingOccurrences(of: "%20", with: "+")
  }

  private static func isValidMultipartHeaderValue(_ value: String) -> Bool {
    !value.contains("\r") && !value.contains("\n") && !value.contains("\"")
  }

}
