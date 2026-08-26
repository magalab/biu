import BiuCore
import SwiftUI

enum SidebarSelection: Hashable {
  case workspace(URL)
  case collection(URL)
  case request(URL)
  case environment(String)
}

enum SidebarDropTarget: Hashable {
  case collection(URL)
  case request(URL)
}

enum SidebarVisibleRow: Identifiable {
  case collection(SidebarCollection)
  case request(URL, parent: URL, indentLevel: Int)
  case emptyCollection(URL, indentLevel: Int)

  var id: String {
    switch self {
    case .collection(let collection): "collection:\(collection.url.path)"
    case .request(let request, let parent, _): "request:\(parent.path):\(request.path)"
    case .emptyCollection(let collection, _): "empty:\(collection.path)"
    }
  }
}

struct WorkspaceSidebarView: View {
  private enum SidebarListItem: Identifiable {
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

  let recentWorkspaces: [RecentWorkspace]
  let workspaceRoot: URL?
  let visibleRows: [SidebarVisibleRow]
  let allRows: [SidebarVisibleRow]
  let requestNames: [URL: String]
  let requestMethods: [URL: HTTPMethod]
  let requestProtocols: [URL: RequestProtocol]
  let selectedRequest: URL?
  let environmentNames: [String]
  let background: Color
  let accent: Color
  let treeIndent: CGFloat

  @Binding var environmentName: String
  @Binding var selection: SidebarSelection?
  @Binding var isWorkspaceExpanded: Bool
  @Binding var expandedCollections: Set<URL>
  @Binding var renameTarget: SidebarRenameTarget?
  @Binding var renameText: String
  let renameFocus: FocusState<SidebarFocus?>.Binding
  @Binding var hoveredRequest: URL?
  @Binding var dropTarget: SidebarDropTarget?
  @SwiftUI.Environment(\.colorScheme) private var colorScheme
  @State private var requestFilter = ""
  @State private var hoveredWorkspacePath: String?
  @State private var hoveredCollectionURL: URL?
  @State private var isEnvironmentHovered = false
  @State private var isEnvironmentMenuPresented = false
  @State private var hoveredEnvironmentName: String?

  let onOpenWorkspace: (URL) -> Void
  let onRemoveRecentWorkspace: (RecentWorkspace) -> Void
  let onCreateWorkspace: () -> Void
  let onOpenOtherWorkspace: () -> Void
  let onCreateEnvironment: () -> Void
  let onDeleteEnvironment: () -> Void
  let onCreateRequest: (URL?, RequestProtocol) -> Void
  let onPrepareNewCollection: (URL?) -> Void
  let onSelectRequest: (URL) -> Void
  let onBeginRename: (SidebarRenameTarget) -> Void
  let onFinishRename: () -> Void
  let onCancelRename: () -> Void
  let onDuplicateRequest: (URL) -> Void
  let onDeleteRequest: (URL) -> Void
  let onDeleteCollection: (URL) -> Void
  let onMoveItem: (String, URL) -> Bool
  let onMoveRequest: (String, URL, URL, Bool) -> Bool

  private var sidebarControlColor: Color {
    colorScheme == .dark ? .white : .black
  }

  var body: some View {
    VStack(spacing: 0) {
      sidebarTopBar
      List(selection: $selection) {
        if !workspaceListItems.isEmpty {
          Section("Workspaces") {
            ForEach(workspaceListItems) { item in
              sidebarListItem(item)
            }
          }
        }
      }
      .listStyle(.sidebar)
      .scrollContentBackground(.hidden)
      .background(background)
      .environment(\.defaultMinListRowHeight, 30)
      .focused(renameFocus, equals: .list)
      .onKeyPress(.return, action: handleRenameKey)
    }
    .background(background)
  }

