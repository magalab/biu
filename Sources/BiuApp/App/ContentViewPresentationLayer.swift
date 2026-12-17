import BiuCore
import SwiftUI

/// Applies the presentations, keyboard actions, and persistence hooks shared by the main window.
///
/// Keeping these modifiers out of `ContentView.body` is important on macOS: a long chain of
/// alerts, sheets, overlays, and change handlers makes SwiftUI's view type extremely expensive to
/// type-check. This layer deliberately communicates with the app through bindings and callbacks.
struct ContentViewPresentationLayer<Content: View, CommandPalette: View>: View {
  let content: Content

  @Binding var isImporterPresented: Bool
  @Binding var isConflictAlertPresented: Bool
  @Binding var isEnvironmentConflictAlertPresented: Bool
  @Binding var isRenameRequestPresented: Bool
  @Binding var renameRequestName: String
  @Binding var isNewCollectionPresented: Bool
  @Binding var newCollectionName: String
  @Binding var confirmation: RequestConfirmation?
  @Binding var deleteAllPresented: Bool
  @Binding var isComparePresented: Bool
  @Binding var isCommandPalettePresented: Bool
  @Binding var isNewEnvironmentPresented: Bool
  @Binding var isDeleteEnvironmentPresented: Bool
  @Binding var newEnvironmentName: String
  @Binding var captureFullResponseByDefault: Bool
  @Binding var environmentName: String
  @Binding var environmentRows: [VariableRow]

  let deleteCollectionPresented: Binding<Bool>
  let deleteRequestPresented: Binding<Bool>
  let comparisonText: String
  let method: HTTPMethod
  let requestProtocol: RequestProtocol
  let rpcMethodPath: String?
  let requestEditorSignature: String
  let commandPalette: CommandPalette
  let onCommandPaletteDismissed: () -> Void
  let accent: Color
  let surfaceRaised: Color
  let inputSurface: Color
  let borderColor: Color

  let onImportResult: (Result<[URL], Error>) -> Void
  let onReloadConflict: () -> Void
  let onCompareConflict: () -> Void
  let onKeepMineAfterConflict: () -> Void
  let onCancelConflict: () -> Void
  let onReloadEnvironmentConflict: () -> Void
  let onKeepEnvironmentConflict: () -> Void
  let onCancelEnvironmentConflict: () -> Void
  let onRenameRequest: () -> Void
  let onCancelRenameRequest: () -> Void
  let onCreateCollection: () -> Void
  let onCancelCreateCollection: () -> Void
  let onDeleteCollection: () -> Void
  let onCancelDeleteCollection: () -> Void
  let onDeleteRequest: () -> Void
  let onCancelDeleteRequest: () -> Void
  let onStartSend: () -> Void
  let onConfirmMQTTPublish: () -> Void
  let onDeleteAll: () -> Void
  let onCancelDeleteAll: () -> Void
  let onDismissComparison: () -> Void
  let onCreateEnvironment: () -> Void
  let onDeleteEnvironment: () -> Void
  let onExit: () -> Void
  let onCaptureFullResponseChanged: (Bool) -> Void
  let onEnvironmentNameChanged: (String) -> Void
  let onEnvironmentRowsChanged: ([VariableRow]) -> Void
  let onRequestSignatureChanged: (String) -> Void
  let onSceneBackground: () -> Void
  let onClearSessionCookies: () -> Void
  let onShowResponseSearch: () -> Void
  let onShowCommandPalette: () -> Void
  let onShowRequestPicker: () -> Void
  let onCreateRequest: () -> Void
  let onToggleSidebar: () -> Void
  let onFocusURLBar: () -> Void
  let onCopyAsCurl: () -> Void

  @SwiftUI.Environment(\.scenePhase) private var scenePhase

