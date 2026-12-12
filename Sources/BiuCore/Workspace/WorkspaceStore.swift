import Foundation

public struct WorkspaceSettings: Sendable, Equatable {
  public var proxyHost: String?
  public var proxyPort: Int?

  public init(proxyHost: String? = nil, proxyPort: Int? = nil) {
    self.proxyHost = proxyHost
    self.proxyPort = proxyPort
  }
}

public struct WorkspaceStore: Sendable {
  public init() {}

  public func createWorkspace(at root: URL, name: String) throws -> WorkspaceManifest {
    let manifestURL = root.appendingPathComponent("workspace.toml")
    guard !FileManager.default.fileExists(atPath: manifestURL.path) else {
      throw BiuError.storage("A workspace already exists at \(root.path)")
    }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let manifest = WorkspaceManifest(name: name)
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent("collections"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent("environments"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent(".biu"), withIntermediateDirectories: true)
    try writeManifest(manifest, to: root)
    return manifest
  }

  public func createEnvironment(in root: URL, name: String) throws -> URL {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    try validateEnvironmentName(trimmed)
    let environments = root.appendingPathComponent("environments", isDirectory: true)
    try FileManager.default.createDirectory(at: environments, withIntermediateDirectories: true)
    let destination = environments.appendingPathComponent("\(trimmed).toml")
    guard !FileManager.default.fileExists(atPath: destination.path) else {
      throw BiuError.storage("An environment named \(trimmed) already exists")
    }
    try writeEnvironment(Environment(name: trimmed), to: destination)
    return destination
  }

  public func deleteEnvironment(in root: URL, name: String) throws {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    try validateEnvironmentName(trimmed)
    let destination = root.appendingPathComponent("environments", isDirectory: true)
      .appendingPathComponent("\(trimmed).toml")
    guard FileManager.default.fileExists(atPath: destination.path) else {
      throw BiuError.storage("Environment does not exist at \(destination.path)")
    }
    try FileManager.default.removeItem(at: destination)
  }

  public func createRequest(
    in root: URL, collection: URL? = nil, name: String = "New Request",
    url: String = "https://example.com",
    defaultUserAgent: String = BiuProductInfo.defaultUserAgent,
    requestProtocol: RequestProtocol = .http
  ) throws -> URL {
    let requestURL: String
    switch requestProtocol {
    case .websocket where url == "https://example.com":
      requestURL = "wss://example.com"
    case .grpc where url == "https://example.com":
      requestURL = "http://localhost:50051"
    case .mqtt where url == "https://example.com":
      requestURL = "mqtt://localhost:1883"
    case .graphql where url == "https://example.com":
      requestURL = "https://example.com/graphql"
    default:
      requestURL = url
    }
    let grpc =
      requestProtocol == .grpc
      ? GRPCRequestConfiguration(endpoint: requestURL)
      : nil
    let mqtt = requestProtocol == .mqtt ? MQTTRequestConfiguration() : nil
    let graphql = requestProtocol == .graphql ? GraphQLRequestConfiguration() : nil
    let headers =
      requestProtocol == .grpc || requestProtocol == .mqtt
      ? []
      : [HeaderField(name: "User-Agent", value: defaultUserAgent)]
    let method = requestProtocol == .graphql ? HTTPMethod.post : .get
    return try createRequest(
      in: root,
      collection: collection,
      document: RequestDocument(
        name: name, protocolName: requestProtocol.rawValue, method: method, url: requestURL,
        headers: headers, grpc: grpc, mqtt: mqtt, graphql: graphql))
  }

  public func createRequest(
    in root: URL, collection: URL? = nil, document: RequestDocument
  ) throws -> URL {
    guard FileManager.default.fileExists(atPath: root.appendingPathComponent("workspace.toml").path)
    else {
      throw BiuError.storage("Missing workspace.toml at \(root.path)")
    }
    let collectionURL =
      collection ?? root.appendingPathComponent("collections/default", isDirectory: true)
    try FileManager.default.createDirectory(at: collectionURL, withIntermediateDirectories: true)
    let baseName = Self.slug(document.name)
    var index = 1
    var destination = collectionURL.appendingPathComponent("\(baseName).toml")
    while FileManager.default.fileExists(atPath: destination.path) {
      index += 1
      destination = collectionURL.appendingPathComponent("\(baseName)-\(index).toml")
    }
    try writeRequest(document, to: destination)
    return destination
  }

  public func duplicateRequest(at url: URL, name: String? = nil) throws -> URL {
    var document = try loadRequest(from: url)
    let copyName = name ?? "\(document.name) Copy"
    document.id = BiuID.uuidv7()
    document.name = copyName
    let directory = url.deletingLastPathComponent()
    let baseName = Self.slug(copyName)
    var index = 1
    var destination = directory.appendingPathComponent("\(baseName).toml")
    while FileManager.default.fileExists(atPath: destination.path) {
      index += 1
      destination = directory.appendingPathComponent("\(baseName)-\(index).toml")
    }
    try writeRequest(document, to: destination)
    return destination
  }

  public func moveRequest(at url: URL, to collection: URL) throws -> URL {
    let source = url.standardizedFileURL
    let target = collection.standardizedFileURL
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: source.path) else {
      throw BiuError.storage("Request does not exist at \(source.path)")
    }
    guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory),
      isDirectory.boolValue
    else {
      throw BiuError.storage("Request destination is not a folder at \(target.path)")
    }
    guard source.deletingLastPathComponent() != target else { return source }

