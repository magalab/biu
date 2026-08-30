import Foundation

@MainActor
final class GRPCSecurityScopedResourceAccess {
  private var resources: [String: URL] = [:]

  func retain(_ urls: [URL]) {
    for url in urls {
      let normalized = url.standardizedFileURL
      guard resources[normalized.path] == nil,
        normalized.startAccessingSecurityScopedResource()
      else { continue }
      resources[normalized.path] = normalized
    }
  }

  func reconcile(paths: [String]) {
    let retainedPaths = Set(
      paths.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
    let pathsToRelease = resources.keys.filter { !retainedPaths.contains($0) }
    for path in pathsToRelease {
      resources[path]?.stopAccessingSecurityScopedResource()
      resources.removeValue(forKey: path)
    }
  }

  func releaseAll() {
    for url in resources.values {
      url.stopAccessingSecurityScopedResource()
    }
    resources.removeAll()
  }
}
