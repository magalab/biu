import BiuCore
import SwiftUI

/// Routes the detail column between workspace navigation pages and the request editor.
///
/// The detail column only needs workspace data and callbacks. Request editing remains injected,
/// which prevents this navigation component from acquiring request/session state of its own.
struct WorkspaceDetailView<RequestEditor: View>: View {
  let workspaceRoot: URL?
  let manifest: WorkspaceManifest?
  let selection: SidebarSelection?
  let selectedRequest: URL?
  let requests: [URL]
  let collectionFolders: [URL]
  let environmentNames: [String]
  let requestNames: [URL: String]
  let requestMethods: [URL: HTTPMethod]
  let requestProtocols: [URL: RequestProtocol]
  let environmentName: String
  @Binding var environmentSelection: String
  @Binding var environmentRows: [VariableRow]

  let background: Color
  let surface: Color
  let surfaceRaised: Color
  let inputSurface: Color
  let dividerColor: Color
  let accent: Color

  let onOpenWorkspace: () -> Void
  let onCreateWorkspace: () -> Void
  let onCreateRequest: (RequestProtocol) -> Void
  let onCreateRequestInCollection: (URL, RequestProtocol) -> Void
  let onSelectRequest: (URL) -> Void
  let onCreateEnvironment: () -> Void
  let onDeleteEnvironment: () -> Void
  let requestEditor: RequestEditor

  init(
    workspaceRoot: URL?,
    manifest: WorkspaceManifest?,
    selection: SidebarSelection?,
    selectedRequest: URL?,
    requests: [URL],
    collectionFolders: [URL],
    environmentNames: [String],
    requestNames: [URL: String],
    requestMethods: [URL: HTTPMethod],
    requestProtocols: [URL: RequestProtocol],
    environmentName: String,
    environmentSelection: Binding<String>,
    environmentRows: Binding<[VariableRow]>,
    background: Color,
    surface: Color,
    surfaceRaised: Color,
    inputSurface: Color,
    dividerColor: Color,
    accent: Color,
    onOpenWorkspace: @escaping () -> Void,
    onCreateWorkspace: @escaping () -> Void,
    onCreateRequest: @escaping (RequestProtocol) -> Void,
    onCreateRequestInCollection: @escaping (URL, RequestProtocol) -> Void,
    onSelectRequest: @escaping (URL) -> Void,
    onCreateEnvironment: @escaping () -> Void,
    onDeleteEnvironment: @escaping () -> Void,
    requestEditor: RequestEditor
  ) {
    self.workspaceRoot = workspaceRoot
    self.manifest = manifest
    self.selection = selection
    self.selectedRequest = selectedRequest
    self.requests = requests
    self.collectionFolders = collectionFolders
    self.environmentNames = environmentNames
    self.requestNames = requestNames
    self.requestMethods = requestMethods
    self.requestProtocols = requestProtocols
    self.environmentName = environmentName
    self._environmentSelection = environmentSelection
    self._environmentRows = environmentRows
    self.background = background
    self.surface = surface
    self.surfaceRaised = surfaceRaised
    self.inputSurface = inputSurface
    self.dividerColor = dividerColor
    self.accent = accent
    self.onOpenWorkspace = onOpenWorkspace
    self.onCreateWorkspace = onCreateWorkspace
    self.onCreateRequest = onCreateRequest
    self.onCreateRequestInCollection = onCreateRequestInCollection
    self.onSelectRequest = onSelectRequest
    self.onCreateEnvironment = onCreateEnvironment
    self.onDeleteEnvironment = onDeleteEnvironment
    self.requestEditor = requestEditor
  }

  @ViewBuilder
  var body: some View {
    if let workspaceRoot {
      switch selection {
      case .workspace(let workspace):
        workspaceOverview(workspace)
      case .collection(let collection):
        collectionOverview(collection)
      case .environment:
        environmentOverview
      case .request, nil:
        if selectedRequest == nil {
          workspaceOverview(workspaceRoot)
        } else {
          requestEditor
        }
      }
    } else {
      WelcomeView(
        background: background,
        onOpenWorkspace: onOpenWorkspace,
        onCreateWorkspace: onCreateWorkspace)
    }
  }

  private func workspaceOverview(_ workspace: URL) -> some View {
    WorkspaceOverviewView(
      workspaceName: manifest?.name ?? workspace.lastPathComponent,
      workspacePath: workspace.path,
      requestCount: requests.count,
      collectionCount: collectionFolders.count,
      environmentName: environmentName,
      recentRequests: recentRequests,
      requestNames: requestNames,
      requestMethods: requestMethods,
      requestProtocols: requestProtocols,
      background: background,
      accent: accent,
      onCreateRequest: onCreateRequest,
      onSelectRequest: onSelectRequest)
  }

  private var recentRequests: [URL] {
    requests
      .sorted { requestTitle($0).localizedStandardCompare(requestTitle($1)) == .orderedAscending }
      .prefix(6)
      .map { $0 }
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
      background: background,
      accent: accent,
      onSelectRequest: onSelectRequest,
      onCreateRequest: { onCreateRequestInCollection(collection, $0) })
  }

  private var environmentOverview: some View {
    EnvironmentOverviewView(
      environmentNames: environmentNames,
      selectedEnvironmentName: $environmentSelection,
      variables: $environmentRows,
      background: background,
      surface: surface,
      surfaceRaised: surfaceRaised,
      inputSurface: inputSurface,
      dividerColor: dividerColor,
      accent: accent,
      onCreateEnvironment: onCreateEnvironment,
      onDeleteEnvironment: onDeleteEnvironment)
  }

  private func requestTitle(_ request: URL) -> String {
    requestNames[request] ?? request.deletingPathExtension().lastPathComponent
  }
}
