import BiuCore
import SwiftUI

struct RequestEditorWorkspaceView: View {
  @Binding var endpointURL: String
  @Binding var webSocketSubprotocolsText: String
  @Binding var grpc: GRPCRequestConfiguration
  @Binding var mqtt: MQTTRequestConfiguration
  @Binding var requestTab: RequestTab
  let request: RequestDocument
  let environment: BiuCore.Environment?
  let manifest: WorkspaceManifest?
  @Binding var headers: [HeaderField]
  @Binding var requestAuth: AuthDefinition
  @Binding var requestVariableRows: [VariableRow]
  @Binding var requestAssertions: [Assertion]
  @Binding var url: String
  @Binding var queryDocument: URLQueryDocument
  @Binding var queryParameters: [QueryParameter]
  @Binding var bodyMode: BodyMode
  @Binding var jsonEditorMode: JSONEditorMode
  @Binding var jsonBuilderItems: [JSONBuilderItem]
  @Binding var jsonBuilderSupported: Bool
  @Binding var bodyText: String
  @Binding var formFields: [FormField]
  @Binding var multipartParts: [MultipartPart]
  let onEditorMessage: (String) -> Void
  @Binding var responseTab: ResponseTab
  @Binding var responseBodyMode: ResponseBodyMode
  @Binding var isResponseSearchPresented: Bool
  @Binding var responseSearchText: String
  @Binding var captureFullResponse: Bool

  let requestProtocol: RequestProtocol
  let method: HTTPMethod
  let environmentName: String
  let isSending: Bool
  let sessionStatus: String
  let sseSession: SSESessionService
  let webSocketSession: WebSocketSessionService
  let mqttSession: MQTTSessionService
  let automaticContentType: String?
  let headerCount: Int
  let variableCount: Int
  let assertionCount: Int
  let hasAuthentication: Bool
  let assertionEvaluations: [AssertionEvaluation]
  let responseProtocolName: String
  let responseStatusCode: Int?
  let responseDuration: String
  let responseByteCount: Int
  let response: String
  let responseData: Data?
  let responseContentType: String
  let responseHeaderRows: [ResponseHeaderRow]
  let responseCookieRows: [ResponseCookieRow]
  let responsePretty: String
  let responseTree: [JSONTreeNode]
  let responseRunID: UUID?
  let responseHistory: [RunSummary]
  let responseIsTruncated: Bool
  let responsePreviewURL: URL?
  let workspaceRoot: URL?
  let proxyConfigured: Bool
  let securityScopedResourceAccess: GRPCSecurityScopedResourceAccess
  let workspaceAvailable: Bool
  let canSaveFullResponse: Bool
  let editorBackground: Color
  let surface: Color
  let surfaceRaised: Color
  let inputSurface: Color
  let accentSoft: Color
  let borderColor: Color
  let dividerColor: Color
  let accent: Color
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

  private var isStreaming: Bool {
    requestProtocol == .sse || requestProtocol == .websocket || requestProtocol == .mqtt
  }

  private var isGRPC: Bool { requestProtocol == .grpc }
  private var isMQTT: Bool { requestProtocol == .mqtt }

  private var canSendGRPC: Bool {
    guard isGRPC, let callType = grpc.callType else { return true }
    return callType == .unary || callType == .serverStreaming
  }

  private var isSendingOrConnected: Bool {
    isSending || sseSession.isActive || webSocketSession.isActive || mqttSession.isActive
  }

