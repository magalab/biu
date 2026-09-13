import BiuCore
import Foundation

struct RequestExecutionOutput {
  let runID: UUID
  let protocolName: String
  let status: String
  let statusCode: Int
  let duration: String
  let byteCount: Int
  let response: String
  let prettyResponse: String
  let responseTree: [JSONTreeNode]
  let bodyData: Data
  let contentType: String
  let headerRows: [ResponseHeaderRow]
  let cookieRows: [ResponseCookieRow]
  let isTruncated: Bool
  let assertionEvaluations: [AssertionEvaluation]
  let graphqlErrors: [GraphQLError]
  let fullResponseURL: URL?
}

struct RequestExecutionService {
  func execute(
    request: RequestDocument,
    environment: BiuCore.Environment?,
    environmentName: String,
    manifest: WorkspaceManifest?,
    workspaceRoot: URL?,
    proxy: HTTPProxyConfiguration?,
    cookieJar: CookieJar,
    fullResponseURL: URL?,
    mediaResponseDirectory: URL?,
    timeout: Double,
    maxResponseBytes: Int
  ) async throws -> RequestExecutionOutput {
    guard let requestProtocol = request.requestProtocol else {
      throw BiuError.unsupported(
        "Unsupported request protocol '\(request.protocolName)'")
    }
    guard requestProtocol == .http || requestProtocol == .graphql else {
      throw BiuError.unsupported(
        "\(requestProtocol.displayName) requests must be started as a session")
    }
    let keychain = KeychainSecretStore()
    let secretValues = SecretValueCollector()
    let secretLookup: VariableResolver.SecretLookup = { name in
      guard let manifest, !environmentName.isEmpty else { return nil }
      return secretValues.lookup(name) {
        keychain.get(workspaceID: manifest.id, environment: environmentName, name: $0)
      }
    }
    let prepared: PreparedRequest
    if requestProtocol == .graphql {
      prepared = try GraphQLRequestPreparer().prepare(
        request, environment: environment, secretLookup: secretLookup,
        fileBaseURL: workspaceRoot
      ).request
    } else {
      prepared = try RequestPreparer().prepare(
        request, environment: environment, secretLookup: secretLookup,
        fileBaseURL: workspaceRoot)
    }

    let snapshot = try SnapshotFactory().make(
      for: request,
      preparedRequest: prepared,
      environment: environment,
      environmentName: environmentName.isEmpty ? nil : environmentName,
      secretValues: secretValues.values,
      cookieNames: cookieJar.snapshotNames(),
      transport: SnapshotTransportSettings(
        timeout: timeout, proxyHost: proxy?.host, proxyPort: proxy?.port))
    let database = try workspaceRoot.map {
      try LocalDatabase(path: $0.appendingPathComponent(".biu/local.sqlite"))
    }
    let result = try await ExecutionCoordinator(database: database).run(
      snapshot,
      operation: {
        try await HTTPClient(
          timeout: timeout,
          maxResponseBytes: maxResponseBytes,
          cookieJar: cookieJar, proxy: proxy, fullResponseURL: fullResponseURL,
          mediaResponseDirectory: mediaResponseDirectory
        ).send(prepared)
      },
      snapshotForResult: { result in
        var completed = snapshot.withResponseTruncated(result.isTruncated)
        completed.cookieNames = cookieJar.snapshotNames()
        return completed
      })

    let redactor = Redactor()
    let graphqlAnalysis =
      requestProtocol == .graphql ? GraphQLResponseAnalyzer.analyze(result.body) : nil
    let graphqlErrors =
      graphqlAnalysis?.errors.map { error in
        GraphQLError(
          message: redactor.redact(error.message, secrets: secretValues.values),
          path: error.path.map { redactor.redact($0, secrets: secretValues.values) })
      } ?? []
    var response = redactor.redact(
      String(data: result.body, encoding: .utf8) ?? "<binary response>",
      secrets: secretValues.values)
    let responseTree: [JSONTreeNode]
    if let object = try? JSONSerialization.jsonObject(with: Data(response.utf8)) {
      responseTree = [ResponsePresentationFormatter.jsonTree(object)]
    } else {
      responseTree = []
    }
    let prettyResponse: String
    if let object = try? JSONSerialization.jsonObject(with: result.body),
      let data = try? JSONSerialization.data(
        withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
      let pretty = String(data: data, encoding: .utf8)
    {
      prettyResponse = redactor.redact(pretty, secrets: secretValues.values)
    } else {
      prettyResponse = ""
    }
    let contentType =
      result.headerFields.first {
        $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame
      }?.value ?? ""
    if !prettyResponse.isEmpty, let database {
      do {
        try database.storeResponse(
          runID: snapshot.runID, body: prettyResponse, contentType: contentType)
      } catch {
        BiuLogger(category: .execution).error("history response record failed")
      }
    }
    let headerRows = result.headerFields.sorted {
      let nameOrder = $0.name.localizedCaseInsensitiveCompare($1.name)
      return nameOrder == .orderedSame ? $0.value < $1.value : nameOrder == .orderedAscending
    }.enumerated().map { index, header in
      ResponseHeaderRow(
        id: "\(index)-\(header.name.lowercased())",
        name: header.name,
        value: Self.responseHeaderValue(
          header.name, value: header.value, redactor: redactor,
          secretValues: secretValues.values))
    }
    let cookieRows = Self.responseCookieRows(
      from: result.headerFields, url: prepared.url)
    let evaluations = AssertionEvaluator().evaluate(
      request.assertions, statusCode: result.statusCode, headers: result.headers,
      body: result.body, bodyIsTruncated: result.isTruncated
    )
    .map { $0.redacted(using: redactor, secrets: secretValues.values) }
    let failures = evaluations.filter { !$0.passed }
    if !failures.isEmpty, requestProtocol != .graphql {
      response +=
        "\n\nAssertions:\n"
        + evaluations.map {
          "[\($0.passed ? "PASS" : "FAIL")] "
            + redactor.redact($0.message, secrets: secretValues.values)
        }.joined(separator: "\n")
    }

    let duration = ResponsePresentationFormatter.duration(result.duration)
    let statusLabel: String
    if requestProtocol == .graphql {
      if !(200..<400).contains(result.statusCode) {
        statusLabel = String(localized: "GraphQL HTTP failure")
      } else if graphqlAnalysis?.isValidResponse == false || graphqlAnalysis == nil {
        statusLabel = String(localized: "GraphQL invalid response")
      } else if graphqlAnalysis?.isPartialData == true {
        statusLabel = String(localized: "GraphQL partial data")
      } else if !graphqlErrors.isEmpty {
        statusLabel = String(localized: "GraphQL errors")
      } else {
        statusLabel = String(localized: "GraphQL")
      }
    } else {
      statusLabel = (200..<400).contains(result.statusCode) ? "HTTP" : "HTTP failure"
    }
    let truncated = result.isTruncated ? String(localized: " · response truncated") : ""
    let assertionStatus =
      failures.isEmpty
      ? ""
      : String(
        format: String(localized: " · %lld assertion failure(s)"), Int64(failures.count))
    let graphqlErrorStatus =
      graphqlErrors.isEmpty
      ? ""
      : String(
        format: String(localized: " · %lld GraphQL error(s)"),
        Int64(graphqlErrors.count))
    return RequestExecutionOutput(
      runID: snapshot.runID,
      protocolName: requestProtocol == .graphql ? "GraphQL" : "HTTP",
      status:
        "\(statusLabel) \(result.statusCode) · \(result.totalBytes) bytes · \(duration)\(truncated)\(assertionStatus)\(graphqlErrorStatus)",
      statusCode: result.statusCode,
      duration: duration,
      byteCount: result.totalBytes,
      response: response,
      prettyResponse: prettyResponse,
      responseTree: responseTree,
      bodyData: result.body,
      contentType: contentType,
      headerRows: headerRows,
      cookieRows: cookieRows,
      isTruncated: result.isTruncated,
      assertionEvaluations: evaluations,
      graphqlErrors: graphqlErrors,
      fullResponseURL: result.fullResponseURL)
  }

  private static func responseCookieRows(
    from headers: [HTTPHeader], url: URL
  ) -> [ResponseCookieRow] {
    let cookies = headers.filter {
      $0.name.caseInsensitiveCompare("Set-Cookie") == .orderedSame
    }.flatMap { header in
      HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header.value], for: url)
    }
    return cookies.enumerated().map { index, cookie in
      ResponseCookieRow(
        id: "\(index)-\(cookie.name)-\(cookie.domain)-\(cookie.path)",
        name: cookie.name,
        value: "<redacted>",
        domain: cookie.domain,
        path: cookie.path.isEmpty ? "/" : cookie.path,
        expires: cookie.expiresDate,
        isSecure: cookie.isSecure,
        isHTTPOnly: cookie.isHTTPOnly)
    }
  }

  private static func responseHeaderValue(
    _ name: String, value: String, redactor: Redactor, secretValues: [String]
  ) -> String {
    let sensitiveNames: Set<String> = [
      "authorization", "proxy-authorization", "cookie", "set-cookie", "www-authenticate",
      "x-api-key", "api-key",
    ]
    guard !sensitiveNames.contains(name.lowercased()) else { return "<redacted>" }
    return redactor.redact(value, secrets: secretValues)
  }
}
