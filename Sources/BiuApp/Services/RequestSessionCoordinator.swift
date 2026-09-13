import BiuCore
import BiuCoreGRPC
import Foundation
import Observation

@MainActor
struct RequestSessionContext {
  let environment: BiuCore.Environment?
  let environmentName: String
  let manifest: WorkspaceManifest?
  let workspaceRoot: URL?
  let proxy: HTTPProxyConfiguration?
  let timeout: Double
  let maxResponseBytes: Int
  let captureFullResponse: Bool
}

@MainActor
struct ResponseStorage {
  func makeFullResponseSpoolURL() throws -> URL {
    let directory = responseSpoolDirectoryURL()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory.appendingPathComponent("\(UUID().uuidString).response")
  }

  func makeResponsePreviewURL(data: Data, contentType: String) throws -> URL {
    let directory = responseSpoolDirectoryURL()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let mime =
      contentType.split(separator: ";", maxSplits: 1).first.map(String.init)?.lowercased()
      ?? "application/octet-stream"
    let fileExtension: String
    switch mime {
    case "audio/mpeg": fileExtension = "mp3"
    case "audio/wav", "audio/x-wav": fileExtension = "wav"
    case "audio/mp4": fileExtension = "m4a"
    case "video/mp4": fileExtension = "mp4"
    case "video/quicktime": fileExtension = "mov"
    case "video/webm": fileExtension = "webm"
    default: fileExtension = "media"
    }
    let url = directory.appendingPathComponent("\(UUID().uuidString).\(fileExtension)")
    try data.write(to: url, options: .atomic)
    return url
  }

  func saveFullResponse(from source: URL, to workspaceRoot: URL, requestID: UUID) throws -> URL {
    let output = workspaceRoot.appendingPathComponent(".biu/responses")
      .appendingPathComponent(
        "\(requestID.uuidString.lowercased())-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString).body"
      )
    try FileManager.default.createDirectory(
      at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: source, to: output)
    return output
  }

  func canRead(_ url: URL?) -> Bool {
    guard let url else { return false }
    return FileManager.default.fileExists(atPath: url.path)
  }

  func cleanupFullResponseSpool(_ response: ResponseState) {
    if let fullResponseURL = response.fullResponseURL {
      try? FileManager.default.removeItem(at: fullResponseURL)
    }
    response.fullResponseURL = nil
  }

  func cleanupResponsePreview(_ response: ResponseState) {
    if let previewURL = response.previewURL, !response.previewUsesFullResponseSpool {
      try? FileManager.default.removeItem(at: previewURL)
    }
    response.previewURL = nil
    response.previewUsesFullResponseSpool = false
  }

  static func cleanupStaleSpools() {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "Biu", isDirectory: true)
    guard
      let files = try? FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: [.contentModificationDateKey],
        options: [.skipsHiddenFiles])
    else { return }
    let cutoff = Date(timeIntervalSinceNow: -24 * 60 * 60)
    for file in files {
      guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey]),
        let modified = values.contentModificationDate, modified < cutoff
      else { continue }
      try? FileManager.default.removeItem(at: file)
    }
  }

  private func responseSpoolDirectoryURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("Biu", isDirectory: true)
  }
}

@MainActor
@Observable
final class RequestSessionCoordinator {
  var responseState = ResponseState()
  private(set) var responseHistory: [RunSummary] = []
  var isSending = false
  private(set) var status = "Ready"
  var sseSession = SSESessionService()
  var webSocketSession = WebSocketSessionService()
  var mqttSession = MQTTSessionService()
  var graphQLSubscriptionSession = GraphQLSubscriptionSessionService()
  var graphQLSchemaSession = GraphQLSchemaSessionService()

  var isBusy: Bool {
    isSending || sseSession.isActive || webSocketSession.isActive || mqttSession.isActive
      || graphQLSubscriptionSession.isActive || graphQLSchemaSession.isActive
  }

  @ObservationIgnored private var sendTask: Task<Void, Never>?
  @ObservationIgnored private var requestGeneration = UUID()
  @ObservationIgnored private var cookieJars: [String: CookieJar] = [:]
  @ObservationIgnored private let responseStorage = ResponseStorage()

