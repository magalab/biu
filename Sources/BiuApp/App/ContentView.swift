import AppKit
import BiuCore
import Foundation
import SwiftUI

public struct ContentView: View {
  private static let sidebarWidth: CGFloat = 288
  private static let sidebarTreeIndent: CGFloat = 13
  private var appLanguage: BiuLanguagePreference {
    BiuLanguagePreference(rawValue: languageRaw) ?? .system
  }

  private var appAppearance: BiuAppearancePreference {
    BiuAppearancePreference(rawValue: appearanceRaw) ?? .system
  }

  private var appLocale: Locale {
    BiuAppEnvironment.locale(for: appLanguage)
  }

  @SwiftUI.Environment(\.openWindow) private var openWindow
  @SwiftUI.Environment(\.sqliteLabLaunchState) private var sqliteLabLaunchState

  private var appColorScheme: ColorScheme? {
    BiuAppEnvironment.colorScheme(for: appAppearance)
  }

  private var effectiveColorScheme: ColorScheme {
    switch appAppearance {
    case .system: return colorScheme
    case .light: return .light
    case .dark: return .dark
    }
  }

  private var theme: BiuTheme {
    BiuTheme(colorScheme: effectiveColorScheme)
  }

  private var accent: Color { theme.accent }
  private var accentSoft: Color { theme.accentSoft }
  private var editorBackground: Color { theme.editorBackground }
  private var sidebarBackground: Color { theme.sidebarBackground }
  private var surface: Color { theme.surface }
  private var surfaceRaised: Color { theme.surfaceRaised }
  private var inputSurface: Color { theme.inputSurface }
  private var borderColor: Color { theme.borderColor }
  private var dividerColor: Color { theme.dividerColor }

  @State private var container = AppContainer()
  @State private var isCommandPalettePresented = false
  @State private var shouldOpenSQLiteDatabaseAfterCommandPaletteDismissal = false
  @State private var isDeveloperToolsPresented = false
  @State private var commandPaletteMode: CommandPaletteMode = .commands
  @State private var isImporterPresented = false
  @State private var sidebarVisibility: NavigationSplitViewVisibility = .all

  private var requestDraft: RequestDraftState { container.requestDraft }
  private var environmentState: EnvironmentState { container.environment }
  private var sessionCoordinator: RequestSessionCoordinator { container.session }
  private var workspaceNavigation: WorkspaceNavigationCoordinator {
    container.workspaceNavigation
  }
  private var requestPersistence: RequestEditorPersistenceCoordinator {
    container.requestPersistence
  }
  private var environmentEditor: EnvironmentEditorCoordinator {
    container.environmentEditor
  }
  private var requestArtifacts: RequestArtifactCoordinator {
    container.requestArtifacts
  }
  private var workspaceLifecycle: WorkspaceLifecycleCoordinator {
    container.workspaceLifecycle
  }
  private var requestBodyActions: RequestBodyActionCoordinator {
    container.requestBodyActions
  }
  private var requestExecution: RequestExecutionCoordinator {
    container.requestExecution
  }
  private var workspaceCoordinator: WorkspaceCoordinator { container.workspace }
  private var navigationState: WorkspaceNavigationState { container.navigationState }

  private var method: HTTPMethod {
    requestDraft.method
  }

  private var requestProtocol: RequestProtocol {
    requestDraft.requestProtocol
  }

  private var rpcMethodPath: String? {
    requestDraft.grpc.methodPath
  }

  private var environmentName: String {
    environmentState.name
  }

  private var activeEnvironmentForRequestEditor: BiuCore.Environment? {
    guard !environmentName.isEmpty, environmentState.loadedFor == environmentName else {
      return nil
    }
    return BiuCore.Environment(
      name: environmentName, values: environmentState.values(from: environmentState.rows))
  }

  private var responseState: ResponseState {
    sessionCoordinator.responseState
  }

  @AppStorage("biu.language") private var languageRaw = BiuLanguagePreference.system.rawValue
  @AppStorage("biu.appearance") private var appearanceRaw = BiuAppearancePreference.system.rawValue
  @AppStorage("biu.request.defaultUserAgent")
  private var defaultUserAgent = BiuProductInfo.defaultUserAgent
  @AppStorage("biu.request.captureFullResponseByDefault")
  private var captureFullResponseByDefault = false
  @SwiftUI.Environment(\.colorScheme) private var colorScheme

  public init() {}

