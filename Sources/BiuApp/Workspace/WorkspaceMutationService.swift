import BiuCore
import Foundation

struct CollectionMoveResult {
  let source: URL
  let destination: URL
  let target: URL
  let manifest: WorkspaceManifest

  func remap(_ url: URL) -> URL {
    let value = url.standardizedFileURL
    if value == source { return destination }
    guard value.path.hasPrefix(source.path + "/") else { return value }
    return destination.appendingPathComponent(String(value.path.dropFirst(source.path.count + 1)))
  }
}

struct RequestMoveResult {
  let source: URL
  let destination: URL
  let target: URL
  let manifest: WorkspaceManifest
}

struct WorkspaceMutationService {
  func moveCollection(
    path: String,
    to targetCollection: URL,
    workspaceRoot: URL,
    collectionFolders: [URL],
    manifest: WorkspaceManifest?
  ) throws -> CollectionMoveResult? {
    let source = URL(fileURLWithPath: path).standardizedFileURL
    let target = targetCollection.standardizedFileURL
    guard collectionFolders.contains(where: { $0.standardizedFileURL == source }),
      source.deletingLastPathComponent() != target
    else { return nil }
    let collectionsRoot = workspaceRoot.appendingPathComponent(
      "collections", isDirectory: true
    ).standardizedFileURL
    guard target == collectionsRoot || target.path.hasPrefix(collectionsRoot.path + "/")
    else { return nil }

    let store = WorkspaceStore()
    var updated = try manifest ?? store.loadManifest(from: workspaceRoot)
    let destination = try store.moveCollection(at: source, to: target)
    do {
      let rootCount = collectionsRoot.pathComponents.count
      let sourcePath = source.pathComponents.dropFirst(rootCount).joined(separator: "/")
      let destinationPath = destination.pathComponents.dropFirst(rootCount).joined(separator: "/")
      updated.requestOrder = updated.requestOrder.map { path in
        guard path.hasPrefix(sourcePath + "/") else { return path }
        return destinationPath + path.dropFirst(sourcePath.count)
      }
      if source.deletingLastPathComponent() == collectionsRoot {
        updated.collectionOrder.removeAll { $0 == source.lastPathComponent }
      }
      if destination.deletingLastPathComponent() == collectionsRoot,
        !updated.collectionOrder.contains(destination.lastPathComponent)
      {
        updated.collectionOrder.append(destination.lastPathComponent)
      }
      try store.writeManifest(updated, to: workspaceRoot)
    } catch {
      if destination != source {
        try? FileManager.default.moveItem(at: destination, to: source)
      }
      throw error
    }
    return CollectionMoveResult(
      source: source, destination: destination, target: target, manifest: updated)
  }

  func moveRequest(
    path: String,
    to targetCollection: URL,
    relativeTo targetRequest: URL?,
    insertAfter: Bool,
    workspaceRoot: URL,
    knownRequests: [URL],
    orderedRequests: [URL],
    manifest: WorkspaceManifest?
  ) throws -> RequestMoveResult? {
    let source = URL(fileURLWithPath: path).standardizedFileURL
    guard knownRequests.contains(where: { $0.standardizedFileURL == source }) else { return nil }
    if targetRequest?.standardizedFileURL == source { return nil }
    let collectionsRoot = workspaceRoot.appendingPathComponent(
      "collections", isDirectory: true
    ).standardizedFileURL
    let target = targetCollection.standardizedFileURL
    guard target == collectionsRoot || target.path.hasPrefix(collectionsRoot.path + "/")
    else { return nil }
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory),
      isDirectory.boolValue
    else { return nil }

    let store = WorkspaceStore()
    var updated = try manifest ?? store.loadManifest(from: workspaceRoot)
    var destination = source
    var didMove = false
    do {
      if source.deletingLastPathComponent() != target {
        destination = try store.moveRequest(at: source, to: target)
        didMove = true
      }
      var order = orderedRequests
      for request in knownRequests where !order.contains(request) { order.append(request) }
      order.removeAll { $0.standardizedFileURL == source }
      if let targetRequest,
        let index = order.firstIndex(where: {
          $0.standardizedFileURL == targetRequest.standardizedFileURL
        })
      {
        order.insert(destination, at: min(order.endIndex, index + (insertAfter ? 1 : 0)))
      } else if let index = order.lastIndex(where: {
        $0.deletingLastPathComponent().standardizedFileURL == target
      }) {
        order.insert(destination, at: order.index(after: index))
      } else {
        order.append(destination)
      }

      let rootCount = collectionsRoot.pathComponents.count
      updated.requestOrder = order.compactMap { request in
        let value = request.standardizedFileURL
        guard value.path.hasPrefix(collectionsRoot.path + "/") else { return nil }
        return value.pathComponents.dropFirst(rootCount).joined(separator: "/")
      }
      try store.writeManifest(updated, to: workspaceRoot)
    } catch {
      if didMove { try? FileManager.default.moveItem(at: destination, to: source) }
      throw error
    }
    return RequestMoveResult(
      source: source, destination: destination, target: target, manifest: updated)
  }
}
