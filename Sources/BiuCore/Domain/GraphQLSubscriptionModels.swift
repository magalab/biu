import Foundation

public enum GraphQLTransportWSMessageType: String, Codable, Sendable, Hashable {
  case connectionInit = "connection_init"
  case connectionAck = "connection_ack"
  case ping
  case pong
  case subscribe
  case next
  case error
  case complete
}

public struct GraphQLTransportWSMessage: Codable, Sendable, Hashable {
  public let type: GraphQLTransportWSMessageType
  public let id: String?
  public let payloadJSON: String?

  public init(
    type: GraphQLTransportWSMessageType, id: String? = nil, payloadJSON: String? = nil
  ) {
    self.type = type
    self.id = id
    self.payloadJSON = payloadJSON
  }

  public func encodedData() throws -> Data {
    var object: [String: Any] = ["type": type.rawValue]
    if let id, !id.isEmpty { object["id"] = id }
    if let payloadJSON, !payloadJSON.isEmpty {
      guard let payloadData = payloadJSON.data(using: .utf8),
        let payload = try? JSONSerialization.jsonObject(with: payloadData)
      else { throw BiuError.validation("GraphQL WebSocket payload is not valid JSON") }
      object["payload"] = payload
    }
    return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
  }

  public static func decode(_ data: Data) throws -> GraphQLTransportWSMessage {
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let rawType = object["type"] as? String,
      let type = GraphQLTransportWSMessageType(rawValue: rawType)
    else { throw BiuError.validation("GraphQL WebSocket message has an invalid type") }
    let payloadJSON: String?
    if let payload = object["payload"] {
      guard
        let payloadData = try? JSONSerialization.data(
          withJSONObject: payload, options: [.sortedKeys, .fragmentsAllowed]),
        let payloadString = String(data: payloadData, encoding: .utf8)
      else { throw BiuError.validation("GraphQL WebSocket payload is invalid") }
      payloadJSON = payloadString
    } else {
      payloadJSON = nil
    }
    if let id = object["id"] as? String {
      return GraphQLTransportWSMessage(type: type, id: id, payloadJSON: payloadJSON)
    }
    guard object["id"] == nil else {
      throw BiuError.validation("GraphQL WebSocket message id must be a string")
    }
    return GraphQLTransportWSMessage(type: type, payloadJSON: payloadJSON)
  }
}

public struct GraphQLSubscriptionLimits: Sendable, Hashable {
  public static let `default` = GraphQLSubscriptionLimits()

  public let maximumMessages: Int
  public let maximumMessageBytes: Int
  public let maximumTotalBytes: Int
  public let maximumErrors: Int

  public init(
    maximumMessages: Int = 1_000, maximumMessageBytes: Int = 1 * 1024 * 1024,
    maximumTotalBytes: Int = 5 * 1024 * 1024, maximumErrors: Int = 100
  ) {
    self.maximumMessages = max(1, maximumMessages)
    self.maximumMessageBytes = max(1, maximumMessageBytes)
    self.maximumTotalBytes = max(1, maximumTotalBytes)
    self.maximumErrors = max(1, maximumErrors)
  }
}

public enum GraphQLSubscriptionSessionState: String, Sendable, Hashable {
  case idle
  case connecting
  case awaitingConnectionAck
  case active
  case completed
  case failed
  case cancelled
}

public enum GraphQLSubscriptionEventKind: String, Codable, Sendable, Hashable {
  case connectionInit
  case connectionAck
  case ping
  case pong
  case subscribe
  case next
  case error
  case complete
  case status
}

public struct GraphQLSubscriptionEvent: Codable, Sendable, Hashable, Identifiable {
  public let id: UUID
  public let kind: GraphQLSubscriptionEventKind
  public let payloadJSON: String?
  public let message: String?
  public let createdAt: Date

