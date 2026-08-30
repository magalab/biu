import BiuCore
import Foundation
import GRPCCore

public struct GRPCMetadataItem: Sendable, Hashable {
  public let name: String
  public let value: String
  public let isBinary: Bool

  public init(name: String, value: String, isBinary: Bool = false) {
    self.name = name
    self.value = value
    self.isBinary = isBinary
  }
}

public struct GRPCUnaryResult: Sendable {
  public let responseBytes: Data
  public let responseJSON: String
  public let initialMetadata: [GRPCMetadataItem]
  public let trailingMetadata: [GRPCMetadataItem]
  public let duration: Duration

  public init(
    responseBytes: Data,
    responseJSON: String,
    initialMetadata: [GRPCMetadataItem],
    trailingMetadata: [GRPCMetadataItem],
    duration: Duration
  ) {
    self.responseBytes = responseBytes
    self.responseJSON = responseJSON
    self.initialMetadata = initialMetadata
    self.trailingMetadata = trailingMetadata
    self.duration = duration
  }
}

public struct GRPCStreamingResult: Sendable {
  public let responseMessages: [(bytes: Data, json: String)]
  public let initialMetadata: [GRPCMetadataItem]
  public let trailingMetadata: [GRPCMetadataItem]
  public let duration: Duration

  public init(
    responseMessages: [(bytes: Data, json: String)],
    initialMetadata: [GRPCMetadataItem], trailingMetadata: [GRPCMetadataItem], duration: Duration
  ) {
    self.responseMessages = responseMessages
    self.initialMetadata = initialMetadata
    self.trailingMetadata = trailingMetadata
    self.duration = duration
  }
}

public enum GRPCClientError: Error, LocalizedError, Sendable {
  case invalidEndpoint(String)
  case invalidMetadata(String)
  case unsupportedProxy
  case unsupportedCallType(GRPCCallType)
  case timeout
  case responseTooLarge(actual: Int, limit: Int)
  case rpcFailure(code: Int, message: String)

  public var errorDescription: String? {
    switch self {
    case .invalidEndpoint(let endpoint):
      return "Invalid gRPC endpoint '\(endpoint)'"
    case .invalidMetadata(let message):
      return "Invalid gRPC metadata: \(message)"
    case .unsupportedProxy:
      return "gRPC requests do not support the configured workspace proxy"
    case .unsupportedCallType(let callType):
      return "This gRPC client does not support \(callType.rawValue) calls yet"
    case .timeout:
      return "gRPC request timed out"
    case .responseTooLarge(let actual, let limit):
      return "gRPC response is too large (\(actual) bytes; limit is \(limit) bytes)"
    case .rpcFailure(let code, let message):
      return "gRPC failed with status \(code): \(message)"
    }
  }
}

public struct GRPCDynamicClient: Sendable {
  private let codec: GRPCDynamicMessageCodec
  private let executorFactory: @Sendable (URL) throws -> any GRPCCallExecutor

  public init(codec: GRPCDynamicMessageCodec) {
    self.init(codec: codec, executorFactory: { try GRPCNIOCallExecutor(endpoint: $0) })
  }

  init(
    codec: GRPCDynamicMessageCodec,
    executorFactory: @escaping @Sendable (URL) throws -> any GRPCCallExecutor
  ) {
    self.codec = codec
    self.executorFactory = executorFactory
  }

  public func unary(
    endpoint: URL,
    method: GRPCMethodDescriptor,
    requestJSON: String,
    metadata fields: [GRPCMetadataField] = [],
    deadlineMilliseconds: Int? = nil,
    maxResponseBytes: Int = 10 * 1024 * 1024
  ) async throws -> GRPCUnaryResult {
    guard let scheme = endpoint.scheme?.lowercased(), ["http", "https"].contains(scheme),
      let host = endpoint.host, !host.isEmpty
    else {
      throw GRPCClientError.invalidEndpoint(endpoint.absoluteString)
    }
    guard method.callType == .unary else {
      throw GRPCClientError.unsupportedCallType(method.callType)
    }

    let message = try await codec.decodeJSON(requestJSON, using: method.requestDescriptor)
    let requestBytes = try codec.encodeBinary(message)
    let requestMetadata = try makeMetadata(fields)
    let responseLimit = max(0, maxResponseBytes)
    var options = CallOptions.defaults
    if let deadlineMilliseconds {
      options.timeout = .milliseconds(deadlineMilliseconds)
    }
    options.maxResponseMessageBytes = responseLimit
    let descriptor = MethodDescriptor(
      fullyQualifiedService: method.serviceName, method: method.methodName, type: .unary)
    let startedAt = ContinuousClock.now
    let rawResult = try await executorFactory(endpoint).unary(
      descriptor: descriptor,
      request: requestBytes,
      metadata: requestMetadata,
      options: options,
      maxResponseBytes: responseLimit)
    guard rawResult.response.count <= responseLimit else {
      throw GRPCClientError.responseTooLarge(
        actual: rawResult.response.count, limit: responseLimit)
    }
    let responseMessage = try await codec.decodeBinary(
      rawResult.response, using: method.responseDescriptor)
    let responseJSON = try await codec.encodeJSON(responseMessage)
    return GRPCUnaryResult(
      responseBytes: rawResult.response,
      responseJSON: responseJSON,
      initialMetadata: makeMetadataItems(rawResult.initialMetadata),
      trailingMetadata: makeMetadataItems(rawResult.trailingMetadata),
      duration: startedAt.duration(to: .now))
  }

