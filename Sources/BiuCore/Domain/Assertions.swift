import Foundation

public struct AssertionEvaluation: Identifiable, Sendable, Equatable {
  public let assertion: Assertion
  public let passed: Bool
  public let message: String

  public var id: UUID { assertion.id }

  public init(assertion: Assertion, passed: Bool, message: String) {
    self.assertion = assertion
    self.passed = passed
    self.message = message
  }

  public func redacted(using redactor: Redactor, secrets: [String] = []) -> AssertionEvaluation {
    AssertionEvaluation(
      assertion: assertion, passed: passed, message: redactor.redact(message, secrets: secrets))
  }
}

public struct AssertionEvaluator: Sendable {
  public init() {}

  public func evaluate(
    _ assertions: [Assertion], statusCode: Int, headers: [String: String], body: Data,
    bodyIsTruncated: Bool = false
  ) -> [AssertionEvaluation] {
    let json = try? JSONSerialization.jsonObject(with: body)
    return assertions.map { assertion in
      let actual: String?
      switch assertion.target.lowercased() {
      case "status": actual = String(statusCode)
      case "header":
        actual =
          headers.first(where: {
            $0.key.caseInsensitiveCompare(assertion.path ?? "") == .orderedSame
          })?.value
      case "json" where bodyIsTruncated:
        actual = nil
      case "json":
        actual = json.flatMap { value(at: assertion.path ?? "", in: $0) }.map(
          String.init(describing:))
      default: actual = nil
      }
      let passed: Bool
      switch assertion.operatorName.lowercased() {
      case "equals": passed = actual == assertion.value
      case "contains": passed = actual?.contains(assertion.value) == true
      case "exists": passed = actual != nil
      default: passed = false
      }
      let message: String
      if assertion.target.lowercased() == "json" && bodyIsTruncated && !passed {
        message = "response body is truncated; JSON assertion cannot pass"
      } else {
        message =
          passed
          ? "passed"
          : "expected \(assertion.operatorName) \(assertion.value), got \(actual ?? "<missing>")"
      }
      return AssertionEvaluation(assertion: assertion, passed: passed, message: message)
    }
  }

  private func value(at pointer: String, in root: Any) -> Any? {
    guard pointer.isEmpty || pointer == "/" || pointer.hasPrefix("/") else { return nil }
    if pointer.isEmpty { return root }
    return pointer.split(separator: "/", omittingEmptySubsequences: true).reduce(root) {
      current, component in
      guard let current else { return nil }
      let key = component.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(
        of: "~0", with: "~")
      if let dictionary = current as? [String: Any] { return dictionary[key] }
      if let array = current as? [Any], let index = Int(key), array.indices.contains(index) {
        return array[index]
      }
      return nil
    }
  }
}

public struct Redactor: Sendable {
  private static let sensitiveURLQueryNames: Set<String> = [
    "token", "key", "password", "secret", "api_key", "api-key", "access_token",
    "refresh_token",
  ]

  public init() {}

  public func redact(_ value: String, secrets: [String] = []) -> String {
    var result = value
    for secret in secrets where !secret.isEmpty {
      result = result.replacingOccurrences(of: secret, with: "<redacted>")
    }
    let pattern = #"\{\{secret:[^{}]+\}\}"#
    if let regex = try? NSRegularExpression(pattern: pattern) {
      let range = NSRange(result.startIndex..<result.endIndex, in: result)
      result = regex.stringByReplacingMatches(
        in: result, range: range, withTemplate: "<redacted>")
    }
    return result
  }

  /// Redacts a URL without replacing secrets in the raw string first. This keeps the
  /// result parseable when a secret is only a substring of a path or query value.
  public func redactURL(_ value: String, secrets: [String] = []) -> String {
    guard var components = URLComponents(string: value) else {
      return redact(value, secrets: secrets)
    }

    if let host = components.host {
      components.host = redactURLHost(host, secrets: secrets)
    }
    components.path = redactURLComponent(components.path, secrets: secrets)
    if let fragment = components.fragment {
      components.fragment = redactURLComponent(fragment, secrets: secrets)
    }
    if let user = components.user {
      components.user = redactURLComponent(user, secrets: secrets)
    }
    if components.password != nil {
      components.password = "<redacted>"
    }
    components.queryItems = components.queryItems?.map { item in
      let name = item.name.lowercased()
      let value =
        Self.sensitiveURLQueryNames.contains(name)
        ? "<redacted>"
        : item.value.map { redactURLComponent($0, secrets: secrets) }
      return URLQueryItem(name: item.name, value: value)
    }
    return components.string ?? redact(value, secrets: secrets)
  }

  private func redactURLComponent(_ value: String, secrets: [String]) -> String {
    let redacted = redact(value, secrets: secrets)
    let pattern = #"\{\{secret:[^{}]+\}\}"#
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return redacted }
    let range = NSRange(redacted.startIndex..<redacted.endIndex, in: redacted)
    return regex.stringByReplacingMatches(in: redacted, range: range, withTemplate: "<redacted>")
  }

  private func redactURLHost(_ value: String, secrets: [String]) -> String {
    redactURLComponent(value, secrets: secrets)
      .replacingOccurrences(of: "<redacted>", with: "redacted")
  }

  /// Redacts an opaque value that may contain credentials or other untrusted data.
  ///
  /// Values such as negotiated protocol names and peer-provided close reasons do not
  /// carry a reliable field name, so an unchanged value must not be exposed by default.
  public func redactOpaque(_ value: String?, secrets: [String] = []) -> String? {
    guard let value, !value.isEmpty else { return value }
    let redacted = redact(value, secrets: secrets)
    return redacted == value ? "<redacted>" : redacted
  }
}
