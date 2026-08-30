import BiuCore
import BiuCoreGRPC
import SwiftUI
import UniformTypeIdentifiers

struct GRPCRequestEditorView: View {
  @Binding var configuration: GRPCRequestConfiguration
  let request: RequestDocument
  let environment: BiuCore.Environment?
  let manifest: WorkspaceManifest?
  let environmentName: String
  let workspaceRoot: URL?
  let proxyConfigured: Bool
  let securityScopedResourceAccess: GRPCSecurityScopedResourceAccess
  let accent: Color
  let surface: Color
  let surfaceRaised: Color
  let inputSurface: Color
  let dividerColor: Color
  let onMessage: (String) -> Void

  @State private var schemaCatalog: GRPCSchemaCatalog?
  @State private var schemaError: String?
  @State private var isSchemaLoading = false
  @State private var schemaReloadID = 0
  @State private var fileImportKind: FileImportKind?
  @State private var isFileImporterPresented = false
  @State private var isServiceMenuPresented = false
  @State private var isMethodMenuPresented = false
  @State private var hoveredService: String?
  @State private var hoveredMethod: String?

  private static let protoContentType = UTType(filenameExtension: "proto") ?? .plainText

  private enum FileImportKind: Equatable {
    case proto
    case importDirectory
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        schemaSection
        methodSection
      }
      .padding(4)
    }
    .fileImporter(
      isPresented: $isFileImporterPresented,
      allowedContentTypes: fileImportContentTypes,
      allowsMultipleSelection: true,
      onCompletion: handleFileImport
    )
    .task(id: schemaReloadID) {
      await loadSchemaIfPossible()
    }
    .onChange(of: configuration.schemaKind) { _, kind in
      schemaCatalog = nil
      schemaError = nil
      guard kind == .localProto || kind == .serverReflection else { return }
      refreshSchema()
    }
    .onChange(of: configuration.protoFiles) { _, _ in
      guard configuration.schemaKind == .localProto else { return }
      reconcileSecurityScopedResources()
      schemaCatalog = nil
      schemaError = nil
      refreshSchema()
    }
    .onChange(of: configuration.importPaths) { _, _ in
      guard configuration.schemaKind == .localProto else { return }
      reconcileSecurityScopedResources()
      schemaCatalog = nil
      schemaError = nil
      refreshSchema()
    }
    .onChange(of: configuration.endpoint) { _, _ in
      guard configuration.schemaKind == .serverReflection else { return }
      schemaCatalog = nil
      schemaError = nil
      refreshSchema()
    }
    .onChange(of: configuration.metadata) { _, _ in
      guard configuration.schemaKind == .serverReflection else { return }
      schemaCatalog = nil
      schemaError = nil
      refreshSchema()
    }
    .onChange(of: environment) { _, _ in
      guard configuration.schemaKind == .serverReflection else { return }
      schemaCatalog = nil
      schemaError = nil
      refreshSchema()
    }
    .onChange(of: environmentName) { _, _ in
      guard configuration.schemaKind == .serverReflection else { return }
      schemaCatalog = nil
      schemaError = nil
      refreshSchema()
    }
    .onChange(of: proxyConfigured) { _, configured in
      guard configuration.schemaKind == .serverReflection else { return }
      schemaCatalog = nil
      schemaError = configured ? "gRPC does not support the configured workspace proxy" : nil
      if !configured { refreshSchema() }
    }
  }

  private var schemaSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        sectionTitle("Schema source", systemImage: "doc.text.magnifyingglass")
        Spacer()
        if configuration.schemaKind != .descriptorSet {
          Button {
            refreshSchema()
          } label: {
            if isSchemaLoading {
              Label("Loading schema...", systemImage: "arrow.triangle.2.circlepath")
            } else if configuration.schemaKind == .serverReflection {
              Label("Discover services", systemImage: "arrow.clockwise")
            } else {
              Label("Refresh schema", systemImage: "arrow.clockwise")
            }
          }
          .buttonStyle(.borderless)
          .disabled(isSchemaLoading || !canLoadSchema)
        }
      }

      if configuration.schemaKind != .descriptorSet {
        Picker("Schema source", selection: $configuration.schemaKind) {
          ForEach(GRPCSchemaKind.allCases, id: \.self) { kind in
            Text(LocalizedStringKey(kind.displayName)).tag(kind)
          }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel("gRPC schema source")
      }

      switch configuration.schemaKind {
      case .localProto:
        localProtoSource
      case .descriptorSet:
        legacyDescriptorSource
      case .serverReflection:
        reflectionSource
      }

      if isSchemaLoading {
        ProgressView("Loading schema...")
          .controlSize(.small)
      }
      if let schemaError {
        Label(schemaError, systemImage: "exclamationmark.triangle.fill")
          .font(.caption)
          .foregroundStyle(.red)
          .textSelection(.enabled)
      } else if schemaCatalog != nil {
        Text(
          availableServices.isEmpty
            ? "Schema loaded, but no services were found"
            : "Schema loaded"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        if !availableServices.isEmpty {
          Text("Services available: \(availableServices.count)")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
    }
    .padding(14)
    .background(surfaceRaised)
    .clipShape(.rect(cornerRadius: 8))
  }

  private var localProtoSource: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Proto files")
          .font(.subheadline.weight(.medium))
        Spacer()
        Button {
          presentFileImporter(for: .proto)
        } label: {
          Label("Choose proto files...", systemImage: "plus")
        }
        .buttonStyle(.borderless)
      }

      if configuration.protoFiles.isEmpty {
        Text("No proto files selected")
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        ForEach(configuration.protoFiles, id: \.self) { path in
          schemaFileRow(path: path) {
            configuration.protoFiles.removeAll { $0 == path }
            schemaCatalog = nil
            schemaError = nil
          }
        }
      }

      DisclosureGroup("Import directories (optional)") {
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text("Imported proto files are resolved from these directories.")
              .font(.caption)
              .foregroundStyle(.secondary)
            Spacer()
            Button {
              presentFileImporter(for: .importDirectory)
            } label: {
              Label("Add directory...", systemImage: "folder.badge.plus")
            }
            .buttonStyle(.borderless)
          }
          if configuration.importPaths.isEmpty {
            Text("No import directories selected")
              .font(.caption)
              .foregroundStyle(.secondary)
          } else {
            ForEach(configuration.importPaths, id: \.self) { path in
              schemaFileRow(path: path, systemImage: "folder") {
                configuration.importPaths.removeAll { $0 == path }
                schemaCatalog = nil
                schemaError = nil
              }
            }
          }
        }
        .padding(.top, 4)
      }

      Text("Files are referenced in place; changes are picked up on the next send.")
        .font(.caption)
        .foregroundStyle(.secondary)
    }
  }

  private var reflectionSource: some View {
    Label(
      proxyConfigured
        ? "gRPC does not support the configured workspace proxy"
        : "Biu discovers services and methods from the endpoint's Server Reflection service.",
      systemImage: proxyConfigured
        ? "exclamationmark.triangle.fill" : "antenna.radiowaves.left.and.right"
    )
    .font(.callout)
    .foregroundStyle(proxyConfigured ? .orange : .secondary)
  }

  private var legacyDescriptorSource: some View {
    VStack(alignment: .leading, spacing: 8) {
      Label(
        "This request uses the legacy Descriptor set source.",
        systemImage: "info.circle"
      )
      .font(.callout)
      .foregroundStyle(.secondary)
      Text("Choose Proto files or Server Reflection to use the current request-panel workflow.")
        .font(.caption)
        .foregroundStyle(.secondary)
      Button("Switch to Proto files") {
        configuration.schemaKind = .localProto
        configuration.descriptorSetPath = nil
        schemaCatalog = nil
        schemaError = nil
      }
      .buttonStyle(.borderless)
    }
  }

  private var methodSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      sectionTitle("Service and method", systemImage: "point.3.connected.trianglepath.dotted")
      if !availableServices.isEmpty {
        HStack(alignment: .top, spacing: 12) {
          serviceMenu
          if availableMethods.isEmpty {
            Text("No methods found for the selected service")
              .font(.caption)
              .foregroundStyle(.secondary)
              .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
          } else {
            methodMenu
          }
        }
        if let method = availableMethods.first(where: { $0.methodName == configuration.method }),
          method.callType != .unary && method.callType != .serverStreaming
        {
          Text("This call type is not supported. Unary and server-streaming calls are supported.")
            .font(.caption)
            .foregroundStyle(.orange)
        }
        selectedRPCSummary
      } else {
        Text("Load a schema to choose a service and method automatically.")
          .font(.caption)
          .foregroundStyle(.secondary)
        TextField("demo.Greeter", text: serviceBinding)
          .textFieldStyle(.roundedBorder)
          .autocorrectionDisabled(true)
          .accessibilityLabel("gRPC service")
        TextField("SayHello", text: methodBinding)
          .textFieldStyle(.roundedBorder)
          .autocorrectionDisabled(true)
          .accessibilityLabel("gRPC method")
      }
      HStack(spacing: 12) {
        Text("Call type")
          .foregroundStyle(.secondary)
        Text(configuration.callType?.rawValue ?? "unresolved")
          .font(.system(.body, design: .monospaced))
          .foregroundStyle(accent)
        Spacer()
        Text("Deadline (ms)")
          .foregroundStyle(.secondary)
        TextField("10000", text: deadlineBinding)
          .textFieldStyle(.roundedBorder)
          .frame(width: 100)
          .accessibilityLabel("gRPC deadline in milliseconds")
      }
    }
    .padding(14)
    .background(surfaceRaised)
    .clipShape(.rect(cornerRadius: 8))
  }

  private var serviceMenu: some View {
    Button {
      isServiceMenuPresented.toggle()
    } label: {
      selectionMenuLabel(
        title: "Service", selected: configuration.service, placeholder: "Select service",
        systemImage: "shippingbox")
    }
    .buttonStyle(.plain)
    .frame(maxWidth: .infinity)
    .accessibilityLabel("gRPC service")
    .accessibilityValue(configuration.service ?? "Select service")
    .popover(isPresented: $isServiceMenuPresented, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(availableServices, id: \.name) { service in
          Button {
            serviceSelectionBinding.wrappedValue = service.name
            isServiceMenuPresented = false
          } label: {
            HStack(spacing: 8) {
              Text(service.name)
                .lineLimit(1)
              Spacer(minLength: 12)
              if configuration.service == service.name {
                Image(systemName: "checkmark")
                  .foregroundStyle(accent)
              }
            }
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
              configuration.service == service.name
                ? accent.opacity(0.12)
                : hoveredService == service.name ? Color.primary.opacity(0.08) : .clear
            )
            .clipShape(.rect(cornerRadius: 6))
          }
          .buttonStyle(.plain)
          .frame(maxWidth: .infinity)
          .onHover { isHovered in
            hoveredService = isHovered ? service.name : nil
          }
        }
      }
      .padding(8)
      .frame(minWidth: 260)
    }
  }

  private var methodMenu: some View {
    let selectedMethod = availableMethods.first { $0.methodName == configuration.method }
    return Button {
      isMethodMenuPresented.toggle()
    } label: {
      selectionMenuLabel(
        title: "Method", selected: configuration.method, placeholder: "Select method",
        detail: selectedMethod.map { callTypeTitle($0.callType) }, systemImage: "function")
    }
    .buttonStyle(.plain)
    .frame(maxWidth: .infinity)
    .accessibilityLabel("gRPC method")
    .accessibilityValue(configuration.method ?? "Select method")
    .popover(isPresented: $isMethodMenuPresented, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(availableMethods, id: \.methodName) { method in
          methodMenuRow(method)
        }
      }
      .padding(8)
      .frame(minWidth: 300)
    }
  }

  private func methodMenuRow(_ method: GRPCMethodDescriptor) -> some View {
    let isSupported = Self.isSupportedCallType(method.callType)
    return Button {
      methodSelectionBinding.wrappedValue = method.methodName
      isMethodMenuPresented = false
    } label: {
      HStack(spacing: 10) {
        Image(
          systemName: isSupported ? "checkmark.circle" : "exclamationmark.triangle")
        Text(method.methodName)
          .lineLimit(1)
        Spacer(minLength: 14)
        Text(callTypeTitle(method.callType))
          .font(.caption)
          .foregroundStyle(isSupported ? Color.secondary : Color.orange)
        if configuration.method == method.methodName {
          Image(systemName: "checkmark")
            .foregroundStyle(accent)
        }
      }
      .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .background(
        configuration.method == method.methodName
          ? accent.opacity(0.12)
          : hoveredMethod == method.methodName ? Color.primary.opacity(0.08) : .clear
      )
      .clipShape(.rect(cornerRadius: 6))
    }
    .buttonStyle(.plain)
    .disabled(!isSupported)
    .opacity(isSupported ? 1 : 0.62)
    .frame(maxWidth: .infinity)
    .onHover { isHovered in
      hoveredMethod = isHovered ? method.methodName : nil
    }
  }

  @ViewBuilder
  private var selectedRPCSummary: some View {
    if let service = configuration.service, !service.isEmpty,
      let method = configuration.method, !method.isEmpty
    {
      HStack(spacing: 9) {
        Image(systemName: "checkmark.circle.fill")
          .foregroundStyle(accent)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text("Selected RPC")
            .font(.caption)
            .foregroundStyle(.secondary)
          HStack(spacing: 0) {
            Text(service)
            Text(verbatim: "/")
              .foregroundStyle(.secondary)
            Text(method)
          }
          .font(.system(.body, design: .monospaced).weight(.medium))
          .lineLimit(1)
          .truncationMode(.middle)
        }
        Spacer(minLength: 8)
      }
      .padding(.horizontal, 11)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(accent.opacity(0.08))
      .overlay {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .stroke(accent.opacity(0.24), lineWidth: 1)
      }
      .clipShape(.rect(cornerRadius: 8))
      .accessibilityElement(children: .combine)
    }
  }

  private func selectionMenuLabel(
    title: LocalizedStringKey,
    selected: String?,
    placeholder: LocalizedStringKey,
    detail: LocalizedStringKey? = nil,
    systemImage: String
  ) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title)
        .font(.caption)
        .foregroundStyle(.secondary)
      HStack(spacing: 8) {
        Image(systemName: systemImage)
          .foregroundStyle(accent)
        if let selected, !selected.isEmpty {
          Text(selected)
            .lineLimit(1)
        } else {
          Text(placeholder)
            .foregroundStyle(.secondary)
        }
        Spacer(minLength: 4)
        Image(systemName: "chevron.up.chevron.down")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
      }
      if let detail {
        Text(detail)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .padding(.leading, 24)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
    .padding(.horizontal, 11)
    .padding(.vertical, 8)
    .background(inputSurface)
    .overlay {
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .stroke(dividerColor, lineWidth: 1)
    }
    .clipShape(.rect(cornerRadius: 8))
    .contentShape(Rectangle())
  }

  private var availableServices: [GRPCServiceDescriptor] {
    guard let schemaCatalog else { return [] }
    return Self.visibleServices(from: schemaCatalog)
  }

  private var availableMethods: [GRPCMethodDescriptor] {
    guard let service = availableServices.first(where: { $0.name == configuration.service }) else {
      return []
    }
    return service.methods.sorted { $0.methodName < $1.methodName }
  }

  private var canLoadSchema: Bool {
    switch configuration.schemaKind {
    case .localProto:
      return !configuration.protoFiles.isEmpty
    case .descriptorSet:
      return false
    case .serverReflection:
      return !proxyConfigured
        && !configuration.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }

  private var fileImportContentTypes: [UTType] {
    switch fileImportKind {
    case .proto:
      return [Self.protoContentType]
    case .importDirectory:
      return [.folder]
    case nil:
      return [.item]
    }
  }

  private var serviceSelectionBinding: Binding<String> {
    Binding(
      get: { configuration.service ?? "" },
      set: { value in
        configuration.service = value.isEmpty ? nil : value
        let service = availableServices.first { $0.name == value }
        let methods = service?.methods.sorted { $0.methodName < $1.methodName } ?? []
        if let currentMethod = methods.first(where: { $0.methodName == configuration.method }) {
          configuration.callType = currentMethod.callType
        } else {
          let method =
            methods.first(where: { Self.isSupportedCallType($0.callType) })
            ?? methods.first
          configuration.method = method?.methodName
          configuration.callType = method?.callType
        }
      })
  }

  private var methodSelectionBinding: Binding<String> {
    Binding(
      get: { configuration.method ?? "" },
      set: { value in
        configuration.method = value.isEmpty ? nil : value
        configuration.callType = availableMethods.first { $0.methodName == value }?.callType
      })
  }

  private var serviceBinding: Binding<String> {
    Binding(
      get: { configuration.service ?? "" },
      set: { configuration.service = $0.isEmpty ? nil : $0 })
  }

  private var methodBinding: Binding<String> {
    Binding(
      get: { configuration.method ?? "" },
      set: { configuration.method = $0.isEmpty ? nil : $0 })
  }

  private var deadlineBinding: Binding<String> {
    Binding(
      get: { configuration.deadlineMilliseconds.map(String.init) ?? "" },
      set: {
        configuration.deadlineMilliseconds = Int($0.trimmingCharacters(in: .whitespaces))
        if !$0.isEmpty && configuration.deadlineMilliseconds == nil {
          onMessage("Deadline must be an integer in milliseconds")
        }
      })
  }

  private func sectionTitle(_ title: LocalizedStringKey, systemImage: String) -> some View {
    Label(title, systemImage: systemImage)
      .font(.headline)
      .foregroundStyle(accent)
  }

  private func schemaFileRow(
    path: String, systemImage: String = "doc.text", remove: @escaping () -> Void
  ) -> some View {
    HStack(spacing: 8) {
      Image(systemName: systemImage)
        .foregroundStyle(.secondary)
      VStack(alignment: .leading, spacing: 2) {
        Text(URL(fileURLWithPath: path).lastPathComponent)
          .lineLimit(1)
        Text(verbatim: path)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.middle)
      }
      Spacer(minLength: 8)
      Button(role: .destructive, action: remove) {
        Image(systemName: "trash")
      }
      .buttonStyle(.borderless)
      .accessibilityLabel("Remove \(URL(fileURLWithPath: path).lastPathComponent)")
    }
    .padding(.vertical, 2)
  }

  @MainActor
  private func refreshSchema() {
    guard canLoadSchema else { return }
    schemaReloadID &+= 1
  }

  @MainActor
  private func loadSchemaIfPossible() async {
    guard canLoadSchema else { return }
    isSchemaLoading = true
    schemaError = nil
    defer { isSchemaLoading = false }
    let secretValues = SecretValueCollector()

    do {
      let schemaConfiguration = try reflectionConfiguration(using: secretValues)
      let input = try GRPCSchemaSourceLoader().input(
        for: schemaConfiguration, workspaceRoot: workspaceRoot)
      let catalog = try await GRPCSchemaResolver().resolve(input)
      guard !Task.isCancelled else { return }
      schemaCatalog = catalog
      applyCatalog(catalog)
    } catch {
      guard !Task.isCancelled else { return }
      schemaCatalog = nil
      schemaError = Redactor().redact(error.localizedDescription, secrets: secretValues.values)
    }
  }

  private func reflectionConfiguration(using secretValues: SecretValueCollector) throws
    -> GRPCRequestConfiguration
  {
    guard configuration.schemaKind == .serverReflection else { return configuration }
    var requestForPreparation = request
    requestForPreparation.grpc = configuration
    let keychain = KeychainSecretStore()
    let prepared = try RequestPreparer().prepareGRPC(
      requestForPreparation,
      environment: environment,
      secretLookup: { name in
        guard let manifest, !environmentName.isEmpty else { return nil }
        return secretValues.lookup(name) {
          keychain.get(workspaceID: manifest.id, environment: environmentName, name: $0)
        }
      })
    var resolved = configuration
    resolved.endpoint = prepared.endpoint.absoluteString
    resolved.metadata = prepared.metadata
    try resolved.validate()
    return resolved
  }

  private static func isSupportedCallType(_ callType: GRPCCallType) -> Bool {
    callType == .unary || callType == .serverStreaming
  }

  @MainActor
  private func applyCatalog(_ catalog: GRPCSchemaCatalog) {
    let services = Self.visibleServices(from: catalog)
    guard
      let service = services.first(where: { $0.name == configuration.service }) ?? services.first
    else {
      return
    }

    configuration.service = service.name
    let methods = service.methods.sorted { $0.methodName < $1.methodName }
    let method =
      methods.first(where: { $0.methodName == configuration.method })
      ?? methods.first(where: { Self.isSupportedCallType($0.callType) })
      ?? methods.first
    configuration.method = method?.methodName
    configuration.callType = method?.callType
  }

  private func callTypeTitle(_ callType: GRPCCallType) -> LocalizedStringKey {
    switch callType {
    case .unary: return "Unary"
    case .clientStreaming: return "Client streaming"
    case .serverStreaming: return "Server streaming"
    case .bidirectionalStreaming: return "Bidirectional streaming"
    }
  }

  private static func visibleServices(from catalog: GRPCSchemaCatalog) -> [GRPCServiceDescriptor] {
    catalog.services
      .filter { !$0.name.hasPrefix("grpc.reflection.") }
      .sorted { $0.name < $1.name }
  }

  private func presentFileImporter(for kind: FileImportKind) {
    fileImportKind = kind
    isFileImporterPresented = true
  }

  private func handleFileImport(_ result: Result<[URL], Error>) {
    let importKind = fileImportKind
    fileImportKind = nil
    switch result {
    case .success(let urls):
      switch importKind {
      case .proto:
        let parentDirectories = urls.map {
          $0.deletingLastPathComponent().standardizedFileURL
        }
        securityScopedResourceAccess.retain(urls + parentDirectories)
        let paths = urls.map { $0.standardizedFileURL.path }
        configuration.protoFiles = Self.unique(configuration.protoFiles + paths)
        configuration.importPaths = Self.unique(
          configuration.importPaths + parentDirectories.map(\.path))
        configuration.descriptorSetPath = nil
        configuration.schemaKind = .localProto
      case .importDirectory:
        securityScopedResourceAccess.retain(urls)
        configuration.importPaths = Self.unique(
          configuration.importPaths + urls.map { $0.standardizedFileURL.path })
      case nil:
        break
      }
    case .failure(let error):
      let message =
        importKind == .importDirectory
        ? "Could not choose import directories: \(error.localizedDescription)"
        : "Could not choose proto files: \(error.localizedDescription)"
      onMessage(message)
    }
  }

  private func reconcileSecurityScopedResources() {
    securityScopedResourceAccess.reconcile(
      paths: configuration.protoFiles + configuration.importPaths)
  }

  private static func unique(_ paths: [String]) -> [String] {
    var seen = Set<String>()
    return paths.filter { seen.insert($0).inserted }
  }
}

