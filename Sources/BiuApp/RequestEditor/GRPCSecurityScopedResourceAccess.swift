import BiuCore
import Foundation
import os

enum GRPCCertificateLoaderError: Error, LocalizedError, Sendable, Equatable {
  case workspaceRequired
  case missingFile
  case pathEscapesWorkspace(String)
  case unreadable
  case tooLarge
  case invalidPEM

  var errorDescription: String? {
    switch self {
    case .workspaceRequired:
      return String(localized: "A workspace is required for a relative gRPC CA certificate path")
    case .missingFile:
      return String(localized: "The selected gRPC CA certificate file does not exist")
    case .pathEscapesWorkspace(let path):
      return String(
        format: String(localized: "The gRPC CA certificate path escapes the workspace: %@"), path)
    case .unreadable:
      return String(localized: "The selected gRPC CA certificate file could not be read")
    case .tooLarge:
      return String(localized: "The gRPC CA certificate bundle is too large")
    case .invalidPEM:
      return String(localized: "The gRPC CA certificate must be a PEM certificate bundle")
    }
  }
}

struct GRPCCertificateLoader: Sendable {
  private static let maximumCertificateBytes = 5 * 1024 * 1024

  static func load(
    _ configuration: GRPCTLSConfiguration?, workspaceRoot: URL?
  ) throws -> Data? {
    guard let configuration else { return nil }
    // The editor uses an empty TLS shell while the user is choosing a certificate. It is not a
    // valid executable configuration, but schema loading can still use the system trust store.
    guard let path = configuration.caCertificatePath else { return nil }
    try configuration.validate()
    let url = try resolveURL(path, workspaceRoot: workspaceRoot)
    guard FileManager.default.fileExists(atPath: url.path) else {
      throw GRPCCertificateLoaderError.missingFile
    }
    if let fileSize = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
      fileSize > maximumCertificateBytes
    {
      throw GRPCCertificateLoaderError.tooLarge
    }
    guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
      throw GRPCCertificateLoaderError.unreadable
    }
    guard data.count <= maximumCertificateBytes else {
      throw GRPCCertificateLoaderError.tooLarge
    }
    guard let text = String(data: data, encoding: .utf8), isValidPEMCertificateBundle(text) else {
      throw GRPCCertificateLoaderError.invalidPEM
    }
    return data
  }

  private static func isValidPEMCertificateBundle(_ text: String) -> Bool {
    let lines = text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline })
      .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
    var index = 0
    var certificateCount = 0

    while index < lines.count {
      let line = lines[index]
      if line.isEmpty || line.hasPrefix("#") {
        index += 1
        continue
      }

      let beginPrefix = "-----BEGIN "
      let markerSuffix = "-----"
      guard line.hasPrefix(beginPrefix), line.hasSuffix(markerSuffix) else { return false }
      let label = String(line.dropFirst(beginPrefix.count).dropLast(markerSuffix.count))
      guard label == "CERTIFICATE" || label == "TRUSTED CERTIFICATE" else { return false }

      index += 1
      var payload = ""
      var foundEnd = false
      while index < lines.count {
        let bodyLine = lines[index]
        if bodyLine == "-----END \(label)-----" {
          foundEnd = true
          break
        }
        guard !bodyLine.isEmpty, !bodyLine.contains("-") else { return false }
        payload.append(bodyLine)
        index += 1
      }

      guard foundEnd, let decoded = Data(base64Encoded: payload), !decoded.isEmpty else {
        return false
      }
      certificateCount += 1
      index += 1
    }

    return certificateCount > 0
  }

  private static func resolveURL(_ path: String, workspaceRoot: URL?) throws -> URL {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix("/") {
      return URL(fileURLWithPath: trimmed).standardizedFileURL
    }
    guard let workspaceRoot else {
      throw GRPCCertificateLoaderError.workspaceRequired
    }
    let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
    let resolved = root.appendingPathComponent(trimmed).standardizedFileURL
      .resolvingSymlinksInPath()
    let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
    guard resolved.path == root.path || resolved.path.hasPrefix(rootPath) else {
      throw GRPCCertificateLoaderError.pathEscapesWorkspace(path)
    }
    return resolved
  }
}

@MainActor
final class GRPCSecurityScopedResourceAccess {
  // The original picker URL owns the security scope. The symlink-resolved path is only a stable
  // reconciliation key and must not be used to start or stop that scope.
  private let resources = OSAllocatedUnfairLock<[String: URL]>(initialState: [:])

  deinit {
    let urls = resources.withLock { state -> [URL] in
      let values = Array(state.values)
      state.removeAll()
      return values
    }
    for url in urls {
      url.stopAccessingSecurityScopedResource()
    }
  }

  @discardableResult
  func retain(_ urls: [URL]) -> [URL] {
    var failedURLs = [URL]()
    for url in urls {
      let accessURL = url.standardizedFileURL
      let resolvedPath = accessURL.resolvingSymlinksInPath().path
      let alreadyRetained = resources.withLock { $0[resolvedPath] != nil }
      guard !alreadyRetained else { continue }
      guard accessURL.startAccessingSecurityScopedResource() else {
        failedURLs.append(url)
        continue
      }
      resources.withLock { $0[resolvedPath] = accessURL }
    }
    return failedURLs
  }

  func reconcile(paths: [String]) {
    let retainedPaths = Set(
      paths.filter { $0.hasPrefix("/") }.map {
        URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path
      })
    let urlsToRelease = resources.withLock { state -> [URL] in
      let pathsToRelease = state.keys.filter { !retainedPaths.contains($0) }
      return pathsToRelease.compactMap { state.removeValue(forKey: $0) }
    }
    for url in urlsToRelease {
      url.stopAccessingSecurityScopedResource()
    }
  }

  func releaseAll() {
    let urls = resources.withLock { state -> [URL] in
      let values = Array(state.values)
      state.removeAll()
      return values
    }
    for url in urls {
      url.stopAccessingSecurityScopedResource()
    }
  }
}
