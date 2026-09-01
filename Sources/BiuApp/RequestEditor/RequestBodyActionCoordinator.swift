import AppKit
import BiuCore
import Foundation
import Observation
import UniformTypeIdentifiers

/// Handles destructive and file-based actions from the request body editors.
///
/// These actions mutate request draft collections, but do not belong to persistence, navigation,
/// or request execution. Keeping them here also prevents AppKit file panels from leaking into the
/// main view's request orchestration.
@MainActor
@Observable
final class RequestBodyActionCoordinator {
  enum DeleteAllTarget {
    case queryParameters
    case headers
    case formFields
    case multipartParts
  }

  let draft: RequestDraftState
  let workspace: WorkspaceCoordinator

  var deleteAllTarget: DeleteAllTarget?

  var isDeleteAllPresented: Bool {
    get { deleteAllTarget != nil }
    set {
      if !newValue { deleteAllTarget = nil }
    }
  }

  init(draft: RequestDraftState, workspace: WorkspaceCoordinator) {
    self.draft = draft
    self.workspace = workspace
  }

  func deleteAllFields() {
    guard let target = deleteAllTarget else { return }
    deleteAllTarget = nil
    Task { @MainActor in
      // Let the macOS confirmation sheet finish dismissing and end any active
      // text-field editing before removing rows from the backing collection.
      await Task.yield()
      switch target {
      case .queryParameters:
        draft.removeAllQueryParameters()
      case .headers:
        draft.headers = draft.headers.filter {
          RequestHeaderDefaults.isUserAgent($0.name)
        }
      case .formFields:
        draft.formFields = []
      case .multipartParts:
        draft.multipartParts = []
      }
    }
  }

  func chooseMultipartFile(_ id: UUID) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.allowedContentTypes = [.data]
    panel.begin { [weak self] response in
      guard response == .OK, let fileURL = panel.url else { return }
      Task { @MainActor [weak self] in
        self?.applyMultipartFile(fileURL, to: id)
      }
    }
  }

  private func applyMultipartFile(_ fileURL: URL, to id: UUID) {
    guard let multipartFileIndex = draft.multipartParts.firstIndex(where: { $0.id == id })
    else {
      return
    }
    let path: String
    if let workspaceRoot = workspace.workspaceRoot,
      fileURL.path.hasPrefix(workspaceRoot.path + "/")
    {
      path = String(fileURL.path.dropFirst(workspaceRoot.path.count + 1))
    } else {
      path = fileURL.path
    }
    draft.multipartParts[multipartFileIndex].filePath = path
    draft.multipartParts[multipartFileIndex].value = nil
    draft.multipartParts[multipartFileIndex].valueKind = MultipartValueKind.file.rawValue
  }
}
