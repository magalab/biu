import BiuCore
import SwiftUI
import UniformTypeIdentifiers

/// Owns the modal and confirmation presentations attached to the main window.
///
/// Keeping these presentations in their own view gives SwiftUI a stable boundary for the
/// relatively large collection of alerts, sheets, and overlays used by the workspace editor.
struct ContentViewDialogs<Content: View, CommandPalette: View>: View {
  let content: Content

  @Binding var isImporterPresented: Bool
  @Binding var isConflictAlertPresented: Bool
  @Binding var isEnvironmentConflictAlertPresented: Bool
  @Binding var isRenameRequestPresented: Bool
  @Binding var renameRequestName: String
  @Binding var isNewCollectionPresented: Bool
  @Binding var newCollectionName: String
  @Binding var isProductionConfirmationPresented: Bool
  @Binding var deleteAllPresented: Bool
  @Binding var isComparePresented: Bool
  @Binding var isCommandPalettePresented: Bool
  @Binding var isNewEnvironmentPresented: Bool
  @Binding var isDeleteEnvironmentPresented: Bool
  @Binding var newEnvironmentName: String
  @Binding var environmentName: String
  @Binding var deleteCollectionPresented: Bool
  @Binding var deleteRequestPresented: Bool

  let comparisonText: String
  let method: HTTPMethod
  let requestProtocol: RequestProtocol
  let rpcMethodPath: String?
  let commandPalette: CommandPalette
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
  let onDeleteAll: () -> Void
  let onCancelDeleteAll: () -> Void
  let onDismissComparison: () -> Void
  let onCreateEnvironment: () -> Void
  let onDeleteEnvironment: () -> Void

  init(
    @ViewBuilder content: () -> Content,
    isImporterPresented: Binding<Bool>,
    isConflictAlertPresented: Binding<Bool>,
    isEnvironmentConflictAlertPresented: Binding<Bool>,
    isRenameRequestPresented: Binding<Bool>,
    renameRequestName: Binding<String>,
    isNewCollectionPresented: Binding<Bool>,
    newCollectionName: Binding<String>,
    isProductionConfirmationPresented: Binding<Bool>,
    deleteAllPresented: Binding<Bool>,
    isComparePresented: Binding<Bool>,
    isCommandPalettePresented: Binding<Bool>,
    isNewEnvironmentPresented: Binding<Bool>,
    isDeleteEnvironmentPresented: Binding<Bool>,
    newEnvironmentName: Binding<String>,
    environmentName: Binding<String>,
    deleteCollectionPresented: Binding<Bool>,
    deleteRequestPresented: Binding<Bool>,
    comparisonText: String,
    method: HTTPMethod,
    requestProtocol: RequestProtocol,
    rpcMethodPath: String?,
    @ViewBuilder commandPalette: () -> CommandPalette,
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
    onDeleteAll: @escaping () -> Void,
    onCancelDeleteAll: @escaping () -> Void,
    onDismissComparison: @escaping () -> Void,
    onCreateEnvironment: @escaping () -> Void,
    onDeleteEnvironment: @escaping () -> Void
  ) {
    self.content = content()
    self._isImporterPresented = isImporterPresented
    self._isConflictAlertPresented = isConflictAlertPresented
    self._isEnvironmentConflictAlertPresented = isEnvironmentConflictAlertPresented
    self._isRenameRequestPresented = isRenameRequestPresented
    self._renameRequestName = renameRequestName
    self._isNewCollectionPresented = isNewCollectionPresented
    self._newCollectionName = newCollectionName
    self._isProductionConfirmationPresented = isProductionConfirmationPresented
    self._deleteAllPresented = deleteAllPresented
    self._isComparePresented = isComparePresented
    self._isCommandPalettePresented = isCommandPalettePresented
    self._isNewEnvironmentPresented = isNewEnvironmentPresented
    self._isDeleteEnvironmentPresented = isDeleteEnvironmentPresented
    self._newEnvironmentName = newEnvironmentName
    self._environmentName = environmentName
    self._deleteCollectionPresented = deleteCollectionPresented
    self._deleteRequestPresented = deleteRequestPresented
    self.comparisonText = comparisonText
    self.method = method
    self.requestProtocol = requestProtocol
    self.rpcMethodPath = rpcMethodPath
    self.commandPalette = commandPalette()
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
    self.onDeleteAll = onDeleteAll
    self.onCancelDeleteAll = onCancelDeleteAll
    self.onDismissComparison = onDismissComparison
    self.onCreateEnvironment = onCreateEnvironment
    self.onDeleteEnvironment = onDeleteEnvironment
  }

