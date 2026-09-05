import Foundation

/// The MQTT packet family that produced a reason code.
public enum MQTTReasonCodeKind: String, Sendable, Hashable {
  case connection
  case subscription
  case publish
  case disconnect
}

/// A protocol-level MQTT reason code kept independent from swift-mqtt's packet types.
public struct MQTTReasonCode: Sendable, Hashable, CustomStringConvertible {
  public let kind: MQTTReasonCodeKind
  public let rawValue: UInt8

  public var name: String {
    Self.name(for: kind, rawValue: rawValue)
  }

  public var isSuccess: Bool {
    rawValue < 128
  }

  public var displayValue: String {
    "\(name) (\(rawValue))"
  }

  public var description: String {
    displayValue
  }

  public init(kind: MQTTReasonCodeKind, rawValue: UInt8) {
    self.kind = kind
    self.rawValue = rawValue
  }

  private static func name(for kind: MQTTReasonCodeKind, rawValue: UInt8) -> String {
    switch kind {
    case .connection:
      switch rawValue {
      case 0: return "Connection accepted"
      case 0x80: return "Unspecified error"
      case 0x81: return "Malformed packet"
      case 0x82: return "Protocol error"
      case 0x83: return "Implementation specific error"
      case 0x84: return "Unsupported protocol version"
      case 0x85: return "Client identifier not valid"
      case 0x86: return "Bad username or password"
      case 0x87: return "Not authorized"
      case 0x88: return "Server unavailable"
      case 0x89: return "Server busy"
      case 0x8A: return "Banned"
      case 0x8C: return "Bad authentication method"
      case 0x90: return "Topic name invalid"
      case 0x95: return "Packet too large"
      case 0x97: return "Quota exceeded"
      case 0x99: return "Payload format invalid"
      case 0x9A: return "Retain not supported"
      case 0x9B: return "QoS not supported"
      case 0x9C: return "Use another server"
      case 0x9D: return "Server moved"
      case 0x9F: return "Connection rate exceeded"
      default: return unknownName(rawValue)
      }
    case .subscription:
      switch rawValue {
      case 0: return "Granted QoS 0"
      case 1: return "Granted QoS 1"
      case 2: return "Granted QoS 2"
      case 0x80: return "Unspecified error"
      case 0x83: return "Implementation specific error"
      case 0x87: return "Not authorized"
      case 0x8F: return "Topic filter invalid"
      case 0x91: return "Packet identifier in use"
      case 0x97: return "Quota exceeded"
      case 0x9E: return "Shared subscriptions not supported"
      case 0xA1: return "Subscription identifiers not supported"
      case 0xA2: return "Wildcard subscriptions not supported"
      default: return unknownName(rawValue)
      }
    case .publish:
      switch rawValue {
      case 0: return "Success"
      case 0x10: return "No matching subscribers"
      case 0x80: return "Unspecified error"
      case 0x83: return "Implementation specific error"
      case 0x87: return "Not authorized"
      case 0x90: return "Topic name invalid"
      case 0x91: return "Packet identifier in use"
      case 0x92: return "Packet identifier not found"
      case 0x97: return "Quota exceeded"
      case 0x99: return "Payload format invalid"
      default: return unknownName(rawValue)
      }
    case .disconnect:
      switch rawValue {
      case 0: return "Normal disconnection"
      case 4: return "Disconnect with will message"
      case 0x80: return "Unspecified error"
      case 0x81: return "Malformed packet"
      case 0x82: return "Protocol error"
      case 0x83: return "Implementation specific error"
      case 0x87: return "Not authorized"
      case 0x89: return "Server busy"
      case 0x8B: return "Server shutting down"
      case 0x8D: return "Keep alive timeout"
      case 0x8E: return "Session taken over"
      case 0x8F: return "Topic filter invalid"
      case 0x90: return "Topic name invalid"
      case 0x93: return "Receive maximum exceeded"
      case 0x94: return "Topic alias invalid"
      case 0x95: return "Packet too large"
      case 0x96: return "Message rate too high"
      case 0x97: return "Quota exceeded"
      case 0x98: return "Administrative action"
      case 0x99: return "Payload format invalid"
      case 0x9A: return "Retain not supported"
      case 0x9B: return "QoS not supported"
      case 0x9C: return "Use another server"
      case 0x9D: return "Server moved"
      case 0x9E: return "Shared subscriptions not supported"
      case 0x9F: return "Connection rate exceeded"
      case 0xA0: return "Maximum connect time exceeded"
      case 0xA1: return "Subscription identifiers not supported"
      case 0xA2: return "Wildcard subscriptions not supported"
      default: return unknownName(rawValue)
      }
    }
  }

  private static func unknownName(_ rawValue: UInt8) -> String {
    let hex = String(rawValue, radix: 16, uppercase: true)
    let paddedHex = hex.count == 1 ? "0\(hex)" : hex
    return "Unknown reason (0x\(paddedHex))"
  }
}

/// A safe, display-ready MQTT 5 property.
///
/// Sensitive binary authentication data and user-property values are redacted by the adapter
/// before they cross the Core/App boundary. The `isSensitive` flag lets clients retain that
/// distinction without ever needing the original value.
public struct MQTTPropertyDetail: Sendable, Hashable, Identifiable {
  public let id: UUID
  public let name: String
  public let value: String
  public let isSensitive: Bool

  public init(name: String, value: String, isSensitive: Bool = false, id: UUID = UUID()) {
    self.id = id
    self.name = name
    self.value = value
    self.isSensitive = isSensitive
  }
}

public struct MQTTConnectionDetails: Sendable, Hashable {
  public let reason: MQTTReasonCode
  public let sessionPresent: Bool
  public let properties: [MQTTPropertyDetail]

  public var reasonCode: UInt8 { reason.rawValue }

  public init(
    reasonCode: UInt8, sessionPresent: Bool, properties: [MQTTPropertyDetail] = []
  ) {
    reason = MQTTReasonCode(kind: .connection, rawValue: reasonCode)
    self.sessionPresent = sessionPresent
    self.properties = properties
  }
}

public struct MQTTPublishDetails: Sendable, Hashable {
  public let reason: MQTTReasonCode
  public let properties: [MQTTPropertyDetail]

  public var reasonCode: UInt8 { reason.rawValue }

  public init(reasonCode: UInt8, properties: [MQTTPropertyDetail] = []) {
    reason = MQTTReasonCode(kind: .publish, rawValue: reasonCode)
    self.properties = properties
  }
}

public enum MQTTDisconnectSource: String, Sendable, Hashable {
  case client
  case server
  case network
  case timeout
  case error
}

public struct MQTTDisconnectDetails: Sendable, Hashable {
  public let source: MQTTDisconnectSource
  public let reason: MQTTReasonCode?
  public let properties: [MQTTPropertyDetail]

  public var reasonCode: UInt8? { reason?.rawValue }

  public init(
    source: MQTTDisconnectSource, reasonCode: UInt8? = nil,
    properties: [MQTTPropertyDetail] = []
  ) {
    self.source = source
    reason = reasonCode.map { MQTTReasonCode(kind: .disconnect, rawValue: $0) }
    self.properties = properties
  }
}
