import BiuCore
import Foundation
import Observation

private struct WorkspaceIndex {
  let requests: [URL]
  let collectionFolders: [URL]
  let requestNames: [URL: String]
  let requestMethods: [URL: HTTPMethod]
  let requestProtocols: [URL: RequestProtocol]
}

@MainActor
@Observable
final class WorkspaceCoordinator {
  var workspaceRoot: URL?
  var manifest: WorkspaceManifest?
  var environmentNames: [String] = []
  var recentWorkspaces: [RecentWorkspace]
  var proxyConfiguration: HTTPProxyConfiguration?
  var requests: [URL] = []
  var collectionFolders: [URL] = []
  var requestNames: [URL: String] = [:]
  var requestMethods: [URL: HTTPMethod] = [:]
  var requestProtocols: [URL: RequestProtocol] = [:]

  @ObservationIgnored private var watcher: WorkspaceFileWatcher?

  init() {
    recentWorkspaces = RecentWorkspaceStore().load()
  }

  func open(at url: URL) throws {
    let store = WorkspaceStore()
    let loadedManifest = try store.loadManifest(from: url)
    let settings = try store.loadSettings(from: url)

    let loadedEnvironmentNames = try loadEnvironmentNames(in: url)
    let loadedIndex = try loadWorkspaceIndex(in: url)
    let database = try LocalDatabase(path: url.appendingPathComponent(".biu/local.sqlite"))
    _ = try database.purgeRuns(olderThan: Date(timeIntervalSinceNow: -30 * 86_400))
    let newWatcher = WorkspaceFileWatcher(root: url)
    try RecentWorkspaceStore().record(root: url, name: loadedManifest.name)

    stopWatching()
    workspaceRoot = url
    manifest = loadedManifest
    if let host = settings.proxyHost, let port = settings.proxyPort {
      proxyConfiguration = HTTPProxyConfiguration(host: host, port: port)
    } else {
      proxyConfiguration = nil
    }
    environmentNames = loadedEnvironmentNames
    requests = loadedIndex.requests
    collectionFolders = loadedIndex.collectionFolders
    requestNames = loadedIndex.requestNames
    requestMethods = loadedIndex.requestMethods
    requestProtocols = loadedIndex.requestProtocols
    watcher = newWatcher
    recentWorkspaces = RecentWorkspaceStore().load()
  }

  func startWatching(onChange: @escaping @Sendable (WorkspaceChange) -> Void) {
    guard let watcher else { return }
    Task { await watcher.start(onChange: onChange) }
  }

  func stopWatching() {
    guard let watcher else { return }
    self.watcher = nil
    Task { await watcher.stop() }
  }

  func markLocalWrite(at url: URL) {
    guard let watcher else { return }
    Task { await watcher.markLocalWrite(at: url) }
  }

  func markLocalMutation() {
    guard let watcher else { return }
    Task { await watcher.markLocalMutation() }
  }

  func close() {
    stopWatching()
    workspaceRoot = nil
    manifest = nil
    environmentNames = []
    proxyConfiguration = nil
    requests = []
    collectionFolders = []
    requestNames = [:]
    requestMethods = [:]
    requestProtocols = [:]
  }

  func reloadEnvironmentNames(in root: URL) throws {
    environmentNames = try loadEnvironmentNames(in: root)
  }

