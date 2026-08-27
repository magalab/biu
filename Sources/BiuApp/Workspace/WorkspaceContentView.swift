import BiuCore
import SwiftUI

/// Composes the workspace sidebar and detail column.
///
/// This is the view boundary for workspace navigation. It owns the translation between sidebar
/// gestures and navigation mutations, while the root view only supplies shared coordinators and
/// the request editor detail.
struct WorkspaceContentView<RequestEditor: View>: View {
  @Bindable var navigation: WorkspaceNavigationState
  @Bindable var environment: EnvironmentState
  @Binding var sidebarVisibility: NavigationSplitViewVisibility

  let workspace: WorkspaceCoordinator
  let workspaceNavigation: WorkspaceNavigationCoordinator
  let workspaceLifecycle: WorkspaceLifecycleCoordinator
  let environmentEditor: EnvironmentEditorCoordinator
  let requestPersistence: RequestEditorPersistenceCoordinator
  let requestEditor: RequestEditor
  let defaultUserAgent: String
  let onOpenOtherWorkspace: () -> Void

  let sidebarBackground: Color
  let editorBackground: Color
  let surface: Color
  let surfaceRaised: Color
  let inputSurface: Color
  let dividerColor: Color
  let accent: Color
  let treeIndent: CGFloat
  let sidebarWidth: CGFloat

  var body: some View {
    WorkspaceNavigationView(
      navigation: navigation,
      environmentName: $environment.name,
      sidebarVisibility: $sidebarVisibility,
      recentWorkspaces: workspace.recentWorkspaces,
      workspaceRoot: workspace.workspaceRoot,
      manifest: workspace.manifest,
      collectionFolders: workspace.collectionFolders,
      requests: workspace.requests,
      requestNames: workspace.requestNames,
      requestMethods: workspace.requestMethods,
      requestProtocols: workspace.requestProtocols,
      environmentNames: workspace.environmentNames,
      background: sidebarBackground,
      accent: accent,
      treeIndent: treeIndent,
      sidebarWidth: sidebarWidth,
      onOpenWorkspace: workspaceLifecycle.open,
      onRemoveRecentWorkspace: workspaceLifecycle.removeRecentWorkspace,
      onCreateWorkspace: workspaceLifecycle.createWorkspace,
      onOpenOtherWorkspace: onOpenOtherWorkspace,
      onCreateEnvironment: environmentEditor.prepareNew,
      onDeleteEnvironment: environmentEditor.prepareDelete,
      onCreateRequest: createRequest,
      onPrepareNewCollection: prepareNewCollection,
      onSelectRequest: selectRequest,
      onBeginRename: beginSidebarRename,
      onFinishRename: finishSidebarRename,
      onCancelRename: cancelSidebarRename,
      onDuplicateRequest: { url in
        requestPersistence.flush()
        workspaceNavigation.duplicateRequest(url)
      },
      onDeleteRequest: { navigation.requestToDelete = $0 },
      onDeleteCollection: { navigation.collectionToDelete = $0 },
      onMoveItem: moveDraggedSidebarItem,
      onMoveRequest: moveDraggedRequest,
      detail: detail
    )
  }

  private var detail: some View {
    WorkspaceDetailView(
      workspaceRoot: workspace.workspaceRoot,
      manifest: workspace.manifest,
      selection: navigation.selection,
      selectedRequest: navigation.selectedRequest,
      requests: workspace.requests,
      collectionFolders: workspace.collectionFolders,
      environmentNames: workspace.environmentNames,
      requestNames: workspace.requestNames,
      requestMethods: workspace.requestMethods,
      requestProtocols: workspace.requestProtocols,
      environmentName: environment.name,
      environmentSelection: $environment.name,
      environmentRows: $environment.rows,
      background: editorBackground,
      surface: surface,
      surfaceRaised: surfaceRaised,
      inputSurface: inputSurface,
      dividerColor: dividerColor,
      accent: accent,
      onOpenWorkspace: onOpenOtherWorkspace,
      onCreateWorkspace: workspaceLifecycle.createWorkspace,
      onCreateRequest: { createRequest(in: nil, requestProtocol: $0) },
      onCreateRequestInCollection: { collection, requestProtocol in
        createRequest(in: collection, requestProtocol: requestProtocol)
      },
      onSelectRequest: selectRequest,
      onCreateEnvironment: environmentEditor.prepareNew,
      onDeleteEnvironment: environmentEditor.prepareDelete,
      requestEditor: requestEditor
    )
  }

  private func createRequest(
    in collection: URL? = nil, requestProtocol: RequestProtocol = .http
  ) {
    requestPersistence.flush()
    workspaceNavigation.createRequest(
      in: collection, requestProtocol: requestProtocol, defaultUserAgent: defaultUserAgent)
  }

  private func prepareNewCollection(in parent: URL?) {
    navigation.newCollectionName = ""
    navigation.newCollectionParent = parent
    navigation.isNewCollectionPresented = true
  }

  private func selectRequest(_ url: URL) {
    workspaceNavigation.selectRequest(url, flushPendingSave: requestPersistence.flush)
  }

  @discardableResult
  private func moveDraggedSidebarItem(
    _ draggedPath: String, to targetCollection: URL
  ) -> Bool {
    requestPersistence.flush()
    return workspaceNavigation.moveDraggedSidebarItem(
      draggedPath, to: targetCollection,
      orderedRequests: workspaceNavigation.orderedSidebarRequests)
  }

  @discardableResult
  private func moveDraggedRequest(
    _ draggedPath: String,
    to targetCollection: URL,
    relativeTo targetRequest: URL,
    insertAfter: Bool
  ) -> Bool {
    requestPersistence.flush()
    return workspaceNavigation.moveDraggedRequest(
      draggedPath, to: targetCollection, relativeTo: targetRequest,
      insertAfter: insertAfter,
      orderedRequests: workspaceNavigation.orderedSidebarRequests)
  }

  private func beginSidebarRename(_ target: SidebarRenameTarget) {
    switch target {
    case .collection(let url):
      guard url.lastPathComponent != "collections" else { return }
      navigation.renameText = url.lastPathComponent
    case .request(let url):
      navigation.renameText = workspaceNavigation.requestTitle(url)
    }
    navigation.renameTarget = target
  }

  private func finishSidebarRename() {
    guard let target = navigation.renameTarget else { return }
    let newName = navigation.renameText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !newName.isEmpty else {
      cancelSidebarRename()
      return
    }
    requestPersistence.flush()
    switch target {
    case .collection(let url):
      workspaceNavigation.renameCollection(url, to: newName)
    case .request(let url):
      workspaceNavigation.renameRequest(at: url, to: newName)
    }
    cancelSidebarRename()
  }

  private func cancelSidebarRename() {
    navigation.renameTarget = nil
  }
}
