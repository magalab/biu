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

}
