import BiuCoreGRPC
import Foundation
import SwiftUI
import XCTest

@testable import BiuApp
@testable import BiuCore

@MainActor
final class UITests: XCTestCase {
  func testMainRequestEditorCanBeConstructed() {
    let view = ContentView()
    _ = view.body
  }

  func testGraphQLRequestEditorAndTabsCanBeConstructed() {
    let configuration = GraphQLRequestConfiguration(
      query: "query Viewer { viewer { id } }", variablesJSON: "{}")
    let view = GraphQLRequestEditorView(
      configuration: .constant(configuration), accent: .purple, surfaceRaised: .black,
      request: RequestDocument(
        name: "GraphQL", protocolName: "graphql", method: .post,
        url: "https://example.com/graphql", graphql: configuration),
      environment: nil, manifest: nil, environmentName: "", workspaceRoot: nil,
      proxy: nil, schemaSession: GraphQLSchemaSessionService(), graphQLCookieJar: { CookieJar() })

    _ = view.body
    let tabs = RequestTab.visibleTabs(for: .graphql, method: .post)
    XCTAssertTrue(tabs.contains(.body))
    XCTAssertTrue(tabs.contains(.auth))
    XCTAssertTrue(tabs.contains(.variables))
  }

  func testGraphQLSubscriptionPanelAndSchemaSessionCanBeConstructed() {
    let session = GraphQLSubscriptionSessionService()
    let panel = GraphQLSubscriptionSessionPanelView(
      service: session, surface: .black, surfaceRaised: .gray, accent: .purple)

    _ = panel.body
    XCTAssertEqual(session.state, .idle)
    XCTAssertTrue(session.events.isEmpty)
  }

  func testGraphQLSubscriptionAckWaitHasATimeout() async {
    let connection = WebSocketConnection(
      url: URL(string: "wss://example.test/graphql")!,
      send: { _ in },
      receive: {
        try await Task.sleep(for: .seconds(1))
        return .text("{}")
      },
      ping: { WebSocketPingResult(latency: 0) },
      close: { _, _ in },
      cancel: {})

    do {
      _ = try await GraphQLSubscriptionSessionService.receiveWithTimeout(
        from: connection, timeout: 0.01)
      XCTFail("Expected the connection acknowledgement wait to time out")
    } catch let error as BiuError {
      XCTAssertEqual(error.category, .timeout)
    } catch {
      XCTFail("Unexpected error: \(error)")
    }
  }

  func testGraphQLSchemaLocalPathRequiresWorkspace() {
    let schemaURL = URL(fileURLWithPath: "/tmp/schema.graphql")
    XCTAssertNil(GraphQLSchemaSessionService.localPath(for: schemaURL, workspaceRoot: nil))

    let workspaceRoot = URL(fileURLWithPath: "/tmp/biu-workspace")
    XCTAssertEqual(
      GraphQLSchemaSessionService.localPath(
        for: workspaceRoot.appendingPathComponent("schema.graphql"),
        workspaceRoot: workspaceRoot),
      "schema.graphql")
  }

  func testGraphQLSchemaSessionLoadsWorkspaceRelativeSDLWithoutSecurityScope() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-graphql-schema-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("type Query { viewer: String }".utf8)
      .write(to: root.appendingPathComponent("schema.graphql"))

    let service = GraphQLSchemaSessionService()
    service.loadLocal(
      from: root.appendingPathComponent("schema.graphql"), workspaceRoot: root, endpoint: nil)

    for _ in 0..<100 where service.isLoading {
      try await Task.sleep(for: .milliseconds(10))
    }

