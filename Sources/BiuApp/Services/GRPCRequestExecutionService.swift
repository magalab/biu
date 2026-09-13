import BiuCore
import BiuCoreGRPC
import Foundation

struct GRPCRequestExecutionOutputError: Error, LocalizedError, Sendable {
  let message: String

  var errorDescription: String? { message }
}

private enum GRPCCallResult: Sendable {
  case unary(GRPCUnaryResult)
  case clientStreaming(GRPCUnaryResult)
  case serverStreaming(GRPCStreamingResult)
}

private final class GRPCStreamingProgress: @unchecked Sendable {
  private let lock = NSLock()
  private var receivedMessageCount = 0

  func recordMessage() {
    lock.lock()
    receivedMessageCount += 1
    lock.unlock()
  }

  var count: Int {
    lock.lock()
    defer { lock.unlock() }
    return receivedMessageCount
  }
}

struct GRPCRequestExecutionService {
  func execute(
    request: RequestDocument,
    environment: BiuCore.Environment?,
    environmentName: String,
    manifest: WorkspaceManifest?,
    workspaceRoot: URL?,
    proxy: HTTPProxyConfiguration?,
    timeout: Double,
    maxResponseBytes: Int,
    onServerStreamingMessage: (@MainActor @Sendable (GRPCStreamingMessage) -> Void)? = nil
  ) async throws -> RequestExecutionOutput {
    try await Self.withTimeout(seconds: timeout) {
      try await self.executeWithoutTimeout(
        request: request,
        environment: environment,
        environmentName: environmentName,
        manifest: manifest,
        workspaceRoot: workspaceRoot,
        proxy: proxy,
        timeout: timeout,
        maxResponseBytes: maxResponseBytes,
        onServerStreamingMessage: onServerStreamingMessage)
    }
  }

