import BiuCore
import CryptoKit
import Foundation

/// A non-sensitive identity for one server-reflection schema request.
///
/// The key stores only a SHA-256 digest. Metadata values and certificate bytes are used to build
/// the digest but are never retained by the cache.
public struct GRPCSchemaCacheKey: Hashable, Sendable {
  fileprivate let digest: String

  public static func make(
    endpoint: URL,
    metadata: [GRPCMetadataField],
    customCACertificatePEM: Data?,
    maxResponseBytes: Int
  ) -> Self {
    var material = Data("biu-grpc-reflection-v1".utf8)
    append(endpoint.absoluteString, to: &material)
    append(String(max(0, maxResponseBytes)), to: &material)

    let enabledMetadata = metadata.filter { $0.enabled }.sorted { lhs, rhs in
      let lhsName = lhs.name.lowercased()
      let rhsName = rhs.name.lowercased()
      if lhsName != rhsName { return lhsName < rhsName }
      if lhs.isBinary != rhs.isBinary { return !lhs.isBinary }
      return lhs.value < rhs.value
    }
    for field in enabledMetadata {
      append(field.name.lowercased(), to: &material)
      append(field.isBinary ? "binary" : "text", to: &material)
      append(field.value, to: &material)
    }
    if let customCACertificatePEM {
      material.append(customCACertificatePEM)
    }

    let digest = SHA256.hash(data: material).map { String(format: "%02x", $0) }.joined()
    return Self(digest: digest)
  }

  private static func append(_ value: String, to data: inout Data) {
    let valueData = Data(value.utf8)
    var length = UInt64(valueData.count).bigEndian
    withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
    data.append(valueData)
  }
}

/// A bounded in-memory cache for server-reflection descriptor sets.
///
/// Cached data is deliberately limited to serialized descriptors. It is never persisted and the
/// cache key contains only a digest of the endpoint, enabled metadata, CA bytes, and response
/// limit. Callers should use reload when the user explicitly asks for a fresh reflection.
public actor GRPCSchemaCache {
  public static let shared = GRPCSchemaCache()

  private let maxEntries: Int
  private let maxBytes: Int
  private var entries: [GRPCSchemaCacheKey: Data] = [:]
  private var mostRecentlyUsed: [GRPCSchemaCacheKey] = []
  private var totalBytes = 0

  public init(maxEntries: Int = 4, maxBytes: Int = 64 * 1024 * 1024) {
    precondition(maxEntries > 0)
    precondition(maxBytes > 0)
    self.maxEntries = maxEntries
    self.maxBytes = maxBytes
  }

  public var entryCount: Int { entries.count }

  public func data(for key: GRPCSchemaCacheKey) -> Data? {
    guard let data = entries[key] else { return nil }
    markRecentlyUsed(key)
    return data
  }

  public func insert(_ data: Data, for key: GRPCSchemaCacheKey) {
    guard data.count <= maxBytes else { return }

    if let previous = entries.updateValue(data, forKey: key) {
      totalBytes -= previous.count
    }
    totalBytes += data.count
    markRecentlyUsed(key)
    trimToLimits()
  }

  public func remove(_ key: GRPCSchemaCacheKey) {
    guard let data = entries.removeValue(forKey: key) else { return }
    totalBytes -= data.count
    mostRecentlyUsed.removeAll { $0 == key }
  }

  public func removeAll() {
    entries.removeAll(keepingCapacity: true)
    mostRecentlyUsed.removeAll(keepingCapacity: true)
    totalBytes = 0
  }

  private func markRecentlyUsed(_ key: GRPCSchemaCacheKey) {
    mostRecentlyUsed.removeAll { $0 == key }
    mostRecentlyUsed.append(key)
  }

  private func trimToLimits() {
    repairLRUIndex()
    while entries.count > maxEntries || totalBytes > maxBytes {
      guard let leastRecentlyUsed = mostRecentlyUsed.first else { return }
      mostRecentlyUsed.removeFirst()
      guard let data = entries.removeValue(forKey: leastRecentlyUsed) else { continue }
      totalBytes -= data.count
    }
  }

  private func repairLRUIndex() {
    mostRecentlyUsed.removeAll { entries[$0] == nil }
    let indexedKeys = Set(mostRecentlyUsed)
    mostRecentlyUsed.append(contentsOf: entries.keys.filter { !indexedKeys.contains($0) })
    totalBytes = entries.values.reduce(into: 0) { $0 += $1.count }
  }
}

public enum GRPCSchemaCachePolicy: Sendable, Equatable {
  case useCache
  case reload
}
