import AppKit
import BiuCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers

public struct ContentView: View {
  private enum DeleteAllTarget {
    case queryParameters
    case headers
    case formFields
    case multipartParts
  }

  private static let accent = Color(red: 0.48, green: 0.40, blue: 0.72)
  private static let sidebarWidth: CGFloat = 288
  private static let sidebarTreeIndent: CGFloat = 24
  private var appLanguage: BiuLanguagePreference {
    BiuLanguagePreference(rawValue: languageRaw) ?? .system
  }

  private var appAppearance: BiuAppearancePreference {
    BiuAppearancePreference(rawValue: appearanceRaw) ?? .system
  }

  private var appLocale: Locale {
    if let identifier = appLanguage.localeIdentifier {
      return Locale(identifier: identifier)
    }
    return .current
  }

  private var appColorScheme: ColorScheme? {
    switch appAppearance {
    case .system: return nil
    case .light: return .light
    case .dark: return .dark
    }
  }

  private var effectiveColorScheme: ColorScheme {
    switch appAppearance {
    case .system: return colorScheme
    case .light: return .light
    case .dark: return .dark
    }
  }

  private var accentSoft: Color {
    effectiveColorScheme == .dark
      ? Color(red: 0.32, green: 0.28, blue: 0.48)
      : Color(red: 0.82, green: 0.78, blue: 0.96)
  }

  private var editorBackground: Color {
    effectiveColorScheme == .dark
      ? Color(red: 0.08, green: 0.08, blue: 0.09)
      : Color(red: 0.94, green: 0.945, blue: 0.96)
  }

  private var sidebarBackground: Color {
    effectiveColorScheme == .dark
      ? Color(red: 0.11, green: 0.11, blue: 0.12)
      : Color(red: 0.965, green: 0.97, blue: 0.98)
  }

  private var surface: Color {
    effectiveColorScheme == .dark
      ? Color(red: 0.13, green: 0.13, blue: 0.14)
      : Color(red: 0.91, green: 0.915, blue: 0.93)
  }

  private var surfaceRaised: Color {
    effectiveColorScheme == .dark
      ? Color(red: 0.17, green: 0.17, blue: 0.18)
      : Color.white
  }

  private var inputSurface: Color {
    effectiveColorScheme == .dark
      ? Color(red: 0.105, green: 0.105, blue: 0.115)
      : Color.white
  }

