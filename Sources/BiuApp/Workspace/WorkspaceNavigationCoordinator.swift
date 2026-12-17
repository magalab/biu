import BiuCore
import Foundation
import Observation

/// Coordinates workspace mutations with the navigation state that must move with them.
///
/// `WorkspaceCoordinator` owns persistence and indexing. This coordinator owns the application
/// consequences of a mutation: selection, expanded folders, request loading, rename dialogs, and
/// user-facing status. Keeping those two responsibilities separate prevents `ContentView` from
/// becoming the place where every filesystem operation and UI transition is coupled together.
@MainActor
@Observable
final class WorkspaceNavigationCoordinator {
  let workspace: WorkspaceCoordinator
  let navigation: WorkspaceNavigationState
  let draft: RequestDraftState
  let session: RequestSessionCoordinator

  private(set) var status = "Ready"
  var requestTab = RequestTab.params
  var isRenameRequestPresented = false
  var renameRequestURL: URL?
  var renameRequestName = ""

  init(
    workspace: WorkspaceCoordinator,
    navigation: WorkspaceNavigationState,
    draft: RequestDraftState,
    session: RequestSessionCoordinator
  ) {
    self.workspace = workspace
    self.navigation = navigation
    self.draft = draft
    self.session = session
  }

  var workspaceRoot: URL? { workspace.workspaceRoot }

  var requests: [URL] { workspace.requests }

  var collectionFolders: [URL] { workspace.collectionFolders }

  var requestNames: [URL: String] { workspace.requestNames }

  func reportStatus(_ message: String) {
    status = message
  }

  func load(_ url: URL) {
    session.stopForRequestSwitch()
    expandAncestors(of: url)
    do {
      let request = try WorkspaceStore().loadRequest(from: url)
      navigation.selectedRequest = url
      try draft.apply(request, defaultUserAgent: configuredDefaultUserAgent)
      requestTab = .params
      reportStatus("Loaded \(request.name)")
      session.cleanupForNewRequest(protocolName: request.requestProtocol?.displayName ?? "HTTP")
      session.loadHistory(workspaceRoot: workspaceRoot, requestID: request.id)
    } catch {
      reportStatus(error.localizedDescription)
    }
  }

  func selectRequest(_ url: URL, flushPendingSave: () -> Void) {
    flushPendingSave()
    expandAncestors(of: url)
    navigation.selection = .request(url)
    navigation.selectedRequest = url
    load(url)
  }

  private func expandAncestors(of requestURL: URL) {
    guard let workspaceRoot else { return }
    let collectionsRoot =
      workspaceRoot
      .appendingPathComponent("collections", isDirectory: true)
      .standardizedFileURL
    navigation.isWorkspaceExpanded = true
    var current = requestURL.standardizedFileURL.deletingLastPathComponent()
    while current.path.hasPrefix(collectionsRoot.path) {
      navigation.expandedCollections.insert(current)
      if current == collectionsRoot { break }
      let parent = current.deletingLastPathComponent()
      if parent == current { break }
      current = parent
    }
  }

  func createRequest(
    in collection: URL?, requestProtocol: RequestProtocol, defaultUserAgent: String
  ) {
    guard workspaceRoot != nil else {
      reportStatus("Open a workspace before creating a request")
      return
    }
    do {
      let destination = try workspace.createRequest(
        in: collection, requestProtocol: requestProtocol, defaultUserAgent: defaultUserAgent)
      if let collection { navigation.expandedCollections.insert(collection) }
      navigation.selectedRequest = destination
      navigation.selection = .request(destination)
      load(destination)
    } catch {
      reportStatus("Create request failed: \(error.localizedDescription)")
    }
  }

  func createCollection(name: String, parent: URL?) {
    guard workspaceRoot != nil else { return }
    do {
      let folder = try workspace.createCollection(named: name, parent: parent)
      if let parent { navigation.expandedCollections.insert(parent) }
      navigation.expandedCollections.insert(folder)
      navigation.isNewCollectionPresented = false
      navigation.newCollectionParent = nil
      reportStatus("Created folder \(folder.lastPathComponent)")
    } catch {
      reportStatus("Create folder failed: \(error.localizedDescription)")
    }
  }

