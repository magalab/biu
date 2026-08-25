import Foundation

public enum JSONBuilderValueType: String, CaseIterable, Codable, Hashable, Sendable {
  case string
  case number
  case boolean
  case null
  case object
  case array
}

public struct JSONBuilderItem: Identifiable, Codable, Hashable, Sendable {
  public let id: UUID
  public var key: String
  public var value: String
  public var type: JSONBuilderValueType
  public var children: [JSONBuilderItem]

  public init(
    id: UUID = BiuID.uuidv7(), key: String, value: String,
    type: JSONBuilderValueType = .string, children: [JSONBuilderItem] = []
  ) {
    self.id = id
    self.key = key
    self.value = value
    self.type = type
    self.children = children
  }

  private enum CodingKeys: String, CodingKey {
    case id, key, value, type, children
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    key = try container.decode(String.self, forKey: .key)
    value = try container.decode(String.self, forKey: .value)
    type = try container.decode(JSONBuilderValueType.self, forKey: .type)
    children = try container.decodeIfPresent([JSONBuilderItem].self, forKey: .children) ?? []
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encode(key, forKey: .key)
    try container.encode(value, forKey: .value)
    try container.encode(type, forKey: .type)
    try container.encode(children, forKey: .children)
  }
}

public struct JSONBodyBuilder: Sendable {
  public init() {}

  public func parse(_ text: String) -> [JSONBuilderItem]? {
    guard let data = text.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data),
      let dictionary = object as? [String: Any]
    else { return nil }

    return parseObject(dictionary)
  }

  public func render(_ items: [JSONBuilderItem]) -> String? {
    guard let object = renderObject(items),
      let data = try? JSONSerialization.data(
        withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    else { return nil }
    return String(data: data, encoding: .utf8)
  }

  private func parseObject(_ dictionary: [String: Any]) -> [JSONBuilderItem]? {
    let items = dictionary.keys.sorted().compactMap { key -> JSONBuilderItem? in
      guard let value = dictionary[key] else { return nil }
      if let string = value as? String {
        return JSONBuilderItem(key: key, value: string, type: .string)
      }
      if value is NSNull {
        return JSONBuilderItem(key: key, value: "", type: .null)
      }
      if let nested = value as? [String: Any], let children = parseObject(nested) {
        return JSONBuilderItem(key: key, value: "", type: .object, children: children)
      }
      if let array = value as? [Any],
        let data = try? JSONSerialization.data(
          withJSONObject: array, options: [.prettyPrinted, .sortedKeys]),
        let text = String(data: data, encoding: .utf8)
      {
        return JSONBuilderItem(key: key, value: text, type: .array)
      }
      guard let number = value as? NSNumber else { return nil }
      let typeName = String(cString: number.objCType)
      if typeName == "c" || typeName == "B" {
        return JSONBuilderItem(
          key: key, value: number.boolValue ? "true" : "false", type: .boolean)
      }
      return JSONBuilderItem(key: key, value: number.stringValue, type: .number)
    }
    return items.count == dictionary.count ? items : nil
  }

  private func renderObject(_ items: [JSONBuilderItem]) -> [String: Any]? {
    var object: [String: Any] = [:]
    for item in items {
      guard !item.key.isEmpty else { return nil }
      switch item.type {
      case .string:
        object[item.key] = item.value
      case .number:
        guard
          let number = try? JSONSerialization.jsonObject(
            with: Data(item.value.utf8), options: [.fragmentsAllowed]),
          let number = number as? NSNumber
        else { return nil }
        object[item.key] = number
      case .boolean:
        guard item.value == "true" || item.value == "false" else { return nil }
        object[item.key] = item.value == "true"
      case .null:
        object[item.key] = NSNull()
      case .object:
        guard let nested = renderObject(item.children) else { return nil }
        object[item.key] = nested
      case .array:
        guard let data = item.value.data(using: .utf8),
          let array = try? JSONSerialization.jsonObject(with: data),
          let array = array as? [Any]
        else { return nil }
        object[item.key] = array
      }
    }
    return object
  }
}
