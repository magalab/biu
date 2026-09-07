import Foundation

/// Filters the already-redacted messages held by an MQTT session.
public struct MQTTMessageFilter: Sendable, Hashable {
  public var query: String

  public init(query: String = "") {
    self.query = query
  }

  public func matches(_ message: MQTTMessage) -> Bool {
    let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return true }
    let normalizedQuery = query.lowercased(with: Locale(identifier: "en_US_POSIX"))
    let payload = mqttPayloadRepresentation(message.payload)

    if normalizedQuery.hasPrefix("payload:") {
      return mqttContainsCaseInsensitive(
        payload.value, query: String(query.dropFirst("payload:".count)))
    }
    if normalizedQuery.hasPrefix("topic:") {
      return mqttContainsCaseInsensitive(
        message.topic ?? "", query: String(query.dropFirst("topic:".count)))
    }

    // Metadata keywords are intentionally handled separately from free-text payload matching.
    // Otherwise a payload containing "retain" would be indistinguishable from the retain flag.
    switch normalizedQuery {
    case "incoming", "outgoing", "system":
      return message.direction.rawValue == normalizedQuery
    case "utf8", "base64":
      return payload.encoding == normalizedQuery
    case "qos":
      return message.qos != nil
    case "retain", "retain:true":
      return message.retain
    case "no retain", "retain:false":
      return !message.retain
    default:
      if let qos = Int(normalizedQuery.dropFirst(4)), normalizedQuery.hasPrefix("qos ") {
        return message.qos?.rawValue == qos
      }
      if let qos = Int(normalizedQuery.dropFirst(4)), normalizedQuery.hasPrefix("qos:") {
        return message.qos?.rawValue == qos
      }
    }

    let fields = [
      message.direction.rawValue,
      message.topic ?? "",
      payload.value,
      message.errorMessage ?? "",
    ]
    return fields.contains { mqttContainsCaseInsensitive($0, query: query) }
  }

  public func filter(_ messages: [MQTTMessage]) -> [MQTTMessage] {
    messages.filter(matches)
  }
}

/// Exports messages that have already passed through the session's redaction boundary.
///
/// Callers must not pass raw MQTT payloads when those payloads contain known secrets. The App
/// session service owns redaction; this type only provides deterministic serialization.
public enum MQTTMessageExporter {
  public static func csv(_ messages: [MQTTMessage]) -> String {
    let header = [
      "id", "timestamp", "direction", "topic", "qos", "retain", "payload_encoding", "payload",
      "error",
    ]
    let rows = messages.map { message in
      let payload = mqttPayloadRepresentation(message.payload)
      return [
        message.id.uuidString.lowercased(),
        iso8601(message.timestamp),
        message.direction.rawValue,
        message.topic ?? "",
        message.qos.map { String($0.rawValue) } ?? "",
        message.retain ? "true" : "false",
        payload.encoding,
        payload.value,
        message.errorMessage ?? "",
      ]
    }
    let content =
      ([header] + rows)
      .map { $0.map(csvField).joined(separator: ",") }
      .joined(separator: "\r\n")
      + "\r\n"
    return "\u{FEFF}" + content
  }

  public static func json(_ messages: [MQTTMessage]) throws -> Data {
    let values = messages.map { message in
      let payload = mqttPayloadRepresentation(message.payload)
      return JSONMessage(
        id: message.id.uuidString.lowercased(),
        timestamp: iso8601(message.timestamp),
        direction: message.direction.rawValue,
        topic: message.topic,
        qos: message.qos?.rawValue,
        retain: message.retain,
        payloadEncoding: payload.encoding,
        payload: payload.value,
        error: message.errorMessage)
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try encoder.encode(values)
  }

  private struct JSONMessage: Encodable {
    let id: String
    let timestamp: String
    let direction: String
    let topic: String?
    let qos: Int?
    let retain: Bool
    let payloadEncoding: String
    let payload: String
    let error: String?

    private enum CodingKeys: String, CodingKey {
      case id
      case timestamp
      case direction
      case topic
      case qos
      case retain
      case payloadEncoding = "payload_encoding"
      case payload
      case error
    }
  }

  private static func iso8601(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: date)
  }

  private static func csvField(_ value: String) -> String {
    guard
      value.contains(",") || value.contains("\n") || value.contains("\r") || value.contains("\"")
        || value.unicodeScalars.contains(where: { scalar in
          scalar.value == 0x85 || scalar.value == 0x2028 || scalar.value == 0x2029
        })
    else { return value }
    return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
  }
}

private func mqttPayloadRepresentation(_ payload: Data) -> (encoding: String, value: String) {
  guard let text = String(data: payload, encoding: .utf8), mqttIsSafeText(text) else {
    return ("base64", payload.base64EncodedString())
  }
  return ("utf8", text)
}

private func mqttIsSafeText(_ text: String) -> Bool {
  !text.unicodeScalars.contains { scalar in
    switch scalar.value {
    case 0...8, 11...12, 14...31, 127, 0x85, 0x2028, 0x2029:
      return true
    default:
      return false
    }
  }
}

private func mqttContainsCaseInsensitive(_ value: String, query: String) -> Bool {
  value.range(
    of: query, options: [.caseInsensitive], range: nil,
    locale: Locale(identifier: "en_US_POSIX")) != nil
}