  public init(
    id: UUID = BiuID.uuidv7(), kind: GraphQLSubscriptionEventKind,
    payloadJSON: String? = nil, message: String? = nil, createdAt: Date = .now
  ) {
    self.id = id
    self.kind = kind
    self.payloadJSON = payloadJSON
    self.message = message
    self.createdAt = createdAt
  }

  public var byteCount: Int {
    (payloadJSON?.utf8.count ?? 0) + (message?.utf8.count ?? 0)
  }
}

public struct GraphQLSubscriptionEventBuffer: Sendable {
  public let limits: GraphQLSubscriptionLimits
  private(set) public var events: [GraphQLSubscriptionEvent] = []
  private(set) public var currentBytes = 0
  private(set) public var droppedCount = 0

  public init(limits: GraphQLSubscriptionLimits = .default) {
    self.limits = limits
  }

  @discardableResult
  public mutating func append(_ event: GraphQLSubscriptionEvent) -> Bool {
    guard event.byteCount <= limits.maximumMessageBytes else {
      droppedCount += 1
      return false
    }
    events.append(event)
    currentBytes += event.byteCount
    while events.count > limits.maximumMessages || currentBytes > limits.maximumTotalBytes {
      let removed = events.removeFirst()
      currentBytes -= removed.byteCount
      droppedCount += 1
    }
    return true
  }

  public mutating func removeAll() {
    events.removeAll(keepingCapacity: true)
    currentBytes = 0
    droppedCount = 0
  }
}

public enum GraphQLSubscriptionMachineAction: Sendable, Hashable {
  case send(GraphQLTransportWSMessage)
  case event(GraphQLSubscriptionEvent)
  case completed
}

public struct GraphQLSubscriptionStateMachine: Sendable {
  public private(set) var state: GraphQLSubscriptionSessionState = .idle
  public let operationID: String
  public let limits: GraphQLSubscriptionLimits
  private var receivedMessages = 0
  private var receivedBytes = 0
  private var errorCount = 0

  public init(operationID: String = "1", limits: GraphQLSubscriptionLimits = .default) {
    self.operationID = operationID
    self.limits = limits
  }

  public mutating func start() -> [GraphQLSubscriptionMachineAction] {
    state = .awaitingConnectionAck
    return [
      .event(GraphQLSubscriptionEvent(kind: .connectionInit))
    ]
  }

  public mutating func didSendConnectionInit() {
    state = .awaitingConnectionAck
  }

  public mutating func didSendSubscribe() {
    guard state == .active else { return }
  }

  public mutating func receive(_ message: GraphQLTransportWSMessage) throws
    -> [GraphQLSubscriptionMachineAction]
  {
    let payloadBytes = message.payloadJSON?.utf8.count ?? 0
    guard receivedMessages < limits.maximumMessages else {
      throw BiuError.validation("GraphQL subscription message count exceeded the configured limit")
    }
    guard payloadBytes <= limits.maximumMessageBytes else {
      throw BiuError.validation("GraphQL subscription response exceeded the configured limit")
    }
    guard payloadBytes <= limits.maximumTotalBytes else {
      throw BiuError.validation("GraphQL subscription response exceeded the configured limit")
    }
    guard receivedBytes <= limits.maximumTotalBytes - payloadBytes else {
      throw BiuError.validation("GraphQL subscription response exceeded the configured limit")
    }
    receivedMessages += 1
    receivedBytes += payloadBytes
    switch message.type {
    case .connectionAck:
      guard state == .awaitingConnectionAck else {
        throw BiuError.transport("GraphQL connection_ack arrived in an invalid state")
      }
      state = .active
      return [.event(GraphQLSubscriptionEvent(kind: .connectionAck))]
    case .ping:
      return [
        .send(GraphQLTransportWSMessage(type: .pong, payloadJSON: message.payloadJSON)),
        .event(GraphQLSubscriptionEvent(kind: .ping, payloadJSON: message.payloadJSON)),
      ]
    case .pong:
      return [.event(GraphQLSubscriptionEvent(kind: .pong, payloadJSON: message.payloadJSON))]
    case .next:
      guard state == .active, message.id == operationID else {
        throw BiuError.transport("GraphQL next message has an invalid subscription id")
      }
      return [.event(GraphQLSubscriptionEvent(kind: .next, payloadJSON: message.payloadJSON))]
    case .error:
      guard message.id == nil || message.id == operationID else {
        throw BiuError.transport("GraphQL error message has an invalid subscription id")
      }
      guard errorCount < limits.maximumErrors else {
        throw BiuError.validation("GraphQL subscription error count exceeded the configured limit")
      }
      errorCount += 1
      state = .failed
      return [.event(GraphQLSubscriptionEvent(kind: .error, payloadJSON: message.payloadJSON))]
    case .complete:
      guard message.id == nil || message.id == operationID else {
        throw BiuError.transport("GraphQL complete message has an invalid subscription id")
      }
      state = .completed
      return [.event(GraphQLSubscriptionEvent(kind: .complete)), .completed]
    case .connectionInit, .subscribe:
      throw BiuError.transport("Unexpected client GraphQL WebSocket message")
    }
  }

