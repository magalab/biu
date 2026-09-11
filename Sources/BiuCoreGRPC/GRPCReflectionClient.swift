import BiuCore
import Foundation
import GRPCCore
import SwiftProtobuf

struct GRPCReflectionLimits: Sendable {
  let maxServices: Int
  let maxDescriptors: Int
  let maxPendingFiles: Int
  let maxDescriptorBytes: Int
  let maxRequests: Int

  static let defaults = GRPCReflectionLimits(
    maxServices: 10_000,
    maxDescriptors: 10_000,
    maxPendingFiles: 10_000,
    maxDescriptorBytes: 50 * 1024 * 1024,
    maxRequests: 20_000)
}

public struct GRPCReflectionClient: Sendable {
  private let executorFactory: @Sendable (URL) throws -> any GRPCCallExecutor
  private let limits: GRPCReflectionLimits

  public init(customCACertificatePEM: Data? = nil) {
    self.init(
      executorFactory: {
        try GRPCNIOCallExecutor(endpoint: $0, customCACertificatePEM: customCACertificatePEM)
      }, limits: .defaults)
  }

  init(
    executorFactory: @escaping @Sendable (URL) throws -> any GRPCCallExecutor,
    limits: GRPCReflectionLimits = .defaults
  ) {
    self.executorFactory = executorFactory
    self.limits = limits
  }

  public func fetchDescriptorSet(
    endpoint: URL,
    metadata fields: [GRPCMetadataField] = [],
    deadlineMilliseconds: Int? = nil,
    maxResponseBytes: Int = 10 * 1024 * 1024
  ) async throws -> Google_Protobuf_FileDescriptorSet {
    let responseLimit = max(0, maxResponseBytes)
    let serviceResponses = try await request(
      endpoint: endpoint, request: ReflectionWire.listServicesRequest(), metadata: fields,
      deadlineMilliseconds: deadlineMilliseconds, operation: "list_services",
      maxResponseBytes: responseLimit
    )
    for response in serviceResponses {
      try validate(response, operation: "list_services")
    }
    var services = [String]()
    var serviceNames = Set<String>()
    for response in serviceResponses {
      for service in ReflectionWire.serviceNames(response) {
        guard serviceNames.insert(service).inserted else { continue }
        guard services.count < limits.maxServices else {
          throw GRPCSchemaError.reflectionLimitExceeded(
            resource: "service count", limit: limits.maxServices)
        }
        services.append(service)
      }
    }
    var descriptors: [String: Google_Protobuf_FileDescriptorProto] = [:]
    var pendingFiles = [String]()
    var pendingFileNames = Set<String>()
    var visitedFiles = Set<String>()
    var descriptorBytes = 0
    var requestCount = 1

    for service in services {
      guard requestCount < limits.maxRequests else {
        throw GRPCSchemaError.reflectionLimitExceeded(
          resource: "reflection request count", limit: limits.maxRequests)
      }
      requestCount += 1
      let response = try await request(
        endpoint: endpoint,
        request: ReflectionWire.fileContainingSymbolRequest(service),
        metadata: fields,
        deadlineMilliseconds: deadlineMilliseconds,
        operation: "file_containing_symbol " + service,
        maxResponseBytes: responseLimit)
      for message in response {
        try validate(message, operation: "file_containing_symbol " + service)
      }
      for data in response.flatMap(ReflectionWire.fileDescriptorBytes) {
        try addDescriptor(
          data,
          to: &descriptors,
          pendingFiles: &pendingFiles,
          pendingFileNames: &pendingFileNames,
          visitedFiles: visitedFiles,
          descriptorBytes: &descriptorBytes)
      }
    }

    while let filename = pendingFiles.popLast() {
      pendingFileNames.remove(filename)
      guard visitedFiles.insert(filename).inserted, descriptors[filename] == nil else { continue }
      guard requestCount < limits.maxRequests else {
        throw GRPCSchemaError.reflectionLimitExceeded(
          resource: "reflection request count", limit: limits.maxRequests)
      }
      requestCount += 1
      let response = try await request(
        endpoint: endpoint,
        request: ReflectionWire.fileByFilenameRequest(filename),
        metadata: fields,
        deadlineMilliseconds: deadlineMilliseconds,
        operation: "file_by_filename " + filename,
        maxResponseBytes: responseLimit)
      for message in response {
        try validate(message, operation: "file_by_filename " + filename)
      }
      for data in response.flatMap(ReflectionWire.fileDescriptorBytes) {
        try addDescriptor(
          data,
          to: &descriptors,
          pendingFiles: &pendingFiles,
          pendingFileNames: &pendingFileNames,
          visitedFiles: visitedFiles,
          descriptorBytes: &descriptorBytes)
      }
    }

    guard !descriptors.isEmpty else {
      throw GRPCSchemaError.reflectionFailure(code: -1, message: "The server returned no services")
    }
    var descriptorSet = Google_Protobuf_FileDescriptorSet()
    descriptorSet.file = descriptors.values.sorted { $0.name < $1.name }
    return descriptorSet
  }