struct GRPCMetadataEditorView: View {
  @Binding var metadata: [GRPCMetadataField]
  let accent: Color
  let surfaceRaised: Color

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Label("Metadata", systemImage: "list.bullet.rectangle")
            .font(.headline)
            .foregroundStyle(accent)
          Spacer()
          Button {
            metadata.append(GRPCMetadataField(name: ""))
          } label: {
            Label("Add metadata", systemImage: "plus")
          }
          .buttonStyle(.borderless)
        }

        if metadata.isEmpty {
          Text("No metadata")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
          ForEach($metadata) { $field in
            HStack(spacing: 8) {
              Toggle("Enabled", isOn: $field.enabled)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .accessibilityLabel("Enable metadata \(field.name)")
              TextField("Name", text: $field.name)
                .textFieldStyle(.roundedBorder)
              TextField("Value or {{secret:name}}", text: $field.value)
                .textFieldStyle(.roundedBorder)
              Toggle("Binary", isOn: $field.isBinary)
                .toggleStyle(.checkbox)
                .help("Binary metadata values use base64")
              Button {
                metadata.removeAll { $0.id == field.id }
              } label: {
                Image(systemName: "trash")
              }
              .buttonStyle(.borderless)
              .accessibilityLabel("Delete metadata \(field.name)")
            }
          }
        }
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .background(surfaceRaised)
      .clipShape(.rect(cornerRadius: 8))
    }
    .scrollContentBackground(.hidden)
  }
}

