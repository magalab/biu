import BiuCore
import SwiftUI

/// Renders the selected request-configuration tab.
///
/// The workspace editor owns the surrounding split view and tab navigation; this view owns the
/// controls that edit request data and the protocol-specific body empty states.
struct RequestEditorTabContentView: View {
  let requestTab: RequestTab
  let requestProtocol: RequestProtocol
  let method: HTTPMethod
  @Binding var grpc: GRPCRequestConfiguration
  @Binding var mqtt: MQTTRequestConfiguration
  @Binding var graphql: GraphQLRequestConfiguration
  @Binding var webSocketSubprotocolsText: String
  let request: RequestDocument
  let environment: BiuCore.Environment?
  let manifest: WorkspaceManifest?
  let environmentName: String
  let workspaceRoot: URL?
  let proxy: HTTPProxyConfiguration?
  let proxyConfigured: Bool
  let securityScopedResourceAccess: GRPCSecurityScopedResourceAccess
  let graphQLSubscriptionSession: GraphQLSubscriptionSessionService
  let graphQLSchemaSession: GraphQLSchemaSessionService
  let graphQLCookieJar: () -> CookieJar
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

  let automaticContentType: String?
  let accent: Color
  let accentSoft: Color
  let surface: Color
  let surfaceRaised: Color
  let inputSurface: Color
  let borderColor: Color
  let dividerColor: Color
  let onDeleteAllQueryParameters: () -> Void
  let onDeleteAllHeaders: () -> Void
  let onDeleteAllFormFields: () -> Void
  let onDeleteAllMultipartParts: () -> Void
  let onChooseMultipartFile: (UUID) -> Void

  private var isBodyTabEnabled: Bool {
    requestProtocol == .grpc || (requestProtocol == .http && method != .get)
  }

  @ViewBuilder
  var body: some View {
    switch requestTab {
    case .params:
      if requestProtocol == .grpc {
        grpcConfigurationEditor
      } else if requestProtocol == .mqtt {
        mqttConnectionEditor
      } else {
        paramsEditor
      }
    case .body:
      if requestProtocol == .sse {
        disabledBodyView(
          icon: "dot.radiowaves.left.and.right",
          title: "SSE requests do not have a request body",
          message: "SSE uses a GET request and receives events from the server.",
          padding: 0)
      } else if requestProtocol == .websocket {
        disabledBodyView(
          icon: "network",
          title: "WebSocket requests do not have a request body",
          message: "Messages are sent after the WebSocket connection is established.",
          padding: 24)
      } else if requestProtocol == .grpc {
        grpcMessageEditor
      } else if requestProtocol == .mqtt {
        mqttPublishEditor
      } else if requestProtocol == .graphql {
        graphqlEditor
      } else if !isBodyTabEnabled {
        disabledBodyView(
          icon: "arrow.right.circle",
          title: "GET requests do not use a request body",
          message: "Choose a method that supports a request body to edit body content.",
          padding: 24)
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

  @ViewBuilder
  private var headersEditor: some View {
    if requestProtocol == .grpc {
      GRPCMetadataEditorView(
        metadata: $grpc.metadata,
        accent: accent,
        surfaceRaised: surfaceRaised
      )
      .padding(16)
    } else if requestProtocol == .mqtt {
      MQTTSubscriptionsEditorView(
        subscriptions: $mqtt.subscriptions,
        surface: surface,
        surfaceRaised: surfaceRaised,
        accent: accent
      )
      .padding(16)
    } else {
      RequestHeadersEditor(
        headers: $headers,
        automaticContentType: automaticContentType,
        accent: accent,
        surface: surfaceRaised,
        inputSurface: inputSurface,
        dividerColor: dividerColor,
        onDeleteAll: onDeleteAllHeaders)
    }
  }

  private var assertionsEditor: some View {
    RequestAssertionsEditor(
      assertions: $requestAssertions,
      requestProtocol: requestProtocol,
      defaultStatusCode: RequestAssertionsEditor.defaultStatusCode(for: requestProtocol))
  }

  private var variablesEditor: some View {
    RequestVariablesEditor(
      requestVariables: $requestVariableRows,
      note: variableNote,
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
      webSocketSubprotocolsText: $webSocketSubprotocolsText,
      showsWebSocketSubprotocols: requestProtocol == .websocket,
      accent: accent,
      surface: surface,
      surfaceRaised: surfaceRaised,
      inputSurface: inputSurface,
      borderColor: borderColor,
      dividerColor: dividerColor,
      onDeleteAll: onDeleteAllQueryParameters)
  }

  private var variableNote: LocalizedStringKey {
    switch requestProtocol {
    case .http:
      return
        "Saved with this request. Use {{name}} in the URL, query parameters, headers, or body."
    case .sse:
      return "Saved with this request. Use {{name}} in the URL, query parameters, or headers."
    case .websocket:
      return
        "Saved with this request. Use {{name}} in the URL, query parameters, headers, or subprotocols."
    case .grpc:
      return
        "Saved with this request. Use {{name}} in the endpoint, metadata, RPC selection, or message."
    case .mqtt:
      return
        "Saved with this request. Use {{name}} in the endpoint, connection settings, topics, or payload."
    case .graphql:
      return
        "Saved with this request. Use {{name}} in the endpoint, query, variables, headers, or assertions."
    }
  }

  private var grpcConfigurationEditor: some View {
    GRPCRequestEditorView(
      configuration: $grpc,
      request: request,
      environment: environment,
      manifest: manifest,
      environmentName: environmentName,
      workspaceRoot: workspaceRoot,
      proxyConfigured: proxyConfigured,
      securityScopedResourceAccess: securityScopedResourceAccess,
      accent: accent,
      surface: surface,
      surfaceRaised: surfaceRaised,
      inputSurface: inputSurface,
      dividerColor: dividerColor,
      onMessage: onEditorMessage
    )
    .padding(16)
  }

  private var grpcMessageEditor: some View {
    GRPCMessageEditorView(configuration: $grpc, accent: accent, surfaceRaised: surfaceRaised)
      .padding(16)
  }

  private var mqttConnectionEditor: some View {
    MQTTConnectionEditorView(
      configuration: $mqtt, queryParameters: $queryParameters, endpoint: url,
      proxyConfigured: proxyConfigured, surface: surface,
      onDeleteAllQueryParameters: onDeleteAllQueryParameters
    )
    .padding(16)
  }

  private var mqttPublishEditor: some View {
    MQTTPublishEditorView(
      publish: $mqtt.publish, surface: surface, accent: accent
    )
    .padding(16)
  }

  private var graphqlEditor: some View {
    ScrollView(.vertical) {
      GraphQLRequestEditorView(
        configuration: $graphql, accent: accent, surfaceRaised: surfaceRaised,
        request: request, environment: environment, manifest: manifest,
        environmentName: environmentName, workspaceRoot: workspaceRoot, proxy: proxy,
        schemaSession: graphQLSchemaSession, graphQLCookieJar: graphQLCookieJar
      )
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .padding(16)
    }
    .scrollIndicators(.automatic)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
      onMessage: onEditorMessage,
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

  private func disabledBodyView(
    icon: String, title: String, message: String, padding: CGFloat
  ) -> some View {
    VStack(spacing: 10) {
      Image(systemName: icon)
        .font(.system(size: 28))
        .foregroundStyle(accent)
      Text(title)
        .font(.headline)
      Text(message)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(padding)
  }
}