  init(
    @ViewBuilder content: () -> Content,
    isImporterPresented: Binding<Bool>,
    isConflictAlertPresented: Binding<Bool>,
    isEnvironmentConflictAlertPresented: Binding<Bool>,
    isRenameRequestPresented: Binding<Bool>,
    renameRequestName: Binding<String>,
    isNewCollectionPresented: Binding<Bool>,
    newCollectionName: Binding<String>,
    confirmation: Binding<RequestConfirmation?>,
    deleteAllPresented: Binding<Bool>,
    isComparePresented: Binding<Bool>,
    isCommandPalettePresented: Binding<Bool>,
    isNewEnvironmentPresented: Binding<Bool>,
    isDeleteEnvironmentPresented: Binding<Bool>,
    newEnvironmentName: Binding<String>,
    captureFullResponseByDefault: Binding<Bool>,
    environmentName: Binding<String>,
    environmentRows: Binding<[VariableRow]>,
    deleteCollectionPresented: Binding<Bool>,
    deleteRequestPresented: Binding<Bool>,
    comparisonText: String,
    method: HTTPMethod,
    requestEditorSignature: String,
    requestProtocol: RequestProtocol,
    rpcMethodPath: String?,
    @ViewBuilder commandPalette: () -> CommandPalette,
    onCommandPaletteDismissed: @escaping () -> Void,
    accent: Color,
    surfaceRaised: Color,
    inputSurface: Color,
    borderColor: Color,
    onImportResult: @escaping (Result<[URL], Error>) -> Void,
    onReloadConflict: @escaping () -> Void,
    onCompareConflict: @escaping () -> Void,
    onKeepMineAfterConflict: @escaping () -> Void,
    onCancelConflict: @escaping () -> Void,
    onReloadEnvironmentConflict: @escaping () -> Void,
    onKeepEnvironmentConflict: @escaping () -> Void,
    onCancelEnvironmentConflict: @escaping () -> Void,
    onRenameRequest: @escaping () -> Void,
    onCancelRenameRequest: @escaping () -> Void,
    onCreateCollection: @escaping () -> Void,
    onCancelCreateCollection: @escaping () -> Void,
    onDeleteCollection: @escaping () -> Void,
    onCancelDeleteCollection: @escaping () -> Void,
    onDeleteRequest: @escaping () -> Void,
    onCancelDeleteRequest: @escaping () -> Void,
    onStartSend: @escaping () -> Void,
    onConfirmMQTTPublish: @escaping () -> Void,
    onDeleteAll: @escaping () -> Void,
    onCancelDeleteAll: @escaping () -> Void,
    onDismissComparison: @escaping () -> Void,
    onCreateEnvironment: @escaping () -> Void,
    onDeleteEnvironment: @escaping () -> Void,
    onExit: @escaping () -> Void,
    onCaptureFullResponseChanged: @escaping (Bool) -> Void,
    onEnvironmentNameChanged: @escaping (String) -> Void,
    onEnvironmentRowsChanged: @escaping ([VariableRow]) -> Void,
    onRequestSignatureChanged: @escaping (String) -> Void,
    onSceneBackground: @escaping () -> Void,
    onClearSessionCookies: @escaping () -> Void,
    onShowResponseSearch: @escaping () -> Void,
    onShowCommandPalette: @escaping () -> Void,
    onShowRequestPicker: @escaping () -> Void,
    onCreateRequest: @escaping () -> Void,
    onToggleSidebar: @escaping () -> Void,
    onFocusURLBar: @escaping () -> Void,
    onCopyAsCurl: @escaping () -> Void
  ) {
    self.content = content()
    self._isImporterPresented = isImporterPresented
    self._isConflictAlertPresented = isConflictAlertPresented
    self._isEnvironmentConflictAlertPresented = isEnvironmentConflictAlertPresented
    self._isRenameRequestPresented = isRenameRequestPresented
    self._renameRequestName = renameRequestName
    self._isNewCollectionPresented = isNewCollectionPresented
    self._newCollectionName = newCollectionName
    self._confirmation = confirmation
    self._deleteAllPresented = deleteAllPresented
    self._isComparePresented = isComparePresented
    self._isCommandPalettePresented = isCommandPalettePresented
    self._isNewEnvironmentPresented = isNewEnvironmentPresented
    self._isDeleteEnvironmentPresented = isDeleteEnvironmentPresented
    self._newEnvironmentName = newEnvironmentName
    self._captureFullResponseByDefault = captureFullResponseByDefault
    self._environmentName = environmentName
    self._environmentRows = environmentRows
    self.deleteCollectionPresented = deleteCollectionPresented
    self.deleteRequestPresented = deleteRequestPresented
    self.comparisonText = comparisonText
    self.method = method
    self.requestProtocol = requestProtocol
    self.rpcMethodPath = rpcMethodPath
    self.requestEditorSignature = requestEditorSignature
    self.commandPalette = commandPalette()
    self.onCommandPaletteDismissed = onCommandPaletteDismissed
    self.accent = accent
    self.surfaceRaised = surfaceRaised
    self.inputSurface = inputSurface
    self.borderColor = borderColor
    self.onImportResult = onImportResult
    self.onReloadConflict = onReloadConflict
    self.onCompareConflict = onCompareConflict
    self.onKeepMineAfterConflict = onKeepMineAfterConflict
    self.onCancelConflict = onCancelConflict
    self.onReloadEnvironmentConflict = onReloadEnvironmentConflict
    self.onKeepEnvironmentConflict = onKeepEnvironmentConflict
    self.onCancelEnvironmentConflict = onCancelEnvironmentConflict
    self.onRenameRequest = onRenameRequest
    self.onCancelRenameRequest = onCancelRenameRequest
    self.onCreateCollection = onCreateCollection
    self.onCancelCreateCollection = onCancelCreateCollection
    self.onDeleteCollection = onDeleteCollection
    self.onCancelDeleteCollection = onCancelDeleteCollection
    self.onDeleteRequest = onDeleteRequest
    self.onCancelDeleteRequest = onCancelDeleteRequest
    self.onStartSend = onStartSend
    self.onConfirmMQTTPublish = onConfirmMQTTPublish
    self.onDeleteAll = onDeleteAll
    self.onCancelDeleteAll = onCancelDeleteAll
    self.onDismissComparison = onDismissComparison
    self.onCreateEnvironment = onCreateEnvironment
    self.onDeleteEnvironment = onDeleteEnvironment
    self.onExit = onExit
    self.onCaptureFullResponseChanged = onCaptureFullResponseChanged
    self.onEnvironmentNameChanged = onEnvironmentNameChanged
    self.onEnvironmentRowsChanged = onEnvironmentRowsChanged
    self.onRequestSignatureChanged = onRequestSignatureChanged
    self.onSceneBackground = onSceneBackground
    self.onClearSessionCookies = onClearSessionCookies
    self.onShowResponseSearch = onShowResponseSearch
    self.onShowCommandPalette = onShowCommandPalette
    self.onShowRequestPicker = onShowRequestPicker
    self.onCreateRequest = onCreateRequest
    self.onToggleSidebar = onToggleSidebar
    self.onFocusURLBar = onFocusURLBar
    self.onCopyAsCurl = onCopyAsCurl
  }