  public mutating func cancel() {
    state = .cancelled
  }
}

public struct PreparedGraphQLSubscription: Sendable {
  public let request: PreparedRequest
  public let operation: GraphQLOperation
  public let document: String
  public let variablesJSON: String
  public let connectionInitPayloadJSON: String
  public let subscribePayloadJSON: String

  public init(
    request: PreparedRequest, operation: GraphQLOperation, document: String, variablesJSON: String,
    connectionInitPayloadJSON: String, subscribePayloadJSON: String
  ) {
    self.request = request
    self.operation = operation
    self.document = document
    self.variablesJSON = variablesJSON
    self.connectionInitPayloadJSON = connectionInitPayloadJSON
    self.subscribePayloadJSON = subscribePayloadJSON
  }
}

public struct GraphQLSubscriptionPreparer: Sendable {
  public init() {}

  public func prepare(
    _ request: RequestDocument, environment: Environment? = nil,
    workspaceDefaults: [String: String] = [:], runtimeOverrides: [String: String] = [:],
    secretLookup: @escaping VariableResolver.SecretLookup = { _ in nil }, fileBaseURL: URL? = nil
  ) throws -> PreparedGraphQLSubscription {
    guard request.requestProtocol == .graphql, let configuration = request.graphql else {
      throw BiuError.validation("Request does not contain a GraphQL configuration")
    }
    guard request.method == .post else {
      throw BiuError.validation("GraphQL requests must use POST")
    }
    guard case .none = request.body else {
      throw BiuError.validation("GraphQL requests cannot contain a generic HTTP body")
    }
    try configuration.validate()
    let resolver = VariableResolver()
    let scopes = [
      runtimeOverrides, request.variables, environment?.values ?? [:], workspaceDefaults,
    ]
    let document = try resolver.resolve(
      configuration.query, scopes: scopes, secretLookup: secretLookup)
    guard document.utf8.count <= GraphQLRequestConfiguration.maximumQueryBytes else {
      throw BiuError.validation("Resolved GraphQL query exceeds the 1 MiB limit")
    }
    let executable = try GraphQLExecutableDocumentParser.parse(document)
    let operationName = try configuration.operationName.map {
      let resolved = try resolver.resolve($0, scopes: scopes, secretLookup: secretLookup)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard resolved.isEmpty || GraphQLRequestConfiguration.isValidOperationName(resolved) else {
        throw BiuError.validation("GraphQL operation name is invalid")
      }
      return resolved
    }
    let operation = try executable.operation(named: operationName)
    guard operation.kind == .subscription else {
      throw BiuError.validation("The selected GraphQL operation is not a subscription")
    }
    let variablesJSON = try resolver.resolve(
      configuration.variablesJSON, scopes: scopes, secretLookup: secretLookup)
    guard variablesJSON.utf8.count <= GraphQLRequestConfiguration.maximumVariablesBytes,
      let variablesData = variablesJSON.data(using: .utf8),
      let variablesObject = try? JSONSerialization.jsonObject(with: variablesData) as? [String: Any]
    else { throw BiuError.validation("GraphQL variables must be a JSON object") }
    let initPayloadJSON: String
    if let rawPayload = configuration.connectionInitPayloadJSON,
      !rawPayload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      let resolved = try resolver.resolve(rawPayload, scopes: scopes, secretLookup: secretLookup)
      guard resolved.utf8.count <= GraphQLRequestConfiguration.maximumVariablesBytes else {
        throw BiuError.validation(
          "Resolved GraphQL connection init payload exceeds the 1 MiB limit")
      }
      guard let data = resolved.data(using: .utf8),
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { throw BiuError.validation("GraphQL connection init payload must be a JSON object") }
      initPayloadJSON = try Self.jsonString(object)
    } else {
      initPayloadJSON = "{}"
    }
    var envelope: [String: Any] = ["query": document, "variables": variablesObject]
    if let operationName, !operationName.isEmpty { envelope["operationName"] = operationName }
    let subscribePayloadJSON = try Self.jsonString(envelope)

