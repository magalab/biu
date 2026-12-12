import Foundation

/// A request extracted from a HAR archive, together with enough metadata for an import preview.
public struct HARImportedRequest: Identifiable, Hashable, Sendable {
  public let id: UUID
  public let request: RequestDocument
  public let resourceType: String?
  public let responseStatus: Int?
  public let responseMimeType: String?
  public let warnings: [String]
  public let isLikelyAPI: Bool
  public let containsSensitiveFields: Bool

  private let sensitiveHeaderIDs: Set<UUID>
  private let sensitiveQueryParameterIDs: Set<UUID>
  private let hasSensitiveAuthentication: Bool

  init(
    request: RequestDocument, resourceType: String?, responseStatus: Int?,
    responseMimeType: String?, warnings: [String], isLikelyAPI: Bool,
    sensitiveHeaderIDs: Set<UUID>, sensitiveQueryParameterIDs: Set<UUID>,
    hasSensitiveAuthentication: Bool, containsSensitiveFields: Bool
  ) {
    self.id = request.id
    self.request = request
    self.resourceType = resourceType
    self.responseStatus = responseStatus
    self.responseMimeType = responseMimeType
    self.warnings = warnings
    self.isLikelyAPI = isLikelyAPI
    self.sensitiveHeaderIDs = sensitiveHeaderIDs
    self.sensitiveQueryParameterIDs = sensitiveQueryParameterIDs
    self.hasSensitiveAuthentication = hasSensitiveAuthentication
    self.containsSensitiveFields = containsSensitiveFields
  }

  /// Returns a request suitable for the default safe import path.
  ///
  /// Sensitive headers, parsed authentication, query credentials, and obvious sensitive form
  /// fields are disabled or removed. The original extracted request remains available for an
  /// explicit import choice in the preview UI.
  public func sanitizedRequest() -> RequestDocument {
    var sanitized = request
    if var components = URLComponents(string: sanitized.url),
      components.user != nil || components.password != nil
    {
      components.user = nil
      components.password = nil
      if let stripped = components.string {
        sanitized.url = stripped
      }
    }
    sanitized.headers.removeAll {
      sensitiveHeaderIDs.contains($0.id) || HARImporter.isSensitiveHeaderName($0.name)
    }
    sanitized.queryParameters.removeAll {
      sensitiveQueryParameterIDs.contains($0.id) || HARImporter.isSensitiveParameterName($0.name)
    }
    if hasSensitiveAuthentication {
      sanitized.auth = AuthDefinition()
    }
    switch sanitized.body {
    case .none, .json:
      break
    case .form(var fields):
      for index in fields.indices {
        if HARImporter.isSensitiveParameterName(fields[index].name) {
          fields[index].enabled = false
          fields[index].value = ""
        }
      }
      sanitized.body = .form(fields)
    case .multipart(var parts):
      for index in parts.indices {
        if HARImporter.isSensitiveParameterName(parts[index].name) {
          parts[index].enabled = false
          parts[index].value = ""
          parts[index].filePath = nil
        }
      }
      sanitized.body = .multipart(parts)
    }
    return sanitized
  }
}

public struct HARImportResult: Hashable, Sendable {
  public let title: String?
  public let entries: [HARImportedRequest]
  public let warnings: [String]

  init(title: String?, entries: [HARImportedRequest], warnings: [String]) {
    self.title = title
    self.entries = entries
    self.warnings = warnings
  }

  public var likelyAPIEntries: [HARImportedRequest] {
    entries.filter(\.isLikelyAPI)
  }
}

public enum HARImporter {
  private static let maximumHARBytes = 50 * 1024 * 1024