  private func validate(_ response: Data, operation: String) throws {
    do {
      try ReflectionWire.validateResponse(response)
    } catch let error as GRPCSchemaError {
      guard case .reflectionFailure(let code, let message) = error else { throw error }
      throw GRPCSchemaError.reflectionFailure(code: code, message: "\(operation): \(message)")
    }
  }

  private func addDescriptor(
    _ data: Data,
    to descriptors: inout [String: Google_Protobuf_FileDescriptorProto],
    pendingFiles: inout [String],
    pendingFileNames: inout Set<String>,
    visitedFiles: Set<String>,
    descriptorBytes: inout Int
  ) throws {
    do {
      let descriptor = try Google_Protobuf_FileDescriptorProto(serializedBytes: data)
      guard !descriptor.name.isEmpty else {
        throw GRPCSchemaError.invalidDescriptor(
          path: "reflection", message: "A returned file descriptor has no name")
      }
      if let existing = descriptors[descriptor.name], existing != descriptor {
        throw GRPCSchemaError.duplicateDescriptor(descriptor.name)
      }
      if descriptors[descriptor.name] != nil { return }
      guard descriptors.count < limits.maxDescriptors else {
        throw GRPCSchemaError.reflectionLimitExceeded(
          resource: "descriptor count", limit: limits.maxDescriptors)
      }
      let (newDescriptorBytes, overflow) = descriptorBytes.addingReportingOverflow(data.count)
      guard !overflow, newDescriptorBytes <= limits.maxDescriptorBytes else {
        throw GRPCSchemaError.reflectionLimitExceeded(
          resource: "descriptor bytes", limit: limits.maxDescriptorBytes)
      }
      descriptors[descriptor.name] = descriptor
      descriptorBytes = newDescriptorBytes
      for dependency in descriptor.dependency {
        guard descriptors[dependency] == nil, !visitedFiles.contains(dependency),
          !pendingFileNames.contains(dependency)
        else { continue }
        guard pendingFiles.count < limits.maxPendingFiles else {
          throw GRPCSchemaError.reflectionLimitExceeded(
            resource: "pending file count", limit: limits.maxPendingFiles)
        }
        pendingFileNames.insert(dependency)
        pendingFiles.append(dependency)
      }
    } catch let error as GRPCSchemaError {
      throw error
    } catch {
      throw GRPCSchemaError.invalidDescriptor(
        path: "reflection", message: error.localizedDescription)
    }
  }

  private func request(
    endpoint: URL,
    request: Data,
    metadata fields: [GRPCMetadataField],
    deadlineMilliseconds: Int?,
    operation: String,
    maxResponseBytes: Int
  ) async throws -> [Data] {
    guard let scheme = endpoint.scheme?.lowercased(), ["http", "https"].contains(scheme),
      let host = endpoint.host, !host.isEmpty
    else {
      throw GRPCClientError.invalidEndpoint(endpoint.absoluteString)
    }
    let metadata = try makeMetadata(fields)
    var options = CallOptions.defaults
    if let deadlineMilliseconds {
      options.timeout = .milliseconds(deadlineMilliseconds)
    }
    let responseLimit = max(0, maxResponseBytes)
    options.maxResponseMessageBytes = responseLimit
    let descriptor = MethodDescriptor(
      fullyQualifiedService: "grpc.reflection.v1alpha.ServerReflection",
      method: "ServerReflectionInfo", type: .bidirectionalStreaming)
    do {
      let responses = try await executorFactory(endpoint).bidirectionalStreaming(
        descriptor: descriptor,
        request: request,
        metadata: metadata,
        options: options,
        maxResponseBytes: responseLimit)
      var responseBytes = 0
      for response in responses {
        let (newTotal, overflow) = responseBytes.addingReportingOverflow(response.count)
        guard !overflow, newTotal <= responseLimit else {
          throw GRPCClientError.responseTooLarge(
            actual: overflow ? Int.max : newTotal, limit: responseLimit)
        }
        responseBytes = newTotal
      }
      return responses
    } catch let error as GRPCSchemaError {
      throw error
    } catch let error as GRPCClientError {
      switch error {
      case .rpcFailure(let code, let message):
        throw GRPCSchemaError.reflectionFailure(
          code: code, message: operation + ": " + message)
      case .responseTooManyMessages(let limit):
        throw GRPCSchemaError.reflectionLimitExceeded(
          resource: operation + " response message count", limit: limit)
      default:
        throw error
      }
    } catch let error as RPCError {
      throw GRPCSchemaError.reflectionFailure(
        code: error.code.rawValue, message: operation + ": " + error.message)
    }
  }

  private func makeMetadata(_ fields: [GRPCMetadataField]) throws -> Metadata {
    var metadata = Metadata()
    for field in fields where field.enabled {
      do {
        try GRPCRequestConfiguration.validateMetadataName(field.name, isBinary: field.isBinary)
      } catch {
        throw GRPCClientError.invalidMetadata(error.localizedDescription)
      }
      if field.isBinary {
        guard let data = Data(base64Encoded: field.value) else {
          throw GRPCClientError.invalidMetadata("Binary metadata value must be base64")
        }
        metadata.addBinary(Array(data), forKey: field.name)
      } else {
        guard !field.value.contains("\r"), !field.value.contains("\n") else {
          throw GRPCClientError.invalidMetadata("Metadata values cannot contain newlines")
        }
        metadata.addString(field.value, forKey: field.name)
      }
    }
    return metadata
  }
}