    let endpointRequest = try subscriptionRequest(
      request, configuration: configuration, resolver: resolver, scopes: scopes,
      secretLookup: secretLookup)
    var prepared = try RequestPreparer().prepareWebSocket(
      endpointRequest, environment: environment, workspaceDefaults: workspaceDefaults,
      runtimeOverrides: runtimeOverrides, secretLookup: secretLookup, fileBaseURL: fileBaseURL,
      includeAuthentication: true)
    prepared.webSocketSubprotocols = ["graphql-transport-ws"]
    return PreparedGraphQLSubscription(
      request: prepared,
      operation: GraphQLOperation(kind: operation.kind, name: operation.name),
      document: document, variablesJSON: variablesJSON,
      connectionInitPayloadJSON: initPayloadJSON, subscribePayloadJSON: subscribePayloadJSON)
  }

  private func subscriptionRequest(
    _ request: RequestDocument, configuration: GraphQLRequestConfiguration,
    resolver: VariableResolver, scopes: [[String: String]],
    secretLookup: @escaping VariableResolver.SecretLookup
  ) throws -> RequestDocument {
    var result = request
    let customEndpoint = configuration.subscriptionURL?.trimmingCharacters(
      in: .whitespacesAndNewlines)
    let usesCustomEndpoint = customEndpoint?.isEmpty == false
    let endpoint = try resolver.resolve(
      usesCustomEndpoint ? customEndpoint! : request.url,
      scopes: scopes, secretLookup: secretLookup)
    guard var components = URLComponents(string: endpoint),
      let scheme = components.scheme?.lowercased(),
      scheme == "http" || scheme == "https" || scheme == "ws" || scheme == "wss",
      components.host != nil
    else { throw BiuError.invalidURL(endpoint) }
    if scheme == "http" { components.scheme = "ws" }
    if scheme == "https" { components.scheme = "wss" }
    guard let websocketURL = components.url else { throw BiuError.invalidURL(endpoint) }
    result.protocolName = RequestProtocol.websocket.rawValue
    result.method = .get
    result.url = websocketURL.absoluteString
    if usesCustomEndpoint {
      // A custom subscription URL owns its query string. Reapplying the main request's query
      // parameters in RequestPreparer would otherwise replace the custom URL's query entirely.
      result.queryParameters = []
    }
    result.body = .none
    result.webSocketSubprotocols = ["graphql-transport-ws"]
    return result
  }

  private static func jsonString(_ object: [String: Any]) throws -> String {
    guard JSONSerialization.isValidJSONObject(object) else {
      throw BiuError.validation("GraphQL WebSocket payload could not be serialized")
    }
    let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    guard let string = String(data: data, encoding: .utf8) else {
      throw BiuError.validation("GraphQL WebSocket payload is not UTF-8")
    }
    return string
  }
}