  func start(request: RequestDocument, context: RequestSessionContext) throws {
    guard !isBusy else { return }
    guard let requestProtocol = request.requestProtocol else {
      throw BiuError.unsupported("Unsupported request protocol '\(request.protocolName)'")
    }

    switch requestProtocol {
    case .http:
      startHTTP(request: request, context: context)
    case .sse:
      startSSE(request: request, context: context)
    case .websocket:
      startWebSocket(request: request, context: context)
    case .grpc:
      startGRPC(request: request, context: context)
    case .mqtt:
      startMQTT(request: request, context: context)
    case .graphql:
      if try resolvedGraphQLOperation(request, context: context).kind == .subscription {
        startGraphQLSubscription(request: request, context: context)
      } else {
        startHTTP(request: request, context: context, protocolName: "GraphQL")
      }
    }
  }

  func reportStatus(_ message: String) {
    status = message
  }

  func cancel() {
    sendTask?.cancel()
    stopStreamingSessions()
    reportStatus("Cancelling…")
  }

  func stopForRequestSwitch() {
    requestGeneration = UUID()
    sendTask?.cancel()
    sendTask = nil
    stopStreamingSessions()
    mqttSession.resetForRequestSwitch()
    graphQLSchemaSession.clearLoadedSchema()
    isSending = false
    reportStatus("Ready")
  }

  func stopStreamingSessions() {
    if sseSession.isActive {
      sseSession.stop()
    }
    if webSocketSession.isActive {
      webSocketSession.stop()
    }
    if mqttSession.isActive {
      mqttSession.stop()
    }
    if graphQLSubscriptionSession.isActive {
      graphQLSubscriptionSession.stop()
    }
    if graphQLSchemaSession.isActive {
      graphQLSchemaSession.cancel()
    }
  }

  func clearSessionCookies() {
    cookieJars.removeAll()
  }

  func shutdown() {
    cancel()
    responseStorage.cleanupResponsePreview(responseState)
    responseStorage.cleanupFullResponseSpool(responseState)
  }

  func cleanupForNewRequest(protocolName: String = "HTTP") {
    graphQLSubscriptionSession.stop()
    graphQLSchemaSession.clearLoadedSchema()
    responseStorage.cleanupResponsePreview(responseState)
    responseStorage.cleanupFullResponseSpool(responseState)
    responseState.resetForNewRequest(protocolName: protocolName)
    responseHistory = []
    reportStatus("Ready")
  }

  func loadHistory(workspaceRoot: URL?, requestID: UUID) {
    responseHistory = fetchHistory(workspaceRoot: workspaceRoot, requestID: requestID)
  }

  func canSaveCapturedResponse() -> Bool {
    responseStorage.canRead(responseState.fullResponseURL)
  }

  func saveFullResponse(to workspaceRoot: URL, requestID: UUID) throws -> URL {
    guard let source = responseState.fullResponseURL,
      responseStorage.canRead(source)
    else {
      throw BiuError.storage("No full response is available; send the request again")
    }
    return try responseStorage.saveFullResponse(
      from: source, to: workspaceRoot, requestID: requestID)
  }

  private func startHTTP(
    request: RequestDocument, context: RequestSessionContext, protocolName: String = "HTTP"
  ) {
    let generation = UUID()
    requestGeneration = generation
    isSending = true
    reportStatus("Sending…")
    responseState.resetForSend(protocolName: protocolName)
    responseStorage.cleanupResponsePreview(responseState)
    responseStorage.cleanupFullResponseSpool(responseState)
    sendTask = Task { @MainActor [weak self] in
      guard let self else { return }
      await self.executeHTTP(request: request, context: context, generation: generation)
    }
  }

