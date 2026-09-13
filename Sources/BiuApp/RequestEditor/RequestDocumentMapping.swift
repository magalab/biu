import BiuCore
import Foundation

struct RequestEditorSnapshot {
  let id: UUID
  let name: String
  let protocolName: String
  let method: HTTPMethod
  let url: String
  let queryDocument: URLQueryDocument
  let queryParameters: [QueryParameter]
  let auth: AuthDefinition
  let variables: [String: String]
  let assertions: [Assertion]
  let headers: [HeaderField]
  let bodyMode: BodyMode
  let bodyText: String
  let formFields: [FormField]
  let multipartParts: [MultipartPart]
  let jsonEditorMode: JSONEditorMode
  let jsonBuilderItems: [JSONBuilderItem]
  let jsonBuilderSupported: Bool
  let webSocketSubprotocols: [String]
  let grpc: GRPCRequestConfiguration?
  let mqtt: MQTTRequestConfiguration?
  let graphql: GraphQLRequestConfiguration?
}

enum RequestDocumentMapper {
  static func editorSnapshot(
    from request: RequestDocument,
    defaultUserAgent: String
  ) -> RequestEditorSnapshot {
    var queryDocument = URLQueryEditor().parse(request.url)
    let queryParameters =
      request.queryParameters.isEmpty
      ? queryDocument.parameters
      : request.queryParameters
    queryDocument.parameters = queryParameters

    var headers = request.headers
    if request.requestProtocol == .http {
      headers.removeAll { RequestHeaderDefaults.isAccept($0.name) }
    }
    if request.requestProtocol != .grpc && request.requestProtocol != .mqtt
      && !headers.contains(where: {
        RequestHeaderDefaults.isUserAgent($0.name)
      })
    {
      headers.insert(
        HeaderField(name: RequestHeaderDefaults.userAgentName, value: defaultUserAgent), at: 0)
    }

    let body = bodySnapshot(request.body)
    let auth =
      request.requestProtocol == .http || request.requestProtocol == .graphql
      ? request.auth : AuthDefinition()
    return RequestEditorSnapshot(
      id: request.id, name: request.name, protocolName: request.protocolName,
      method: request.method, url: request.url,
      queryDocument: queryDocument, queryParameters: queryParameters,
      auth: auth, variables: request.variables, assertions: request.assertions,
      headers: headers, bodyMode: body.mode, bodyText: body.text,
      formFields: body.formFields,
      multipartParts: body.multipartParts, jsonEditorMode: body.jsonEditorMode,
      jsonBuilderItems: body.jsonBuilderItems,
      jsonBuilderSupported: body.jsonBuilderSupported,
      webSocketSubprotocols: request.webSocketSubprotocols,
      grpc: request.grpc, mqtt: request.mqtt, graphql: request.graphql)
  }

  static func document(
    id: UUID,
    name: String,
    protocolName: String,
    method: HTTPMethod,
    url: String,
    queryParameters: [QueryParameter],
    headers: [HeaderField],
    auth: AuthDefinition,
    bodyMode: BodyMode,
    bodyText: String,
    formFields: [FormField],
    multipartParts: [MultipartPart],
    jsonEditorMode: JSONEditorMode,
    jsonBuilderItems: [JSONBuilderItem],
    jsonBuilderSupported: Bool,
    variables: [String: String], assertions: [Assertion],
    webSocketSubprotocols: [String], grpc: GRPCRequestConfiguration?,
    mqtt: MQTTRequestConfiguration? = nil, graphql: GraphQLRequestConfiguration? = nil
  ) -> RequestDocument {
    let body: RequestBody
    switch bodyMode {
    case .none: body = .none
    case .json:
      if jsonEditorMode == .builder, jsonBuilderSupported,
        let rendered = JSONBodyBuilder().render(jsonBuilderItems)
      {
        body = .json(rendered)
      } else {
        body = .json(bodyText)
      }
    case .form: body = .form(formFields)
    case .multipart: body = .multipart(multipartParts)
    }
    let persistedHeaders =
      protocolName.lowercased() == RequestProtocol.http.rawValue
      ? headers.filter { !RequestHeaderDefaults.isAccept($0.name) }
      : headers
    let persistedAuth =
      protocolName.lowercased() == RequestProtocol.http.rawValue
        || protocolName.lowercased() == RequestProtocol.graphql.rawValue
      ? auth : AuthDefinition()
    return RequestDocument(
      id: id, name: name, protocolName: protocolName, method: method, url: url,
      queryParameters: queryParameters, headers: persistedHeaders, auth: persistedAuth, body: body,
      variables: variables, assertions: assertions,
      webSocketSubprotocols: webSocketSubprotocols, grpc: grpc, mqtt: mqtt, graphql: graphql)
  }

  private static func bodySnapshot(_ body: RequestBody) -> (
    mode: BodyMode, text: String,
    formFields: [FormField], multipartParts: [MultipartPart],
    jsonEditorMode: JSONEditorMode, jsonBuilderItems: [JSONBuilderItem],
    jsonBuilderSupported: Bool
  ) {
    switch body {
    case .none:
      return (.none, "", [], [], .raw, [], false)
    case .json(let value):
      let parsed = JSONBodyBuilder().parse(value)
      return (.json, value, [], [], .raw, parsed ?? [], parsed != nil)
    case .form(let fields):
      return (.form, "", fields, [], .raw, [], false)
    case .multipart(let parts):
      return (.multipart, "", [], parts, .raw, [], false)
    }
  }
}
