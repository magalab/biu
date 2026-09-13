import BiuCore
import Foundation
import Observation

@MainActor
@Observable
final class GraphQLSchemaSessionService {
  static let defaultIntrospectionTimeout: Double = 15

  private struct IntrospectionResult: Sendable {
    let response: HTTPResponse
    let endpoint: URL
  }

  private(set) var schema: GraphQLSchema?
  private(set) var diagnostics: [GraphQLSchemaDiagnostic] = []
  private(set) var statusMessage = String(localized: "No GraphQL schema loaded")
  private(set) var loadedPath: String?
  private(set) var isLoading = false

  var isActive: Bool { isLoading }

  @ObservationIgnored private var loadTask: Task<Void, Never>?
  @ObservationIgnored private var loadGeneration = UUID()
  @ObservationIgnored private var accessedURL: URL?

  deinit {
    accessedURL?.stopAccessingSecurityScopedResource()
  }

  func loadLocal(
    from url: URL, workspaceRoot: URL?, endpoint: URL?
  ) {
    cancel()
    let generation = UUID()
    loadGeneration = generation
    schema = nil
    loadedPath = nil
    let isWorkspaceRelative = Self.localPath(for: url, workspaceRoot: workspaceRoot) != nil
    if isWorkspaceRelative {
      releaseLocalAccess()
    } else {
      guard url.startAccessingSecurityScopedResource() else {
        showFailure(String(localized: "Could not access the selected GraphQL SDL file"))
        return
      }
      accessedURL?.stopAccessingSecurityScopedResource()
      accessedURL = url
    }
    isLoading = true
    statusMessage = String(localized: "Loading GraphQL schema…")
    diagnostics = []
    let loader = GraphQLSchemaLoader()
    let cache = GraphQLSchemaCache.shared
    let cacheEndpoint = endpoint ?? URL(string: "https://local.invalid")!
    loadTask = Task { @MainActor [weak self] in
      guard let self, self.loadGeneration == generation else { return }
      do {
        let result = try await Task.detached(priority: .userInitiated) {
          let data = try loader.readSDLData(from: url, workspaceRoot: workspaceRoot)
          let fingerprint = loader.fingerprint(data)
          let key = GraphQLSchemaCacheKey(
            workspaceRoot: workspaceRoot, endpoint: cacheEndpoint,
            kind: .localSDL, fingerprint: fingerprint)
          let loaded: GraphQLSchema
          if let cached = await cache.schema(for: key) {
            loaded = cached
          } else {
            loaded = try loader.loadSDL(data)
          }
          return (loaded, key)
        }.value
        try Task.checkCancellation()
        guard self.loadGeneration == generation else { return }
        await cache.insert(result.0, for: result.1)
        guard self.loadGeneration == generation else { return }
        let loaded = result.0
        self.schema = loaded
        self.loadedPath = Self.localPath(for: url, workspaceRoot: workspaceRoot)
        self.statusMessage = String(
          format: String(localized: "Loaded GraphQL SDL · %lld types"), Int64(loaded.types.count))
        self.isLoading = false
        self.loadTask = nil
      } catch is CancellationError {
        guard self.loadGeneration == generation, self.isLoading else { return }
        self.isLoading = false
        self.statusMessage = String(localized: "Schema loading cancelled")
        self.loadTask = nil
      } catch {
        guard self.loadGeneration == generation else { return }
        self.showFailure(Self.redactedMessage(error.localizedDescription))
      }
    }
  }

  func introspect(
    request: RequestDocument, environment: BiuCore.Environment?, environmentName: String,
    manifest: WorkspaceManifest?, workspaceRoot: URL?, proxy: HTTPProxyConfiguration?,
    cookieJar: CookieJar, timeout: Double = GraphQLSchemaSessionService.defaultIntrospectionTimeout,
    maxResponseBytes: Int = GraphQLSchemaLoader.maximumSchemaBytes
  ) {
    cancel()
    let generation = UUID()
    loadGeneration = generation
    schema = nil
    loadedPath = nil
    isLoading = true
    statusMessage = String(localized: "Loading GraphQL schema from endpoint…")
    diagnostics = []
    loadTask = Task { @MainActor [weak self] in
      guard let self, self.loadGeneration == generation else { return }
      do {
        let result = try await Self.fetchIntrospection(
          request: request, environment: environment, environmentName: environmentName,
          manifest: manifest, workspaceRoot: workspaceRoot, proxy: proxy, cookieJar: cookieJar,
          timeout: timeout, maxResponseBytes: maxResponseBytes)
        let loader = GraphQLSchemaLoader()
        let loaded = try await Task.detached(priority: .userInitiated) {
          try loader.loadIntrospection(result.response.body)
        }.value
        try Task.checkCancellation()
        guard self.loadGeneration == generation else { return }
        let key = GraphQLSchemaCacheKey(
          workspaceRoot: workspaceRoot, endpoint: result.endpoint,
          kind: .introspection, fingerprint: loaded.fingerprint)
        await GraphQLSchemaCache.shared.insert(loaded, for: key)
        guard self.loadGeneration == generation else { return }
        self.schema = loaded
        self.loadedPath = nil
        self.statusMessage = String(
          format: String(localized: "Loaded endpoint schema · %lld types"),
          Int64(loaded.types.count))
        self.isLoading = false
        self.loadTask = nil
      } catch is CancellationError {
        guard self.loadGeneration == generation else { return }
        self.isLoading = false
        self.statusMessage = String(localized: "Schema loading cancelled")
        self.loadTask = nil
      } catch {
        guard self.loadGeneration == generation else { return }
        self.showFailure(Self.redactedMessage(error.localizedDescription))
      }
    }
  }

