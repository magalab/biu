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

  func testGRPCResponseTabsExposePreviewMetadataAndTests() {
    XCTAssertEqual(ResponseTab.visibleTabs(for: "gRPC"), [.preview, .headers, .tests])
    XCTAssertEqual(ResponseTab.headers.title(for: "gRPC"), "Metadata")
    XCTAssertEqual(ResponseTab.visibleTabs(for: "HTTP"), ResponseTab.allCases)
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
