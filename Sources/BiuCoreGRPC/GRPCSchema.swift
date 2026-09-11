import BiuCore
import CryptoKit
import Foundation
import SwiftProtoParser
import SwiftProtoReflect
import SwiftProtobuf

public enum GRPCSchemaInput: Sendable {
  case localProto(files: [URL], importPaths: [URL] = [])
  case serverReflection(
    endpoint: URL, metadata: [GRPCMetadataField] = [], deadlineMilliseconds: Int? = nil)
}

public enum GRPCSchemaError: Error, LocalizedError, Sendable, Equatable {
  case noProtoFiles
  case workspaceRequired
  case pathEscapesWorkspace(String)
  case missingSchemaPath(String)
  case parseFailed(path: String, message: String)
  case unsupportedFeature(path: String, message: String)
  case invalidDescriptor(path: String, message: String)
  case duplicateDescriptor(String)
  case reflectionFailure(code: Int, message: String)
  case reflectionLimitExceeded(resource: String, limit: Int)
  case serviceNotFound(String)
  case methodNotFound(service: String, method: String)
  case messageNotFound(String)

  public var errorDescription: String? {
    switch self {
    case .noProtoFiles:
      return "At least one proto file is required"
    case .workspaceRequired:
      return "A workspace is required to load a local gRPC schema"
    case .pathEscapesWorkspace(let path):
      return "Schema path escapes the workspace: \(path)"
    case .missingSchemaPath(let path):
      return "Schema path does not exist: \(path)"
    case .parseFailed(let path, let message):
      return "Could not parse proto schema '\(path)': \(message)"
    case .unsupportedFeature(let path, let message):
      return "Proto schema '\(path)' uses an unsupported feature: \(message)"
    case .invalidDescriptor(let path, let message):
      return "Could not load descriptor '\(path)': \(message)"
    case .duplicateDescriptor(let name):
      return "Duplicate protobuf descriptor '\(name)'"
    case .reflectionFailure(let code, let message):
      return
        "Server Reflection failed (\(Self.reflectionStatusName(code)), status \(code)): \(message)"
    case .reflectionLimitExceeded(let resource, let limit):
      return "Server Reflection exceeded the \(resource) limit of \(limit)"
    case .serviceNotFound(let service):
      return "gRPC service '\(service)' was not found in the schema"
    case .methodNotFound(let service, let method):
      return "gRPC method '\(service)/\(method)' was not found in the schema"
    case .messageNotFound(let message):
      return "Protobuf message '\(message)' was not found in the schema"
    }
  }

  /// A localized-string key with the next action for common reflection failures.
  public var reflectionRecoverySuggestionKey: String? {
    guard case .reflectionFailure(let code, _) = self else { return nil }
    switch code {
    case -1:
      return "grpc.reflection.recovery.noServices"
    case 7:
      return "grpc.reflection.recovery.permissionDenied"
    case 12:
      return "grpc.reflection.recovery.unavailable"
    case 14:
      return "grpc.reflection.recovery.temporarilyUnavailable"
    case 16:
      return "grpc.reflection.recovery.authenticationFailed"
    default:
      return nil
    }
  }

  private static func reflectionStatusName(_ code: Int) -> String {
    switch code {
    case 0: return "OK"
    case 1: return "CANCELLED"
    case 2: return "UNKNOWN"
    case 3: return "INVALID_ARGUMENT"
    case 4: return "DEADLINE_EXCEEDED"
    case 5: return "NOT_FOUND"
    case 6: return "ALREADY_EXISTS"
    case 7: return "PERMISSION_DENIED"
    case 8: return "RESOURCE_EXHAUSTED"
    case 9: return "FAILED_PRECONDITION"
    case 10: return "ABORTED"
    case 11: return "OUT_OF_RANGE"
    case 12: return "UNIMPLEMENTED"
    case 13: return "INTERNAL"
    case 14: return "UNAVAILABLE"
    case 15: return "DATA_LOSS"
    case 16: return "UNAUTHENTICATED"
    case -1: return "NO_SERVICES"
    default: return "UNKNOWN"
    }
  }
}

public enum GRPCSchemaDiagnosticSeverity: String, Sendable, Equatable, Hashable {
  case warning
}

public enum GRPCSchemaDiagnosticKind: String, Sendable, Equatable, Hashable {
  case editions
  case unresolvedExtension
  case extensionRange
  case option
  case unknown
}

