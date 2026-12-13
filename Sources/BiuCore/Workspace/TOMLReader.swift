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
        let sectionName = String(line.dropFirst().dropLast())
        currentSection = sectionName
        if sections[sectionName] == nil {
          sections[sectionName] = [:]
        }
        continue
      }
      guard let equal = Self.findKeyValueSeparator(in: line) else { continue }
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
    Self.parseArray(values[key])
  }

  func table(_ name: String) -> [String: String] { sections[name] ?? [:] }
  func arrayTables(_ name: String) -> [[String: String]] { arrays[name] ?? [] }

  func tableString(_ tableName: String, _ key: String) -> String? {
    sections[tableName]?[key]
  }

  func tableInt(_ tableName: String, _ key: String) -> Int? {
    tableString(tableName, key).flatMap(Int.init)
  }

  func tableStringArray(_ tableName: String, _ key: String) -> [String] {
    Self.parseArray(tableString(tableName, key))
  }

  private static func parseScalar(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespaces)
    if trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") {
      let contents = trimmed.dropFirst().dropLast()
      var result = ""
      var isEscaped = false
      for character in contents {
        if isEscaped {
          switch character {
          case "n": result.append("\n")
          case "r": result.append("\r")
          case "t": result.append("\t")
          case "\"": result.append("\"")
          case "\\": result.append("\\")
          default:
            result.append("\\")
            result.append(character)
          }
          isEscaped = false
        } else if character == "\\" {
          isEscaped = true
        } else {
          result.append(character)
        }
      }
      if isEscaped { result.append("\\") }
      return result
    }
    if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
      return String(trimmed.dropFirst().dropLast())
    }
    return trimmed
  }

  private static func findKeyValueSeparator(in line: String) -> String.Index? {
    var inQuotes = false
    var isEscaped = false
    for index in line.indices {
      let character = line[index]
      if inQuotes {
        if isEscaped {
          isEscaped = false
        } else if character == "\\" {
          isEscaped = true
        } else if character == "\"" {
          inQuotes = false
        }
      } else if character == "\"" {
        inQuotes = true
      } else if character == "=" {
        return index
      }
    }
    return nil
  }

  private static func parseKey(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespaces)
    guard trimmed.hasPrefix("\""), trimmed.hasSuffix("\"") else { return trimmed }
    return parseScalar(trimmed)
  }

  private static func parseArray(_ raw: String?) -> [String] {
    guard let raw else { return [] }
    let trimmed = raw.trimmingCharacters(in: .whitespaces)
    let content: Substring
    if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
      content = trimmed.dropFirst().dropLast()
    } else {
      content = trimmed[...]
    }

    var items = [String]()
    var current = ""
    var inQuotes = false
    var isEscaped = false
    for character in content {
      if inQuotes {
        current.append(character)
        if isEscaped {
          isEscaped = false
        } else if character == "\\" {
          isEscaped = true
        } else if character == "\"" {
          inQuotes = false
        }
      } else if character == "\"" {
        inQuotes = true
        current.append(character)
      } else if character == "," {
        items.append(current)
        current = ""
      } else {
        current.append(character)
      }
    }
    items.append(current)

    return items.compactMap { item in
      let value = parseScalar(item)
      return value.isEmpty ? nil : value
    }
  }
}
