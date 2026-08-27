import BiuCore
import Observation
import SwiftUI

/// State that belongs to navigating a workspace rather than editing or executing a request.
///
/// Keeping this state together makes the sidebar and its dialogs independent from the request
/// editor. The application view still owns the state instance so request loading and workspace
/// mutations can coordinate with it.
@MainActor
@Observable
final class WorkspaceNavigationState {
  var selection: SidebarSelection?
  var selectedRequest: URL?
  var expandedCollections: Set<URL> = []
  var isWorkspaceExpanded = true
  var renameTarget: SidebarRenameTarget?
  var renameText = ""
  var isNewCollectionPresented = false
  var newCollectionName = ""
  var newCollectionParent: URL?
  var collectionToDelete: URL?
  var requestToDelete: URL?
  var hoveredRequest: URL?
  var dropTarget: SidebarDropTarget?

  var isDeleteCollectionPresented: Bool {
    get { collectionToDelete != nil }
    set {
      if !newValue { collectionToDelete = nil }
    }
  }

  var isDeleteRequestPresented: Bool {
    get { requestToDelete != nil }
    set {
      if !newValue { requestToDelete = nil }
    }
  }
}

/// Owns the workspace navigation shell and keeps the root view focused on application
/// orchestration. The detail view is injected so navigation does not need to know about request
/// editing, response rendering, or the session services behind them.
struct WorkspaceNavigationView<Detail: View>: View {
  @Bindable var navigation: WorkspaceNavigationState
  @Binding var environmentName: String
  @Binding var sidebarVisibility: NavigationSplitViewVisibility

  let recentWorkspaces: [RecentWorkspace]
  let workspaceRoot: URL?
  let manifest: WorkspaceManifest?
  let collectionFolders: [URL]
  let requests: [URL]
  let requestNames: [URL: String]
  let requestMethods: [URL: HTTPMethod]
  let requestProtocols: [URL: RequestProtocol]
  let environmentNames: [String]
  let background: Color
  let accent: Color
  let treeIndent: CGFloat
  let sidebarWidth: CGFloat
  let detail: Detail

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

  @FocusState private var sidebarFocus: SidebarFocus?

  init(
    navigation: WorkspaceNavigationState,
    environmentName: Binding<String>,
    sidebarVisibility: Binding<NavigationSplitViewVisibility>,
    recentWorkspaces: [RecentWorkspace],
    workspaceRoot: URL?,
    manifest: WorkspaceManifest?,
    collectionFolders: [URL],
    requests: [URL],
    requestNames: [URL: String],
    requestMethods: [URL: HTTPMethod],
    requestProtocols: [URL: RequestProtocol],
    environmentNames: [String],
    background: Color,
    accent: Color,
    treeIndent: CGFloat,
    sidebarWidth: CGFloat,
    onOpenWorkspace: @escaping (URL) -> Void,
    onRemoveRecentWorkspace: @escaping (RecentWorkspace) -> Void,
    onCreateWorkspace: @escaping () -> Void,
    onOpenOtherWorkspace: @escaping () -> Void,
    onCreateEnvironment: @escaping () -> Void,
    onDeleteEnvironment: @escaping () -> Void,
    onCreateRequest: @escaping (URL?, RequestProtocol) -> Void,
    onPrepareNewCollection: @escaping (URL?) -> Void,
    onSelectRequest: @escaping (URL) -> Void,
    onBeginRename: @escaping (SidebarRenameTarget) -> Void,
    onFinishRename: @escaping () -> Void,
    onCancelRename: @escaping () -> Void,
    onDuplicateRequest: @escaping (URL) -> Void,
    onDeleteRequest: @escaping (URL) -> Void,
    onDeleteCollection: @escaping (URL) -> Void,
    onMoveItem: @escaping (String, URL) -> Bool,
    onMoveRequest: @escaping (String, URL, URL, Bool) -> Bool,
    detail: Detail
  ) {
    self.navigation = navigation
    self._environmentName = environmentName
    self._sidebarVisibility = sidebarVisibility
    self.recentWorkspaces = recentWorkspaces
    self.workspaceRoot = workspaceRoot
    self.manifest = manifest
    self.collectionFolders = collectionFolders
    self.requests = requests
    self.requestNames = requestNames
    self.requestMethods = requestMethods
    self.requestProtocols = requestProtocols
    self.environmentNames = environmentNames
    self.background = background
    self.accent = accent
    self.treeIndent = treeIndent
    self.sidebarWidth = sidebarWidth
    self.onOpenWorkspace = onOpenWorkspace
    self.onRemoveRecentWorkspace = onRemoveRecentWorkspace
    self.onCreateWorkspace = onCreateWorkspace
    self.onOpenOtherWorkspace = onOpenOtherWorkspace
    self.onCreateEnvironment = onCreateEnvironment
    self.onDeleteEnvironment = onDeleteEnvironment
    self.onCreateRequest = onCreateRequest
    self.onPrepareNewCollection = onPrepareNewCollection
    self.onSelectRequest = onSelectRequest
    self.onBeginRename = onBeginRename
    self.onFinishRename = onFinishRename
    self.onCancelRename = onCancelRename
    self.onDuplicateRequest = onDuplicateRequest
    self.onDeleteRequest = onDeleteRequest
    self.onDeleteCollection = onDeleteCollection
    self.onMoveItem = onMoveItem
    self.onMoveRequest = onMoveRequest
    self.detail = detail
  }

