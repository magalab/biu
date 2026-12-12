import Foundation

public enum SQLiteResultExporter {
  public static func csv(_ result: SQLiteQueryResult) -> String {
    let rows = [result.columns] + result.rows.map(\.values).map { $0.map(Self.csvValue) }
    return rows.map { $0.map(Self.csvField).joined(separator: ",") }.joined(separator: "\n") + "\n"
  }

  public static func json(_ result: SQLiteQueryResult) throws -> Data {
    let columns = uniqueColumnNames(result.columns)
    let values = result.rows.map { row in
      Dictionary(uniqueKeysWithValues: zip(columns, row.values.map(Self.jsonValue)))
    }
    return try JSONEncoder.prettySorted.encode(values)
  }

  private static func csvValue(_ value: SQLiteValue) -> String {
    switch value {
    case .blob(let data):
      return data.base64EncodedString()
    default:
      return value.copyString
    }
  }

  private static func csvField(_ value: String) -> String {
    guard
      value.contains(",") || value.contains("\n") || value.contains("\r") || value.contains("\"")
    else { return value }
    return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
  }

  private static func jsonValue(_ value: SQLiteValue) -> JSONValue {
    switch value {
    case .null:
      return .null
    case .integer(let value):
      return .integer(value)
    case .real(let value):
      return value.isFinite ? .real(value) : .text(String(value))
    case .text(let value):
      return .text(value)
    case .blob(let value):
      return .text(value.base64EncodedString())
    }
  }

  private static func uniqueColumnNames(_ columns: [String]) -> [String] {
    var counts: [String: Int] = [:]
    return columns.map { column in
      let base = column.isEmpty ? "column" : column
      let count = (counts[base] ?? 0) + 1
      counts[base] = count
      return count == 1 ? base : "\(base)_\(count)"
    }
  }

  private enum JSONValue: Encodable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)

    func encode(to encoder: Encoder) throws {
      var container = encoder.singleValueContainer()
      switch self {
      case .null:
        try container.encodeNil()
      case .integer(let value):
        try container.encode(value)
      case .real(let value):
        try container.encode(value)
      case .text(let value):
        try container.encode(value)
      }
    }
  }
}

extension JSONEncoder {
  fileprivate static var prettySorted: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return encoder
  }
}
