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

}