  public static func parse(_ data: Data) throws -> HARImportResult {
    guard data.count <= maximumHARBytes else {
      throw DeveloperToolError.unsupported("The HAR file exceeds the 50 MiB limit.")
    }

    let document: RawHARDocument
    do {
      document = try JSONDecoder().decode(RawHARDocument.self, from: data)
    } catch {
      throw DeveloperToolError.invalidJSON(
        "The HAR document could not be decoded: \(error.localizedDescription)")
    }

    guard let log = document.log else {
      throw DeveloperToolError.invalidJSON("The HAR document must contain a log object.")
    }
    var warnings: [String] = []
    if let version = log.version, !version.hasPrefix("1.") {
      warnings.append("HAR version \(version) may not be fully compatible.")
    }

    var entries: [HARImportedRequest] = []
    for (index, rawEntry) in log.entries.enumerated() {
      do {
        entries.append(try makeImportedRequest(from: rawEntry, index: index))
      } catch {
        warnings.append("Entry \(index + 1) was skipped: \(error.localizedDescription)")
      }
    }
    guard !entries.isEmpty else {
      throw DeveloperToolError.unsupported(
        "The HAR file does not contain an importable HTTP request.")
    }
    return HARImportResult(title: log.title, entries: entries, warnings: warnings)
  }

  public static func parse(_ text: String) throws -> HARImportResult {
    guard let data = text.data(using: .utf8) else {
      throw DeveloperToolError.invalidJSON("The HAR input is not valid UTF-8.")
    }
    return try parse(data)
  }

  static func isSensitiveHeaderName(_ name: String) -> Bool {
    let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let exactNames: Set<String> = [
      "authorization", "proxy-authorization", "cookie", "set-cookie", "api-key", "api-token",
      "x-api-key", "x-auth-token", "x-access-token", "x-csrf-token",
    ]
    return exactNames.contains(normalized)
      || normalized.contains("token")
      || normalized.contains("secret")
      || normalized.contains("password")
  }

  static func isSensitiveParameterName(_ name: String) -> Bool {
    let normalized =
      name
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
      .replacingOccurrences(of: "-", with: "_")
    let exactNames: Set<String> = [
      "api_key", "api_token", "access_token", "auth", "authorization", "password", "secret",
      "signature", "sig", "token",
    ]
    return exactNames.contains(normalized)
      || normalized.hasSuffix("_token")
      || normalized.hasSuffix("_secret")
      || normalized.hasSuffix("_password")
  }

