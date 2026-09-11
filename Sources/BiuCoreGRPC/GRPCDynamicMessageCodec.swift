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
      guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw GRPCCodecError.invalidJSON("A protobuf message must be a JSON object")
      }
      // Keep this pass for stable field-path diagnostics. The strict protobuf deserializer below
      // remains the final authority for wire-compatible JSON semantics.
      try await validateJSONObject(object, using: descriptor, path: descriptor.fullName)
      return try await JSONDeserializer(
        options: JSONDeserializationOptions(
          ignoreUnknownFields: false, strictTypeValidation: true, typeRegistry: registry)
      ).deserialize(data, using: descriptor)
    } catch let error as GRPCCodecError {
      throw error
    } catch {
      throw GRPCCodecError.invalidJSON(error.localizedDescription)
    }
  }

  private func validateJSONObject(
    _ object: [String: Any], using descriptor: MessageDescriptor, path: String
  ) async throws {
    var seenFields: [Int: String] = [:]
    var seenOneofs: [Int: String] = [:]
    let fields = descriptor.allFields() + Array(descriptor.extensions.values)

    for (jsonName, value) in object {
      guard
        let field = fields.first(where: {
          $0.name == jsonName || $0.jsonName == jsonName
        })
      else {
        throw GRPCCodecError.invalidJSON(
          "Unknown field '\(jsonName)' in message '\(descriptor.fullName)'"
        )
      }

      if let previousName = seenFields[field.number], previousName != jsonName {
        throw GRPCCodecError.invalidJSON(
          "Field '\(field.name)' was specified more than once in message '\(descriptor.fullName)'"
        )
      }
      seenFields[field.number] = jsonName

      if let oneofIndex = field.oneofIndex, !(value is NSNull) {
        if let previousName = seenOneofs[oneofIndex], previousName != field.name {
          let oneofName = descriptor.oneof(at: oneofIndex)?.name ?? "oneof \(oneofIndex)"
          throw GRPCCodecError.invalidJSON(
            "Fields '\(previousName)' and '\(field.name)' cannot both be set in oneof '\(oneofName)'"
          )
        }
        seenOneofs[oneofIndex] = field.name
      }

      try await validateFieldValue(
        value, field: field, path: "\(path).\(field.name)")
    }
  }

  private func validateFieldValue(
    _ value: Any, field: FieldDescriptor, path: String
  ) async throws {
    // Let the upstream JSON mapper apply its documented null handling, including WKT values.
    if value is NSNull {
      return
    }

    if field.isMap {
      guard let object = value as? [String: Any] else {
        throw invalidType(path: path, expected: "object")
      }
      guard let valueField = field.mapEntryInfo?.valueFieldInfo else {
        throw invalidType(path: path, expected: "map")
      }
      for (key, mapValue) in object {
        try await validateMapValue(
          mapValue, field: valueField, path: "\(path)[\(key)]")
      }
      return
    }

    if field.isRepeated {
      guard let array = value as? [Any] else {
        throw invalidType(path: path, expected: "array")
      }
      for (index, item) in array.enumerated() {
        try await validateScalarOrMessage(
          item, type: field.type, typeName: field.typeName,
          path: "\(path)[\(index)]")
      }
      return
    }

    try await validateScalarOrMessage(
      value, type: field.type, typeName: field.typeName, path: path)
  }

  private func validateMapValue(
    _ value: Any, field: ValueFieldInfo, path: String
  ) async throws {
    try await validateScalarOrMessage(
      value, type: field.type, typeName: field.typeName, path: path)
  }

  private func validateScalarOrMessage(
    _ value: Any, type: FieldType, typeName: String?, path: String
  ) async throws {
    switch type {
    case .double, .float:
      guard isJSONNumber(value) || value is String else {
        throw invalidType(path: path, expected: "number or string")
      }
    case .int32, .int64, .sint32, .sint64, .fixed32, .fixed64, .sfixed32, .sfixed64,
      .uint32, .uint64:
      guard isJSONInteger(value) || value is String else {
        throw invalidType(path: path, expected: "integer or decimal string")
      }
    case .bool:
      guard isJSONBoolean(value) else {
        throw invalidType(path: path, expected: "boolean")
      }
    case .string, .bytes:
      guard value is String else {
        throw invalidType(path: path, expected: "string")
      }
    case .enum:
      guard value is String || isJSONInteger(value) else {
        throw invalidType(path: path, expected: "enum name or integer")
      }
    case .message, .group:
      guard let typeName else {
        throw invalidType(path: path, expected: "message object")
      }
      if Self.isWellKnownJSONValue(typeName: typeName) {
        try validateWellKnownJSONValue(value, typeName: typeName, path: path)
        return
      }
      guard let object = value as? [String: Any] else {
        throw invalidType(path: path, expected: "message object")
      }
      let normalizedTypeName = typeName.trimmingCharacters(in: CharacterSet(charactersIn: "."))
      guard let descriptor = await registry.findMessage(named: normalizedTypeName) else {
        throw GRPCCodecError.invalidJSON(
          "Message type '\(normalizedTypeName)' for field '\(path)' is not in the schema registry"
        )
      }
      try await validateJSONObject(object, using: descriptor, path: path)
    }
  }

  private func validateWellKnownJSONValue(
    _ value: Any, typeName: String, path: String
  ) throws {
    let normalized = typeName.trimmingCharacters(in: CharacterSet(charactersIn: "."))
    switch normalized {
    case "google.protobuf.Any", "google.protobuf.Struct":
      guard value is [String: Any] else { throw invalidType(path: path, expected: "object") }
    case "google.protobuf.Timestamp", "google.protobuf.Duration", "google.protobuf.FieldMask",
      "google.protobuf.StringValue", "google.protobuf.BytesValue":
      guard value is String else { throw invalidType(path: path, expected: "string") }
    case "google.protobuf.ListValue":
      guard value is [Any] else { throw invalidType(path: path, expected: "array") }
    case "google.protobuf.DoubleValue", "google.protobuf.FloatValue":
      guard isJSONNumber(value) || value is String else {
        throw invalidType(path: path, expected: "number or string")
      }
    case "google.protobuf.Int32Value", "google.protobuf.Int64Value",
      "google.protobuf.UInt32Value", "google.protobuf.UInt64Value":
      guard isJSONInteger(value) || value is String else {
        throw invalidType(path: path, expected: "integer or decimal string")
      }
    case "google.protobuf.BoolValue":
      guard isJSONBoolean(value) else { throw invalidType(path: path, expected: "boolean") }
    case "google.protobuf.Value":
      break
    default:
      break
    }
  }

  private func invalidType(path: String, expected: String) -> GRPCCodecError {
    GRPCCodecError.invalidJSON("Field '\(path)' must be a \(expected)")
  }

  private func isJSONNumber(_ value: Any) -> Bool {
    guard let number = value as? NSNumber else { return false }
    return !isJSONBoolean(number) && number.doubleValue.isFinite
  }

  private func isJSONInteger(_ value: Any) -> Bool {
    guard isJSONNumber(value), let number = value as? NSNumber else { return false }
    return number.doubleValue.rounded() == number.doubleValue
  }

  private func isJSONBoolean(_ value: Any) -> Bool {
    guard let number = value as? NSNumber else { return false }
    #if canImport(CoreFoundation)
      return CFGetTypeID(number) == CFBooleanGetTypeID()
    #else
      return String(cString: number.objCType) == "c"
    #endif
  }

  private static func isWellKnownJSONValue(typeName: String) -> Bool {
    let normalized = typeName.trimmingCharacters(in: CharacterSet(charactersIn: "."))
    return [
      "google.protobuf.Any", "google.protobuf.Timestamp", "google.protobuf.Duration",
      "google.protobuf.FieldMask", "google.protobuf.Struct", "google.protobuf.Value",
      "google.protobuf.ListValue", "google.protobuf.DoubleValue", "google.protobuf.FloatValue",
      "google.protobuf.Int64Value", "google.protobuf.UInt64Value", "google.protobuf.Int32Value",
      "google.protobuf.UInt32Value", "google.protobuf.BoolValue", "google.protobuf.StringValue",
      "google.protobuf.BytesValue",
    ].contains(normalized)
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
