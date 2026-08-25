import Foundation

enum ResponsePresentationFormatter {
  static func duration(_ duration: Duration) -> String {
    let components = duration.components
    let milliseconds =
      Double(components.seconds) * 1_000
      + Double(components.attoseconds) / 1_000_000_000_000_000
    return String(format: "%.0f ms", max(0, milliseconds))
  }

  static func jsonTree(_ value: Any, key: String = "root", pointer: String = "") -> JSONTreeNode {
    if let object = value as? [String: Any] {
      let children = object.keys.sorted().map { childKey in
        let childPointer =
          pointer + "/"
          + childKey.replacingOccurrences(of: "~", with: "~0")
          .replacingOccurrences(of: "/", with: "~1")
        return jsonTree(object[childKey] as Any, key: childKey, pointer: childPointer)
      }
      return JSONTreeNode(
        key: key, value: "{" + String(children.count) + "}", pointer: pointer,
        children: children)
    }
    if let array = value as? [Any] {
      let children = array.enumerated().map { index, child in
        jsonTree(child, key: "[" + String(index) + "]", pointer: pointer + "/" + String(index))
      }
      return JSONTreeNode(
        key: key, value: "[" + String(children.count) + "]", pointer: pointer,
        children: children)
    }
    if value is NSNull { return JSONTreeNode(key: key, value: "null", pointer: pointer) }
    if let string = value as? String {
      return JSONTreeNode(key: key, value: "\"" + string + "\"", pointer: pointer)
    }
    if let number = value as? NSNumber {
      return JSONTreeNode(key: key, value: number.stringValue, pointer: pointer)
    }
    return JSONTreeNode(key: key, value: String(describing: value), pointer: pointer)
  }
}
