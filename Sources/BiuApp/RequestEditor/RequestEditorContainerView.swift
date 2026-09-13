import BiuCore
import SwiftUI

struct RequestEditorStyle {
  let editorBackground: Color
  let surface: Color
  let surfaceRaised: Color
  let inputSurface: Color
  let accentSoft: Color
  let borderColor: Color
  let dividerColor: Color
  let accent: Color
}

struct RequestEditorActions {
  let onURLChanged: () -> Void
  let onSelectMethod: (HTTPMethod) -> Void
  let onSave: () -> Void
  let onSend: () -> Void
  let onStop: () -> Void
  let onCopyAsCurl: () -> Void
  let onDeleteAllQueryParameters: () -> Void
  let onDeleteAllHeaders: () -> Void
  let onDeleteAllFormFields: () -> Void
  let onDeleteAllMultipartParts: () -> Void
  let onChooseMultipartFile: (UUID) -> Void
  let onSaveFullResponse: () -> Void
  let onMQTTPublish: () -> Void
  let onEditorMessage: (String) -> Void
}

/// Adapts the application coordinators to the editor's presentation-oriented interface.
///
/// `RequestEditorWorkspaceView` intentionally exposes fine-grained bindings for its controls.
/// This adapter keeps that UI contract local to the request-editor feature, so the app root does
/// not need to map every draft and response field by hand.
struct RequestEditorContainerView: View {
  @Bindable var draft: RequestDraftState
  @Bindable var response: ResponseState
  @Bindable var session: RequestSessionCoordinator
  @Binding var requestTab: RequestTab

  let request: RequestDocument
  let environment: BiuCore.Environment?
  let manifest: WorkspaceManifest?
  let environmentName: String
  let workspaceRoot: URL?
  let proxy: HTTPProxyConfiguration?
  let proxyConfigured: Bool
  let workspaceAvailable: Bool
  let canSaveFullResponse: Bool
  let graphQLCookieJar: () -> CookieJar
  let style: RequestEditorStyle
  let actions: RequestEditorActions

  init(
    draft: RequestDraftState,
    response: ResponseState,
    session: RequestSessionCoordinator,
    requestTab: Binding<RequestTab>,
    request: RequestDocument,
    environment: BiuCore.Environment?,
    manifest: WorkspaceManifest?,
    environmentName: String,
    workspaceRoot: URL?,
    proxy: HTTPProxyConfiguration?,
    proxyConfigured: Bool,
    workspaceAvailable: Bool,
    canSaveFullResponse: Bool,
    style: RequestEditorStyle,
    actions: RequestEditorActions
  ) {
    self._draft = Bindable(wrappedValue: draft)
    self._response = Bindable(wrappedValue: response)
    self._session = Bindable(wrappedValue: session)
    self._requestTab = requestTab
    self.request = request
    self.environment = environment
    self.manifest = manifest
    self.environmentName = environmentName
    self.workspaceRoot = workspaceRoot
    self.proxy = proxy
    self.proxyConfigured = proxyConfigured
    self.workspaceAvailable = workspaceAvailable
    self.canSaveFullResponse = canSaveFullResponse
    let sessionCoordinator = session
    self.graphQLCookieJar = {
      sessionCoordinator.cookieJar(
        environmentName: environmentName, manifest: manifest, workspaceRoot: workspaceRoot)
    }
    self.style = style
    self.actions = actions
  }

