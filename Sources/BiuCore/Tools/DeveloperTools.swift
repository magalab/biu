import CryptoKit
import Foundation

public enum DeveloperToolError: Error, LocalizedError, Equatable, Sendable {
  case invalidJSON(String)
  case invalidBase64
  case invalidURL(String)
  case invalidTime(String)
  case invalidJWT(String)
  case unsupported(String)

  public var errorDescription: String? {
    switch self {
    case .invalidJSON(let message): return "Invalid JSON: \(message)"
    case .invalidBase64: return "The value is not valid Base64 data."
    case .invalidURL(let message): return "Invalid URL: \(message)"
    case .invalidTime(let message): return "Invalid time: \(message)"
    case .invalidJWT(let message): return "Invalid JWT: \(message)"
    case .unsupported(let message): return "Unsupported operation: \(message)"
    }
  }
}

public enum JSONIndentation: String, CaseIterable, Sendable {
  case twoSpaces
  case fourSpaces
  case tab

  public var value: String {
    switch self {
    case .twoSpaces: return "  "
    case .fourSpaces: return "    "
    case .tab: return "\t"
    }
  }

  public var displayName: String {
    switch self {
    case .twoSpaces: return "2 spaces"
    case .fourSpaces: return "4 spaces"
    case .tab: return "Tab"
    }
  }
}

public struct JSONPathMatch: Identifiable, Equatable, Sendable {
  public let id: String
  public let path: String
  public let value: String

  public init(path: String, value: String) {
    self.id = path
    self.path = path
    self.value = value
  }
}

public enum JSONDiffKind: String, Sendable {
  case added
  case removed
  case changed
}

public struct JSONDiffEntry: Identifiable, Equatable, Sendable {
  public let id: String
  public let path: String
  public let kind: JSONDiffKind
  public let left: String?
  public let right: String?

  public init(path: String, kind: JSONDiffKind, left: String?, right: String?) {
    self.id = "\(kind.rawValue):\(path)"
    self.path = path
    self.kind = kind
    self.left = left
    self.right = right
  }
}

/// Pure, local JSON transformations used by the developer toolbox and request/response views.
public enum JSONDeveloperTools {
  public static func parse(_ input: String) throws -> Any {
    guard let data = input.data(using: .utf8) else {
      throw DeveloperToolError.invalidJSON("The input is not valid UTF-8.")
    }
    do {
      return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    } catch {
      throw DeveloperToolError.invalidJSON(error.localizedDescription)
    }
  }

  public static func validate(_ input: String) throws {
    _ = try parse(input)
  }

  public static func format(
    _ input: String, indentation: JSONIndentation = .twoSpaces
  ) throws -> String {
    try render(try parse(input), indentation: indentation.value, level: 0)
  }

  public static func compact(_ input: String) throws -> String {
    try renderCompact(try parse(input))
  }

