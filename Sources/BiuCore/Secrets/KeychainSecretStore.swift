import Foundation
import Security

public struct KeychainSecretStore: Sendable {
  public init() {}

  public func scopedKey(workspaceID: UUID, environment: String, name: String) -> String {
    "\(workspaceID.uuidString.lowercased())/\(environment)/\(name)"
  }

  public func get(workspaceID: UUID, environment: String, name: String) -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "Biu",
      kSecAttrAccount as String: scopedKey(
        workspaceID: workspaceID, environment: environment, name: name),
      kSecReturnData as String: true,
    ]
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
      let data = item as? Data
    else { return nil }
    return String(data: data, encoding: .utf8)
  }

  public func set(_ value: String, workspaceID: UUID, environment: String, name: String) throws {
    let account = scopedKey(workspaceID: workspaceID, environment: environment, name: name)
    let data = Data(value.utf8)
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Biu",
      kSecAttrAccount as String: account,
    ]
    let attributes: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    if status == errSecItemNotFound {
      var add = query
      add[kSecValueData as String] = data
      add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else {
        throw BiuError.storage("Unable to store Keychain secret")
      }
    } else if status != errSecSuccess {
      throw BiuError.storage("Unable to update Keychain secret")
    }
  }

  public func delete(workspaceID: UUID, environment: String, name: String) throws {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Biu",
      kSecAttrAccount as String: scopedKey(
        workspaceID: workspaceID, environment: environment, name: name),
    ]
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw BiuError.storage("Unable to delete Keychain secret")
    }
  }

  public func deleteAll(workspaceID: UUID, environment: String, names: [String]) throws {
    for name in names {
      try delete(workspaceID: workspaceID, environment: environment, name: name)
    }
  }

  public func deleteEnvironment(workspaceID: UUID, environment: String) throws {
    let prefix = "\(workspaceID.uuidString.lowercased())/\(environment)/"
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "Biu",
      kSecReturnAttributes as String: true,
      kSecMatchLimit as String: kSecMatchLimitAll,
    ]
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return }
    guard status == errSecSuccess, let items = result as? [[String: Any]] else { return }
    for item in items {
      guard let account = item[kSecAttrAccount as String] as? String,
        account.hasPrefix(prefix)
      else { continue }
      let deleteQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "Biu",
        kSecAttrAccount as String: account,
      ]
      let deleteStatus = SecItemDelete(deleteQuery as CFDictionary)
      guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else {
        throw BiuError.storage("Unable to delete Keychain secret")
      }
    }
  }
}
