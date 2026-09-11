import CryptoKit
import Foundation

/// Polls the local files that contribute to a gRPC schema.
///
/// WorkspaceFileWatcher intentionally watches workspace TOML files only. A gRPC request may
/// reference proto files outside the workspace, so schema sources need their own small watcher.
/// The watcher stores metadata and a digest for each observed file, and never reads schema
/// contents on the main actor.
public actor GRPCSchemaFileWatcher {
  private enum EntryKind: Sendable, Equatable {
    case missing
    case directory
    case file
  }

  private struct Fingerprint: Sendable, Equatable {
    let kind: EntryKind
    let size: Int?
    let modifiedAt: Date?
    let fileIdentifier: String?
    let digest: String
  }

  private let roots: [URL]
  private var fingerprints: [String: Fingerprint]
  private var hasBaseline = false
  private var lastFullDigestAt: Date?
  private static let fullDigestAuditInterval: TimeInterval = 30

  public init(input: GRPCSchemaInput) {
    switch input {
    case .localProto(let files, let importPaths):
      // SwiftProtoParser also resolves imports relative to a selected file. Watch that
      // containing directory so a sibling import is refreshed even when the user did not add
      // the directory separately as an import path.
      let selectedFileDirectories =
        files
        .filter { !$0.hasDirectoryPath }
        .map { $0.deletingLastPathComponent() }
      let roots = Self.uniqueURLs(files + selectedFileDirectories + importPaths)
      self.roots = roots
      self.fingerprints = [:]
      self.lastFullDigestAt = nil
    case .serverReflection:
      self.roots = []
      self.fingerprints = [:]
      self.lastFullDigestAt = nil
    }
  }

  /// Returns true once when a selected proto, import directory, or proto below an import
  /// directory changes. The new state becomes the next comparison baseline.
  public func poll() -> Bool {
    // Metadata catches normal edits cheaply. Keep a periodic full digest audit so a filesystem
    // that reports the same size and timestamp for two writes still eventually gets detected.
    let now = Date()
    let shouldHashAll =
      lastFullDigestAt.map {
        now.timeIntervalSince($0) >= Self.fullDigestAuditInterval
      } ?? true
    if shouldHashAll {
      lastFullDigestAt = now
    }
    let current = Self.snapshot(
      roots: roots, previous: fingerprints, hashAll: shouldHashAll)
    defer { fingerprints = current }
    guard !hasBaseline else {
      return current != fingerprints
    }
    hasBaseline = true
    return false
  }

  private static func uniqueURLs(_ urls: [URL]) -> [URL] {
    var seen = Set<String>()
    return
      urls
      .map(\.standardizedFileURL)
      .filter { seen.insert($0.path).inserted }
  }

  private static func snapshot(
    roots: [URL], previous: [String: Fingerprint], hashAll: Bool
  ) -> [String: Fingerprint] {
    var result: [String: Fingerprint] = [:]
    let resourceKeys: [URLResourceKey] = [
      .isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey,
      .fileResourceIdentifierKey,
    ]
    let resourceKeySet = Set(resourceKeys)

    for root in roots {
      let rootPath = root.path
      guard let values = try? root.resourceValues(forKeys: resourceKeySet) else {
        result[rootPath] = Fingerprint(
          kind: .missing, size: nil, modifiedAt: nil, fileIdentifier: nil, digest: "")
        continue
      }

      if values.isDirectory == true {
        result[rootPath] = Fingerprint(
          kind: .directory,
          size: nil,
          modifiedAt: values.contentModificationDate,
          fileIdentifier: Self.fileIdentifier(from: values),
          digest: "")
        let enumerator = FileManager.default.enumerator(
          at: root,
          includingPropertiesForKeys: resourceKeys,
          options: [.skipsHiddenFiles, .skipsPackageDescendants])
        while let url = enumerator?.nextObject() as? URL {
          guard url.pathExtension.lowercased() == "proto" else { continue }
          addFile(
            url, to: &result, resourceKeys: resourceKeySet, previous: previous, hashAll: hashAll)
        }
      } else if values.isRegularFile == true {
        addFile(
          root, to: &result, resourceKeys: resourceKeySet, previous: previous, hashAll: hashAll)
      } else {
        result[rootPath] = Fingerprint(
          kind: .missing, size: nil, modifiedAt: nil, fileIdentifier: nil, digest: "")
      }
    }
    return result
  }

  private static func addFile(
    _ url: URL,
    to result: inout [String: Fingerprint],
    resourceKeys: Set<URLResourceKey>,
    previous: [String: Fingerprint],
    hashAll: Bool
  ) {
    let normalized = url.standardizedFileURL
    let path = normalized.path
    guard let values = try? normalized.resourceValues(forKeys: resourceKeys),
      values.isRegularFile == true,
      let size = values.fileSize
    else {
      result[path] = Fingerprint(
        kind: .missing, size: nil, modifiedAt: nil, fileIdentifier: nil, digest: "")
      return
    }

    let modifiedAt = values.contentModificationDate
    let fileIdentifier = Self.fileIdentifier(from: values)
    if !hashAll,
      let old = previous[path], old.kind == .file, old.size == size,
      old.modifiedAt == modifiedAt, old.fileIdentifier == fileIdentifier
    {
      result[path] = old
      return
    }

    guard let data = try? Data(contentsOf: normalized, options: .mappedIfSafe) else {
      result[path] = Fingerprint(
        kind: .file, size: size, modifiedAt: modifiedAt, fileIdentifier: fileIdentifier, digest: "")
      return
    }
    result[path] = Fingerprint(
      kind: .file,
      size: size,
      modifiedAt: modifiedAt,
      fileIdentifier: fileIdentifier,
      digest: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
  }

  private static func fileIdentifier(from values: URLResourceValues) -> String? {
    values.fileResourceIdentifier.map { String(describing: $0) }
  }
}