  var body: some View {
    RequestEditorWorkspaceView(
      endpointURL: $draft.endpointURL,
      webSocketSubprotocolsText: $draft.webSocketSubprotocolsText,
      grpc: $draft.grpc,
      mqtt: $draft.mqtt,
      graphql: $draft.graphql,
      requestTab: $requestTab,
      request: request,
      environment: environment,
      manifest: manifest,
      headers: $draft.headers,
      requestAuth: $draft.requestAuth,
      requestVariableRows: $draft.requestVariableRows,
      requestAssertions: $draft.requestAssertions,
      url: $draft.url,
      queryDocument: $draft.queryDocument,
      queryParameters: $draft.queryParameters,
      bodyMode: $draft.bodyMode,
      jsonEditorMode: $draft.jsonEditorMode,
      jsonBuilderItems: $draft.jsonBuilderItems,
      jsonBuilderSupported: $draft.jsonBuilderSupported,
      bodyText: $draft.bodyText,
      formFields: $draft.formFields,
      multipartParts: $draft.multipartParts,
      onEditorMessage: actions.onEditorMessage,
      responseTab: $response.tab,
      responseBodyMode: $response.bodyMode,
      isResponseSearchPresented: $response.isSearchPresented,
      responseSearchText: $response.searchText,
      captureFullResponse: $response.captureFullResponse,
      requestProtocol: draft.requestProtocol,
      method: draft.method,
      environmentName: environmentName,
      isSending: session.isSending,
      sessionStatus: session.status,
      sseSession: session.sseSession,
      webSocketSession: session.webSocketSession,
      mqttSession: session.mqttSession,
      graphQLSubscriptionSession: session.graphQLSubscriptionSession,
      graphQLSchemaSession: session.graphQLSchemaSession,
      graphQLCookieJar: graphQLCookieJar,
      proxy: proxy,
      automaticContentType: draft.automaticContentType,
      headerCount: headerCount,
      variableCount: draft.requestVariableRows.count,
      assertionCount: draft.requestAssertions.count,
      hasAuthentication: draft.requestAuth.kind != "none",
      assertionEvaluations: response.assertionEvaluations,
      responseProtocolName: response.protocolName,
      responseStatusCode: response.statusCode,
      responseDuration: response.duration,
      responseByteCount: response.byteCount,
      response: response.body,
      responseData: response.data,
      responseContentType: response.contentType,
      responseHeaderRows: response.headerRows,
      responseCookieRows: response.cookieRows,
      responsePretty: response.prettyBody,
      responseTree: response.tree,
      responseGraphQLErrors: response.graphqlErrors,
      responseRunID: response.runID,
      responseHistory: session.responseHistory,
      responseIsTruncated: response.isTruncated,
      responsePreviewURL: response.previewURL,
      workspaceRoot: workspaceRoot,
      proxyConfigured: proxyConfigured,
      securityScopedResourceAccess: draft.grpcSecurityScopedResourceAccess,
      workspaceAvailable: workspaceAvailable,
      canSaveFullResponse: canSaveFullResponse && !session.isSending,
      editorBackground: style.editorBackground,
      surface: style.surface,
      surfaceRaised: style.surfaceRaised,
      inputSurface: style.inputSurface,
      accentSoft: style.accentSoft,
      borderColor: style.borderColor,
      dividerColor: style.dividerColor,
      accent: style.accent,
      onURLChanged: actions.onURLChanged,
      onSelectMethod: actions.onSelectMethod,
      onSave: actions.onSave,
      onSend: actions.onSend,
      onStop: actions.onStop,
      onCopyAsCurl: actions.onCopyAsCurl,
      onDeleteAllQueryParameters: actions.onDeleteAllQueryParameters,
      onDeleteAllHeaders: actions.onDeleteAllHeaders,
      onDeleteAllFormFields: actions.onDeleteAllFormFields,
      onDeleteAllMultipartParts: actions.onDeleteAllMultipartParts,
      onChooseMultipartFile: actions.onChooseMultipartFile,
      onSaveFullResponse: actions.onSaveFullResponse,
      onMQTTPublish: actions.onMQTTPublish)
  }

  private var headerCount: Int {
    if draft.requestProtocol == .grpc {
      return draft.grpc.metadata.filter(\.enabled).count
    }
    return draft.headers.filter(\.enabled).count
      + (draft.automaticContentType == nil ? 0 : 1)
  }
}
