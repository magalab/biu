import AppKit
import BiuCore
import Foundation
import Observation

/// Coordinates the lifetime of the active workspace and its file watcher.
///
/// Opening or closing a workspace is an application transition rather than a filesystem
/// mutation. This coordinator keeps that transition together with the session, environment,
/// selection, and conflict state that must move with it.
@MainActor
@Observable
final class WorkspaceLifecycleCoordinator {
  let workspace: WorkspaceCoordinator
  let environment: EnvironmentState
  let navigation: WorkspaceNavigationState
  let requestNavigation: WorkspaceNavigationCoordinator
  let session: RequestSessionCoordinator
  let requestPersistence: RequestEditorPersistenceCoordinator
  let environmentEditor: EnvironmentEditorCoordinator
  let draft: RequestDraftState

  var conflictURL: URL?
  var isConflictAlertPresented = false
  var didRestoreWorkspace = false

  init(
    workspace: WorkspaceCoordinator,
    environment: EnvironmentState,
    navigation: WorkspaceNavigationState,
    requestNavigation: WorkspaceNavigationCoordinator,
    session: RequestSessionCoordinator,
    requestPersistence: RequestEditorPersistenceCoordinator,
    environmentEditor: EnvironmentEditorCoordinator,
    draft: RequestDraftState
  ) {
    self.workspace = workspace
    self.environment = environment
    self.navigation = navigation
    self.requestNavigation = requestNavigation
    self.session = session
    self.requestPersistence = requestPersistence
    self.environmentEditor = environmentEditor
    self.draft = draft
  }

  @discardableResult
  func open(at url: URL) -> Bool {
    let previousSelection = navigation.selection
    do {
      stopActiveSessions()
      requestPersistence.flush()
      environmentEditor.flush()
      try workspace.open(at: url)
      guard let loadedManifest = workspace.manifest else {
        navigation.selection = previousSelection
        requestNavigation.reportStatus("Workspace manifest is unavailable")
        return false
      }

      let defaultEnvironment = loadedManifest.defaultEnvironment
        .flatMap { workspace.environmentNames.contains($0) ? $0 : nil }
      do {
        try environment.configure(
          root: url, names: workspace.environmentNames, preferredName: defaultEnvironment)
      } catch {
        requestNavigation.reportStatus("Load environment failed: \(error.localizedDescription)")
      }

      UserDefaults.standard.set(url.path, forKey: "biu.currentWorkspacePath")
      navigation.isWorkspaceExpanded = true
      navigation.expandedCollections = Set(workspace.collectionFolders)
      navigation.selection = .workspace(url.standardizedFileURL)
      navigation.selectedRequest = nil
      startWatching()
      requestNavigation.reportStatus(
        "Opened \(url.lastPathComponent) · \(workspace.requests.count) requests")
      return true
    } catch {
      navigation.selection = previousSelection
      requestNavigation.reportStatus(error.localizedDescription)
      return false
    }
  }