    XCTAssertFalse(service.isLoading)
    XCTAssertEqual(service.loadedPath, "schema.graphql")
    XCTAssertEqual(service.schema?.queryTypeName, "Query")
    XCTAssertFalse(service.diagnostics.contains { $0.severity == .error })
  }

  func testGraphQLSchemaSessionKeepsPreviousSchemaWhenReloadFails() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-graphql-schema-reload-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let schemaURL = root.appendingPathComponent("schema.graphql")
    try Data("type Query { viewer: String }".utf8).write(to: schemaURL)

    let service = GraphQLSchemaSessionService()
    service.loadLocal(from: schemaURL, workspaceRoot: root, endpoint: nil)
    for _ in 0..<100 where service.isLoading {
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTAssertEqual(service.schema?.queryTypeName, "Query")

    try FileManager.default.removeItem(at: schemaURL)
    service.loadLocal(from: schemaURL, workspaceRoot: root, endpoint: nil)
    for _ in 0..<100 where service.isLoading {
      try await Task.sleep(for: .milliseconds(10))
    }

    XCTAssertFalse(service.isLoading)
    XCTAssertEqual(service.loadedPath, "schema.graphql")
    XCTAssertEqual(service.schema?.queryTypeName, "Query")
    XCTAssertTrue(service.diagnostics.contains { $0.severity == .error })
  }

  func testGraphQLDraftRoundTripPreservesDedicatedConfiguration() throws {
    let request = RequestDocument(
      name: "GraphQL", protocolName: "graphql", method: .post,
      url: "https://example.com/graphql",
      graphql: GraphQLRequestConfiguration(
        query: "mutation Update { update { id } }", variablesJSON: "{}",
        operationName: "Update"))
    let draft = RequestDraftState()

    try draft.apply(request, defaultUserAgent: BiuProductInfo.defaultUserAgent)

    XCTAssertEqual(draft.requestProtocol, .graphql)
    XCTAssertEqual(draft.method, .post)
    XCTAssertEqual(draft.currentRequest().graphql, request.graphql)
    XCTAssertEqual(draft.currentRequest().body, .none)
  }

  func testGRPCLocalSchemaWatchIdentifierTracksWorkspaceButIgnoresPathOrdering() {
    let firstWorkspace = URL(fileURLWithPath: "/tmp/biu-workspace-a")
    let secondWorkspace = URL(fileURLWithPath: "/tmp/biu-workspace-b")
    let first = GRPCRequestEditorView.localSchemaWatchIdentifier(
      workspaceRoot: firstWorkspace,
      protoFiles: ["proto/service.proto", "proto/types.proto"],
      importPaths: ["vendor/googleapis", "proto"])
    let reordered = GRPCRequestEditorView.localSchemaWatchIdentifier(
      workspaceRoot: firstWorkspace,
      protoFiles: ["proto/types.proto", "proto/service.proto"],
      importPaths: ["proto", "vendor/googleapis"])
    let otherWorkspace = GRPCRequestEditorView.localSchemaWatchIdentifier(
      workspaceRoot: secondWorkspace,
      protoFiles: ["proto/service.proto", "proto/types.proto"],
      importPaths: ["vendor/googleapis", "proto"])

    XCTAssertEqual(first, reordered)
    XCTAssertNotEqual(first, otherWorkspace)
  }

  func testGRPCCustomCACertificateLoaderUsesWorkspaceRelativePEMOnly() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let certificate = root.appendingPathComponent("company-root.pem")
    try Data(
      "-----BEGIN CERTIFICATE-----\nZmFrZQ==\n-----END CERTIFICATE-----\n".utf8
    ).write(to: certificate)

    let configuration = GRPCTLSConfiguration(caCertificatePath: "company-root.pem")
    XCTAssertEqual(
      try GRPCCertificateLoader.load(configuration, workspaceRoot: root),
      try Data(contentsOf: certificate))
    XCTAssertNil(try GRPCCertificateLoader.load(nil, workspaceRoot: root))

    let invalid = root.appendingPathComponent("private-key.pem")
    try Data(("-----BEGIN " + "PRIVATE KEY-----\nZmFrZQ==\n-----END PRIVATE KEY-----\n").utf8)
      .write(to: invalid)
    XCTAssertThrowsError(
      try GRPCCertificateLoader.load(
        GRPCTLSConfiguration(caCertificatePath: invalid.path), workspaceRoot: root)
    ) { error in
      XCTAssertEqual(
        error as? GRPCCertificateLoaderError, .invalidPEM)
    }

    for label in ["ENCRYPTED PRIVATE KEY", "DH PARAMETERS", "X509 CRL"] {
      let mixed = root.appendingPathComponent(
        "mixed-\(label.replacingOccurrences(of: " ", with: "-")).pem")
      let pem = """
        -----BEGIN CERTIFICATE-----
        ZmFrZQ==
        -----END CERTIFICATE-----
        -----BEGIN \(label)-----
        ZmFrZQ==
        -----END \(label)-----
        """
      try Data(pem.utf8).write(to: mixed)
      XCTAssertThrowsError(
        try GRPCCertificateLoader.load(
          GRPCTLSConfiguration(caCertificatePath: mixed.path), workspaceRoot: root)
      ) { error in
        XCTAssertEqual(error as? GRPCCertificateLoaderError, .invalidPEM)
      }
    }

    XCTAssertNil(
      try GRPCCertificateLoader.load(GRPCTLSConfiguration(), workspaceRoot: nil))

    XCTAssertThrowsError(
      try GRPCCertificateLoader.load(
        GRPCTLSConfiguration(caCertificatePath: "../outside.pem"), workspaceRoot: root)
    ) { error in
      guard case .pathEscapesWorkspace = error as? GRPCCertificateLoaderError else {
        return XCTFail("Expected a workspace path error, got \(error)")
      }
    }
  }

  func testGRPCEditorErrorRedactionMasksResolvedSecretValues() {
    let secretPath = "/private/tmp/secret-ca.pem"
    let configuration = GRPCRequestConfiguration(
      endpoint: "https://{{secret:host}}:8443",
      tls: GRPCTLSConfiguration(caCertificatePath: "{{secret:ca_path}}"))
    let request = RequestDocument(
      name: "gRPC", protocolName: "grpc", url: configuration.endpoint, grpc: configuration)
    let error = NSError(
      domain: "BiuTests", code: 1,
      userInfo: [
        NSLocalizedDescriptionKey: String(
          format: "Could not open %@ for host secret-host", secretPath)
      ])

    let message = GRPCRequestEditorView.redactedEditorErrorMessage(
      error,
      request: request,
      configuration: configuration,
      environment: nil,
      secretLookup: { name in
        switch name {
        case "host": return "secret-host"
        case "ca_path": return secretPath
        default: return nil
        }
      })

    XCTAssertFalse(message.contains(secretPath))
    XCTAssertFalse(message.contains("secret-host"))
    XCTAssertEqual(message, "Could not open <redacted> for host <redacted>")
  }

  func testGRPCStreamingPrettyResponseReusesCanonicalMessageJSON() {
    let messages: [(bytes: Data, json: String)] = [
      (Data([1]), #"{"z":1,"value":"fixture-secret"}"#),
      (Data([2]), #"{"message":"second"}"#),
    ]

    let rendered = GRPCRequestExecutionService.prettyStreamingResponse(
      messages, redactor: Redactor(), secrets: ["fixture-secret"])

    XCTAssertTrue(rendered.contains("\"z\""))
    XCTAssertTrue(rendered.contains("<redacted>"))
    XCTAssertTrue(rendered.contains("\n\n"))
    XCTAssertTrue(rendered.contains("\"message\""))
    XCTAssertTrue(rendered.hasPrefix(#"{"z":1,"value":"<redacted>"}"#))
  }

  func testSQLiteLabIsSeparateFromDeveloperTools() {
    XCTAssertFalse(ToolKind.allCases.contains { $0.rawValue == "sqlite" })
    _ = SQLiteLabView().body
  }

  func testMQTTConnectionEditorCanBeConstructedWithSessionAndLastWillSettings() {
    let configuration = MQTTRequestConfiguration(
      protocolVersion: .v5,
      sessionExpirySeconds: 300,
      will: MQTTWillConfiguration(topic: "biu/status", payload: "offline"))
    let view = MQTTConnectionEditorView(
      configuration: .constant(configuration), queryParameters: .constant([]),
      endpoint: "mqtts://broker.example.test:8883", proxyConfigured: false, surface: .black,
      onDeleteAllQueryParameters: {})

    _ = view.body
  }

  func testMQTTRequestTabsExposeAssertions() {
    XCTAssertTrue(RequestTab.visibleTabs(for: .mqtt, method: .get).contains(.tests))
  }

  func testSQLiteLabLaunchStateSupportsRepeatedOpenRequests() {
    let state = SQLiteLabLaunchState()
    let firstURL = URL(fileURLWithPath: "/tmp/first.sqlite")
    let secondURL = URL(fileURLWithPath: "/tmp/second.sqlite")

    state.requestOpen(at: firstURL)
    let firstRequestID = state.requestID
    state.requestOpen(at: secondURL)

    XCTAssertGreaterThan(state.requestID, firstRequestID)
    XCTAssertEqual(state.takePendingURL(), secondURL)
    XCTAssertNil(state.takePendingURL())
  }

  func testSQLiteWindowCloseCoordinatorRejectsDuplicateTerminationRequests() {
    let coordinator = SQLiteWindowCloseCoordinator()
    var requestCount = 0
    var firstReply: Bool?
    var secondReply: Bool?
    coordinator.update(hasPendingChanges: true) {
      requestCount += 1
    }

    XCTAssertTrue(
      coordinator.requestApplicationTermination { allowed in
        firstReply = allowed
      })
    XCTAssertTrue(
      coordinator.requestApplicationTermination { allowed in
        secondReply = allowed
      })
    XCTAssertEqual(requestCount, 1)
    XCTAssertNil(firstReply)
    XCTAssertEqual(secondReply, false)

    coordinator.finishApplicationTermination(allowed: true)
    XCTAssertEqual(firstReply, true)
    XCTAssertFalse(coordinator.hasPendingTermination)
  }

  func testRequestTabsMatchProtocolCapabilities() {
    XCTAssertEqual(
      RequestTab.visibleTabs(for: .http, method: .post), RequestTab.allCases)
    XCTAssertEqual(
      RequestTab.visibleTabs(for: .http, method: .get),
      [.params, .auth, .headers, .variables, .tests])
    XCTAssertEqual(
      RequestTab.visibleTabs(for: .sse, method: .get), [.params, .headers, .variables])
    XCTAssertEqual(
      RequestTab.visibleTabs(for: .websocket, method: .get), [.params, .headers, .variables])
    XCTAssertEqual(
      RequestTab.visibleTabs(for: .grpc, method: .post),
      [.params, .body, .headers, .variables, .tests])
    XCTAssertEqual(
      RequestTab.visibleTabs(for: .mqtt, method: .get),
      [.params, .body, .headers, .variables, .tests])
  }

  func testWorkspaceSidebarKeepsWorkspaceOrderStable() {
    let filter = WorkspaceSidebarFilter(
      recentWorkspaces: [
        RecentWorkspace(path: "/tmp/test", name: "BiuTest1"),
        RecentWorkspace(path: "/tmp/workspace", name: "Biu Workspace"),
      ],
      workspaceRoot: URL(fileURLWithPath: "/tmp/test"),
      visibleRows: [], allRows: [], requestNames: [:], query: "")

    let workspaceNames: [String] = filter.listItems(isWorkspaceExpanded: false).compactMap { item in
      guard case .workspace(let workspace) = item else { return nil }
      return workspace.name
    }

    XCTAssertEqual(workspaceNames, ["Biu Workspace", "BiuTest1"])
  }

  func testEnvironmentSelectionFollowsTheSelectedEnvironmentName() {
    XCTAssertEqual(
      SidebarEnvironmentSelection.updatedSelection(
        .environment("dev"), oldName: "dev", newName: "prod"),
      .environment("prod"))
    XCTAssertEqual(
      SidebarEnvironmentSelection.updatedSelection(
        .request(URL(fileURLWithPath: "/tmp/request.toml")),
        oldName: "dev", newName: "prod"),
      .request(URL(fileURLWithPath: "/tmp/request.toml")))
  }

  func testOpeningAnInvalidWorkspaceReportsFailureWithoutChangingSelection() {
    let workspace = WorkspaceCoordinator()
    let environment = EnvironmentState()
    let navigation = WorkspaceNavigationState()
    let draft = RequestDraftState()
    let session = RequestSessionCoordinator()
    let requestNavigation = WorkspaceNavigationCoordinator(
      workspace: workspace, navigation: navigation, draft: draft, session: session)
    let requestPersistence = RequestEditorPersistenceCoordinator(
      draft: draft, workspace: workspace, navigation: requestNavigation)
    let environmentEditor = EnvironmentEditorCoordinator(
      state: environment, workspace: workspace, navigation: requestNavigation)
    let lifecycle = WorkspaceLifecycleCoordinator(
      workspace: workspace,
      environment: environment,
      navigation: navigation,
      requestNavigation: requestNavigation,
      session: session,
      requestPersistence: requestPersistence,
      environmentEditor: environmentEditor,
      draft: draft)
    let previousSelection = SidebarSelection.workspace(URL(fileURLWithPath: "/tmp/old"))
    navigation.selection = previousSelection

    let opened = lifecycle.open(
      at: FileManager.default.temporaryDirectory
        .appendingPathComponent("not-a-biu-workspace-\(UUID().uuidString)"))

    XCTAssertFalse(opened)
    XCTAssertEqual(navigation.selection, previousSelection)
  }

  func testSidebarDropPlacementUsesTheFullRowMidpoint() {
    XCTAssertFalse(
      SidebarDropPlacement.insertsAfter(CGPoint(x: 0, y: 15), rowHeight: 30))
    XCTAssertTrue(
      SidebarDropPlacement.insertsAfter(CGPoint(x: 0, y: 15.1), rowHeight: 30))
    XCTAssertFalse(
      SidebarDropPlacement.insertsAfter(CGPoint(x: 0, y: 14), rowHeight: 28))
    XCTAssertTrue(
      SidebarDropPlacement.insertsAfter(CGPoint(x: 0, y: 14.1), rowHeight: 28))
    XCTAssertFalse(
      SidebarDropPlacement.insertsAfter(CGPoint(x: 0, y: 14), rowHeight: 0))
    XCTAssertTrue(
      SidebarDropPlacement.insertsAfter(CGPoint(x: 0, y: 14.1), rowHeight: 0))
  }

  func testMQTTSessionStatusSummariesPreserveCoordinatorMessages() {
    XCTAssertEqual(MQTTSessionStatus.ready.summary, "Ready")
    XCTAssertEqual(
      MQTTSessionStatus.received(messageCount: 3).summary,
      "Connected · received 3 messages")
    XCTAssertEqual(
      MQTTSessionStatus.publishFailed("connection refused").summary,
      "Publish failed: connection refused")
    XCTAssertEqual(
      MQTTSessionStatus.reconnecting(attempt: 2, delay: 1).summary,
      "Reconnecting · attempt 2 · 1.0s")
    XCTAssertEqual(
      MQTTSessionStatus.publishQueued(count: 2).summary,
      "Queued · 2 messages")
  }

  func testHTTPAssertionDefaultStatusIs200() {
    XCTAssertEqual(RequestAssertionsEditor.defaultStatusCode(for: .http), 200)
    XCTAssertEqual(RequestAssertionsEditor.defaultStatusCode(for: .grpc), 0)
  }

  func testGRPCMetadataRedactionProtectsInitialAndTrailingValues() {
    for prefix in ["initial", "trailer"] {
      let rows = GRPCRequestExecutionService.metadataRows(
        [
          .init(name: "Authorization", value: "fixture-credential"),
          .init(name: "x-secret-custom", value: "fixture-private"),
          .init(name: "opaque-bin", value: "c2VjcmV0", isBinary: true),
          .init(name: "x-description", value: "value fixture-known-secret"),
          .init(name: "x-public", value: "visible"),
        ],
        prefix: prefix, redactor: Redactor(), secretValues: ["fixture-known-secret"])
      XCTAssertEqual(rows.count, 5)
      XCTAssertFalse(rows[0].value.contains("fixture-credential"))
      XCTAssertFalse(rows[1].value.contains("fixture-private"))
      XCTAssertTrue(rows[2].value.hasPrefix("<binary:"))
      XCTAssertFalse(rows[3].value.contains("fixture-known-secret"))
      XCTAssertEqual(rows[4].value, "visible")
      XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
    }
  }

  func testGRPCResponseTabsExposePreviewMetadataAndTests() {
    XCTAssertEqual(ResponseTab.visibleTabs(for: "gRPC"), [.preview, .headers, .tests])
    XCTAssertEqual(ResponseTab.visibleTabs(for: "HTTP"), ResponseTab.allCases)
    XCTAssertEqual(ResponseTab.headers.rawValue, "Headers")
  }

  func testNonHTTPRequestAuthIsNotKeptInDraft() throws {
    let request = RequestDocument(
      name: "Events", protocolName: "sse", url: "https://example.com/events",
      auth: AuthDefinition(kind: "bearer", token: "should-not-be-kept"))
    let draft = RequestDraftState()

    try draft.apply(request, defaultUserAgent: BiuProductInfo.defaultUserAgent)

    XCTAssertEqual(draft.requestAuth, AuthDefinition())
    XCTAssertEqual(draft.currentRequest().auth, AuthDefinition())
  }

  func testResponseSearchReturnsOnlyMatchingLines() {
    let result = ResponseTextSearch().filter(
      "status: 200\nuser: alice\nstatus: 404", query: "STATUS")

    XCTAssertEqual(result, "status: 200\nstatus: 404")
  }

  func testHTTPEditorTreatsAcceptAsAutomaticAndKeepsUserAgent() {
    let request = RequestDocument(
      name: "Headers", url: "https://example.com",
      headers: [
        HeaderField(name: "Accept", value: "application/json"),
        HeaderField(name: "User-Agent", value: "custom-agent"),
      ])

    let snapshot = RequestDocumentMapper.editorSnapshot(
      from: request, defaultUserAgent: BiuProductInfo.defaultUserAgent)

    XCTAssertFalse(snapshot.headers.contains { RequestHeaderDefaults.isAccept($0.name) })
    XCTAssertTrue(snapshot.headers.contains { RequestHeaderDefaults.isUserAgent($0.name) })
  }

  func testDeleteConfirmationPresentationStateCanBeDismissedThroughBinding() {
    let bodyActions = RequestBodyActionCoordinator(
      draft: RequestDraftState(), workspace: WorkspaceCoordinator())
    bodyActions.deleteAllTarget = .multipartParts

    XCTAssertTrue(bodyActions.isDeleteAllPresented)
    bodyActions.isDeleteAllPresented = false
    XCTAssertFalse(bodyActions.isDeleteAllPresented)
    XCTAssertNil(bodyActions.deleteAllTarget)
  }

  func testWorkspaceDeletePresentationStateCanBeDismissedThroughBinding() {
    let navigation = WorkspaceNavigationState()
    navigation.collectionToDelete = URL(fileURLWithPath: "/tmp/collection")
    navigation.requestToDelete = URL(fileURLWithPath: "/tmp/request.toml")

    XCTAssertTrue(navigation.isDeleteCollectionPresented)
    XCTAssertTrue(navigation.isDeleteRequestPresented)
    navigation.isDeleteCollectionPresented = false
    navigation.isDeleteRequestPresented = false
    XCTAssertNil(navigation.collectionToDelete)
    XCTAssertNil(navigation.requestToDelete)
  }

  func testWorkspaceCoordinatorSavesEnvironmentUsingItsName() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-app-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let environments = root.appendingPathComponent("environments", isDirectory: true)
    try FileManager.default.createDirectory(at: environments, withIntermediateDirectories: true)

    let coordinator = WorkspaceCoordinator()
    coordinator.workspaceRoot = root
    try coordinator.saveEnvironment(named: "staging", values: ["BASE_URL": "https://example.com"])

    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: environments.appendingPathComponent("staging.toml").path))
    XCTAssertFalse(
      FileManager.default.fileExists(
        atPath: environments.appendingPathComponent("(name).toml").path))
  }

  func testRequestSessionCleanupResetsStatusForNewRequest() {
    let session = RequestSessionCoordinator()
    session.reportStatus("HTTP 200")

    session.cleanupForNewRequest()

    XCTAssertEqual(session.status, "Ready")
  }

  func testRequestSessionBusyStateIncludesStreamingSessions() {
    let session = RequestSessionCoordinator()

    session.isSending = true
    XCTAssertTrue(session.isBusy)
    session.isSending = false
    XCTAssertFalse(session.isBusy)
  }

  func testGRPCResponseStateKeepsProtocolNameWhenResettingAndFailing() {
    let response = ResponseState()

    response.resetForSend(protocolName: "gRPC")
    response.clearAfterFailure(protocolName: "gRPC")

    XCTAssertEqual(response.protocolName, "gRPC")
    XCTAssertNil(response.statusCode)
  }

  func testGRPCStreamingCancellationRetainsReceivedMessages() {
    let response = ResponseState()
    response.resetForSend(protocolName: "gRPC")
    response.appendGRPCStreamingMessage(
      GRPCStreamingMessage(
        responseBytes: Data([1, 2]), responseJSON: #"{"message":"first"}"#))
    response.appendGRPCStreamingMessage(
      GRPCStreamingMessage(
        responseBytes: Data([3]), responseJSON: #"{"message":"second"}"#))

    let status = response.applyGRPCCancellation()

    XCTAssertEqual(response.streamingMessageCount, 0)
    XCTAssertTrue(status.contains("2 message(s) retained"))
    XCTAssertTrue(response.body.contains(#"{"message":"first"}"#))
    XCTAssertTrue(response.body.contains(#"{"message":"second"}"#))
    XCTAssertNil(response.statusCode)
    XCTAssertTrue(response.isTruncated)
    XCTAssertTrue(response.body.contains("gRPC request cancelled."))
  }

  func testGRPCStreamingResponseCapsMessageCount() {
    let response = ResponseState()
    response.resetForSend(protocolName: "gRPC")
    let maximumMessageCount = GRPCStreamingLimits.maximumResponseMessages
    let lastAcceptedIndex = maximumMessageCount - 1

    for index in 0...maximumMessageCount {
      response.appendGRPCStreamingMessage(
        GRPCStreamingMessage(
          responseBytes: Data([1]), responseJSON: "{\"index\":\(index)}"))
    }

    XCTAssertEqual(
      response.streamingMessageCount, maximumMessageCount)
    XCTAssertTrue(response.hasReachedMessageCap)
    XCTAssertTrue(response.isTruncated)
    XCTAssertTrue(response.body.contains("\"index\":\(lastAcceptedIndex)"))
    XCTAssertFalse(response.body.contains("\"index\":\(maximumMessageCount)"))
  }

  func testLoadingGRPCRequestClearsHTTPBodyState() throws {
    let request = RequestDocument(
      name: "Greeter", protocolName: "grpc", method: .post, url: "http://localhost:50051",
      body: .json("{\"stale\":true}"),
      grpc: GRPCRequestConfiguration(endpoint: "http://localhost:50051"))
    let draft = RequestDraftState()

    try draft.apply(request, defaultUserAgent: BiuProductInfo.defaultUserAgent)

    XCTAssertEqual(draft.method, .get)
    XCTAssertEqual(draft.bodyMode, .none)
    XCTAssertEqual(draft.currentRequest().body, .none)
  }

  func testChangingHTTPMethodToGETPreservesBodyState() {
    let draft = RequestDraftState()
    draft.requestProtocol = .http
    draft.method = .post
    draft.bodyMode = .json
    draft.bodyText = "{\"stale\":true}"

    XCTAssertTrue(draft.setMethod(.get))
    XCTAssertEqual(draft.bodyMode, .json)
    XCTAssertEqual(draft.bodyText, "{\"stale\":true}")
    XCTAssertNil(draft.automaticContentType)
    XCTAssertEqual(draft.currentRequest().body, .json("{\"stale\":true}"))
  }

  func testLoadingHTTPGetPreservesBodyState() throws {
    let request = RequestDocument(
      name: "GET body", method: .get, url: "https://example.com",
      body: .json("{\"stale\":true}"))
    let draft = RequestDraftState()

    try draft.apply(request, defaultUserAgent: BiuProductInfo.defaultUserAgent)

    XCTAssertEqual(draft.bodyMode, .json)
    XCTAssertNil(draft.automaticContentType)
    XCTAssertEqual(draft.currentRequest().body, .json("{\"stale\":true}"))
  }

  func testGRPCMessageJSONCanBeFormatted() {
    XCTAssertEqual(
      GRPCMessageEditorView.formatJSON("{\"z\":1,\"nested\":{\"a\":true}}"),
      "{\n  \"nested\" : {\n    \"a\" : true\n  },\n  \"z\" : 1\n}")
    XCTAssertNil(GRPCMessageEditorView.formatJSON("{invalid"))
    XCTAssertNil(GRPCMessageEditorView.formatJSON("42"))
  }

  func testGRPCClientStreamingRequestJSONUsesAnArrayOfObjects() throws {
    let messages = try GRPCRequestExecutionService.clientStreamingRequestMessages(
      from: #"[{"value":"one"},{"value":"two"}]"#)

    XCTAssertEqual(messages, [#"{"value":"one"}"#, #"{"value":"two"}"#])
    XCTAssertTrue(
      GRPCRequestExecutionService.isValidClientStreamingRequestJSON("[{}]"))
    XCTAssertTrue(
      GRPCRequestExecutionService.isValidClientStreamingRequestJSON("[]"))
    XCTAssertFalse(
      GRPCRequestExecutionService.isValidClientStreamingRequestJSON("{}"))
    XCTAssertFalse(
      GRPCRequestExecutionService.isValidClientStreamingRequestJSON("[1]"))
    XCTAssertThrowsError(
      try GRPCRequestExecutionService.clientStreamingRequestMessages(from: "{invalid"))
  }

  func testGRPCHistorySummariesCoverClientStreamingAndCancellation() throws {
    let requestID = UUID()
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-grpc-history-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let database = try LocalDatabase(path: root.appendingPathComponent(".biu/local.sqlite"))
    let snapshot = ExecutionSnapshot(
      requestID: requestID, requestHash: "grpc-history", method: .get,
      url: "http://localhost:50051", environment: nil)
    let completedSummary = GRPCRequestExecutionService.clientStreamingHistorySummary(
      serviceName: "fixture.Echo", methodName: "Collect", sentMessageCount: 2,
      responseByteCount: 24)
    try database.recordRun(
      runID: snapshot.runID, requestID: requestID, status: "completed",
      startedAt: snapshot.startedAt,
      summary: completedSummary, snapshot: snapshot)

    let session = RequestSessionCoordinator()
    session.loadHistory(workspaceRoot: root, requestID: requestID)

    XCTAssertEqual(session.responseHistory.count, 1)
    XCTAssertEqual(session.responseHistory[0].summary, completedSummary)
    XCTAssertEqual(
      GRPCRequestExecutionService.cancellationHistorySummary(
        serviceName: "fixture.Echo", methodName: "SlowStream", receivedMessageCount: 2),
      "gRPC fixture.Echo/SlowStream cancelled · 2 message(s) retained")

    session.cleanupForNewRequest(protocolName: "gRPC")
    XCTAssertTrue(session.responseHistory.isEmpty)
  }

  func testGRPCStreamingJSONAssertionsEvaluateEveryResponseMessage() {
    let assertion = Assertion(
      target: "json", path: "/value", operatorName: "equals", value: "ok")
    let evaluations = GRPCRequestExecutionService.evaluateAssertions(
      [assertion],
      statusCode: 0,
      headers: [:],
      body: Data(),
      streamingMessageBodies: [
        Data(#"{"value":"ok"}"#.utf8),
        Data(#"{"value":"ok"}"#.utf8),
      ])

    XCTAssertEqual(evaluations.count, 1)
    XCTAssertTrue(evaluations[0].passed)
    XCTAssertTrue(evaluations[0].message.contains("all 2 response messages"))
  }

  func testGRPCRequestUsesEndpointInsteadOfHTTPQueryState() throws {
    let request = RequestDocument(
      name: "Greeter", protocolName: "grpc", method: .post,
      url: "http://localhost:50051?stale=true",
      queryParameters: [QueryParameter(name: "stale", value: "true")],
      grpc: GRPCRequestConfiguration(endpoint: "http://localhost:50051"))
    let draft = RequestDraftState()

    try draft.apply(request, defaultUserAgent: BiuProductInfo.defaultUserAgent)

    XCTAssertEqual(draft.endpointURL, "http://localhost:50051")
    XCTAssertEqual(draft.currentRequest().url, "http://localhost:50051")
    XCTAssertTrue(draft.currentRequest().queryParameters.isEmpty)
  }

  func testLoadingMQTTRequestPreservesQueryStateForValidation() throws {
    let request = RequestDocument(
      name: "MQTT", protocolName: "mqtt", url: "mqtt://localhost:1883?stale=true",
      mqtt: MQTTRequestConfiguration(subscriptions: [], publish: nil))
    let draft = RequestDraftState()

    try draft.apply(request, defaultUserAgent: BiuProductInfo.defaultUserAgent)

    XCTAssertEqual(draft.endpointURL, "mqtt://localhost:1883")
    XCTAssertEqual(draft.currentRequest().queryParameters.map(\.name), ["stale"])
    XCTAssertThrowsError(try RequestPreparer().prepareMQTT(draft.currentRequest()))
  }

  func testManualMQTTURLInputSynchronizesQueryStateForValidation() {
    let draft = RequestDraftState()
    draft.requestProtocol = .mqtt
    draft.endpointURL = "mqtt://localhost:1883?stale=true"

    draft.syncEndpointURL()

    XCTAssertEqual(draft.queryParameters.map(\.name), ["stale"])
    XCTAssertEqual(draft.currentRequest().url, "mqtt://localhost:1883?stale=true")
  }

  func testRemovingMQTTQueryParametersAlsoUpdatesEndpointField() {
    let draft = RequestDraftState()
    draft.requestProtocol = .mqtt
    draft.endpointURL = "mqtt://localhost:1883?stale=true"
    draft.syncEndpointURL()

    draft.removeAllQueryParameters()

    XCTAssertTrue(draft.queryParameters.isEmpty)
    XCTAssertEqual(draft.endpointURL, "mqtt://localhost:1883")
    XCTAssertEqual(draft.currentRequest().url, "mqtt://localhost:1883")
  }

  func testMQTTSessionUsesCapturedEnvironmentForSafety() {
    let service = MQTTSessionService()
    let request = RequestDocument(
      name: "MQTT", protocolName: "mqtt", url: "mqtt://localhost:1883",
      mqtt: MQTTRequestConfiguration(subscriptions: [], publish: nil))

    service.start(
      request: request,
      environment: Environment(name: "production", values: [:]),
      environmentName: "production",
      manifest: nil,
      workspaceRoot: nil,
      proxy: HTTPProxyConfiguration(host: "proxy.invalid", port: 8080),
      timeout: 1)

    XCTAssertEqual(service.sessionEnvironmentName, "production")
    XCTAssertTrue(service.isProductionSession)
  }

  func testGRPCTimeoutCancelsTheInFlightOperation() async {
    do {
      _ = try await GRPCRequestExecutionService.withTimeout(seconds: 0.01) {
        try await Task.sleep(for: .seconds(1))
        return true
      }
      XCTFail("Expected the gRPC timeout to be raised")
    } catch let error as GRPCClientError {
      guard case .timeout = error else {
        return XCTFail("Unexpected gRPC error: \(error)")
      }
    } catch {
      XCTFail("Unexpected error: \(error)")
    }
  }

  func testDeletingSelectedCollectionStopsRequestSession() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-app-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let store = WorkspaceStore()
    _ = try store.createWorkspace(at: root, name: "Demo")
    let collection = try store.createCollection(in: root, name: "Users")
    let request = try store.createRequest(in: root, collection: collection, name: "Get user")

    let workspace = WorkspaceCoordinator()
    workspace.workspaceRoot = root
    workspace.manifest = try store.loadManifest(from: root)
    try workspace.reloadWorkspaceIndex(in: root)
    let navigationState = WorkspaceNavigationState()
    navigationState.selectedRequest = request
    navigationState.selection = .request(request)
    let draft = RequestDraftState()
    let session = RequestSessionCoordinator()
    session.isSending = true
    session.reportStatus("HTTP 200")
    let navigation = WorkspaceNavigationCoordinator(
      workspace: workspace, navigation: navigationState, draft: draft, session: session)

    navigation.deleteCollection(collection)

    XCTAssertFalse(FileManager.default.fileExists(atPath: collection.path))
    XCTAssertNil(navigationState.selectedRequest)
    XCTAssertNil(navigationState.selection)
    XCTAssertFalse(session.isSending)
    XCTAssertEqual(session.status, "Ready")
  }

}
