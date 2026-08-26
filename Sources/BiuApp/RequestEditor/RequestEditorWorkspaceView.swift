import BiuCore
import SwiftUI

struct RequestEditorWorkspaceView: View {
  @Binding var endpointURL: String
  @Binding var webSocketSubprotocolsText: String
  @Binding var requestTab: RequestTab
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
  @Binding var status: String
  @Binding var responseTab: ResponseTab
  @Binding var responseBodyMode: ResponseBodyMode
  @Binding var isResponseSearchPresented: Bool
  @Binding var responseSearchText: String
  @Binding var captureFullResponse: Bool

  let requestProtocol: RequestProtocol
  let method: HTTPMethod
  let environmentName: String
  let isSending: Bool
  let sseSession: SSESessionService
  let webSocketSession: WebSocketSessionService
  let automaticContentType: String?
  let headerCount: Int
  let variableCount: Int
  let assertionCount: Int
  let hasAuthentication: Bool
  let assertionEvaluations: [AssertionEvaluation]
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
  let responseIsTruncated: Bool
  let responsePreviewURL: URL?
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
  let onShowCommands: () -> Void
  let onSend: () -> Void
  let onStop: () -> Void
  let onCopyAsCurl: () -> Void
  let onDeleteAllQueryParameters: () -> Void
  let onDeleteAllHeaders: () -> Void
  let onDeleteAllFormFields: () -> Void
  let onDeleteAllMultipartParts: () -> Void
  let onChooseMultipartFile: (UUID) -> Void
  let onSaveFullResponse: () -> Void

  private var isStreaming: Bool {
    requestProtocol == .sse || requestProtocol == .websocket
  }

  private var isSendingOrConnected: Bool {
    isSending || sseSession.isActive || webSocketSession.isActive
  }

  var body: some View {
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
          service: sseSession, surface: surface, surfaceRaised: surfaceRaised, accent: accent
        )
        .frame(minWidth: 320, idealWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
      } else if requestProtocol == .websocket {
        WebSocketSessionPanelView(
          service: webSocketSession, surface: surface, surfaceRaised: surfaceRaised, accent: accent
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
      isFixedGET: isStreaming,
      fixedProtocolName: requestProtocol == .sse
        ? "SSE" : requestProtocol == .websocket ? "WebSocket" : nil,
      method: method,
      environmentName: environmentName,
      isSending: isSendingOrConnected,
      isConnected: sseSession.state == .connected || webSocketSession.state == .connected,
      surface: surface,
      inputSurface: inputSurface,
      onURLChanged: onURLChanged,
      onSelectMethod: onSelectMethod,
      onSave: onSave,
      onShowCommands: onShowCommands,
      onSend: onSend,
      onStop: onStop,
      onCopyAsCurl: onCopyAsCurl)
  }

  private var requestTabs: some View {
    RequestTabsView(
      selection: $requestTab,
      visibleTabs: visibleRequestTabs,
      hasAuthentication: hasAuthentication,
      headerCount: headerCount,
      variableCount: variableCount,
      assertionCount: assertionCount,
      bodyEnabled: isBodyTabEnabled,
      surface: surface,
      surfaceRaised: surfaceRaised,
      accent: accent)
  }

  private var visibleRequestTabs: [RequestTab] {
    if isStreaming {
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
      automaticAccept: requestProtocol == .http ? RequestHeaderDefaults.acceptValue : nil,
      automaticContentType: automaticContentType,
      accent: accent,
      surface: surfaceRaised,
      inputSurface: inputSurface,
      dividerColor: dividerColor,
      onDeleteAll: onDeleteAllHeaders)
  }

  private var assertionsEditor: some View {
    RequestAssertionsEditor(assertions: $requestAssertions)
  }

  private var variablesEditor: some View {
    RequestVariablesEditor(
      requestVariables: $requestVariableRows,
      accent: accent,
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
      accent: accent,
      surface: surface,
      surfaceRaised: surfaceRaised,
      inputSurface: inputSurface,
      borderColor: borderColor,
      dividerColor: dividerColor,
      onDeleteAll: onDeleteAllQueryParameters)
  }

  private var authEditor: some View {
    RequestAuthEditor(
      auth: $requestAuth,
      accent: accent,
      accentSoft: accentSoft,
      surface: surface,
      surfaceRaised: surfaceRaised,
      borderColor: borderColor)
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
      accent: accent,
      accentSoft: accentSoft,
      surface: surface,
      surfaceRaised: surfaceRaised,
      inputSurface: inputSurface,
      dividerColor: dividerColor,
      onDeleteAllFormFields: onDeleteAllFormFields,
      onDeleteAllMultipartParts: onDeleteAllMultipartParts,
      onChooseMultipartFile: onChooseMultipartFile)
  }

  private var responsePanel: some View {
    ResponsePanelView(
      surface: surface,
      surfaceRaised: surfaceRaised,
      accent: accent,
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
      workspaceAvailable: workspaceAvailable,
      canSaveFullResponse: canSaveFullResponse,
      onSaveFullResponse: onSaveFullResponse)
  }

  private var sseBodyDisabledView: some View {
    VStack(spacing: 10) {
      Image(systemName: "dot.radiowaves.left.and.right")
        .font(.system(size: 28))
        .foregroundStyle(accent)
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
        .foregroundStyle(accent)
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
        .foregroundStyle(accent)
      Text("WebSocket requests do not have a request body")
        .font(.headline)
      Text("Messages are sent after the WebSocket connection is established.")
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(24)
  }
}