public struct GRPCSchemaDiagnostic: Sendable, Equatable, Hashable, Identifiable {
  public let severity: GRPCSchemaDiagnosticSeverity
  public let path: String
  public let message: String
  public let kind: GRPCSchemaDiagnosticKind
  public let localizationArguments: [String]

  public var id: String {
    "\(severity.rawValue):\(path):\(message)"
  }

  public init(
    severity: GRPCSchemaDiagnosticSeverity = .warning,
    path: String,
    message: String,
    kind: GRPCSchemaDiagnosticKind = .unknown,
    localizationArguments: [String] = []
  ) {
    self.severity = severity
    self.path = path
    self.message = message
    self.kind = kind
    self.localizationArguments = localizationArguments
  }
}

public struct GRPCSchemaSourceLoader: Sendable {
  public init() {}

  public func input(
    for configuration: GRPCRequestConfiguration, workspaceRoot: URL?
  ) throws -> GRPCSchemaInput {
    switch configuration.schemaKind {
    case .localProto:
      let files = try configuration.protoFiles.map {
        try resolveURL($0, workspaceRoot: workspaceRoot)
      }
      let importPaths = try configuration.importPaths.map {
        try resolveURL($0, workspaceRoot: workspaceRoot)
      }
      return .localProto(files: files, importPaths: importPaths)
    case .serverReflection:
      guard let endpoint = URL(string: configuration.endpoint) else {
        throw GRPCSchemaError.invalidDescriptor(
          path: configuration.endpoint, message: "Invalid reflection endpoint")
      }
      return .serverReflection(
        endpoint: endpoint, metadata: configuration.metadata,
        deadlineMilliseconds: configuration.deadlineMilliseconds)
    }
  }

  private func resolveURL(_ path: String, workspaceRoot: URL?) throws -> URL {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw GRPCSchemaError.missingSchemaPath(path) }

    // File pickers return absolute URLs. Keep those references intact so the source file remains
    // live and changes made by the user's protobuf project can be detected by the editor watcher.
    if trimmed.hasPrefix("/") {
      return URL(fileURLWithPath: trimmed).standardizedFileURL
    }

    guard let workspaceRoot else { throw GRPCSchemaError.workspaceRequired }
    let rootURL = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath()
    let resolved = rootURL.appendingPathComponent(trimmed).standardizedFileURL
      .resolvingSymlinksInPath()
    let rootPath = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
    guard resolved.path == rootURL.path || resolved.path.hasPrefix(rootPath) else {
      throw GRPCSchemaError.pathEscapesWorkspace(path)
    }
    return resolved
  }
}

public struct GRPCMethodDescriptor: Sendable {
  public let serviceName: String
  public let methodName: String
  public let fullyQualifiedPath: String
  public let requestMessageName: String
  public let responseMessageName: String
  public let callType: GRPCCallType
  public let requestDescriptor: MessageDescriptor
  public let responseDescriptor: MessageDescriptor

  public init(
    serviceName: String,
    methodName: String,
    requestMessageName: String,
    responseMessageName: String,
    callType: GRPCCallType,
    requestDescriptor: MessageDescriptor,
    responseDescriptor: MessageDescriptor
  ) {
    self.serviceName = serviceName
    self.methodName = methodName
    self.fullyQualifiedPath = "/\(serviceName)/\(methodName)"
    self.requestMessageName = requestMessageName
    self.responseMessageName = responseMessageName
    self.callType = callType
    self.requestDescriptor = requestDescriptor
    self.responseDescriptor = responseDescriptor
  }
}

public struct GRPCServiceDescriptor: Sendable {
  public let name: String
  public let methods: [GRPCMethodDescriptor]

  public init(name: String, methods: [GRPCMethodDescriptor]) {
    self.name = name
    self.methods = methods
  }
}

public struct GRPCSchemaCatalog: Sendable {
  public let files: [FileDescriptor]
  public let services: [GRPCServiceDescriptor]
  public let fingerprint: String
  public let registry: TypeRegistry
  public let diagnostics: [GRPCSchemaDiagnostic]

  public init(
    files: [FileDescriptor], services: [GRPCServiceDescriptor], fingerprint: String,
    registry: TypeRegistry, diagnostics: [GRPCSchemaDiagnostic] = []
  ) {
    self.files = files
    self.services = services
    self.fingerprint = fingerprint
    self.registry = registry
    self.diagnostics = diagnostics
  }

