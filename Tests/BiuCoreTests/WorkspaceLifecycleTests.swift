import XCTest

@testable import BiuCore

final class WorkspaceLifecycleTests: XCTestCase {
  func testCreateAndScanWorkspace() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = WorkspaceStore()
    let manifest = try store.createWorkspace(at: root, name: "Demo")
    XCTAssertEqual(try store.loadManifest(from: root).id, manifest.id)
    XCTAssertTrue(try store.requestFiles(in: root).isEmpty)
  }

  func testManifestPersistsRequestOrder() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = WorkspaceStore()
    var manifest = try store.createWorkspace(at: root, name: "Demo")
    manifest.requestOrder = ["users/create.toml", "users/list.toml"]

    try store.writeManifest(manifest, to: root)

    XCTAssertEqual(try store.loadManifest(from: root).requestOrder, manifest.requestOrder)
  }

  func testManifestRequiresSchemaVersionAndID() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let manifestURL = root.appendingPathComponent("workspace.toml")
    try Data("name = \"Demo\"\n".utf8).write(to: manifestURL)

    XCTAssertThrowsError(try WorkspaceStore().loadManifest(from: root)) { error in
      XCTAssertTrue(String(describing: error).contains("schema_version"))
    }
  }

  func testCreateWorkspaceRejectsExistingWorkspace() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = WorkspaceStore()
    _ = try store.createWorkspace(at: root, name: "Demo")

    XCTAssertThrowsError(try store.createWorkspace(at: root, name: "Overwrite"))
  }

  func testRecentWorkspaceStoreDeduplicatesEntries() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let index = root.appendingPathComponent("recent.json")
    let first = root.appendingPathComponent("first")
    let second = root.appendingPathComponent("second")
    try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let recent = RecentWorkspaceStore(fileURL: index)
    try recent.record(root: first, name: "First")
    try recent.record(root: second, name: "Second")
    try recent.record(root: first, name: "First renamed")

    let entries = recent.load()
    XCTAssertEqual(
      entries.map(\.path), [first.standardizedFileURL.path, second.standardizedFileURL.path])
    XCTAssertEqual(entries.first?.name, "First renamed")
  }

  func testRequestFilesCanScanACollectionDirectory() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let collection = root.appendingPathComponent("collections/users")
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try WorkspaceStore().createWorkspace(at: root, name: "Demo")
    try FileManager.default.createDirectory(at: collection, withIntermediateDirectories: true)
    let requestURL = collection.appendingPathComponent("get-user.toml")
    try WorkspaceStore().writeRequest(
      RequestDocument(name: "Get user", url: "https://example.com/users/1"), to: requestURL)

    XCTAssertEqual(
      try WorkspaceStore().requestFiles(in: collection).map(\.lastPathComponent),
      [
        requestURL.lastPathComponent
      ])
  }

  func testCreateRequestChoosesUniqueGitTrackedFileAndRoundTrips() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try WorkspaceStore().createWorkspace(at: root, name: "Demo")

    let store = WorkspaceStore()
    let first = try store.createRequest(in: root)
    let second = try store.createRequest(in: root)

    XCTAssertEqual(first.lastPathComponent, "new-request.toml")
    XCTAssertEqual(second.lastPathComponent, "new-request-2.toml")
    XCTAssertEqual(try store.loadRequest(from: first).name, "New Request")
    XCTAssertEqual(try store.loadRequest(from: first).headers.first?.name, "User-Agent")
    XCTAssertEqual(
      try store.loadRequest(from: first).headers.first?.value, BiuProductInfo.defaultUserAgent)
    XCTAssertEqual(try store.requestFiles(in: root).count, 2)
  }

  func testCreateRequestWithDocumentPreservesImportedRequest() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try WorkspaceStore().createWorkspace(at: root, name: "Demo")

    let imported = RequestDocument(
      name: "Socket chat", protocolName: RequestProtocol.websocket.rawValue,
      method: .get, url: "wss://socket.example.test/chat",
      headers: [HeaderField(name: "X-Trace", value: "abc")])
    let store = WorkspaceStore()
    let destination = try store.createRequest(in: root, document: imported)

    XCTAssertEqual(try store.loadRequest(from: destination), imported)
  }

  func testCreateRequestPersistsSelectedSSEProtocol() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try WorkspaceStore().createWorkspace(at: root, name: "Demo")

    let request = try WorkspaceStore().createRequest(
      in: root, name: "New SSE Stream", requestProtocol: RequestProtocol.sse)
    let loaded = try WorkspaceStore().loadRequest(from: request)

    XCTAssertEqual(loaded.name, "New SSE Stream")
    XCTAssertEqual(loaded.requestProtocol, RequestProtocol.sse)
    XCTAssertEqual(loaded.method, HTTPMethod.get)
    XCTAssertEqual(loaded.body, RequestBody.none)
  }

  func testCreateRequestPersistsSelectedWebSocketProtocol() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try WorkspaceStore().createWorkspace(at: root, name: "Demo")

    let request = try WorkspaceStore().createRequest(
      in: root, name: "New WebSocket", requestProtocol: RequestProtocol.websocket)
    let loaded = try WorkspaceStore().loadRequest(from: request)

    XCTAssertEqual(loaded.name, "New WebSocket")
    XCTAssertEqual(loaded.requestProtocol, RequestProtocol.websocket)
    XCTAssertEqual(loaded.url, "wss://example.com")
    XCTAssertEqual(loaded.method, HTTPMethod.get)
    XCTAssertEqual(loaded.body, RequestBody.none)
  }

  func testCollectionsCanBeCreatedRenamedAndUsedForRequests() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = WorkspaceStore()
    _ = try store.createWorkspace(at: root, name: "Demo")

    let collection = try store.createCollection(in: root, name: "Users")
    let request = try store.createRequest(in: root, collection: collection, name: "Get User")
    XCTAssertEqual(try store.collectionFolders(in: root).map(\.lastPathComponent), ["Users"])
    XCTAssertEqual(try store.loadRequest(from: request).name, "Get User")

    let duplicate = try store.duplicateRequest(at: request)
    XCTAssertEqual(try store.loadRequest(from: duplicate).name, "Get User Copy")
    XCTAssertNotEqual(
      try store.loadRequest(from: duplicate).id, try store.loadRequest(from: request).id)

    let renamed = try store.renameCollection(at: collection, to: "Accounts")
    XCTAssertFalse(FileManager.default.fileExists(atPath: collection.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: renamed.appendingPathComponent(request.lastPathComponent).path))

    try store.deleteCollection(at: renamed)
    XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.path))
    XCTAssertEqual(try store.collectionFolders(in: root), [])
  }

  func testNestedCollectionsAreCreatedScannedRenamedAndDeletedInTheirParent() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = WorkspaceStore()
    _ = try store.createWorkspace(at: root, name: "Demo")

    let parent = try store.createCollection(in: root, name: "Users")
    let child = try store.createCollection(in: root, name: "Admin", parent: parent)
    let request = try store.createRequest(in: root, collection: child, name: "List Admins")

    XCTAssertEqual(child.deletingLastPathComponent(), parent)
    XCTAssertEqual(
      try store.collectionFolders(in: root).map(\.standardizedFileURL.path),
      [parent, child].map(\.standardizedFileURL.path))
    XCTAssertEqual(try store.loadRequest(from: request).name, "List Admins")

    let renamed = try store.renameCollection(at: child, to: "Staff")
    XCTAssertEqual(renamed.deletingLastPathComponent(), parent)
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: renamed.appendingPathComponent(request.lastPathComponent).path))

    try store.deleteCollection(at: renamed)
    XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.path))
    XCTAssertEqual(
      try store.collectionFolders(in: root).map(\.standardizedFileURL.path),
      [parent.standardizedFileURL.path])
  }

  func testCollectionCanMoveIntoAnotherCollectionAndBackToRoot() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = WorkspaceStore()
    _ = try store.createWorkspace(at: root, name: "Demo")
    let source = try store.createCollection(in: root, name: "Source")
    let target = try store.createCollection(in: root, name: "Target")
    let request = try store.createRequest(in: root, collection: source, name: "Ping")

    let nested = try store.moveCollection(at: source, to: target)
    XCTAssertEqual(nested.deletingLastPathComponent(), target)
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: nested.appendingPathComponent(request.lastPathComponent).path))
    XCTAssertThrowsError(try store.moveCollection(at: target, to: nested))

    let collectionsRoot = root.appendingPathComponent("collections", isDirectory: true)
    let restored = try store.moveCollection(at: nested, to: collectionsRoot)
    XCTAssertEqual(
      restored.deletingLastPathComponent().standardizedFileURL, collectionsRoot.standardizedFileURL)
  }

  func testRequestCanMoveBetweenCollectionsAndAvoidFilenameCollisions() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = WorkspaceStore()
    _ = try store.createWorkspace(at: root, name: "Demo")
    let sourceFolder = try store.createCollection(in: root, name: "Source")
    let targetFolder = try store.createCollection(in: root, name: "Target")
    let source = try store.createRequest(in: root, collection: sourceFolder, name: "Ping")
    _ = try store.createRequest(in: root, collection: targetFolder, name: "Ping")

    let destination = try store.moveRequest(at: source, to: targetFolder)

    XCTAssertEqual(destination.lastPathComponent, "ping-2.toml")
    XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    XCTAssertEqual(try store.loadRequest(from: destination).name, "Ping")
  }
}