  private static func makeImportedRequest(
    from rawEntry: RawHAREntry, index: Int
  ) throws -> HARImportedRequest {
    guard let rawRequest = rawEntry.request else {
      throw DeveloperToolError.unsupported("Entry \(index + 1) has no request object.")
    }
    guard let rawURL = rawRequest.url, let parsedURL = URL(string: rawURL),
      let scheme = parsedURL.scheme?.lowercased(), scheme == "http" || scheme == "https",
      parsedURL.host != nil
    else {
      throw DeveloperToolError.invalidURL("HAR entry contains an invalid HTTP(S) URL.")
    }
    guard let rawMethod = rawRequest.method,
      let method = HTTPMethod(rawValue: rawMethod.uppercased())
    else {
      throw DeveloperToolError.unsupported(
        "Entry \(index + 1) uses an unsupported HTTP method.")
    }

    var warnings: [String] = []
    var headers: [HeaderField] = []
    var sensitiveHeaderIDs = Set<UUID>()
    for rawHeader in rawRequest.headers {
      let name = rawHeader.name.trimmingCharacters(in: .whitespacesAndNewlines)
      let value = rawHeader.value ?? ""
      guard !name.hasPrefix(":"), HTTPHeaderValidation.isValidName(name),
        HTTPHeaderValidation.isValidValue(value)
      else {
        warnings.append("An invalid or pseudo header was omitted.")
        continue
      }
      let header = HeaderField(name: name, value: value)
      headers.append(header)
      if isSensitiveHeaderName(name) {
        sensitiveHeaderIDs.insert(header.id)
      }
    }

    if !rawRequest.cookies.isEmpty,
      !headers.contains(where: { $0.name.caseInsensitiveCompare("Cookie") == .orderedSame })
    {
      let cookieValue = rawRequest.cookies.compactMap { cookie -> String? in
        guard !cookie.name.isEmpty else { return nil }
        return "\(cookie.name)=\(cookie.value ?? "")"
      }.joined(separator: "; ")
      if !cookieValue.isEmpty, HTTPHeaderValidation.isValidValue(cookieValue) {
        let header = HeaderField(name: "Cookie", value: cookieValue)
        headers.append(header)
        sensitiveHeaderIDs.insert(header.id)
      } else if !rawRequest.cookies.isEmpty {
        warnings.append("Invalid cookies were omitted.")
      }
    }

    var auth = AuthDefinition()
    var hasSensitiveAuthentication = false
    if let authorizationIndex = headers.firstIndex(where: {
      $0.name.caseInsensitiveCompare("Authorization") == .orderedSame
    }) {
      let authorization = headers[authorizationIndex].value
      let parts = authorization.split(separator: " ", maxSplits: 1).map(String.init)
      if parts.count == 2, parts[0].caseInsensitiveCompare("Bearer") == .orderedSame {
        auth = AuthDefinition(kind: "bearer", token: parts[1])
        headers.remove(at: authorizationIndex)
        hasSensitiveAuthentication = true
      } else if parts.count == 2, parts[0].caseInsensitiveCompare("Basic") == .orderedSame,
        let decoded = Data(base64Encoded: parts[1]),
        let credentials = String(data: decoded, encoding: .utf8),
        let separator = credentials.firstIndex(of: ":")
      {
        auth = AuthDefinition(
          kind: "basic", username: String(credentials[..<separator]),
          password: String(credentials[credentials.index(after: separator)...]))
        headers.remove(at: authorizationIndex)
        hasSensitiveAuthentication = true
      } else {
        hasSensitiveAuthentication = true
      }
    }

    let (url, queryParameters, sensitiveQueryParameterIDs) = makeURL(
      rawURL: rawURL, queryString: rawRequest.queryString)
    let body = makeBody(from: rawRequest.postData, warnings: &warnings)
    let name = makeName(for: parsedURL, method: method, comment: rawEntry.comment)
    let responseMimeType = rawEntry.response?.content?.mimeType
    let resourceType = rawEntry.resourceType?.trimmingCharacters(in: .whitespacesAndNewlines)
    let likelyAPI = isLikelyAPI(
      resourceType: resourceType, url: rawURL, method: method,
      postData: rawRequest.postData, responseMimeType: responseMimeType)
    let request = RequestDocument(
      name: name, protocolName: RequestProtocol.http.rawValue, method: method, url: url,
      queryParameters: queryParameters, headers: headers, auth: auth, body: body)
    let containsSensitiveFields =
      hasSensitiveAuthentication
      || !sensitiveHeaderIDs.isEmpty
      || !sensitiveQueryParameterIDs.isEmpty
      || bodyContainsSensitiveFields(body)
    return HARImportedRequest(
      request: request, resourceType: resourceType, responseStatus: rawEntry.response?.status,
      responseMimeType: responseMimeType, warnings: warnings, isLikelyAPI: likelyAPI,
      sensitiveHeaderIDs: sensitiveHeaderIDs,
      sensitiveQueryParameterIDs: sensitiveQueryParameterIDs,
      hasSensitiveAuthentication: hasSensitiveAuthentication,
      containsSensitiveFields: containsSensitiveFields)
  }

  private static func makeURL(
    rawURL: String, queryString: [RawHARNameValue]
  ) -> (String, [QueryParameter], Set<UUID>) {
    guard var components = URLComponents(string: rawURL) else {
      return (rawURL, [], [])
    }
    if queryString.isEmpty, components.percentEncodedQuery != nil {
      let parsed = URLQueryEditor().parse(rawURL)
      let parameters = parsed.parameters
      let sensitiveIDs = Set(
        parameters.filter { isSensitiveParameterName($0.name) }.map(\.id))
      let baseURL = parsed.baseURL + (parsed.fragment ?? "")
      return (baseURL, parameters, sensitiveIDs)
    }
    guard !queryString.isEmpty else { return (rawURL, [], []) }
    var parameters: [QueryParameter] = []
    var sensitiveIDs = Set<UUID>()
    for item in queryString {
      let parameter = QueryParameter(name: item.name, value: item.value ?? "")
      parameters.append(parameter)
      if isSensitiveParameterName(parameter.name) {
        sensitiveIDs.insert(parameter.id)
      }
    }
    components.percentEncodedQuery = nil
    return (components.string ?? rawURL, parameters, sensitiveIDs)
  }

