import Foundation
import GRPCCore
import SwiftProtoReflect

public enum GRPCCodecError: Error, LocalizedError, Sendable {
  case invalidUTF8JSON
  case invalidJSON(String)

  public var errorDescription: String? {
    switch self {
    case .invalidUTF8JSON:
      return "gRPC request JSON is not valid UTF-8"
    case .invalidJSON(let message):
      return "Invalid protobuf JSON: \(message)"
    }
  }
}

public struct GRPCDynamicMessageCodec: Sendable {
  public let registry: TypeRegistry

  public init(registry: TypeRegistry) {
    self.registry = registry
  }

  public func decodeJSON(
    _ json: String, using descriptor: MessageDescriptor
  ) async throws -> DynamicMessage {
    guard let data = json.data(using: .utf8) else {
      throw GRPCCodecError.invalidUTF8JSON
    }
    do {
      return try await JSONDeserializer(
        options: JSONDeserializationOptions(
          ignoreUnknownFields: false, strictTypeValidation: true, typeRegistry: registry)
      ).deserialize(data, using: descriptor)
    } catch {
      throw GRPCCodecError.invalidJSON(error.localizedDescription)
    }
  }

  public func encodeBinary(_ message: DynamicMessage) throws -> Data {
    try BinarySerializer().serialize(message)
  }

  public func decodeBinary(
    _ data: Data, using descriptor: MessageDescriptor
  ) async throws -> DynamicMessage {
    try await BinaryDeserializer(
      options: DeserializationOptions(typeRegistry: registry)
    ).deserialize(data, using: descriptor)
  }

  public func encodeJSON(
    _ message: DynamicMessage, prettyPrinted: Bool = true
  ) async throws -> String {
    let data = try await JSONSerializer(
      options: JSONSerializationOptions(
        prettyPrinted: prettyPrinted, sortJSONObjectKeys: true, typeRegistry: registry)
    ).serialize(message)
    guard let value = String(data: data, encoding: .utf8) else {
      throw GRPCCodecError.invalidUTF8JSON
    }
    return value
  }
}

/// A byte-oriented adapter for GRPCCore.
///
/// GRPCCore's serializer/deserializer protocols are synchronous. The dynamic reflector may need
/// an actor-isolated type registry while decoding nested messages, so the transport carries bytes
/// through GRPCCore and `GRPCDynamicMessageCodec` performs the schema-aware decode after the RPC
/// response is delivered.
public struct GRPCBytesSerializer: MessageSerializer, Sendable {
  public init() {}

  public func serialize<Bytes: GRPCContiguousBytes>(_ message: [UInt8]) throws -> Bytes {
    Bytes(message)
  }
}

public struct GRPCBytesDeserializer: MessageDeserializer, Sendable {
  public init() {}

  public func deserialize<Bytes: GRPCContiguousBytes>(_ serializedMessageBytes: Bytes) throws
    -> [UInt8]
  {
    serializedMessageBytes.withUnsafeBytes { buffer in
      Array(buffer.bindMemory(to: UInt8.self))
    }
  }
}
