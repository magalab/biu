import Foundation

enum WorkspaceSidebarTreeBuilder {
  static func collections(
    workspaceRoot: URL,
    collectionFolders: [URL],
    requests: [URL],
    collectionOrder: [String],
    requestOrder: [String],
    requestNames: [URL: String]
  ) -> [SidebarCollection] {
    let collectionsRoot = workspaceRoot.appendingPathComponent(
      "collections", isDirectory: true
    ).standardizedFileURL
    let rootComponents = collectionsRoot.pathComponents
    var folders = collectionFolders.map(\.standardizedFileURL)
    if requests.contains(where: {
      $0.deletingLastPathComponent().standardizedFileURL == collectionsRoot
    }) {
      folders.append(collectionsRoot)
    }
    for request in requests {
      var folder = request.deletingLastPathComponent().standardizedFileURL
      while folder.path.hasPrefix(collectionsRoot.path + "/") {
        folders.append(folder)
        folder = folder.deletingLastPathComponent()
      }
    }
    folders = Array(Set(folders))

    func relativeComponents(_ folder: URL) -> [String] {
      Array(folder.standardizedFileURL.pathComponents.dropFirst(rootComponents.count))
    }
    func relativeRequestPath(_ request: URL) -> String {
      request.standardizedFileURL.pathComponents.dropFirst(rootComponents.count)
        .joined(separator: "/")
    }
    func title(_ request: URL) -> String {
      requestNames[request] ?? request.deletingPathExtension().lastPathComponent
    }

    return folders.sorted { lhs, rhs in
      let left = relativeComponents(lhs)
      let right = relativeComponents(rhs)
      for index in 0..<min(left.count, right.count) where left[index] != right[index] {
        if index == 0 {
          let leftIndex = collectionOrder.firstIndex(of: left[index]) ?? Int.max
          let rightIndex = collectionOrder.firstIndex(of: right[index]) ?? Int.max
          if leftIndex != rightIndex { return leftIndex < rightIndex }
        }
        return left[index].localizedStandardCompare(right[index]) == .orderedAscending
      }
      return left.count < right.count
    }.map { folder in
      let components = relativeComponents(folder)
      return SidebarCollection(
        url: folder,
        requests: requests.filter {
          $0.deletingLastPathComponent().standardizedFileURL == folder
        }.sorted {
          let leftIndex = requestOrder.firstIndex(of: relativeRequestPath($0)) ?? Int.max
          let rightIndex = requestOrder.firstIndex(of: relativeRequestPath($1)) ?? Int.max
          if leftIndex != rightIndex { return leftIndex < rightIndex }
          return title($0).localizedStandardCompare(title($1)) == .orderedAscending
        },
        depth: max(0, components.count - 1),
        hasChildren: folders.contains {
          $0.deletingLastPathComponent().standardizedFileURL == folder
        })
    }
  }

  static func visibleRows(
    workspaceRoot: URL,
    collections: [SidebarCollection],
    expandedCollections: Set<URL>
  ) -> [SidebarVisibleRow] {
    let collectionsRoot = workspaceRoot.appendingPathComponent(
      "collections", isDirectory: true
    ).standardizedFileURL
    var rows: [SidebarVisibleRow] = []
    for collection in collections {
      var ancestor = collection.url.deletingLastPathComponent().standardizedFileURL
      var isVisible = true
      while collection.url != collectionsRoot, ancestor != collectionsRoot {
        if !expandedCollections.contains(ancestor) {
          isVisible = false
          break
        }
        ancestor = ancestor.deletingLastPathComponent()
      }
      guard isVisible else { continue }
      rows.append(.collection(collection))
      guard expandedCollections.contains(collection.url) else { continue }
      let indent = collection.depth + 2
      if collection.requests.isEmpty, !collection.hasChildren {
        rows.append(.emptyCollection(collection.url, indentLevel: indent))
      } else {
        rows.append(
          contentsOf: collection.requests.map {
            .request($0, parent: collection.url, indentLevel: indent)
          })
      }
    }
    return rows
  }
}
