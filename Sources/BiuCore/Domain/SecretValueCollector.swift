import Foundation

// NSLock protects the short-lived in-memory values; no collection is persisted or exposed to UI state.
public final class SecretValueCollector: @unchecked Sendable {
  private let lock = NSLock()
  private var collectedValues: [String] = []

  public init() {}

  public func lookup(
    _ name: String, using lookup: @escaping VariableResolver.SecretLookup
  ) -> String? {
    guard let value = lookup(name) else { return nil }
    guard !value.isEmpty else { return value }
    lock.lock()
    if !collectedValues.contains(value) { collectedValues.append(value) }
    lock.unlock()
    return value
  }

  public var values: [String] {
    lock.lock()
    defer { lock.unlock() }
    return collectedValues
  }
}
