import BiuCore
import SwiftUI
import UniformTypeIdentifiers

struct GraphQLRequestEditorView: View {
  @Binding var configuration: GraphQLRequestConfiguration
  let accent: Color
  let surfaceRaised: Color
  let request: RequestDocument
  let environment: BiuCore.Environment?
  let manifest: WorkspaceManifest?
  let environmentName: String
  let workspaceRoot: URL?
  let proxy: HTTPProxyConfiguration?
  let schemaSession: GraphQLSchemaSessionService
  let graphQLCookieJar: () -> CookieJar

  @State private var isFileImporterPresented = false

  @State private var operations: [GraphQLOperation] = []
  @State private var resolvedOperation: GraphQLOperation?
  @State private var validationMessage: String?
  @State private var schemaTypeName = ""

  private var operationNameBinding: Binding<String> {
    Binding(
      get: { configuration.operationName ?? "" },
      set: { configuration.operationName = $0.isEmpty ? nil : $0 })
  }

  private var selectedOperation: GraphQLOperation? {
    guard !operations.isEmpty else { return nil }
    if let operationName = configuration.operationName, !operationName.isEmpty {
      if operationName.contains("{{") { return resolvedOperation }
      return operations.first { $0.name == operationName }
    }
    return operations.count == 1 ? operations[0] : nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      querySection
      variablesSection
      schemaSection
    }
    .onAppear {
      loadSavedLocalSchemaIfNeeded()
      validate()
    }
    .onChange(of: configuration.query) { _, _ in
      operations = []
      validate()
    }
    .onChange(of: configuration.variablesJSON) { _, _ in
      validate()
    }
    .onChange(of: configuration.operationName) { _, _ in
      validate()
    }
    .onChange(of: environmentName) { _, _ in
      validate()
    }
    .onChange(of: environment) { _, _ in
      validate()
    }
    .onChange(of: configuration.schema) { _, _ in
      loadSavedLocalSchemaIfNeeded()
      validate()
    }
    .onChange(of: request.id) { _, _ in
      loadSavedLocalSchemaIfNeeded()
      validate()
    }
    .onChange(of: schemaSession.schema?.fingerprint) { _, fingerprint in
      if let fingerprint {
        configuration.schema = GraphQLSchemaConfiguration(
          kind: configuration.schema?.kind ?? .localSDL,
          path: configuration.schema?.kind == .localSDL ? schemaSession.loadedPath : nil,
          fingerprint: fingerprint)
      }
      validate()
    }
    .onChange(of: schemaSession.statusMessage) { _, _ in
      validate()
    }
    .fileImporter(
      isPresented: $isFileImporterPresented,
      allowedContentTypes: [
        UTType(filenameExtension: "graphql") ?? .plainText,
        UTType(filenameExtension: "gql") ?? .plainText,
      ],
      allowsMultipleSelection: false
    ) { result in
      switch result {
      case .success(let urls):
        guard let url = urls.first else { return }
        guard
          let path = GraphQLSchemaSessionService.localPath(
            for: url, workspaceRoot: workspaceRoot)
        else {
          schemaSession.reportFailure(
            String(localized: "GraphQL SDL files must be inside the workspace"))
          return
        }
        configuration.schema = GraphQLSchemaConfiguration(
          kind: .localSDL, path: path, fingerprint: nil)
        schemaSession.loadLocal(
          from: url, workspaceRoot: workspaceRoot,
          endpoint: URL(string: request.url))
      case .failure(let error):
        schemaSession.reportFailure(error.localizedDescription)
      }
    }
  }

  private var querySection: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label("GraphQL Query", systemImage: "text.bubble")
          .font(.headline)
        Spacer()
        Button {
          do {
            configuration.query = try GraphQLQueryFormatter.format(configuration.query)
            validate()
          } catch {
            validationMessage = error.localizedDescription
          }
        } label: {
          Label("Format", systemImage: "wand.and.stars")
        }
        .buttonStyle(.borderless)
        if let selectedOperation {
          Text(selectedOperation.kind.rawValue.capitalized)
            .font(.caption.weight(.semibold))
            .foregroundStyle(accent)
        }
        Text(
          String(
            format: String(localized: "%lld operation(s)"),
            Int64(operations.count))
        )
        .font(.caption)
        .foregroundStyle(.secondary)
      }

      CodeTextEditor(text: $configuration.query, fontSize: 13)
        .frame(minHeight: 250, maxHeight: 420)
        .background(surfaceRaised)
        .clipShape(.rect(cornerRadius: 8))

      if operations.count > 1 {
        Picker("Operation", selection: operationNameBinding) {
          Text("Select operation").tag("")
          ForEach(operations.compactMap(\.name), id: \.self) { name in
            Text(name).tag(name)
          }
        }
        .pickerStyle(.menu)
      } else {
        TextField("Operation name (optional)", text: operationNameBinding)
          .textFieldStyle(.roundedBorder)
      }
    }
  }

  private var variablesSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label("GraphQL Variables", systemImage: "curlybraces")
          .font(.headline)
        Spacer()
        Button("Format") {
          guard
            let formatted = try? JSONDeveloperTools.format(
              configuration.variablesJSON, indentation: .twoSpaces)
          else {
            validate()
            return
          }
          configuration.variablesJSON = formatted
        }
        .buttonStyle(.borderless)
      }

      CodeTextEditor(text: $configuration.variablesJSON, fontSize: 13)
        .frame(minHeight: 120, maxHeight: 260)
        .background(surfaceRaised)
        .clipShape(.rect(cornerRadius: 8))

      Text("GraphQL variables must be a JSON object. Use {{name}} for environment values.")
        .font(.caption)
        .foregroundStyle(.secondary)
      if let validationMessage {
        Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
          .font(.caption)
          .foregroundStyle(.red)
          .textSelection(.enabled)
      }
    }
  }

  private var schemaSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label("GraphQL Schema", systemImage: "list.bullet.rectangle")
          .font(.headline)
        Spacer()
        if schemaSession.isLoading {
          ProgressView().controlSize(.small)
        }
      }
      Picker(
        "Schema source",
        selection: Binding(
          get: { configuration.schema?.kind ?? .localSDL },
          set: { kind in
            schemaSession.clearLoadedSchema()
            configuration.schema = GraphQLSchemaConfiguration(
              kind: kind,
              path: kind == .localSDL ? configuration.schema?.path : nil,
              fingerprint: nil)
          })
      ) {
        Text("Local SDL file").tag(GraphQLSchemaKind.localSDL)
        Text("Endpoint introspection").tag(GraphQLSchemaKind.introspection)
      }
      .pickerStyle(.segmented)

      if configuration.schema?.kind == .introspection {
        Button {
          schemaSession.introspect(
            request: request, environment: environment, environmentName: environmentName,
            manifest: manifest, workspaceRoot: workspaceRoot, proxy: proxy,
            cookieJar: graphQLCookieJar())
        } label: {
          Label("Load schema from endpoint", systemImage: "arrow.down.circle")
        }
        .disabled(schemaSession.isLoading)
      } else {
        HStack {
          Text(schemaSession.loadedPath ?? configuration.schema?.path ?? "No SDL file selected")
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
          Spacer()
          Button("Choose SDL file…") { isFileImporterPresented = true }
        }
      }
      if selectedOperation?.kind == .subscription {
        TextField(
          "Subscription WebSocket URL (optional)",
          text: Binding(
            get: { configuration.subscriptionURL ?? "" },
            set: { configuration.subscriptionURL = $0.isEmpty ? nil : $0 })
        )
        .textFieldStyle(.roundedBorder)
        CodeTextEditor(
          text: Binding(
            get: { configuration.connectionInitPayloadJSON ?? "{}" },
            set: { configuration.connectionInitPayloadJSON = $0 }),
          fontSize: 12
        )
        .frame(minHeight: 70, maxHeight: 130)
        .background(surfaceRaised)
        .clipShape(.rect(cornerRadius: 8))
        .overlay(alignment: .topLeading) {
          Text("Connection init payload (JSON object)")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(8)
            .allowsHitTesting(false)
        }
      }
      Text(schemaSession.statusMessage)
        .font(.caption)
        .foregroundStyle(
          schemaSession.diagnostics.contains { $0.severity == .error } ? .red : .secondary)
      ForEach(schemaSession.diagnostics) { diagnostic in
        Label(
          diagnostic.message,
          systemImage: diagnostic.severity == .error ? "xmark.octagon" : "info.circle"
        )
        .font(.caption)
        .foregroundStyle(diagnostic.severity == .error ? .red : .orange)
        .textSelection(.enabled)
      }
      if let schema = schemaSession.schema {
        schemaDetails(schema)
      }
    }
  }

  private func schemaDetails(_ schema: GraphQLSchema) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Picker("Schema type", selection: $schemaTypeName) {
        Text("Choose a type").tag("")
        ForEach(schema.types) { type in
          Text(type.name).tag(type.name)
        }
      }
      .onAppear {
        if schemaTypeName.isEmpty {
          schemaTypeName = schema.queryTypeName ?? schema.types.first?.name ?? ""
        }
      }
      if let type = schema.type(named: schemaTypeName) {
        HStack {
          Text(type.name).font(.subheadline.weight(.semibold))
          Text(type.kind.rawValue).font(.caption).foregroundStyle(.secondary)
          Spacer()
        }
        if let description = type.description {
          Text(description).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
        ForEach(type.fields, id: \.name) { field in
          VStack(alignment: .leading, spacing: 2) {
            HStack {
              Text(field.name).font(.system(.caption, design: .monospaced))
              Text(": \(field.type.displayName)").font(.caption).foregroundStyle(.secondary)
              if field.deprecationReason != nil {
                Text("deprecated").font(.caption2).foregroundStyle(.orange)
              }
            }
            if let description = field.description {
              Text(description).font(.caption2).foregroundStyle(.secondary)
            }
            if !field.arguments.isEmpty {
              Text(
                String(
                  format: String(localized: "Arguments: %@"),
                  field.arguments.map { "\($0.name): \($0.type.displayName)" }.joined(
                    separator: ", "))
              )
              .font(.caption2)
              .foregroundStyle(.secondary)
            }
          }
        }
        if type.kind == .enumeration {
          ForEach(type.enumValues, id: \.name) { value in
            HStack {
              Text(value.name).font(.system(.caption, design: .monospaced))
              if let reason = value.deprecationReason {
                Text("· \(reason)").font(.caption2).foregroundStyle(.orange)
              }
            }
          }
        }
        if type.kind == .inputObject {
          ForEach(type.inputFields, id: \.name) { field in
            Text("\(field.name): \(field.type.displayName)")
              .font(.system(.caption, design: .monospaced))
          }
        }
      }
    }
    .padding(.top, 4)
  }

  private func validate() {
    do {
      try configuration.validate()
      let document = try resolvedDocumentForValidation()
      let info = document.info
      operations = info.operations
      let selectedDefinition: GraphQLOperationDefinition
      if configuration.operationName?.contains("{{") == true {
        let resolved = try resolvedOperationForValidation()
        selectedDefinition = try document.operation(named: resolved.name)
      } else {
        selectedDefinition = try document.operation(named: configuration.operationName)
      }
      resolvedOperation = GraphQLOperation(
        kind: selectedDefinition.kind, name: selectedDefinition.name)
      let variables = try resolvedVariablesForValidation()
      guard let data = variables.data(using: .utf8),
        let object = try? JSONSerialization.jsonObject(with: data),
        object is [String: Any]
      else {
        throw BiuError.validation("GraphQL variables must be a JSON object")
      }
      if let schema = schemaSession.schema {
        let result = GraphQLSchemaValidator().validate(
          document: document, schema: schema,
          variablesJSON: variables,
          variablesOperation: selectedDefinition)
        if let firstError = result.diagnostics.first(where: { $0.severity == .error }) {
          validationMessage = firstError.message
        } else {
          validationMessage = nil
        }
      } else {
        validationMessage = nil
      }
    } catch {
      resolvedOperation = nil
      validationMessage = error.localizedDescription
    }
  }

  private func resolvedDocumentForValidation() throws -> GraphQLExecutableDocument {
    var requestForValidation = request
    requestForValidation.graphql = configuration
    let keychain = KeychainSecretStore()
    let secretCollector = SecretValueCollector()
    let secretLookup: VariableResolver.SecretLookup = { name in
      guard let manifest, !environmentName.isEmpty else { return nil }
      return secretCollector.lookup(name) {
        keychain.get(workspaceID: manifest.id, environment: environmentName, name: $0)
      }
    }
    let document = try GraphQLRequestPreparer().resolveDocument(
      requestForValidation, environment: environment, secretLookup: secretLookup)
    return try GraphQLRequestPreparer().parseDocument(document)
  }

  private func loadSavedLocalSchemaIfNeeded() {
    guard configuration.schema?.kind == .localSDL,
      let path = configuration.schema?.path,
      !path.isEmpty,
      let workspaceRoot,
      !schemaSession.isLoading,
      schemaSession.loadedPath != path || schemaSession.schema == nil
    else { return }

    schemaSession.loadLocal(
      from: workspaceRoot.appendingPathComponent(path), workspaceRoot: workspaceRoot,
      endpoint: URL(string: request.url))
  }

  private func resolvedOperationForValidation() throws -> GraphQLOperation {
    var requestForValidation = request
    requestForValidation.graphql = configuration
    let keychain = KeychainSecretStore()
    let secretCollector = SecretValueCollector()
    let secretLookup: VariableResolver.SecretLookup = { name in
      guard let manifest, !environmentName.isEmpty else { return nil }
      return secretCollector.lookup(name) {
        keychain.get(workspaceID: manifest.id, environment: environmentName, name: $0)
      }
    }
    return try GraphQLRequestPreparer().resolveOperation(
      requestForValidation, environment: environment, secretLookup: secretLookup)
  }

  private func resolvedVariablesForValidation() throws -> String {
    var requestForValidation = request
    requestForValidation.graphql = configuration
    let keychain = KeychainSecretStore()
    let secretCollector = SecretValueCollector()
    let secretLookup: VariableResolver.SecretLookup = { name in
      guard let manifest, !environmentName.isEmpty else { return nil }
      return secretCollector.lookup(name) {
        keychain.get(workspaceID: manifest.id, environment: environmentName, name: $0)
      }
    }
    return try GraphQLRequestPreparer().resolveVariables(
      requestForValidation, environment: environment, secretLookup: secretLookup)
  }
}