  public func serverStreaming(
    endpoint: URL,
    method: GRPCMethodDescriptor,
    requestJSON: String,
    metadata fields: [GRPCMetadataField] = [],
    deadlineMilliseconds: Int? = nil,
    maxResponseBytes: Int = 10 * 1024 * 1024
  ) async throws -> GRPCStreamingResult {
    guard let scheme = endpoint.scheme?.lowercased(), ["http", "https"].contains(scheme),
      let host = endpoint.host, !host.isEmpty
    else {
      throw GRPCClientError.invalidEndpoint(endpoint.absoluteString)
    }
    guard method.callType == .serverStreaming else {
      throw GRPCClientError.unsupportedCallType(method.callType)
    }

    let message = try await codec.decodeJSON(requestJSON, using: method.requestDescriptor)
    let requestBytes = try codec.encodeBinary(message)
    let requestMetadata = try makeMetadata(fields)
    let responseLimit = max(0, maxResponseBytes)
    var options = CallOptions.defaults
    if let deadlineMilliseconds {
      options.timeout = .milliseconds(deadlineMilliseconds)
    }
    options.maxResponseMessageBytes = responseLimit
    let descriptor = MethodDescriptor(
      fullyQualifiedService: method.serviceName, method: method.methodName, type: .serverStreaming)
    let startedAt = ContinuousClock.now
    let rawResult = try await executorFactory(endpoint).serverStreaming(
      descriptor: descriptor,
      request: requestBytes,
      metadata: requestMetadata,
      options: options,
      maxResponseBytes: responseLimit)
    var responseBytes = 0
    for response in rawResult.responses {
      let (newTotal, overflow) = responseBytes.addingReportingOverflow(response.count)
      guard !overflow, newTotal <= responseLimit else {
        throw GRPCClientError.responseTooLarge(
          actual: overflow ? Int.max : newTotal, limit: responseLimit)
      }
      responseBytes = newTotal
    }
    let responseMessages = try await rawResult.responses.asyncMap { bytes in
      let message = try await codec.decodeBinary(bytes, using: method.responseDescriptor)
      return (bytes: bytes, json: try await codec.encodeJSON(message))
    }
    return GRPCStreamingResult(
      responseMessages: responseMessages,
      initialMetadata: makeMetadataItems(rawResult.initialMetadata),
      trailingMetadata: makeMetadataItems(rawResult.trailingMetadata),
      duration: startedAt.duration(to: .now))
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
          throw GRPCClientError.invalidMetadata(
            "binary value for '\(field.name)' must be base64")
        }
        metadata.addBinary(Array(data), forKey: field.name)
      } else {
        guard !field.value.contains("\r"), !field.value.contains("\n") else {
          throw GRPCClientError.invalidMetadata("values cannot contain newlines")
        }
        metadata.addString(field.value, forKey: field.name)
      }
    }
    return metadata
  }

  private func makeMetadataItems(_ metadata: Metadata) -> [GRPCMetadataItem] {
    metadata.map { key, value in
      switch value {
      case .string(let string):
        return GRPCMetadataItem(name: key, value: string)
      case .binary(let bytes):
        return GRPCMetadataItem(
          name: key, value: Data(bytes).base64EncodedString(), isBinary: true)
      }
    }
  }
}

extension Array where Element: Sendable {
  fileprivate func asyncMap<T: Sendable>(_ transform: @Sendable (Element) async throws -> T)
    async throws -> [T]
  {
    var result = [T]()
    result.reserveCapacity(count)
    for element in self {
      result.append(try await transform(element))
    }
    return result
  }
}
