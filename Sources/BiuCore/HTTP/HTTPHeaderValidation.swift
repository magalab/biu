import Foundation

public enum HTTPHeaderValidation {
  public static func isValidName(_ value: String) -> Bool {
    guard !value.isEmpty else { return false }
    return value.unicodeScalars.allSatisfy { scalar in
      switch scalar.value {
      case 48...57, 65...90, 97...122:
        return true
      default:
        return "!#$%&'*+-.^_`|~".unicodeScalars.contains(scalar)
      }
    }
  }

  public static func isValidValue(_ value: String) -> Bool {
    value.unicodeScalars.allSatisfy { scalar in
      let code = scalar.value
      return code == 0x09 || (code >= 0x20 && code != 0x7F)
    }
  }
}
