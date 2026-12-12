import CryptoKit
import Foundation

public enum WorkspaceChange: Sendable, Equatable {
  case created(String)
  case modified(String)
  case deleted(String)
}

public actor WorkspaceFileWatcher {
  private struct Fingerprint: Sendable, Equatable {
    let size: Int
    let modifiedAt: Date?
    let digest: String
  }

  private let root: URL
  private var fingerprints: [String: Fingerprint] = [:]
  private var task: Task<Void, Never>?

  public init(root: URL) {
    self.root = root.standardizedFileURL
  }

  deinit {
    task?.cancel()
  }

  public func start(
    intervalNanoseconds: UInt64 = 500_000_000,
    onChange: @escaping @Sendable (WorkspaceChange) -> Void
  ) {
    task?.cancel()
    fingerprints = snapshot()
    task = Task { [weak self] in
      while !Task.isCancelled {
        guard let self else { return }
        let changes = await self.poll()
        for change in changes { onChange(change) }
        do {
          try await Task.sleep(nanoseconds: intervalNanoseconds)
        } catch { return }
      }
    }
  }

  public func stop() {
    task?.cancel()
    task = nil
  }

  public func markLocalWrite(at url: URL) {
    let standardized = url.standardizedFileURL
    guard let fingerprint = fingerprint(for: standardized) else { return }
    fingerprints[standardized.path] = fingerprint
  }

  /// Refreshes the complete baseline after a local mutation that may create,
  /// delete, move, or rewrite more than one workspace file.
  public func markLocalMutation() {
    fingerprints = snapshot()
  }

  func poll() -> [WorkspaceChange] {
    let current = snapshot()
    var changes: [WorkspaceChange] = []
    for key in current.keys.sorted() {
      if fingerprints[key] == nil {
        changes.append(.created(key))
      } else if fingerprints[key] != current[key] {
        changes.append(.modified(key))
      }
    }
    for key in fingerprints.keys.sorted() where current[key] == nil {
      changes.append(.deleted(key))
    }
    fingerprints = current
    return changes
  }

  private func snapshot() -> [String: Fingerprint] {
    var result: [String: Fingerprint] = [:]
    let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
    let enumerator = FileManager.default.enumerator(
      at: root,
      includingPropertiesForKeys: keys,
      options: [.skipsHiddenFiles, .skipsPackageDescendants])
    while let url = enumerator?.nextObject() as? URL {
      guard url.pathExtension == "toml" else { continue }
      let path = url.standardizedFileURL.path
      guard let values = try? url.resourceValues(forKeys: Set(keys)),
        values.isRegularFile == true,
        let size = values.fileSize
      else { continue }
      if let previous = fingerprints[path], previous.size == size,
        previous.modifiedAt == values.contentModificationDate
      {
        result[path] = previous
      } else if let data = try? Data(contentsOf: url) {
        result[path] = Fingerprint(
          size: size, modifiedAt: values.contentModificationDate, digest: Self.digest(data))
      }
    }
    return result
  }

  private func fingerprint(for url: URL) -> Fingerprint? {
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
    guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
      let size = values.fileSize, let data = try? Data(contentsOf: url)
    else { return nil }
    return Fingerprint(
      size: size, modifiedAt: values.contentModificationDate, digest: Self.digest(data))
  }

  private static func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}

public enum ConflictResolution: Sendable {
  case reload
  case compare
  case keepMine
}

public struct WorkspaceDocumentSession: Sendable {
  public let url: URL
  public private(set) var originalDiskContent: String
  public private(set) var draftContent: String
  public private(set) var hasExternalConflict = false

  public init(url: URL, content: String) {
    self.url = url
    originalDiskContent = content
    draftContent = content
  }

  public var isDirty: Bool { draftContent != originalDiskContent }

  public mutating func updateDraft(_ content: String) {
    draftContent = content
  }

  public mutating func observeDiskContent(_ content: String) {
    guard content != originalDiskContent else { return }
    hasExternalConflict = isDirty
    if !isDirty {
      originalDiskContent = content
      draftContent = content
    }
  }

  public mutating func resolve(_ resolution: ConflictResolution, diskContent: String) -> String? {
    switch resolution {
    case .reload:
      originalDiskContent = diskContent
      draftContent = diskContent
      hasExternalConflict = false
      return diskContent
    case .compare:
      return diskContent
    case .keepMine:
      originalDiskContent = diskContent
      hasExternalConflict = false
      return draftContent
    }
  }
}