  var body: some View {
    HSplitView {
      VStack(spacing: 0) {
        requestToolbar
        Divider()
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
          service: sseSession, surface: surface, surfaceRaised: surfaceRaised, accent: accent
        )
        .frame(minWidth: 320, idealWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
      } else if requestProtocol == .websocket {
        WebSocketSessionPanelView(
          service: webSocketSession, surface: surface, surfaceRaised: surfaceRaised, accent: accent
        )
        .frame(minWidth: 320, idealWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
      } else if requestProtocol == .mqtt {
        MQTTSessionPanelView(
          service: mqttSession, surface: surface, surfaceRaised: surfaceRaised, accent: accent,
          onPublish: onMQTTPublish
        )
        .frame(minWidth: 320, idealWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
      } else {
        responsePanel
          .frame(minWidth: 320, idealWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .background(editorBackground)
    .onChange(of: requestProtocol) { _, _ in
      if !visibleRequestTabs.contains(requestTab) {
        requestTab = .params
      }
      if requestProtocol == .grpc || requestProtocol == .mqtt {
        captureFullResponse = false
      }
    }
    .onChange(of: method) { _, _ in
      if !visibleRequestTabs.contains(requestTab) {
        requestTab = .params
      }
    }
    .onDisappear {
      securityScopedResourceAccess.releaseAll()
    }
  }

  private var requestToolbar: some View {
    RequestToolbarView(
      endpointURL: $endpointURL,
      isFixedProtocol: isStreaming || isGRPC,
      fixedProtocolName: requestProtocol == .sse
        ? "SSE"
        : requestProtocol == .websocket
          ? "WebSocket"
          : isGRPC ? "gRPC" : isMQTT ? "MQTT" : nil,
      method: method,
      environmentName: environmentName,
      isSending: isSendingOrConnected,
      canSend: canSendGRPC,
      isConnected: sseSession.state == .connected || webSocketSession.state == .connected
        || mqttSession.state == .connected || mqttSession.state == .subscribed,
      surface: surface,
      inputSurface: inputSurface,
      onURLChanged: onURLChanged,
      onSelectMethod: onSelectMethod,
      onSave: onSave,
      onSend: onSend,
      onStop: onStop,
      onCopyAsCurl: onCopyAsCurl)
  }

  private var requestTabs: some View {
    RequestTabsView(
      selection: $requestTab,
      visibleTabs: visibleRequestTabs,
      requestProtocol: requestProtocol,
      hasAuthentication: hasAuthentication,
      headerCount: headerCount,
      variableCount: variableCount,
      assertionCount: assertionCount,
      surface: surface,
      surfaceRaised: surfaceRaised,
      accent: accent)
  }

  private var visibleRequestTabs: [RequestTab] {
    RequestTab.visibleTabs(for: requestProtocol, method: method)
  }

  @ViewBuilder
  private var requestTabContent: some View {
    RequestEditorTabContentView(
      requestTab: requestTab,
      requestProtocol: requestProtocol,
      method: method,
      grpc: $grpc,
      mqtt: $mqtt,
      webSocketSubprotocolsText: $webSocketSubprotocolsText,
      request: request,
      environment: environment,
      manifest: manifest,
      environmentName: environmentName,
      workspaceRoot: workspaceRoot,
      proxyConfigured: proxyConfigured,
      securityScopedResourceAccess: securityScopedResourceAccess,
      headers: $headers,
      requestAuth: $requestAuth,
      requestVariableRows: $requestVariableRows,
      requestAssertions: $requestAssertions,
      url: $url,
      queryDocument: $queryDocument,
      queryParameters: $queryParameters,
      bodyMode: $bodyMode,
      jsonEditorMode: $jsonEditorMode,
      jsonBuilderItems: $jsonBuilderItems,
      jsonBuilderSupported: $jsonBuilderSupported,
      bodyText: $bodyText,
      formFields: $formFields,
      multipartParts: $multipartParts,
      onEditorMessage: onEditorMessage,
      automaticContentType: automaticContentType,
      accent: accent,
      accentSoft: accentSoft,
      surface: surface,
      surfaceRaised: surfaceRaised,
      inputSurface: inputSurface,
      borderColor: borderColor,
      dividerColor: dividerColor,
      onDeleteAllQueryParameters: onDeleteAllQueryParameters,
      onDeleteAllHeaders: onDeleteAllHeaders,
      onDeleteAllFormFields: onDeleteAllFormFields,
      onDeleteAllMultipartParts: onDeleteAllMultipartParts,
      onChooseMultipartFile: onChooseMultipartFile)
  }

  private var responsePanel: some View {
    ResponsePanelView(
      surface: surface,
      surfaceRaised: surfaceRaised,
      accent: accent,
      status: sessionStatus,
      isSending: isSending,
      protocolName: responseProtocolName,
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
      fullResponseCaptureSupported: !isGRPC && !isMQTT,
      assertionEvaluations: assertionEvaluations,
      responseTab: $responseTab,
      bodyMode: $responseBodyMode,
      isSearchPresented: $isResponseSearchPresented,
      searchText: $responseSearchText,
      captureFullResponse: $captureFullResponse,
      workspaceAvailable: workspaceAvailable,
      canSaveFullResponse: canSaveFullResponse,
      onSaveFullResponse: onSaveFullResponse,
      responseRunID: responseRunID,
      responseHistory: responseHistory)
  }

}