  public static func escapeString(_ input: String) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: input, options: [.fragmentsAllowed])
    return String(decoding: data, as: UTF8.self)
  }

  public static func unescapeString(_ input: String) throws -> String {
    let candidate = input.trimmingCharacters(in: .whitespacesAndNewlines)
    let json = candidate.hasPrefix("\"") ? candidate : "\"\(candidate)\""
    guard let value = try parse(json) as? String else {
      throw DeveloperToolError.invalidJSON("Expected a JSON string.")
    }
    return value
  }

  public static func query(_ input: String, path: String) throws -> [JSONPathMatch] {
    let value = try parse(input)
    let components = try parsePath(path)
    return try walk(value, components: components, currentPath: "$")
  }

  public static func diff(_ left: String, _ right: String) throws -> [JSONDiffEntry] {
    var entries: [JSONDiffEntry] = []
    _ = try diffValues(try parse(left), try parse(right), path: "$", entries: &entries)
    return entries
  }

  private static func render(_ value: Any, indentation: String, level: Int) throws -> String {
    if let dictionary = value as? [String: Any] {
      guard !dictionary.isEmpty else { return "{}" }
      let prefix = String(repeating: indentation, count: level + 1)
      let closing = String(repeating: indentation, count: level)
      let values = try dictionary.keys.sorted().map { key in
        let child = try render(dictionary[key] as Any, indentation: indentation, level: level + 1)
        return "\(prefix)\(try quote(key)): \(child)"
      }
      return "{\n\(values.joined(separator: ",\n"))\n\(closing)}"
    }
    if let array = value as? [Any] {
      guard !array.isEmpty else { return "[]" }
      let prefix = String(repeating: indentation, count: level + 1)
      let closing = String(repeating: indentation, count: level)
      let values = try array.map {
        "\(prefix)\(try render($0, indentation: indentation, level: level + 1))"
      }
      return "[\n\(values.joined(separator: ",\n"))\n\(closing)]"
    }
    return try scalarJSON(value)
  }

  private static func renderCompact(_ value: Any) throws -> String {
    let data = try JSONSerialization.data(
      withJSONObject: value,
      options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
    return String(decoding: data, as: UTF8.self)
  }

  private static func quote(_ value: String) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
    return String(decoding: data, as: UTF8.self)
  }

  private static func scalarJSON(_ value: Any) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
    return String(decoding: data, as: UTF8.self)
  }

  private enum PathComponent {
    case key(String)
    case index(Int)
    case wildcard
  }

  private static func parsePath(_ input: String) throws -> [PathComponent] {
    let path = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if path.hasPrefix("/") {
      return path.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map {
        .key($0.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~"))
      }
    }
    guard path == "$" || path.hasPrefix("$") else {
      throw DeveloperToolError.unsupported("JSONPath must start with '$' or '/'.")
    }
    if path == "$" { return [] }

    var components: [PathComponent] = []
    var index = path.index(after: path.startIndex)
    while index < path.endIndex {
      if path[index] == "." {
        index = path.index(after: index)
        let start = index
        while index < path.endIndex, path[index] != ".", path[index] != "[" {
          index = path.index(after: index)
        }
        guard start < index else {
          throw DeveloperToolError.unsupported("Empty JSONPath component.")
        }
        components.append(.key(String(path[start..<index])))
      } else if path[index] == "[" {
        index = path.index(after: index)
        guard index < path.endIndex else {
          throw DeveloperToolError.unsupported("Unclosed JSONPath bracket.")
        }
        if path[index] == "*" {
          index = path.index(after: index)
          guard index < path.endIndex, path[index] == "]" else {
            throw DeveloperToolError.unsupported("Invalid JSONPath wildcard.")
          }
          components.append(.wildcard)
          index = path.index(after: index)
          continue
        }
        if path[index] == "\"" || path[index] == "'" {
          let quoteCharacter = path[index]
          index = path.index(after: index)
          let start = index
          while index < path.endIndex, path[index] != quoteCharacter {
            index = path.index(after: index)
          }
          guard index < path.endIndex else {
            throw DeveloperToolError.unsupported("Unclosed JSONPath key.")
          }
          components.append(.key(String(path[start..<index])))
          index = path.index(after: index)
          guard index < path.endIndex, path[index] == "]" else {
            throw DeveloperToolError.unsupported("Invalid JSONPath key.")
          }
          index = path.index(after: index)
        } else {
          let start = index
          while index < path.endIndex, path[index] != "]" {
            index = path.index(after: index)
          }
          guard index < path.endIndex, let value = Int(path[start..<index]) else {
            throw DeveloperToolError.unsupported("Invalid JSONPath array index.")
          }
          components.append(.index(value))
          index = path.index(after: index)
        }
      } else {
        throw DeveloperToolError.unsupported("Unexpected JSONPath character '\(path[index])'.")
      }
    }
    return components
  }

  private static func walk(
    _ value: Any, components: [PathComponent], currentPath: String
  ) throws -> [JSONPathMatch] {
    guard let component = components.first else {
      return [JSONPathMatch(path: currentPath, value: try renderCompact(value))]
    }
    let remaining = Array(components.dropFirst())
    switch component {
    case .key(let key):
      guard let dictionary = value as? [String: Any], let child = dictionary[key] else { return [] }
      return try walk(child, components: remaining, currentPath: "\(currentPath).\(key)")
    case .index(let index):
      guard let array = value as? [Any], array.indices.contains(index) else { return [] }
      return try walk(array[index], components: remaining, currentPath: "\(currentPath)[\(index)]")
    case .wildcard:
      if let dictionary = value as? [String: Any] {
        return try dictionary.keys.sorted().flatMap { key in
          guard let child = dictionary[key] else { return [] as [JSONPathMatch] }
          return try walk(child, components: remaining, currentPath: "\(currentPath).\(key)")
        }
      }
      if let array = value as? [Any] {
        return try array.indices.flatMap { index in
          try walk(array[index], components: remaining, currentPath: "\(currentPath)[\(index)]")
        }
      }
      return []
    }
  }

  private static func diffValues(
    _ left: Any, _ right: Any, path: String, entries: inout [JSONDiffEntry]
  ) throws -> [JSONDiffEntry] {
    if let leftDictionary = left as? [String: Any], let rightDictionary = right as? [String: Any] {
      let keys = Set(leftDictionary.keys).union(rightDictionary.keys).sorted()
      for key in keys {
        let childPath = path == "$" ? "$.\(key)" : "\(path).\(key)"
        switch (leftDictionary[key], rightDictionary[key]) {
        case (nil, let rightValue?):
          entries.append(
            JSONDiffEntry(
              path: childPath, kind: .added, left: nil, right: try renderCompact(rightValue)))
        case (let leftValue?, nil):
          entries.append(
            JSONDiffEntry(
              path: childPath, kind: .removed, left: try renderCompact(leftValue), right: nil))
        case (let leftValue?, let rightValue?):
          _ = try diffValues(leftValue, rightValue, path: childPath, entries: &entries)
        default: break
        }
      }
      return entries
    }
    if let leftArray = left as? [Any], let rightArray = right as? [Any] {
      let count = max(leftArray.count, rightArray.count)
      for index in 0..<count {
        let childPath = "\(path)[\(index)]"
        switch (
          leftArray.indices.contains(index) ? leftArray[index] : nil,
          rightArray.indices.contains(index) ? rightArray[index] : nil
        ) {
        case (nil, let rightValue?):
          entries.append(
            JSONDiffEntry(
              path: childPath, kind: .added, left: nil, right: try renderCompact(rightValue)))
        case (let leftValue?, nil):
          entries.append(
            JSONDiffEntry(
              path: childPath, kind: .removed, left: try renderCompact(leftValue), right: nil))
        case (let leftValue?, let rightValue?):
          _ = try diffValues(leftValue, rightValue, path: childPath, entries: &entries)
        default: break
        }
      }
      return entries
    }
    let leftText = try renderCompact(left)
    let rightText = try renderCompact(right)
    if leftText != rightText {
      entries.append(JSONDiffEntry(path: path, kind: .changed, left: leftText, right: rightText))
    }
    return entries
  }
}

