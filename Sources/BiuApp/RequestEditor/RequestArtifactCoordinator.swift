import AppKit
import BiuCore
import Foundation
import Observation

/// Handles request-related artifacts and diagnostics outside the editor's live state.
///
/// Exporting cURL, comparing an externally changed request, preserving a recovery copy, and
/// saving a captured response are all request actions, but none belong to the editor view itself.
@MainActor
@Observable
final class RequestArtifactCoordinator {
  let draft: RequestDraftState
  let workspace: WorkspaceCoordinator
  let environment: EnvironmentState
  let session: RequestSessionCoordinator
  let navigation: WorkspaceNavigationCoordinator

  var isComparePresented = false
  var comparisonText = ""

  init(
    draft: RequestDraftState,
    workspace: WorkspaceCoordinator,
    environment: EnvironmentState,
    session: RequestSessionCoordinator,
    navigation: WorkspaceNavigationCoordinator
  ) {
    self.draft = draft
    self.workspace = workspace
    self.environment = environment
    self.session = session
    self.navigation = navigation
  }

  var canSaveCapturedResponse: Bool {
    session.canSaveCapturedResponse()
  }

  func copyAsCurl() {
    do {
      let keychain = KeychainSecretStore()
      let secretValues = SecretValueCollector()
      let selectedManifest = workspace.manifest
      let selectedEnvironmentName = environment.name
      let request = draft.currentRequest()
      let activeEnvironment = try activeEnvironment()
      let secretLookup: VariableResolver.SecretLookup = { name in
        guard let selectedManifest, !selectedEnvironmentName.isEmpty else { return nil }
        return secretValues.lookup(name) {
          keychain.get(
            workspaceID: selectedManifest.id, environment: selectedEnvironmentName, name: $0)
        }
      }
      let curl: String
      if request.requestProtocol == .graphql {
        let prepared = try GraphQLRequestPreparer().prepare(
          request, environment: activeEnvironment, secretLookup: secretLookup,
          fileBaseURL: workspace.workspaceRoot)
        curl = CurlExporter().export(prepared.request, secretValues: secretValues.values)
      } else {
        let prepared = try RequestPreparer().prepare(
          request, environment: activeEnvironment, secretLookup: secretLookup,
          fileBaseURL: workspace.workspaceRoot)
        curl = CurlExporter().export(prepared, secretValues: secretValues.values)
      }
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(curl, forType: .string)
      navigation.reportStatus("Copied cURL command")
    } catch {
      navigation.reportStatus("Copy cURL failed: \(error.localizedDescription)")
    }
  }

  func compareConflict(at url: URL) {
    do {
      let store = WorkspaceStore()
      let disk = store.renderRequest(try store.loadRequest(from: url), redacted: true)
      let editorSummary = store.renderRequest(draft.currentRequest(), redacted: true)
      comparisonText =
        "ON DISK\n========\n\(disk)\n\nCURRENT EDITOR\n==============\n\(editorSummary)"
      isComparePresented = true
    } catch {
      navigation.reportStatus("Compare failed: \(error.localizedDescription)")
    }
  }

  @discardableResult
  func keepMine(after url: URL) -> Bool {
    do {
      let disk = try String(contentsOf: url, encoding: .utf8)
      let recovery = try WorkspaceStore().writeRecoveryCopy(content: disk, for: url)
      try WorkspaceStore().writeRequest(draft.currentRequest(), to: url)
      workspace.markLocalMutation()
      navigation.reportStatus("Kept local edits; recovery copy: \(recovery.lastPathComponent)")
      return true
    } catch {
      navigation.reportStatus("Keep Mine failed: \(error.localizedDescription)")
      return false
    }
  }

  func saveFullResponse() async {
    guard let workspaceRoot = workspace.workspaceRoot else {
      navigation.reportStatus("Open a workspace before saving a full response")
      return
    }
    guard session.canSaveCapturedResponse() else {
      navigation.reportStatus("No full response is available; send the request again")
      return
    }
    do {
      let output = try session.saveFullResponse(to: workspaceRoot, requestID: draft.requestID)
      navigation.reportStatus("Saved full response to \(output.path)")
    } catch is CancellationError {
      navigation.reportStatus("Full response save cancelled")
    } catch {
      navigation.reportStatus("Full response save failed: \(error.localizedDescription)")
    }
  }

  func activeEnvironment() throws -> BiuCore.Environment? {
    guard let workspaceRoot = workspace.workspaceRoot, !environment.name.isEmpty else {
      return nil
    }
    if environment.loadedFor == environment.name {
      return BiuCore.Environment(
        name: environment.name,
        values: environment.values(from: environment.rows))
    }
    let url = workspaceRoot.appendingPathComponent("environments")
      .appendingPathComponent("\(environment.name).toml")
    return try WorkspaceStore().loadEnvironment(from: url, name: environment.name)
  }
}