  var body: some View {
    NavigationSplitView(columnVisibility: $sidebarVisibility) {
      WorkspaceSidebarView(
        recentWorkspaces: recentWorkspaces,
        workspaceRoot: workspaceRoot,
        visibleRows: visibleRows,
        allRows: allRows,
        requestNames: requestNames,
        requestMethods: requestMethods,
        requestProtocols: requestProtocols,
        selectedRequest: navigation.selectedRequest,
        environmentNames: environmentNames,
        background: background,
        accent: accent,
        treeIndent: treeIndent,
        environmentName: $environmentName,
        selection: $navigation.selection,
        isWorkspaceExpanded: $navigation.isWorkspaceExpanded,
        expandedCollections: $navigation.expandedCollections,
        renameTarget: $navigation.renameTarget,
        renameText: $navigation.renameText,
        renameFocus: $sidebarFocus,
        hoveredRequest: $navigation.hoveredRequest,
        dropTarget: $navigation.dropTarget,
        onOpenWorkspace: onOpenWorkspace,
        onRemoveRecentWorkspace: onRemoveRecentWorkspace,
        onCreateWorkspace: onCreateWorkspace,
        onOpenOtherWorkspace: onOpenOtherWorkspace,
        onCreateEnvironment: onCreateEnvironment,
        onDeleteEnvironment: onDeleteEnvironment,
        onCreateRequest: onCreateRequest,
        onPrepareNewCollection: onPrepareNewCollection,
        onSelectRequest: selectRequest,
        onBeginRename: beginRename,
        onFinishRename: finishRename,
        onCancelRename: cancelRename,
        onDuplicateRequest: onDuplicateRequest,
        onDeleteRequest: onDeleteRequest,
        onDeleteCollection: onDeleteCollection,
        onMoveItem: onMoveItem,
        onMoveRequest: onMoveRequest
      )
      .navigationSplitViewColumnWidth(
        min: sidebarWidth * 0.75, ideal: sidebarWidth, max: sidebarWidth * 1.5)
    } detail: {
      detail
    }
  }

  private var collections: [SidebarCollection] {
    guard let workspaceRoot else { return [] }
    return WorkspaceSidebarTreeBuilder.collections(
      workspaceRoot: workspaceRoot,
      collectionFolders: collectionFolders,
      requests: requests,
      collectionOrder: manifest?.collectionOrder ?? [],
      requestOrder: manifest?.requestOrder ?? [],
      requestNames: requestNames)
  }

  private var visibleRows: [SidebarVisibleRow] {
    guard let workspaceRoot else { return [] }
    return WorkspaceSidebarTreeBuilder.visibleRows(
      workspaceRoot: workspaceRoot,
      collections: collections,
      expandedCollections: navigation.expandedCollections)
  }

  private var allRows: [SidebarVisibleRow] {
    guard let workspaceRoot else { return [] }
    return WorkspaceSidebarTreeBuilder.visibleRows(
      workspaceRoot: workspaceRoot,
      collections: collections,
      expandedCollections: Set(collections.map(\.url)))
  }

  private func selectRequest(_ url: URL) {
    onSelectRequest(url)
    focusSidebar(on: .list)
  }

  private func beginRename(_ target: SidebarRenameTarget) {
    onBeginRename(target)
    focusSidebar(on: .rename(target), when: { navigation.renameTarget == target })
  }

  private func finishRename() {
    onFinishRename()
    focusSidebar(on: .list)
  }

  private func cancelRename() {
    onCancelRename()
    focusSidebar(on: .list)
  }

  private func focusSidebar(
    on focus: SidebarFocus,
    when condition: @escaping @MainActor () -> Bool = { true }
  ) {
    Task { @MainActor in
      await Task.yield()
      guard condition() else { return }
      sidebarFocus = focus
    }
  }
}
