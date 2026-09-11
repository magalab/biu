import BiuCore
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
    maxResponseBytes: Int,
    onMessage: @escaping @Sendable (Data) async throws -> Void
  ) async throws -> GRPCRawStreamingResult

  func clientStreaming(
    descriptor: MethodDescriptor,
    requests: [Data],
    metadata: Metadata,
    options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawUnaryResult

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

  init(transport: HTTP2ClientTransport.Posix) {
    self.transport = transport
  }

  private func withClient<Result: Sendable>(
    _ operation: (GRPCClient<HTTP2ClientTransport.Posix>) async throws -> Result
  ) async throws -> Result {
    do {
      return try await withGRPCClient(transport: transport, handleClient: operation)
    } catch {
      // Deadlines can fail before a response handler runs. Normalize at the call boundary,
      // and preserve task cancellation even when the transport wraps its underlying error.
      try Task.checkCancellation()
      if let rpc = error as? RPCError {
        throw GRPCClientError.rpcFailure(code: rpc.code.rawValue, message: rpc.message)
      }
      throw error
    }
  }

  init(endpoint: URL, customCACertificatePEM: Data? = nil) throws {
    let host = endpoint.host ?? ""
    let defaultPort = Self.defaultPort(for: endpoint)
    let target: any ResolvableTarget
    if Self.isIPv4Literal(host) {
      // Numeric addresses must use the address resolver. Treating an IPv4 literal as a DNS
      // name can leave the NIO transport waiting until the RPC deadline without opening a call.
      target = .ipv4(address: host, port: endpoint.port ?? defaultPort)
    } else if host.contains(":") {
      target = .ipv6(address: host, port: endpoint.port ?? defaultPort)
    } else {
      target = ResolvableTargets.DNS(host: host, port: endpoint.port ?? defaultPort)
    }
    let security: HTTP2ClientTransport.Posix.TransportSecurity
    if endpoint.scheme?.lowercased() == "https" {
      if let customCACertificatePEM {
        security = .tls {
          $0.trustRoots = .certificates([
            .bytes(Array(customCACertificatePEM), format: .pem)
          ])
        }
      } else {
        security = .tls
      }
    } else {
      security = .plaintext
    }
    self.transport = try HTTP2ClientTransport.Posix(
      target: target, transportSecurity: security)
  }

  private static func isIPv4Literal(_ host: String) -> Bool {
    let octets = host.split(separator: ".", omittingEmptySubsequences: false)
    return octets.count == 4 && octets.allSatisfy { UInt8($0) != nil }
  }

  static func defaultPort(for endpoint: URL) -> Int {
    endpoint.scheme?.lowercased() == "https" ? 443 : 80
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
    transportOptions.maxRequestMessageBytes = Self.sharedPayloadLimit(
      options: options, maxResponseBytes: maxResponseBytes)
    return try await withClient { client in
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
    maxResponseBytes: Int,
    onMessage: @escaping @Sendable (Data) async throws -> Void
  ) async throws -> GRPCRawStreamingResult {
    var transportOptions = options
    transportOptions.maxResponseMessageBytes = min(
      options.maxResponseMessageBytes ?? max(0, maxResponseBytes), max(0, maxResponseBytes))
    transportOptions.maxRequestMessageBytes = Self.sharedPayloadLimit(
      options: options, maxResponseBytes: maxResponseBytes)
    return try await withClient { client in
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
              if messages.count < GRPCStreamingLimits.maximumResponseMessages {
                messages.append(message)
                try await onMessage(message)
              } else {
                throw GRPCClientError.responseTooManyMessages(
                  limit: GRPCStreamingLimits.maximumResponseMessages)
              }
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

  func clientStreaming(
    descriptor: MethodDescriptor,
    requests: [Data],
    metadata: Metadata,
    options: CallOptions,
    maxResponseBytes: Int
  ) async throws -> GRPCRawUnaryResult {
    var transportOptions = options
    transportOptions.maxResponseMessageBytes = min(
      options.maxResponseMessageBytes ?? max(0, maxResponseBytes), max(0, maxResponseBytes))
    transportOptions.maxRequestMessageBytes = Self.sharedPayloadLimit(
      options: options, maxResponseBytes: maxResponseBytes)
    return try await withClient { client in
      try await client.clientStreaming(
        request: StreamingClientRequest(
          metadata: metadata,
          producer: { writer in
            for request in requests {
              try await writer.write(Array(request))
            }
          }),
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
    transportOptions.maxRequestMessageBytes = Self.sharedPayloadLimit(
      options: options, maxResponseBytes: maxResponseBytes)
    return try await withClient { client in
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
            guard messages.count < GRPCStreamingLimits.maximumResponseMessages else {
              throw GRPCClientError.responseTooManyMessages(
                limit: GRPCStreamingLimits.maximumResponseMessages)
            }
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

  /// grpc-swift-nio-transport currently applies maxRequestMessageBytes to both inbound and
  /// outbound payloads. Use the larger configured request/response limit so a large request is
  /// not rejected merely because the caller wants a smaller response limit.
  static func sharedPayloadLimit(options: CallOptions, maxResponseBytes: Int) -> Int {
    max(
      max(0, options.maxRequestMessageBytes ?? 0),
      max(0, maxResponseBytes))
  }
}
