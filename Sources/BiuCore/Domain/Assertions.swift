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
  public init() {}

  public func redact(_ value: String, secrets: [String] = []) -> String {
    var result = value
    for secret in secrets where !secret.isEmpty {
      result = result.replacingOccurrences(of: secret, with: "<redacted>")
    }
    return result
  }
}