struct GRPCMessageEditorView: View {
  @Binding var configuration: GRPCRequestConfiguration
  let accent: Color
  let surfaceRaised: Color

  private var isValidJSON: Bool {
    Self.formatJSON(configuration.requestJSON) != nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label("Request message JSON", systemImage: "curlybraces")
          .font(.headline)
          .foregroundStyle(accent)
        Spacer()
        Button {
          if let formatted = Self.formatJSON(configuration.requestJSON) {
            configuration.requestJSON = formatted
          }
        } label: {
          Label("Format JSON", systemImage: "text.alignleft")
        }
        .buttonStyle(.borderless)
        .disabled(!isValidJSON)
        Text(isValidJSON ? "Valid JSON" : "Invalid JSON")
          .font(.caption.weight(.medium))
          .foregroundStyle(isValidJSON ? .green : .red)
      }
      CodeTextEditor(text: $configuration.requestJSON, fontSize: 13)
        .frame(minHeight: 240, idealHeight: 320)
        .background(surfaceRaised)
        .clipShape(.rect(cornerRadius: 8))
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .accessibilityLabel("gRPC request message JSON")
      Text("The JSON is validated against the selected protobuf message when sent.")
        .font(.caption)
        .foregroundStyle(.secondary)
    }
  }

  static func formatJSON(_ value: String) -> String? {
    guard let data = value.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
      let formattedData = try? JSONSerialization.data(
        withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed])
    else { return nil }
    return String(data: formattedData, encoding: .utf8)
  }
}