    let fileExtension = source.pathExtension
    let baseName = source.deletingPathExtension().lastPathComponent
    var destination = target.appendingPathComponent(source.lastPathComponent)
    var suffix = 2
    while FileManager.default.fileExists(atPath: destination.path) {
      let filename =
        fileExtension.isEmpty
        ? "\(baseName)-\(suffix)"
        : "\(baseName)-\(suffix).\(fileExtension)"
      destination = target.appendingPathComponent(filename)
      suffix += 1
    }
    try FileManager.default.moveItem(at: source, to: destination)
    return destination
  }

  public func collectionFolders(in root: URL) throws -> [URL] {
    let collections = root.appendingPathComponent("collections", isDirectory: true)
    guard FileManager.default.fileExists(atPath: collections.path) else { return [] }
    guard
      let enumerator = FileManager.default.enumerator(
        at: collections,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles, .skipsPackageDescendants])
    else { return [] }
    return try enumerator.compactMap { item in
      guard let url = item as? URL,
        try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
      else { return nil }
      return url
    }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
  }

  public func createCollection(in root: URL, name: String, parent: URL? = nil) throws -> URL {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/"),
      !trimmed.contains("\\")
    else {
      throw BiuError.validation("Collection name is invalid")
    }
    let collections = root.appendingPathComponent("collections", isDirectory: true)
      .standardizedFileURL.resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: collections, withIntermediateDirectories: true)
    let parentURL = (parent ?? collections).standardizedFileURL.resolvingSymlinksInPath()
    let collectionsPath = collections.path
    guard parentURL.path == collectionsPath || parentURL.path.hasPrefix(collectionsPath + "/")
    else {
      throw BiuError.validation("Collection parent must be inside the workspace collections folder")
    }
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: parentURL.path, isDirectory: &isDirectory),
      isDirectory.boolValue
    else {
      throw BiuError.storage("Collection parent does not exist at \(parentURL.path)")
    }
    let destination = parentURL.appendingPathComponent(trimmed, isDirectory: true)
    guard !FileManager.default.fileExists(atPath: destination.path) else {
      throw BiuError.storage("A collection named \(trimmed) already exists")
    }
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
    return destination
  }

  public func renameCollection(at url: URL, to name: String) throws -> URL {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/"),
      !trimmed.contains("\\")
    else {
      throw BiuError.validation("Collection name is invalid")
    }
    guard collectionRoot(containing: url) != nil else {
      throw BiuError.validation("Collection must be inside a workspace collections folder")
    }
    let destination = url.deletingLastPathComponent().appendingPathComponent(
      trimmed, isDirectory: true)
    guard destination == url || !FileManager.default.fileExists(atPath: destination.path) else {
      throw BiuError.storage("A collection named \(trimmed) already exists")
    }
    if destination != url { try FileManager.default.moveItem(at: url, to: destination) }
    return destination
  }

  public func moveCollection(at url: URL, to parent: URL) throws -> URL {
    let source = url.standardizedFileURL.resolvingSymlinksInPath()
    let targetParent = parent.standardizedFileURL.resolvingSymlinksInPath()
    guard let collectionsRoot = collectionRoot(containing: source) else {
      throw BiuError.validation("Collection must be inside a workspace collections folder")
    }
    guard
      targetParent == collectionsRoot
        || targetParent.path.hasPrefix(collectionsRoot.path + "/")
    else {
      throw BiuError.validation("Collection destination must be inside the same workspace")
    }
    guard targetParent != source,
      !targetParent.path.hasPrefix(source.path + "/")
    else {
      throw BiuError.validation("A collection cannot be moved inside itself")
    }
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory),
      isDirectory.boolValue
    else {
      throw BiuError.storage("Collection does not exist at \(source.path)")
    }
    guard FileManager.default.fileExists(atPath: targetParent.path, isDirectory: &isDirectory),
      isDirectory.boolValue
    else {
      throw BiuError.storage("Collection destination does not exist at \(targetParent.path)")
    }
    let destination = targetParent.appendingPathComponent(
      source.lastPathComponent, isDirectory: true)
    guard destination != source else { return source }
    guard !FileManager.default.fileExists(atPath: destination.path) else {
      throw BiuError.storage("A collection named \(source.lastPathComponent) already exists")
    }
    try FileManager.default.moveItem(at: source, to: destination)
    return destination
  }

  public func deleteCollection(at url: URL) throws {
    guard collectionRoot(containing: url) != nil else {
      throw BiuError.validation("Collection must be inside a workspace collections folder")
    }
    guard FileManager.default.fileExists(atPath: url.path) else {
      throw BiuError.storage("Collection does not exist at \(url.path)")
    }
    try FileManager.default.removeItem(at: url)
  }

  private func collectionRoot(containing url: URL) -> URL? {
    let standardized = url.standardizedFileURL.resolvingSymlinksInPath()
    let components = standardized.pathComponents
    guard let collectionsIndex = components.lastIndex(of: "collections"),
      collectionsIndex < components.count - 1
    else { return nil }
    return URL(
      fileURLWithPath: NSString.path(withComponents: Array(components[...collectionsIndex])))
  }

  public func requestFiles(in root: URL) throws -> [URL] {
    var searchRoot = root
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory),
      isDirectory.boolValue
    else { return [] }
    let workspaceCollections = root.appendingPathComponent("collections")
    if FileManager.default.fileExists(atPath: workspaceCollections.path) {
      searchRoot = workspaceCollections
    }
    guard
      let enumerator = FileManager.default.enumerator(
        at: searchRoot,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles])
    else { return [] }
    return enumerator.compactMap { item in
      guard let url = item as? URL, url.pathExtension == "toml" else { return nil }
      return url
    }.sorted { $0.path < $1.path }
  }

  public func loadManifest(from root: URL) throws -> WorkspaceManifest {
    let url = root.appendingPathComponent("workspace.toml")
    guard FileManager.default.fileExists(atPath: url.path) else {
      throw BiuError.storage("Missing workspace.toml at \(root.path)")
    }
    let text = try String(contentsOf: url, encoding: .utf8)
    let reader = TOMLReader(text: text)
    guard let schemaVersion = reader.int("schema_version") else {
      throw BiuError.validation("workspace.toml is missing a valid schema_version")
    }
    guard let id = reader.uuid("id") else {
      throw BiuError.validation("workspace.toml is missing a valid id")
    }
    guard let name = reader.string("name") else {
      throw BiuError.validation("workspace.toml is missing name")
    }
    return WorkspaceManifest(
      schemaVersion: schemaVersion,
      id: id,
      name: name,
      defaultEnvironment: reader.string("default_environment").flatMap { $0.isEmpty ? nil : $0 },
      collectionOrder: reader.stringArray("collection_order"),
      requestOrder: reader.stringArray("request_order")
    )
  }

  public func loadEnvironment(from url: URL, name: String? = nil) throws -> Environment {
    let reader = TOMLReader(text: try String(contentsOf: url, encoding: .utf8))
    var values = reader.values
    values.removeValue(forKey: "name")
    return Environment(
      name: name ?? reader.string("name") ?? url.deletingPathExtension().lastPathComponent,
      values: values)
  }

  public func writeEnvironment(_ environment: Environment, to url: URL) throws {
    let name = environment.name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { throw BiuError.validation("Environment name is invalid") }
    var lines = ["name = \"\(escape(name))\"", ""]
    for key in environment.values.keys.sorted() {
      let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmedKey.isEmpty, trimmedKey.caseInsensitiveCompare("name") != .orderedSame,
        !trimmedKey.contains("="), !trimmedKey.contains("\n"), !trimmedKey.contains("\r"),
        !trimmedKey.contains("\"")
      else {
        throw BiuError.validation("Environment variable name is invalid")
      }
      lines.append("\(trimmedKey) = \"\(escape(environment.values[key] ?? ""))\"")
    }
    lines.append("")
    try atomicWrite(lines.joined(separator: "\n"), to: url)
  }

  public func loadSettings(from root: URL) throws -> WorkspaceSettings {
    let url = root.appendingPathComponent(".biu/settings.toml")
    guard FileManager.default.fileExists(atPath: url.path) else { return WorkspaceSettings() }
    let reader = TOMLReader(text: try String(contentsOf: url, encoding: .utf8))
    return WorkspaceSettings(
      proxyHost: reader.string("proxy_host"), proxyPort: reader.int("proxy_port"))
  }

  public func writeSettings(_ settings: WorkspaceSettings, to root: URL) throws {
    var lines: [String] = []
    if let proxyHost = settings.proxyHost {
      lines.append("proxy_host = \"\(escape(proxyHost))\"")
    }
    if let proxyPort = settings.proxyPort { lines.append("proxy_port = \(proxyPort)") }
    lines.append("")
    try atomicWrite(
      lines.joined(separator: "\n"), to: root.appendingPathComponent(".biu/settings.toml"))
  }

  public func loadRequest(from url: URL) throws -> RequestDocument {
    let text = try String(contentsOf: url, encoding: .utf8)
    let reader = TOMLReader(text: text)
    guard let name = reader.string("name"), let urlString = reader.string("url") else {
      throw BiuError.validation("Request must contain name and url: \(url.lastPathComponent)")
    }
    guard let rawProtocolName = reader.string("protocol"),
      let requestProtocol = RequestProtocol(rawValue: rawProtocolName.lowercased())
    else {
      let protocolName = reader.string("protocol") ?? "<missing>"
      throw BiuError.unsupported(
        "Unsupported request protocol '\(protocolName)' in \(url.lastPathComponent)")
    }
    let hasGraphQLSection =
      reader.sections.keys.contains {
        $0 == "graphql" || $0.hasPrefix("graphql.")
      } || reader.arrays.keys.contains { $0 == "graphql" || $0.hasPrefix("graphql.") }
    guard requestProtocol == .graphql || !hasGraphQLSection else {
      throw BiuError.validation(
        "\(requestProtocol.displayName) requests cannot contain GraphQL configuration tables")
    }
    if requestProtocol == .graphql {
      let hasIncompatibleGRPCSection =
        reader.sections.keys.contains {
          $0 == "grpc" || $0.hasPrefix("grpc.")
        } || reader.arrays.keys.contains { $0 == "grpc" || $0.hasPrefix("grpc.") }
      let hasIncompatibleMQTTSection =
        reader.sections.keys.contains {
          $0 == "mqtt" || $0.hasPrefix("mqtt.")
        } || reader.arrays.keys.contains { $0 == "mqtt" || $0.hasPrefix("mqtt.") }
      guard !hasIncompatibleGRPCSection, !hasIncompatibleMQTTSection else {
        throw BiuError.validation(
          "GraphQL requests cannot contain gRPC or MQTT configuration tables")
      }
    }
    guard let requestID = reader.uuid("id") else {
      throw BiuError.validation("Request must contain a valid id: \(url.lastPathComponent)")
    }
    guard let rawMethod = reader.string("method"), let method = HTTPMethod(rawValue: rawMethod)
    else {
      let method = reader.string("method") ?? "<missing>"
      throw BiuError.unsupported(
        "Unsupported HTTP method '\(method)' in \(url.lastPathComponent)")
    }
    let headers = try reader.arrayTables("headers").map { table -> HeaderField in
      guard let rawID = table["id"], let id = UUID(uuidString: rawID),
        let name = table["name"], let value = table["value"],
        let enabledValue = table["enabled"], let enabled = Bool(enabledValue)
      else {
        throw BiuError.validation("Invalid header in \(url.lastPathComponent)")
      }
      return HeaderField(
        id: id, name: name, value: value, enabled: enabled)
    }
    let authTable = reader.table("auth")
    guard let authKind = authTable["kind"], let authEnabledValue = authTable["enabled"],
      let authEnabled = Bool(authEnabledValue)
    else {
      throw BiuError.validation("Request must contain a valid auth table")
    }
    let auth = AuthDefinition(
      kind: authKind,
      token: authTable["token"],
      username: authTable["username"],
      password: authTable["password"],
      key: authTable["key"],
      value: authTable["value"],
      location: authTable["location"],
      enabled: authEnabled
    )
    try auth.validate()
    let assertions = try reader.arrayTables("assertions").map { table -> Assertion in
      guard let rawID = table["id"], let id = UUID(uuidString: rawID),
        let target = table["target"], let op = table["operator"], let value = table["value"]
      else {
        throw BiuError.validation("Invalid assertion in \(url.lastPathComponent)")
      }
      return Assertion(
        id: id, target: target, path: table["path"], operatorName: op, value: value)
    }
    let queryParameters = try reader.arrayTables("query_parameters").map {
      table -> QueryParameter in
      guard let rawID = table["id"], let id = UUID(uuidString: rawID),
        let name = table["name"], let value = table["value"],
        let enabledValue = table["enabled"], let enabled = Bool(enabledValue)
      else {
        throw BiuError.validation("Invalid query parameter in \(url.lastPathComponent)")
      }
      return QueryParameter(
        id: id, name: name, value: value, enabled: enabled, description: table["description"])
    }
    let body: RequestBody
    if let bodyKind = reader.string("body_kind") {
      switch bodyKind {
      case "json":
        guard let value = reader.string("body_value") else {
          throw BiuError.validation("JSON body must contain body_value")
        }
        body = .json(value)
      case "form":
        let fields = try reader.arrayTables("body.fields").map { table -> FormField in
          guard let rawID = table["id"], let id = UUID(uuidString: rawID),
            let name = table["name"], let value = table["value"],
            let enabledValue = table["enabled"], let enabled = Bool(enabledValue)
          else {
            throw BiuError.validation("Invalid form field in \(url.lastPathComponent)")
          }
          return FormField(id: id, name: name, value: value, enabled: enabled)
        }
        body = .form(fields)
      case "multipart":
        let parts = try reader.arrayTables("body.parts").map { table -> MultipartPart in
          guard let rawID = table["id"], let id = UUID(uuidString: rawID),
            let name = table["name"], let enabledValue = table["enabled"],
            let enabled = Bool(enabledValue)
          else {
            throw BiuError.validation("Invalid multipart part in \(url.lastPathComponent)")
          }
          return MultipartPart(
            id: id, name: name, value: table["value"], filePath: table["file_path"],
            contentType: table["content_type"], valueKind: table["value_kind"], enabled: enabled)
        }
        body = .multipart(parts)
      default:
        throw BiuError.unsupported(
          "Unsupported request body kind '\(bodyKind)' in \(url.lastPathComponent)")
      }
    } else {
      body = .none
    }
    let grpc: GRPCRequestConfiguration?
    if requestProtocol == .grpc {
      guard headers.isEmpty else {
        throw BiuError.validation("gRPC requests use metadata instead of HTTP headers")
      }
      let grpcTable = reader.table("grpc")
      guard let endpoint = grpcTable["endpoint"],
        let schemaKindRaw = grpcTable["schema_kind"],
        let schemaKind = GRPCSchemaKind(rawValue: schemaKindRaw),
        let requestJSON = grpcTable["request_json"]
      else {
        throw BiuError.validation("gRPC request must contain a valid grpc table")
      }
      let metadata = try reader.arrayTables("grpc.metadata").map {
        table -> GRPCMetadataField in
        guard let rawID = table["id"], let id = UUID(uuidString: rawID),
          let name = table["name"], let value = table["value"],
          let enabledValue = table["enabled"], let enabled = Bool(enabledValue)
        else {
          throw BiuError.validation("Invalid gRPC metadata in \(url.lastPathComponent)")
        }
        guard let isBinaryValue = table["is_binary"], let isBinary = Bool(isBinaryValue) else {
          throw BiuError.validation("Invalid gRPC metadata binary flag")
        }
        return GRPCMetadataField(
          id: id, name: name, value: value, enabled: enabled, isBinary: isBinary)
      }
      let deadlineMilliseconds: Int?
      if let deadlineValue = grpcTable["deadline_ms"] {
        guard let deadline = Int(deadlineValue) else {
          throw BiuError.validation("Invalid gRPC deadline")
        }
        deadlineMilliseconds = deadline
      } else {
        deadlineMilliseconds = nil
      }
      let callType: GRPCCallType?
      if let callTypeValue = grpcTable["call_type"] {
        guard let parsed = GRPCCallType(rawValue: callTypeValue) else {
          throw BiuError.unsupported("Unsupported gRPC call type '\(callTypeValue)'")
        }
        callType = parsed
      } else {
        callType = nil
      }
      let tls: GRPCTLSConfiguration?
      let tlsTable = reader.table("grpc.tls")
      if tlsTable.isEmpty {
        tls = nil
      } else {
        guard let caCertificatePath = tlsTable["ca_certificate_path"] else {
          throw BiuError.validation("gRPC TLS configuration must contain a CA certificate path")
        }
        tls = GRPCTLSConfiguration(caCertificatePath: caCertificatePath)
      }
      grpc = GRPCRequestConfiguration(
        endpoint: endpoint,
        schemaKind: schemaKind,
        protoFiles: reader.tableStringArray("grpc", "proto_files"),
        importPaths: reader.tableStringArray("grpc", "import_paths"),
        service: grpcTable["service"],
        method: grpcTable["method"],
        requestJSON: requestJSON,
        deadlineMilliseconds: deadlineMilliseconds,
        metadata: metadata,
        callType: callType,
        schemaFingerprint: grpcTable["schema_fingerprint"],
        tls: tls)
    } else {
      grpc = nil
    }
    let graphql: GraphQLRequestConfiguration?
    if requestProtocol == .graphql {
      guard method == .post else {
        throw BiuError.validation("GraphQL requests must use POST")
      }
      guard case .none = body else {
        throw BiuError.validation("GraphQL requests cannot contain a generic HTTP body")
      }
      let graphqlTable = reader.table("graphql")
      guard let query = graphqlTable["query"] else {
        throw BiuError.validation("GraphQL request must contain a valid graphql table")
      }
      let configuration = GraphQLRequestConfiguration(
        query: query,
        variablesJSON: graphqlTable["variables_json"] ?? "{}",
        operationName: graphqlTable["operation_name"],
        schema: try Self.graphQLSchemaConfiguration(from: graphqlTable),
        subscriptionURL: graphqlTable["subscription_url"],
        connectionInitPayloadJSON: graphqlTable["connection_init_payload_json"])
      try configuration.validate()
      graphql = configuration
    } else {
      graphql = nil
    }
    let mqtt: MQTTRequestConfiguration?
    if requestProtocol == .mqtt {
      guard headers.isEmpty else {
        throw BiuError.validation("MQTT requests do not use HTTP headers")
      }
      let mqttTable = reader.table("mqtt")
      guard let protocolVersionRaw = mqttTable["protocol_version"],
        let protocolVersion = MQTTProtocolVersion(rawValue: protocolVersionRaw),
        let clientID = mqttTable["client_id"],
        let keepAliveRaw = mqttTable["keep_alive_seconds"], let keepAlive = Int(keepAliveRaw),
        let cleanSessionRaw = mqttTable["clean_session"],
        let cleanSession = Bool(cleanSessionRaw)
      else {
        throw BiuError.validation("MQTT request must contain a valid mqtt table")
      }
      let sessionExpirySeconds: UInt32?
      if let rawSessionExpiry = mqttTable["session_expiry_seconds"] {
        guard let value = Int(rawSessionExpiry), value >= 0,
          let expiry = UInt32(exactly: value)
        else {
          throw BiuError.validation("Invalid MQTT session expiry")
        }
        sessionExpirySeconds = expiry
      } else {
        sessionExpirySeconds = nil
      }
      let subscriptions = try reader.arrayTables("mqtt.subscriptions").map {
        table -> MQTTSubscription in
        guard let rawID = table["id"], let id = UUID(uuidString: rawID),
          let topicFilter = table["topic_filter"], let qosRaw = table["qos"],
          let qosValue = Int(qosRaw), let qos = MQTTQoSLevel(rawValue: qosValue),
          let enabledRaw = table["enabled"], let enabled = Bool(enabledRaw)
        else {
          throw BiuError.validation("Invalid MQTT subscription in \(url.lastPathComponent)")
        }
        return MQTTSubscription(id: id, topicFilter: topicFilter, qos: qos, enabled: enabled)
      }
      let publishTable = reader.table("mqtt.publish")
      let publish: MQTTPublishConfiguration?
      if publishTable.isEmpty {
        publish = nil
      } else {
        guard let topic = publishTable["topic"], let payload = publishTable["payload"],
          let encodingRaw = publishTable["payload_encoding"],
          let payloadEncoding = MQTTPayloadEncoding(rawValue: encodingRaw),
          let qosRaw = publishTable["qos"], let qosValue = Int(qosRaw),
          let qos = MQTTQoSLevel(rawValue: qosValue),
          let retainRaw = publishTable["retain"], let retain = Bool(retainRaw)
        else {
          throw BiuError.validation("Invalid MQTT publish configuration")
        }
        publish = MQTTPublishConfiguration(
          topic: topic, payload: payload, payloadEncoding: payloadEncoding, qos: qos,
          retain: retain)
      }
      let willTable = reader.table("mqtt.will")
      let will: MQTTWillConfiguration?
      if willTable.isEmpty {
        will = nil
      } else {
        guard let topic = willTable["topic"], let payload = willTable["payload"],
          let encodingRaw = willTable["payload_encoding"],
          let payloadEncoding = MQTTPayloadEncoding(rawValue: encodingRaw),
          let retainRaw = willTable["retain"], let retain = Bool(retainRaw)
        else {
          throw BiuError.validation("Invalid MQTT Last Will configuration")
        }
        will = MQTTWillConfiguration(
          topic: topic, payload: payload, payloadEncoding: payloadEncoding, retain: retain)
      }
      let tlsTable = reader.table("mqtt.tls")
      let tls: MQTTTLSConfiguration?
      if tlsTable.isEmpty {
        tls = nil
      } else {
        tls = MQTTTLSConfiguration(
          serverName: tlsTable["server_name"], caCertificate: tlsTable["ca_certificate"],
          clientIdentity: tlsTable["client_identity"],
          clientIdentityPassword: tlsTable["client_identity_password"])
      }
      let reconnectTable = reader.table("mqtt.reconnect")
      let reconnect: MQTTReconnectConfiguration?
      if reconnectTable.isEmpty {
        reconnect = nil
      } else {
        guard let maximumAttempts = reconnectTable["maximum_attempts"].flatMap(Int.init),
          let initialDelaySeconds = reconnectTable["initial_delay_seconds"].flatMap(Int.init),
          let maximumDelaySeconds = reconnectTable["maximum_delay_seconds"].flatMap(Int.init),
          let queuePublishesWhileReconnecting = reconnectTable[
            "queue_publishes_while_reconnecting"
          ].flatMap(Bool.init),
          let maximumQueuedPublishes = reconnectTable["maximum_queued_publishes"].flatMap(Int.init)
        else {
          throw BiuError.validation("Invalid MQTT reconnect configuration")
        }
        reconnect = MQTTReconnectConfiguration(
          maximumAttempts: maximumAttempts,
          initialDelaySeconds: initialDelaySeconds,
          maximumDelaySeconds: maximumDelaySeconds,
          queuePublishesWhileReconnecting: queuePublishesWhileReconnecting,
          maximumQueuedPublishes: maximumQueuedPublishes)
      }
      let configuration = MQTTRequestConfiguration(
        protocolVersion: protocolVersion, clientID: clientID, keepAliveSeconds: keepAlive,
        cleanSession: cleanSession, sessionExpirySeconds: sessionExpirySeconds,
        username: mqttTable["username"], password: mqttTable["password"],
        subscriptions: subscriptions, publish: publish, will: will, tls: tls, reconnect: reconnect)
      mqtt = configuration
    } else {
      mqtt = nil
    }
    return RequestDocument(
      id: requestID, name: name,
      protocolName: requestProtocol.rawValue, method: method, url: urlString,
      queryParameters: queryParameters, headers: headers, auth: auth, body: body,
      variables: reader.table("variables"),
      assertions: assertions,
      webSocketSubprotocols: reader.stringArray("websocket_subprotocols"), grpc: grpc, mqtt: mqtt,
      graphql: graphql
    )
  }

  public func writeManifest(_ manifest: WorkspaceManifest, to root: URL) throws {
    let lines = [
      "schema_version = \(manifest.schemaVersion)",
      "id = \"\(manifest.id.uuidString.lowercased())\"",
      "name = \"\(escape(manifest.name))\"",
      "default_environment = \"\(escape(manifest.defaultEnvironment ?? ""))\"",
      "collection_order = [\(manifest.collectionOrder.map { "\"\(escape($0))\"" }.joined(separator: ", "))]",
      "request_order = [\(manifest.requestOrder.map { "\"\(escape($0))\"" }.joined(separator: ", "))]",
      "",
    ]
    try atomicWrite(
      lines.joined(separator: "\n"), to: root.appendingPathComponent("workspace.toml"))
  }

  public func writeRequest(_ request: RequestDocument, to url: URL) throws {
    try atomicWrite(renderRequest(request), to: url)
  }

  public func renderRequest(_ request: RequestDocument, redacted: Bool = false) -> String {
    let request = redacted ? redactedRequest(request) : request
    var lines = [
      "id = \"\(request.id.uuidString.lowercased())\"",
      "name = \"\(escape(request.name))\"",
      "protocol = \"\(escape(request.protocolName))\"",
      "method = \"\(request.method.rawValue)\"",
      "url = \"\(escape(request.url))\"",
      "",
    ]
    if !request.webSocketSubprotocols.isEmpty {
      let protocols = request.webSocketSubprotocols.map { "\"\(escape($0))\"" }
        .joined(separator: ", ")
      lines.insert("websocket_subprotocols = [\(protocols)]", at: lines.count - 1)
    }
    if request.requestProtocol == .grpc, let grpc = request.grpc {
      lines += [
        "[grpc]",
        "endpoint = \"\(escape(grpc.endpoint))\"",
        "schema_kind = \"\(grpc.schemaKind.rawValue)\"",
      ]
      if !grpc.protoFiles.isEmpty {
        let protoFiles = grpc.protoFiles.map { "\"\(escape($0))\"" }.joined(separator: ", ")
        lines.append("proto_files = [\(protoFiles)]")
      }
      if !grpc.importPaths.isEmpty {
        let importPaths = grpc.importPaths.map { "\"\(escape($0))\"" }.joined(separator: ", ")
        lines.append("import_paths = [\(importPaths)]")
      }
      if let service = grpc.service { lines.append("service = \"\(escape(service))\"") }
      if let method = grpc.method { lines.append("method = \"\(escape(method))\"") }
      lines.append("request_json = \"\(escape(grpc.requestJSON))\"")
      if let deadlineMilliseconds = grpc.deadlineMilliseconds {
        lines.append("deadline_ms = \(deadlineMilliseconds)")
      }
      if let callType = grpc.callType { lines.append("call_type = \"\(callType.rawValue)\"") }
      if let fingerprint = grpc.schemaFingerprint {
        lines.append("schema_fingerprint = \"\(escape(fingerprint))\"")
      }
      if let tls = grpc.tls, let caCertificatePath = tls.caCertificatePath {
        lines += [
          "",
          "[grpc.tls]",
          "ca_certificate_path = \"\(escape(caCertificatePath))\"",
        ]
      }
      lines.append("")
      for metadata in grpc.metadata {
        lines += [
          "[[grpc.metadata]]", "id = \"\(metadata.id.uuidString.lowercased())\"",
          "name = \"\(escape(metadata.name))\"", "value = \"\(escape(metadata.value))\"",
          "enabled = \(metadata.enabled)", "is_binary = \(metadata.isBinary)",
        ]
        lines.append("")
      }
    }
    if request.requestProtocol == .mqtt, let mqtt = request.mqtt {
      lines += [
        "[mqtt]",
        "protocol_version = \"\(mqtt.protocolVersion.rawValue)\"",
        "client_id = \"\(escape(mqtt.clientID))\"",
        "keep_alive_seconds = \(mqtt.keepAliveSeconds)",
        "clean_session = \(mqtt.cleanSession)",
      ]
      if let sessionExpirySeconds = mqtt.sessionExpirySeconds {
        lines.append("session_expiry_seconds = \(sessionExpirySeconds)")
      }
      if let username = mqtt.username { lines.append("username = \"\(escape(username))\"") }
      if let password = mqtt.password { lines.append("password = \"\(escape(password))\"") }
      lines.append("")
      if let tls = mqtt.tls {
        lines.append("[mqtt.tls]")
        if let serverName = tls.serverName {
          lines.append("server_name = \"\(escape(serverName))\"")
        }
        if let caCertificate = tls.caCertificate {
          lines.append("ca_certificate = \"\(escape(caCertificate))\"")
        }
        if let clientIdentity = tls.clientIdentity {
          lines.append("client_identity = \"\(escape(clientIdentity))\"")
        }
        if let clientIdentityPassword = tls.clientIdentityPassword {
          lines.append("client_identity_password = \"\(escape(clientIdentityPassword))\"")
        }
        lines.append("")
      }
      if let reconnect = mqtt.reconnect {
        lines.append("[mqtt.reconnect]")
        lines.append("maximum_attempts = \(reconnect.maximumAttempts)")
        lines.append("initial_delay_seconds = \(reconnect.initialDelaySeconds)")
        lines.append("maximum_delay_seconds = \(reconnect.maximumDelaySeconds)")
        lines.append(
          "queue_publishes_while_reconnecting = \(reconnect.queuePublishesWhileReconnecting)")
        lines.append("maximum_queued_publishes = \(reconnect.maximumQueuedPublishes)")
        lines.append("")
      }
      if let will = mqtt.will {
        lines += [
          "[mqtt.will]", "topic = \"\(escape(will.topic))\"",
          "payload = \"\(escape(will.payload))\"",
          "payload_encoding = \"\(will.payloadEncoding.rawValue)\"",
          "retain = \(will.retain)", "",
        ]
      }
      for subscription in mqtt.subscriptions {
        lines += [
          "[[mqtt.subscriptions]]", "id = \"\(subscription.id.uuidString.lowercased())\"",
          "topic_filter = \"\(escape(subscription.topicFilter))\"",
          "qos = \(subscription.qos.rawValue)", "enabled = \(subscription.enabled)", "",
        ]
      }
      if let publish = mqtt.publish {
        lines += [
          "[mqtt.publish]", "topic = \"\(escape(publish.topic))\"",
          "payload = \"\(escape(publish.payload))\"",
          "payload_encoding = \"\(publish.payloadEncoding.rawValue)\"",
          "qos = \(publish.qos.rawValue)", "retain = \(publish.retain)", "",
        ]
      }
    }
    if request.requestProtocol == .graphql, let graphql = request.graphql {
      lines += [
        "[graphql]",
        "query = \"\(escape(graphql.query))\"",
        "variables_json = \"\(escape(graphql.variablesJSON))\"",
      ]
      if let operationName = graphql.operationName, !operationName.isEmpty {
        lines.append("operation_name = \"\(escape(operationName))\"")
      }
      if let schema = graphql.schema {
        lines.append("schema_kind = \"\(schema.kind.rawValue)\"")
        if let path = schema.path, !path.isEmpty {
          lines.append("schema_path = \"\(escape(path))\"")
        }
        if let fingerprint = schema.fingerprint, !fingerprint.isEmpty {
          lines.append("schema_fingerprint = \"\(escape(fingerprint))\"")
        }
      }
      if let subscriptionURL = graphql.subscriptionURL, !subscriptionURL.isEmpty {
        lines.append("subscription_url = \"\(escape(subscriptionURL))\"")
      }
      if let payload = graphql.connectionInitPayloadJSON, !payload.isEmpty {
        lines.append("connection_init_payload_json = \"\(escape(payload))\"")
      }
      lines.append("")
    }
    for parameter in request.queryParameters {
      lines += [
        "[[query_parameters]]", "id = \"\(parameter.id.uuidString.lowercased())\"",
        "name = \"\(escape(parameter.name))\"", "value = \"\(escape(parameter.value))\"",
        "enabled = \(parameter.enabled)",
      ]
      if let description = parameter.description {
        lines.append("description = \"\(escape(description))\"")
      }
      lines.append("")
    }
    switch request.body {
    case .none: break
    case .json(let value):
      lines += ["body_kind = \"json\"", "body_value = \"\(escape(value))\"", ""]
    case .form(let fields):
      lines += ["body_kind = \"form\"", ""]
      for field in fields {
        lines += [
          "[[body.fields]]", "id = \"\(field.id.uuidString.lowercased())\"",
          "name = \"\(escape(field.name))\"", "value = \"\(escape(field.value))\"",
          "enabled = \(field.enabled)", "",
        ]
      }
    case .multipart(let parts):
      lines += ["body_kind = \"multipart\"", ""]
      for part in parts {
        lines += [
          "[[body.parts]]", "id = \"\(part.id.uuidString.lowercased())\"",
          "name = \"\(escape(part.name))\"", "enabled = \(part.enabled)",
        ]
        if let value = part.value { lines.append("value = \"\(escape(value))\"") }
        if let filePath = part.filePath {
          lines.append("file_path = \"\(escape(filePath))\"")
        }
        if let contentType = part.contentType {
          lines.append("content_type = \"\(escape(contentType))\"")
        }
        if let valueKind = part.valueKind {
          lines.append("value_kind = \"\(escape(valueKind))\"")
        }
        lines.append("")
      }
    }
    if !request.variables.isEmpty {
      lines.append("[variables]")
      for (key, value) in request.variables.sorted(by: { $0.key < $1.key }) {
        lines.append("\(tomlKey(key)) = \"\(escape(value))\"")
      }
      lines.append("")
    }
    for header in request.headers {
      lines += [
        "[[headers]]", "id = \"\(header.id.uuidString.lowercased())\"",
        "name = \"\(escape(header.name))\"", "value = \"\(escape(header.value))\"",
        "enabled = \(header.enabled)", "",
      ]
    }
    lines += [
      "[auth]", "kind = \"\(escape(request.auth.kind))\"", "enabled = \(request.auth.enabled)",
    ]
    if let token = request.auth.token { lines.append("token = \"\(escape(token))\"") }
    if let username = request.auth.username { lines.append("username = \"\(escape(username))\"") }
    if let password = request.auth.password { lines.append("password = \"\(escape(password))\"") }
    if let key = request.auth.key { lines.append("key = \"\(escape(key))\"") }
    if let value = request.auth.value { lines.append("value = \"\(escape(value))\"") }
    if let location = request.auth.location { lines.append("location = \"\(escape(location))\"") }
    lines.append("")
    for assertion in request.assertions {
      lines += [
        "[[assertions]]", "target = \"\(escape(assertion.target))\"",
        "operator = \"\(escape(assertion.operatorName))\"",
        "value = \"\(escape(assertion.value))\"",
        "id = \"\(assertion.id.uuidString)\"",
      ]
      if let path = assertion.path {
        lines.insert("path = \"\(escape(path))\"", at: lines.count - 1)
      }
      lines.append("")
    }
    return lines.joined(separator: "\n")
  }

  private func redactedRequest(_ request: RequestDocument) -> RequestDocument {
    var redacted = request
    redacted.url = Redactor().redactURL(request.url)
    redacted.queryParameters = request.queryParameters.map { parameter in
      var parameter = parameter
      if Self.isSensitiveFieldName(parameter.name) { parameter.value = "<redacted>" }
      return parameter
    }
    redacted.headers = request.headers.map { header in
      var header = header
      if Self.isSensitiveFieldName(header.name) { header.value = "<redacted>" }
      return header
    }
    redacted.auth.token = redacted.auth.token.map { _ in "<redacted>" }
    redacted.auth.username = redacted.auth.username.map { _ in "<redacted>" }
    redacted.auth.password = redacted.auth.password.map { _ in "<redacted>" }
    redacted.auth.value = redacted.auth.value.map { _ in "<redacted>" }
    redacted.body = redactedBody(request.body)
    redacted.variables = request.variables.mapValues { _ in "<redacted>" }
    redacted.assertions = request.assertions.map { assertion in
      var assertion = assertion
      assertion.value = "<redacted>"
      return assertion
    }
    redacted.webSocketSubprotocols = request.webSocketSubprotocols.map { _ in "<redacted>" }
    redacted.grpc = request.grpc.map { grpc in
      var grpc = grpc
      grpc.endpoint = Redactor().redactURL(grpc.endpoint)
      grpc.requestJSON = "<redacted>"
      grpc.metadata = grpc.metadata.map { metadata in
        var metadata = metadata
        if metadata.isBinary || Self.isSensitiveFieldName(metadata.name) {
          metadata.value = "<redacted>"
        }
        return metadata
      }
      grpc.tls = grpc.tls.map { tls in
        var tls = tls
        tls.caCertificatePath = tls.caCertificatePath.map {
          Redactor().redact($0)
        }
        return tls
      }
      return grpc
    }
    redacted.mqtt = request.mqtt.map { mqtt in
      var mqtt = mqtt
      mqtt.clientID = Redactor().redact(mqtt.clientID)
      mqtt.username = mqtt.username.map { _ in "<redacted>" }
      mqtt.password = mqtt.password.map { _ in "<redacted>" }
      mqtt.subscriptions = mqtt.subscriptions.map { subscription in
        var subscription = subscription
        subscription.topicFilter = Redactor().redact(subscription.topicFilter)
        return subscription
      }
      mqtt.publish = mqtt.publish.map { publish in
        var publish = publish
        publish.topic = Redactor().redact(publish.topic)
        publish.payload = "<redacted>"
        return publish
      }
      mqtt.will = mqtt.will.map { will in
        var will = will
        will.topic = Redactor().redact(will.topic)
        will.payload = "<redacted>"
        return will
      }
      mqtt.tls = mqtt.tls.map { tls in
        var tls = tls
        tls.serverName = tls.serverName.map { Redactor().redact($0) }
        tls.caCertificate = tls.caCertificate.map { _ in "<redacted>" }
        tls.clientIdentity = tls.clientIdentity.map { _ in "<redacted>" }
        tls.clientIdentityPassword = tls.clientIdentityPassword.map { _ in "<redacted>" }
        return tls
      }
      return mqtt
    }
    redacted.graphql = request.graphql.map { graphql in
      var graphql = graphql
      graphql.query = Redactor().redact(graphql.query)
      graphql.variablesJSON = "<redacted>"
      graphql.operationName = graphql.operationName.map { Redactor().redact($0) }
      graphql.schema = graphql.schema.map { schema in
        var schema = schema
        schema.path = schema.path.map { Redactor().redact($0) }
        return schema
      }
      graphql.subscriptionURL = graphql.subscriptionURL.map { Redactor().redactURL($0) }
      graphql.connectionInitPayloadJSON = graphql.connectionInitPayloadJSON.map { _ in "<redacted>"
      }
      return graphql
    }
    return redacted
  }

  private static func graphQLSchemaConfiguration(from table: [String: String]) throws
    -> GraphQLSchemaConfiguration?
  {
    let hasSchemaConfiguration =
      table["schema_kind"] != nil || table["schema_path"] != nil
      || table["schema_fingerprint"] != nil
    guard hasSchemaConfiguration else { return nil }
    guard let rawKind = table["schema_kind"] else {
      throw BiuError.validation("GraphQL schema configuration must contain schema_kind")
    }
    guard let kind = GraphQLSchemaKind(rawValue: rawKind) else {
      throw BiuError.unsupported("Unsupported GraphQL schema kind '\(rawKind)'")
    }
    let configuration = GraphQLSchemaConfiguration(
      kind: kind, path: table["schema_path"], fingerprint: table["schema_fingerprint"])
    try configuration.validate()
    return configuration
  }

  private func redactedBody(_ body: RequestBody) -> RequestBody {
    switch body {
    case .none:
      return .none
    case .json:
      return .json("<redacted>")
    case .form(let fields):
      return .form(
        fields.map { field in
          var field = field
          if Self.isSensitiveFieldName(field.name) { field.value = "<redacted>" }
          return field
        })
    case .multipart(let parts):
      return .multipart(
        parts.map { part in
          var part = part
          if Self.isSensitiveFieldName(part.name) { part.value = "<redacted>" }
          return part
        })
    }
  }

  private static func isSensitiveFieldName(_ name: String) -> Bool {
    if Redactor.isSensitiveHeader(name) { return true }
    let normalized = name.lowercased()
    return [
      "token", "key", "password", "secret", "api_key", "access_token", "refresh_token",
    ].contains(normalized)
      || normalized.contains("password")
  }

  public func writeRecoveryCopy(content: String, for url: URL) throws -> URL {
    let recoveryURL = url.deletingLastPathComponent().appendingPathComponent(
      ".\(url.lastPathComponent).recovery-\(Int(Date().timeIntervalSince1970)).toml")
    try FileManager.default.createDirectory(
      at: recoveryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(content.utf8).write(to: recoveryURL, options: .atomic)
    return recoveryURL
  }

  private func atomicWrite(_ text: String, to url: URL) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let temporary = url.deletingLastPathComponent().appendingPathComponent(
      ".\(url.lastPathComponent).\(UUID().uuidString).tmp")
    defer { try? FileManager.default.removeItem(at: temporary) }
    try Data(text.utf8).write(to: temporary, options: .atomic)
    _ = try FileManager.default.replaceItemAt(
      url, withItemAt: temporary, backupItemName: nil, options: .usingNewMetadataOnly)
  }

  private func escape(_ value: String) -> String {
    value.replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
      .replacingOccurrences(of: "\n", with: "\\n")
      .replacingOccurrences(of: "\r", with: "\\r")
      .replacingOccurrences(of: "\t", with: "\\t")
  }

  private func tomlKey(_ value: String) -> String {
    let isBareKey =
      !value.isEmpty
      && value.unicodeScalars.allSatisfy { scalar in
        switch scalar.value {
        case 48...57, 65...90, 97...122, 45, 95: return true
        default: return false
        }
      }
    return isBareKey ? value : "\"\(escape(value))\""
  }

  private static func slug(_ value: String) -> String {
    let mapped = value.lowercased().map { character in
      character.isLetter || character.isNumber ? String(character) : "-"
    }.joined()
    let collapsed = mapped.split(separator: "-").joined(separator: "-")
    return collapsed.isEmpty ? "new-request" : collapsed
  }

  private func validateEnvironmentName(_ name: String) throws {
    guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), name != ".", name != ".."
    else {
      throw BiuError.validation("Environment name is invalid")
    }
  }
}
