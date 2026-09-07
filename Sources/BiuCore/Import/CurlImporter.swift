import Foundation

public enum CurlImporter {
  public static func parse(_ command: String) throws -> RequestDocument {
    let tokens = try tokenize(command)
    guard let first = tokens.first?.lowercased(), first == "curl" else {
      throw DeveloperToolError.unsupported("The command must start with curl.")
    }

    var method: HTTPMethod?
    var url: String?
    var headers: [HeaderField] = []
    var dataValues: [String] = []
    var encodedValues: [String] = []
    var multipartValues: [String] = []
    var basicCredentials: (username: String, password: String)?
    var getData = false
    var explicitJSON = false
    var index = 1

    while index < tokens.count {
      let token = tokens[index]
      switch token {
      case "-X", "--request":
        index += 1
        method = try parseMethod(try value(at: index, tokens: tokens))
      case let value where value.hasPrefix("--request="):
        method = try parseMethod(String(value.dropFirst("--request=".count)))
      case let value where value.hasPrefix("-X") && value.count > 2:
        method = try parseMethod(String(value.dropFirst(2)))
      case "-H", "--header":
        index += 1
        headers.append(try parseHeader(try value(at: index, tokens: tokens)))
      case let value where value.hasPrefix("--header="):
        headers.append(try parseHeader(String(value.dropFirst("--header=".count))))
      case let value where value.hasPrefix("-H") && value.count > 2:
        headers.append(try parseHeader(String(value.dropFirst(2))))
      case "-d", "--data", "--data-raw", "--data-binary":
        index += 1
        dataValues.append(try value(at: index, tokens: tokens))
      case let value where value.hasPrefix("--data="):
        dataValues.append(String(value.dropFirst("--data=".count)))
      case let value where value.hasPrefix("--data-raw="):
        dataValues.append(String(value.dropFirst("--data-raw=".count)))
      case "--data-urlencode":
        index += 1
        encodedValues.append(try value(at: index, tokens: tokens))
      case let value where value.hasPrefix("--data-urlencode="):
        encodedValues.append(String(value.dropFirst("--data-urlencode=".count)))
      case "--json":
        index += 1
        dataValues.append(try value(at: index, tokens: tokens))
        explicitJSON = true
      case let value where value.hasPrefix("--json="):
        dataValues.append(String(value.dropFirst("--json=".count)))
        explicitJSON = true
      case "-F", "--form":
        index += 1
        multipartValues.append(try value(at: index, tokens: tokens))
      case let value where value.hasPrefix("--form="):
        multipartValues.append(String(value.dropFirst("--form=".count)))
      case "-u", "--user":
        index += 1
        basicCredentials = try parseBasicCredentials(try value(at: index, tokens: tokens))
      case let value where value.hasPrefix("--user="):
        basicCredentials = try parseBasicCredentials(String(value.dropFirst("--user=".count)))
      case "-b", "--cookie":
        index += 1
        headers.append(HeaderField(name: "Cookie", value: try value(at: index, tokens: tokens)))
      case let value where value.hasPrefix("--cookie="):
        headers.append(
          HeaderField(name: "Cookie", value: String(value.dropFirst("--cookie=".count))))
      case "-G", "--get":
        getData = true
        method = .get
      case "--url":
        index += 1
        url = try value(at: index, tokens: tokens)
      case let value where value.hasPrefix("--url="):
        url = String(value.dropFirst("--url=".count))
      case "-L", "--location", "--compressed", "--insecure", "-k", "-s", "--silent", "-v",
        "--verbose", "--http1.1", "--http2", "--globoff":
        break
      case let value where value.hasPrefix("-"):
        throw DeveloperToolError.unsupported("curl option '\(value)'")
      default:
        if url == nil {
          url = token
        } else {
          throw DeveloperToolError.unsupported("Unexpected argument '\(token)'")
        }
      }
      index += 1
    }

    guard let url, let parsedURL = URL(string: url), parsedURL.scheme != nil, parsedURL.host != nil
    else {
      throw DeveloperToolError.invalidURL(url ?? "")
    }
    guard !url.contains("\r"), !url.contains("\n") else {
      throw DeveloperToolError.invalidURL(url)
    }

    let contentType = headers.first {
      $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame
    }?.value.lowercased()
    let hasBody = !dataValues.isEmpty || !encodedValues.isEmpty || !multipartValues.isEmpty
    if getData && hasBody {
      let queryItems = dataValues.flatMap(parseFormPairs) + encodedValues.compactMap(parseFormPair)
      guard var components = URLComponents(url: parsedURL, resolvingAgainstBaseURL: false) else {
        throw DeveloperToolError.invalidURL(url)
      }
      components.queryItems =
        (components.queryItems ?? [])
        + queryItems.map {
          URLQueryItem(name: $0.name, value: $0.value)
        }
      return try makeDocument(
        url: components.string ?? url, method: method ?? .get, headers: headers,
        auth: basicCredentials.map {
          AuthDefinition(kind: "basic", username: $0.username, password: $0.password)
        }, body: .none)
    }

    let body: RequestBody
    if !multipartValues.isEmpty {
      body = .multipart(try multipartValues.map(parseMultipart))
    } else if !encodedValues.isEmpty || contentType?.contains("x-www-form-urlencoded") == true {
      let pairs = dataValues.flatMap(parseFormPairs) + encodedValues.compactMap(parseFormPair)
      guard !pairs.isEmpty else {
        throw DeveloperToolError.unsupported("The form data could not be parsed.")
      }
      body = .form(pairs.map { FormField(name: $0.name, value: $0.value ?? "") })
    } else if !dataValues.isEmpty {
      let raw = dataValues.joined(separator: "&")
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if explicitJSON || contentType?.contains("json") == true || trimmed.hasPrefix("{")
        || trimmed.hasPrefix("[")
      {
        try JSONDeveloperTools.validate(raw)
        body = .json(raw)
      } else {
        throw DeveloperToolError.unsupported(
          "Only JSON, form, and multipart request bodies can be imported.")
      }
    } else {
      body = .none
    }

    let resolvedMethod = method ?? (hasBody ? .post : .get)
    return try makeDocument(
      url: url, method: resolvedMethod, headers: headers,
      auth: basicCredentials.map {
        AuthDefinition(kind: "basic", username: $0.username, password: $0.password)
      }, body: body)
  }

