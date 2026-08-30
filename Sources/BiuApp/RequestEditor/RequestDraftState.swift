import BiuCore
import Foundation
import Observation

@MainActor
@Observable
final class RequestDraftState {
  var url = "https://example.com"
  var endpointURL = "https://example.com"
  var queryParameters: [QueryParameter] = []
  var queryDocument = URLQueryDocument(baseURL: "https://example.com")
  var requestProtocol: RequestProtocol = .http
  var grpc = GRPCRequestConfiguration()
  var webSocketSubprotocolsText = ""
  var method = HTTPMethod.get
  var requestID = BiuID.uuidv7()
  var requestName = "Scratch"
  var headers: [HeaderField] = []
  var bodyText = ""
  var bodyMode = BodyMode.none
  var bodyContentType = ""
  var formFields: [FormField] = []
  var multipartParts: [MultipartPart] = []
  var jsonEditorMode = JSONEditorMode.raw
  var jsonBuilderItems: [JSONBuilderItem] = []
  var jsonBuilderSupported = false
  var requestAuth = AuthDefinition()
  var requestVariableRows: [VariableRow] = []
  var requestAssertions: [Assertion] = []
  var persistedSignature = ""

  @ObservationIgnored let grpcSecurityScopedResourceAccess =
    GRPCSecurityScopedResourceAccess()

  var automaticContentType: String? {
    guard
      !headers.contains(where: { header in
        header.enabled
          && header.name.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare("Content-Type") == .orderedSame
      })
    else {
      return nil
    }

    switch bodyMode {
    case .none: return nil
    case .json: return "application/json"
    case .form: return "application/x-www-form-urlencoded"
    case .multipart: return "multipart/form-data"
    case .text: return bodyContentType.isEmpty ? nil : bodyContentType
    }
  }

  var parsedWebSocketSubprotocols: [String] {
    webSocketSubprotocolsText
      .split(separator: ",", omittingEmptySubsequences: true)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  func apply(_ request: RequestDocument, defaultUserAgent: String) throws {
    let snapshot = RequestDocumentMapper.editorSnapshot(
      from: request, defaultUserAgent: defaultUserAgent)
    guard let loadedProtocol = RequestProtocol(rawValue: snapshot.protocolName.lowercased()) else {
      throw BiuError.unsupported(
        "Unsupported request protocol '\(snapshot.protocolName)'")
    }

    requestID = snapshot.id
    requestName = snapshot.name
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
    grpc = snapshot.grpc ?? GRPCRequestConfiguration(endpoint: snapshot.url)
    if loadedProtocol == .grpc {
      let legacyMetadata = snapshot.headers.filter { header in
        !(RequestHeaderDefaults.isUserAgent(header.name) && header.value == defaultUserAgent)
      }.map { header in
        GRPCMetadataField(
          id: header.id,
          name: header.name,
          value: header.value,
          enabled: header.enabled,
          isBinary: header.name.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased().hasSuffix("-bin"))
      }
      grpc.metadata = legacyMetadata + grpc.metadata
      headers = []
      endpointURL = grpc.endpoint
      url = grpc.endpoint
      queryDocument = URLQueryDocument(baseURL: grpc.endpoint)
      queryParameters = []
    }

    if requestProtocol == .grpc {
      method = .get
      bodyMode = .none
      bodyText = ""
      bodyContentType = ""
      formFields = []
      multipartParts = []
      jsonEditorMode = .raw
      jsonBuilderItems = []
      jsonBuilderSupported = false
    } else if requestProtocol == .sse || requestProtocol == .websocket {
      method = .get
      bodyMode = .none
      bodyText = ""
      bodyContentType = ""
      formFields = []
      multipartParts = []
    }
    grpcSecurityScopedResourceAccess.reconcile(
      paths: requestProtocol == .grpc
        ? grpc.protoFiles + grpc.importPaths : [])
    persistedSignature = signature(for: currentRequest())
  }

  func currentRequest() -> RequestDocument {
    var requestURLDocument = queryDocument
    requestURLDocument.parameters = queryParameters
    let requestURL =
      requestProtocol == .grpc
      ? endpointURL
      : URLQueryEditor().render(requestURLDocument)
    return RequestDocumentMapper.document(
      id: requestID, name: requestName, protocolName: requestProtocol.rawValue,
      method: method, url: requestURL,
      queryParameters: requestProtocol == .grpc ? [] : queryParameters, headers: headers,
      auth: requestAuth, bodyMode: bodyMode, bodyText: bodyText,
      bodyContentType: bodyContentType, formFields: formFields,
      multipartParts: multipartParts, jsonEditorMode: jsonEditorMode,
      jsonBuilderItems: jsonBuilderItems, jsonBuilderSupported: jsonBuilderSupported,
      variables: variableValues(from: requestVariableRows), assertions: requestAssertions,
      webSocketSubprotocols: parsedWebSocketSubprotocols,
      grpc: requestProtocol == .grpc ? grpcForCurrentRequest() : nil)
  }

  func signature(for request: RequestDocument) -> String {
    guard let data = try? JSONEncoder().encode(request) else {
      return "\(request.id.uuidString)\u{1f}\(request.name)\u{1f}\(request.url)"
    }
    return data.base64EncodedString()
  }

  func syncEndpointURL() {
    if requestProtocol == .grpc {
      grpc.endpoint = endpointURL
      url = endpointURL
      queryDocument = URLQueryDocument(baseURL: endpointURL)
      queryParameters = []
      return
    }
    let parsed = URLQueryEditor().parse(endpointURL)
    let currentSignature = queryParameters.map {
      "\($0.name)\u{1f}\($0.value)\u{1f}\($0.enabled)"
    }
    let parsedSignature = parsed.parameters.map {
      "\($0.name)\u{1f}\($0.value)\u{1f}\($0.enabled)"
    }
    queryDocument.baseURL = parsed.baseURL
    queryDocument.fragment = parsed.fragment
    if currentSignature != parsedSignature {
      queryParameters = parsed.parameters
    }
    queryDocument.parameters = queryParameters
    url = URLQueryEditor().render(queryDocument)
  }

  func setMethod(_ newMethod: HTTPMethod) -> Bool {
    guard requestProtocol == .http || newMethod == .get else { return false }
    method = newMethod
    return true
  }

  private func grpcForCurrentRequest() -> GRPCRequestConfiguration {
    var configuration = grpc
    configuration.endpoint = endpointURL
    return configuration
  }

  private func variableValues(from rows: [VariableRow]) -> [String: String] {
    rows.reduce(into: [String: String]()) { values, row in
      let name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !name.isEmpty else { return }
      values[name] = row.value
    }
  }
}