  private static func makeBody(
    from postData: RawHARPostData?, warnings: inout [String]
  ) -> RequestBody {
    guard let postData else { return .none }
    let mimeType =
      postData.mimeType?.split(separator: ";", maxSplits: 1).first
      .map(String.init)?.lowercased() ?? ""
    let text = decodePostData(postData, warnings: &warnings)
    if mimeType == "multipart/form-data" || mimeType.hasPrefix("multipart/") {
      let parts = postData.params.compactMap { parameter -> MultipartPart? in
        guard !parameter.name.isEmpty else { return nil }
        if let fileName = parameter.fileName, !fileName.isEmpty {
          warnings.append("A multipart file field requires choosing the local file again.")
          return MultipartPart(
            name: parameter.name, filePath: nil, contentType: parameter.contentType,
            valueKind: "file")
        }
        return MultipartPart(
          name: parameter.name, value: parameter.value ?? "", contentType: parameter.contentType,
          valueKind: parameter.value?.contains("\n") == true ? "multiline" : "text")
      }
      if parts.isEmpty, !text.isEmpty {
        warnings.append("The raw multipart body could not be split into editable fields.")
      }
      return .multipart(parts)
    }
    if mimeType == "application/x-www-form-urlencoded" {
      let values: [QueryParameter]
      if !postData.params.isEmpty {
        values = postData.params.map {
          QueryParameter(name: $0.name, value: $0.value ?? "")
        }
      } else {
        values = URLQueryEditor().parse("https://example.invalid/?\(text)").parameters
      }
      return .form(values.map { FormField(name: $0.name, value: $0.value) })
    }
    let looksLikeJSON =
      mimeType.contains("json")
      || text.trimmingCharacters(in: .whitespacesAndNewlines)
        .hasPrefix("{")
      || text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[")
    if looksLikeJSON, !text.isEmpty {
      if (try? JSONDeveloperTools.validate(text)) == nil {
        warnings.append("The captured JSON body is invalid and may need editing before sending.")
      }
      return .json(text)
    }
    if !text.isEmpty {
      warnings.append("The captured body type is not editable in Biu and was omitted.")
    }
    return .none
  }

  private static func decodePostData(
    _ postData: RawHARPostData, warnings: inout [String]
  ) -> String {
    guard let text = postData.text, !text.isEmpty else { return "" }
    guard postData.encoding?.caseInsensitiveCompare("base64") == .orderedSame else {
      return text
    }
    guard let data = Data(base64Encoded: text), let decoded = String(data: data, encoding: .utf8)
    else {
      warnings.append("A base64 request body could not be decoded as UTF-8.")
      return ""
    }
    return decoded
  }

  private static func makeName(
    for url: URL, method: HTTPMethod, comment: String?
  ) -> String {
    if let comment = comment?.trimmingCharacters(in: .whitespacesAndNewlines), !comment.isEmpty {
      return comment
    }
    let path = url.path.split(separator: "/").last.map(String.init)
    return "\(method.rawValue) \(path ?? url.host ?? "Request")"
  }

  private static func isLikelyAPI(
    resourceType: String?, url: String, method: HTTPMethod, postData: RawHARPostData?,
    responseMimeType: String?
  ) -> Bool {
    let resourceType = resourceType?.lowercased() ?? ""
    if ["xhr", "fetch", "graphql"].contains(resourceType) { return true }
    if url.localizedCaseInsensitiveContains("/graphql") { return true }
    if method != .get { return true }
    let requestMimeType = postData?.mimeType?.lowercased() ?? ""
    let responseMimeType = responseMimeType?.lowercased() ?? ""
    return requestMimeType.contains("json") || responseMimeType.contains("json")
  }

  private static func bodyContainsSensitiveFields(_ body: RequestBody) -> Bool {
    switch body {
    case .none, .json:
      return false
    case .form(let fields):
      return fields.contains { isSensitiveParameterName($0.name) }
    case .multipart(let parts):
      return parts.contains { isSensitiveParameterName($0.name) }
    }
  }
}

private struct RawHARDocument: Decodable {
  let log: RawHARLog?
}

private struct RawHARLog: Decodable {
  let version: String?
  let title: String?
  let entries: [RawHAREntry]