  private func loadEnvironmentNames(in root: URL) throws -> [String] {
    let directory = root.appendingPathComponent("environments", isDirectory: true)
    guard FileManager.default.fileExists(atPath: directory.path) else {
      return []
    }
    return try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
    )
    .filter { $0.pathExtension == "toml" }
    .map { $0.deletingPathExtension().lastPathComponent }
    .sorted()
  }

  func environmentURL(named name: String, in root: URL) -> URL {
    root.appendingPathComponent("environments", isDirectory: true)
      .appendingPathComponent("\(name).toml")
  }

  func reloadWorkspaceIndex(in root: URL) throws {
    let index = try loadWorkspaceIndex(in: root)
    requests = index.requests
    collectionFolders = index.collectionFolders
    requestNames = index.requestNames
    requestMethods = index.requestMethods
    requestProtocols = index.requestProtocols
  }

  private func loadWorkspaceIndex(in root: URL) throws -> WorkspaceIndex {
    let store = WorkspaceStore()
    let indexedRequests = try store.requestFiles(in: root)
    let collectionFolders = try store.collectionFolders(in: root)
    var names: [URL: String] = [:]
    var methods: [URL: HTTPMethod] = [:]
    var protocols: [URL: RequestProtocol] = [:]
    for url in indexedRequests {
      guard let request = try? store.loadRequest(from: url) else { continue }
      names[url] = request.name
      methods[url] = request.method
      if let requestProtocol = request.requestProtocol {
        protocols[url] = requestProtocol
      }
    }
    return WorkspaceIndex(
      requests: indexedRequests,
      collectionFolders: collectionFolders,
      requestNames: names,
      requestMethods: methods,
      requestProtocols: protocols)
  }

  func createWorkspace(at url: URL, name: String) throws {
    _ = try WorkspaceStore().createWorkspace(at: url, name: name)
  }

  func createEnvironment(named name: String) throws {
    guard let workspaceRoot else {
      throw BiuError.storage("Open a workspace before creating an environment")
    }
    _ = try WorkspaceStore().createEnvironment(in: workspaceRoot, name: name)
    markLocalMutation()
    try reloadEnvironmentNames(in: workspaceRoot)
  }

  func deleteEnvironment(named name: String) throws {
    guard let workspaceRoot else {
      throw BiuError.storage("Open a workspace before deleting an environment")
    }
    let store = WorkspaceStore()
    try store.deleteEnvironment(in: workspaceRoot, name: name)

    if manifest?.defaultEnvironment == name, var updatedManifest = manifest {
      updatedManifest.defaultEnvironment = nil
      try store.writeManifest(updatedManifest, to: workspaceRoot)
      manifest = updatedManifest
    }
    markLocalMutation()
    try reloadEnvironmentNames(in: workspaceRoot)
  }

  func saveEnvironment(named name: String, values: [String: String]) throws {
    guard let workspaceRoot else {
      throw BiuError.storage("Open a workspace before saving an environment")
    }
    let environment = Environment(name: name, values: values)
    try WorkspaceStore().writeEnvironment(
      environment, to: environmentURL(named: name, in: workspaceRoot))
    markLocalMutation()
  }

  func createRequest(
    in collection: URL?, requestProtocol: RequestProtocol, defaultUserAgent: String
  ) throws -> URL {
    guard let workspaceRoot else {
      throw BiuError.storage("Open a workspace before creating a request")
    }
    let destination = try WorkspaceStore().createRequest(
      in: workspaceRoot, collection: collection,
      name: requestProtocol == .sse
        ? "New SSE Stream"
        : requestProtocol == .websocket
          ? "New WebSocket"
          : requestProtocol == .mqtt
            ? "New MQTT Client"
            : requestProtocol == .graphql ? "New GraphQL Request" : "New Request",
      url: requestProtocol == .websocket
        ? "wss://example.com"
        : requestProtocol == .mqtt
          ? "mqtt://localhost:1883"
          : requestProtocol == .graphql ? "https://example.com/graphql" : "https://example.com",
      defaultUserAgent: defaultUserAgent, requestProtocol: requestProtocol)
    markLocalMutation()
    try reloadWorkspaceIndex(in: workspaceRoot)
    return destination
  }

  func importRequest(_ request: RequestDocument, in collection: URL? = nil) throws -> URL {
    guard let workspaceRoot else {
      throw BiuError.storage("Open a workspace before importing a request")
    }
    let destination = try WorkspaceStore().createRequest(
      in: workspaceRoot, collection: collection, document: request)
    markLocalMutation()
    try reloadWorkspaceIndex(in: workspaceRoot)
    return destination
  }

  func createCollection(named name: String, parent: URL?) throws -> URL {
    guard let workspaceRoot else {
      throw BiuError.storage("Open a workspace before creating a folder")
    }
    let folder = try WorkspaceStore().createCollection(
      in: workspaceRoot, name: name, parent: parent)
    markLocalMutation()
    try reloadWorkspaceIndex(in: workspaceRoot)
    return folder
  }

  func duplicateRequest(at url: URL) throws -> URL {
    guard let workspaceRoot else {
      throw BiuError.storage("Open a workspace before duplicating a request")
    }
    let destination = try WorkspaceStore().duplicateRequest(at: url)
    markLocalMutation()
    try reloadWorkspaceIndex(in: workspaceRoot)
    return destination
  }

  func moveCollection(
    path: String, to targetCollection: URL, collectionFolders: [URL]
  ) throws -> CollectionMoveResult? {
    guard let workspaceRoot else { return nil }
    guard
      let result = try WorkspaceMutationService().moveCollection(
        path: path, to: targetCollection, workspaceRoot: workspaceRoot,
        collectionFolders: collectionFolders, manifest: manifest)
    else { return nil }
    manifest = result.manifest
    markLocalMutation()
    try reloadWorkspaceIndex(in: workspaceRoot)
    return result
  }

  func moveRequest(
    path: String,
    to targetCollection: URL,
    relativeTo targetRequest: URL?,
    insertAfter: Bool,
    orderedRequests: [URL]
  ) throws -> RequestMoveResult? {
    guard let workspaceRoot else { return nil }
    guard
      let result = try WorkspaceMutationService().moveRequest(
        path: path, to: targetCollection, relativeTo: targetRequest,
        insertAfter: insertAfter, workspaceRoot: workspaceRoot, knownRequests: requests,
        orderedRequests: orderedRequests, manifest: manifest)
    else { return nil }
    manifest = result.manifest
    markLocalMutation()
    try reloadWorkspaceIndex(in: workspaceRoot)
    return result
  }

  func deleteRequest(at request: URL) throws {
    guard let workspaceRoot else {
      throw BiuError.storage("Open a workspace before deleting a request")
    }
    let store = WorkspaceStore()
    var updatedManifest = try manifest ?? store.loadManifest(from: workspaceRoot)
    let relativePath = requestRelativePath(request, workspaceRoot: workspaceRoot)
    if let relativePath { updatedManifest.requestOrder.removeAll { $0 == relativePath } }

    let fileManager = FileManager.default
    let backup = workspaceRoot.appendingPathComponent(".biu")
      .appendingPathComponent(".request-delete-\(UUID().uuidString).toml")
    try fileManager.createDirectory(
      at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fileManager.copyItem(at: request, to: backup)
    do {
      try fileManager.removeItem(at: request)
      if relativePath != nil {
        try store.writeManifest(updatedManifest, to: workspaceRoot)
      }
    } catch {
      if !fileManager.fileExists(atPath: request.path) {
        try? fileManager.copyItem(at: backup, to: request)
      }
      try? fileManager.removeItem(at: backup)
      throw error
    }
    try? fileManager.removeItem(at: backup)
    manifest = updatedManifest
    markLocalMutation()
    try reloadWorkspaceIndex(in: workspaceRoot)
  }

  func deleteCollection(at collection: URL) throws {
    guard let workspaceRoot else {
      throw BiuError.storage("Open a workspace before deleting a folder")
    }
    let store = WorkspaceStore()
    let previousManifest = try manifest ?? store.loadManifest(from: workspaceRoot)
    var updatedManifest = previousManifest
    if let relativePath = collectionRelativePath(collection, workspaceRoot: workspaceRoot) {
      updatedManifest.requestOrder.removeAll {
        $0 == relativePath || $0.hasPrefix(relativePath + "/")
      }
      if collection.deletingLastPathComponent().standardizedFileURL
        == workspaceRoot.appendingPathComponent("collections").standardizedFileURL
      {
        updatedManifest.collectionOrder.removeAll { $0 == collection.lastPathComponent }
      }
    }
    let manifestChanged = updatedManifest != previousManifest
    if manifestChanged { try store.writeManifest(updatedManifest, to: workspaceRoot) }
    do {
      try store.deleteCollection(at: collection)
    } catch {
      if manifestChanged { try? store.writeManifest(previousManifest, to: workspaceRoot) }
      throw error
    }
    manifest = updatedManifest
    markLocalMutation()
    try reloadWorkspaceIndex(in: workspaceRoot)
  }

  func renameCollection(at url: URL, to name: String) throws -> URL {
    guard let workspaceRoot else {
      throw BiuError.storage("Open a workspace before renaming a folder")
    }
    let store = WorkspaceStore()
    let previousManifest = try manifest ?? store.loadManifest(from: workspaceRoot)
    let destination = try store.renameCollection(at: url, to: name)
    var updatedManifest = previousManifest
    do {
      if let sourcePath = collectionRelativePath(url, workspaceRoot: workspaceRoot),
        let destinationPath = collectionRelativePath(destination, workspaceRoot: workspaceRoot)
      {
        updatedManifest.requestOrder = updatedManifest.requestOrder.map { path in
          guard path.hasPrefix(sourcePath + "/") else { return path }
          return destinationPath + path.dropFirst(sourcePath.count)
        }
        let collectionsRoot = workspaceRoot.appendingPathComponent("collections")
          .standardizedFileURL
        if url.deletingLastPathComponent().standardizedFileURL == collectionsRoot,
          let index = updatedManifest.collectionOrder.firstIndex(of: url.lastPathComponent)
        {
          updatedManifest.collectionOrder[index] = destination.lastPathComponent
        }
        try store.writeManifest(updatedManifest, to: workspaceRoot)
      }
    } catch {
      if destination != url { try? FileManager.default.moveItem(at: destination, to: url) }
      throw error
    }
    manifest = updatedManifest
    markLocalMutation()
    try reloadWorkspaceIndex(in: workspaceRoot)
    return destination
  }

  func renameRequest(
    at oldURL: URL, to requestedName: String, document: RequestDocument
  ) throws -> URL {
    guard let workspaceRoot else {
      throw BiuError.storage("Open a workspace before renaming a request")
    }
    let newName = requestedName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !newName.isEmpty else {
      throw BiuError.validation("Request name cannot be empty")
    }
    let baseName = requestFileBaseName(newName)
    var destination = oldURL.deletingLastPathComponent()
      .appendingPathComponent("\(baseName).toml")
    var suffix = 2
    while destination != oldURL && FileManager.default.fileExists(atPath: destination.path) {
      destination = oldURL.deletingLastPathComponent()
        .appendingPathComponent("\(baseName)-\(suffix).toml")
      suffix += 1
    }

    var updatedDocument = document
    updatedDocument.name = newName
    let store = WorkspaceStore()
    var updatedManifest = try manifest ?? store.loadManifest(from: workspaceRoot)
    let oldPath = requestRelativePath(oldURL, workspaceRoot: workspaceRoot)
    let newPath = requestRelativePath(destination, workspaceRoot: workspaceRoot)
    if let oldPath, let newPath {
      updatedManifest.requestOrder = updatedManifest.requestOrder.map { path in
        path == oldPath ? newPath : path
      }
    }
    try store.writeRequest(updatedDocument, to: destination)
    var sourceRemoved = false
    do {
      if destination != oldURL {
        try FileManager.default.removeItem(at: oldURL)
        sourceRemoved = true
      }
      if oldPath != nil, newPath != nil {
        try store.writeManifest(updatedManifest, to: workspaceRoot)
      }
    } catch {
      if destination != oldURL {
        try? FileManager.default.removeItem(at: destination)
        if sourceRemoved && !FileManager.default.fileExists(atPath: oldURL.path) {
          try? store.writeRequest(document, to: oldURL)
        }
      }
      throw error
    }
    manifest = updatedManifest
    markLocalMutation()
    try reloadWorkspaceIndex(in: workspaceRoot)
    return destination
  }

  private func collectionRelativePath(_ url: URL, workspaceRoot: URL) -> String? {
    let root = workspaceRoot.appendingPathComponent("collections", isDirectory: true)
      .standardizedFileURL
    let value = url.standardizedFileURL
    guard value.path.hasPrefix(root.path + "/") else { return nil }
    return String(value.path.dropFirst(root.path.count + 1))
  }

  private func requestRelativePath(_ url: URL, workspaceRoot: URL) -> String? {
    guard
      let relative = collectionRelativePath(
        url.deletingLastPathComponent(), workspaceRoot: workspaceRoot)
    else { return nil }
    return relative + "/" + url.lastPathComponent
  }

  private func requestFileBaseName(_ value: String) -> String {
    let invalid = CharacterSet(charactersIn: "/\\:?*|<>\n\r\t")
    let sanitized = value
      .unicodeScalars
      .map { invalid.contains($0) ? "-" : String($0) }
      .joined()
      .split(whereSeparator: { $0 == " " || $0 == "-" })
      .joined(separator: "-")
      .trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
    return sanitized.isEmpty ? "request" : sanitized
  }
}