  private var borderColor: Color {
    effectiveColorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.12)
  }

  private var dividerColor: Color {
    effectiveColorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08)
  }

  @State private var url = "https://example.com"
  @State private var endpointURL = "https://example.com"
  @State private var queryParameters: [QueryParameter] = []
  @State private var queryDocument = URLQueryDocument(baseURL: "https://example.com")
  @State private var requestProtocol: RequestProtocol = .http
  @State private var webSocketSubprotocolsText = ""
  @State private var method = HTTPMethod.get
  @State private var requestID = BiuID.uuidv7()
  @State private var requestName = "Scratch"
  @State private var headers: [HeaderField] = []
  @State private var bodyText = ""
  @State private var bodyMode = BodyMode.none
  @State private var bodyContentType = ""
  @State private var formFields: [FormField] = []
  @State private var multipartParts: [MultipartPart] = []
  @State private var jsonEditorMode = JSONEditorMode.raw
  @State private var jsonBuilderItems: [JSONBuilderItem] = []
  @State private var jsonBuilderSupported = false
  @State private var requestAuth = AuthDefinition()
  @State private var requestVariableRows: [VariableRow] = []
  @State private var environmentVariableRows: [VariableRow] = []
  @State private var environmentVariableDrafts: [String: [VariableRow]] = [:]
  @State private var environmentPersistedSignatures: [String: String] = [:]
  @State private var environmentVariablesLoadedFor = ""
  @State private var environmentSaveTask: Task<Void, Never>?
  @State private var requestPersistedSignature = ""
  @State private var requestSaveTask: Task<Void, Never>?
  @State private var requestAssertions: [Assertion] = []
  @State private var status = "Ready"
  @State private var response = ""
  @State private var responsePretty = ""
  @State private var responseTree: [JSONTreeNode] = []
  @State private var responseData: Data?
  @State private var responseContentType = ""
  @State private var responseHeaderRows: [ResponseHeaderRow] = []
  @State private var responseCookieRows: [ResponseCookieRow] = []
  @State private var responseIsTruncated = false
  @State private var responsePreviewURL: URL?
  @State private var responsePreviewUsesFullResponseSpool = false
  @State private var assertionEvaluations: [AssertionEvaluation] = []
  @State private var responseStatusCode: Int?
  @State private var responseDuration = ""
  @State private var responseByteCount = 0
  @State private var lastFullResponseURL: URL?
  @State private var captureFullResponse = false
  @State private var responseTab = ResponseTab.preview
  @State private var responseBodyMode = ResponseBodyMode.raw
  @State private var responseSearchText = ""
  @State private var isResponseSearchPresented = false
  @State private var requestTab = RequestTab.params
  @State private var deleteAllTarget: DeleteAllTarget?
  @State private var isProductionConfirmationPresented = false
  @State private var isCommandPalettePresented = false
  @State private var isRenameRequestPresented = false
  @State private var renameRequestURL: URL?
  @State private var renameRequestName = ""
  @State private var isSending = false
  @State private var sendTask: Task<Void, Never>?
  @State private var sseSession = SSESessionService()
  @State private var webSocketSession = WebSocketSessionService()
  @State private var isImporterPresented = false
  @State private var workspaceRoot: URL?
  @State private var manifest: WorkspaceManifest?
  @State private var environmentNames: [String] = []
  @State private var environmentName = ""
  @State private var recentWorkspaces: [RecentWorkspace] = []
  @State private var proxyConfiguration: HTTPProxyConfiguration?
  @State private var requests: [URL] = []
  @State private var collectionFolders: [URL] = []
  @State private var requestNames: [URL: String] = [:]
  @State private var requestMethods: [URL: HTTPMethod] = [:]
  @State private var requestProtocols: [URL: RequestProtocol] = [:]
  @State private var expandedCollections: Set<URL> = []
  @State private var isWorkspaceExpanded = true
  @State private var sidebarRenameTarget: SidebarRenameTarget?
  @State private var sidebarRenameText = ""
  @State private var isNewCollectionPresented = false
  @State private var newCollectionName = ""
  @State private var newCollectionParent: URL?
  @State private var isNewEnvironmentPresented = false
  @State private var newEnvironmentName = ""
  @State private var isDeleteEnvironmentPresented = false
  @State private var collectionToDelete: URL?
  @State private var requestToDelete: URL?
  @FocusState private var sidebarFocus: SidebarFocus?
  @State private var selectedRequest: URL?
  @State private var watcher: WorkspaceFileWatcher?
  @State private var conflictURL: URL?
  @State private var isConflictAlertPresented = false
  @State private var environmentConflictName = ""
  @State private var isEnvironmentConflictAlertPresented = false
  @State private var isComparePresented = false
  @State private var comparisonText = ""
  @State private var sidebarSelection: SidebarSelection?
  @State private var hoveredSidebarRequest: URL?
  @State private var sidebarDropTarget: SidebarDropTarget?
  @State private var sidebarVisibility: NavigationSplitViewVisibility = .all
  @State private var didRestoreWorkspace = false
  @State private var didApplyWindowLaunchBehavior = false
  @State private var cookieJars: [String: CookieJar] = [:]
  @AppStorage("biu.language") private var languageRaw = BiuLanguagePreference.system.rawValue
  @AppStorage("biu.appearance") private var appearanceRaw = BiuAppearancePreference.system.rawValue
  @AppStorage("biu.window.launchBehavior")
  private var windowLaunchBehaviorRaw = BiuWindowLaunchBehavior.maximized.rawValue
  @AppStorage("biu.window.wasMaximized") private var windowWasMaximized = false
  @State private var mainWindowNumber: Int?
  @AppStorage("biu.request.timeout") private var requestTimeout = 30.0
  @AppStorage("biu.request.maxResponseBytes") private var maxResponseBytes = 10 * 1024 * 1024
  @AppStorage("biu.request.defaultUserAgent")
  private var defaultUserAgent = BiuProductInfo.defaultUserAgent
  @AppStorage("biu.request.confirmProduction") private var confirmProductionRequests = true
  @AppStorage("biu.request.captureFullResponseByDefault")
  private var captureFullResponseByDefault = false
  @AppStorage("biu.currentWorkspacePath") private var currentWorkspacePath = ""
  @SwiftUI.Environment(\.colorScheme) private var colorScheme
  @SwiftUI.Environment(\.scenePhase) private var scenePhase

  public init() {
    _recentWorkspaces = State(initialValue: RecentWorkspaceStore().load())
    _captureFullResponse = State(
      initialValue: UserDefaults.standard.object(
        forKey: "biu.request.captureFullResponseByDefault") as? Bool ?? false)
    Self.cleanupStaleResponseSpools()
  }

  public var body: some View {
    NavigationSplitView(columnVisibility: $sidebarVisibility) {
      workspaceSidebar
        .navigationSplitViewColumnWidth(
          min: Self.sidebarWidth * 0.75, ideal: Self.sidebarWidth, max: Self.sidebarWidth * 1.5)
    } detail: {
      detailContent
        .fileImporter(
          isPresented: $isImporterPresented,
          allowedContentTypes: [.folder],
          allowsMultipleSelection: false
        ) { result in
          do {
            let url = try result.get().first
            guard let url else { return }
            openWorkspace(at: url)
          } catch {
            status = error.localizedDescription
          }
        }
        .alert("Request changed on disk", isPresented: $isConflictAlertPresented) {
          Button("Reload") {
            if let conflictURL {
              load(conflictURL)
            }
            self.conflictURL = nil
          }
          Button("Compare") {
            compareConflict()
          }
          Button("Keep Mine") {
            keepMineAfterConflict()
          }
          Button("Cancel", role: .cancel) {
            conflictURL = nil
          }
        } message: {
          Text("Another process changed this request while it was open.")
        }
        .alert("Environment changed on disk", isPresented: $isEnvironmentConflictAlertPresented) {
          Button("Reload") {
            resolveEnvironmentConflict(reload: true)
          }
          Button("Keep Mine") {
            resolveEnvironmentConflict(reload: false)
          }
          Button("Cancel", role: .cancel) {
            deferEnvironmentConflictResolution()
          }
        } message: {
          Text("Another process changed this environment while you had unsaved values.")
        }
        .alert("Rename request", isPresented: $isRenameRequestPresented) {
          TextField("Request name", text: $renameRequestName)
          Button("Rename") {
            renameRequest()
          }
          Button("Cancel", role: .cancel) {
            renameRequestURL = nil
          }
        } message: {
          Text("The request file and its display name will be updated.")
        }
        .alert("New folder", isPresented: $isNewCollectionPresented) {
          TextField("Folder name", text: $newCollectionName)
          Button("Create") {
            createCollection()
          }
          Button("Cancel", role: .cancel) {
            newCollectionParent = nil
          }
        } message: {
          Text("Folders organize requests inside this workspace.")
        }
        .confirmationDialog(
          "Delete Folder?",
          isPresented: Binding(
            get: { collectionToDelete != nil },
            set: { isPresented in
              if !isPresented { collectionToDelete = nil }
            }),
          titleVisibility: .visible
        ) {
          Button("Delete", role: .destructive) {
            deleteCollection()
          }
          Button("Cancel", role: .cancel) {
            collectionToDelete = nil
          }
        } message: {
          Text("This will permanently delete the folder and all requests inside it.")
        }
        .confirmationDialog(
          "Delete Request?",
          isPresented: Binding(
            get: { requestToDelete != nil },
            set: { isPresented in
              if !isPresented { requestToDelete = nil }
            }),
          titleVisibility: .visible
        ) {
          Button("Delete Request", role: .destructive) {
            deleteRequest()
          }
          Button("Cancel", role: .cancel) {
            requestToDelete = nil
          }
        } message: {
          Text("This will permanently delete the request.")
        }
        .alert("Send request to production?", isPresented: $isProductionConfirmationPresented) {
          Button("Send", role: .destructive) {
            startSend()
          }
          Button("Cancel", role: .cancel) {}
        } message: {
          Text(
            "This is a mutating \(method.rawValue) request targeting the Production environment."
          )
        }
        .confirmationDialog(
          "Delete all fields?", isPresented: deleteAllConfirmationBinding,
          titleVisibility: .visible
        ) {
          Button("Delete all", role: .destructive) {
            deleteAllFields()
          }
          Button("Cancel", role: .cancel) {
            deleteAllTarget = nil
          }
        } message: {
          Text("This action cannot be undone.")
        }
        .sheet(isPresented: $isComparePresented) {
          VStack(alignment: .leading, spacing: 12) {
            Text("Conflict comparison").font(.headline)
            ScrollView {
              Text(comparisonText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
            }
            Button("Done") { isComparePresented = false }
          }
          .padding()
          .frame(minWidth: 640, minHeight: 480)
        }
        .sheet(isPresented: $isCommandPalettePresented) {
          commandPalette
        }
        .overlay {
          ZStack {
            if isNewEnvironmentPresented {
              NewEnvironmentDialog(
                isPresented: $isNewEnvironmentPresented,
                name: $newEnvironmentName,
                accent: Self.accent,
                surfaceRaised: surfaceRaised,
                inputSurface: inputSurface,
                borderColor: borderColor,
                onCreate: createEnvironment
              )
              .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else if isDeleteEnvironmentPresented {
              DeleteEnvironmentDialog(
                isPresented: $isDeleteEnvironmentPresented,
                name: environmentName,
                surfaceRaised: surfaceRaised,
                borderColor: borderColor,
                onDelete: deleteActiveEnvironment
              )
              .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
          }
          .animation(.easeInOut(duration: 0.18), value: isNewEnvironmentPresented)
          .animation(.easeInOut(duration: 0.18), value: isDeleteEnvironmentPresented)
        }
        .onExitCommand {
          guard isSending else { return }
          sendTask?.cancel()
          status = "Cancelling…"
        }
        .onChange(of: captureFullResponseByDefault) { _, value in
          captureFullResponse = value
        }
        .onChange(of: environmentName) { _, newName in
          loadEnvironmentVariables(named: newName)
        }
        .onChange(of: environmentVariableRows) { _, newRows in
          guard !environmentName.isEmpty, environmentVariablesLoadedFor == environmentName else {
            return
          }
          environmentVariableDrafts[environmentName] = newRows
          let name = environmentName
          let signature = environmentSignature(for: newRows)
          guard signature != environmentPersistedSignatures[name] else { return }
          environmentSaveTask?.cancel()
          environmentSaveTask = Task { @MainActor in
            do {
              try await Task.sleep(for: .milliseconds(450))
            } catch {
              return
            }
            guard !Task.isCancelled else { return }
            saveEnvironment(named: name, rows: newRows, updateStatus: false)
          }
        }
        .onChange(of: requestEditorSignature) { _, newSignature in
          guard selectedRequest != nil, workspaceRoot != nil, !newSignature.isEmpty,
            newSignature != requestPersistedSignature
          else { return }
          let requestURL = selectedRequest!
          let request = currentRequest()
          requestSaveTask?.cancel()
          requestSaveTask = Task { @MainActor in
            do {
              try await Task.sleep(for: .milliseconds(450))
            } catch {
              return
            }
            guard !Task.isCancelled else { return }
            persistRequest(request, to: requestURL, signature: newSignature)
          }
        }
        .onChange(of: scenePhase) { _, phase in
          guard phase == .background else { return }
          flushRequestSave()
          flushEnvironmentSave()
        }
        .onReceive(NotificationCenter.default.publisher(for: .biuClearSessionCookies)) { _ in
          clearSessionCookies()
        }
        .background {
          Button("") { isResponseSearchPresented = true }
            .keyboardShortcut("f", modifiers: [.command])
            .frame(width: 0, height: 0)
            .opacity(0)
          Button("") { isCommandPalettePresented = true }
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .frame(width: 0, height: 0)
            .opacity(0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .environment(\.locale, appLocale)
    .preferredColorScheme(appColorScheme)
    .background {
      WindowAccessor { window in
        if mainWindowNumber != window.windowNumber {
          mainWindowNumber = window.windowNumber
        }
        applyWindowLaunchBehavior(to: window)
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) {
      notification in
      guard let window = notification.object as? NSWindow else { return }
      guard window.windowNumber == mainWindowNumber else { return }
      windowWasMaximized = window.isZoomed
    }
    .toolbar {
      ToolbarItem(placement: .automatic) {
        BiuAppearanceToggle(appearanceRaw: $appearanceRaw)
      }
    }
    .task {
      restoreWorkspaceOnLaunch()
    }
    .onDisappear {
      flushRequestSave()
      flushEnvironmentSave()
      sendTask?.cancel()
      stopActiveStreamingSessions()
      cleanupResponsePreview()
      cleanupFullResponseSpool()
      if let watcher {
        Task { await watcher.stop() }
      }
    }
  }

  private var workspaceSidebar: some View {
    WorkspaceSidebarView(
      recentWorkspaces: recentWorkspaces, workspaceRoot: workspaceRoot,
      visibleRows: visibleSidebarRows,
      allRows: allSidebarRows,
      requestNames: requestNames,
      requestMethods: requestMethods,
      requestProtocols: requestProtocols,
      selectedRequest: selectedRequest, environmentNames: environmentNames,
      background: sidebarBackground, accent: Self.accent, treeIndent: Self.sidebarTreeIndent,
      environmentName: $environmentName, selection: $sidebarSelection,
      isWorkspaceExpanded: $isWorkspaceExpanded, expandedCollections: $expandedCollections,
      renameTarget: $sidebarRenameTarget, renameText: $sidebarRenameText,
      renameFocus: $sidebarFocus, hoveredRequest: $hoveredSidebarRequest,
      dropTarget: $sidebarDropTarget, onOpenWorkspace: openWorkspace,
      onRemoveRecentWorkspace: removeRecentWorkspace, onCreateWorkspace: createWorkspace,
      onOpenOtherWorkspace: { isImporterPresented = true },
      onCreateEnvironment: prepareNewEnvironment,
      onDeleteEnvironment: prepareDeleteEnvironment,
      onCreateRequest: { collection, protocolName in
        createRequest(in: collection, requestProtocol: protocolName)
      },
      onPrepareNewCollection: { prepareNewCollection(in: $0) },
      onSelectRequest: selectRequest,
      onBeginRename: beginSidebarRename, onFinishRename: finishSidebarRename,
      onCancelRename: cancelSidebarRename, onDuplicateRequest: duplicateRequest,
      onDeleteRequest: { requestToDelete = $0 },
      onDeleteCollection: { collectionToDelete = $0 },
      onMoveItem: { moveDraggedSidebarItem($0, to: $1) },
      onMoveRequest: { moveDraggedRequest($0, to: $1, relativeTo: $2, insertAfter: $3) })
  }

  private var sidebarCollections: [SidebarCollection] {
    guard let workspaceRoot else { return [] }
    return WorkspaceSidebarTreeBuilder.collections(
      workspaceRoot: workspaceRoot, collectionFolders: collectionFolders, requests: requests,
      collectionOrder: manifest?.collectionOrder ?? [], requestOrder: manifest?.requestOrder ?? [],
      requestNames: requestNames)
  }

  private var visibleSidebarRows: [SidebarVisibleRow] {
    guard let workspaceRoot else { return [] }
    return WorkspaceSidebarTreeBuilder.visibleRows(
      workspaceRoot: workspaceRoot, collections: sidebarCollections,
      expandedCollections: expandedCollections)
  }

  private var allSidebarRows: [SidebarVisibleRow] {
    guard let workspaceRoot else { return [] }
    return WorkspaceSidebarTreeBuilder.visibleRows(
      workspaceRoot: workspaceRoot, collections: sidebarCollections,
      expandedCollections: Set(sidebarCollections.map(\.url)))
  }

  private func prepareNewCollection(in parent: URL? = nil) {
    newCollectionName = ""
    newCollectionParent = parent
    isNewCollectionPresented = true
  }

  private func requestTitle(_ request: URL) -> String {
    requestNames[request] ?? request.deletingPathExtension().lastPathComponent
  }

  private var welcomeView: some View {
    WelcomeView(
      background: editorBackground,
      onOpenWorkspace: { isImporterPresented = true },
      onCreateWorkspace: createWorkspace)
  }

  @ViewBuilder
  private var detailContent: some View {
    if let workspaceRoot {
      if case .workspace(let workspace) = sidebarSelection {
        workspaceOverview(workspace)
      } else if case .collection(let collection) = sidebarSelection {
        collectionOverview(collection)
      } else if case .environment(let name) = sidebarSelection {
        environmentOverview(name)
      } else if selectedRequest == nil {
        workspaceOverview(workspaceRoot)
      } else {
        requestEditor
      }
    } else {
      welcomeView
    }
  }

  private func workspaceOverview(_ workspace: URL) -> some View {
    WorkspaceOverviewView(
      workspaceName: manifest?.name ?? workspace.lastPathComponent,
      workspacePath: workspace.path,
      requestCount: requests.count,
      collectionCount: collectionFolders.count,
      environmentName: environmentName,
      recentRequests: requests.sorted {
        requestTitle($0).localizedStandardCompare(requestTitle($1)) == .orderedAscending
      }.prefix(6).map { $0 },
      requestNames: requestNames,
      requestMethods: requestMethods,
      requestProtocols: requestProtocols,
      background: editorBackground,
      accent: Self.accent,
      onCreateRequest: { createRequest(requestProtocol: $0) },
      onSelectRequest: selectRequest)
  }

  private func collectionOverview(_ collection: URL) -> some View {
    let requestsInCollection =
      requests
      .filter {
        $0.standardizedFileURL.path.hasPrefix(collection.standardizedFileURL.path + "/")
      }
      .sorted { requestTitle($0).localizedStandardCompare(requestTitle($1)) == .orderedAscending }
    return CollectionOverviewView(
      collectionName: collection.lastPathComponent == "collections"
        ? "Unfiled" : collection.lastPathComponent,
      requestCount: requestsInCollection.count,
      requests: requestsInCollection,
      requestNames: requestNames,
      requestMethods: requestMethods,
      requestProtocols: requestProtocols,
      background: editorBackground,
      accent: Self.accent,
      onSelectRequest: selectRequest,
      onCreateRequest: { createRequest(in: collection, requestProtocol: $0) })
  }

  private func environmentOverview(_: String) -> some View {
    EnvironmentOverviewView(
      environmentNames: environmentNames,
      selectedEnvironmentName: $environmentName,
      variables: $environmentVariableRows,
      background: editorBackground,
      surface: surface,
      surfaceRaised: surfaceRaised,
      inputSurface: inputSurface,
      dividerColor: dividerColor,
      accent: Self.accent,
      onCreateEnvironment: prepareNewEnvironment,
      onDeleteEnvironment: prepareDeleteEnvironment)
  }

  private var workspaceEmptyView: some View {
    WorkspaceEmptyView(
      background: editorBackground,
      accent: Self.accent,
      onCreateRequest: { createRequest(requestProtocol: $0) })
  }

  private var requestEditor: some View {
    HSplitView {
      VStack(spacing: 0) {
        requestToolbar
        Divider()
        if requestProtocol == .websocket {
          webSocketConfigurationNotice
          Divider()
        }
        requestTabs
        Divider()
        requestTabContent
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
          .padding(16)
          .clipped()
      }
      .frame(minWidth: 460, idealWidth: 820, maxWidth: .infinity, maxHeight: .infinity)

      if requestProtocol == .sse {
        SSESessionPanelView(
          service: sseSession, surface: surface, surfaceRaised: surfaceRaised,
          accent: Self.accent
        )
        .frame(minWidth: 320, idealWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
      } else if requestProtocol == .websocket {
        WebSocketSessionPanelView(
          service: webSocketSession, surface: surface, surfaceRaised: surfaceRaised,
          accent: Self.accent
        )
        .frame(minWidth: 320, idealWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
      } else {
        responsePanel
          .frame(minWidth: 320, idealWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .background(editorBackground)
    .onChange(of: requestProtocol) { _, protocolValue in
      if (protocolValue == .sse || protocolValue == .websocket) && requestTab == .tests {
        requestTab = .params
      }
    }
  }

  private var requestToolbar: some View {
    RequestToolbarView(
      endpointURL: $endpointURL,
      isFixedGET: requestProtocol != .http,
      fixedProtocolName:
        requestProtocol == .sse ? "SSE" : requestProtocol == .websocket ? "WebSocket" : nil,
      method: method,
      environmentName: environmentName,
      isSending: isSending || sseSession.isActive || webSocketSession.isActive,
      isConnected: sseSession.state == .connected || webSocketSession.state == .connected,
      surface: surface,
      inputSurface: inputSurface,
      onURLChanged: syncEndpointURLIfChanged,
      onSelectMethod: selectMethod,
      onSave: { save() },
      onShowCommands: { isCommandPalettePresented = true },
      onSend: requestSend,
      onStop: {
        sendTask?.cancel()
        sseSession.stop()
        webSocketSession.stop()
        status = "Cancelling…"
      },
      onCopyAsCurl: copyAsCurl)
  }

  private var requestTabs: some View {
    RequestTabsView(
      selection: $requestTab,
      visibleTabs: visibleRequestTabs,
      hasAuthentication: requestAuth.kind != "none",
      headerCount: headerCount,
      variableCount: requestVariableRows.count,
      assertionCount: requestAssertions.count,
      bodyEnabled: isBodyTabEnabled,
      surface: surface,
      surfaceRaised: surfaceRaised,
      accent: Self.accent)
  }

  private var visibleRequestTabs: [RequestTab] {
    if requestProtocol == .sse || requestProtocol == .websocket {
      return RequestTab.allCases.filter { $0 != .body && $0 != .tests }
    }
    return Array(RequestTab.allCases)
  }

  private var webSocketConfigurationNotice: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        Image(systemName: "network")
          .foregroundStyle(Color(red: 0.16, green: 0.64, blue: 0.58))
        VStack(alignment: .leading, spacing: 2) {
          Text("WebSocket connection")
            .font(.subheadline.weight(.semibold))
          Text("Configure the handshake here. Send messages in the Session panel.")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
        Text("GET")
          .font(.system(.caption, design: .monospaced).weight(.bold))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(surfaceRaised)
          .clipShape(.rect(cornerRadius: 5))
      }
      HStack(spacing: 10) {
        Text("Subprotocols")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .frame(width: 92, alignment: .leading)
        TextField("Optional, comma-separated, e.g. chat", text: $webSocketSubprotocolsText)
          .textFieldStyle(.roundedBorder)
          .autocorrectionDisabled(true)
        Text("Sent during handshake")
          .font(.caption)
          .foregroundStyle(.tertiary)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(surface)
  }

  private var isBodyTabEnabled: Bool {
    requestProtocol == .http && method != .get
  }

  @ViewBuilder
  private var requestTabContent: some View {
    switch requestTab {
    case .params:
      paramsEditor
    case .body:
      if requestProtocol == .sse {
        sseBodyDisabledView
      } else if requestProtocol == .websocket {
        webSocketBodyDisabledView
      } else if !isBodyTabEnabled {
        getBodyDisabledView
      } else {
        requestBodyEditor
      }
    case .auth:
      authEditor
    case .headers:
      headersEditor
    case .variables:
      variablesEditor
    case .tests:
      assertionsEditor
    }
  }

  private var headersEditor: some View {
    RequestHeadersEditor(
      headers: $headers,
      automaticAccept: automaticAccept,
      automaticContentType: automaticContentType,
      accent: Self.accent,
      surface: surfaceRaised,
      inputSurface: inputSurface,
      dividerColor: dividerColor,
      onDeleteAll: { deleteAllTarget = .headers })
  }

  private var assertionsEditor: some View {
    RequestAssertionsEditor(assertions: $requestAssertions)
  }

  private var variablesEditor: some View {
    RequestVariablesEditor(
      requestVariables: $requestVariableRows,
      accent: Self.accent,
      surface: surface,
      surfaceRaised: surfaceRaised,
      inputSurface: inputSurface,
      dividerColor: dividerColor)
  }

  private var paramsEditor: some View {
    RequestParamsEditor(
      url: $url,
      queryDocument: $queryDocument,
      parameters: $queryParameters,
      accent: Self.accent,
      surface: surface,
      surfaceRaised: surfaceRaised,
      inputSurface: inputSurface,
      borderColor: borderColor,
      dividerColor: dividerColor,
      onDeleteAll: { deleteAllTarget = .queryParameters })
  }

  private var authEditor: some View {
    RequestAuthEditor(
      auth: $requestAuth,
      accent: Self.accent,
      accentSoft: accentSoft,
      surface: surface,
      surfaceRaised: surfaceRaised,
      borderColor: borderColor)
  }

  private var automaticContentType: String? {
    guard
      !headers.contains(where: {
        $0.enabled
          && $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare("Content-Type") == .orderedSame
      })
    else { return nil }
    switch bodyMode {
    case .none: return nil
    case .json: return "application/json"
    case .form: return "application/x-www-form-urlencoded"
    case .multipart: return "multipart/form-data"
    case .text: return bodyContentType.isEmpty ? nil : bodyContentType
    }
  }

  private var responsePanel: some View {
    ResponsePanelView(
      surface: surface,
      surfaceRaised: surfaceRaised,
      accent: Self.accent,
      status: status,
      isSending: isSending,
      statusCode: responseStatusCode,
      duration: responseDuration,
      byteCount: responseByteCount,
      response: response,
      bodyData: responseData,
      contentType: responseContentType,
      headerRows: responseHeaderRows,
      cookieRows: responseCookieRows,
      prettyResponse: responsePretty,
      responseTree: responseTree,
      responseIsTruncated: responseIsTruncated,
      mediaPreviewURL: responsePreviewURL,
      assertionEvaluations: assertionEvaluations,
      responseTab: $responseTab,
      bodyMode: $responseBodyMode,
      isSearchPresented: $isResponseSearchPresented,
      searchText: $responseSearchText,
      captureFullResponse: $captureFullResponse,
      workspaceAvailable: workspaceRoot != nil,
      canSaveFullResponse: canSaveCapturedResponse && !isSending
    ) {
      Task { @MainActor in await saveFullResponse() }
    }
  }

  private var commandPalette: some View {
    CommandPaletteView(
      requests: requests,
      hasWorkspace: workspaceRoot != nil,
      hasSelectedRequest: selectedRequest != nil,
      accent: Self.accent,
      onDismiss: { isCommandPalettePresented = false },
      onCreateWorkspace: createWorkspace,
      onOpenWorkspace: { isImporterPresented = true },
      onCreateRequest: { createRequest() },
      onSave: { save() },
      onSend: requestSend,
      onSelectRequest: { request in
        selectRequest(request)
      })
  }

  private func openWorkspace(at url: URL) {
    do {
      stopActiveStreamingSessions()
      flushRequestSave()
      flushEnvironmentSave()
      if let watcher {
        Task { await watcher.stop() }
      }
      let store = WorkspaceStore()
      let loadedManifest = try store.loadManifest(from: url)
      let settings = try store.loadSettings(from: url)
      manifest = loadedManifest
      if let host = settings.proxyHost, let port = settings.proxyPort {
        proxyConfiguration = HTTPProxyConfiguration(host: host, port: port)
      } else {
        proxyConfiguration = nil
      }
      workspaceRoot = url
      try reloadEnvironmentNames(in: url)
      let defaultEnvironment = loadedManifest.defaultEnvironment
        .flatMap { environmentNames.contains($0) ? $0 : nil }
      environmentName = defaultEnvironment ?? environmentNames.first ?? ""
      environmentVariableDrafts = [:]
      environmentPersistedSignatures = [:]
      loadEnvironmentVariables(named: environmentName)
      currentWorkspacePath = url.path
      try reloadWorkspaceIndex(in: url)
      isWorkspaceExpanded = true
      expandedCollections = Set(collectionFolders)
      sidebarSelection = .workspace(url.standardizedFileURL)
      selectedRequest = nil
      let database = try LocalDatabase(path: url.appendingPathComponent(".biu/local.sqlite"))
      _ = try database.purgeRuns(olderThan: Date(timeIntervalSinceNow: -30 * 86_400))
      let fileWatcher = WorkspaceFileWatcher(root: url)
      watcher = fileWatcher
      Task {
        await fileWatcher.start { change in
          Task { @MainActor in
            switch change {
            case .created:
              if let workspaceRoot {
                try? reloadWorkspaceIndex(in: workspaceRoot)
                try? reloadEnvironmentNames(in: workspaceRoot)
                if !environmentNames.contains(environmentName) {
                  environmentName = environmentNames.first ?? ""
                }
              }
              status = "Workspace files changed"
            case .deleted(let path):
              if let workspaceRoot {
                try? reloadWorkspaceIndex(in: workspaceRoot)
                try? reloadEnvironmentNames(in: workspaceRoot)
                if !environmentNames.contains(environmentName) {
                  environmentName = environmentNames.first ?? ""
                }
              }
              let changedURL = URL(fileURLWithPath: path).standardizedFileURL
              if changedURL == selectedRequest?.standardizedFileURL {
                stopActiveStreamingSessions()
                requestSaveTask?.cancel()
                requestSaveTask = nil
                selectedRequest = nil
                sidebarSelection = nil
                status = "The selected request was deleted externally"
              } else {
                status = "Workspace files changed"
              }
            case .modified(let path):
              let changedURL = URL(fileURLWithPath: path).standardizedFileURL
              if changedURL == selectedRequest?.standardizedFileURL {
                conflictURL = changedURL
                isConflictAlertPresented = true
              } else if isEnvironmentURL(changedURL),
                changedURL.deletingPathExtension().lastPathComponent == environmentName
              {
                if environmentVariableDrafts[environmentName] == nil {
                  loadEnvironmentVariables(named: environmentName)
                } else {
                  environmentConflictName = environmentName
                  isEnvironmentConflictAlertPresented = true
                }
                status = "Environment changed: \(environmentName)"
              } else {
                status = "External change detected: \(changedURL.lastPathComponent)"
              }
            }
          }
        }
      }
      try RecentWorkspaceStore().record(root: url, name: loadedManifest.name)
      recentWorkspaces = RecentWorkspaceStore().load()
      status = "Opened \(url.lastPathComponent) · \(requests.count) requests"
    } catch {
      status = error.localizedDescription
    }
  }

  private func reloadEnvironmentNames(in root: URL) throws {
    let directory = root.appendingPathComponent("environments", isDirectory: true)
    guard FileManager.default.fileExists(atPath: directory.path) else {
      environmentNames = []
      return
    }
    environmentNames = try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
    )
    .filter { $0.pathExtension == "toml" }
    .map { $0.deletingPathExtension().lastPathComponent }
    .sorted()
  }

  private func environmentURL(named name: String, in root: URL) -> URL {
    root.appendingPathComponent("environments", isDirectory: true)
      .appendingPathComponent("\(name).toml")
  }

  private func loadEnvironmentVariables(named name: String) {
    guard let workspaceRoot, !name.isEmpty else {
      environmentVariableRows = []
      environmentVariablesLoadedFor = ""
      return
    }
    if let draft = environmentVariableDrafts[name] {
      environmentVariablesLoadedFor = name
      environmentVariableRows = draft
      return
    }
    do {
      let environment = try WorkspaceStore().loadEnvironment(
        from: environmentURL(named: name, in: workspaceRoot), name: name)
      let rows = VariableRow.rows(from: environment.values)
      environmentPersistedSignatures[name] = environmentSignature(for: rows)
      environmentVariablesLoadedFor = name
      environmentVariableRows = rows
    } catch {
      environmentVariableRows = []
      environmentVariablesLoadedFor = name
      status = "Load environment failed: \(error.localizedDescription)"
    }
  }

  private func variableValues(from rows: [VariableRow]) -> [String: String] {
    rows.reduce(into: [String: String]()) { values, row in
      let name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !name.isEmpty else { return }
      values[name] = row.value
    }
  }

  private func prepareNewEnvironment() {
    newEnvironmentName = ""
    isNewEnvironmentPresented = true
  }

  private func prepareDeleteEnvironment() {
    guard !environmentName.isEmpty else { return }
    isDeleteEnvironmentPresented = true
  }

  private func createEnvironment() {
    let name = newEnvironmentName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let workspaceRoot else {
      status = "Open a workspace before creating an environment"
      return
    }
    do {
      _ = try WorkspaceStore().createEnvironment(in: workspaceRoot, name: name)
      markLocalWorkspaceMutation()
      try reloadEnvironmentNames(in: workspaceRoot)
      environmentVariableDrafts[name] = []
      environmentPersistedSignatures[name] = environmentSignature(for: [])
      environmentName = name
      environmentVariableRows = []
      environmentVariablesLoadedFor = name
      sidebarSelection = .environment(name)
      newEnvironmentName = ""
      isNewEnvironmentPresented = false
      status = "Created environment \(name)"
    } catch {
      status = "Create environment failed: \(error.localizedDescription)"
    }
  }

  private func deleteActiveEnvironment() {
    let deletedName = environmentName
    guard let workspaceRoot, !deletedName.isEmpty else {
      isDeleteEnvironmentPresented = false
      return
    }
    do {
      environmentSaveTask?.cancel()
      environmentSaveTask = nil
      let store = WorkspaceStore()
      try store.deleteEnvironment(in: workspaceRoot, name: deletedName)
      environmentVariableDrafts.removeValue(forKey: deletedName)
      environmentPersistedSignatures.removeValue(forKey: deletedName)
      try reloadEnvironmentNames(in: workspaceRoot)

      if manifest?.defaultEnvironment == deletedName, var updatedManifest = manifest {
        updatedManifest.defaultEnvironment = nil
        try store.writeManifest(updatedManifest, to: workspaceRoot)
        manifest = updatedManifest
      }
      markLocalWorkspaceMutation()

      environmentName = environmentNames.first ?? ""
      environmentVariableRows = []
      environmentVariablesLoadedFor = ""
      loadEnvironmentVariables(named: environmentName)
      sidebarSelection =
        environmentName.isEmpty
        ? .workspace(workspaceRoot.standardizedFileURL)
        : .environment(environmentName)
      isDeleteEnvironmentPresented = false
      status = "Deleted environment \(deletedName)"
    } catch {
      isDeleteEnvironmentPresented = false
      status = "Delete environment failed: \(error.localizedDescription)"
    }
  }

  private func environmentSignature(for rows: [VariableRow]) -> String {
    rows.map {
      "\($0.id.uuidString)\u{1f}\($0.name)\u{1f}\($0.value)"
    }.joined(separator: "\u{1e}")
  }

  @discardableResult
  private func saveEnvironment(
    named name: String, rows: [VariableRow], updateStatus: Bool = true,
    allowConflict: Bool = false
  ) -> Bool {
    guard let workspaceRoot, !name.isEmpty else { return false }
    guard allowConflict || environmentConflictName != name else {
      status = "Environment conflict unresolved: \(name)"
      isEnvironmentConflictAlertPresented = true
      return false
    }
    do {
      let environment = Environment(name: name, values: variableValues(from: rows))
      let url = environmentURL(named: name, in: workspaceRoot)
      try WorkspaceStore().writeEnvironment(environment, to: url)
      environmentPersistedSignatures[name] = environmentSignature(for: rows)
      environmentVariableDrafts[name] = nil
      markLocalWorkspaceMutation()
      if updateStatus { status = "Saved environment \(name)" }
      return true
    } catch {
      status = "Save environment failed: \(error.localizedDescription)"
      return false
    }
  }

  private func flushEnvironmentSave() {
    environmentSaveTask?.cancel()
    environmentSaveTask = nil
    guard !environmentName.isEmpty,
      environmentSignature(for: environmentVariableRows)
        != environmentPersistedSignatures[environmentName]
    else { return }
    _ = saveEnvironment(named: environmentName, rows: environmentVariableRows, updateStatus: false)
  }

  private func resolveEnvironmentConflict(reload: Bool) {
    let name = environmentConflictName
    guard workspaceRoot != nil, !name.isEmpty else { return }
    var didResolve = true
    if reload {
      environmentVariableDrafts.removeValue(forKey: name)
      environmentPersistedSignatures.removeValue(forKey: name)
      if environmentName == name { loadEnvironmentVariables(named: name) }
    } else {
      let rows =
        environmentVariableDrafts[name]
        ?? (environmentName == name ? environmentVariableRows : [])
      didResolve = saveEnvironment(
        named: name, rows: rows, updateStatus: false, allowConflict: true)
    }
    guard didResolve else { return }
    environmentConflictName = ""
    isEnvironmentConflictAlertPresented = false
  }

  private func deferEnvironmentConflictResolution() {
    guard !environmentConflictName.isEmpty else { return }
    status = "Environment conflict unresolved: \(environmentConflictName)"
  }

  private func isEnvironmentURL(_ url: URL) -> Bool {
    guard let workspaceRoot else { return false }
    let directory = workspaceRoot.appendingPathComponent("environments", isDirectory: true)
      .standardizedFileURL
    return url.pathExtension == "toml" && url.path.hasPrefix(directory.path + "/")
  }

  private var environmentFilePath: String? {
    guard let workspaceRoot, !environmentName.isEmpty else { return nil }
    return environmentURL(named: environmentName, in: workspaceRoot).path
  }

  private func restoreWorkspaceOnLaunch() {
    guard !didRestoreWorkspace else { return }
    didRestoreWorkspace = true
    recentWorkspaces = RecentWorkspaceStore().load()

    let candidates =
      [currentWorkspacePath]
      .filter { !$0.isEmpty }
      + recentWorkspaces.map(\.path)
    guard let path = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
      return
    }
    openWorkspace(at: URL(fileURLWithPath: path))
  }

  private func applyWindowLaunchBehavior(to window: NSWindow) {
    guard !didApplyWindowLaunchBehavior else { return }
    didApplyWindowLaunchBehavior = true
    let behavior =
      BiuWindowLaunchBehavior(rawValue: windowLaunchBehaviorRaw)
      ?? .maximized
    switch behavior {
    case .maximized:
      if !window.isZoomed { window.zoom(nil) }
    case .remembered:
      window.setFrameAutosaveName("Biu.MainWindow")
      if windowWasMaximized != window.isZoomed { window.zoom(nil) }
    case .defaultSize:
      if window.isZoomed { window.zoom(nil) }
      let visibleFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
      let size = NSSize(width: 1_420, height: 900)
      let width = min(size.width, visibleFrame?.width ?? size.width)
      let height = min(size.height, visibleFrame?.height ?? size.height)
      if let visibleFrame {
        let frame = NSRect(
          x: visibleFrame.midX - width / 2,
          y: visibleFrame.midY - height / 2,
          width: width,
          height: height)
        window.setFrame(frame, display: true)
      }
    }
  }

  private func createWorkspace() {
    let panel = NSSavePanel()
    panel.title = "Create Biu Workspace"
    panel.message = "Choose a folder name for the new Git-tracked workspace."
    panel.nameFieldStringValue = "Biu Workspace"
    panel.canCreateDirectories = true
    panel.begin { result in
      guard result == .OK, let url = panel.url else { return }
      do {
        let name = url.lastPathComponent.isEmpty ? "Biu Workspace" : url.lastPathComponent
        _ = try WorkspaceStore().createWorkspace(at: url, name: name)
        openWorkspace(at: url)
      } catch {
        status = "Create workspace failed: \(error.localizedDescription)"
      }
    }
  }

  private func reloadWorkspaceIndex(in root: URL) throws {
    let store = WorkspaceStore()
    let indexedRequests = try store.requestFiles(in: root)
    requests = indexedRequests
    collectionFolders = try store.collectionFolders(in: root)
    var names: [URL: String] = [:]
    var methods: [URL: HTTPMethod] = [:]
    var protocols: [URL: RequestProtocol] = [:]
    for url in indexedRequests {
      guard let request = try? store.loadRequest(from: url) else { continue }
      names[url] = request.name
      methods[url] = request.method
      if let requestProtocol = request.requestProtocol {
        protocols[url] = requestProtocol
      }
    }
    requestNames = names
    requestMethods = methods
    requestProtocols = protocols
    expandedCollections.formUnion(collectionFolders)
  }

  private func createRequest(
    in collection: URL? = nil, requestProtocol: RequestProtocol = .http
  ) {
    guard let workspaceRoot else {
      status = "Open a workspace before creating a request"
      return
    }
    do {
      let destination = try WorkspaceStore().createRequest(
        in: workspaceRoot, collection: collection,
        name: requestProtocol == .sse
          ? "New SSE Stream" : requestProtocol == .websocket ? "New WebSocket" : "New Request",
        url: requestProtocol == .websocket ? "wss://example.com" : "https://example.com",
        defaultUserAgent: defaultUserAgent, requestProtocol: requestProtocol)
      markLocalWorkspaceMutation()
      try reloadWorkspaceIndex(in: workspaceRoot)
      if let collection { expandedCollections.insert(collection) }
      selectedRequest = destination
      sidebarSelection = .request(destination)
      load(destination)
    } catch {
      status = "Create request failed: \(error.localizedDescription)"
    }
  }

  private func createCollection() {
    guard let workspaceRoot else { return }
    do {
      let parent = newCollectionParent
      let folder = try WorkspaceStore().createCollection(
        in: workspaceRoot,
        name: newCollectionName,
        parent: parent)
      markLocalWorkspaceMutation()
      try reloadWorkspaceIndex(in: workspaceRoot)
      if let parent { expandedCollections.insert(parent) }
      expandedCollections.insert(folder)
      isNewCollectionPresented = false
      newCollectionParent = nil
      status = "Created folder \(folder.lastPathComponent)"
    } catch {
      status = "Create folder failed: \(error.localizedDescription)"
    }
  }

  private func duplicateRequest(_ url: URL) {
    guard let workspaceRoot else { return }
    do {
      let destination = try WorkspaceStore().duplicateRequest(at: url)
      markLocalWorkspaceMutation()
      try reloadWorkspaceIndex(in: workspaceRoot)
      expandedCollections.insert(destination.deletingLastPathComponent())
      selectedRequest = destination
      sidebarSelection = .request(destination)
      load(destination)
      status = "Duplicated \(requestTitle(url))"
    } catch {
      status = "Duplicate request failed: \(error.localizedDescription)"
    }
  }

  @discardableResult
  private func moveDraggedSidebarItem(
    _ draggedPath: String,
    to targetCollection: URL
  ) -> Bool {
    let source = URL(fileURLWithPath: draggedPath).standardizedFileURL
    if requests.contains(where: { $0.standardizedFileURL == source }) {
      return moveDraggedRequest(draggedPath, to: targetCollection)
    }
    if collectionFolders.contains(where: { $0.standardizedFileURL == source }) {
      return moveDraggedCollection(draggedPath, to: targetCollection)
    }
    return false
  }

  @discardableResult
  private func moveDraggedCollection(
    _ draggedPath: String,
    to targetCollection: URL
  ) -> Bool {
    guard let workspaceRoot else { return false }
    do {
      guard
        let result = try WorkspaceMutationService().moveCollection(
          path: draggedPath, to: targetCollection, workspaceRoot: workspaceRoot,
          collectionFolders: collectionFolders, manifest: manifest)
      else { return false }
      manifest = result.manifest
      expandedCollections = Set(expandedCollections.map(result.remap))
      expandedCollections.insert(result.target)
      expandedCollections.insert(result.destination)
      markLocalWorkspaceMutation()

      if let selectedRequest, selectedRequest.path.hasPrefix(result.source.path + "/") {
        let movedRequest = result.remap(selectedRequest)
        self.selectedRequest = movedRequest
        sidebarSelection = .request(movedRequest)
      } else if case .collection(let selectedCollection) = sidebarSelection,
        selectedCollection == result.source
          || selectedCollection.path.hasPrefix(result.source.path + "/")
      {
        sidebarSelection = .collection(result.remap(selectedCollection))
      }

      try reloadWorkspaceIndex(in: workspaceRoot)
      if let selectedRequest { load(selectedRequest) }
      sidebarDropTarget = nil
      status =
        "Moved folder \(result.source.lastPathComponent) to \(result.target.lastPathComponent)"
      return true
    } catch {
      try? reloadWorkspaceIndex(in: workspaceRoot)
      sidebarDropTarget = nil
      status = "Move folder failed: \(error.localizedDescription)"
      return false
    }
  }

  @discardableResult
  private func moveDraggedRequest(
    _ draggedPath: String,
    to targetCollection: URL,
    relativeTo targetRequest: URL? = nil,
    insertAfter: Bool = false
  ) -> Bool {
    guard let workspaceRoot else { return false }
    do {
      guard
        let result = try WorkspaceMutationService().moveRequest(
          path: draggedPath, to: targetCollection, relativeTo: targetRequest,
          insertAfter: insertAfter, workspaceRoot: workspaceRoot, knownRequests: requests,
          orderedRequests: sidebarCollections.flatMap(\.requests), manifest: manifest)
      else { return false }
      manifest = result.manifest
      markLocalWorkspaceMutation()
      try reloadWorkspaceIndex(in: workspaceRoot)
      expandedCollections.insert(result.target)

      if selectedRequest?.standardizedFileURL == result.source {
        selectedRequest = result.destination
        sidebarSelection = .request(result.destination)
        load(result.destination)
      } else if sidebarSelection == .request(result.source) {
        sidebarSelection = .request(result.destination)
      }
      sidebarDropTarget = nil
      status =
        result.destination.deletingLastPathComponent()
          == result.source.deletingLastPathComponent()
        ? "Reordered \(requestTitle(result.destination))"
        : "Moved \(requestTitle(result.destination)) to \(result.target.lastPathComponent)"
      return true
    } catch {
      try? reloadWorkspaceIndex(in: workspaceRoot)
      sidebarDropTarget = nil
      status = "Move request failed: \(error.localizedDescription)"
      return false
    }
  }

  private func deleteRequest() {
    guard let workspaceRoot, let request = requestToDelete else { return }
    do {
      let store = WorkspaceStore()
      var updatedManifest = try manifest ?? store.loadManifest(from: workspaceRoot)
      let relativePath = requestRelativePath(request, workspaceRoot: workspaceRoot)
      if let relativePath { updatedManifest.requestOrder.removeAll { $0 == relativePath } }
      let fileManager = FileManager.default
      let backup = workspaceRoot.appendingPathComponent(".biu")
        .appendingPathComponent(".request-delete-\(UUID().uuidString).toml")
      try fileManager.createDirectory(
        at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
      try fileManager.copyItem(at: request, to: backup)
      do {
        try fileManager.removeItem(at: request)
        if relativePath != nil {
          try store.writeManifest(updatedManifest, to: workspaceRoot)
        }
      } catch {
        if !fileManager.fileExists(atPath: request.path) {
          try? fileManager.copyItem(at: backup, to: request)
        }
        try? fileManager.removeItem(at: backup)
        throw error
      }
      try? fileManager.removeItem(at: backup)
      if selectedRequest == request {
        stopActiveStreamingSessions()
      }
      markLocalWorkspaceMutation()
      manifest = updatedManifest
      try reloadWorkspaceIndex(in: workspaceRoot)
      if selectedRequest == request {
        selectedRequest = nil
        sidebarSelection = nil
      }
      requestToDelete = nil
      status = "Deleted request \(requestTitle(request))"
    } catch {
      requestToDelete = nil
      status = "Delete request failed: \(error.localizedDescription)"
    }
  }

  private func deleteCollection() {
    guard let workspaceRoot, let collection = collectionToDelete else { return }
    do {
      let store = WorkspaceStore()
      let previousManifest = try manifest ?? store.loadManifest(from: workspaceRoot)
      var updatedManifest = previousManifest
      let collectionPath = collection.standardizedFileURL.path + "/"
      if sidebarSelection == .collection(collection) {
        sidebarSelection = nil
      }
      if let relativePath = collectionRelativePath(collection, workspaceRoot: workspaceRoot) {
        updatedManifest.requestOrder.removeAll {
          $0 == relativePath || $0.hasPrefix(relativePath + "/")
        }
        if collection.deletingLastPathComponent().standardizedFileURL
          == workspaceRoot.appendingPathComponent("collections").standardizedFileURL
        {
          updatedManifest.collectionOrder.removeAll { $0 == collection.lastPathComponent }
        }
      }
      let manifestChanged = updatedManifest != previousManifest
      if manifestChanged { try store.writeManifest(updatedManifest, to: workspaceRoot) }
      do {
        try store.deleteCollection(at: collection)
      } catch {
        if manifestChanged { try? store.writeManifest(previousManifest, to: workspaceRoot) }
        throw error
      }
      if let selectedRequest,
        selectedRequest.standardizedFileURL.path.hasPrefix(collectionPath)
      {
        self.selectedRequest = nil
        sidebarSelection = nil
      }
      manifest = updatedManifest
      expandedCollections.remove(collection)
      markLocalWorkspaceMutation()
      try reloadWorkspaceIndex(in: workspaceRoot)
      collectionToDelete = nil
      status = "Deleted folder \(collection.lastPathComponent)"
    } catch {
      collectionToDelete = nil
      status = "Delete folder failed: \(error.localizedDescription)"
    }
  }

  private func beginSidebarRename(_ target: SidebarRenameTarget) {
    switch target {
    case .collection(let url):
      guard url.lastPathComponent != "collections" else { return }
      sidebarRenameText = url.lastPathComponent
    case .request(let url):
      sidebarRenameText = requestTitle(url)
    }
    sidebarRenameTarget = target
    Task { @MainActor in
      await Task.yield()
      guard sidebarRenameTarget == target else { return }
      sidebarFocus = .rename(target)
    }
  }

  private func cancelSidebarRename() {
    sidebarRenameTarget = nil
    Task { @MainActor in
      await Task.yield()
      guard sidebarRenameTarget == nil else { return }
      sidebarFocus = .list
    }
  }

  private func finishSidebarRename() {
    guard let target = sidebarRenameTarget else { return }
    let newName = sidebarRenameText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !newName.isEmpty else {
      cancelSidebarRename()
      return
    }
    switch target {
    case .collection(let url):
      renameCollection(url, to: newName)
    case .request(let url):
      renameRequest(at: url, to: newName)
    }
    cancelSidebarRename()
  }

  private func renameCollection(_ url: URL, to name: String) {
    guard let workspaceRoot else { return }
    do {
      let store = WorkspaceStore()
      let previousManifest = try manifest ?? store.loadManifest(from: workspaceRoot)
      let destination = try store.renameCollection(at: url, to: name)
      var updatedManifest = previousManifest
      do {
        if let sourcePath = collectionRelativePath(url, workspaceRoot: workspaceRoot),
          let destinationPath = collectionRelativePath(destination, workspaceRoot: workspaceRoot)
        {
          updatedManifest.requestOrder = updatedManifest.requestOrder.map { path in
            guard path.hasPrefix(sourcePath + "/") else { return path }
            return destinationPath + path.dropFirst(sourcePath.count)
          }
          let collectionsRoot = workspaceRoot.appendingPathComponent("collections")
            .standardizedFileURL
          if url.deletingLastPathComponent().standardizedFileURL == collectionsRoot,
            let index = updatedManifest.collectionOrder.firstIndex(of: url.lastPathComponent)
          {
            updatedManifest.collectionOrder[index] = destination.lastPathComponent
          }
          try store.writeManifest(updatedManifest, to: workspaceRoot)
        }
      } catch {
        if destination != url { try? FileManager.default.moveItem(at: destination, to: url) }
        throw error
      }
      manifest = updatedManifest
      markLocalWorkspaceMutation()
      try reloadWorkspaceIndex(in: workspaceRoot)
      if expandedCollections.remove(url) != nil { expandedCollections.insert(destination) }
      if sidebarSelection == .collection(url) {
        sidebarSelection = .collection(destination)
      }
      if let selectedRequest, selectedRequest.path.hasPrefix(url.path + "/") {
        let movedRequest = destination.appendingPathComponent(
          String(selectedRequest.path.dropFirst(url.path.count + 1)))
        self.selectedRequest = movedRequest
        sidebarSelection = .request(movedRequest)
      }
      status = "Renamed folder to \(destination.lastPathComponent)"
    } catch {
      status = "Rename folder failed: \(error.localizedDescription)"
    }
  }

  private func beginRename(_ url: URL) {
    do {
      renameRequestURL = url
      if url == selectedRequest {
        renameRequestName = requestName
      } else {
        renameRequestName = try WorkspaceStore().loadRequest(from: url).name
      }
      isRenameRequestPresented = true
    } catch {
      renameRequestURL = nil
      status = "Could not load request name: \(error.localizedDescription)"
    }
  }

  private func renameRequest() {
    guard let oldURL = renameRequestURL else { return }
    renameRequest(at: oldURL, to: renameRequestName)
  }

  private func renameRequest(at oldURL: URL, to requestedName: String) {
    guard let workspaceRoot else { return }
    let newName = requestedName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !newName.isEmpty else { return }
    let baseName = requestFileBaseName(newName)
    var destination = oldURL.deletingLastPathComponent()
      .appendingPathComponent("\(baseName).toml")
    var suffix = 2
    while destination != oldURL && FileManager.default.fileExists(atPath: destination.path) {
      destination = oldURL.deletingLastPathComponent()
        .appendingPathComponent("\(baseName)-\(suffix).toml")
      suffix += 1
    }

    do {
      var document: RequestDocument
      if oldURL == selectedRequest {
        document = currentRequest()
      } else {
        document = try WorkspaceStore().loadRequest(from: oldURL)
      }
      let originalDocument = document
      document.name = newName
      let store = WorkspaceStore()
      var updatedManifest = try manifest ?? store.loadManifest(from: workspaceRoot)
      let oldPath = requestRelativePath(oldURL, workspaceRoot: workspaceRoot)
      let newPath = requestRelativePath(destination, workspaceRoot: workspaceRoot)
      if let oldPath, let newPath {
        updatedManifest.requestOrder = updatedManifest.requestOrder.map { path in
          path == oldPath ? newPath : path
        }
      }
      try store.writeRequest(document, to: destination)
      var sourceRemoved = false
      do {
        if destination != oldURL {
          try FileManager.default.removeItem(at: oldURL)
          sourceRemoved = true
        }
        if oldPath != nil, newPath != nil {
          try store.writeManifest(updatedManifest, to: workspaceRoot)
        }
      } catch {
        if destination != oldURL {
          try? FileManager.default.removeItem(at: destination)
          if sourceRemoved && !FileManager.default.fileExists(atPath: oldURL.path) {
            try? store.writeRequest(originalDocument, to: oldURL)
          }
        }
        throw error
      }
      manifest = updatedManifest

      try reloadWorkspaceIndex(in: workspaceRoot)
      if selectedRequest == oldURL {
        selectedRequest = destination
        sidebarSelection = .request(destination)
        requestName = newName
      }
      renameRequestURL = nil
      isRenameRequestPresented = false
      status = "Renamed \(newName)"
    } catch {
      status = "Rename failed: \(error.localizedDescription)"
    }
  }

  private func requestFileBaseName(_ value: String) -> String {
    let invalid = CharacterSet(charactersIn: "/\\:?*|<>\n\r\t")
    let sanitized = value
      .unicodeScalars
      .map { invalid.contains($0) ? "-" : String($0) }
      .joined()
      .split(whereSeparator: { $0 == " " || $0 == "-" })
      .joined(separator: "-")
      .trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
    return sanitized.isEmpty ? "request" : sanitized
  }

  private func collectionRelativePath(_ url: URL, workspaceRoot: URL) -> String? {
    let root = workspaceRoot.appendingPathComponent("collections", isDirectory: true)
      .standardizedFileURL
    let value = url.standardizedFileURL
    guard value.path.hasPrefix(root.path + "/") else { return nil }
    return String(value.path.dropFirst(root.path.count + 1))
  }

  private func requestRelativePath(_ url: URL, workspaceRoot: URL) -> String? {
    guard
      let relative = collectionRelativePath(
        url.deletingLastPathComponent(), workspaceRoot: workspaceRoot)
    else { return nil }
    return relative + "/" + url.lastPathComponent
  }

  private func removeRecentWorkspace(_ recent: RecentWorkspace) {
    do {
      try RecentWorkspaceStore().remove(recent)
      recentWorkspaces = RecentWorkspaceStore().load()
      let isCurrent =
        URL(fileURLWithPath: recent.path).standardizedFileURL
        == workspaceRoot?.standardizedFileURL
      if isCurrent {
        closeWorkspace()
      } else {
        status = "Removed " + recent.name + " from recent workspaces"
      }
    } catch {
      status = "Could not remove recent workspace: \(error.localizedDescription)"
    }
  }

  private func clearRecentWorkspaces() {
    do {
      let store = RecentWorkspaceStore()
      for recent in recentWorkspaces {
        try store.remove(recent)
      }
      recentWorkspaces = []
      if workspaceRoot != nil {
        closeWorkspace()
      } else {
        currentWorkspacePath = ""
        status = "Cleared recent workspaces"
      }
    } catch {
      status = "Could not clear recent workspaces: \(error.localizedDescription)"
    }
  }

  private func closeWorkspace() {
    stopActiveStreamingSessions()
    flushRequestSave()
    flushEnvironmentSave()
    requestSaveTask?.cancel()
    requestSaveTask = nil
    if let watcher {
      Task { await watcher.stop() }
    }
    workspaceRoot = nil
    manifest = nil
    environmentNames = []
    environmentName = ""
    environmentVariableRows = []
    environmentVariableDrafts = [:]
    environmentPersistedSignatures = [:]
    environmentVariablesLoadedFor = ""
    proxyConfiguration = nil
    requests = []
    collectionFolders = []
    requestNames = [:]
    requestMethods = [:]
    requestProtocols = [:]
    expandedCollections = []
    isWorkspaceExpanded = true
    selectedRequest = nil
    requestPersistedSignature = ""
    sidebarSelection = nil
    sidebarDropTarget = nil
    watcher = nil
    currentWorkspacePath = ""
    status = "Closed workspace"
  }

  private func clearSessionCookies() {
    cookieJars.removeAll()
    status = "Cleared session cookies"
  }

  private var deleteAllConfirmationBinding: Binding<Bool> {
    Binding(
      get: { deleteAllTarget != nil },
      set: { isPresented in
        if !isPresented { deleteAllTarget = nil }
      })
  }

  private func deleteAllFields() {
    guard let target = deleteAllTarget else { return }
    deleteAllTarget = nil
    Task { @MainActor in
      // Let the macOS confirmation sheet finish dismissing and end any active
      // text-field editing before removing rows from the backing collection.
      await Task.yield()
      switch target {
      case .queryParameters:
        queryParameters = []
      case .headers:
        headers = headers.filter { RequestHeaderDefaults.isUserAgent($0.name) }
      case .formFields:
        formFields = []
      case .multipartParts:
        multipartParts = []
      }
    }
  }

  private var requestBodyEditor: some View {
    RequestBodyEditor(
      bodyMode: $bodyMode,
      jsonEditorMode: $jsonEditorMode,
      jsonBuilderItems: $jsonBuilderItems,
      jsonBuilderSupported: $jsonBuilderSupported,
      bodyText: $bodyText,
      formFields: $formFields,
      multipartParts: $multipartParts,
      status: $status,
      accent: Self.accent,
      accentSoft: accentSoft,
      surface: surface,
      surfaceRaised: surfaceRaised,
      inputSurface: inputSurface,
      dividerColor: dividerColor,
      onDeleteAllFormFields: { deleteAllTarget = .formFields },
      onDeleteAllMultipartParts: { deleteAllTarget = .multipartParts },
      onChooseMultipartFile: chooseMultipartFile)
  }

  private func chooseMultipartFile(_ id: UUID) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.allowedContentTypes = [.data]
    panel.begin { response in
      guard response == .OK, let fileURL = panel.url else { return }
      applyMultipartFile(fileURL, to: id)
    }
  }

  private func applyMultipartFile(_ fileURL: URL, to id: UUID) {
    guard let multipartFileIndex = multipartParts.firstIndex(where: { $0.id == id }) else {
      return
    }
    let path: String
    if let workspaceRoot, fileURL.path.hasPrefix(workspaceRoot.path + "/") {
      path = String(fileURL.path.dropFirst(workspaceRoot.path.count + 1))
    } else {
      path = fileURL.path
    }
    multipartParts[multipartFileIndex].filePath = path
    multipartParts[multipartFileIndex].value = nil
    multipartParts[multipartFileIndex].valueKind = MultipartValueKind.file.rawValue
  }

  private var sseBodyDisabledView: some View {
    VStack(spacing: 10) {
      Image(systemName: "dot.radiowaves.left.and.right")
        .font(.system(size: 28))
        .foregroundStyle(Self.accent)
      Text("SSE requests do not have a request body")
        .font(.headline)
      Text("SSE uses a GET request and receives events from the server.")
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var getBodyDisabledView: some View {
    VStack(spacing: 10) {
      Image(systemName: "arrow.right.circle")
        .font(.system(size: 28))
        .foregroundStyle(Self.accent)
      Text("GET requests do not use a request body")
        .font(.headline)
      Text("Choose a method that supports a request body to edit body content.")
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(24)
  }

  private var webSocketBodyDisabledView: some View {
    VStack(spacing: 10) {
      Image(systemName: "network")
        .font(.system(size: 28))
        .foregroundStyle(Self.accent)
      Text("WebSocket requests do not have a request body")
        .font(.headline)
      Text("Messages are sent after the WebSocket connection is established.")
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(24)
  }

  private var headerCount: Int {
    headers.filter(\.enabled).count
      + (automaticAccept == nil ? 0 : 1)
      + (automaticContentType == nil ? 0 : 1)
  }

  private var automaticAccept: String? {
    requestProtocol == .http ? RequestHeaderDefaults.acceptValue : nil
  }

  private func startSend() {
    guard !isSending else { return }
    sendTask = Task { @MainActor in await send() }
  }

  private func requestSend() {
    if confirmProductionRequests,
      EnvironmentSafety().requiresConfirmation(environmentName: environmentName, method: method)
    {
      isProductionConfirmationPresented = true
    } else {
      startSend()
    }
  }

  private func send() async {
    if requestProtocol == .sse {
      startSSESession()
      return
    }
    if requestProtocol == .websocket {
      startWebSocketSession()
      return
    }
    isSending = true
    status = "Sending…"
    response = ""
    responsePretty = ""
    responseTree = []
    responseData = nil
    responseContentType = ""
    responseHeaderRows = []
    responseCookieRows = []
    responseIsTruncated = false
    cleanupResponsePreview()
    responseStatusCode = nil
    responseDuration = ""
    responseByteCount = 0
    assertionEvaluations = []
    cleanupFullResponseSpool()
    defer {
      isSending = false
      sendTask = nil
    }
    do {
      let request = currentRequest()
      let fullResponseURL: URL?
      if captureFullResponse {
        let spoolURL = try makeFullResponseSpoolURL()
        fullResponseURL = spoolURL
        lastFullResponseURL = spoolURL
      } else {
        fullResponseURL = nil
        lastFullResponseURL = nil
      }
      let selectedManifest = manifest
      let selectedEnvironmentName = environmentName
      let selectedWorkspaceRoot = workspaceRoot
      let cookieKey =
        "\(selectedManifest?.id.uuidString ?? selectedWorkspaceRoot?.path ?? "scratch"):\(selectedEnvironmentName)"
      let cookieJar = cookieJars[cookieKey] ?? CookieJar()
      cookieJars[cookieKey] = cookieJar
      let mediaResponseDirectory = responseSpoolDirectoryURL()
      let output = try await RequestExecutionService().execute(
        request: request, environment: try activeEnvironment(),
        environmentName: selectedEnvironmentName, manifest: selectedManifest,
        workspaceRoot: selectedWorkspaceRoot, proxy: proxyConfiguration,
        cookieJar: cookieJar, fullResponseURL: fullResponseURL,
        mediaResponseDirectory: mediaResponseDirectory,
        timeout: requestTimeout, maxResponseBytes: maxResponseBytes)
      status = output.status
      responseStatusCode = output.statusCode
      responseDuration = output.duration
      responseByteCount = output.byteCount
      response = output.response
      responsePretty = output.prettyResponse
      responseTree = output.responseTree
      responseData = output.bodyData
      responseContentType = output.contentType
      responseHeaderRows = output.headerRows
      responseCookieRows = output.cookieRows
      let isMedia =
        output.contentType.lowercased().hasPrefix("image/")
        || output.contentType.lowercased().hasPrefix("audio/")
        || output.contentType.lowercased().hasPrefix("video/")
      if isMedia, let fullResponseURL = output.fullResponseURL {
        responsePreviewURL = fullResponseURL
        responsePreviewUsesFullResponseSpool = true
        responseIsTruncated = false
      } else {
        responseIsTruncated = output.isTruncated
        if output.contentType.lowercased().hasPrefix("audio/")
          || output.contentType.lowercased().hasPrefix("video/")
        {
          responsePreviewURL = try? makeResponsePreviewURL(
            data: output.bodyData, contentType: output.contentType)
        }
      }
      assertionEvaluations = output.assertionEvaluations
      lastFullResponseURL = output.fullResponseURL
      responseBodyMode = output.prettyResponse.isEmpty ? .raw : .pretty
      responseTab = .preview
    } catch is CancellationError {
      if canSaveCapturedResponse {
        status = "Cancelled · partial response available"
        response = "Request cancelled. Use Save full response to keep any received bytes."
      } else {
        status = "Cancelled"
        response = "Request cancelled before response bytes were captured."
      }
      responseStatusCode = nil
    } catch {
      if let biuError = error as? BiuError {
        status = "\(biuError.category.rawValue.capitalized): \(biuError.localizedDescription)"
      } else {
        status = "Failed"
      }
      response = error.localizedDescription
      responseStatusCode = nil
      responseDuration = ""
      responseByteCount = 0
      responsePretty = ""
      responseTree = []
      assertionEvaluations = []
      responseData = nil
      responseContentType = ""
      responseHeaderRows = []
      responseCookieRows = []
      responseIsTruncated = false
      cleanupResponsePreview()
      responseBodyMode = .raw
      cleanupFullResponseSpool()
    }
  }

  private func startSSESession() {
    do {
      let selectedManifest = manifest
      let selectedEnvironmentName = environmentName
      let selectedWorkspaceRoot = workspaceRoot
      let cookieKey =
        "\(selectedManifest?.id.uuidString ?? selectedWorkspaceRoot?.path ?? "scratch"):\(selectedEnvironmentName)"
      let cookieJar = cookieJars[cookieKey] ?? CookieJar()
      cookieJars[cookieKey] = cookieJar
      sseSession.start(
        request: currentRequest(), environment: try activeEnvironment(),
        environmentName: selectedEnvironmentName, manifest: selectedManifest,
        workspaceRoot: selectedWorkspaceRoot, proxy: proxyConfiguration,
        cookieJar: cookieJar, timeout: requestTimeout)
      status = sseSession.state == .failed ? sseSession.statusMessage : "SSE session started"
    } catch {
      status = error.localizedDescription
    }
  }

  private func startWebSocketSession() {
    do {
      let selectedManifest = manifest
      let selectedEnvironmentName = environmentName
      let selectedWorkspaceRoot = workspaceRoot
      let cookieKey =
        "\(selectedManifest?.id.uuidString ?? selectedWorkspaceRoot?.path ?? "scratch"):\(selectedEnvironmentName)"
      let cookieJar = cookieJars[cookieKey] ?? CookieJar()
      cookieJars[cookieKey] = cookieJar
      webSocketSession.start(
        request: currentRequest(), environment: try activeEnvironment(),
        environmentName: selectedEnvironmentName, manifest: selectedManifest,
        workspaceRoot: selectedWorkspaceRoot, proxy: proxyConfiguration,
        cookieJar: cookieJar, timeout: requestTimeout)
      status =
        webSocketSession.state == .failed
        ? webSocketSession.statusMessage : "WebSocket session started"
    } catch {
      status = error.localizedDescription
    }
  }

  private func load(_ url: URL) {
    requestSaveTask?.cancel()
    requestSaveTask = nil
    stopActiveStreamingSessions()
    isSending = false
    do {
      let request = try WorkspaceStore().loadRequest(from: url)
      selectedRequest = url
      try applyRequest(request)
      status = "Loaded \(request.name)"
      response = ""
      responsePretty = ""
      responseTree = []
      assertionEvaluations = []
      responseData = nil
      responseContentType = ""
      responseHeaderRows = []
      responseCookieRows = []
      responseIsTruncated = false
      cleanupResponsePreview()
      cleanupFullResponseSpool()
      responseTab = .preview
      responseBodyMode = .raw
    } catch {
      status = error.localizedDescription
    }
  }

  private func stopActiveStreamingSessions() {
    if sseSession.isActive {
      sseSession.stop()
    }
    if webSocketSession.isActive {
      webSocketSession.stop()
    }
  }

  private func selectRequest(_ url: URL) {
    flushRequestSave()
    sidebarSelection = .request(url)
    selectedRequest = url
    load(url)
    Task { @MainActor in
      await Task.yield()
      guard selectedRequest == url else { return }
      sidebarFocus = .list
    }
  }

  private func applyRequest(_ request: RequestDocument) throws {
    let snapshot = RequestDocumentMapper.editorSnapshot(
      from: request, defaultUserAgent: defaultUserAgent)
    requestID = snapshot.id
    requestName = snapshot.name
    guard let loadedProtocol = RequestProtocol(rawValue: snapshot.protocolName.lowercased()) else {
      throw BiuError.unsupported(
        "Unsupported request protocol '\(snapshot.protocolName)'")
    }
    requestProtocol = loadedProtocol
    method = snapshot.method
    url = snapshot.url
    endpointURL = snapshot.queryDocument.baseURL
    queryDocument = snapshot.queryDocument
    queryParameters = snapshot.queryParameters
    requestAuth = snapshot.auth
    requestVariableRows = VariableRow.rows(from: snapshot.variables)
    requestAssertions = snapshot.assertions
    headers = snapshot.headers
    bodyMode = snapshot.bodyMode
    bodyText = snapshot.bodyText
    bodyContentType = snapshot.bodyContentType
    formFields = snapshot.formFields
    multipartParts = snapshot.multipartParts
    jsonEditorMode = snapshot.jsonEditorMode
    jsonBuilderItems = snapshot.jsonBuilderItems
    jsonBuilderSupported = snapshot.jsonBuilderSupported
    webSocketSubprotocolsText = snapshot.webSocketSubprotocols.joined(separator: ", ")
    if requestProtocol == .sse || requestProtocol == .websocket {
      method = .get
      bodyMode = .none
      bodyText = ""
      formFields = []
      multipartParts = []
    }
    requestTab = .params
    requestPersistedSignature = requestSignature(for: currentRequest())
  }

  private func currentRequest() -> RequestDocument {
    var requestURLDocument = queryDocument
    requestURLDocument.parameters = queryParameters
    let requestURL = URLQueryEditor().render(requestURLDocument)
    return RequestDocumentMapper.document(
      id: requestID, name: requestName, protocolName: requestProtocol.rawValue,
      method: method, url: requestURL,
      queryParameters: queryParameters, headers: headers,
      auth: requestAuth, bodyMode: bodyMode, bodyText: bodyText,
      bodyContentType: bodyContentType, formFields: formFields,
      multipartParts: multipartParts, jsonEditorMode: jsonEditorMode,
      jsonBuilderItems: jsonBuilderItems, jsonBuilderSupported: jsonBuilderSupported,
      variables: variableValues(from: requestVariableRows), assertions: requestAssertions,
      webSocketSubprotocols: parsedWebSocketSubprotocols)
  }

  private var parsedWebSocketSubprotocols: [String] {
    webSocketSubprotocolsText
      .split(separator: ",", omittingEmptySubsequences: true)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  private var requestEditorSignature: String {
    guard selectedRequest != nil else { return "" }
    return requestSignature(for: currentRequest())
  }

  private func requestSignature(for request: RequestDocument) -> String {
    guard let data = try? JSONEncoder().encode(request) else {
      return "\(request.id.uuidString)\u{1f}\(request.name)\u{1f}\(request.url)"
    }
    return data.base64EncodedString()
  }

  private func syncEndpointURLIfChanged() {
    let parsed = URLQueryEditor().parse(endpointURL)
    let currentSignature = queryParameters.map { "\($0.name)\u{1f}\($0.value)\u{1f}\($0.enabled)" }
    let parsedSignature = parsed.parameters.map { "\($0.name)\u{1f}\($0.value)\u{1f}\($0.enabled)" }
    queryDocument.baseURL = parsed.baseURL
    queryDocument.fragment = parsed.fragment
    if currentSignature != parsedSignature {
      queryParameters = parsed.parameters
    }
    queryDocument.parameters = queryParameters
    url = URLQueryEditor().render(queryDocument)
  }

  private func selectMethod(_ newMethod: HTTPMethod) {
    guard requestProtocol == .http || newMethod == .get else {
      status = "SSE and WebSocket requests must use GET"
      return
    }
    method = newMethod
    if newMethod == .get && requestTab == .body {
      requestTab = .params
    }
    save(methodOverride: newMethod)
  }

  private func save(methodOverride: HTTPMethod? = nil) {
    guard let selectedRequest else {
      status = "Choose a workspace request before saving"
      return
    }
    requestSaveTask?.cancel()
    requestSaveTask = nil
    var request = currentRequest()
    if let methodOverride { request.method = methodOverride }
    persistRequest(
      request, to: selectedRequest, signature: requestSignature(for: request), updateStatus: true)
  }

  private func persistRequest(
    _ request: RequestDocument, to url: URL, signature: String, updateStatus: Bool = false
  ) {
    do {
      try WorkspaceStore().writeRequest(request, to: url)
      requestMethods[url] = request.method
      if let requestProtocol = request.requestProtocol {
        requestProtocols[url] = requestProtocol
      }
      if url == selectedRequest {
        requestPersistedSignature = signature
      }
      markLocalWorkspaceMutation()
      if updateStatus { status = "Saved \(request.name)" }
    } catch {
      status = "Save failed: \(error.localizedDescription)"
    }
  }

  private func markLocalWorkspaceMutation() {
    guard let watcher else { return }
    Task { await watcher.markLocalMutation() }
  }

  private func flushRequestSave() {
    requestSaveTask?.cancel()
    requestSaveTask = nil
    guard let selectedRequest, !requestEditorSignature.isEmpty,
      requestEditorSignature != requestPersistedSignature
    else { return }
    let request = currentRequest()
    persistRequest(
      request, to: selectedRequest, signature: requestSignature(for: request), updateStatus: false)
  }

  private func copyAsCurl() {
    do {
      let request = currentRequest()
      let keychain = KeychainSecretStore()
      let secretValues = SecretValueCollector()
      let selectedManifest = manifest
      let selectedEnvironmentName = environmentName
      let selectedWorkspaceRoot = workspaceRoot
      let prepared = try RequestPreparer().prepare(
        request,
        environment: try activeEnvironment(),
        secretLookup: { name in
          guard let selectedManifest, !selectedEnvironmentName.isEmpty else { return nil }
          return secretValues.lookup(name) {
            keychain.get(
              workspaceID: selectedManifest.id, environment: selectedEnvironmentName, name: $0)
          }
        },
        fileBaseURL: selectedWorkspaceRoot)
      let curl = CurlExporter().export(prepared, secretValues: secretValues.values)
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(curl, forType: .string)
      status = "Copied cURL command"
    } catch {
      status = "Copy cURL failed: \(error.localizedDescription)"
    }
  }

  private func compareConflict() {
    guard let conflictURL else { return }
    do {
      let store = WorkspaceStore()
      let disk = store.renderRequest(try store.loadRequest(from: conflictURL), redacted: true)
      let editorSummary = store.renderRequest(currentRequest(), redacted: true)
      comparisonText =
        "ON DISK\n========\n\(disk)\n\nCURRENT EDITOR\n==============\n\(editorSummary)"
      isComparePresented = true
    } catch {
      status = "Compare failed: \(error.localizedDescription)"
    }
  }

  private func keepMineAfterConflict() {
    guard let conflictURL else { return }
    do {
      let disk = try String(contentsOf: conflictURL, encoding: .utf8)
      let recovery = try WorkspaceStore().writeRecoveryCopy(content: disk, for: conflictURL)
      try WorkspaceStore().writeRequest(currentRequest(), to: conflictURL)
      markLocalWorkspaceMutation()
      status = "Kept local edits; recovery copy: \(recovery.lastPathComponent)"
      self.conflictURL = nil
    } catch {
      status = "Keep Mine failed: \(error.localizedDescription)"
    }
  }

  private func saveFullResponse() async {
    guard let workspaceRoot else {
      status = "Open a workspace before saving a full response"
      return
    }
    guard let source = lastFullResponseURL,
      FileManager.default.fileExists(atPath: source.path)
    else {
      status = "No full response is available; send the request again"
      return
    }
    let output = workspaceRoot.appendingPathComponent(".biu/responses")
      .appendingPathComponent(
        "\(requestID.uuidString.lowercased())-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString).body"
      )
    do {
      try FileManager.default.createDirectory(
        at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
      try FileManager.default.copyItem(at: source, to: output)
      status = "Saved full response to \(output.path)"
    } catch is CancellationError {
      status = "Full response save cancelled"
    } catch {
      status = "Full response save failed: \(error.localizedDescription)"
    }
  }

  private var canSaveCapturedResponse: Bool {
    guard let lastFullResponseURL else { return false }
    return FileManager.default.fileExists(atPath: lastFullResponseURL.path)
  }

  private func makeFullResponseSpoolURL() throws -> URL {
    let directory = responseSpoolDirectoryURL()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory.appendingPathComponent("\(UUID().uuidString).response")
  }

  private func responseSpoolDirectoryURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("Biu", isDirectory: true)
  }

  private static func cleanupStaleResponseSpools() {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "Biu", isDirectory: true)
    guard
      let files = try? FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: [.contentModificationDateKey],
        options: [.skipsHiddenFiles])
    else { return }
    let cutoff = Date(timeIntervalSinceNow: -24 * 60 * 60)
    for file in files {
      guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey]),
        let modified = values.contentModificationDate, modified < cutoff
      else { continue }
      try? FileManager.default.removeItem(at: file)
    }
  }

  private func makeResponsePreviewURL(data: Data, contentType: String) throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "Biu", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let mime =
      contentType.split(separator: ";", maxSplits: 1).first.map(String.init)?.lowercased()
      ?? "application/octet-stream"
    let fileExtension: String
    switch mime {
    case "audio/mpeg": fileExtension = "mp3"
    case "audio/wav", "audio/x-wav": fileExtension = "wav"
    case "audio/mp4": fileExtension = "m4a"
    case "video/mp4": fileExtension = "mp4"
    case "video/quicktime": fileExtension = "mov"
    case "video/webm": fileExtension = "webm"
    default: fileExtension = "media"
    }
    let url = directory.appendingPathComponent("\(UUID().uuidString).\(fileExtension)")
    try data.write(to: url, options: .atomic)
    return url
  }

  private func cleanupFullResponseSpool() {
    if let lastFullResponseURL {
      try? FileManager.default.removeItem(at: lastFullResponseURL)
    }
    lastFullResponseURL = nil
  }

  private func cleanupResponsePreview() {
    if let responsePreviewURL {
      if !responsePreviewUsesFullResponseSpool {
        try? FileManager.default.removeItem(at: responsePreviewURL)
      }
    }
    responsePreviewURL = nil
    responsePreviewUsesFullResponseSpool = false
  }

  private func activeEnvironment() throws -> BiuCore.Environment? {
    guard let workspaceRoot, !environmentName.isEmpty else { return nil }
    if environmentVariablesLoadedFor == environmentName {
      return BiuCore.Environment(
        name: environmentName, values: variableValues(from: environmentVariableRows))
    }
    let url = workspaceRoot.appendingPathComponent("environments")
      .appendingPathComponent("\(environmentName).toml")
    return try WorkspaceStore().loadEnvironment(from: url, name: environmentName)
  }
}

private struct WindowAccessor: NSViewRepresentable {
  let onResolve: (NSWindow) -> Void

  func makeNSView(context: Context) -> WindowResolvingView {
    WindowResolvingView(onResolve: onResolve)
  }

  func updateNSView(_ nsView: WindowResolvingView, context: Context) {
    if let window = nsView.window { onResolve(window) }
  }
}

private final class WindowResolvingView: NSView {
  private let onResolve: (NSWindow) -> Void

  init(onResolve: @escaping (NSWindow) -> Void) {
    self.onResolve = onResolve
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if let window { onResolve(window) }
  }
}
