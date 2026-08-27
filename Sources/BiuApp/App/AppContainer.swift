import BiuCore
import Foundation
import Observation

/// The composition root for the main application window.
///
/// Feature objects remain separate so their responsibilities stay explicit. This container only
/// owns their lifetime and constructs the dependency graph in one place.
@MainActor
@Observable
final class AppContainer {
  var requestDraft: RequestDraftState
  var environment: EnvironmentState
  var session: RequestSessionCoordinator
  var workspace: WorkspaceCoordinator
  var navigationState: WorkspaceNavigationState
  var workspaceNavigation: WorkspaceNavigationCoordinator
  var requestPersistence: RequestEditorPersistenceCoordinator
  var environmentEditor: EnvironmentEditorCoordinator
  var requestArtifacts: RequestArtifactCoordinator
  var workspaceLifecycle: WorkspaceLifecycleCoordinator
  var requestBodyActions: RequestBodyActionCoordinator
  var requestExecution: RequestExecutionCoordinator

  init() {
    let requestDraft = RequestDraftState()
    let environment = EnvironmentState()
    let session = RequestSessionCoordinator()
    let workspace = WorkspaceCoordinator()
    let navigationState = WorkspaceNavigationState()
    let workspaceNavigation = WorkspaceNavigationCoordinator(
      workspace: workspace,
      navigation: navigationState,
      draft: requestDraft,
      session: session)
    let requestPersistence = RequestEditorPersistenceCoordinator(
      draft: requestDraft, workspace: workspace, navigation: workspaceNavigation)
    let environmentEditor = EnvironmentEditorCoordinator(
      state: environment, workspace: workspace, navigation: workspaceNavigation)
    let requestArtifacts = RequestArtifactCoordinator(
      draft: requestDraft,
      workspace: workspace,
      environment: environment,
      session: session,
      navigation: workspaceNavigation)
    let workspaceLifecycle = WorkspaceLifecycleCoordinator(
      workspace: workspace,
      environment: environment,
      navigation: navigationState,
      requestNavigation: workspaceNavigation,
      session: session,
      requestPersistence: requestPersistence,
      environmentEditor: environmentEditor,
      draft: requestDraft)
    let requestBodyActions = RequestBodyActionCoordinator(
      draft: requestDraft, workspace: workspace)
    let requestExecution = RequestExecutionCoordinator(
      draft: requestDraft,
      workspace: workspace,
      session: session,
      artifacts: requestArtifacts,
      navigation: workspaceNavigation)

    self.requestDraft = requestDraft
    self.environment = environment
    self.session = session
    self.workspace = workspace
    self.navigationState = navigationState
    self.workspaceNavigation = workspaceNavigation
    self.requestPersistence = requestPersistence
    self.environmentEditor = environmentEditor
    self.requestArtifacts = requestArtifacts
    self.workspaceLifecycle = workspaceLifecycle
    self.requestBodyActions = requestBodyActions
    self.requestExecution = requestExecution

    session.responseState.captureFullResponse =
      UserDefaults.standard.object(
        forKey: "biu.request.captureFullResponseByDefault") as? Bool ?? false
  }
}
