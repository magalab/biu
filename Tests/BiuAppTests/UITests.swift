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