  private var sidebarTopBar: some View {
    HStack(spacing: 8) {
      TextField("Filter", text: $requestFilter)
        .textFieldStyle(.roundedBorder)
        .controlSize(.large)
        .frame(maxWidth: .infinity)

      Menu {
        Button("Open Workspace…", action: onOpenOtherWorkspace)
        Button("New Workspace", action: onCreateWorkspace)
      } label: {
        Label("Workspace", systemImage: "folder")
      }
      .menuStyle(.borderedButton)
      .controlSize(.large)
      .tint(sidebarControlColor)
      .help("Workspace actions")
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 8)
  }

  private var workspaceListItems: [SidebarListItem] {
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

  @ViewBuilder
  private func sidebarListItem(_ item: SidebarListItem) -> some View {
    switch item {
    case .workspace(let recent):
      recentWorkspaceRow(recent)
    case .content(let row):
      visibleRow(row)
    case .environment:
      environmentRow
    case .emptyRequests:
      Text(emptyRequestsMessage)
        .font(.caption).foregroundStyle(.tertiary)
        .padding(.vertical, 4).padding(.leading, treeIndent * 2)
    case .emptyWorkspaces:
      Text("No matching workspaces")
        .font(.caption).foregroundStyle(.tertiary)
        .padding(.vertical, 4).padding(.leading, treeIndent)
    }
  }

  private func recentWorkspaceRow(_ recent: RecentWorkspace) -> some View {
    let isCurrent =
      URL(fileURLWithPath: recent.path).standardizedFileURL
      == workspaceRoot?.standardizedFileURL
    return ZStack(alignment: .trailing) {
      Button {
        if isCurrent {
          selection = .workspace(URL(fileURLWithPath: recent.path).standardizedFileURL)
          isWorkspaceExpanded.toggle()
        } else {
          onOpenWorkspace(URL(fileURLWithPath: recent.path))
        }
      } label: {
        HStack(spacing: 8) {
          Image(systemName: "folder").foregroundStyle(accent)
          Text(recent.name).lineLimit(1).foregroundStyle(.primary)
          Spacer(minLength: 4)
          if isCurrent {
            Image(systemName: "checkmark")
              .font(.caption.weight(.semibold)).foregroundStyle(accent)
          }
        }
      }
      .buttonStyle(.plain)
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())

      if isCurrent {
        workspaceActionsMenu
          .padding(.trailing, 2)
      }
    }
    .foregroundStyle(Color(nsColor: .labelColor))
    .contentShape(Rectangle())
    .background(
      RoundedRectangle(cornerRadius: 6, style: .continuous)
        .fill(Color.primary.opacity(hoveredWorkspacePath == recent.path ? hoverOpacity : 0))
    )
    .onHover { isHovered in
      hoveredWorkspacePath = isHovered ? recent.path : nil
    }
    .dropDestination(for: String.self) { paths, _ in
      guard let path = paths.first, let workspaceRoot, isCurrent else { return false }
      return onMoveItem(
        path, workspaceRoot.appendingPathComponent("collections", isDirectory: true))
    }
    .help(recent.path)
    .contextMenu {
      Button("Remove from Recent Workspaces") { onRemoveRecentWorkspace(recent) }
    }
    .tag(SidebarSelection.workspace(URL(fileURLWithPath: recent.path).standardizedFileURL))
  }