public enum Base64Variant: String, CaseIterable, Sendable {
  case standard
  case url

  public var displayName: String {
    switch self {
    case .standard: return "Base64"
    case .url: return "Base64URL"
    }
  }
}

public enum EncodingDeveloperTools {
  public static func encodeBase64(_ input: String, variant: Base64Variant = .standard) -> String {
    encodeBase64(Data(input.utf8), variant: variant)
  }

  public static func encodeBase64(_ data: Data, variant: Base64Variant = .standard) -> String {
    let encoded = data.base64EncodedString()
    guard variant == .url else { return encoded }
    return encoded.replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }

  public static func decodeBase64(
    _ input: String, variant: Base64Variant = .standard
  ) throws -> Data {
    var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if variant == .url {
      value = value.replacingOccurrences(of: "-", with: "+")
        .replacingOccurrences(of: "_", with: "/")
      value += String(repeating: "=", count: (4 - value.count % 4) % 4)
    }
    guard let data = Data(base64Encoded: value) else {
      throw DeveloperToolError.invalidBase64
    }
    return data
  }

  public static func decodeBase64String(
    _ input: String, variant: Base64Variant = .standard
  ) throws -> String {
    guard let value = String(data: try decodeBase64(input, variant: variant), encoding: .utf8)
    else {
      throw DeveloperToolError.invalidBase64
    }
    return value
  }