  func cancel() {
    loadGeneration = UUID()
    loadTask?.cancel()
    loadTask = nil
    if isLoading {
      isLoading = false
      statusMessage = String(localized: "Schema loading cancelled")
    }
  }

  func releaseLocalAccess() {
    accessedURL?.stopAccessingSecurityScopedResource()
    accessedURL = nil
  }

  func clearLoadedSchema() {
    cancel()
    releaseLocalAccess()
    schema = nil
    loadedPath = nil
    diagnostics = []
    statusMessage = String(localized: "No GraphQL schema loaded")
  }

  func reportFailure(_ message: String) {
    showFailure(message)
  }

  static func localPath(for url: URL, workspaceRoot: URL?) -> String? {
    guard let workspaceRoot else { return nil }
    let root = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath().path
    let path = url.standardizedFileURL.resolvingSymlinksInPath().path
    guard path == root || path.hasPrefix(root + "/") else { return nil }
    return String(path.dropFirst(root.count + (path == root ? 0 : 1)))
  }

  private func showFailure(_ message: String) {
    schema = nil
    loadedPath = nil
    isLoading = false
    statusMessage = message
    diagnostics = [
      GraphQLSchemaDiagnostic(message: message, severity: .error, code: "schema_load")
    ]
    loadTask = nil
  }

  private static func fetchIntrospection(
    request: RequestDocument, environment: BiuCore.Environment?, environmentName: String,
    manifest: WorkspaceManifest?, workspaceRoot: URL?, proxy: HTTPProxyConfiguration?,
    cookieJar: CookieJar, timeout: Double, maxResponseBytes: Int
  ) async throws -> IntrospectionResult {
    guard request.requestProtocol == .graphql, var configuration = request.graphql else {
      throw BiuError.validation("Request does not contain a GraphQL configuration")
    }
    configuration.query = GraphQLIntrospectionQuery.value
    configuration.variablesJSON = "{}"
    configuration.operationName = "IntrospectionQuery"
    var introspectionRequest = request
    introspectionRequest.graphql = configuration
    let keychain = KeychainSecretStore()
    let secretCollector = SecretValueCollector()
    let secretLookup: VariableResolver.SecretLookup = { name in
      guard let manifest, !environmentName.isEmpty else { return nil }
      return secretCollector.lookup(name) {
        keychain.get(workspaceID: manifest.id, environment: environmentName, name: $0)
      }
    }
    let prepared = try GraphQLRequestPreparer().prepare(
      introspectionRequest, environment: environment, secretLookup: secretLookup,
      fileBaseURL: workspaceRoot)
    let response = try await HTTPClient(
      timeout: timeout, maxResponseBytes: maxResponseBytes, cookieJar: cookieJar, proxy: proxy
    ).send(prepared.request)
    guard (200..<400).contains(response.statusCode) else {
      throw BiuError.classified(
        .http, "GraphQL schema introspection failed with HTTP \(response.statusCode)")
    }
    if let analysis = GraphQLResponseAnalyzer.analyze(response.body), !analysis.errors.isEmpty,
      !analysis.hasData
    {
      throw BiuError.validation(
        Redactor().redact(
          analysis.errors.map(\.message).joined(separator: "; "),
          secrets: secretCollector.values))
    }
    return IntrospectionResult(response: response, endpoint: prepared.request.url)
  }

  private static func redactedMessage(_ value: String) -> String {
    Redactor().redact(value, secrets: [])
  }
}

public enum GraphQLIntrospectionQuery {
  public static let value = """
    query IntrospectionQuery {
      __schema {
        queryType { name }
        mutationType { name }
        subscriptionType { name }
        types {
          ...FullType
        }
        directives {
          name
          description
          isRepeatable
          locations
          args { ...InputValue }
        }
      }
    }
    fragment FullType on __Type {
      kind
      name
      description
      fields(includeDeprecated: true) {
        name
        description
        args { ...InputValue }
        type { ...TypeRef }
        isDeprecated
        deprecationReason
      }
      inputFields(includeDeprecated: true) { ...InputValue }
      interfaces { ...TypeRef }
      enumValues(includeDeprecated: true) {
        name
        description
        isDeprecated
        deprecationReason
      }
      possibleTypes { ...TypeRef }
    }
    fragment InputValue on __InputValue {
      name
      description
      type { ...TypeRef }
      defaultValue
    }
    fragment TypeRef on __Type {
      kind
      name
      ofType {
        kind
        name
        ofType {
          kind
          name
          ofType {
            kind
            name
            ofType {
              kind
              name
              ofType {
                kind
                name
                ofType {
                  kind
                  name
                }
              }
            }
          }
        }
      }
    }
    """
}
