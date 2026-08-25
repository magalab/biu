import XCTest

@testable import BiuCore

final class WorkspaceTests: XCTestCase {
  func testRequestRoundTrip() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("request.toml")
    let request = RequestDocument(
      name: "Ping", method: .post, url: "https://example.com/ping",
      headers: [HeaderField(name: "Accept", value: "application/json")],
      assertions: [Assertion(target: "status", operatorName: "equals", value: "200")])
    try WorkspaceStore().writeRequest(request, to: url)
    let loaded = try WorkspaceStore().loadRequest(from: url)
    XCTAssertEqual(loaded.id, request.id)
    XCTAssertEqual(loaded.headers.first?.name, "Accept")
    XCTAssertEqual(loaded.assertions.first?.value, "200")
  }

  func testRequestRoundTripPreservesVariablesAndMultipartBody() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("upload.toml")
    let request = RequestDocument(
      name: "Upload", method: .post, url: "{{base_url}}/upload",
      body: .multipart([
        MultipartPart(name: "title", value: "{{title}}"),
        MultipartPart(
          name: "file", filePath: "fixtures/photo.png", contentType: "image/png"),
      ]), variables: ["title": "demo"])

    try WorkspaceStore().writeRequest(request, to: url)
    let loaded = try WorkspaceStore().loadRequest(from: url)

    XCTAssertEqual(loaded.variables, request.variables)
    XCTAssertEqual(loaded.body, request.body)
  }

  func testRequestRoundTripQuotesNonBareVariableKeys() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("variables.toml")
    let request = RequestDocument(
      name: "Variables", url: "https://example.com",
      variables: ["needs space": "one", "quote\"key": "two"])

    try WorkspaceStore().writeRequest(request, to: url)

    XCTAssertEqual(try WorkspaceStore().loadRequest(from: url).variables, request.variables)
  }

  func testRequestRoundTripPreservesMultilineJSONBody() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("json.toml")
    let body = "{\n  \"name\": \"Biu\",\n  \"enabled\": true\n}"
    let request = RequestDocument(
      name: "JSON", method: .post, url: "https://example.com", body: .json(body))

    try WorkspaceStore().writeRequest(request, to: url)

    XCTAssertEqual(try WorkspaceStore().loadRequest(from: url).body, .json(body))
  }

  func testRequestRoundTripPreservesQueryMetadataAndOrderedFormFields() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("form.toml")
    let request = RequestDocument(
      name: "Form", method: .post, url: "https://example.com/search?tag=one",
      queryParameters: [
        QueryParameter(name: "tag", value: "one", description: "first tag"),
        QueryParameter(name: "tag", value: "two", enabled: false),
      ],
      headers: [HeaderField(name: "X-Disabled", value: "yes", enabled: false)],
      body: .form([
        FormField(name: "tag", value: "one"),
        FormField(name: "tag", value: "two"),
      ]))

    try WorkspaceStore().writeRequest(request, to: url)
    let loaded = try WorkspaceStore().loadRequest(from: url)

    XCTAssertEqual(loaded.queryParameters, request.queryParameters)
    XCTAssertEqual(loaded.headers, request.headers)
    XCTAssertEqual(loaded.body, request.body)
  }

  func testLegacyFormBodyStillLoads() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("legacy.toml")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let text = """
      id = "00000000-0000-7000-8000-000000000001"
      name = "Legacy Form"
      method = "POST"
      url = "https://example.com"
      body_kind = "form"

      [body]
      message = "hello"
      tag = "swift"
      """
    try Data(text.utf8).write(to: url)

    guard case .form(let fields) = try WorkspaceStore().loadRequest(from: url).body else {
      return XCTFail("Expected legacy form body")
    }
    XCTAssertEqual(fields.map(\.name), ["message", "tag"])
    XCTAssertEqual(fields.map(\.value), ["hello", "swift"])
  }

  func testWorkspaceSettingsRoundTrip() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let settings = WorkspaceSettings(proxyHost: "127.0.0.1", proxyPort: 8080)

    try WorkspaceStore().writeSettings(settings, to: root)

    XCTAssertEqual(try WorkspaceStore().loadSettings(from: root), settings)
  }

  func testEnvironmentCanBeCreatedAndRoundTripped() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try WorkspaceStore().createWorkspace(at: root, name: "Environment Test")

    let environmentURL = try WorkspaceStore().createEnvironment(in: root, name: "dev")
    let environment = Environment(
      name: "dev", values: ["base_url": "https://dev.example.com", "token": "{{secret:dev_token}}"])
    try WorkspaceStore().writeEnvironment(environment, to: environmentURL)

    XCTAssertEqual(
      try WorkspaceStore().loadEnvironment(from: environmentURL), environment)

    try WorkspaceStore().deleteEnvironment(in: root, name: "dev")
    XCTAssertFalse(FileManager.default.fileExists(atPath: environmentURL.path))
  }

  func testRecoveryCopyPreservesExternalContent() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let requestURL = root.appendingPathComponent("request.toml")
    let original = "name = \"theirs\"\n"
    let recovery = try WorkspaceStore().writeRecoveryCopy(content: original, for: requestURL)

    XCTAssertTrue(recovery.lastPathComponent.contains("recovery"))
    XCTAssertEqual(try String(contentsOf: recovery, encoding: .utf8), original)
  }
}