  public static func urlEncode(_ input: String) -> String {
    let allowed = CharacterSet(
      charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
    return input.addingPercentEncoding(withAllowedCharacters: allowed) ?? input
  }

  public static func urlDecode(_ input: String) throws -> String {
    guard let value = input.removingPercentEncoding else {
      throw DeveloperToolError.invalidURL("The percent-encoded value is malformed.")
    }
    return value
  }
}

public enum HashAlgorithm: String, CaseIterable, Sendable {
  case md5
  case sha1
  case sha256
  case sha512

  public var displayName: String { rawValue.uppercased() }
}

public enum HMACAlgorithm: String, CaseIterable, Sendable {
  case sha256
  case sha384
  case sha512

  public var displayName: String { "HMAC-\(rawValue.uppercased())" }
}

public enum HashDeveloperTools {
  public static func digest(_ data: Data, algorithm: HashAlgorithm) -> String {
    switch algorithm {
    case .md5: return hex(Insecure.MD5.hash(data: data))
    case .sha1: return hex(Insecure.SHA1.hash(data: data))
    case .sha256: return hex(SHA256.hash(data: data))
    case .sha512: return hex(SHA512.hash(data: data))
    }
  }

  public static func hmac(_ data: Data, key: Data, algorithm: HMACAlgorithm) -> String {
    hex(hmacData(data, key: key, algorithm: algorithm))
  }

  public static func hmacData(_ data: Data, key: Data, algorithm: HMACAlgorithm) -> Data {
    switch algorithm {
    case .sha256:
      return Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    case .sha384:
      return Data(HMAC<SHA384>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    case .sha512:
      return Data(HMAC<SHA512>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }
  }

  public static func digestFile(at url: URL, algorithm: HashAlgorithm) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    let chunkSize = 64 * 1024
    switch algorithm {
    case .sha256:
      var hasher = SHA256()
      while let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty {
        hasher.update(data: chunk)
      }
      return hex(hasher.finalize())
    case .sha512:
      var hasher = SHA512()
      while let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty {
        hasher.update(data: chunk)
      }
      return hex(hasher.finalize())
    case .sha1:
      var hasher = Insecure.SHA1()
      while let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty {
        hasher.update(data: chunk)
      }
      return hex(hasher.finalize())
    case .md5:
      var hasher = Insecure.MD5()
      while let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty {
        hasher.update(data: chunk)
      }
      return hex(hasher.finalize())
    }
  }

  private static func hex<H: Sequence>(_ bytes: H) -> String where H.Element == UInt8 {
    bytes.map { String(format: "%02x", $0) }.joined()
  }
}

public struct JWTInspection: Equatable, Sendable {
  public let header: String
  public let payload: String
  public let algorithm: String
  public let expiration: Date?
  public let isExpired: Bool
  public let signingInput: String
  fileprivate let signature: Data

}

public enum JWTDeveloperTools {
  public static func inspect(_ token: String, now: Date = .now) throws -> JWTInspection {
    let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 3, !parts[0].isEmpty, !parts[1].isEmpty else {
      throw DeveloperToolError.invalidJWT("A JWT must contain three segments.")
    }
    let headerData = try EncodingDeveloperTools.decodeBase64(parts[0], variant: .url)
    let payloadData = try EncodingDeveloperTools.decodeBase64(parts[1], variant: .url)
    let signature = try EncodingDeveloperTools.decodeBase64(parts[2], variant: .url)
    let headerJSON = String(decoding: headerData, as: UTF8.self)
    let payloadJSON = String(decoding: payloadData, as: UTF8.self)
    guard let header = try? JSONDeveloperTools.parse(headerJSON) as? [String: Any] else {
      throw DeveloperToolError.invalidJWT("The header is not a JSON object.")
    }
    guard let algorithm = header["alg"] as? String, !algorithm.isEmpty else {
      throw DeveloperToolError.invalidJWT("The header does not contain an algorithm.")
    }
    let payload = (try? JSONDeveloperTools.parse(payloadJSON)) as? [String: Any]
    let expiration: Date?
    if let value = payload?["exp"] as? NSNumber {
      expiration = Date(timeIntervalSince1970: value.doubleValue)
    } else if let value = payload?["exp"] as? Double {
      expiration = Date(timeIntervalSince1970: value)
    } else {
      expiration = nil
    }
    return JWTInspection(
      header: try JSONDeveloperTools.format(headerJSON),
      payload: try JSONDeveloperTools.format(payloadJSON),
      algorithm: algorithm,
      expiration: expiration,
      isExpired: expiration.map { $0 <= now } ?? false,
      signingInput: "\(parts[0]).\(parts[1])",
      signature: signature)
  }

