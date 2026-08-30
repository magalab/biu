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
    guard FileManager.default.fileExists(atPath: root.appendingPathComponent("workspace.toml").path)
    else {
      throw BiuError.storage("Missing workspace.toml at \(root.path)")
    }
    let collectionURL =
      collection ?? root.appendingPathComponent("collections/default", isDirectory: true)
    try FileManager.default.createDirectory(at: collectionURL, withIntermediateDirectories: true)
    let baseName = Self.slug(name)
    var index = 1
    var destination = collectionURL.appendingPathComponent("\(baseName).toml")
    while FileManager.default.fileExists(atPath: destination.path) {
      index += 1
      destination = collectionURL.appendingPathComponent("\(baseName)-\(index).toml")
    }
    let requestURL: String
    switch requestProtocol {
    case .websocket where url == "https://example.com":
      requestURL = "wss://example.com"
    case .grpc where url == "https://example.com":
      requestURL = "http://localhost:50051"
    default:
      requestURL = url
    }
    let grpc =
      requestProtocol == .grpc
      ? GRPCRequestConfiguration(endpoint: requestURL)
      : nil
    try writeRequest(
      RequestDocument(
        name: name, protocolName: requestProtocol.rawValue, url: requestURL,
        headers: [HeaderField(name: "User-Agent", value: defaultUserAgent)], grpc: grpc),
      to: destination)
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
    guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains("\\") else {
      throw BiuError.validation("Collection name is invalid")
    }
    let collections = root.appendingPathComponent("collections", isDirectory: true)
      .standardizedFileURL
    try FileManager.default.createDirectory(at: collections, withIntermediateDirectories: true)
    let parentURL = (parent ?? collections).standardizedFileURL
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
    guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains("\\") else {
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
    let source = url.standardizedFileURL
    let targetParent = parent.standardizedFileURL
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
      throw BiuError.storage("Collection does not exist at (url.path)")
    }
    try FileManager.default.removeItem(at: url)
  }

  private func collectionRoot(containing url: URL) -> URL? {
    let standardized = url.standardizedFileURL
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
    guard let name = reader.string("name") else {
      throw BiuError.validation("workspace.toml is missing name")
    }
    return WorkspaceManifest(
      schemaVersion: reader.int("schema_version") ?? 1,
      id: reader.uuid("id") ?? BiuID.uuidv7(),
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
    let protocolName = (reader.string("protocol") ?? "http").lowercased()
    guard RequestProtocol(rawValue: protocolName) != nil else {
      throw BiuError.unsupported(
        "Unsupported request protocol '\(protocolName)' in \(url.lastPathComponent)")
    }
    let method = HTTPMethod(rawValue: reader.string("method") ?? "GET") ?? .get
    let headers = reader.arrayTables("headers").compactMap { table -> HeaderField? in
      guard let name = table["name"], let value = table["value"] else { return nil }
      return HeaderField(
        id: table["id"].flatMap(UUID.init(uuidString:)) ?? BiuID.uuidv7(), name: name,
        value: value, enabled: table["enabled"].flatMap(Bool.init) ?? true)
    }
    let authTable = reader.table("auth")
    let auth = AuthDefinition(
      kind: authTable["kind"] ?? "none",
      token: authTable["token"],
      username: authTable["username"],
      password: authTable["password"],
      key: authTable["key"],
      value: authTable["value"],
      location: authTable["location"],
      enabled: authTable["enabled"].flatMap(Bool.init) ?? true
    )
    let assertions = reader.arrayTables("assertions").compactMap { table -> Assertion? in
      guard let target = table["target"], let op = table["operator"], let value = table["value"]
      else { return nil }
      return Assertion(
        id: table["id"].flatMap(UUID.init(uuidString:)) ?? BiuID.uuidv7(), target: target,
        path: table["path"], operatorName: op, value: value)
    }
    let queryParameters = reader.arrayTables("query_parameters").compactMap {
      table -> QueryParameter? in
      guard let name = table["name"] else { return nil }
      return QueryParameter(
        id: table["id"].flatMap(UUID.init(uuidString:)) ?? BiuID.uuidv7(), name: name,
        value: table["value"] ?? "", enabled: table["enabled"].flatMap(Bool.init) ?? true,
        description: table["description"])
    }
    let body: RequestBody
    switch reader.string("body_kind") {
    case "json": body = .json(reader.string("body_value") ?? "")
    case "text":
      body = .text(
        reader.string("body_value") ?? "", contentType: reader.string("body_content_type"))
    case "form":
      let fields = reader.arrayTables("body.fields").compactMap { table -> FormField? in
        guard let name = table["name"] else { return nil }
        return FormField(
          id: table["id"].flatMap(UUID.init(uuidString:)) ?? BiuID.uuidv7(), name: name,
          value: table["value"] ?? "", enabled: table["enabled"].flatMap(Bool.init) ?? true)
      }
      if fields.isEmpty {
        let legacy = reader.table("body").filter { $0.key != "kind" }
        body = .form(
          legacy.map { FormField(name: $0.key, value: $0.value) }.sorted { $0.name < $1.name })
      } else {
        body = .form(fields)
      }
    case "multipart":
      let parts = reader.arrayTables("body.parts").compactMap { table -> MultipartPart? in
        guard let name = table["name"] else { return nil }
        return MultipartPart(
          id: table["id"].flatMap(UUID.init(uuidString:)) ?? BiuID.uuidv7(), name: name,
          value: table["value"], filePath: table["file_path"],
          contentType: table["content_type"], valueKind: table["value_kind"],
          enabled: table["enabled"].flatMap(Bool.init) ?? true)
      }
      body = .multipart(parts)
    default: body = .none
    }
    let grpc: GRPCRequestConfiguration?
    if protocolName == RequestProtocol.grpc.rawValue {
      let grpcTable = reader.table("grpc")
      let metadata = reader.arrayTables("grpc.metadata").compactMap { table -> GRPCMetadataField? in
        guard let name = table["name"] else { return nil }
        return GRPCMetadataField(
          id: table["id"].flatMap(UUID.init(uuidString:)) ?? BiuID.uuidv7(),
          name: name,
          value: table["value"] ?? "",
          enabled: table["enabled"].flatMap(Bool.init) ?? true,
          isBinary: table["is_binary"].flatMap(Bool.init) ?? name.hasSuffix("-bin"))
      }
      grpc = GRPCRequestConfiguration(
        endpoint: grpcTable["endpoint"] ?? urlString,
        schemaKind: grpcTable["schema_kind"].flatMap(GRPCSchemaKind.init(rawValue:)) ?? .localProto,
        protoFiles: reader.tableStringArray("grpc", "proto_files"),
        importPaths: reader.tableStringArray("grpc", "import_paths"),
        descriptorSetPath: grpcTable["descriptor_set_path"],
        service: grpcTable["service"],
        method: grpcTable["method"],
        requestJSON: grpcTable["request_json"] ?? "{}",
        deadlineMilliseconds: grpcTable["deadline_ms"].flatMap(Int.init) ?? 10_000,
        metadata: metadata,
        callType: grpcTable["call_type"].flatMap(GRPCCallType.init(rawValue:)),
        schemaFingerprint: grpcTable["schema_fingerprint"])
    } else {
      grpc = nil
    }
    return RequestDocument(
      id: reader.uuid("id") ?? BiuID.uuidv7(), name: name,
      protocolName: protocolName, method: method, url: urlString,
      queryParameters: queryParameters, headers: headers, auth: auth, body: body,
      variables: reader.table("variables"),
      assertions: assertions,
      webSocketSubprotocols: reader.stringArray("websocket_subprotocols"), grpc: grpc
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
      if let descriptorSetPath = grpc.descriptorSetPath {
        lines.append("descriptor_set_path = \"\(escape(descriptorSetPath))\"")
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
      lines.append("")
      for metadata in grpc.metadata {
        lines += [
          "[[grpc.metadata]]", "id = \"\(metadata.id.uuidString.lowercased())\"",
          "name = \"\(escape(metadata.name))\"", "value = \"\(escape(metadata.value))\"",
          "enabled = \(metadata.enabled)",
        ]
        if metadata.isBinary { lines.append("is_binary = true") }
        lines.append("")
      }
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
    case .text(let value, let contentType):
      lines += ["body_kind = \"text\"", "body_value = \"\(escape(value))\""]
      if let contentType { lines.append("body_content_type = \"\(escape(contentType))\"") }
      lines.append("")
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
      return grpc
    }
    return redacted
  }

  private func redactedBody(_ body: RequestBody) -> RequestBody {
    switch body {
    case .none:
      return .none
    case .json:
      return .json("<redacted>")
    case .text(_, let contentType):
      return .text("<redacted>", contentType: contentType)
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
    let normalized = name.lowercased()
    return [
      "authorization", "cookie", "set-cookie", "proxy-authorization", "x-api-key", "api-key",
      "token", "key", "password", "secret", "api_key", "access_token", "refresh_token",
    ].contains(normalized)
      || normalized.contains("password") || normalized.hasPrefix("x-secret-")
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
    try text.data(using: .utf8)!.write(to: temporary, options: .atomic)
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