  var body: some View {
    observedContent
      .background {
        Button("", action: onShowCommandPalette)
          .keyboardShortcut("k", modifiers: [.command])
          .frame(width: 0, height: 0)
          .opacity(0)
        Button("", action: onShowRequestPicker)
          .keyboardShortcut("p", modifiers: [.command])
          .frame(width: 0, height: 0)
          .opacity(0)
        Button("", action: onShowResponseSearch)
          .keyboardShortcut("f", modifiers: [.command])
          .frame(width: 0, height: 0)
          .opacity(0)
        Button("", action: onShowCommandPalette)
          .keyboardShortcut("f", modifiers: [.command, .shift])
          .frame(width: 0, height: 0)
          .opacity(0)
        Button("", action: onCreateRequest)
          .keyboardShortcut("n", modifiers: [.command])
          .frame(width: 0, height: 0)
          .opacity(0)
        Button("", action: onToggleSidebar)
          .keyboardShortcut("b", modifiers: [.command])
          .frame(width: 0, height: 0)
          .opacity(0)
        Button("", action: onFocusURLBar)
          .keyboardShortcut("l", modifiers: [.command])
          .frame(width: 0, height: 0)
          .opacity(0)
        Button("", action: onCopyAsCurl)
          .keyboardShortcut("c", modifiers: [.command, .shift])
          .frame(width: 0, height: 0)
          .opacity(0)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var observedContent: some View {
    ContentViewDialogs(
      content: { content },
      isImporterPresented: $isImporterPresented,
      isConflictAlertPresented: $isConflictAlertPresented,
      isEnvironmentConflictAlertPresented: $isEnvironmentConflictAlertPresented,
      isRenameRequestPresented: $isRenameRequestPresented,
      renameRequestName: $renameRequestName,
      isNewCollectionPresented: $isNewCollectionPresented,
      newCollectionName: $newCollectionName,
      confirmation: $confirmation,
      deleteAllPresented: $deleteAllPresented,
      isComparePresented: $isComparePresented,
      isCommandPalettePresented: $isCommandPalettePresented,
      isNewEnvironmentPresented: $isNewEnvironmentPresented,
      isDeleteEnvironmentPresented: $isDeleteEnvironmentPresented,
      newEnvironmentName: $newEnvironmentName,
      environmentName: $environmentName,
      deleteCollectionPresented: deleteCollectionPresented,
      deleteRequestPresented: deleteRequestPresented,
      comparisonText: comparisonText,
      method: method,
      requestProtocol: requestProtocol,
      rpcMethodPath: rpcMethodPath,
      commandPalette: { commandPalette },
      onCommandPaletteDismissed: onCommandPaletteDismissed,
      accent: accent,
      surfaceRaised: surfaceRaised,
      inputSurface: inputSurface,
      borderColor: borderColor,
      onImportResult: onImportResult,
      onReloadConflict: onReloadConflict,
      onCompareConflict: onCompareConflict,
      onKeepMineAfterConflict: onKeepMineAfterConflict,
      onCancelConflict: onCancelConflict,
      onReloadEnvironmentConflict: onReloadEnvironmentConflict,
      onKeepEnvironmentConflict: onKeepEnvironmentConflict,
      onCancelEnvironmentConflict: onCancelEnvironmentConflict,
      onRenameRequest: onRenameRequest,
      onCancelRenameRequest: onCancelRenameRequest,
      onCreateCollection: onCreateCollection,
      onCancelCreateCollection: onCancelCreateCollection,
      onDeleteCollection: onDeleteCollection,
      onCancelDeleteCollection: onCancelDeleteCollection,
      onDeleteRequest: onDeleteRequest,
      onCancelDeleteRequest: onCancelDeleteRequest,
      onStartSend: onStartSend,
      onConfirmMQTTPublish: onConfirmMQTTPublish,
      onDeleteAll: onDeleteAll,
      onCancelDeleteAll: onCancelDeleteAll,
      onDismissComparison: onDismissComparison,
      onCreateEnvironment: onCreateEnvironment,
      onDeleteEnvironment: onDeleteEnvironment
    )
    .onExitCommand(perform: onExit)
    .onChange(of: captureFullResponseByDefault) { _, value in
      onCaptureFullResponseChanged(value)
    }
    .onChange(of: environmentName) { _, newName in
      onEnvironmentNameChanged(newName)
    }
    .onChange(of: environmentRows) { _, newRows in
      onEnvironmentRowsChanged(newRows)
    }
    .onChange(of: requestEditorSignature) { _, newSignature in
      onRequestSignatureChanged(newSignature)
    }
    .onChange(of: scenePhase) { _, phase in
      guard phase == .background else { return }
      onSceneBackground()
    }
    .onReceive(NotificationCenter.default.publisher(for: .biuClearSessionCookies)) { _ in
      onClearSessionCookies()
    }
  }
}