  public static func verifyHMAC(
    _ token: String, key: String, now: Date = .now
  ) throws -> Bool {
    let inspection = try inspect(token, now: now)
    let algorithm: HMACAlgorithm
    switch inspection.algorithm.uppercased() {
    case "HS256": algorithm = .sha256
    case "HS384": algorithm = .sha384
    case "HS512": algorithm = .sha512
    default: throw DeveloperToolError.unsupported(inspection.algorithm)
    }
    let signingInputData = Data(inspection.signingInput.utf8)
    let symmetricKey = SymmetricKey(data: Data(key.utf8))
    switch algorithm {
    case .sha256:
      return HMAC<SHA256>.isValidAuthenticationCode(
        inspection.signature, authenticating: signingInputData, using: symmetricKey)
    case .sha384:
      return HMAC<SHA384>.isValidAuthenticationCode(
        inspection.signature, authenticating: signingInputData, using: symmetricKey)
    case .sha512:
      return HMAC<SHA512>.isValidAuthenticationCode(
        inspection.signature, authenticating: signingInputData, using: symmetricKey)
    }
  }

  public static func encodeHMAC(
    headerJSON: String, payloadJSON: String, key: String, algorithm: HMACAlgorithm = .sha256
  ) throws -> String {
    guard var header = try JSONDeveloperTools.parse(headerJSON) as? [String: Any] else {
      throw DeveloperToolError.invalidJWT("The header is not a JSON object.")
    }
    guard let payload = try? JSONDeveloperTools.parse(payloadJSON) else {
      throw DeveloperToolError.invalidJWT("The payload is not valid JSON.")
    }
    switch algorithm {
    case .sha256: header["alg"] = "HS256"
    case .sha384: header["alg"] = "HS384"
    case .sha512: header["alg"] = "HS512"
    }
    let headerPart = try base64JSON(header)
    let payloadPart = try base64JSON(payload)
    let signingInput = "\(headerPart).\(payloadPart)"
    let signature = HashDeveloperTools.hmacData(
      Data(signingInput.utf8), key: Data(key.utf8), algorithm: algorithm)
    let signaturePart = EncodingDeveloperTools.encodeBase64(signature, variant: .url)
    return "\(signingInput).\(signaturePart)"
  }

  private static func base64JSON(_ value: Any) throws -> String {
    let data = try JSONSerialization.data(
      withJSONObject: value,
      options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
    return EncodingDeveloperTools.encodeBase64(data, variant: .url)
  }
}

public struct TimeInspection: Equatable, Sendable {
  public let date: Date
  public let unixSeconds: String
  public let unixMilliseconds: String
  public let iso8601: String

  public init(date: Date, unixSeconds: String, unixMilliseconds: String, iso8601: String) {
    self.date = date
    self.unixSeconds = unixSeconds
    self.unixMilliseconds = unixMilliseconds
    self.iso8601 = iso8601
  }
}

public enum TimeAndIDDeveloperTools {
  public static func inspect(_ input: String) throws -> TimeInspection {
    let date = try parseDate(input)
    return inspection(for: date)
  }

