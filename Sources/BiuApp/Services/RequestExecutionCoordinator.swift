import BiuCore
import Foundation
import Observation

/// Owns the user-facing request execution flow.
///
/// RequestSessionCoordinator runs the protocol-specific sessions. This layer decides when a
/// request may start, presents the production safeguard, builds the runtime context, and exposes
/// the actions used by the main window.
@MainActor
@Observable
final class RequestExecutionCoordinator {
  let draft: RequestDraftState
  let workspace: WorkspaceCoordinator
  let session: RequestSessionCoordinator
  let artifacts: RequestArtifactCoordinator
  let navigation: WorkspaceNavigationCoordinator

  var isProductionConfirmationPresented = false

  init(
    draft: RequestDraftState,
    workspace: WorkspaceCoordinator,
    session: RequestSessionCoordinator,
    artifacts: RequestArtifactCoordinator,
    navigation: WorkspaceNavigationCoordinator
  ) {
    self.draft = draft
    self.workspace = workspace
    self.session = session
    self.artifacts = artifacts
    self.navigation = navigation
  }

  func requestSend() {
    let environmentName = artifacts.environment.name
    let request = draft.currentRequest()
    if request.requestProtocol == .grpc,
      let callType = request.grpc?.callType,
      callType != .unary && callType != .serverStreaming
    {
      navigation.reportStatus(
        "This gRPC call type is not supported. Unary and server-streaming calls are supported.")
      return
    }
    if confirmsProductionRequests,
      EnvironmentSafety().requiresConfirmation(
        environmentName: environmentName, request: request)
    {
      isProductionConfirmationPresented = true
    } else {
      start()
    }
  }

  func start() {
    guard !session.isSending else { return }
    do {
      try session.start(request: draft.currentRequest(), context: requestSessionContext())
    } catch {
      session.reportStatus(error.localizedDescription)
      navigation.reportStatus(error.localizedDescription)
    }
  }

  func cancel() {
    guard session.isSending else { return }
    session.cancel()
    navigation.reportStatus("Cancelling…")
  }

  func stop() {
    session.cancel()
    session.stopStreamingSessions()
    navigation.reportStatus("Cancelling…")
  }

  func clearSessionCookies() {
    session.clearSessionCookies()
    navigation.reportStatus("Cleared session cookies")
  }

  private func requestSessionContext() throws -> RequestSessionContext {
    RequestSessionContext(
      environment: try artifacts.activeEnvironment(),
      environmentName: artifacts.environment.name,
      manifest: workspace.manifest,
      workspaceRoot: workspace.workspaceRoot,
      proxy: workspace.proxyConfiguration,
      timeout: requestTimeout,
      maxResponseBytes: maxResponseBytes,
      captureFullResponse: draft.requestProtocol == .grpc
        ? false : session.responseState.captureFullResponse)
  }

  private var confirmsProductionRequests: Bool {
    UserDefaults.standard.object(forKey: "biu.request.confirmProduction") as? Bool ?? true
  }

  private var requestTimeout: Double {
    UserDefaults.standard.object(forKey: "biu.request.timeout") as? Double ?? 30.0
  }

  private var maxResponseBytes: Int {
    UserDefaults.standard.object(forKey: "biu.request.maxResponseBytes") as? Int
      ?? 10 * 1024 * 1024
  }
}