  public var methods: [GRPCMethodDescriptor] {
    services.flatMap(\.methods)
  }

  public func service(named name: String) -> GRPCServiceDescriptor? {
    services.first { $0.name == name }
  }

  public func method(service: String, method: String) throws -> GRPCMethodDescriptor {
    guard let serviceDescriptor = self.service(named: service) else {
      throw GRPCSchemaError.serviceNotFound(service)
    }
    guard let methodDescriptor = serviceDescriptor.methods.first(where: { $0.methodName == method })
    else {
      throw GRPCSchemaError.methodNotFound(service: service, method: method)
    }
    return methodDescriptor
  }
}

public struct GRPCSchemaResolver: Sendable {
  private let reflectionClientFactory: @Sendable (Data?) -> GRPCReflectionClient

  public init() {
    reflectionClientFactory = { customCACertificatePEM in
      GRPCReflectionClient(customCACertificatePEM: customCACertificatePEM)
    }
  }

  init(
    reflectionClientFactory: @escaping @Sendable (Data?) -> GRPCReflectionClient
  ) {
    self.reflectionClientFactory = reflectionClientFactory
  }

  public func resolve(
    _ input: GRPCSchemaInput, maxResponseBytes: Int = 10 * 1024 * 1024,
    customCACertificatePEM: Data? = nil,
    cache: GRPCSchemaCache? = .shared,
    cachePolicy: GRPCSchemaCachePolicy = .useCache
  ) async throws -> GRPCSchemaCatalog {
    let descriptorSet: Google_Protobuf_FileDescriptorSet
    var reflectionCacheKey: GRPCSchemaCacheKey?
    var loadedFromCache = false
    switch input {
    case .localProto(let files, let importPaths):
      descriptorSet = try parse(files: files, importPaths: importPaths)
    case .serverReflection(let endpoint, let metadata, let deadlineMilliseconds):
      let key = GRPCSchemaCacheKey.make(
        endpoint: endpoint,
        metadata: metadata,
        customCACertificatePEM: customCACertificatePEM,
        maxResponseBytes: maxResponseBytes)
      reflectionCacheKey = key
      if cachePolicy == .useCache, let cache, let cachedData = await cache.data(for: key) {
        do {
          descriptorSet = try Google_Protobuf_FileDescriptorSet(serializedBytes: cachedData)
          loadedFromCache = true
        } catch {
          await cache.remove(key)
          descriptorSet = try await reflectionClientFactory(customCACertificatePEM)
            .fetchDescriptorSet(
              endpoint: endpoint,
              metadata: metadata,
              deadlineMilliseconds: deadlineMilliseconds,
              maxResponseBytes: maxResponseBytes)
        }
      } else {
        descriptorSet = try await reflectionClientFactory(customCACertificatePEM)
          .fetchDescriptorSet(
            endpoint: endpoint,
            metadata: metadata,
            deadlineMilliseconds: deadlineMilliseconds,
            maxResponseBytes: maxResponseBytes)
      }
    }
    do {
      let catalog = try await makeCatalog(from: descriptorSet)
      if let cache, let reflectionCacheKey, let data = try? descriptorSet.serializedData() {
        await cache.insert(data, for: reflectionCacheKey)
      }
      return catalog
    } catch {
      if loadedFromCache, let cache, let reflectionCacheKey {
        await cache.remove(reflectionCacheKey)
      }
      throw error
    }
  }