  private func executeHTTP(
    request: RequestDocument, context: RequestSessionContext, generation: UUID
  ) async {
    defer {
      if requestGeneration == generation {
        isSending = false
        sendTask = nil
      }
    }

    do {
      let fullResponseURL: URL?
      let cookieJar = cookieJar(for: context)
      if context.captureFullResponse {
        let spoolURL = try responseStorage.makeFullResponseSpoolURL()
        fullResponseURL = spoolURL
        responseState.fullResponseURL = spoolURL
      } else {
        fullResponseURL = nil
        responseState.fullResponseURL = nil
      }

      let output = try await RequestExecutionService().execute(
        request: request, environment: context.environment,
        environmentName: context.environmentName, manifest: context.manifest,
        workspaceRoot: context.workspaceRoot, proxy: context.proxy,
        cookieJar: cookieJar, fullResponseURL: fullResponseURL,
        mediaResponseDirectory: responseSpoolDirectoryURL(),
        timeout: context.timeout, maxResponseBytes: context.maxResponseBytes)
      guard requestGeneration == generation else { return }
      reportStatus(output.status)
      responseState.apply(output)
      loadHistory(workspaceRoot: context.workspaceRoot, requestID: request.id)

      let isMedia =
        output.contentType.lowercased().hasPrefix("image/")
        || output.contentType.lowercased().hasPrefix("audio/")
        || output.contentType.lowercased().hasPrefix("video/")
      if isMedia, let fullResponseURL = output.fullResponseURL {
        responseState.previewURL = fullResponseURL
        responseState.previewUsesFullResponseSpool = true
        responseState.isTruncated = false
      } else {
        responseState.isTruncated = output.isTruncated
        if output.contentType.lowercased().hasPrefix("audio/")
          || output.contentType.lowercased().hasPrefix("video/")
        {
          responseState.previewURL = try? responseStorage.makeResponsePreviewURL(
            data: output.bodyData, contentType: output.contentType)
        }
      }
    } catch is CancellationError {
      guard requestGeneration == generation else { return }
      if canSaveCapturedResponse() {
        reportStatus("Cancelled · partial response available")
        responseState.body = "Request cancelled. Use Save full response to keep any received bytes."
      } else {
        reportStatus("Cancelled")
        responseState.body = "Request cancelled before response bytes were captured."
      }
      responseState.statusCode = nil
    } catch {
      guard requestGeneration == generation else { return }
      if let biuError = error as? BiuError {
        reportStatus("\(biuError.category.rawValue.capitalized): \(biuError.localizedDescription)")
      } else {
        reportStatus("Failed")
      }
      responseState.clearAfterFailure(
        protocolName: request.requestProtocol?.displayName ?? "HTTP")
      responseState.body = error.localizedDescription
      responseStorage.cleanupResponsePreview(responseState)
      responseStorage.cleanupFullResponseSpool(responseState)
    }
  }

  private func startSSE(request: RequestDocument, context: RequestSessionContext) {
    let cookieJar = cookieJar(for: context)
    sseSession.start(
      request: request, environment: context.environment,
      environmentName: context.environmentName, manifest: context.manifest,
      workspaceRoot: context.workspaceRoot, proxy: context.proxy,
      cookieJar: cookieJar, timeout: context.timeout)
    reportStatus(sseSession.state == .failed ? sseSession.statusMessage : "SSE session started")
  }

  private func startWebSocket(request: RequestDocument, context: RequestSessionContext) {
    let cookieJar = cookieJar(for: context)
    webSocketSession.start(
      request: request, environment: context.environment,
      environmentName: context.environmentName, manifest: context.manifest,
      workspaceRoot: context.workspaceRoot, proxy: context.proxy,
      cookieJar: cookieJar, timeout: context.timeout)
    reportStatus(
      webSocketSession.state == .failed
        ? webSocketSession.statusMessage : "WebSocket session started"
    )
  }

  private func startGRPC(request: RequestDocument, context: RequestSessionContext) {
    let generation = UUID()
    requestGeneration = generation
    isSending = true
    reportStatus("Loading schema…")
    responseState.resetForSend(protocolName: "gRPC")
    responseStorage.cleanupResponsePreview(responseState)
    responseStorage.cleanupFullResponseSpool(responseState)
    sendTask = Task { @MainActor [weak self] in
      guard let self else { return }
      await self.executeGRPC(request: request, context: context, generation: generation)
    }
  }

  private func startMQTT(request: RequestDocument, context: RequestSessionContext) {
    mqttSession.start(
      request: request, environment: context.environment,
      environmentName: context.environmentName, manifest: context.manifest,
      workspaceRoot: context.workspaceRoot,
      proxy: context.proxy, timeout: context.timeout)
    reportStatus(
      mqttSession.state == .failed ? mqttSession.statusMessage : "MQTT session started")
  }