  private func executeWithoutTimeout(
    request: RequestDocument,
    environment: BiuCore.Environment?,
    environmentName: String,
    manifest: WorkspaceManifest?,
    workspaceRoot: URL?,
    proxy: HTTPProxyConfiguration?,
    timeout: Double,
    maxResponseBytes: Int,
    onServerStreamingMessage: (@MainActor @Sendable (GRPCStreamingMessage) -> Void)?
  ) async throws -> RequestExecutionOutput {
    let keychain = KeychainSecretStore()
    let secretValues = SecretValueCollector()

    do {
      guard proxy == nil else {
        throw GRPCClientError.unsupportedProxy
      }
      guard let configuration = request.grpc else {
        throw BiuError.validation(String(localized: "gRPC request configuration is missing"))
      }
      let prepared = try RequestPreparer().prepareGRPC(
        request,
        environment: environment,
        secretLookup: { name in
          guard let manifest, !environmentName.isEmpty else { return nil }
          return secretValues.lookup(name) {
            keychain.get(workspaceID: manifest.id, environment: environmentName, name: $0)
          }
        })
      let customCACertificatePEM = try GRPCCertificateLoader.load(
        prepared.tls, workspaceRoot: workspaceRoot)
      var schemaConfiguration = configuration
      schemaConfiguration.endpoint = prepared.endpoint.absoluteString
      schemaConfiguration.metadata = prepared.metadata
      schemaConfiguration.tls = prepared.tls
      try schemaConfiguration.validate()
      let schemaInput = try GRPCSchemaSourceLoader().input(
        for: schemaConfiguration, workspaceRoot: workspaceRoot)
      let catalog = try await GRPCSchemaResolver().resolve(
        schemaInput,
        maxResponseBytes: maxResponseBytes,
        customCACertificatePEM: customCACertificatePEM)
      guard let service = prepared.service, !service.isEmpty else {
        throw BiuError.validation(String(localized: "Choose a gRPC service before sending"))
      }
      guard let methodName = prepared.method, !methodName.isEmpty else {
        throw BiuError.validation(String(localized: "Choose a gRPC method before sending"))
      }
      let method = try catalog.method(service: service, method: methodName)

      var snapshotRequest = request
      var snapshotConfiguration = configuration
      snapshotConfiguration.schemaFingerprint = catalog.fingerprint
      snapshotConfiguration.service = prepared.service
      snapshotConfiguration.method = prepared.method
      snapshotRequest.grpc = snapshotConfiguration
      snapshotRequest.method = .get
      snapshotRequest.url = prepared.endpoint.absoluteString
      let snapshot = try SnapshotFactory().make(
        for: snapshotRequest,
        environment: environment,
        environmentName: environmentName.isEmpty ? nil : environmentName,
        secretValues: secretValues.values,
        transport: SnapshotTransportSettings(timeout: timeout))
      let database = try workspaceRoot.map {
        try LocalDatabase(path: $0.appendingPathComponent(".biu/local.sqlite"))
      }
      let client = GRPCDynamicClient(
        codec: GRPCDynamicMessageCodec(registry: catalog.registry),
        customCACertificatePEM: customCACertificatePEM)
      guard method.callType.isSupportedByCurrentClient else {
        throw GRPCClientError.unsupportedCallType(method.callType)
      }
      let clientStreamingRequestMessages: [String]? =
        if method.callType == .clientStreaming {
          try Self.clientStreamingRequestMessages(from: prepared.requestJSON)
        } else {
          nil
        }
      let clientStreamingRequestCount = clientStreamingRequestMessages?.count ?? 0
      let streamingProgress = GRPCStreamingProgress()
      let redactor = Redactor()
      let result: GRPCCallResult = try await ExecutionCoordinator(database: database).run(
        snapshot,
        operation: {
          switch method.callType {
          case .unary:
            return .unary(
              try await client.unary(
                endpoint: prepared.endpoint,
                method: method,
                requestJSON: prepared.requestJSON,
                metadata: prepared.metadata,
                deadlineMilliseconds: prepared.deadlineMilliseconds,
                maxResponseBytes: maxResponseBytes))
          case .clientStreaming:
            return .clientStreaming(
              try await client.clientStreaming(
                endpoint: prepared.endpoint,
                method: method,
                requestJSONs: clientStreamingRequestMessages ?? [],
                metadata: prepared.metadata,
                deadlineMilliseconds: prepared.deadlineMilliseconds,
                maxResponseBytes: maxResponseBytes))
          case .serverStreaming:
            return .serverStreaming(
              try await client.serverStreaming(
                endpoint: prepared.endpoint,
                method: method,
                requestJSON: prepared.requestJSON,
                metadata: prepared.metadata,
                deadlineMilliseconds: prepared.deadlineMilliseconds,
                maxResponseBytes: maxResponseBytes,
                onMessage: { message in
                  streamingProgress.recordMessage()
                  onServerStreamingMessage?(
                    GRPCStreamingMessage(
                      responseBytes: message.responseBytes,
                      responseJSON: redactor.redact(
                        message.responseJSON, secrets: secretValues.values)))
                }))
          case .bidirectionalStreaming:
            throw GRPCClientError.unsupportedCallType(method.callType)
          }
        },
        summaryForResult: { result in
          switch result {
          case .unary(let result):
            return Self.historySummary(
              serviceName: method.serviceName, methodName: method.methodName,
              messageCount: 1, responseByteCount: result.responseBytes.count)
          case .clientStreaming(let result):
            return Self.clientStreamingHistorySummary(
              serviceName: method.serviceName, methodName: method.methodName,
              sentMessageCount: clientStreamingRequestCount,
              responseByteCount: result.responseBytes.count)
          case .serverStreaming(let result):
            let bytes = result.responseMessages.reduce(0) { $0 + $1.bytes.count }
            return Self.historySummary(
              serviceName: method.serviceName, methodName: method.methodName,
              messageCount: result.responseMessages.count, responseByteCount: bytes)
          }
        },
        summaryForCancellation: {
          Self.cancellationHistorySummary(
            serviceName: method.serviceName, methodName: method.methodName,
            receivedMessageCount: streamingProgress.count)
        },
        summaryForFailure: {
          String(
            format: String(localized: "gRPC call failed: %@/%@"),
            method.serviceName, method.methodName)
        })
      let responseJSON: String
      let responseByteCount: Int
      let initialMetadata: [GRPCMetadataItem]
      let trailingMetadata: [GRPCMetadataItem]
      let duration: Duration
      let isStreaming: Bool
      switch result {
      case .unary(let result):
        responseJSON = result.responseJSON
        responseByteCount = result.responseBytes.count
        initialMetadata = result.initialMetadata
        trailingMetadata = result.trailingMetadata
        duration = result.duration
        isStreaming = false
      case .clientStreaming(let result):
        responseJSON = result.responseJSON
        responseByteCount = result.responseBytes.count
        initialMetadata = result.initialMetadata
        trailingMetadata = result.trailingMetadata
        duration = result.duration
        isStreaming = false
      case .serverStreaming(let result):
        responseJSON = result.responseMessages.map { $0.json }.joined(separator: "\n\n")
        responseByteCount = result.responseMessages.reduce(0) { $0 + $1.bytes.count }
        initialMetadata = result.initialMetadata
        trailingMetadata = result.trailingMetadata
        duration = result.duration
        isStreaming = true
      }
      let assertionBodyData = Data(responseJSON.utf8)
      let responseHeaders = (initialMetadata + trailingMetadata).reduce(into: [String: String]()) {
        result, item in
        result[item.name.lowercased()] = item.value
      }
      let streamingMessageBodies: [Data]? =
        switch result {
        case .unary, .clientStreaming:
          nil
        case .serverStreaming(let result):
          result.responseMessages.map { Data($0.json.utf8) }
        }
      let assertionEvaluations = Self.evaluateAssertions(
        request.assertions,
        statusCode: 0,
        headers: responseHeaders,
        body: assertionBodyData,
        streamingMessageBodies: streamingMessageBodies
      )
      .map { $0.redacted(using: redactor, secrets: secretValues.values) }
      let assertionFailures = assertionEvaluations.filter { !$0.passed }
      let response = redactor.redact(responseJSON, secrets: secretValues.values)
      let responseData = Data(response.utf8)
      var displayResponse = response
      if !assertionFailures.isEmpty {
        displayResponse +=
          "\n\nAssertions:\n"
          + assertionEvaluations.map {
            "[\($0.passed ? "PASS" : "FAIL")] "
              + redactor.redact($0.message, secrets: secretValues.values)
          }.joined(separator: "\n")
      }
      let prettyResponse: String
      switch result {
      case .unary, .clientStreaming:
        prettyResponse = Self.prettyJSON(response) ?? response
      case .serverStreaming(let result):
        prettyResponse = Self.prettyStreamingResponse(
          result.responseMessages, redactor: redactor, secrets: secretValues.values)
      }
      if !isStreaming, let database {
        do {
          try database.storeResponse(
            runID: snapshot.runID, body: prettyResponse, contentType: "application/json")
        } catch {
          BiuLogger(category: .execution).error("history response record failed")
        }
      }
      let responseTree: [JSONTreeNode]
      if !isStreaming, let object = try? JSONSerialization.jsonObject(with: Data(response.utf8)) {
        responseTree = [ResponsePresentationFormatter.jsonTree(object)]
      } else {
        responseTree = []
      }
      let initialRows = Self.metadataRows(
        initialMetadata, prefix: "initial", redactor: redactor,
        secretValues: secretValues.values)
      let trailingRows = Self.metadataRows(
        trailingMetadata, prefix: "trailer", redactor: redactor,
        secretValues: secretValues.values)
      let durationLabel = ResponsePresentationFormatter.duration(duration)
      var status: String
      switch result {
      case .unary:
        status = String(
          format: String(localized: "gRPC OK · %lld message(s) · %lld bytes · %@"),
          Int64(1), Int64(responseByteCount), durationLabel)
      case .clientStreaming:
        status = String(
          format: String(
            localized:
              "gRPC OK · %lld request message(s) · 1 response message · %lld bytes · %@"),
          Int64(clientStreamingRequestCount), Int64(responseByteCount), durationLabel)
      case .serverStreaming(let result):
        status = String(
          format: String(localized: "gRPC OK · %lld message(s) · %lld bytes · %@"),
          Int64(result.responseMessages.count), Int64(responseByteCount), durationLabel)
      }
      if !assertionFailures.isEmpty {
        status += String(
          format: String(localized: " · %lld assertion failure(s)"),
          Int64(assertionFailures.count))
      }
      return RequestExecutionOutput(
        runID: snapshot.runID,
        protocolName: "gRPC",
        status: status,
        statusCode: 0,
        duration: durationLabel,
        byteCount: responseByteCount,
        response: displayResponse,
        prettyResponse: prettyResponse,
        responseTree: responseTree,
        bodyData: responseData,
        contentType: "application/json",
        headerRows: initialRows + trailingRows,
        cookieRows: [],
        isTruncated: false,
        assertionEvaluations: assertionEvaluations,
        graphqlErrors: [],
        fullResponseURL: nil)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      let message = Redactor().redact(error.localizedDescription, secrets: secretValues.values)
      throw GRPCRequestExecutionOutputError(message: message)
    }
  }

