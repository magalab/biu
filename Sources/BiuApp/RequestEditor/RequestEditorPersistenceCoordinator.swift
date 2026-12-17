import BiuCore
import CryptoKit
import Foundation
import Observation

/// Owns the persistence lifecycle of the currently edited request.
///
/// Request selection is coordinated by `WorkspaceNavigationCoordinator`; this object handles the
/// editor-specific work that follows selection: producing a document, tracking its signature,
/// debouncing edits, and writing the document back to the workspace.
@MainActor
@Observable
final class RequestEditorPersistenceCoordinator {
  let draft: RequestDraftState
  let workspace: WorkspaceCoordinator
  let navigation: WorkspaceNavigationCoordinator

  @ObservationIgnored private var requestSaveTask: Task<Void, Never>?
  @ObservationIgnored private var lastWrittenContentHashes: [String: Data] = [:]
  @ObservationIgnored private var pendingLocalWritePaths: Set<String> = []

  func isMatchingLocalWrite(at url: URL) -> Bool {
    let key = url.standardizedFileURL.path
    if pendingLocalWritePaths.contains(key) {
      return true
    }
    guard let expectedHash = lastWrittenContentHashes[key],
      let diskData = try? Data(contentsOf: url)
    else {
      return false
    }
    return Data(SHA256.hash(data: diskData)) == expectedHash
  }

  init(
    draft: RequestDraftState,
    workspace: WorkspaceCoordinator,
    navigation: WorkspaceNavigationCoordinator
  ) {
    self.draft = draft
    self.workspace = workspace
    self.navigation = navigation
  }

  var currentRequest: RequestDocument {
    draft.currentRequest()
  }

  var editorSignature: String {
    guard navigation.navigation.selectedRequest != nil else { return "" }
    return draft.signature(for: currentRequest)
  }

  var isDirty: Bool {
    guard navigation.navigation.selectedRequest != nil else { return false }
    let current = editorSignature
    return !current.isEmpty && current != draft.persistedSignature
  }

  func signature(for request: RequestDocument) -> String {
    draft.signature(for: request)
  }

  func syncEndpointURLIfChanged() {
    draft.syncEndpointURL()
  }

  func cancelPendingSave() {
    requestSaveTask?.cancel()
    requestSaveTask = nil
  }

  func selectMethod(_ newMethod: HTTPMethod) {
    guard draft.setMethod(newMethod) else {
      navigation.reportStatus("SSE and WebSocket requests must use GET")
      return
    }
    if newMethod == .get && navigation.requestTab == .body {
      navigation.requestTab = .params
    }
    save(methodOverride: newMethod)
  }

  func save(methodOverride: HTTPMethod? = nil) {
    guard let selectedRequest = navigation.navigation.selectedRequest else {
      navigation.reportStatus("Choose a workspace request before saving")
      return
    }
    cancelPendingSave()
    var request = currentRequest
    if let methodOverride { request.method = methodOverride }
    persist(
      request, to: selectedRequest, signature: signature(for: request), updateStatus: true)
  }

  func persist(
    _ request: RequestDocument,
    to url: URL,
    signature: String,
    updateStatus: Bool = false
  ) {
    let key = url.standardizedFileURL.path
    pendingLocalWritePaths.insert(key)
    defer { pendingLocalWritePaths.remove(key) }
    do {
      try WorkspaceStore().writeRequest(request, to: url)
      if let writtenData = try? Data(contentsOf: url) {
        lastWrittenContentHashes[key] = Data(SHA256.hash(data: writtenData))
      }
      workspace.requestMethods[url] = request.method
      if let requestProtocol = request.requestProtocol {
        workspace.requestProtocols[url] = requestProtocol
      }
      if url == navigation.navigation.selectedRequest {
        draft.persistedSignature = signature
      }
      workspace.markLocalWrite(at: url)
      if updateStatus { navigation.reportStatus("Saved \(request.name)") }
    } catch {
      navigation.reportStatus("Save failed: \(error.localizedDescription)")
    }
  }

  func handleSignatureChanged(_ newSignature: String) {
    guard navigation.navigation.selectedRequest != nil,
      workspace.workspaceRoot != nil,
      !newSignature.isEmpty,
      newSignature != draft.persistedSignature
    else {
      return
    }
    let requestURL = navigation.navigation.selectedRequest!
    let request = currentRequest
    cancelPendingSave()
    requestSaveTask = Task { @MainActor [weak self] in
      do {
        try await Task.sleep(for: .milliseconds(450))
      } catch {
        return
      }
      guard !Task.isCancelled, let self else { return }
      self.persist(request, to: requestURL, signature: newSignature)
    }
  }

  func flush() {
    cancelPendingSave()
    guard let selectedRequest = navigation.navigation.selectedRequest,
      !editorSignature.isEmpty,
      editorSignature != draft.persistedSignature
    else {
      return
    }
    persist(
      currentRequest, to: selectedRequest, signature: signature(for: currentRequest),
      updateStatus: false)
  }
}
