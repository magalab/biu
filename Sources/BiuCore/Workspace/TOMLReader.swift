import Foundation

/// The small TOML subset used by Biu's workspace files.
struct TOMLReader: Sendable {
  let values: [String: String]
  let sections: [String: [String: String]]
  let arrays: [String: [[String: String]]]

  init(text: String) {
    var root: [String: String] = [:]
    var sections: [String: [String: String]] = [:]
    var arrays: [String: [[String: String]]] = [:]
    var currentSection: String?
    var currentArray: String?
    var currentTable: [String: String] = [:]

    func flushArray() {
      guard let arrayName = currentArray else { return }
      if !currentTable.isEmpty {
        arrays[arrayName, default: []].append(currentTable)
      }
      currentTable = [:]
      currentArray = nil
    }

    for rawLine in text.components(separatedBy: .newlines) {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      if line.isEmpty {
        flushArray()
        continue
      }
      if line.hasPrefix("#") { continue }
      if line.hasPrefix("[[") && line.hasSuffix("]]") {
        flushArray()
        currentSection = nil
        currentArray = String(line.dropFirst(2).dropLast(2))
        continue
      }
      if line.hasPrefix("[") && line.hasSuffix("]") {
        flushArray()
        currentArray = nil
        currentSection = String(line.dropFirst().dropLast())
        sections[currentSection!, default: [:]] = [:]
        continue
      }
      guard let equal = line.firstIndex(of: "=") else { continue }
      let key = Self.parseKey(String(line[..<equal]))
      let rawValue = line[line.index(after: equal)...].trimmingCharacters(in: .whitespaces)
      let value = Self.parseScalar(String(rawValue))
      if currentArray != nil {
        currentTable[key] = value
      } else if let currentSection {
        sections[currentSection, default: [:]][key] = value
      } else {
        root[key] = value
      }
    }
    flushArray()
    self.values = root
    self.sections = sections
    self.arrays = arrays
  }

  func string(_ key: String) -> String? { values[key] }
  func int(_ key: String) -> Int? { values[key].flatMap(Int.init) }
  func uuid(_ key: String) -> UUID? { values[key].flatMap(UUID.init(uuidString:)) }

  func stringArray(_ key: String) -> [String] {
    values[key].map { value in
      value.split(separator: ",").map { item in
        String(item).trimmingCharacters(in: CharacterSet(charactersIn: " []\""))
      }
    } ?? []
  }

  func table(_ name: String) -> [String: String] { sections[name] ?? [:] }
  func arrayTables(_ name: String) -> [[String: String]] { arrays[name] ?? [] }

  private static func parseScalar(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespaces)
    if trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") {
      return String(trimmed.dropFirst().dropLast())
        .replacingOccurrences(of: "\\n", with: "\n")
        .replacingOccurrences(of: "\\r", with: "\r")
        .replacingOccurrences(of: "\\t", with: "\t")
        .replacingOccurrences(of: "\\\"", with: "\"")
        .replacingOccurrences(of: "\\\\", with: "\\")
    }
    if trimmed.hasPrefix("[") { return String(trimmed.dropFirst().dropLast()) }
    return trimmed
  }

  private static func parseKey(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespaces)
    guard trimmed.hasPrefix("\""), trimmed.hasSuffix("\"") else { return trimmed }
    return parseScalar(trimmed)
  }
}