  private enum CodingKeys: String, CodingKey { case version, title, entries }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    version = try container.decodeIfPresent(String.self, forKey: .version)
    title = try container.decodeIfPresent(String.self, forKey: .title)
    entries = try container.decodeIfPresent([RawHAREntry].self, forKey: .entries) ?? []
  }
}

private struct RawHAREntry: Decodable {
  let comment: String?
  let resourceType: String?
  let request: RawHARRequest?
  let response: RawHARResponse?

  private enum CodingKeys: String, CodingKey {
    case comment, request, response
    case resourceType = "_resourceType"
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    comment = try container.decodeIfPresent(String.self, forKey: .comment)
    resourceType = try container.decodeIfPresent(String.self, forKey: .resourceType)
    request = try container.decodeIfPresent(RawHARRequest.self, forKey: .request)
    response = try container.decodeIfPresent(RawHARResponse.self, forKey: .response)
  }
}

private struct RawHARRequest: Decodable {
  let method: String?
  let url: String?
  let headers: [RawHARNameValue]
  let queryString: [RawHARNameValue]
  let cookies: [RawHARCookie]
  let postData: RawHARPostData?

  private enum CodingKeys: String, CodingKey {
    case method, url, headers, queryString, cookies, postData
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    method = try container.decodeIfPresent(String.self, forKey: .method)
    url = try container.decodeIfPresent(String.self, forKey: .url)
    headers = try container.decodeIfPresent([RawHARNameValue].self, forKey: .headers) ?? []
    queryString = try container.decodeIfPresent([RawHARNameValue].self, forKey: .queryString) ?? []
    cookies = try container.decodeIfPresent([RawHARCookie].self, forKey: .cookies) ?? []
    postData = try container.decodeIfPresent(RawHARPostData.self, forKey: .postData)
  }
}

private struct RawHARNameValue: Decodable {
  let name: String
  let value: String?

  private enum CodingKeys: String, CodingKey { case name, value }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
    value = try container.decodeIfPresent(String.self, forKey: .value)
  }
}

private struct RawHARCookie: Decodable {
  let name: String
  let value: String?

  private enum CodingKeys: String, CodingKey { case name, value }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
    value = try container.decodeIfPresent(String.self, forKey: .value)
  }
}

private struct RawHARPostData: Decodable {
  let mimeType: String?
  let text: String?
  let encoding: String?
  let params: [RawHARPostDataParam]

  private enum CodingKeys: String, CodingKey { case mimeType, text, encoding, params }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    mimeType = try container.decodeIfPresent(String.self, forKey: .mimeType)
    text = try container.decodeIfPresent(String.self, forKey: .text)
    encoding = try container.decodeIfPresent(String.self, forKey: .encoding)
    params = try container.decodeIfPresent([RawHARPostDataParam].self, forKey: .params) ?? []
  }
}

private struct RawHARPostDataParam: Decodable {
  let name: String
  let value: String?
  let fileName: String?
  let contentType: String?

  private enum CodingKeys: String, CodingKey { case name, value, fileName, contentType }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
    value = try container.decodeIfPresent(String.self, forKey: .value)
    fileName = try container.decodeIfPresent(String.self, forKey: .fileName)
    contentType = try container.decodeIfPresent(String.self, forKey: .contentType)
  }
}

private struct RawHARResponse: Decodable {
  let status: Int?
  let content: RawHARContent?

  private enum CodingKeys: String, CodingKey { case status, content }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    status = try container.decodeIfPresent(Int.self, forKey: .status)
    content = try container.decodeIfPresent(RawHARContent.self, forKey: .content)
  }
}

private struct RawHARContent: Decodable {
  let mimeType: String?

  private enum CodingKeys: String, CodingKey { case mimeType }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    mimeType = try container.decodeIfPresent(String.self, forKey: .mimeType)
  }
}
