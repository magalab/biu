import BiuCore
import Foundation

/// Centralizes Keychain secret lookups with automatic value collection for redaction.
struct WorkspaceSecretLookup: Sendable {
  let collector: SecretValueCollector
  let lookup: VariableResolver.SecretLookup

  static func make(
    manifest: WorkspaceManifest?,
    environmentName: String,
    keychain: KeychainSecretStore = KeychainSecretStore()
  ) -> WorkspaceSecretLookup {
    let collector = SecretValueCollector()
    let lookup: VariableResolver.SecretLookup = { name in
      guard let manifest, !environmentName.isEmpty else { return nil }
      return collector.lookup(name) {
        keychain.get(workspaceID: manifest.id, environment: environmentName, name: $0)
      }
    }
    return WorkspaceSecretLookup(collector: collector, lookup: lookup)
  }
}
