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

enum SidebarDropPlacement {
  /// Matches the request display row's minimum height before its first geometry pass.
  static let fallbackRowHeight: CGFloat = 28

  static func insertsAfter(_ location: CGPoint, rowHeight: CGFloat) -> Bool {
    let effectiveRowHeight = rowHeight > 0 ? rowHeight : fallbackRowHeight
    return location.y > effectiveRowHeight / 2
  }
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

  let onOpenWorkspace: (URL) -> Bool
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
      sidebarHeader
      List(selection: sidebarSelectionBinding) {
        ForEach(filteredContentItems) { item in
          sidebarListItem(item)
        }
      }
      .listStyle(.sidebar)
      .scrollContentBackground(.hidden)
      .background(background)
      .environment(\.defaultMinListRowHeight, 26)
      .focused(renameFocus, equals: .list)
      .onKeyPress(.return, action: handleRenameKey)

      if workspaceRoot != nil {
        Divider()
          .opacity(0.6)
        environmentRow
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
      }
    }
    .background(background)
  }

  private var currentWorkspaceName: String {
    if let workspaceRoot,
      let recent = recentWorkspaces.first(where: {
        URL(fileURLWithPath: $0.path).standardizedFileURL == workspaceRoot.standardizedFileURL
      })
    {
      return recent.name
    }
    return workspaceRoot?.lastPathComponent ?? String(localized: "Workspace")
  }

  private var sidebarHeader: some View {
    VStack(spacing: 8) {
      HStack(spacing: 6) {
        Menu {
          if let workspaceRoot {
            Button {
              handleListSelectionChange(
                from: selection, to: .workspace(workspaceRoot.standardizedFileURL))
            } label: {
              Label("Workspace Overview", systemImage: "rectangle.grid.2x2")
            }
            Divider()
          }
          if !recentWorkspaces.isEmpty {
            ForEach(recentWorkspaces) { recent in
              let recentURL = URL(fileURLWithPath: recent.path).standardizedFileURL
              let isCurrent = recentURL == workspaceRoot?.standardizedFileURL
              Button {
                if isCurrent {
                  handleListSelectionChange(from: selection, to: .workspace(recentURL))
                } else {
                  _ = onOpenWorkspace(recentURL)
                }
              } label: {
                if isCurrent {
                  Label(recent.name, systemImage: "checkmark")
                } else {
                  Text(recent.name)
                }
              }
            }
            Divider()
          }
          Button("Open Workspace…", action: onOpenOtherWorkspace)
          Button("New Workspace", action: onCreateWorkspace)
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "folder.fill")
              .font(.system(size: 12))
              .foregroundStyle(accent)
            Text(currentWorkspaceName)
              .font(.callout.weight(.semibold))
              .foregroundStyle(.primary)
              .lineLimit(1)
              .truncationMode(.tail)
            Image(systemName: "chevron.up.chevron.down")
              .font(.system(size: 9, weight: .semibold))
              .foregroundStyle(.secondary)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 8)
          .frame(height: 28)
          .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(workspaceRoot?.path ?? "")

        if workspaceRoot != nil {
          workspaceActionsMenu
        }
      }

      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(.secondary)
        TextField("Filter", text: $requestFilter)
          .textFieldStyle(.plain)
          .font(.callout)
        if !requestFilter.isEmpty {
          Button {
            requestFilter = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
              .font(.system(size: 12))
              .foregroundStyle(.tertiary)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Clear filter")
        }
      }
      .padding(.horizontal, 8)
      .frame(height: 28)
      .background(colorScheme == .dark ? Color.white.opacity(0.06) : Color.white)
      .clipShape(.rect(cornerRadius: 7, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .stroke(
            Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.09),
            lineWidth: 1)
      }
    }
    .padding(.horizontal, 10)
    .padding(.top, 10)
    .padding(.bottom, 8)
  }

  private var filteredContentItems: [SidebarListItem] {
    workspaceListItems.filter { item in
      switch item {
      case .content, .emptyRequests:
        return true
      case .workspace, .environment, .emptyWorkspaces:
        return false
      }
    }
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
    let workspaceURL = URL(fileURLWithPath: recent.path).standardizedFileURL
    let isSelected = selection == .workspace(workspaceURL)
    return ZStack(alignment: .trailing) {
      Button {
        handleListSelectionChange(from: selection, to: .workspace(workspaceURL))
      } label: {
        HStack(spacing: 8) {
          Color.clear
            .frame(width: 18, height: 30)
            .allowsHitTesting(false)
          Image(systemName: "folder").foregroundStyle(accent)
          Text(recent.name).lineLimit(1).foregroundStyle(.primary)
          Spacer(minLength: 4)
        }
        .padding(.trailing, isCurrent ? 28 : 0)
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .contentShape(Rectangle())

      if isCurrent { workspaceActionsMenu.padding(.trailing, 2) }
    }
    .overlay(alignment: .leading) {
      if isCurrent {
        SidebarDisclosureButton(isExpanded: isWorkspaceExpanded) {
          handleListSelectionChange(from: selection, to: .workspace(workspaceURL))
          isWorkspaceExpanded.toggle()
        }
      }
    }
    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
    .foregroundStyle(Color(nsColor: .labelColor))
    .contentShape(Rectangle())
    .background(
      RoundedRectangle(cornerRadius: 6, style: .continuous)
        .fill(
          isSelected
            ? accent.opacity(0.18)
            : Color.primary.opacity(hoveredWorkspacePath == recent.path ? hoverOpacity : 0))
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
      Divider()
      Button {
        onPrepareNewCollection(nil)
      } label: {
        Label("New Folder", systemImage: "folder.badge.plus")
      }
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
          handleListSelectionChange(from: selection, to: .collection(collection.url))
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
        indent: treeIndent * CGFloat(max(1, indentLevel - 1)) + 4,
        isSelected: selection == .request(request),
        isHovered: hoveredRequest == request,
        isRenaming: renameTarget == .request(request),
        renameText: $renameText, renameFocus: renameFocus, accent: accent,
        isDropTarget: dropTarget == .request(request),
        onSelect: {
          handleListSelectionChange(from: selection, to: .request(request))
        },
        onSubmitRename: onFinishRename, onCancelRename: onCancelRename,
        onBeginRename: { onBeginRename(.request(request)) },
        onDuplicate: { onDuplicateRequest(request) },
        onDelete: { onDeleteRequest(request) },
        onHover: { hoveredRequest = $0 ? request : nil },
        onDrop: { paths, location, rowHeight in
          guard let path = paths.first else { return false }
          return onMoveRequest(
            path, request.deletingLastPathComponent(), request,
            SidebarDropPlacement.insertsAfter(location, rowHeight: rowHeight))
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

  private var sidebarSelectionBinding: Binding<SidebarSelection?> {
    Binding(
      get: { selection },
      set: { newSelection in
        handleListSelectionChange(from: selection, to: newSelection)
      })
  }

  private func handleRenameKey() -> KeyPress.Result {
    guard renameTarget == nil else { return .ignored }
    switch selection {
    case .workspace: return .ignored
    case .collection(let url):
      onBeginRename(.collection(url))
      return .handled
    case .request(let url):
      onBeginRename(.request(url))
      return .handled
    case .environment: return .ignored
    case nil: return .ignored
    }
  }

  private func handleListSelectionChange(
    from oldSelection: SidebarSelection?, to newSelection: SidebarSelection?
  ) {
    guard oldSelection != newSelection else { return }
    switch newSelection {
    case .workspace(let url):
      if url.standardizedFileURL == workspaceRoot?.standardizedFileURL {
        selection = .workspace(url)
      } else if !onOpenWorkspace(url) {
        selection = oldSelection
      }
    case .request(let url):
      onSelectRequest(url)
    case .collection, .environment:
      selection = newSelection
    case nil:
      selection = nil
    }
  }
}