  public var body: some View {
    ContentViewWindowLayer(
      content: {
        ContentViewPresentationLayer(
          content: { workspaceContent },
          isImporterPresented: $isImporterPresented,
          isConflictAlertPresented: $container.workspaceLifecycle.isConflictAlertPresented,
          isEnvironmentConflictAlertPresented: $container.environmentEditor
            .isConflictAlertPresented,
          isRenameRequestPresented: $container.workspaceNavigation.isRenameRequestPresented,
          renameRequestName: $container.workspaceNavigation.renameRequestName,
          isNewCollectionPresented: $container.navigationState.isNewCollectionPresented,
          newCollectionName: $container.navigationState.newCollectionName,
          confirmation: $container.requestExecution.confirmation,
          deleteAllPresented: $container.requestBodyActions.isDeleteAllPresented,
          isComparePresented: $container.requestArtifacts.isComparePresented,
          isCommandPalettePresented: $isCommandPalettePresented,
          isNewEnvironmentPresented: $container.environmentEditor.isNewEnvironmentPresented,
          isDeleteEnvironmentPresented: $container.environmentEditor.isDeleteEnvironmentPresented,
          newEnvironmentName: $container.environmentEditor.newEnvironmentName,
          captureFullResponseByDefault: $captureFullResponseByDefault,
          environmentName: $container.environment.name,
          environmentRows: $container.environment.rows,
          deleteCollectionPresented: $container.navigationState.isDeleteCollectionPresented,
          deleteRequestPresented: $container.navigationState.isDeleteRequestPresented,
          comparisonText: requestArtifacts.comparisonText,
          method: method,
          requestEditorSignature: requestEditorSignature,
          requestProtocol: requestProtocol,
          rpcMethodPath: rpcMethodPath,
          commandPalette: { commandPalette },
          onCommandPaletteDismissed: {
            guard shouldOpenSQLiteDatabaseAfterCommandPaletteDismissal else { return }
            shouldOpenSQLiteDatabaseAfterCommandPaletteDismissal = false
            openSQLiteDatabase()
          },
          accent: accent,
          surfaceRaised: surfaceRaised,
          inputSurface: inputSurface,
          borderColor: borderColor,
          onImportResult: handleImportResult,
          onReloadConflict: reloadConflict,
          onCompareConflict: compareConflict,
          onKeepMineAfterConflict: keepMineAfterConflict,
          onCancelConflict: {
            workspaceLifecycle.conflictURL = nil
            workspaceLifecycle.isConflictAlertPresented = false
          },
          onReloadEnvironmentConflict: { environmentEditor.resolveConflict(reload: true) },
          onKeepEnvironmentConflict: { environmentEditor.resolveConflict(reload: false) },
          onCancelEnvironmentConflict: environmentEditor.deferConflictResolution,
          onRenameRequest: {
            requestPersistence.flush()
            workspaceNavigation.renameRequest()
          },
          onCancelRenameRequest: workspaceNavigation.cancelRename,
          onCreateCollection: {
            workspaceNavigation.createCollection(
              name: navigationState.newCollectionName,
              parent: navigationState.newCollectionParent)
          },
          onCancelCreateCollection: { navigationState.newCollectionParent = nil },
          onDeleteCollection: {
            if let collection = navigationState.collectionToDelete {
              requestPersistence.flush()
              workspaceNavigation.deleteCollection(collection)
            }
          },
          onCancelDeleteCollection: { navigationState.collectionToDelete = nil },
          onDeleteRequest: {
            if let request = navigationState.requestToDelete {
              requestPersistence.flush()
              workspaceNavigation.deleteRequest(request)
            }
          },
          onCancelDeleteRequest: { navigationState.requestToDelete = nil },
          onStartSend: requestExecution.start,
          onConfirmMQTTPublish: requestExecution.confirmMQTTPublish,
          onDeleteAll: requestBodyActions.deleteAllFields,
          onCancelDeleteAll: { requestBodyActions.deleteAllTarget = nil },
          onDismissComparison: { requestArtifacts.isComparePresented = false },
          onCreateEnvironment: environmentEditor.create,
          onDeleteEnvironment: environmentEditor.delete,
          onExit: requestExecution.cancel,
          onCaptureFullResponseChanged: { responseState.captureFullResponse = $0 },
          onEnvironmentNameChanged: environmentEditor.loadVariables(named:),
          onEnvironmentRowsChanged: environmentEditor.handleRowsChanged,
          onRequestSignatureChanged: handleRequestSignatureChanged,
          onSceneBackground: flushSavesForBackground,
          onClearSessionCookies: requestExecution.clearSessionCookies,
          onShowResponseSearch: { responseState.isSearchPresented = true },
          onShowCommandPalette: { showCommandPalette(.commands) },
          onShowRequestPicker: { showCommandPalette(.requests) },
          onCreateRequest: {
            guard workspaceCoordinator.workspaceRoot != nil else { return }
            let targetCollection: URL? =
              switch navigationState.selection {
              case .collection(let url): url
              case .request(let url): url.deletingLastPathComponent()
              default: nil
              }
            workspaceNavigation.createRequest(
              in: targetCollection, requestProtocol: .http, defaultUserAgent: defaultUserAgent)
          },
          onToggleSidebar: {
            withAnimation(.easeInOut(duration: 0.18)) {
              sidebarVisibility = sidebarVisibility == .detailOnly ? .all : .detailOnly
            }
          },
          onFocusURLBar: {
            NotificationCenter.default.post(name: .biuFocusURLField, object: nil)
          },
          onCopyAsCurl: {
            guard navigationState.selectedRequest != nil else { return }
            requestArtifacts.copyAsCurl()
          }
        )
        .tint(accent)
      },
      appLocale: appLocale,
      appColorScheme: appColorScheme,
      appearanceRaw: $appearanceRaw,
      onShowDeveloperTools: { isDeveloperToolsPresented = true },
      onOpenSQLiteDatabase: openSQLiteDatabase,
      onRestoreWorkspace: workspaceLifecycle.restoreWorkspaceOnLaunch,
      onDisappear: {
        flushRequestSave()
        flushEnvironmentSave()
        sessionCoordinator.shutdown()
        workspaceCoordinator.stopWatching()
      }
    )
    .sheet(isPresented: $isDeveloperToolsPresented) {
      ToolboxView(
        onImportRequest: handleImportedRequest)
    }
    .onChange(of: navigationState.selectedRequest) { _, newRequest in
      if workspaceLifecycle.conflictURL?.standardizedFileURL != newRequest?.standardizedFileURL {
        workspaceLifecycle.conflictURL = nil
        workspaceLifecycle.isConflictAlertPresented = false
      }
    }
  }