  static func clientStreamingRequestMessages(from json: String) throws -> [String] {
    guard let data = json.data(using: .utf8),
      let values = try? JSONSerialization.jsonObject(
        with: data) as? [Any]
    else {
      throw GRPCRequestExecutionOutputError(
        message: String(
          localized: "Client-streaming request must be a JSON array of protobuf messages"))
    }

    return try values.map { value in
      guard let object = value as? [String: Any],
        let data = try? JSONSerialization.data(
          withJSONObject: object, options: [.sortedKeys]),
        let message = String(data: data, encoding: .utf8)
      else {
        throw GRPCRequestExecutionOutputError(
          message: String(localized: "Each client-streaming request must be a JSON object"))
      }
      return message
    }
  }

  static func isValidClientStreamingRequestJSON(_ json: String) -> Bool {
    (try? clientStreamingRequestMessages(from: json)) != nil
  }

  static func historySummary(
    serviceName: String, methodName: String, messageCount: Int, responseByteCount: Int
  ) -> String {
    String(
      format: String(localized: "gRPC %@/%@ · %lld message(s) · %lld bytes"),
      serviceName, methodName, Int64(messageCount), Int64(responseByteCount))
  }

  static func clientStreamingHistorySummary(
    serviceName: String, methodName: String, sentMessageCount: Int, responseByteCount: Int
  ) -> String {
    String(
      format: String(localized: "gRPC %@/%@ · %lld request message(s) · %lld response bytes"),
      serviceName, methodName, Int64(sentMessageCount), Int64(responseByteCount))
  }