  func duplicateRequest(_ url: URL) {
    guard workspaceRoot != nil else { return }
    do {
      let destination = try workspace.duplicateRequest(at: url)
      navigation.expandedCollections.insert(destination.deletingLastPathComponent())
      navigation.selectedRequest = destination
      navigation.selection = .request(destination)
      load(destination)
      reportStatus("Duplicated \(requestTitle(url))")
    } catch {
      reportStatus("Duplicate request failed: \(error.localizedDescription)")
    }
  }

  @discardableResult
  func moveDraggedSidebarItem(
    _ draggedPath: String, to targetCollection: URL, orderedRequests: [URL]
  ) -> Bool {
    let source = URL(fileURLWithPath: draggedPath).standardizedFileURL
    if requests.contains(where: { $0.standardizedFileURL == source }) {
      return moveDraggedRequest(draggedPath, to: targetCollection, orderedRequests: orderedRequests)
    }
    if collectionFolders.contains(where: { $0.standardizedFileURL == source }) {
      return moveDraggedCollection(draggedPath, to: targetCollection)
    }
    return false
  }

  @discardableResult
  func moveDraggedCollection(_ draggedPath: String, to targetCollection: URL) -> Bool {
    guard workspaceRoot != nil else { return false }
    do {
      guard
        let result = try workspace.moveCollection(
          path: draggedPath, to: targetCollection, collectionFolders: collectionFolders)
      else { return false }
      navigation.expandedCollections = Set(navigation.expandedCollections.map(result.remap))
      navigation.expandedCollections.insert(result.target)
      navigation.expandedCollections.insert(result.destination)

      if let selectedRequest = navigation.selectedRequest,
        selectedRequest.path.hasPrefix(result.source.path + "/")
      {
        let movedRequest = result.remap(selectedRequest)
        navigation.selectedRequest = movedRequest
        navigation.selection = .request(movedRequest)
      } else if case .collection(let selectedCollection) = navigation.selection,
        selectedCollection == result.source
          || selectedCollection.path.hasPrefix(result.source.path + "/")
      {
        navigation.selection = .collection(result.remap(selectedCollection))
      }

      if let selectedRequest = navigation.selectedRequest { load(selectedRequest) }
      navigation.dropTarget = nil
      reportStatus(
        "Moved folder \(result.source.lastPathComponent) to \(result.target.lastPathComponent)")
      return true
    } catch {
      if let workspaceRoot { try? workspace.reloadWorkspaceIndex(in: workspaceRoot) }
      navigation.dropTarget = nil
      reportStatus("Move folder failed: \(error.localizedDescription)")
      return false
    }
  }

  @discardableResult
  func moveDraggedRequest(
    _ draggedPath: String,
    to targetCollection: URL,
    relativeTo targetRequest: URL? = nil,
    insertAfter: Bool = false,
    orderedRequests: [URL]
  ) -> Bool {
    guard workspaceRoot != nil else { return false }
    do {
      guard
        let result = try workspace.moveRequest(
          path: draggedPath, to: targetCollection, relativeTo: targetRequest,
          insertAfter: insertAfter, orderedRequests: orderedRequests)
      else { return false }
      navigation.expandedCollections.insert(result.target)

      if navigation.selectedRequest?.standardizedFileURL == result.source {
        navigation.selectedRequest = result.destination
        navigation.selection = .request(result.destination)
        load(result.destination)
      } else if navigation.selection == .request(result.source) {
        navigation.selection = .request(result.destination)
      }
      navigation.dropTarget = nil
      reportStatus(
        result.destination.deletingLastPathComponent()
          == result.source.deletingLastPathComponent()
          ? "Reordered \(requestTitle(result.destination))"
          : "Moved \(requestTitle(result.destination)) to \(result.target.lastPathComponent)")
      return true
    } catch {
      if let workspaceRoot { try? workspace.reloadWorkspaceIndex(in: workspaceRoot) }
      navigation.dropTarget = nil
      reportStatus("Move request failed: \(error.localizedDescription)")
      return false
    }
  }

  func deleteRequest(_ request: URL) {
    guard workspaceRoot != nil else { return }
    navigation.requestToDelete = nil
    do {
      try workspace.deleteRequest(at: request)
      if navigation.selectedRequest == request {
        session.stopForRequestSwitch()
        navigation.selectedRequest = nil
        navigation.selection = nil
      }
      reportStatus("Deleted request \(requestTitle(request))")
    } catch {
      reportStatus("Delete request failed: \(error.localizedDescription)")
    }
  }