  private var workspaceActionsMenu: some View {
    Menu {
      RequestCreationActions(onCreate: { onCreateRequest(nil, $0) })
      Button("New Folder") { onPrepareNewCollection(nil) }
      Divider()
      Button("Open Other Workspace…", action: onOpenOtherWorkspace)
    } label: {
      Image(systemName: "plus")
        .symbolRenderingMode(.monochrome)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(sidebarControlColor)
        .frame(width: 24, height: 24)
        .contentShape(Rectangle())
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .tint(sidebarControlColor)
    .foregroundStyle(sidebarControlColor)
    .frame(width: 24, height: 24)
    .help("Workspace actions")
  }

  private var requestFilterQuery: String {
    requestFilter.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var isFiltering: Bool {
    !requestFilterQuery.isEmpty
  }

  private var filteredWorkspaces: [RecentWorkspace] {
    guard isFiltering else { return recentWorkspaces }
    return recentWorkspaces.filter { workspace in
      workspace.name.localizedCaseInsensitiveContains(requestFilterQuery)
        || (isCurrentWorkspace(workspace) && !filteredVisibleRows.isEmpty)
    }
  }

  private func isCurrentWorkspace(_ workspace: RecentWorkspace) -> Bool {
    URL(fileURLWithPath: workspace.path).standardizedFileURL
      == workspaceRoot?.standardizedFileURL
  }

  private var emptyRequestsMessage: LocalizedStringKey {
    requestFilterQuery.isEmpty ? "No request folders yet" : "No matching requests"
  }

  private var filteredVisibleRows: [SidebarVisibleRow] {
    guard isFiltering else { return visibleRows }

    let matchingParents = Set(
      allRows.compactMap { row -> URL? in
        guard case .request(let request, let parent, _) = row,
          requestTitle(for: request).localizedCaseInsensitiveContains(requestFilterQuery)
        else { return nil }
        return parent.standardizedFileURL
      })

    let matchingCollections = Set(
      allRows.compactMap { row -> URL? in
        guard case .collection(let collection) = row,
          collection.name.localizedCaseInsensitiveContains(requestFilterQuery)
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
          .localizedCaseInsensitiveContains(requestFilterQuery)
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

  @ViewBuilder
  private func visibleRow(_ row: SidebarVisibleRow) -> some View {
    switch row {
    case .collection(let collection):
      SidebarCollectionRow(
        collection: collection, treeIndent: treeIndent,
        isExpanded: isFiltering || expandedCollections.contains(collection.url),
        isSelected: selection == .collection(collection.url),
        isHovered: hoveredCollectionURL == collection.url,
        isRenaming: renameTarget == .collection(collection.url),
        renameText: $renameText, renameFocus: renameFocus, accent: accent,
        isDropTarget: dropTarget == .collection(collection.url),
        onToggle: {
          selection = .collection(collection.url)
          expandedCollections.formSymmetricDifference([collection.url])
        },
        onSubmitRename: onFinishRename, onCancelRename: onCancelRename,
        onBeginRename: { onBeginRename(.collection(collection.url)) },
        onNewFolder: { onPrepareNewCollection(collection.url) },
        onNewRequest: { onCreateRequest(collection.url, $0) },
        onDelete: { onDeleteCollection(collection.url) },
        onHover: { isHovered in
          hoveredCollectionURL = isHovered ? collection.url : nil
        },
        onDrop: { paths in
          guard let path = paths.first else { return false }
          return onMoveItem(path, collection.url)
        },
        onDropTargeted: { dropTarget = $0 ? .collection(collection.url) : nil }
      )
      .tag(SidebarSelection.collection(collection.url))

    case .request(let request, _, let indentLevel):
      SidebarRequestRow(
        request: request,
        title: requestNames[request] ?? request.deletingPathExtension().lastPathComponent,
        method: requestMethods[request] ?? .get,
        requestProtocol: requestProtocols[request] ?? .http,
        indent: treeIndent * CGFloat(indentLevel) + 4,
        isSelected: selectedRequest == request,
        isHovered: hoveredRequest == request,
        isRenaming: renameTarget == .request(request),
        renameText: $renameText, renameFocus: renameFocus, accent: accent,
        isDropTarget: dropTarget == .request(request),
        onSelect: {
          selection = .request(request)
          onSelectRequest(request)
        },
        onSubmitRename: onFinishRename, onCancelRename: onCancelRename,
        onBeginRename: { onBeginRename(.request(request)) },
        onDuplicate: { onDuplicateRequest(request) },
        onDelete: { onDeleteRequest(request) },
        onHover: { hoveredRequest = $0 ? request : nil },
        onDrop: { paths, location in
          guard let path = paths.first else { return false }
          return onMoveRequest(
            path, request.deletingLastPathComponent(), request, location.y > 14)
        },
        onDropTargeted: { dropTarget = $0 ? .request(request) : nil }
      )
      .tag(SidebarSelection.request(request))

    case .emptyCollection(_, let indentLevel):
      Text("No requests").font(.caption).foregroundStyle(.tertiary)
        .padding(.vertical, 4).padding(.leading, treeIndent * CGFloat(indentLevel))
    }
  }

  private var environmentRow: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 6) {
        Button {
          selection = .environment(environmentName)
        } label: {
          Label("Environment", systemImage: "globe")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        Spacer(minLength: 4)
        environmentActionsMenu
      }
      if environmentNames.isEmpty {
        Text("No environment selected")
          .font(.callout)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        environmentPicker
      }
    }
    .padding(.leading, treeIndent + 4)
    .padding(.trailing, 4)
    .padding(.vertical, 6)
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
    .background(
      RoundedRectangle(cornerRadius: 6, style: .continuous)
        .fill(Color.primary.opacity(isEnvironmentHovered ? hoverOpacity : 0))
    )
    .onHover { isEnvironmentHovered = $0 }
    .tag(SidebarSelection.environment(environmentName))
  }

  private var environmentPicker: some View {
    Button {
      isEnvironmentMenuPresented.toggle()
    } label: {
      HStack(spacing: 8) {
        Text(environmentName)
          .lineLimit(1)
        Spacer(minLength: 4)
        Image(systemName: "chevron.down")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
      }
      .font(.body.weight(.medium))
      .padding(.horizontal, 10)
      .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
      .background(environmentControlSurface)
      .overlay {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .stroke(Color.primary.opacity(0.14), lineWidth: 1)
      }
      .clipShape(.rect(cornerRadius: 7))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Environment")
    .accessibilityValue(environmentName)
    .popover(isPresented: $isEnvironmentMenuPresented, arrowEdge: .trailing) {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(environmentNames, id: \.self) { name in
          Button {
            environmentName = name
            isEnvironmentMenuPresented = false
          } label: {
            HStack(spacing: 8) {
              Text(name)
                .lineLimit(1)
              Spacer(minLength: 4)
              if environmentName == name {
                Image(systemName: "checkmark")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(accent)
              }
            }
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .background(
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(hoveredEnvironmentName == name ? 0.08 : 0)))
          }
          .buttonStyle(.plain)
          .onHover { isHovered in
            hoveredEnvironmentName = isHovered ? name : nil
          }
        }
      }
      .padding(8)
      .frame(width: 190)
    }
  }

  private var environmentActionsMenu: some View {
    Menu {
      Button {
        onCreateEnvironment()
      } label: {
        Label("New environment", systemImage: "plus")
      }
      if !environmentNames.isEmpty {
        Divider()
        Button(role: .destructive) {
          onDeleteEnvironment()
        } label: {
          Label("Delete environment", systemImage: "trash")
        }
      }
    } label: {
      Image(systemName: "ellipsis")
        .font(.system(size: 12, weight: .semibold))
        .frame(width: 24, height: 24)
        .contentShape(Rectangle())
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .tint(sidebarControlColor)
    .foregroundStyle(sidebarControlColor)
    .frame(width: 24, height: 24)
    .help("Environment actions")
  }

  private var environmentControlSurface: Color {
    colorScheme == .dark ? Color.white.opacity(0.13) : Color.white
  }

  private var hoverOpacity: Double {
    colorScheme == .dark ? 0.08 : 0.06
  }

  private func handleRenameKey() -> KeyPress.Result {
    guard renameTarget == nil else { return .ignored }
    switch selection {
    case .workspace: return .ignored
    case .collection(let url): onBeginRename(.collection(url))
    case .request(let url): onBeginRename(.request(url))
    case .environment: return .ignored
    case nil: return .ignored
    }
    return .handled
  }
}