  private static func makeDocument(
    url: String, method: HTTPMethod, headers: [HeaderField], auth: AuthDefinition?,
    body: RequestBody
  ) throws -> RequestDocument {
    let parsed = URL(string: url)
    let host = parsed?.host ?? "request"
    let path = parsed?.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
    let name = path.isEmpty ? host : "\(host) / \(path.split(separator: "/").last ?? "request")"
    let requestProtocol = protocolFor(url: url, headers: headers)
    if requestProtocol == .mqtt {
      guard headers.isEmpty else {
        throw DeveloperToolError.unsupported("MQTT imports do not support HTTP headers.")
      }
      guard let parsed, let scheme = parsed.scheme,
        let transport = MQTTEndpointTransport(scheme: scheme), parsed.query == nil,
        parsed.fragment == nil
      else {
        throw DeveloperToolError.invalidURL(url)
      }
      guard transport.usesWebSocket || parsed.path.isEmpty || parsed.path == "/" else {
        throw DeveloperToolError.unsupported(
          "MQTT TCP/TLS endpoints cannot contain a topic path; use the MQTT connection settings."
        )
      }

      let publish: MQTTPublishConfiguration?
      switch body {
      case .none:
        publish = nil
      case .json(let payload):
        publish = MQTTPublishConfiguration(payload: payload)
      case .form, .multipart:
        throw DeveloperToolError.unsupported(
          "Only JSON MQTT publish payloads can be imported from cURL."
        )
      }
      let username = auth?.kind == "basic" ? auth?.username : nil
      let password = auth?.kind == "basic" ? auth?.password : nil
      return RequestDocument(
        name: name, protocolName: requestProtocol.rawValue, method: .get, url: url,
        headers: [], auth: AuthDefinition(), body: .none,
        mqtt: MQTTRequestConfiguration(
          username: username, password: password,
          subscriptions: [MQTTSubscription(topicFilter: "biu/events")], publish: publish))
    }
    return RequestDocument(
      name: name, protocolName: requestProtocol.rawValue, method: method, url: url,
      headers: headers,
      auth: auth ?? AuthDefinition(), body: body)
  }