  func deleteCollection(_ collection: URL) {
    guard workspaceRoot != nil else { return }
    navigation.collectionToDelete = nil
    do {
      let collectionPath = collection.standardizedFileURL.path + "/"
      let selectedRequestPath = navigation.selectedRequest?.standardizedFileURL.path
      let selectedRequestIsInside = selectedRequestPath?.hasPrefix(collectionPath) == true
      if navigation.selection == .collection(collection) { navigation.selection = nil }
      try workspace.deleteCollection(at: collection)
      if selectedRequestIsInside {
        session.stopForRequestSwitch()
        self.navigation.selectedRequest = nil
        navigation.selection = nil
      }
      navigation.expandedCollections.remove(collection)
      reportStatus("Deleted folder \(collection.lastPathComponent)")
    } catch {
      reportStatus("Delete folder failed: \(error.localizedDescription)")
    }
  }

  func beginRename(_ url: URL) {
    do {
      renameRequestURL = url
      if url == navigation.selectedRequest {
        renameRequestName = draft.requestName
      } else {
        renameRequestName = try WorkspaceStore().loadRequest(from: url).name
      }
      isRenameRequestPresented = true
    } catch {
      renameRequestURL = nil
      reportStatus("Could not load request name: \(error.localizedDescription)")
    }
  }

  func cancelRename() {
    renameRequestURL = nil
    isRenameRequestPresented = false
  }

  func renameRequest() {
    guard let oldURL = renameRequestURL else { return }
    renameRequest(at: oldURL, to: renameRequestName)
  }

  func renameRequest(at oldURL: URL, to requestedName: String) {
    guard workspaceRoot != nil else { return }
    let newName = requestedName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !newName.isEmpty else { return }

    do {
      let document =
        oldURL == navigation.selectedRequest
        ? draft.currentRequest() : try WorkspaceStore().loadRequest(from: oldURL)
      let destination = try workspace.renameRequest(
        at: oldURL, to: newName, document: document)
      if navigation.selectedRequest == oldURL {
        navigation.selectedRequest = destination
        navigation.selection = .request(destination)
        draft.requestName = newName
      }
      cancelRename()
      reportStatus("Renamed \(newName)")
    } catch {
      reportStatus("Rename failed: \(error.localizedDescription)")
    }
  }

  func renameCollection(_ url: URL, to name: String) {
    guard workspaceRoot != nil else { return }
    do {
      let destination = try workspace.renameCollection(at: url, to: name)
      if navigation.expandedCollections.remove(url) != nil {
        navigation.expandedCollections.insert(destination)
      }
      if navigation.selection == .collection(url) {
        navigation.selection = .collection(destination)
      }
      if let selectedRequest = navigation.selectedRequest,
        selectedRequest.path.hasPrefix(url.path + "/")
      {
        let movedRequest = destination.appendingPathComponent(
          String(selectedRequest.path.dropFirst(url.path.count + 1)))
        navigation.selectedRequest = movedRequest
        navigation.selection = .request(movedRequest)
      }
      reportStatus("Renamed folder to \(destination.lastPathComponent)")
    } catch {
      reportStatus("Rename folder failed: \(error.localizedDescription)")
    }
  }

  func requestTitle(_ request: URL) -> String {
    workspace.requestNames[request] ?? request.deletingPathExtension().lastPathComponent
  }

  var orderedSidebarRequests: [URL] {
    guard let workspaceRoot = workspace.workspaceRoot else { return [] }
    let collections = WorkspaceSidebarTreeBuilder.collections(
      workspaceRoot: workspaceRoot,
      collectionFolders: workspace.collectionFolders,
      requests: workspace.requests,
      collectionOrder: workspace.manifest?.collectionOrder ?? [],
      requestOrder: workspace.manifest?.requestOrder ?? [],
      requestNames: workspace.requestNames)
    return collections.flatMap(\.requests)
  }

  private var configuredDefaultUserAgent: String {
    UserDefaults.standard.string(forKey: "biu.request.defaultUserAgent")
      ?? BiuProductInfo.defaultUserAgent
  }
}
