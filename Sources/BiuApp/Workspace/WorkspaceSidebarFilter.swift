import BiuCore
import Foundation

enum SidebarListItem: Identifiable {
  case workspace(RecentWorkspace)
  case content(SidebarVisibleRow)
  case environment(String)
  case emptyRequests
  case emptyWorkspaces

  var id: String {
    switch self {
    case .workspace(let workspace): "workspace:\(workspace.id)"
    case .content(let row): "content:\(row.id)"
    case .environment(let path): "environment:\(path)"
    case .emptyRequests: "empty-requests"
    case .emptyWorkspaces: "empty-workspaces"
    }
  }
}

/// Builds the filtered workspace tree independently from its SwiftUI row rendering.
struct WorkspaceSidebarFilter {
  let recentWorkspaces: [RecentWorkspace]
  let workspaceRoot: URL?
  let visibleRows: [SidebarVisibleRow]
  let allRows: [SidebarVisibleRow]
  let requestNames: [URL: String]
  let query: String

  private var trimmedQuery: String {
    query.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var isFiltering: Bool {
    !trimmedQuery.isEmpty
  }

  func listItems(isWorkspaceExpanded: Bool) -> [SidebarListItem] {
    let workspaces = filteredWorkspaces
    guard !workspaces.isEmpty else {
      return isFiltering && !recentWorkspaces.isEmpty ? [.emptyWorkspaces] : []
    }

    var items: [SidebarListItem] = []
    for recent in workspaces {
      items.append(.workspace(recent))
      let isCurrent = isCurrentWorkspace(recent)
      let filteredRows = filteredVisibleRows
      let shouldExpand =
        isCurrent
        && (isWorkspaceExpanded || (isFiltering && !filteredRows.isEmpty))
      guard shouldExpand else { continue }
      if filteredRows.isEmpty {
        if !isFiltering { items.append(.emptyRequests) }
      } else {
        items.append(contentsOf: filteredRows.map(SidebarListItem.content))
      }
      if !isFiltering {
        items.append(.environment(recent.path))
      }
    }
    return items
  }

  private var filteredWorkspaces: [RecentWorkspace] {
    let workspaces = recentWorkspaces.sorted {
      let nameOrder = $0.name.localizedStandardCompare($1.name)
      if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
      return $0.path.localizedStandardCompare($1.path) == .orderedAscending
    }
    guard isFiltering else { return workspaces }
    return workspaces.filter { workspace in
      workspace.name.localizedCaseInsensitiveContains(trimmedQuery)
        || (isCurrentWorkspace(workspace) && !filteredVisibleRows.isEmpty)
    }
  }

  private func isCurrentWorkspace(_ workspace: RecentWorkspace) -> Bool {
    URL(fileURLWithPath: workspace.path).standardizedFileURL
      == workspaceRoot?.standardizedFileURL
  }

  private var filteredVisibleRows: [SidebarVisibleRow] {
    guard isFiltering else { return visibleRows }

    let matchingParents = Set(
      allRows.compactMap { row -> URL? in
        guard case .request(let request, let parent, _) = row,
          requestTitle(for: request).localizedCaseInsensitiveContains(trimmedQuery)
        else { return nil }
        return parent.standardizedFileURL
      })

    let matchingCollections = Set(
      allRows.compactMap { row -> URL? in
        guard case .collection(let collection) = row,
          collection.name.localizedCaseInsensitiveContains(trimmedQuery)
        else { return nil }
        return collection.url.standardizedFileURL
      })

    let matchingPaths = matchingParents.union(matchingCollections)
    guard !matchingPaths.isEmpty else { return [] }

    return allRows.compactMap { row in
      switch row {
      case .collection(let collection):
        let folder = collection.url.standardizedFileURL
        let isAncestorOfMatch = matchingPaths.contains { match in
          match == folder || match.path.hasPrefix(folder.path + "/")
        }
        let isInsideMatchingCollection = matchingCollections.contains { match in
          folder == match || folder.path.hasPrefix(match.path + "/")
        }
        return isAncestorOfMatch || isInsideMatchingCollection ? row : nil
      case .request(let request, let parent, _):
        let titleMatches = requestTitle(for: request)
          .localizedCaseInsensitiveContains(trimmedQuery)
        let isInsideMatchingCollection = matchingCollections.contains { match in
          parent.standardizedFileURL == match
            || parent.standardizedFileURL.path.hasPrefix(match.path + "/")
        }
        return titleMatches || isInsideMatchingCollection ? row : nil
      case .emptyCollection(let collection, _):
        return matchingCollections.contains(collection.standardizedFileURL) ? row : nil
      }
    }
  }

  private func requestTitle(for request: URL) -> String {
    requestNames[request] ?? request.deletingPathExtension().lastPathComponent
  }
}
