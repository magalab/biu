import BiuCore
import BiuCoreGRPC
import Foundation

struct GRPCRequestExecutionOutputError: Error, LocalizedError, Sendable {
  let message: String

  var errorDescription: String? { message }
}

private enum GRPCCallResult: Sendable {
  case unary(GRPCUnaryResult)
  case serverStreaming(GRPCStreamingResult)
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
    maxResponseBytes: Int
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
        maxResponseBytes: maxResponseBytes)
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
    maxResponseBytes: Int
  ) async throws -> RequestExecutionOutput {
    let keychain = KeychainSecretStore()
    let secretValues = SecretValueCollector()

    do {
      guard proxy == nil else {
        throw GRPCClientError.unsupportedProxy
      }
      guard let configuration = request.grpc else {
        throw BiuError.validation("gRPC request configuration is missing")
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
      var schemaConfiguration = configuration
      schemaConfiguration.endpoint = prepared.endpoint.absoluteString
      schemaConfiguration.metadata = prepared.metadata
      try schemaConfiguration.validate()
      let schemaInput = try GRPCSchemaSourceLoader().input(
        for: schemaConfiguration, workspaceRoot: workspaceRoot)
      let catalog = try await GRPCSchemaResolver().resolve(
        schemaInput, maxResponseBytes: maxResponseBytes)
      guard let service = prepared.service, !service.isEmpty else {
        throw BiuError.validation("Choose a gRPC service before sending")
      }
      guard let methodName = prepared.method, !methodName.isEmpty else {
        throw BiuError.validation("Choose a gRPC method before sending")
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
      let client = GRPCDynamicClient(codec: GRPCDynamicMessageCodec(registry: catalog.registry))
      guard method.callType == .unary || method.callType == .serverStreaming else {
        throw GRPCClientError.unsupportedCallType(method.callType)
      }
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
          case .serverStreaming:
            return .serverStreaming(
              try await client.serverStreaming(
                endpoint: prepared.endpoint,
                method: method,
                requestJSON: prepared.requestJSON,
                metadata: prepared.metadata,
                deadlineMilliseconds: prepared.deadlineMilliseconds,
                maxResponseBytes: maxResponseBytes))
          case .clientStreaming, .bidirectionalStreaming:
            throw GRPCClientError.unsupportedCallType(method.callType)
          }
        },
        summaryForResult: { result in
          switch result {
          case .unary(let result):
            return
              "gRPC \(method.serviceName)/\(method.methodName) · \(result.responseBytes.count) bytes"
          case .serverStreaming(let result):
            let bytes = result.responseMessages.reduce(0) { $0 + $1.bytes.count }
            return
              "gRPC \(method.serviceName)/\(method.methodName) · \(result.responseMessages.count) messages · \(bytes) bytes"
          }
        },
        summaryForFailure: {
          "gRPC \(method.serviceName)/\(method.methodName) failed"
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
      case .serverStreaming(let result):
        responseJSON = result.responseMessages.map { $0.json }.joined(separator: "\n\n")
        responseByteCount = result.responseMessages.reduce(0) { $0 + $1.bytes.count }
        initialMetadata = result.initialMetadata
        trailingMetadata = result.trailingMetadata
        duration = result.duration
        isStreaming = true
      }
      let redactor = Redactor()
      let responseData = Data(responseJSON.utf8)
      let responseHeaders = (initialMetadata + trailingMetadata).reduce(into: [String: String]()) {
        result, item in
        result[item.name.lowercased()] = item.value
      }
      let streamingMessageBodies: [Data]? =
        switch result {
        case .unary:
          nil
        case .serverStreaming(let result):
          result.responseMessages.map { Data($0.json.utf8) }
        }
      let assertionEvaluations = Self.evaluateAssertions(
        request.assertions,
        statusCode: 0,
        headers: responseHeaders,
        body: responseData,
        streamingMessageBodies: streamingMessageBodies
      )
      .map { $0.redacted(using: redactor, secrets: secretValues.values) }
      let assertionFailures = assertionEvaluations.filter { !$0.passed }
      let response = redactor.redact(responseJSON, secrets: secretValues.values)
      var displayResponse = response
      if !assertionFailures.isEmpty {
        displayResponse +=
          "\n\nAssertions:\n"
          + assertionEvaluations.map {
            "[\($0.passed ? "PASS" : "FAIL")] "
              + redactor.redact($0.message, secrets: secretValues.values)
          }.joined(separator: "\n")
      }
      let prettyResponse = isStreaming ? response : Self.prettyJSON(response) ?? response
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
      let messageCount: Int
      switch result {
      case .unary: messageCount = 1
      case .serverStreaming(let result): messageCount = result.responseMessages.count
      }
      return RequestExecutionOutput(
        runID: snapshot.runID,
        protocolName: "gRPC",
        status:
          "gRPC OK · \(messageCount) message(s) · \(responseByteCount) bytes · \(durationLabel)"
          + (assertionFailures.isEmpty
            ? "" : " · \(assertionFailures.count) assertion failure(s)"),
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
        fullResponseURL: nil)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      let message = Redactor().redact(error.localizedDescription, secrets: secretValues.values)
      throw GRPCRequestExecutionOutputError(message: message)
    }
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

  private static func metadataRows(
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
