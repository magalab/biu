import Foundation

public struct QueryParameter: Identifiable, Codable, Hashable, Sendable {
  public let id: UUID
  public var name: String
  public var value: String
  public var enabled: Bool
  public var description: String?

  public init(
    id: UUID = BiuID.uuidv7(), name: String, value: String = "", enabled: Bool = true,
    description: String? = nil
  ) {
    self.id = id
    self.name = name
    self.value = value
    self.enabled = enabled
    self.description = description
  }

  private enum CodingKeys: String, CodingKey { case id, name, value, enabled, description }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? BiuID.uuidv7()
    name = try container.decode(String.self, forKey: .name)
    value = try container.decodeIfPresent(String.self, forKey: .value) ?? ""
    enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    description = try container.decodeIfPresent(String.self, forKey: .description)
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encode(name, forKey: .name)
    try container.encode(value, forKey: .value)
    try container.encode(enabled, forKey: .enabled)
    try container.encodeIfPresent(description, forKey: .description)
  }
}

public struct URLQueryDocument: Hashable, Sendable {
  public var baseURL: String
  public var fragment: String?
  public var parameters: [QueryParameter]

  public init(baseURL: String, fragment: String? = nil, parameters: [QueryParameter] = []) {
    self.baseURL = baseURL
    self.fragment = fragment
    self.parameters = parameters
  }
}

public struct URLQueryEditor: Sendable {
  public init() {}

  public func parse(_ input: String) -> URLQueryDocument {
    let fragment: String?
    let withoutFragment: String
    if let hash = input.firstIndex(of: "#") {
      withoutFragment = String(input[..<hash])
      fragment = String(input[hash...])
    } else {
      withoutFragment = input
      fragment = nil
    }

    guard let question = withoutFragment.firstIndex(of: "?") else {
      return URLQueryDocument(baseURL: withoutFragment, fragment: fragment)
    }

    let baseURL = String(withoutFragment[..<question])
    let query = withoutFragment[withoutFragment.index(after: question)...]
    let parameters = query.split(separator: "&", omittingEmptySubsequences: false)
      .filter { !$0.isEmpty }
      .map { pair -> QueryParameter in
        let pieces = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        let name = decode(pieces.first.map(String.init) ?? "")
        let value = pieces.count == 2 ? decode(String(pieces[1])) : ""
        return QueryParameter(name: name, value: value)
      }
    return URLQueryDocument(baseURL: baseURL, fragment: fragment, parameters: parameters)
  }

  public func render(_ document: URLQueryDocument) -> String {
    let enabled = document.parameters.filter { $0.enabled && !$0.name.isEmpty }
    var result = document.baseURL
    if !enabled.isEmpty {
      result +=
        "?" + enabled.map { encode($0.name) + "=" + encode($0.value) }.joined(separator: "&")
    }
    if let fragment = document.fragment { result += fragment }
    return result
  }

  private func decode(_ value: String) -> String {
    value.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? value
  }

  private func encode(_ value: String) -> String {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~:{}"))
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
  }
}
