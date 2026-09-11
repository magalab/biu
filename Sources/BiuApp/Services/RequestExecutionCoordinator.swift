import BiuCore
import Foundation
import Observation

enum RequestConfirmation: Equatable {
  case production
  case mqttPublish(sessionID: UUID)
}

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

  var confirmation: RequestConfirmation?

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
    guard !session.isBusy else { return }
    let environmentName = artifacts.environment.name
    let request = draft.currentRequest()
    if request.requestProtocol == .grpc,
      let callType = request.grpc?.callType,
      !callType.isSupportedByCurrentClient
    {
      navigation.reportStatus(
        String(
          localized:
            "This gRPC call type is not supported. Unary, client-streaming and server-streaming calls are supported."
        )
      )
      return
    }
    if confirmsProductionRequests,
      EnvironmentSafety().requiresConfirmation(
        environmentName: environmentName, request: request)
    {
      confirmation = .production
    } else {
      start()
    }
  }

  func start() {
    guard !session.isBusy else { return }
    confirmation = nil
    do {
      try session.start(request: draft.currentRequest(), context: requestSessionContext())
    } catch {
      session.reportStatus(error.localizedDescription)
      navigation.reportStatus(error.localizedDescription)
    }
  }

  func requestMQTTPublish() {
    guard session.mqttSession.canPublish else { return }
    if confirmsProductionRequests,
      session.mqttSession.isProductionSession
    {
      confirmation = .mqttPublish(sessionID: session.mqttSession.sessionID)
    } else {
      confirmation = nil
      session.mqttSession.publishComposerMessage()
    }
  }

  func confirmMQTTPublish() {
    guard case .mqttPublish(let confirmationSessionID) = confirmation else { return }
    confirmation = nil
    session.mqttSession.publishComposerMessage(
      confirmedForSessionID: confirmationSessionID)
  }

  func cancel() {
    guard session.isBusy else { return }
    confirmation = nil
    session.cancel()
    navigation.reportStatus("Cancelling…")
  }

  func stop() {
    confirmation = nil
    guard session.isBusy else { return }
    session.cancel()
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
      captureFullResponse: draft.requestProtocol == .grpc || draft.requestProtocol == .mqtt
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