  private func startGraphQLSubscription(request: RequestDocument, context: RequestSessionContext) {
    graphQLSubscriptionSession.start(
      request: request, environment: context.environment,
      environmentName: context.environmentName, manifest: context.manifest,
      workspaceRoot: context.workspaceRoot, proxy: context.proxy,
      cookieJar: cookieJar(for: context), timeout: context.timeout)
    reportStatus(
      graphQLSubscriptionSession.state == .failed
        ? graphQLSubscriptionSession.statusMessage
        : String(localized: "GraphQL subscription started"))
  }

  private func resolvedGraphQLOperation(
    _ request: RequestDocument, context: RequestSessionContext
  ) throws -> GraphQLOperation {
    let keychain = KeychainSecretStore()
    let collector = SecretValueCollector()
    return try GraphQLRequestPreparer().resolveOperation(
      request, environment: context.environment,
      secretLookup: { name in
        guard let manifest = context.manifest, !context.environmentName.isEmpty else { return nil }
        return collector.lookup(name) {
          keychain.get(workspaceID: manifest.id, environment: context.environmentName, name: $0)
        }
      })
  }

  private func executeGRPC(
    request: RequestDocument, context: RequestSessionContext, generation: UUID
  ) async {
    defer {
      if requestGeneration == generation {
        isSending = false
        sendTask = nil
      }
    }

    do {
      reportStatus("Sending gRPC…")
      let output = try await GRPCRequestExecutionService().execute(
        request: request,
        environment: context.environment,
        environmentName: context.environmentName,
        manifest: context.manifest,
        workspaceRoot: context.workspaceRoot,
        proxy: context.proxy,
        timeout: context.timeout,
        maxResponseBytes: context.maxResponseBytes,
        onServerStreamingMessage: { [weak self] message in
          self?.responseState.appendGRPCStreamingMessage(message)
        })
      guard requestGeneration == generation else { return }
      reportStatus(output.status)
      responseState.apply(output)
      loadHistory(workspaceRoot: context.workspaceRoot, requestID: request.id)
    } catch is CancellationError {
      guard requestGeneration == generation else { return }
      reportStatus(responseState.applyGRPCCancellation())
      loadHistory(workspaceRoot: context.workspaceRoot, requestID: request.id)
    } catch {
      guard requestGeneration == generation else { return }
      if responseState.streamingMessageCount > 0 {
        responseState.finalizeGRPCStreamingBody()
        responseState.isTruncated = true
        let failureMessage =
          (error as? GRPCRequestExecutionOutputError)?.message
          ?? error.localizedDescription
        reportStatus(
          String(format: String(localized: "gRPC failed: %@"), failureMessage))
      } else {
        reportStatus(String(localized: "gRPC failed"))
        responseState.clearAfterFailure(protocolName: "gRPC")
        responseState.body = error.localizedDescription
      }
      loadHistory(workspaceRoot: context.workspaceRoot, requestID: request.id)
      responseStorage.cleanupResponsePreview(responseState)
      responseStorage.cleanupFullResponseSpool(responseState)
    }
  }

  func cookieJar(
    environmentName: String, manifest: WorkspaceManifest?, workspaceRoot: URL?
  ) -> CookieJar {
    let cookieKey =
      "\(manifest?.id.uuidString ?? workspaceRoot?.path ?? "scratch"):\(environmentName)"
    let cookieJar = cookieJars[cookieKey] ?? CookieJar()
    cookieJars[cookieKey] = cookieJar
    return cookieJar
  }

  private func cookieJar(for context: RequestSessionContext) -> CookieJar {
    cookieJar(
      environmentName: context.environmentName, manifest: context.manifest,
      workspaceRoot: context.workspaceRoot)
  }

  private func fetchHistory(workspaceRoot: URL?, requestID: UUID) -> [RunSummary] {
    guard let workspaceRoot,
      let database = try? LocalDatabase(
        path: workspaceRoot.appendingPathComponent(".biu/local.sqlite"))
    else { return [] }
    return (try? database.recentRuns(for: requestID, limit: 20)) ?? []
  }

  private func responseSpoolDirectoryURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("Biu", isDirectory: true)
  }
}
