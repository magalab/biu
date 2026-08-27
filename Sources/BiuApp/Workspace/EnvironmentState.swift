import BiuCore
import Foundation
import Observation

@MainActor
@Observable
final class EnvironmentState {
  var name = ""
  var rows: [VariableRow] = []
  var drafts: [String: [VariableRow]] = [:]
  var persistedSignatures: [String: String] = [:]
  var loadedFor = ""

  @ObservationIgnored var saveTask: Task<Void, Never>?

  func configure(root: URL, names: [String], preferredName: String?) throws {
    saveTask?.cancel()
    saveTask = nil
    drafts = [:]
    persistedSignatures = [:]
    name = preferredName.flatMap { names.contains($0) ? $0 : nil } ?? names.first ?? ""
    rows = []
    loadedFor = ""
    try loadVariables(named: name, in: root)
  }

  func reset() {
    saveTask?.cancel()
    saveTask = nil
    name = ""
    rows = []
    drafts = [:]
    persistedSignatures = [:]
    loadedFor = ""
  }

  func loadVariables(named name: String, in root: URL) throws {
    guard !name.isEmpty else {
      rows = []
      loadedFor = ""
      return
    }
    if let draft = drafts[name] {
      loadedFor = name
      rows = draft
      return
    }

    do {
      let environment = try WorkspaceStore().loadEnvironment(
        from: environmentURL(named: name, in: root), name: name)
      let loadedRows = VariableRow.rows(from: environment.values)
      persistedSignatures[name] = signature(for: loadedRows)
      loadedFor = name
      rows = loadedRows
    } catch {
      rows = []
      loadedFor = name
      throw error
    }
  }

  func create(named name: String, using workspace: WorkspaceCoordinator) throws {
    try workspace.createEnvironment(named: name)
    drafts[name] = []
    persistedSignatures[name] = signature(for: [])
    self.name = name
    rows = []
    loadedFor = name
  }

  func delete(using workspace: WorkspaceCoordinator) throws {
    let deletedName = name
    guard !deletedName.isEmpty else { return }
    saveTask?.cancel()
    saveTask = nil
    try workspace.deleteEnvironment(named: deletedName)
    drafts.removeValue(forKey: deletedName)
    persistedSignatures.removeValue(forKey: deletedName)
    name = workspace.environmentNames.first ?? ""
    rows = []
    loadedFor = ""
    if let root = workspace.workspaceRoot {
      try? loadVariables(named: name, in: root)
    }
  }

  func save(
    named name: String, rows: [VariableRow], using workspace: WorkspaceCoordinator
  ) throws {
    try workspace.saveEnvironment(named: name, values: values(from: rows))
    persistedSignatures[name] = signature(for: rows)
    drafts[name] = nil
  }

  func signature(for rows: [VariableRow]) -> String {
    rows.map {
      "\($0.id.uuidString)\u{1f}\($0.name)\u{1f}\($0.value)"
    }.joined(separator: "\u{1e}")
  }

  func values(from rows: [VariableRow]) -> [String: String] {
    rows.reduce(into: [String: String]()) { values, row in
      let name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !name.isEmpty else { return }
      values[name] = row.value
    }
  }

  func environmentURL(named name: String, in root: URL) -> URL {
    root.appendingPathComponent("environments", isDirectory: true)
      .appendingPathComponent("\(name).toml")
  }

  func isEnvironmentURL(_ url: URL, in root: URL) -> Bool {
    let directory = root.appendingPathComponent("environments", isDirectory: true)
      .standardizedFileURL
    return url.pathExtension == "toml" && url.path.hasPrefix(directory.path + "/")
  }
}