  private var workspaceContent: some View {
    WorkspaceContentView(
      navigation: navigationState,
      environment: environmentState,
      sidebarVisibility: $sidebarVisibility,
      workspace: workspaceCoordinator,
      workspaceNavigation: workspaceNavigation,
      workspaceLifecycle: workspaceLifecycle,
      environmentEditor: environmentEditor,
      requestPersistence: requestPersistence,
      requestEditor: requestEditor,
      defaultUserAgent: defaultUserAgent,
      onOpenOtherWorkspace: { isImporterPresented = true },
      sidebarBackground: sidebarBackground,
      editorBackground: editorBackground,
      surface: surface,
      surfaceRaised: surfaceRaised,
      inputSurface: inputSurface,
      dividerColor: dividerColor,
      accent: accent,
      treeIndent: Self.sidebarTreeIndent,
      sidebarWidth: Self.sidebarWidth
    )
  }

  private func openSQLiteDatabase() {
    let panel = SQLiteDatabaseFileDialog.openPanel(locale: appLocale)
    guard panel.runModal() == .OK, let url = panel.url else { return }

    sqliteLabLaunchState?.requestOpen(at: url)
    openWindow(id: "sqlite-lab")
  }

  private func handleImportResult(_ result: Result<[URL], Error>) {
    do {
      let url = try result.get().first
      guard let url else { return }
      workspaceLifecycle.open(at: url)
    } catch {
      workspaceNavigation.reportStatus(error.localizedDescription)
    }
  }

  private func reloadConflict() {
    if let conflictURL = workspaceLifecycle.conflictURL {
      requestPersistence.flush()
      workspaceNavigation.load(conflictURL)
    }
    workspaceLifecycle.conflictURL = nil
  }

  private func handleRequestSignatureChanged(_ newSignature: String) {
    requestPersistence.handleSignatureChanged(newSignature)
  }

  private func flushSavesForBackground() {
    flushRequestSave()
    flushEnvironmentSave()
  }

  private var requestEditorStyle: RequestEditorStyle {
    RequestEditorStyle(
      editorBackground: editorBackground,
      surface: surface,
      surfaceRaised: surfaceRaised,
      inputSurface: inputSurface,
      accentSoft: accentSoft,
      borderColor: borderColor,
      dividerColor: dividerColor,
      accent: accent)
  }