  private func parse(files: [URL], importPaths: [URL]) throws -> Google_Protobuf_FileDescriptorSet {
    guard !files.isEmpty else { throw GRPCSchemaError.noProtoFiles }
    let importPathStrings = importPaths.map(\.path)
    var descriptorsByName: [String: Google_Protobuf_FileDescriptorProto] = [:]

    for file in files {
      if let groupFile = try firstLocalProtoFileContainingGroup(in: file) {
        throw GRPCSchemaError.unsupportedFeature(
          path: groupFile.path,
          message:
            "Proto2 group declarations are not supported in local source files by the current parser; use a descriptor set or Server Reflection instead"
        )
      }
      let result: Result<Google_Protobuf_FileDescriptorSet, ProtoParseError>
      if file.hasDirectoryPath {
        result = SwiftProtoParser.parseDirectory(
          file.path, recursive: true, importPaths: importPathStrings)
      } else {
        result = SwiftProtoParser.parseFile(file.path, importPaths: importPathStrings)
      }
      switch result {
      case .success(let parsed):
        for descriptor in parsed.file {
          if let existing = descriptorsByName[descriptor.name], existing != descriptor {
            throw GRPCSchemaError.duplicateDescriptor(descriptor.name)
          }
          descriptorsByName[descriptor.name] = descriptor
        }
      case .failure(let error):
        throw GRPCSchemaError.parseFailed(path: file.path, message: error.localizedDescription)
      }
    }

    var output = Google_Protobuf_FileDescriptorSet()
    output.file = descriptorsByName.values.sorted { $0.name < $1.name }

    // Imported source files are represented by their import path in the descriptor set. Scan the
    // configured roots as well so a legacy group cannot enter the catalog through an import.
    for descriptorName in descriptorsByName.keys.sorted() {
      for importPath in importPaths {
        let candidate = importPath.appendingPathComponent(descriptorName)
        if let groupFile = try firstLocalProtoFileContainingGroup(in: candidate) {
          throw GRPCSchemaError.unsupportedFeature(
            path: groupFile.path,
            message:
              "Proto2 group declarations are not supported in local source files by the current parser; use a descriptor set or Server Reflection instead"
          )
        }
      }
    }
    return output
  }