  static func cancellationHistorySummary(
    serviceName: String, methodName: String, receivedMessageCount: Int
  ) -> String {
    String(
      format: String(localized: "gRPC %@/%@ cancelled · %lld message(s) retained"),
      serviceName, methodName, Int64(receivedMessageCount))
  }

  static func prettyStreamingResponse(
    _ messages: [(bytes: Data, json: String)], redactor: Redactor, secrets: [String]
  ) -> String {
    messages.map { message in
      redactor.redact(message.json, secrets: secrets)
    }.joined(separator: "\n\n")
  }

  static func evaluateAssertions(
    _ assertions: [Assertion],
    statusCode: Int,
    headers: [String: String],
    body: Data,
    streamingMessageBodies: [Data]? = nil
  ) -> [AssertionEvaluation] {
    let evaluator = AssertionEvaluator()
    guard let streamingMessageBodies else {
      return evaluator.evaluate(assertions, statusCode: statusCode, headers: headers, body: body)
    }

    return assertions.map { assertion in
      guard assertion.target.caseInsensitiveCompare("json") == .orderedSame else {
        return evaluator.evaluate(
          [assertion], statusCode: statusCode, headers: headers, body: body)[0]
      }

      let messageEvaluations = streamingMessageBodies.map { messageBody in
        evaluator.evaluate(
          [assertion], statusCode: statusCode, headers: headers, body: messageBody)[0]
      }
      guard !messageEvaluations.isEmpty else {
        return AssertionEvaluation(
          assertion: assertion,
          passed: false,
          message: "no response messages were returned")
      }
      guard messageEvaluations.allSatisfy(\.passed) else {
        let failedIndex = messageEvaluations.firstIndex(where: { !$0.passed }) ?? 0
        return AssertionEvaluation(
          assertion: assertion,
          passed: false,
          message: "response message \(failedIndex + 1)/\(messageEvaluations.count): "
            + messageEvaluations[failedIndex].message)
      }
      return AssertionEvaluation(
        assertion: assertion,
        passed: true,
        message: "passed for all \(messageEvaluations.count) response messages")
    }
  }

  private static func prettyJSON(_ value: String) -> String? {
    guard let data = value.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data),
      let prettyData = try? JSONSerialization.data(
        withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    else { return nil }
    return String(data: prettyData, encoding: .utf8)
  }

  static func metadataRows(
    _ items: [GRPCMetadataItem], prefix: String, redactor: Redactor, secretValues: [String]
  ) -> [ResponseHeaderRow] {
    items.enumerated().map { index, item in
      let value: String
      if isSensitiveMetadataName(item.name) {
        value = "<redacted>"
      } else if item.isBinary {
        value = "<binary: \(item.value.count) chars>"
      } else {
        value = redactor.redact(item.value, secrets: secretValues)
      }
      return ResponseHeaderRow(
        id: "grpc-\(prefix)-\(index)-\(item.name)",
        name: "\(prefix): \(item.name)",
        value: value)
    }
  }

  private static func isSensitiveMetadataName(_ name: String) -> Bool {
    let normalized = name.lowercased()
    return [
      "authorization", "proxy-authorization", "cookie", "set-cookie", "www-authenticate",
      "x-api-key", "api-key", "last-event-id", "sec-websocket-protocol",
    ].contains(normalized) || normalized.hasPrefix("x-secret-")
  }

  static func withTimeout<T: Sendable>(
    seconds: TimeInterval, operation: @escaping @Sendable () async throws -> T
  ) async throws -> T {
    guard seconds.isFinite, seconds > 0 else { return try await operation() }
    return try await withThrowingTaskGroup(of: T.self) { group in
      group.addTask { try await operation() }
      group.addTask {
        try await Task.sleep(for: .seconds(seconds))
        throw GRPCClientError.timeout
      }
      defer { group.cancelAll() }
      guard let result = try await group.next() else {
        throw GRPCClientError.timeout
      }
      return result
    }
  }
}