  private static func protocolFor(url: String, headers: [HeaderField]) -> RequestProtocol {
    switch URL(string: url)?.scheme?.lowercased() {
    case "ws", "wss": return .websocket
    case "mqtt", "mqtts", "mqtt+ws", "mqtt+wss", "mqtt+quic": return .mqtt
    default:
      let isServerSentEvents = headers.contains {
        $0.name.caseInsensitiveCompare("Accept") == .orderedSame
          && $0.value.localizedCaseInsensitiveContains("text/event-stream")
      }
      return isServerSentEvents ? .sse : .http
    }
  }

  private static func parseMethod(_ value: String) throws -> HTTPMethod {
    guard let method = HTTPMethod(rawValue: value.uppercased()) else {
      throw DeveloperToolError.unsupported("HTTP method '\(value)'")
    }
    return method
  }

  private static func parseHeader(_ value: String) throws -> HeaderField {
    let parts = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
    guard parts.count == 2 else {
      throw DeveloperToolError.unsupported("Header must use 'Name: Value' syntax.")
    }
    let name = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
    let headerValue = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
    guard HTTPHeaderValidation.isValidName(name), HTTPHeaderValidation.isValidValue(headerValue)
    else {
      throw DeveloperToolError.unsupported("Invalid header '\(name)'.")
    }
    return HeaderField(name: name, value: headerValue)
  }

  private static func parseBasicCredentials(
    _ value: String
  ) throws -> (username: String, password: String) {
    let parts = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
    guard parts.count == 2 else {
      throw DeveloperToolError.unsupported("Basic credentials must use 'username:password'.")
    }
    return (String(parts[0]), String(parts[1]))
  }

  private static func parseMultipart(_ value: String) throws -> MultipartPart {
    let sections = value.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
    let first = sections[0]
    let nameValue = first.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
    guard nameValue.count == 2, !nameValue[0].isEmpty else {
      throw DeveloperToolError.unsupported("Multipart value must use 'name=value' syntax.")
    }
    let name = String(nameValue[0])
    let valuePart = String(nameValue[1])
    var contentType: String?
    for section in sections.dropFirst() {
      let pair = section.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      if pair.count == 2, pair[0].lowercased() == "type" { contentType = String(pair[1]) }
    }
    if valuePart.hasPrefix("@") {
      return MultipartPart(
        name: name, filePath: String(valuePart.dropFirst()), contentType: contentType,
        valueKind: "file")
    }
    return MultipartPart(name: name, value: valuePart, contentType: contentType, valueKind: "text")
  }

  private static func parseFormPairs(_ value: String) -> [URLQueryItem] {
    value.split(separator: "&", omittingEmptySubsequences: false)
      .compactMap { parseFormPair(String($0)) }
  }

  private static func parseFormPair(_ value: String) -> URLQueryItem? {
    let parts = value.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
    guard !parts.isEmpty, !parts[0].isEmpty else { return nil }
    let name = String(parts[0]).removingPercentEncoding ?? String(parts[0])
    let rawValue = parts.count == 2 ? String(parts[1]) : ""
    let decodedValue =
      rawValue.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? rawValue
    return URLQueryItem(name: name, value: decodedValue)
  }

  private static func value(at index: Int, tokens: [String]) throws -> String {
    guard tokens.indices.contains(index) else {
      throw DeveloperToolError.unsupported("An option is missing its value.")
    }
    return tokens[index]
  }

  private static func tokenize(_ command: String) throws -> [String] {
    var tokens: [String] = []
    var current = ""
    var quote: Character?
    var escaped = false

    for character in command {
      if escaped {
        if character != "\n" { current.append(character) }
        escaped = false
      } else if character == "\\" && quote != "'" {
        escaped = true
      } else if quote != nil {
        if character == quote {
          quote = nil
        } else {
          current.append(character)
        }
      } else if character == "'" || character == "\"" {
        quote = character
      } else if character.isWhitespace {
        if !current.isEmpty {
          tokens.append(current)
          current = ""
        }
      } else {
        current.append(character)
      }
    }
    guard !escaped, quote == nil else {
      throw DeveloperToolError.unsupported("The shell command contains an unfinished quote.")
    }
    if !current.isEmpty { tokens.append(current) }
    return tokens
  }
}