  private func firstLocalProtoFileContainingGroup(in file: URL) throws -> URL? {
    let candidates: [URL]
    if file.hasDirectoryPath {
      let enumerator = FileManager.default.enumerator(
        at: file, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
      candidates = (enumerator?.compactMap { $0 as? URL } ?? [])
        .filter {
          $0.pathExtension == "proto"
            && (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true
        }
    } else {
      candidates = [file]
    }

    for candidate in candidates {
      guard let source = try? String(contentsOf: candidate, encoding: .utf8) else { continue }
      if containsGroupDeclaration(in: source) {
        return candidate
      }
    }
    return nil
  }

  private func containsGroupDeclaration(in source: String) -> Bool {
    var previousIdentifier: String?
    var index = source.startIndex

    while index < source.endIndex {
      let character = source[index]
      let nextIndex = source.index(after: index)

      if character == "/", nextIndex < source.endIndex {
        let nextCharacter = source[nextIndex]
        if nextCharacter == "/" {
          index = source.index(after: nextIndex)
          while index < source.endIndex, source[index] != "\n" {
            index = source.index(after: index)
          }
          continue
        }
        if nextCharacter == "*" {
          index = source.index(after: nextIndex)
          while index < source.endIndex {
            if source[index] == "*" {
              let closingIndex = source.index(after: index)
              if closingIndex < source.endIndex, source[closingIndex] == "/" {
                index = source.index(after: closingIndex)
                break
              }
            }
            index = source.index(after: index)
          }
          continue
        }
      }

      if character == "\"" {
        previousIdentifier = nil
        index = nextIndex
        var escaped = false
        while index < source.endIndex {
          let quotedCharacter = source[index]
          index = source.index(after: index)
          if escaped {
            escaped = false
          } else if quotedCharacter == "\\" {
            escaped = true
          } else if quotedCharacter == "\"" {
            break
          }
        }
        continue
      }

      if character.isLetter || character == "_" {
        var end = nextIndex
        while end < source.endIndex {
          let identifierCharacter = source[end]
          guard
            identifierCharacter.isLetter || identifierCharacter.isNumber
              || identifierCharacter == "_"
          else { break }
          end = source.index(after: end)
        }
        let identifier = String(source[index..<end])
        if identifier == "group",
          previousIdentifier == "optional"
            || previousIdentifier == "required"
            || previousIdentifier == "repeated"
        {
          return true
        }
        previousIdentifier = identifier
        index = end
        continue
      }

      if !character.isWhitespace {
        previousIdentifier = nil
      }
      index = nextIndex
    }
    return false
  }

  private func makeCatalog(
    from descriptorSet: Google_Protobuf_FileDescriptorSet
  ) async throws -> GRPCSchemaCatalog {
    let bridge = DescriptorBridge()
    let diagnostics = schemaDiagnostics(from: descriptorSet)
    var files = try descriptorSet.file.map { descriptor in
      do {
        let file = try bridge.fromProtobufFileDescriptor(descriptor)
        // The current DescriptorBridge version does not copy FieldDescriptorProto.proto3Optional
        // into FieldDescriptor. It also normalizes TYPE_GROUP to a message in some versions.
        // Restore both details before creating the registry so explicit presence and proto2 wire
        // semantics are preserved for JSON/editor validation and future descriptor consumers.
        return restoreSpecialFieldDetails(file, from: descriptor)
      } catch {
        throw GRPCSchemaError.invalidDescriptor(
          path: descriptor.name, message: error.localizedDescription)
      }
    }
    for sourceFile in descriptorSet.file {
      do {
        try registerExtensions(
          from: sourceFile, bridge: bridge, in: &files)
      } catch {
        throw GRPCSchemaError.invalidDescriptor(
          path: sourceFile.name, message: error.localizedDescription)
      }
    }
    let registry: TypeRegistry
    do {
      registry = try await TypeRegistry(fileDescriptors: files)
    } catch {
      throw GRPCSchemaError.invalidDescriptor(
        path: "descriptor registry", message: error.localizedDescription)
    }

    var services: [GRPCServiceDescriptor] = []
    for file in files.sorted(by: { $0.name < $1.name }) {
      for service in file.services.values.sorted(by: { $0.fullName < $1.fullName }) {
        var methods: [GRPCMethodDescriptor] = []
        for method in service.methodsByName.values.sorted(by: { $0.name < $1.name }) {
          let requestName = normalizeTypeName(method.inputType)
          let responseName = normalizeTypeName(method.outputType)
          guard let requestDescriptor = await registry.findMessage(named: requestName) else {
            throw GRPCSchemaError.messageNotFound(requestName)
          }
          guard let responseDescriptor = await registry.findMessage(named: responseName) else {
            throw GRPCSchemaError.messageNotFound(responseName)
          }
          methods.append(
            GRPCMethodDescriptor(
              serviceName: service.fullName,
              methodName: method.name,
              requestMessageName: requestName,
              responseMessageName: responseName,
              callType: callType(
                clientStreaming: method.clientStreaming, serverStreaming: method.serverStreaming),
              requestDescriptor: requestDescriptor,
              responseDescriptor: responseDescriptor))
        }
        services.append(GRPCServiceDescriptor(name: service.fullName, methods: methods))
      }
    }

    let descriptorData = try descriptorSet.serializedData()
    let fingerprint = SHA256.hash(data: descriptorData).map { String(format: "%02x", $0) }.joined()
    return GRPCSchemaCatalog(
      files: files.sorted(by: { $0.name < $1.name }), services: services, fingerprint: fingerprint,
      registry: registry, diagnostics: diagnostics)
  }

  private func schemaDiagnostics(
    from descriptorSet: Google_Protobuf_FileDescriptorSet
  ) -> [GRPCSchemaDiagnostic] {
    var diagnostics: [GRPCSchemaDiagnostic] = []
    var messageNames = Set<String>()
    for file in descriptorSet.file {
      let packagePrefix = file.package.isEmpty ? "" : "\(file.package)."
      for message in file.messageType {
        collectMessageNames(
          from: message, prefix: "\(packagePrefix)\(message.name)", into: &messageNames)
      }
    }
    for file in descriptorSet.file {
      if file.hasEdition {
        diagnostics.append(
          GRPCSchemaDiagnostic(
            path: file.name,
            message: "Protobuf Editions are outside the current gRPC schema compatibility matrix",
            kind: .editions))
      }
      if file.hasOptions {
        appendOptionDiagnostics(
          file.options.uninterpretedOption, path: file.name, to: &diagnostics)
      }
      appendUnresolvedExtensionDiagnostics(
        file.extension, path: file.name, knownMessageNames: messageNames, to: &diagnostics)
      for message in file.messageType {
        appendMessageDiagnostics(
          message,
          path: "\(file.name): message \(message.name)",
          knownMessageNames: messageNames,
          to: &diagnostics)
      }
      for enumeration in file.enumType {
        if enumeration.hasOptions {
          appendOptionDiagnostics(
            enumeration.options.uninterpretedOption,
            path: "\(file.name): enum \(enumeration.name)",
            to: &diagnostics)
        }
        for value in enumeration.value where value.hasOptions {
          appendOptionDiagnostics(
            value.options.uninterpretedOption,
            path: "\(file.name): enum \(enumeration.name).\(value.name)",
            to: &diagnostics)
        }
      }
      for service in file.service {
        if service.hasOptions {
          appendOptionDiagnostics(
            service.options.uninterpretedOption,
            path: "\(file.name): service \(service.name)",
            to: &diagnostics)
        }
        for method in service.method where method.hasOptions {
          appendOptionDiagnostics(
            method.options.uninterpretedOption,
            path: "\(file.name): rpc \(service.name).\(method.name)",
            to: &diagnostics)
        }
      }
    }
    return diagnostics.sorted {
      if $0.path == $1.path { return $0.message < $1.message }
      return $0.path < $1.path
    }
  }

  private func collectMessageNames(
    from message: Google_Protobuf_DescriptorProto,
    prefix: String,
    into names: inout Set<String>
  ) {
    names.insert(prefix)
    for nested in message.nestedType {
      collectMessageNames(from: nested, prefix: "\(prefix).\(nested.name)", into: &names)
    }
  }

  private func appendUnresolvedExtensionDiagnostics(
    _ fields: [Google_Protobuf_FieldDescriptorProto],
    path: String,
    knownMessageNames: Set<String>,
    to diagnostics: inout [GRPCSchemaDiagnostic]
  ) {
    for field in fields {
      let extendee = normalizeTypeName(field.extendee)
      guard !extendee.isEmpty, !knownMessageNames.contains(extendee) else { continue }
      diagnostics.append(
        GRPCSchemaDiagnostic(
          path: "\(path): extension \(field.name)",
          message:
            "Extension field targets '\(extendee)', which is not present in the loaded descriptor set and cannot be edited",
          kind: .unresolvedExtension,
          localizationArguments: [extendee]
        ))
    }
  }

  private func appendMessageDiagnostics(
    _ message: Google_Protobuf_DescriptorProto,
    path: String,
    knownMessageNames: Set<String>,
    to diagnostics: inout [GRPCSchemaDiagnostic]
  ) {
    if message.hasOptions {
      appendOptionDiagnostics(message.options.uninterpretedOption, path: path, to: &diagnostics)
    }
    if !message.extensionRange.isEmpty {
      diagnostics.append(
        GRPCSchemaDiagnostic(
          path: path,
          message:
            "Message extension ranges are retained but not editable in the JSON request surface",
          kind: .extensionRange))
    }
    appendUnresolvedExtensionDiagnostics(
      message.extension,
      path: path,
      knownMessageNames: knownMessageNames,
      to: &diagnostics)
    for field in message.field {
      if field.hasOptions {
        appendOptionDiagnostics(
          field.options.uninterpretedOption,
          path: "\(path).\(field.name)",
          to: &diagnostics)
      }
    }
    for oneof in message.oneofDecl where oneof.hasOptions {
      appendOptionDiagnostics(
        oneof.options.uninterpretedOption,
        path: "\(path).oneof \(oneof.name)",
        to: &diagnostics)
    }
    for nested in message.nestedType {
      appendMessageDiagnostics(
        nested,
        path: "\(path).\(nested.name)",
        knownMessageNames: knownMessageNames,
        to: &diagnostics)
    }
    for enumeration in message.enumType {
      if enumeration.hasOptions {
        appendOptionDiagnostics(
          enumeration.options.uninterpretedOption,
          path: "\(path).enum \(enumeration.name)",
          to: &diagnostics)
      }
      for value in enumeration.value where value.hasOptions {
        appendOptionDiagnostics(
          value.options.uninterpretedOption,
          path: "\(path).enum \(enumeration.name).\(value.name)",
          to: &diagnostics)
      }
    }
  }

  private func appendOptionDiagnostics(
    _ options: [Google_Protobuf_UninterpretedOption],
    path: String,
    to diagnostics: inout [GRPCSchemaDiagnostic]
  ) {
    for option in options {
      let name = option.name.map { part in
        part.isExtension ? "(\(part.namePart))" : part.namePart
      }.joined(separator: ".")
      guard !name.isEmpty else { continue }
      diagnostics.append(
        GRPCSchemaDiagnostic(
          path: path,
          message:
            "Option '\(name)' is retained as metadata and does not affect Biu's JSON/protobuf encoding",
          kind: .option,
          localizationArguments: [name]
        ))
    }
  }

  private func restoreSpecialFieldDetails(
    _ file: FileDescriptor, from source: Google_Protobuf_FileDescriptorProto
  ) -> FileDescriptor {
    var result = file
    for message in source.messageType {
      guard let descriptor = file.messages[message.name] else { continue }
      // swift-protoreflect's addMessage replaces an entry with the same name. This intentionally
      // writes the recursively restored descriptor back into the file.
      result.addMessage(restoreSpecialFieldDetails(descriptor, from: message))
    }
    return result
  }

  private func restoreSpecialFieldDetails(
    _ message: MessageDescriptor, from source: Google_Protobuf_DescriptorProto
  ) -> MessageDescriptor {
    var result = message
    for field in source.field {
      guard let descriptor = message.field(number: Int(field.number)) else { continue }
      let proto3Optional =
        field.hasProto3Optional ? field.proto3Optional : descriptor.proto3Optional
      let fieldType: SwiftProtoReflect.FieldType = field.type == .group ? .group : descriptor.type
      guard proto3Optional != descriptor.proto3Optional || fieldType != descriptor.type else {
        continue
      }
      result.addField(
        FieldDescriptor(
          name: descriptor.name,
          number: descriptor.number,
          type: fieldType,
          typeName: descriptor.typeName,
          jsonName: descriptor.jsonName,
          isRepeated: descriptor.isRepeated,
          isOptional: descriptor.isOptional,
          isRequired: descriptor.isRequired,
          isMap: descriptor.isMap,
          oneofIndex: descriptor.oneofIndex,
          proto3Optional: proto3Optional,
          mapEntryInfo: descriptor.mapEntryInfo,
          defaultValue: descriptor.defaultValue,
          isPacked: descriptor.isPacked,
          options: descriptor.options))
    }
    for nested in source.nestedType {
      guard let descriptor = message.nestedMessage(named: nested.name) else { continue }
      result.addNestedMessage(restoreSpecialFieldDetails(descriptor, from: nested))
    }
    return result
  }

  private func registerExtensions(
    from source: Google_Protobuf_FileDescriptorProto,
    bridge: DescriptorBridge,
    in files: inout [FileDescriptor]
  ) throws {
    for extensionField in source.extension {
      try registerExtension(extensionField, syntax: source.syntax, bridge: bridge, in: &files)
    }
    for message in source.messageType {
      try registerExtensions(
        from: message, syntax: source.syntax, bridge: bridge, in: &files)
    }
  }

  private func registerExtensions(
    from source: Google_Protobuf_DescriptorProto,
    syntax: String,
    bridge: DescriptorBridge,
    in files: inout [FileDescriptor]
  ) throws {
    for extensionField in source.extension {
      try registerExtension(extensionField, syntax: syntax, bridge: bridge, in: &files)
    }
    for message in source.nestedType {
      try registerExtensions(from: message, syntax: syntax, bridge: bridge, in: &files)
    }
  }

  private func registerExtension(
    _ source: Google_Protobuf_FieldDescriptorProto,
    syntax: String,
    bridge: DescriptorBridge,
    in files: inout [FileDescriptor]
  ) throws {
    guard source.hasExtendee else { return }
    let extendee = normalizeTypeName(source.extendee)
    let field = try bridge.fromProtobufFieldDescriptor(source, syntax: syntax)
    for index in files.indices {
      var file = files[index]
      for message in file.messages.values {
        let (updated, inserted) = addingExtension(field, to: message, named: extendee)
        guard inserted else { continue }
        // addMessage replaces the original message so the extension-bearing copy is retained.
        file.addMessage(updated)
        files[index] = file
        return
      }
    }
  }

  private func addingExtension(
    _ field: FieldDescriptor,
    to message: MessageDescriptor,
    named fullName: String
  ) -> (MessageDescriptor, Bool) {
    guard message.fullName != fullName else {
      var result = message
      result.addExtension(field)
      return (result, true)
    }

    for nested in message.nestedMessages.values {
      let (updated, inserted) = addingExtension(field, to: nested, named: fullName)
      guard inserted else { continue }
      var result = message
      result.addNestedMessage(updated)
      return (result, true)
    }
    return (message, false)
  }

  private func normalizeTypeName(_ name: String) -> String {
    name.trimmingCharacters(in: CharacterSet(charactersIn: "."))
  }

  private func callType(clientStreaming: Bool, serverStreaming: Bool) -> GRPCCallType {
    switch (clientStreaming, serverStreaming) {
    case (false, false): return .unary
    case (true, false): return .clientStreaming
    case (false, true): return .serverStreaming
    case (true, true): return .bidirectionalStreaming
    }
  }
}
