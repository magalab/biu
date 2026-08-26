import XCTest

@testable import BiuCore

final class WorkspaceWatcherTests: XCTestCase {
  func testMarkLocalMutationRefreshesCreateAndDeleteBaseline() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let first = root.appendingPathComponent("first.toml")
    let second = root.appendingPathComponent("second.toml")
    try Data("name = \"first\"".utf8).write(to: first)

    let watcher = WorkspaceFileWatcher(root: root)
    await watcher.start(intervalNanoseconds: 60_000_000_000) { _ in }
    try await Task.sleep(for: .milliseconds(20))

    try Data("name = \"second\"".utf8).write(to: second)
    await watcher.markLocalMutation()
    let afterCreate = await watcher.poll()
    XCTAssertTrue(afterCreate.isEmpty)

    try FileManager.default.removeItem(at: first)
    await watcher.markLocalMutation()
    let afterDelete = await watcher.poll()
    XCTAssertTrue(afterDelete.isEmpty)

    try Data("name = \"external\"".utf8).write(to: first)
    let changes = await watcher.poll()
    XCTAssertEqual(changes, [.created(first.standardizedFileURL.path)])
    await watcher.stop()
  }

  func testDirtyDocumentDetectsExternalChange() {
    let url = URL(fileURLWithPath: "/tmp/request.toml")
    var session = WorkspaceDocumentSession(url: url, content: "name = \"one\"")
    session.updateDraft("name = \"mine\"")
    session.observeDiskContent("name = \"theirs\"")
    XCTAssertTrue(session.hasExternalConflict)
    XCTAssertEqual(session.resolve(.compare, diskContent: "name = \"theirs\""), "name = \"theirs\"")
    XCTAssertTrue(session.hasExternalConflict)
    _ = session.resolve(.keepMine, diskContent: "name = \"theirs\"")
    XCTAssertFalse(session.hasExternalConflict)
    XCTAssertTrue(session.isDirty)
  }
}
