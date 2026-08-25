import XCTest

@testable import BiuCore

final class WorkspaceWatcherTests: XCTestCase {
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
