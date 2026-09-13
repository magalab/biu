import BiuCore
import Foundation
import SwiftUI

struct RequestEditorWorkspaceView: View {
  @Binding var endpointURL: String
  @Binding var webSocketSubprotocolsText: String
  @Binding var grpc: GRPCRequestConfiguration
  @Binding var mqtt: MQTTRequestConfiguration
  @Binding var graphql: GraphQLRequestConfiguration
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
  @State private var graphQLValidationState = false
  @State private var graphQLOperationKind: GraphQLOperationKind?

  let requestProtocol: RequestProtocol
  let method: HTTPMethod
  let environmentName: String
  let isSending: Bool
  let sessionStatus: String
  let sseSession: SSESessionService
  let webSocketSession: WebSocketSessionService
  let mqttSession: MQTTSessionService
  let graphQLSubscriptionSession: GraphQLSubscriptionSessionService
  let graphQLSchemaSession: GraphQLSchemaSessionService
  let graphQLCookieJar: () -> CookieJar
  let proxy: HTTPProxyConfiguration?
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
  let responseGraphQLErrors: [GraphQLError]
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
  private var isGraphQL: Bool { requestProtocol == .graphql }
  private var isGraphQLSubscription: Bool {
    isGraphQL && graphQLOperationKind == .subscription
  }

  private var canSendGRPC: Bool {
    guard isGRPC, let callType = grpc.callType else { return true }
    return callType.isSupportedByCurrentClient
  }

  private var canSendGraphQL: Bool {
    !isGraphQL || graphQLValidationState
  }

