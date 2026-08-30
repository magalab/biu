import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2Posix

struct GRPCRawUnaryResult: Sendable {
  let response: Data
  let initialMetadata: Metadata
  let trailingMetadata: Metadata

  init(response: [UInt8], initialMetadata: Metadata, trailingMetadata: Metadata) {
    self.response = Data(response)
    self.initialMetadata = initialMetadata
    self.trailingMetadata = trailingMetadata
  }
}

struct GRPCRawStreamingResult: Sendable {
  let responses: [Data]
  let initialMetadata: Metadata
  let trailingMetadata: Metadata
}

protocol GRPCCallExecutor: Sendable {
  func unary(
    descriptor: MethodDescriptor,
    request: Data,
    metadata: Metadata,
    options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawUnaryResult

  func serverStreaming(
    descriptor: MethodDescriptor,
    request: Data,
    metadata: Metadata,
    options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawStreamingResult

  func bidirectionalStreaming(
    descriptor: MethodDescriptor,
    request: Data,
    metadata: Metadata,
    options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> [Data]
}

struct GRPCNIOCallExecutor: GRPCCallExecutor {
  private let transport: HTTP2ClientTransport.Posix

  init(endpoint: URL) throws {
    let target = ResolvableTargets.DNS(host: endpoint.host ?? "", port: endpoint.port)
    let security: HTTP2ClientTransport.Posix.TransportSecurity =
      endpoint.scheme?.lowercased() == "https" ? .tls : .plaintext
    self.transport = try HTTP2ClientTransport.Posix(
      target: target, transportSecurity: security)
  }

  func unary(
    descriptor: MethodDescriptor,
    request: Data,
    metadata: Metadata,
    options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawUnaryResult {
    var transportOptions = options
    transportOptions.maxResponseMessageBytes = min(
      options.maxResponseMessageBytes ?? max(0, maxResponseBytes), max(0, maxResponseBytes))
    // grpc-swift-nio-transport currently uses maxRequestMessageBytes as the shared inbound and
    // outbound payload limit. Set it to the response limit so the decoder rejects oversized
    // response messages before materializing their payload.
    transportOptions.maxRequestMessageBytes = min(
      options.maxRequestMessageBytes ?? max(0, maxResponseBytes), max(0, maxResponseBytes))
    return try await withGRPCClient(transport: transport) { client in
      try await client.unary(
        request: ClientRequest(message: Array(request), metadata: metadata),
        descriptor: descriptor,
        serializer: GRPCBytesSerializer(),
        deserializer: GRPCBytesDeserializer(),
        options: transportOptions
      ) { response in
        do {
          let message = try response.message
          guard message.count <= max(0, maxResponseBytes) else {
            throw GRPCClientError.responseTooLarge(
              actual: message.count, limit: max(0, maxResponseBytes))
          }
          return GRPCRawUnaryResult(
            response: message,
            initialMetadata: response.metadata,
            trailingMetadata: response.trailingMetadata)
        } catch let error as RPCError {
          throw GRPCClientError.rpcFailure(code: error.code.rawValue, message: error.message)
        }
      }
    }
  }

  func serverStreaming(
    descriptor: MethodDescriptor,
    request: Data,
    metadata: Metadata,
    options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawStreamingResult {
    var transportOptions = options
    transportOptions.maxResponseMessageBytes = min(
      options.maxResponseMessageBytes ?? max(0, maxResponseBytes), max(0, maxResponseBytes))
    transportOptions.maxRequestMessageBytes = min(
      options.maxRequestMessageBytes ?? max(0, maxResponseBytes), max(0, maxResponseBytes))
    return try await withGRPCClient(transport: transport) { client in
      try await client.serverStreaming(
        request: ClientRequest(message: Array(request), metadata: metadata),
        descriptor: descriptor,
        serializer: GRPCBytesSerializer(),
        deserializer: GRPCBytesDeserializer(),
        options: transportOptions
      ) { response in
        var messages = [Data]()
        var trailingMetadata = Metadata()
        var responseBytes = 0
        let responseLimit = max(0, maxResponseBytes)
        do {
          for try await part in response.bodyParts {
            switch part {
            case .message(let bytes):
              let message = Data(bytes)
              let (newTotal, overflow) = responseBytes.addingReportingOverflow(message.count)
              guard !overflow, newTotal <= responseLimit else {
                throw GRPCClientError.responseTooLarge(
                  actual: overflow ? Int.max : newTotal, limit: responseLimit)
              }
              responseBytes = newTotal
              messages.append(message)
            case .trailingMetadata(let metadata):
              trailingMetadata = metadata
            }
          }
        } catch let error as RPCError {
          throw GRPCClientError.rpcFailure(code: error.code.rawValue, message: error.message)
        }
        return GRPCRawStreamingResult(
          responses: messages, initialMetadata: response.metadata,
          trailingMetadata: trailingMetadata)
      }
    }
  }

  func bidirectionalStreaming(
    descriptor: MethodDescriptor,
    request: Data,
    metadata: Metadata,
    options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> [Data] {
    var transportOptions = options
    transportOptions.maxResponseMessageBytes = min(
      options.maxResponseMessageBytes ?? max(0, maxResponseBytes), max(0, maxResponseBytes))
    transportOptions.maxRequestMessageBytes = min(
      options.maxRequestMessageBytes ?? max(0, maxResponseBytes), max(0, maxResponseBytes))
    return try await withGRPCClient(transport: transport) { client in
      try await client.bidirectionalStreaming(
        request: StreamingClientRequest(
          metadata: metadata,
          producer: { writer in try await writer.write(Array(request)) }),
        descriptor: descriptor,
        serializer: GRPCBytesSerializer(),
        deserializer: GRPCBytesDeserializer(),
        options: transportOptions
      ) { response in
        var messages = [Data]()
        var responseBytes = 0
        let responseLimit = max(0, maxResponseBytes)
        for try await part in response.bodyParts {
          switch part {
          case .message(let bytes):
            let message = Data(bytes)
            let (newTotal, overflow) = responseBytes.addingReportingOverflow(message.count)
            guard !overflow, newTotal <= responseLimit else {
              throw GRPCClientError.responseTooLarge(
                actual: overflow ? Int.max : newTotal, limit: responseLimit)
            }
            responseBytes = newTotal
            messages.append(message)
          case .trailingMetadata: break
          }
        }
        return messages
      }
    }
  }
}
