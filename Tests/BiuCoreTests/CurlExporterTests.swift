import XCTest

@testable import BiuCore

final class CurlExporterTests: XCTestCase {
  func testExportsResolvedPreparedRequestWithoutTemplateTokens() {
    let prepared = PreparedRequest(
      id: UUID(), method: .get, url: URL(string: "https://api.example.com/luna")!,
      headers: ["X-User": "luna"], body: nil)

    let command = CurlExporter().export(prepared)

    XCTAssertTrue(command.contains("'https://api.example.com/luna'"))
    XCTAssertTrue(command.contains("'X-User: luna'"))
    XCTAssertFalse(command.contains("{{"))
  }

  func testExportsSanitizedCurlForBodyAndSecretReferences() throws {
    let request = RequestDocument(
      name: "Create user", method: .post, url: "https://example.com/users?token=plain-token",
      headers: [
        HeaderField(name: "Accept", value: "application/json"),
        HeaderField(name: "Authorization", value: "Bearer actual-secret"),
      ],
      auth: AuthDefinition(kind: "bearer", token: "{{secret:api_token}}"),
      body: .json(#"{"name":"{{secret:display_name}}"}"#))

    let command = try CurlExporter().export(request, secretValues: ["actual-secret"])

    XCTAssertTrue(command.hasPrefix("curl --request 'POST'"))
    XCTAssertTrue(command.contains("'Authorization: <redacted>'"))
    XCTAssertTrue(command.contains("'Authorization: Bearer <redacted>'"))
    XCTAssertTrue(command.contains("token=%3Credacted%3E"))
    XCTAssertTrue(command.contains("<redacted>"))
    XCTAssertFalse(command.contains("actual-secret"))
    XCTAssertFalse(command.contains("{{secret:"))
  }

  func testExportsIndependentQueryParameters() throws {
    let request = RequestDocument(
      name: "Query", url: "https://example.com/search?old=remove",
      queryParameters: [
        QueryParameter(name: "tag", value: "one"),
        QueryParameter(name: "disabled", value: "yes", enabled: false),
      ])

    let command = try CurlExporter().export(request)

    XCTAssertTrue(command.contains("https://example.com/search?tag=one"))
    XCTAssertFalse(command.contains("old=remove"))
    XCTAssertFalse(command.contains("disabled=yes"))
  }
}