  private func updateGraphQLValidationState() {
    guard isGraphQL else {
      graphQLOperationKind = nil
      graphQLValidationState = true
      return
    }
    guard let document = try? resolvedDocumentForValidation(),
      (try? graphql.validate()) != nil
    else {
      graphQLOperationKind = nil
      graphQLValidationState = false
      return
    }
    let operation: GraphQLOperationDefinition
    if graphql.operationName?.contains("{{") == true {
      guard let resolved = try? resolvedOperationForValidation(),
        let resolvedOperation = try? document.operation(named: resolved.name)
      else {
        graphQLOperationKind = nil
        graphQLValidationState = false
        return
      }
      operation = resolvedOperation
    } else {
      guard let selectedOperation = try? document.operation(named: graphql.operationName) else {
        graphQLOperationKind = nil
        graphQLValidationState = false
        return
      }
      operation = selectedOperation
    }
    graphQLOperationKind = operation.kind
    guard let variables = try? resolvedVariablesForValidation(),
      let data = variables.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data),
      object is [String: Any]
    else {
      graphQLValidationState = false
      return
    }
    if let schema = graphQLSchemaSession.schema {
      let result = GraphQLSchemaValidator().validate(
        document: document, schema: schema, variablesJSON: variables,
        variablesOperation: operation)
      graphQLValidationState = result.isValid
      return
    }
    graphQLValidationState = true
  }

  private func resolvedDocumentForValidation() throws -> GraphQLExecutableDocument {
    var requestForValidation = request
    requestForValidation.graphql = graphql
    let keychain = KeychainSecretStore()
    let secretCollector = SecretValueCollector()
    let secretLookup: VariableResolver.SecretLookup = { name in
      guard let manifest, !environmentName.isEmpty else { return nil }
      return secretCollector.lookup(name) {
        keychain.get(workspaceID: manifest.id, environment: environmentName, name: $0)
      }
    }
    let document = try GraphQLRequestPreparer().resolveDocument(
      requestForValidation, environment: environment, secretLookup: secretLookup)
    return try GraphQLRequestPreparer().parseDocument(document)
  }

  private func resolvedOperationForValidation() throws -> GraphQLOperation {
    var requestForValidation = request
    requestForValidation.graphql = graphql
    let keychain = KeychainSecretStore()
    let secretCollector = SecretValueCollector()
    let secretLookup: VariableResolver.SecretLookup = { name in
      guard let manifest, !environmentName.isEmpty else { return nil }
      return secretCollector.lookup(name) {
        keychain.get(workspaceID: manifest.id, environment: environmentName, name: $0)
      }
    }
    return try GraphQLRequestPreparer().resolveOperation(
      requestForValidation, environment: environment, secretLookup: secretLookup)
  }

  private func resolvedVariablesForValidation() throws -> String {
    var requestForValidation = request
    requestForValidation.graphql = graphql
    let keychain = KeychainSecretStore()
    let secretCollector = SecretValueCollector()
    let secretLookup: VariableResolver.SecretLookup = { name in
      guard let manifest, !environmentName.isEmpty else { return nil }
      return secretCollector.lookup(name) {
        keychain.get(workspaceID: manifest.id, environment: environmentName, name: $0)
      }
    }
    return try GraphQLRequestPreparer().resolveVariables(
      requestForValidation, environment: environment, secretLookup: secretLookup)
  }

  private var isSendingOrConnected: Bool {
    isSending || sseSession.isActive || webSocketSession.isActive || mqttSession.isActive
      || graphQLSubscriptionSession.isActive || graphQLSchemaSession.isActive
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
      } else if isGraphQLSubscription {
        GraphQLSubscriptionSessionPanelView(
          service: graphQLSubscriptionSession, surface: surface, surfaceRaised: surfaceRaised,
          accent: accent
        )
        .frame(minWidth: 320, idealWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
      } else {
        responsePanel
          .frame(minWidth: 320, idealWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .background(editorBackground)
    .onAppear {
      updateGraphQLValidationState()
    }
    .onChange(of: requestProtocol) { _, _ in
      updateGraphQLValidationState()
      if !visibleRequestTabs.contains(requestTab) {
        requestTab = .params
      }
      if requestProtocol == .grpc || requestProtocol == .mqtt {
        captureFullResponse = false
      }
    }
    .onChange(of: request.id) { _, _ in
      updateGraphQLValidationState()
    }
    .onChange(of: method) { _, _ in
      if !visibleRequestTabs.contains(requestTab) {
        requestTab = .params
      }
    }
    .onChange(of: graphql.query) { _, _ in
      updateGraphQLValidationState()
    }
    .onChange(of: graphql.variablesJSON) { _, _ in
      updateGraphQLValidationState()
    }
    .onChange(of: graphql.operationName) { _, _ in
      updateGraphQLValidationState()
    }
    .onChange(of: environmentName) { _, _ in
      updateGraphQLValidationState()
    }
    .onChange(of: environment) { _, _ in
      updateGraphQLValidationState()
    }
    .onChange(of: graphQLSchemaSession.statusMessage) { _, _ in
      updateGraphQLValidationState()
    }
    .onChange(of: graphql.schema) { _, _ in
      updateGraphQLValidationState()
    }
    .onDisappear {
      securityScopedResourceAccess.releaseAll()
      graphQLSchemaSession.releaseLocalAccess()
    }
  }

  private var requestToolbar: some View {
    RequestToolbarView(
      endpointURL: $endpointURL,
      isFixedProtocol: isStreaming || isGRPC || isGraphQL,
      fixedProtocolName: requestProtocol == .sse
        ? "SSE"
        : requestProtocol == .websocket
          ? "WebSocket"
          : isGRPC ? "gRPC" : isMQTT ? "MQTT" : isGraphQL ? "GraphQL" : nil,
      method: method,
      environmentName: environmentName,
      isSending: isSendingOrConnected,
      canSend: canSendGRPC && canSendGraphQL,
      isGraphQLSubscription: isGraphQLSubscription,
      invalidRequestHelp: isGRPC && !canSendGRPC
        ? "This gRPC call type is not supported. Unary, client-streaming and server-streaming calls are supported."
        : "This request is not valid",
      isConnected: sseSession.state == .connected || webSocketSession.state == .connected
        || mqttSession.state == .connected || mqttSession.state == .subscribed
        || graphQLSubscriptionSession.state == .active,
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
      graphql: $graphql,
      webSocketSubprotocolsText: $webSocketSubprotocolsText,
      request: request,
      environment: environment,
      manifest: manifest,
      environmentName: environmentName,
      workspaceRoot: workspaceRoot,
      proxy: proxy,
      proxyConfigured: proxyConfigured,
      securityScopedResourceAccess: securityScopedResourceAccess,
      graphQLSubscriptionSession: graphQLSubscriptionSession,
      graphQLSchemaSession: graphQLSchemaSession,
      graphQLCookieJar: graphQLCookieJar,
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
      graphqlErrors: responseGraphQLErrors,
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