enum ReflectionWire {
  private enum Value {
    case varint(UInt64)
    case bytes(Data)
  }

  static func listServicesRequest() -> Data {
    field(number: 7, string: "")
  }

  static func fileContainingSymbolRequest(_ symbol: String) -> Data {
    field(number: 4, string: symbol)
  }

  static func fileByFilenameRequest(_ filename: String) -> Data {
    field(number: 3, string: filename)
  }

  static func serviceNames(_ response: Data) -> [String] {
    guard let outerFields = try? fields(response) else { return [] }
    var names = [String]()
    for field in outerFields {
      guard field.number == 6, case .bytes(let payload) = field.value,
        let serviceFields = try? fields(payload)
      else { continue }
      for service in serviceFields {
        guard service.number == 1, case .bytes(let servicePayload) = service.value,
          let nameFields = try? fields(servicePayload)
        else { continue }
        for nameField in nameFields {
          guard nameField.number == 1, case .bytes(let value) = nameField.value,
            let name = String(data: value, encoding: .utf8)
          else { continue }
          names.append(name)
        }
      }
    }
    return names
  }

  static func fileDescriptorBytes(_ response: Data) -> [Data] {
    guard let outerFields = try? fields(response) else { return [] }
    var descriptors = [Data]()
    for field in outerFields {
      guard field.number == 4, case .bytes(let payload) = field.value,
        let descriptorFields = try? fields(payload)
      else { continue }
      for descriptor in descriptorFields {
        guard descriptor.number == 1, case .bytes(let value) = descriptor.value else { continue }
        descriptors.append(value)
      }
    }
    return descriptors
  }

  static func validateResponse(_ response: Data) throws {
    for field in try fields(response) where field.number == 7 {
      guard case .bytes(let payload) = field.value else { continue }
      var code = -1
      var message = "The reflection server returned an error"
      for errorField in try fields(payload) {
        switch errorField.number {
        case 1:
          if case .varint(let value) = errorField.value {
            code = Int(exactly: value) ?? -1
          }
        case 2:
          if case .bytes(let value) = errorField.value,
            let decoded = String(data: value, encoding: .utf8), !decoded.isEmpty
          {
            message = decoded
          }
        default:
          break
        }
      }
      throw GRPCSchemaError.reflectionFailure(code: code, message: message)
    }
  }

  private static func field(number: Int, string: String) -> Data {
    field(number: number, bytes: Data(string.utf8))
  }

  private static func field(number: Int, bytes: Data) -> Data {
    var output = encodeVarint(UInt64(number << 3 | 2))
    output.append(encodeVarint(UInt64(bytes.count)))
    output.append(bytes)
    return output
  }

  private static func fields(_ data: Data) throws -> [(number: Int, value: Value)] {
    let bytes = Array(data)
    var index = 0
    var result = [(number: Int, value: Value)]()
    while index < bytes.count {
      let tag = try readVarint(bytes, index: &index)
      let number = Int(tag >> 3)
      guard number > 0 else {
        throw GRPCSchemaError.invalidDescriptor(path: "reflection", message: "Invalid field number")
      }
      switch tag & 7 {
      case 0:
        result.append((number, .varint(try readVarint(bytes, index: &index))))
      case 1:
        guard index + 8 <= bytes.count else { throw truncated() }
        index += 8
      case 2:
        let length = try readVarint(bytes, index: &index)
        guard length <= UInt64(bytes.count - index) else { throw truncated() }
        let end = index + Int(length)
        result.append((number, .bytes(Data(bytes[index..<end]))))
        index = end
      case 5:
        guard index + 4 <= bytes.count else { throw truncated() }
        index += 4
      default:
        throw GRPCSchemaError.invalidDescriptor(
          path: "reflection", message: "Unsupported protobuf wire type")
      }
    }
    return result
  }

  private static func readVarint(_ bytes: [UInt8], index: inout Int) throws -> UInt64 {
    var value: UInt64 = 0
    var shift: UInt64 = 0
    for _ in 0..<10 {
      guard index < bytes.count else { throw truncated() }
      let byte = bytes[index]
      index += 1
      value |= UInt64(byte & 0x7f) << shift
      if byte & 0x80 == 0 { return value }
      shift += 7
    }
    throw GRPCSchemaError.invalidDescriptor(path: "reflection", message: "Invalid varint")
  }

  private static func encodeVarint(_ value: UInt64) -> Data {
    var value = value
    var output = Data()
    repeat {
      var byte = UInt8(value & 0x7f)
      value >>= 7
      if value != 0 { byte |= 0x80 }
      output.append(byte)
    } while value != 0
    return output
  }

  private static func truncated() -> GRPCSchemaError {
    GRPCSchemaError.invalidDescriptor(path: "reflection", message: "Truncated protobuf message")
  }
}
