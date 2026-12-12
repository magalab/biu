import BiuCore
import Foundation
import Observation

/// Coordinates environment editing UI with the persisted environment state.
///
/// `EnvironmentState` remains the data/persistence model. This layer owns the transient
/// dialogs, conflict state, debounced saves, and navigation changes caused by environment edits.
@MainActor
@Observable
final class EnvironmentEditorCoordinator {
  let state: EnvironmentState
  let workspace: WorkspaceCoordinator
  let navigation: WorkspaceNavigationCoordinator

  var isNewEnvironmentPresented = false
  var newEnvironmentName = ""
  var isDeleteEnvironmentPresented = false
  var conflictName = ""
  var isConflictAlertPresented = false

  init(
    state: EnvironmentState,
    workspace: WorkspaceCoordinator,
    navigation: WorkspaceNavigationCoordinator
  ) {
    self.state = state
    self.workspace = workspace
    self.navigation = navigation
  }

  func loadVariables(named name: String) {
    guard let workspaceRoot = workspace.workspaceRoot, !name.isEmpty else {
      state.rows = []
      state.loadedFor = ""
      return
    }
    do {
      try state.loadVariables(named: name, in: workspaceRoot)
    } catch {
      navigation.reportStatus("Load environment failed: \(error.localizedDescription)")
    }
  }

  func handleRowsChanged(_ newRows: [VariableRow]) {
    guard !state.name.isEmpty, state.loadedFor == state.name else { return }
    state.drafts[state.name] = newRows
    let name = state.name
    let signature = state.signature(for: newRows)
    guard signature != state.persistedSignatures[name] else { return }
    state.saveTask?.cancel()
    state.saveTask = Task { @MainActor [weak self] in
      do {
        try await Task.sleep(for: .milliseconds(450))
      } catch {
        return
      }
      guard !Task.isCancelled, let self else { return }
      _ = self.save(named: name, rows: newRows, updateStatus: false)
    }
  }

  func prepareNew() {
    newEnvironmentName = ""
    isNewEnvironmentPresented = true
  }

  func prepareDelete() {
    guard !state.name.isEmpty else { return }
    isDeleteEnvironmentPresented = true
  }

  func create() {
    let name = newEnvironmentName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard workspace.workspaceRoot != nil else {
      navigation.reportStatus("Open a workspace before creating an environment")
      return
    }
    do {
      try state.create(named: name, using: workspace)
      navigation.navigation.selection = .environment(name)
      newEnvironmentName = ""
      isNewEnvironmentPresented = false
      navigation.reportStatus("Created environment \(name)")
    } catch {
      navigation.reportStatus("Create environment failed: \(error.localizedDescription)")
    }
  }

  func delete() {
    let deletedName = state.name
    guard let workspaceRoot = workspace.workspaceRoot, !deletedName.isEmpty else {
      isDeleteEnvironmentPresented = false
      return
    }
    let deletedSecretNames =
      (workspace.environments.first { $0.name == deletedName }?.secretNames ?? [])
      + state.rows.filter(\.isSecret).map(\.name)
    let workspaceID = workspace.manifest?.id
    do {
      try state.delete(using: workspace)
      if let workspaceID, !deletedSecretNames.isEmpty {
        try? KeychainSecretStore().deleteAll(
          workspaceID: workspaceID, environment: deletedName,
          names: Array(Set(deletedSecretNames)))
      }
      navigation.navigation.selection =
        state.name.isEmpty
        ? .workspace(workspaceRoot.standardizedFileURL)
        : .environment(state.name)
      isDeleteEnvironmentPresented = false
      navigation.reportStatus("Deleted environment \(deletedName)")
    } catch {
      isDeleteEnvironmentPresented = false
      navigation.reportStatus("Delete environment failed: \(error.localizedDescription)")
    }
  }

  @discardableResult
  func save(
    named name: String,
    rows: [VariableRow],
    updateStatus: Bool = true,
    allowConflict: Bool = false
  ) -> Bool {
    guard workspace.workspaceRoot != nil, !name.isEmpty else { return false }
    guard allowConflict || conflictName != name else {
      navigation.reportStatus("Environment conflict unresolved: \(name)")
      isConflictAlertPresented = true
      return false
    }
    do {
      try state.save(named: name, rows: rows, using: workspace)
      if updateStatus { navigation.reportStatus("Saved environment \(name)") }
      return true
    } catch {
      navigation.reportStatus("Save environment failed: \(error.localizedDescription)")
      return false
    }
  }

  func flush() {
    state.saveTask?.cancel()
    state.saveTask = nil
    guard !state.name.isEmpty,
      state.signature(for: state.rows) != state.persistedSignatures[state.name]
    else { return }
    _ = save(named: state.name, rows: state.rows, updateStatus: false)
  }

  func resolveConflict(reload: Bool) {
    let name = conflictName
    guard workspace.workspaceRoot != nil, !name.isEmpty else { return }
    var didResolve = true
    if reload {
      state.drafts.removeValue(forKey: name)
      state.persistedSignatures.removeValue(forKey: name)
      if state.name == name { loadVariables(named: name) }
    } else {
      let rows = state.drafts[name] ?? (state.name == name ? state.rows : [])
      didResolve = save(named: name, rows: rows, updateStatus: false, allowConflict: true)
    }
    guard didResolve else { return }
    conflictName = ""
    isConflictAlertPresented = false
  }

  func deferConflictResolution() {
    guard !conflictName.isEmpty else { return }
    navigation.reportStatus("Environment conflict unresolved: \(conflictName)")
  }

  func isEnvironmentURL(_ url: URL) -> Bool {
    guard let workspaceRoot = workspace.workspaceRoot else { return false }
    return state.isEnvironmentURL(url, in: workspaceRoot)
  }

  func values(from rows: [VariableRow]) -> [String: String] {
    state.values(from: rows)
  }
}
