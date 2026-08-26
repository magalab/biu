import Foundation

public struct SSEParser: Sendable {
  public let maximumLineBytes: Int
  public let maximumEventBytes: Int
  private var lineBytes: [UInt8] = []
  private var pendingCarriageReturn = false
  private var firstLine = true
  private var eventName = ""
  private var dataLines: [String] = []
  private var pendingEventBytes = 0
  private var lastEventID: String?
  private var hasPendingEventID = false

  public init(maximumLineBytes: Int = 1 * 1024 * 1024, maximumEventBytes: Int = 5 * 1024 * 1024) {
    self.maximumLineBytes = max(1, maximumLineBytes)
    self.maximumEventBytes = max(1, maximumEventBytes)
  }

  public mutating func feed(
    _ data: Data, receivedAt: Date = .now
  ) throws -> [SSEParserOutput] {
    var output: [SSEParserOutput] = []
    output.reserveCapacity(2)
    for byte in data {
      output += try feed(byte, receivedAt: receivedAt)
    }
    return output
  }

  public mutating func finish(receivedAt: Date = .now) throws -> [SSEParserOutput] {
    var output: [SSEParserOutput] = []
    if pendingCarriageReturn {
      pendingCarriageReturn = false
    }
    if !lineBytes.isEmpty {
      output += try processLine(receivedAt: receivedAt)
    }
    return output
  }

  mutating func feed(_ byte: UInt8, receivedAt: Date) throws -> [SSEParserOutput] {
    if pendingCarriageReturn {
      pendingCarriageReturn = false
      if byte == 0x0A { return [] }
    }
    switch byte {
    case 0x0D:
      pendingCarriageReturn = true
      return try processLine(receivedAt: receivedAt)
    case 0x0A:
      return try processLine(receivedAt: receivedAt)
    default:
      guard lineBytes.count < maximumLineBytes else {
        throw BiuError.classified(.parse, "SSE line exceeds the maximum size")
      }
      lineBytes.append(byte)
      return []
    }
  }

  private mutating func processLine(receivedAt: Date) throws -> [SSEParserOutput] {
    defer {
      lineBytes.removeAll(keepingCapacity: true)
      firstLine = false
    }
    guard var line = String(data: Data(lineBytes), encoding: .utf8) else {
      throw BiuError.classified(.parse, "SSE stream contains invalid UTF-8")
    }
    if firstLine, line.hasPrefix("\u{FEFF}") {
      line.removeFirst()
    }
    if line.isEmpty {
      return dispatch(receivedAt: receivedAt)
    }
    if line.first == ":" { return [] }

    let field: String
    let value: String
    if let colon = line.firstIndex(of: ":") {
      field = String(line[..<colon])
      var start = line.index(after: colon)
      if start < line.endIndex, line[start] == " " { start = line.index(after: start) }
      value = String(line[start...])
    } else {
      field = line
      value = ""
    }
    switch field {
    case "event":
      eventName = value
    case "data":
      let newEventBytes = pendingEventBytes + value.utf8.count + 1
      guard newEventBytes <= maximumEventBytes else {
        throw BiuError.classified(.parse, "SSE event exceeds the maximum size")
      }
      dataLines.append(value)
      pendingEventBytes = newEventBytes
    case "id":
      if !value.unicodeScalars.contains(where: { $0.value == 0 }) {
        lastEventID = value
        hasPendingEventID = true
      }
    case "retry":
      guard !value.isEmpty, value.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }),
        let milliseconds = Int(value)
      else { return [] }
      return [.retry(milliseconds: milliseconds)]
    default:
      break
    }
    return []
  }

  private mutating func dispatch(receivedAt: Date) -> [SSEParserOutput] {
    guard !dataLines.isEmpty else {
      eventName = ""
      let output = hasPendingEventID ? [SSEParserOutput.lastEventID(lastEventID)] : []
      hasPendingEventID = false
      pendingEventBytes = 0
      return output
    }
    let event = SSEParsedEvent(
      event: eventName.isEmpty ? "message" : eventName,
      data: dataLines.joined(separator: "\n"), id: lastEventID, receivedAt: receivedAt)
    eventName = ""
    dataLines.removeAll(keepingCapacity: true)
    pendingEventBytes = 0
    hasPendingEventID = false
    return [.event(event)]
  }
}