  func restoreWorkspaceOnLaunch() {
    guard !didRestoreWorkspace else { return }
    didRestoreWorkspace = true
    workspace.recentWorkspaces = RecentWorkspaceStore().load()

    let currentPath = UserDefaults.standard.string(forKey: "biu.currentWorkspacePath") ?? ""
    let candidates = [currentPath].filter { !$0.isEmpty } + workspace.recentWorkspaces.map(\.path)
    guard let path = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
      return
    }
    open(at: URL(fileURLWithPath: path))
  }

  func createWorkspace() {
    let panel = NSSavePanel()
    panel.title = "Create Biu Workspace"
    panel.message = "Choose a folder name for the new Git-tracked workspace."
    panel.nameFieldStringValue = "Biu Workspace"
    panel.canCreateDirectories = true
    panel.begin { [weak self] result in
      guard result == .OK, let url = panel.url else { return }
      Task { @MainActor [weak self] in
        guard let self else { return }
        do {
          let name = url.lastPathComponent.isEmpty ? "Biu Workspace" : url.lastPathComponent
          try self.workspace.createWorkspace(at: url, name: name)
          self.open(at: url)
        } catch {
          self.requestNavigation.reportStatus(
            "Create workspace failed: \(error.localizedDescription)")
        }
      }
    }
  }

  func removeRecentWorkspace(_ recent: RecentWorkspace) {
    do {
      try RecentWorkspaceStore().remove(recent)
      workspace.recentWorkspaces = RecentWorkspaceStore().load()
      let isCurrent =
        URL(fileURLWithPath: recent.path).standardizedFileURL
        == workspace.workspaceRoot?.standardizedFileURL
      if isCurrent {
        close()
      } else {
        requestNavigation.reportStatus("Removed \(recent.name) from recent workspaces")
      }
    } catch {
      requestNavigation.reportStatus(
        "Could not remove recent workspace: \(error.localizedDescription)")
    }
  }

  func clearRecentWorkspaces() {
    do {
      let store = RecentWorkspaceStore()
      for recent in workspace.recentWorkspaces {
        try store.remove(recent)
      }
      workspace.recentWorkspaces = []
      if workspace.workspaceRoot != nil {
        close()
      } else {
        UserDefaults.standard.set("", forKey: "biu.currentWorkspacePath")
        requestNavigation.reportStatus("Cleared recent workspaces")
      }
    } catch {
      requestNavigation.reportStatus(
        "Could not clear recent workspaces: \(error.localizedDescription)")
    }
  }

  func close() {
    stopActiveSessions()
    requestPersistence.flush()
    environmentEditor.flush()
    requestPersistence.cancelPendingSave()
    workspace.close()
    navigation.expandedCollections = []
    navigation.isWorkspaceExpanded = true
    navigation.selectedRequest = nil
    draft.persistedSignature = ""
    environment.reset()
    navigation.selection = nil
    navigation.dropTarget = nil
    UserDefaults.standard.set("", forKey: "biu.currentWorkspacePath")
    requestNavigation.reportStatus("Closed workspace")
  }

  func stopActiveSessions() {
    session.stopForRequestSwitch()
  }

  private func startWatching() {
    workspace.startWatching { [weak self] change in
      Task { @MainActor [weak self] in
        self?.handle(change)
      }
    }
  }

  private func handle(_ change: WorkspaceChange) {
    switch change {
    case .created:
      reloadWorkspaceContentsIfAvailable()
      requestNavigation.reportStatus("Workspace files changed")
    case .deleted(let path):
      reloadWorkspaceContentsIfAvailable()
      let changedURL = URL(fileURLWithPath: path).standardizedFileURL
      let selectedRequestPath = navigation.selectedRequest?.standardizedFileURL.path
      let changedPath = changedURL.path
      let selectedRequestWasDeleted = selectedRequestPath == changedPath
      let selectedRequestWasInDeletedCollection =
        selectedRequestPath?.hasPrefix(changedPath + "/") == true
      if selectedRequestWasDeleted || selectedRequestWasInDeletedCollection {
        stopActiveSessions()
        requestPersistence.cancelPendingSave()
        navigation.selectedRequest = nil
        navigation.selection = nil
        requestNavigation.reportStatus("The selected request was deleted externally")
      } else {
        requestNavigation.reportStatus("Workspace files changed")
      }
    case .modified(let path):
      handleModifiedFile(URL(fileURLWithPath: path).standardizedFileURL)
    }
  }

  private func handleModifiedFile(_ changedURL: URL) {
    if requestPersistence.isMatchingLocalWrite(at: changedURL) {
      if conflictURL?.standardizedFileURL == changedURL {
        conflictURL = nil
        isConflictAlertPresented = false
      }
      return
    }
    if changedURL == navigation.selectedRequest?.standardizedFileURL {
      if let diskRequest = try? WorkspaceStore().loadRequest(from: changedURL) {
        let diskSignature = draft.signature(for: diskRequest)
        let normalizedDiskSignature = normalizedSignature(for: diskRequest)
        if diskSignature == draft.persistedSignature
          || diskSignature == requestPersistence.editorSignature
          || normalizedDiskSignature == draft.persistedSignature
          || normalizedDiskSignature == requestPersistence.editorSignature
        {
          conflictURL = nil
          isConflictAlertPresented = false
          return
        }
        if !requestPersistence.isDirty {
          conflictURL = nil
          isConflictAlertPresented = false
          requestNavigation.load(changedURL)
          requestNavigation.reportStatus(
            String(localized: "Reloaded external changes", bundle: BiuLocalization.bundle))
          return
        }
      }
      conflictURL = changedURL
      isConflictAlertPresented = true
    } else if environmentEditor.isEnvironmentURL(changedURL),
      changedURL.deletingPathExtension().lastPathComponent == environment.name
    {
      if environment.drafts[environment.name] == nil {
        environmentEditor.loadVariables(named: environment.name)
      } else {
        environmentEditor.conflictName = environment.name
        environmentEditor.isConflictAlertPresented = true
      }
      requestNavigation.reportStatus("Environment changed: \(environment.name)")
    } else {
      requestNavigation.reportStatus(
        "External change detected: \(changedURL.lastPathComponent)")
    }
  }

  private func normalizedSignature(for request: RequestDocument) -> String? {
    let defaultUserAgent =
      UserDefaults.standard.string(forKey: "biu.request.defaultUserAgent")
      ?? BiuProductInfo.defaultUserAgent
    let tempDraft = RequestDraftState()
    guard (try? tempDraft.apply(request, defaultUserAgent: defaultUserAgent)) != nil else {
      return nil
    }
    return tempDraft.persistedSignature
  }

  private func reloadWorkspaceContentsIfAvailable() {
    guard let workspaceRoot = workspace.workspaceRoot else { return }
    try? workspace.reloadWorkspaceIndex(in: workspaceRoot)
    try? workspace.reloadEnvironmentNames(in: workspaceRoot)
    if !workspace.environmentNames.contains(environment.name) {
      environment.name = workspace.environmentNames.first ?? ""
    }
  }
}
