import BiuCore
import CryptoKit
import Foundation
import SwiftProtoParser
import SwiftProtoReflect
import SwiftProtobuf

public enum GRPCSchemaInput: Sendable {
  case localProto(files: [URL], importPaths: [URL] = [])
  case descriptorSet(Data)
  case serverReflection(
    endpoint: URL, metadata: [GRPCMetadataField] = [], deadlineMilliseconds: Int? = nil)
}

public enum GRPCSchemaError: Error, LocalizedError, Sendable, Equatable {
  case noProtoFiles
  case workspaceRequired
  case pathEscapesWorkspace(String)
  case missingSchemaPath(String)
  case unsupportedSource(String)
  case parseFailed(path: String, message: String)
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
    case .unsupportedSource(let source):
      return "Unsupported gRPC schema source: \(source)"
    case .parseFailed(let path, let message):
      return "Could not parse proto schema '\(path)': \(message)"
    case .invalidDescriptor(let path, let message):
      return "Could not load descriptor '\(path)': \(message)"
    case .duplicateDescriptor(let name):
      return "Duplicate protobuf descriptor '\(name)'"
    case .reflectionFailure(let code, let message):
      return "Server Reflection failed with status \(code): \(message)"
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
    case .descriptorSet:
      guard let path = configuration.descriptorSetPath, !path.isEmpty else {
        throw GRPCSchemaError.missingSchemaPath("descriptor set")
      }
      let url = try resolveURL(path, workspaceRoot: workspaceRoot)
      do {
        return .descriptorSet(try Data(contentsOf: url))
      } catch {
        throw GRPCSchemaError.invalidDescriptor(
          path: path, message: error.localizedDescription)
      }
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
    // live and changes made by the user's protobuf project are picked up on the next send.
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

  public init(
    files: [FileDescriptor], services: [GRPCServiceDescriptor], fingerprint: String,
    registry: TypeRegistry
  ) {
    self.files = files
    self.services = services
    self.fingerprint = fingerprint
    self.registry = registry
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
  public init() {}

  public func resolve(
    _ input: GRPCSchemaInput, maxResponseBytes: Int = 10 * 1024 * 1024
  ) async throws -> GRPCSchemaCatalog {
    let descriptorSet: Google_Protobuf_FileDescriptorSet
    switch input {
    case .localProto(let files, let importPaths):
      descriptorSet = try parse(files: files, importPaths: importPaths)
    case .descriptorSet(let data):
      do {
        descriptorSet = try Google_Protobuf_FileDescriptorSet(serializedBytes: data)
      } catch {
        throw GRPCSchemaError.invalidDescriptor(
          path: "descriptor set", message: error.localizedDescription)
      }
    case .serverReflection(let endpoint, let metadata, let deadlineMilliseconds):
      let descriptorSet = try await GRPCReflectionClient().fetchDescriptorSet(
        endpoint: endpoint,
        metadata: metadata,
        deadlineMilliseconds: deadlineMilliseconds,
        maxResponseBytes: maxResponseBytes)
      return try await makeCatalog(from: descriptorSet)
    }
    return try await makeCatalog(from: descriptorSet)
  }

  private func parse(files: [URL], importPaths: [URL]) throws -> Google_Protobuf_FileDescriptorSet {
    guard !files.isEmpty else { throw GRPCSchemaError.noProtoFiles }
    let importPathStrings = importPaths.map(\.path)
    var descriptorsByName: [String: Google_Protobuf_FileDescriptorProto] = [:]

    for file in files {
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
    return output
  }

  private func makeCatalog(
    from descriptorSet: Google_Protobuf_FileDescriptorSet
  ) async throws -> GRPCSchemaCatalog {
    let bridge = DescriptorBridge()
    let files = try descriptorSet.file.map { descriptor in
      do {
        return try bridge.fromProtobufFileDescriptor(descriptor)
      } catch {
        throw GRPCSchemaError.invalidDescriptor(
          path: descriptor.name, message: error.localizedDescription)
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
      registry: registry)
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