  var body: some View {
    conflictContent
      .confirmationDialog(
        "Delete Folder?", isPresented: $deleteCollectionPresented, titleVisibility: .visible
      ) {
        Button("Delete", role: .destructive, action: onDeleteCollection)
        Button("Cancel", role: .cancel, action: onCancelDeleteCollection)
      } message: {
        Text("This will permanently delete the folder and all requests inside it.")
      }
      .confirmationDialog(
        "Delete Request?", isPresented: $deleteRequestPresented, titleVisibility: .visible
      ) {
        Button("Delete Request", role: .destructive, action: onDeleteRequest)
        Button("Cancel", role: .cancel, action: onCancelDeleteRequest)
      }
      .alert(
        requestProtocol == .grpc
          ? "Send gRPC call to production?" : "Send request to production?",
        isPresented: $isProductionConfirmationPresented
      ) {
        Button("Send", role: .destructive, action: onStartSend)
        Button("Cancel", role: .cancel) {}
      } message: {
        if requestProtocol == .grpc {
          VStack(alignment: .leading, spacing: 4) {
            Text("This gRPC call may modify data in the Production environment.")
            if let rpcMethodPath, !rpcMethodPath.isEmpty {
              Text(rpcMethodPath)
                .font(.system(.body, design: .monospaced))
            }
          }
        } else {
          Text(
            "This is a mutating \(method.rawValue) request targeting the Production environment."
          )
        }
      }
      .confirmationDialog(
        "Delete all fields?", isPresented: $deleteAllPresented, titleVisibility: .visible
      ) {
        Button("Delete all", role: .destructive, action: onDeleteAll)
        Button("Cancel", role: .cancel, action: onCancelDeleteAll)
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
          Button("Done", action: onDismissComparison)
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
              accent: accent,
              surfaceRaised: surfaceRaised,
              inputSurface: inputSurface,
              borderColor: borderColor,
              onCreate: onCreateEnvironment
            )
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
          } else if isDeleteEnvironmentPresented {
            DeleteEnvironmentDialog(
              isPresented: $isDeleteEnvironmentPresented,
              name: environmentName,
              surfaceRaised: surfaceRaised,
              borderColor: borderColor,
              onDelete: onDeleteEnvironment
            )
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
          }
        }
        .animation(.easeInOut(duration: 0.18), value: isNewEnvironmentPresented)
        .animation(.easeInOut(duration: 0.18), value: isDeleteEnvironmentPresented)
      }
  }

  private var conflictContent: some View {
    editDialogContent
      .fileImporter(
        isPresented: $isImporterPresented,
        allowedContentTypes: [.folder],
        allowsMultipleSelection: false,
        onCompletion: onImportResult
      )
      .alert("Request changed on disk", isPresented: $isConflictAlertPresented) {
        Button("Reload", action: onReloadConflict)
        Button("Compare", action: onCompareConflict)
        Button("Keep Mine", action: onKeepMineAfterConflict)
        Button("Cancel", role: .cancel, action: onCancelConflict)
      } message: {
        Text("Another process changed this request while it was open.")
      }
      .alert("Environment changed on disk", isPresented: $isEnvironmentConflictAlertPresented) {
        Button("Reload", action: onReloadEnvironmentConflict)
        Button("Keep Mine", action: onKeepEnvironmentConflict)
        Button("Cancel", role: .cancel, action: onCancelEnvironmentConflict)
      } message: {
        Text("Another process changed this environment while you had unsaved values.")
      }
  }

  private var editDialogContent: some View {
    content
      .alert("Rename request", isPresented: $isRenameRequestPresented) {
        TextField("Request name", text: $renameRequestName)
        Button("Rename", action: onRenameRequest)
        Button("Cancel", role: .cancel, action: onCancelRenameRequest)
      } message: {
        Text("The request file and its display name will be updated.")
      }
      .alert("New folder", isPresented: $isNewCollectionPresented) {
        TextField("Folder name", text: $newCollectionName)
        Button("Create", action: onCreateCollection)
        Button("Cancel", role: .cancel, action: onCancelCreateCollection)
      } message: {
        Text("Folders organize requests inside this workspace.")
      }
  }
}