  private var requestEditorActions: RequestEditorActions {
    RequestEditorActions(
      onURLChanged: syncEndpointURLIfChanged,
      onSelectMethod: selectMethod,
      onSave: { save() },
      onSend: requestExecution.requestSend,
      onStop: requestExecution.stop,
      onCopyAsCurl: requestArtifacts.copyAsCurl,
      onDeleteAllQueryParameters: {
        requestBodyActions.deleteAllTarget = .queryParameters
      },
      onDeleteAllHeaders: {
        requestBodyActions.deleteAllTarget = .headers
      },
      onDeleteAllFormFields: {
        requestBodyActions.deleteAllTarget = .formFields
      },
      onDeleteAllMultipartParts: {
        requestBodyActions.deleteAllTarget = .multipartParts
      },
      onChooseMultipartFile: requestBodyActions.chooseMultipartFile,
      onSaveFullResponse: {
        Task { @MainActor in await requestArtifacts.saveFullResponse() }
      },
      onMQTTPublish: requestExecution.requestMQTTPublish,
      onEditorMessage: workspaceNavigation.reportStatus)
  }

  private var requestEditor: some View {
    RequestEditorContainerView(
      draft: requestDraft,
      response: sessionCoordinator.responseState,
      session: sessionCoordinator,
      requestTab: $container.workspaceNavigation.requestTab,
      request: requestDraft.currentRequest(),
      environment: activeEnvironmentForRequestEditor,
      manifest: workspaceCoordinator.manifest,
      environmentName: environmentName,
      workspaceRoot: workspaceCoordinator.workspaceRoot,
      proxy: workspaceCoordinator.proxyConfiguration,
      proxyConfigured: workspaceCoordinator.proxyConfiguration != nil,
      workspaceAvailable: workspaceCoordinator.workspaceRoot != nil,
      canSaveFullResponse: requestArtifacts.canSaveCapturedResponse,
      style: requestEditorStyle,
      actions: requestEditorActions)
  }

  private var commandPalette: some View {
    CommandPaletteView(
      requests: workspaceCoordinator.requests,
      mode: commandPaletteMode,
      hasWorkspace: workspaceCoordinator.workspaceRoot != nil,
      hasSelectedRequest: navigationState.selectedRequest != nil,
      accent: accent,
      onDismiss: { isCommandPalettePresented = false },
      onCreateWorkspace: workspaceLifecycle.createWorkspace,
      onOpenWorkspace: { isImporterPresented = true },
      onCreateRequest: {
        flushRequestSave()
        workspaceNavigation.createRequest(
          in: nil, requestProtocol: .http, defaultUserAgent: defaultUserAgent)
      },
      onSave: { save() },
      onSend: requestExecution.requestSend,
      onOpenDeveloperTools: { isDeveloperToolsPresented = true },
      onOpenSQLiteDatabase: {
        shouldOpenSQLiteDatabaseAfterCommandPaletteDismissal = true
        isCommandPalettePresented = false
      },
      onSelectRequest: { request in
        workspaceNavigation.selectRequest(request, flushPendingSave: flushRequestSave)
      })
  }

  private func showCommandPalette(_ mode: CommandPaletteMode) {
    commandPaletteMode = mode
    isCommandPalettePresented = true
  }

  private func handleImportedRequest(_ request: RequestDocument) {
    do {
      let destination = try workspaceCoordinator.importRequest(request)
      isDeveloperToolsPresented = false
      workspaceNavigation.selectRequest(destination, flushPendingSave: flushRequestSave)
      let format = String(localized: "Imported %@", locale: appLocale)
      workspaceNavigation.reportStatus(
        String(format: format, request.name))
    } catch {
      let format = String(localized: "Import failed: %@", locale: appLocale)
      workspaceNavigation.reportStatus(
        String(format: format, error.localizedDescription))
    }
  }

  private func flushEnvironmentSave() {
    environmentEditor.flush()
  }

  private var requestEditorSignature: String {
    requestPersistence.editorSignature
  }

  private func syncEndpointURLIfChanged() {
    requestPersistence.syncEndpointURLIfChanged()
  }

  private func selectMethod(_ newMethod: HTTPMethod) {
    requestPersistence.selectMethod(newMethod)
  }

  private func save(methodOverride: HTTPMethod? = nil) {
    requestPersistence.save(methodOverride: methodOverride)
  }

  private func flushRequestSave() {
    requestPersistence.flush()
  }

  private func compareConflict() {
    guard let conflictURL = workspaceLifecycle.conflictURL else { return }
    requestArtifacts.compareConflict(at: conflictURL)
  }

  private func keepMineAfterConflict() {
    guard let conflictURL = workspaceLifecycle.conflictURL else { return }
    if requestArtifacts.keepMine(after: conflictURL) {
      workspaceLifecycle.conflictURL = nil
    }
  }
}