  public static func now() -> TimeInspection { inspection(for: .now) }

  public static func uuidV4() -> String { UUID().uuidString.lowercased() }

  public static func uuidV7(now: Date = .now) -> String {
    BiuID.uuidv7(now: now).uuidString.lowercased()
  }

  public static func ulid(now: Date = .now) -> String {
    let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    var timestamp = UInt64(max(0, now.timeIntervalSince1970 * 1000))
    var result = Array(repeating: Character("0"), count: 26)
    for index in stride(from: 9, through: 0, by: -1) {
      result[index] = alphabet[Int(timestamp & 31)]
      timestamp >>= 5
    }
    var generator = SystemRandomNumberGenerator()
    let random = (0..<10).map { _ in UInt8.random(in: 0...255, using: &generator) }
    for group in 0..<16 {
      var value = 0
      for bit in 0..<5 {
        let offset = group * 5 + bit
        let byte = random[offset / 8]
        value = (value << 1) | Int((byte >> (7 - offset % 8)) & 1)
      }
      result[10 + group] = alphabet[value]
    }
    return String(result)
  }

  private static func parseDate(_ input: String) throws -> Date {
    let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { throw DeveloperToolError.invalidTime("Input is empty.") }
    if let number = Double(value), number.isFinite {
      let seconds = abs(number) >= 10_000_000_000 ? number / 1000 : number
      guard abs(seconds) <= 253_402_300_799 else {
        throw DeveloperToolError.invalidTime("Timestamp is out of supported range.")
      }
      return Date(timeIntervalSince1970: seconds)
    }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: value) { return date }
    formatter.formatOptions = [.withInternetDateTime]
    if let date = formatter.date(from: value) { return date }
    throw DeveloperToolError.invalidTime("Use Unix seconds, milliseconds, or ISO 8601.")
  }

  private static func inspection(for date: Date) -> TimeInspection {
    let seconds = date.timeIntervalSince1970
    let milliseconds = seconds * 1000
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return TimeInspection(
      date: date,
      unixSeconds: formatNumber(seconds),
      unixMilliseconds: formatNumber(milliseconds),
      iso8601: formatter.string(from: date))
  }

  private static func formatNumber(_ value: Double) -> String {
    guard value.isFinite else { return "0" }
    if value.rounded() == value,
      value >= Double(Int64.min),
      value < Double(Int64.max)
    {
      return String(Int64(value))
    }
    return String(format: "%.3f", value)
  }
}

public struct URLQueryPair: Equatable, Sendable {
  public let name: String
  public let value: String?

  public init(name: String, value: String?) {
    self.name = name
    self.value = value
  }
}

public struct URLInspection: Equatable, Sendable {
  public let url: String
  public let scheme: String?
  public let user: String?
  public let host: String?
  public let port: Int?
  public let path: String
  public let query: String?
  public let fragment: String?
  public let queryItems: [URLQueryPair]

  public init(
    url: String, scheme: String?, user: String?, host: String?, port: Int?, path: String,
    query: String?, fragment: String?, queryItems: [URLQueryPair]
  ) {
    self.url = url
    self.scheme = scheme
    self.user = user
    self.host = host
    self.port = port
    self.path = path
    self.query = query
    self.fragment = fragment
    self.queryItems = queryItems
  }
}

public enum URLDeveloperTools {
  public static func inspect(_ input: String) throws -> URLInspection {
    guard let components = URLComponents(string: input), components.scheme != nil
    else {
      throw DeveloperToolError.invalidURL("The value could not be parsed.")
    }
    return URLInspection(
      url: input,
      scheme: components.scheme,
      user: components.user,
      host: components.host,
      port: components.port,
      path: components.path,
      query: components.query,
      fragment: components.fragment,
      queryItems: (components.queryItems ?? []).map { URLQueryPair(name: $0.name, value: $0.value) }
    )
  }
}
