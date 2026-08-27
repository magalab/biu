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

  private var hoverOpacity: Double {
    colorScheme == .dark ? 0.08 : 0.06
  }

  private var isFiltering: Bool {
    !requestFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
    WorkspaceSidebarFilter(
      recentWorkspaces: recentWorkspaces,
      workspaceRoot: workspaceRoot,
      visibleRows: visibleRows,
      allRows: allRows,
      requestNames: requestNames,
      query: requestFilter
    )
    .listItems(isWorkspaceExpanded: isWorkspaceExpanded)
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

  private var emptyRequestsMessage: LocalizedStringKey {
    requestFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? "No request folders yet" : "No matching requests"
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
    WorkspaceSidebarEnvironmentSection(
      environmentName: $environmentName,
      selection: $selection,
      environmentNames: environmentNames,
      accent: accent,
      treeIndent: treeIndent,
      onCreateEnvironment: onCreateEnvironment,
      onDeleteEnvironment: onDeleteEnvironment
    )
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
