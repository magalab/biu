import Foundation
import XCTest

@testable import BiuCore

final class GraphQLTests: XCTestCase {
  func testParserFindsOperationsAndIgnoresFragments() throws {
    let document = """
      # A named query and mutation can share a document.
      query GetUser($id: ID!) @client {
        user(id: $id) {
          id
          ...UserFields
        }
      }

      mutation UpdateUser($id: ID!, $name: String!) {
        updateUser(id: $id, name: $name) { id }
      }

      fragment UserFields on User {
        name
      }
      """

    let info = try GraphQLRequestPreparer().parse(document)

    XCTAssertEqual(
      info.operations,
      [
        GraphQLOperation(kind: .query, name: "GetUser"),
        GraphQLOperation(kind: .mutation, name: "UpdateUser"),
      ])
    XCTAssertEqual(
      try info.operation(named: "UpdateUser"),
      GraphQLOperation(kind: .mutation, name: "UpdateUser"))
  }

  func testExecutableParserDecodesUnicodeStringEscapesAndNestedSelections() throws {
    let document = try GraphQLRequestPreparer().parseDocument(
      #"query Search($filter: Filter = {text: "\u263A"}) { search(filter: $filter) { ... on User { name } } }"#
    )
    let operation = try document.operation(named: "Search")
    guard case .object(let fields)? = operation.variables.first?.defaultValue else {
      return XCTFail("expected an object default value")
    }
    XCTAssertEqual(fields.first?.name, "text")
    XCTAssertEqual(fields.first?.value, .string("☺"))
    XCTAssertEqual(operation.selectionSet.count, 1)

    let surrogateDocument = try GraphQLRequestPreparer().parseDocument(
      #"query Emoji { message(text: "\uD83D\uDE00") }"#)
    guard case .field(let field) = surrogateDocument.operations[0].selectionSet[0],
      case .string("😀") = field.arguments[0].value
    else {
      return XCTFail("expected a decoded surrogate pair")
    }
  }

  func testQueryFormatterPreservesCommentsAndFormatsNestedSelections() throws {
    let source = """
      # Keep this comment.
      query GetCountry($code: ID!, $includeLanguages: Boolean = true) @cache(ttl: 1) { country(code:$code) @skip(if:false) { code name languages { code name } } } fragment CountryFields on Country { code name }
      """

    let formatted = try GraphQLQueryFormatter.format(source)

    XCTAssertEqual(
      formatted,
      """
      # Keep this comment.
      query GetCountry($code: ID!, $includeLanguages: Boolean = true) @cache(ttl: 1) {
        country(code: $code) @skip(if: false) {
          code
          name
          languages {
            code
            name
          }
        }
      }
      fragment CountryFields on Country {
        code
        name
      }
      """.trimmingCharacters(in: .whitespacesAndNewlines))
    XCTAssertEqual(
      try GraphQLRequestPreparer().parse(formatted),
      try GraphQLRequestPreparer().parse(source))
  }

  func testQueryFormatterKeepsLiteralSpellingAndFormatsInputValues() throws {
    let formatted = try GraphQLQueryFormatter.format(
      #"query Search($filter: Filter = {text:"hello",limit:1e2}){search(filter:$filter, tags:["a","b"]){result}}"#
    )

    XCTAssertEqual(
      formatted,
      """
      query Search($filter: Filter = {text: "hello", limit: 1e2}) {
        search(filter: $filter, tags: ["a", "b"]) {
          result
        }
      }
      """.trimmingCharacters(in: .whitespacesAndNewlines))
  }

  func testParserRejectsAmbiguousAndMalformedDocuments() {
    XCTAssertThrowsError(
      try GraphQLRequestPreparer().parse(
        "query One { one } query Two { two }"
      ).operation(named: nil)
    )
    XCTAssertThrowsError(
      try GraphQLRequestPreparer().parse("query Broken { user { id }")
    )
    XCTAssertThrowsError(
      try GraphQLRequestPreparer().parse("fragment User on User { id }")
    )
  }

  func testParserRejectsUnclosedValueContainersAtEOF() {
    XCTAssertThrowsError(
      try GraphQLRequestPreparer().parse("query Broken { field(argument: [1")
    )
    XCTAssertThrowsError(
      try GraphQLRequestPreparer().parse("query Broken { field(argument: {value: 1")
    )
  }

  func testPreparerBuildsGraphQLEnvelopeWithoutDoubleEncodingVariables() throws {
    let request = RequestDocument(
      name: "Get user",
      protocolName: "graphql",
      method: .post,
      url: "https://api.example.test/graphql?tenant=demo",
      headers: [HeaderField(name: "X-Trace", value: "trace-42")],
      auth: AuthDefinition(kind: "bearer", token: "{{secret:token}}"),
      graphql: GraphQLRequestConfiguration(
        query: "query GetUser($id: ID!) { user(id: $id) { id } }",
        variablesJSON: #"{"id":"{{user_id}}"}"#,
        operationName: "GetUser"))

    let prepared = try GraphQLRequestPreparer().prepare(
      request,
      environment: Environment(name: "Test", values: ["user_id": "42"]),
      secretLookup: { name in name == "token" ? "secret-token" : nil })
    let body = try XCTUnwrap(prepared.request.body)
    let envelope = try XCTUnwrap(
      JSONSerialization.jsonObject(with: body) as? [String: Any])
    let variables = try XCTUnwrap(envelope["variables"] as? [String: Any])

    XCTAssertEqual(prepared.request.method, .post)
    XCTAssertEqual(prepared.request.contentType, "application/json")
    XCTAssertEqual(prepared.operation.kind, .query)
    XCTAssertEqual(prepared.operation.name, "GetUser")
    XCTAssertEqual(envelope["query"] as? String, "query GetUser($id: ID!) { user(id: $id) { id } }")
    XCTAssertEqual(variables["id"] as? String, "42")
    XCTAssertEqual(prepared.request.headers["Authorization"], "Bearer secret-token")
    XCTAssertEqual(
      prepared.request.headers["Accept"], "application/graphql-response+json, application/json")
    XCTAssertEqual(prepared.request.headers["X-Trace"], "trace-42")
  }

  func testPreparerResolvesOperationNameFromEnvironment() throws {
    let request = RequestDocument(
      name: "Operation", protocolName: "graphql", method: .post,
      url: "https://api.example.test/graphql",
      graphql: GraphQLRequestConfiguration(
        query: "query One { viewer { id } } query Two { viewer { name } }",
        operationName: "{{selected_operation}}"))
    let prepared = try GraphQLRequestPreparer().prepare(
      request, environment: Environment(name: "Test", values: ["selected_operation": "Two"]))
    XCTAssertEqual(prepared.operation.name, "Two")
  }

  func testOperationResolutionUsesResolvedOperationName() throws {
    let request = RequestDocument(
      name: "Subscription", protocolName: "graphql", method: .post,
      url: "https://api.example.test/graphql",
      graphql: GraphQLRequestConfiguration(
        query: "subscription Events { events { id } }",
        operationName: "{{operation}}"))

    let operation = try GraphQLRequestPreparer().resolveOperation(
      request, environment: Environment(name: "Test", values: ["operation": "Events"]))

    XCTAssertEqual(operation, GraphQLOperation(kind: .subscription, name: "Events"))
  }

  func testPreparerResolvesAWholeQueryTemplateBeforeParsing() throws {
    let request = RequestDocument(
      name: "Templated GraphQL", protocolName: "graphql", method: .post,
      url: "https://api.example.test/graphql",
      graphql: GraphQLRequestConfiguration(query: "{{document}}"))

    let resolved = try GraphQLRequestPreparer().resolveDocument(
      request,
      environment: Environment(
        name: "Test", values: ["document": "query Viewer { viewer { id } }"]))

    XCTAssertEqual(resolved, "query Viewer { viewer { id } }")
    XCTAssertEqual(try GraphQLRequestPreparer().parse(resolved).operations.count, 1)
  }

  func testPreparerRequiresVariablesToBeAnObjectAndOperationNameForMultipleOperations() {
    let base = RequestDocument(
      name: "Invalid GraphQL",
      protocolName: "graphql",
      method: .post,
      url: "https://api.example.test/graphql",
      graphql: GraphQLRequestConfiguration(
        query: "query One { one } query Two { two }",
        variablesJSON: "[]"))

    XCTAssertThrowsError(
      try GraphQLRequestPreparer().prepare(base)
    )

    var invalidVariables = base
    invalidVariables.graphql?.query = "query One { one }"
    XCTAssertThrowsError(
      try GraphQLRequestPreparer().prepare(invalidVariables)
    )
  }

  func testHTTPPreparerRejectsSubscriptionWithoutWebSocketSession() {
    let request = RequestDocument(
      name: "Subscription", protocolName: "graphql", method: .post,
      url: "https://api.example.test/graphql",
      graphql: GraphQLRequestConfiguration(query: "subscription Events { events { id } }"))

    XCTAssertThrowsError(try GraphQLRequestPreparer().prepare(request)) { error in
      XCTAssertEqual(
        (error as? BiuError)?.localizedDescription,
        "GraphQL subscriptions require a WebSocket session")
    }
  }

  func testResponseAnalyzerDistinguishesPartialDataAndErrorsOnly() throws {
    let partial = try XCTUnwrap(
      GraphQLResponseAnalyzer.analyze(
        Data(#"{"data":{"user":null},"errors":[{"message":"not found","path":["user"]}]}"#.utf8)))
    XCTAssertTrue(partial.isValidResponse)
    XCTAssertTrue(partial.isPartialData)
    XCTAssertEqual(partial.errors, [GraphQLError(message: "not found", path: "user")])

    let errorsOnly = try XCTUnwrap(
      GraphQLResponseAnalyzer.analyze(
        Data(#"{"errors":[{"message":"unauthorized"}]}"#.utf8)))
    XCTAssertTrue(errorsOnly.isValidResponse)
    XCTAssertFalse(errorsOnly.hasData)
    XCTAssertEqual(errorsOnly.errors.count, 1)

    let nullData = try XCTUnwrap(
      GraphQLResponseAnalyzer.analyze(
        Data(#"{"data":null,"errors":[{"message":"unauthorized"}]}"#.utf8)))
    XCTAssertTrue(nullData.isValidResponse)
    XCTAssertFalse(nullData.hasData)
    XCTAssertFalse(nullData.isPartialData)

    let malformed = try XCTUnwrap(
      GraphQLResponseAnalyzer.analyze(Data(#"{"data":{} ,"errors":"not-an-array"}"#.utf8)))
    XCTAssertFalse(malformed.isValidResponse)
    XCTAssertTrue(malformed.errors.isEmpty)

    XCTAssertNil(GraphQLResponseAnalyzer.analyze(Data("not json".utf8)))
  }

  func testGraphQLWorkspaceRoundTripPreservesMultilineConfiguration() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("graphql.toml")
    let request = RequestDocument(
      name: "GraphQL request",
      protocolName: "graphql",
      method: .post,
      url: "https://api.example.test/graphql",
      graphql: GraphQLRequestConfiguration(
        query: """
          query GetUser($id: ID!) {
            user(id: $id) { id name }
          }
          """,
        variablesJSON: #"{"id":"{{user_id}}"}"#,
        operationName: "GetUser",
        schema: GraphQLSchemaConfiguration(
          kind: .localSDL, path: "schema/api.graphql",
          fingerprint: String(repeating: "a", count: 64)),
        subscriptionURL: "wss://api.example.test/graphql",
        connectionInitPayloadJSON: #"{"tenant":"demo"}"#))

    let store = WorkspaceStore()
    try store.writeRequest(request, to: url)
    let loaded = try store.loadRequest(from: url)

    XCTAssertEqual(loaded, request)
    XCTAssertTrue(store.renderRequest(request).contains("[graphql]"))
    XCTAssertFalse(store.renderRequest(request, redacted: true).contains("{{user_id}}"))
    XCTAssertFalse(store.renderRequest(request, redacted: true).contains("demo"))
  }

  func testGraphQLWorkspaceRejectsIncompatibleProtocolTables() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("invalid-graphql.toml")
    let request = RequestDocument(
      name: "GraphQL request", protocolName: "graphql", method: .post,
      url: "https://api.example.test/graphql",
      graphql: GraphQLRequestConfiguration(query: "query { viewer { id } }"))
    let invalid =
      WorkspaceStore().renderRequest(request)
      + "\n[grpc]\nendpoint = \"https://grpc.example.test\"\n"
    try Data(invalid.utf8).write(to: url, options: .atomic)

    XCTAssertThrowsError(try WorkspaceStore().loadRequest(from: url)) { error in
      XCTAssertEqual(
        (error as? BiuError)?.localizedDescription,
        "GraphQL requests cannot contain gRPC or MQTT configuration tables")
    }
  }

  func testGraphQLWorkspaceRejectsGraphQLTablesForOtherProtocols() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("invalid-http.toml")
    let request = RequestDocument(
      name: "HTTP request", protocolName: "http", method: .get,
      url: "https://api.example.test")
    let invalid =
      WorkspaceStore().renderRequest(request)
      + "\n[graphql]\nquery = \"query { viewer { id } }\"\n"
    try Data(invalid.utf8).write(to: url, options: .atomic)

    XCTAssertThrowsError(try WorkspaceStore().loadRequest(from: url)) { error in
      XCTAssertEqual(
        (error as? BiuError)?.localizedDescription,
        "HTTP requests cannot contain GraphQL configuration tables")
    }
  }

  func testGraphQLWorkspaceRejectsInvalidSchemaKind() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("invalid-schema-kind.toml")
    let request = RequestDocument(
      name: "GraphQL request", protocolName: "graphql", method: .post,
      url: "https://api.example.test/graphql",
      graphql: GraphQLRequestConfiguration(
        query: "query { viewer { id } }",
        schema: GraphQLSchemaConfiguration(kind: .introspection)))
    let invalid = WorkspaceStore().renderRequest(request)
      .replacingOccurrences(
        of: "schema_kind = \"introspection\"", with: "schema_kind = \"invalid\"")
    try Data(invalid.utf8).write(to: url, options: .atomic)

    XCTAssertThrowsError(try WorkspaceStore().loadRequest(from: url)) { error in
      XCTAssertEqual(
        (error as? BiuError)?.localizedDescription,
        "Unsupported GraphQL schema kind 'invalid'")
    }
  }

  func testCreatingGraphQLRequestUsesPOSTAndDedicatedDefaults() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try WorkspaceStore().createWorkspace(at: root, name: "GraphQL")

    let url = try WorkspaceStore().createRequest(
      in: root, name: "New GraphQL", requestProtocol: .graphql)
    let request = try WorkspaceStore().loadRequest(from: url)

    XCTAssertEqual(request.requestProtocol, .graphql)
    XCTAssertEqual(request.method, .post)
    XCTAssertEqual(request.url, "https://example.com/graphql")
    XCTAssertEqual(request.graphql?.variablesJSON, "{}")
  }

  func testGraphQLCurlExportPreservesTheEnvelopeShape() throws {
    let request = RequestDocument(
      name: "GraphQL request", protocolName: "graphql", method: .post,
      url: "https://api.example.test/graphql",
      graphql: GraphQLRequestConfiguration(
        query: "query Viewer { viewer { id } }", variablesJSON: #"{"active":true}"#,
        operationName: "Viewer"))

    let command = try CurlExporter().export(request)

    XCTAssertTrue(command.contains("Content-Type: application/json"))
    XCTAssertTrue(command.contains("\"query\":\"query Viewer { viewer { id } }\""))
    XCTAssertTrue(command.contains("\"variables\":{\"active\":true}"))
    XCTAssertTrue(command.contains("\"operationName\":\"Viewer\""))
  }

  func testPreparedGraphQLCurlExportIncludesResolvedEnvelope() throws {
    let request = RequestDocument(
      name: "GraphQL request", protocolName: "graphql", method: .post,
      url: "https://api.example.test/graphql",
      graphql: GraphQLRequestConfiguration(
        query: "query Viewer($id: ID!) { viewer(id: $id) { id } }",
        variablesJSON: #"{"id":"{{viewer_id}}"}"#,
        operationName: "Viewer"))
    let prepared = try GraphQLRequestPreparer().prepare(
      request, environment: Environment(name: "Test", values: ["viewer_id": "42"]))

    let command = CurlExporter().export(prepared.request)

    XCTAssertTrue(command.contains("--data-raw"))
    XCTAssertTrue(command.contains("query Viewer"))
    XCTAssertTrue(command.contains("\"variables\":{\"id\":\"42\"}"))
    XCTAssertFalse(command.contains("{{viewer_id}}"))
  }

  func testProductionSafetyUsesGraphQLOperationKind() {
    let safety = EnvironmentSafety()
    let query = RequestDocument(
      name: "Query",
      protocolName: "graphql",
      method: .post,
      url: "https://api.example.test/graphql",
      graphql: GraphQLRequestConfiguration(query: "query { viewer { id } }"))
    let mutation = RequestDocument(
      name: "Mutation",
      protocolName: "graphql",
      method: .post,
      url: "https://api.example.test/graphql",
      graphql: GraphQLRequestConfiguration(query: "mutation { updateName { id } }"))

    XCTAssertFalse(safety.requiresConfirmation(environmentName: "production", request: query))
    XCTAssertTrue(safety.requiresConfirmation(environmentName: "production", request: mutation))
  }

  func testLocalSDLLoaderBuildsTypesFieldsArgumentsAndDeprecation() throws {
    let schema = try GraphQLSchemaLoader().loadSDL(
      Data(
        #"""
        schema { query: Root mutation: MutationRoot }
        directive @auth(role: String = "user") repeatable on FIELD_DEFINITION | OBJECT
        type Root {
          """The current viewer."""
          viewer(id: ID!, includeDeleted: Boolean = false): User @auth
        }
        type User implements Node {
          id: ID!
          name: String @deprecated(reason: "Use displayName")
        }
        interface Node { id: ID! }
        type MutationRoot { rename(id: ID!, value: String!): User }
        enum Role { ADMIN USER }
        input Filter { role: Role = USER }
        union SearchResult = User
        scalar DateTime
        """#.utf8))

    XCTAssertEqual(schema.queryTypeName, "Root")
    XCTAssertEqual(schema.mutationTypeName, "MutationRoot")
    XCTAssertEqual(schema.type(named: "User")?.interfaces, ["Node"])
    XCTAssertEqual(schema.type(named: "Root")?.field(named: "viewer")?.arguments.count, 2)
    XCTAssertEqual(
      schema.type(named: "User")?.field(named: "name")?.deprecationReason, "Use displayName")
    XCTAssertEqual(schema.type(named: "SearchResult")?.possibleTypes, ["User"])
    XCTAssertEqual(schema.directive(named: "auth")?.isRepeatable, true)

    let fieldCompletions = GraphQLSchemaValidator().completions(
      for: "Root", schema: schema, prefix: "view")
    XCTAssertEqual(fieldCompletions.map(\.label), ["viewer"])
    let argumentCompletions = GraphQLSchemaValidator().argumentCompletions(
      for: "viewer", on: "Root", schema: schema, prefix: "incl")
    XCTAssertEqual(argumentCompletions.map(\.label), ["includeDeleted"])
  }

  func testLocalSDLLoaderResolvesWorkspaceFilesAndRejectsTraversal() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let schemaURL = root.appendingPathComponent("schema.graphql")
    try Data("type Query { viewer: String }".utf8).write(to: schemaURL)

    let schema = try GraphQLSchemaLoader().loadSDL(from: schemaURL, workspaceRoot: root)
    XCTAssertEqual(schema.queryTypeName, "Query")
    XCTAssertThrowsError(
      try GraphQLSchemaLoader.resolveLocalURL("../schema.graphql", workspaceRoot: root))
  }

  func testIntrospectionLoaderBuildsTypeReferencesAndRoots() throws {
    let json = #"""
      {"data":{"__schema":{
        "queryType":{"name":"Query"},"mutationType":null,"subscriptionType":{"name":"Subscription"},
        "types":[
          {"kind":"OBJECT","name":"Query","description":"root","fields":[{"name":"viewer","description":null,"args":[],"type":{"kind":"OBJECT","name":"User","ofType":null},"isDeprecated":false,"deprecationReason":null}],"interfaces":[],"possibleTypes":[],"enumValues":null,"inputFields":null},
          {"kind":"OBJECT","name":"User","description":null,"fields":[{"name":"id","description":null,"args":[],"type":{"kind":"NON_NULL","name":null,"ofType":{"kind":"SCALAR","name":"ID","ofType":null}},"isDeprecated":false,"deprecationReason":null}],"interfaces":[],"possibleTypes":[],"enumValues":null,"inputFields":null}
        ],"directives":[]
      }}}
      """#
    let schema = try GraphQLSchemaLoader().loadIntrospection(Data(json.utf8))
    XCTAssertEqual(schema.queryTypeName, "Query")
    XCTAssertEqual(schema.subscriptionTypeName, "Subscription")
    XCTAssertEqual(schema.type(named: "Query")?.field(named: "viewer")?.type.namedType, "User")
    XCTAssertEqual(schema.type(named: "User")?.field(named: "id")?.type.displayName, "ID!")
  }

  func testSchemaCacheIsBoundedAndWorkspaceScoped() async throws {
    let cache = GraphQLSchemaCache(maximumEntries: 1, maximumBytes: 10_000)
    let loader = GraphQLSchemaLoader()
    let data = Data("type Query { viewer: String }".utf8)
    let schema = try loader.loadSDL(data)
    let firstRoot = URL(fileURLWithPath: "/tmp/graphql-workspace-one")
    let secondRoot = URL(fileURLWithPath: "/tmp/graphql-workspace-two")
    let first = GraphQLSchemaCacheKey(
      workspaceRoot: firstRoot, endpoint: URL(string: "https://one.example/graphql")!,
      kind: .localSDL, fingerprint: "one")
    let second = GraphQLSchemaCacheKey(
      workspaceRoot: secondRoot, endpoint: URL(string: "https://two.example/graphql")!,
      kind: .localSDL, fingerprint: "two")
    await cache.insert(schema, for: first)
    let firstSchema = await cache.schema(for: first)
    XCTAssertNotNil(firstSchema)
    await cache.insert(schema, for: second)
    let evictedSchema = await cache.schema(for: first)
    let secondSchema = await cache.schema(for: second)
    XCTAssertNil(evictedSchema)
    XCTAssertNotNil(secondSchema)
    await cache.removeAll(workspaceRoot: secondRoot)
    let removedSchema = await cache.schema(for: second)
    XCTAssertNil(removedSchema)
  }

  func testGraphQLSubscriptionPreparerUsesWSSAndTransportSubprotocol() throws {
    let request = RequestDocument(
      name: "Events", protocolName: "graphql", method: .post,
      url: "https://api.example.test/graphql",
      headers: [HeaderField(name: "X-Tenant", value: "demo")],
      auth: AuthDefinition(kind: "bearer", token: "{{secret:token}}"),
      graphql: GraphQLRequestConfiguration(
        query: "subscription Events($id: ID!) { events(id: $id) { id } }",
        variablesJSON: #"{"id":"42"}"#,
        operationName: "Events", connectionInitPayloadJSON: #"{"mode":"live"}"#))
    let prepared = try GraphQLSubscriptionPreparer().prepare(
      request, secretLookup: { $0 == "token" ? "secret-token" : nil })

    XCTAssertEqual(prepared.request.url.absoluteString, "wss://api.example.test/graphql")
    XCTAssertEqual(prepared.request.webSocketSubprotocols, ["graphql-transport-ws"])
    XCTAssertEqual(prepared.request.headers["Authorization"], "Bearer secret-token")
    XCTAssertEqual(prepared.operation.kind, .subscription)
    XCTAssertEqual(prepared.connectionInitPayloadJSON, #"{"mode":"live"}"#)
    XCTAssertTrue(prepared.subscribePayloadJSON.contains("\"operationName\":\"Events\""))
  }

  func testGraphQLSubscriptionPreparerPreservesCustomEndpointQuery() throws {
    let request = RequestDocument(
      name: "Events", protocolName: "graphql", method: .post,
      url: "https://api.example.test/graphql?tenant=main",
      queryParameters: [QueryParameter(name: "tenant", value: "main")],
      graphql: GraphQLRequestConfiguration(
        query: "subscription Events { events { id } }",
        subscriptionURL: "wss://events.example.test/graphql?stream=live"))

    let prepared = try GraphQLSubscriptionPreparer().prepare(request)

    XCTAssertEqual(
      prepared.request.url.absoluteString,
      "wss://events.example.test/graphql?stream=live")
  }

  func testGraphQLTransportStateMachineHandlesAckPingNextCompleteAndLimits() throws {
    var machine = GraphQLSubscriptionStateMachine(
      operationID: "1", limits: GraphQLSubscriptionLimits(maximumMessages: 4))
    let startActions = machine.start()
    XCTAssertTrue(
      startActions.contains { action in
        if case .event(let event) = action { return event.kind == .connectionInit }
        return false
      })
    XCTAssertEqual(machine.state, .awaitingConnectionAck)

    _ = try machine.receive(GraphQLTransportWSMessage(type: .connectionAck))
    XCTAssertEqual(machine.state, .active)
    let pingActions = try machine.receive(
      GraphQLTransportWSMessage(type: .ping, payloadJSON: #"{"nonce":1}"#))
    XCTAssertTrue(
      pingActions.contains {
        if case .send(let message) = $0 { return message.type == .pong }
        return false
      })
    _ = try machine.receive(
      GraphQLTransportWSMessage(type: .next, id: "1", payloadJSON: #"{"data":{"value":1}}"#))
    let completeActions = try machine.receive(GraphQLTransportWSMessage(type: .complete, id: "1"))
    XCTAssertTrue(
      completeActions.contains {
        if case .completed = $0 { return true }
        return false
      })
    XCTAssertEqual(machine.state, .completed)

    var limited = GraphQLSubscriptionStateMachine(
      operationID: "1", limits: GraphQLSubscriptionLimits(maximumMessages: 1))
    _ = limited.start()
    XCTAssertNoThrow(try limited.receive(GraphQLTransportWSMessage(type: .connectionAck)))
    XCTAssertThrowsError(try limited.receive(GraphQLTransportWSMessage(type: .ping)))
  }

  func testGraphQLTransportMessageRoundTripPreservesPayloadShape() throws {
    let original = GraphQLTransportWSMessage(
      type: .next, id: "1", payloadJSON: #"{"data":{"value":true}}"#)
    let decoded = try GraphQLTransportWSMessage.decode(try original.encodedData())
    XCTAssertEqual(decoded.type, .next)
    XCTAssertEqual(decoded.id, "1")
    XCTAssertEqual(decoded.payloadJSON, #"{"data":{"value":true}}"#)

    let errors = GraphQLTransportWSMessage(
      type: .error, id: "1", payloadJSON: #"[{"message":"unauthorized"}]"#)
    let decodedErrors = try GraphQLTransportWSMessage.decode(try errors.encodedData())
    XCTAssertEqual(decodedErrors.payloadJSON, #"[{"message":"unauthorized"}]"#)

    let nullPayload = try GraphQLTransportWSMessage.decode(
      Data(#"{"payload":null,"type":"error"}"#.utf8))
    XCTAssertEqual(nullPayload.payloadJSON, "null")
  }

  func testGraphQLSubscriptionStateMachineCancellationAndEventBufferAreBounded() throws {
    var machine = GraphQLSubscriptionStateMachine()
    _ = machine.start()
    machine.cancel()
    XCTAssertEqual(machine.state, .cancelled)

    var buffer = GraphQLSubscriptionEventBuffer(
      limits: GraphQLSubscriptionLimits(maximumMessages: 2, maximumTotalBytes: 20))
    XCTAssertTrue(buffer.append(GraphQLSubscriptionEvent(kind: .next, payloadJSON: "1234567890")))
    XCTAssertTrue(buffer.append(GraphQLSubscriptionEvent(kind: .next, payloadJSON: "abcdefghij")))
    XCTAssertTrue(buffer.append(GraphQLSubscriptionEvent(kind: .next, payloadJSON: "last")))
    XCTAssertEqual(buffer.events.count, 2)
    XCTAssertEqual(buffer.droppedCount, 1)
    XCTAssertEqual(buffer.currentBytes, 14)
    buffer.removeAll()
    XCTAssertTrue(buffer.events.isEmpty)
    XCTAssertEqual(buffer.droppedCount, 0)
  }

  func testSchemaValidatorReportsFieldsArgumentsVariablesAndFragmentCycles() throws {
    let schema = try GraphQLSchemaLoader().loadSDL(
      Data(
        """
        type Query { user(id: ID!): User }
        type User { id: ID! name: String }
        """.utf8))
    let result = try GraphQLSchemaValidator().validate(
      document: """
        query Viewer($id: Int!) {
          user(id: $id, unknown: true) { missing }
          ...A
        }
        fragment A on User { ...B }
        fragment B on User { ...A }
        """,
      schema: schema, variablesJSON: "{}")

    let codes = Set(result.diagnostics.map(\.code))
    XCTAssertTrue(codes.contains("variable_type"))
    XCTAssertTrue(codes.contains("unknown_argument"))
    XCTAssertTrue(codes.contains("unknown_field"))
    XCTAssertTrue(codes.contains("fragment_cycle"))
    XCTAssertFalse(result.isValid)
  }

  func testSchemaValidatorChecksBuiltInScalarLiterals() throws {
    let schema = try GraphQLSchemaLoader().loadSDL(
      Data(
        """
        type Query { check(int: Int, float: Float, boolean: Boolean, string: String, id: ID): Boolean }
        """.utf8))
    let invalid = try GraphQLSchemaValidator().validate(
      document: "query { check(int: true, float: true, boolean: 1, string: 1, id: true) }",
      schema: schema)

    XCTAssertEqual(
      invalid.diagnostics.filter { $0.code == "scalar_value" }.count, 5)

    let valid = try GraphQLSchemaValidator().validate(
      document: "query { check(int: 1, float: 1.5, boolean: true, string: \"ok\", id: 42) }",
      schema: schema)
    XCTAssertFalse(valid.diagnostics.contains { $0.code == "scalar_value" })
  }

  func testSchemaValidatorChecksOptionalVariableValuesAndInputTypes() throws {
    let schema = try GraphQLSchemaLoader().loadSDL(
      Data(
        """
        type Query {
          check(role: Role, filter: Filter, count: Int, enabled: Boolean): Boolean
        }
        enum Role { ADMIN USER }
        input Filter { required: Int!, label: String }
        """.utf8))

    let result = try GraphQLSchemaValidator().validate(
      document: """
        query Check($role: Role, $filter: Filter, $count: Int, $enabled: Boolean) {
          check(role: $role, filter: $filter, count: $count, enabled: $enabled)
        }
        """,
      schema: schema,
      variablesJSON:
        #"{"role":"UNKNOWN","filter":{"required":"not an int"},"count":true,"enabled":1}"#)

    XCTAssertEqual(result.diagnostics.filter { $0.code == "variable_value" }.count, 4)
  }

  func testSchemaValidatorChecksProvidedVariablesOnlyForSelectedOperation() throws {
    let schema = try GraphQLSchemaLoader().loadSDL(
      Data(
        """
        type Query { user(id: ID!): User }
        type User { id: ID! }
        """.utf8))
    let document = try GraphQLRequestPreparer().parseDocument(
      """
      query A($id: ID!) { user(id: $id) { id } }
      query B { user(id: "selected") { id } }
      """
    )
    let selected = try document.operation(named: "B")

    let result = GraphQLSchemaValidator().validate(
      document: document, schema: schema, variablesJSON: "{}", variablesOperation: selected)

    XCTAssertFalse(result.diagnostics.contains { $0.code == "missing_variable" })
    XCTAssertTrue(result.isValid)
  }

  func testSchemaValidatorChecksDirectiveLocationsAndRepeatability() throws {
    let schema = try GraphQLSchemaLoader().loadSDL(
      Data(
        """
        directive @operationOnly on QUERY
        directive @fieldOnly on FIELD
        directive @repeatableField repeatable on FIELD
        type Query { viewer: User }
        type User { id: ID }
        """.utf8))

    let result = try GraphQLSchemaValidator().validate(
      document: """
        query Viewer @fieldOnly @operationOnly @operationOnly {
          viewer { id @repeatableField @repeatableField }
        }
        """,
      schema: schema)

    let codes = result.diagnostics.map(\.code)
    XCTAssertEqual(codes.filter { $0 == "directive_location" }.count, 1)
    XCTAssertEqual(codes.filter { $0 == "duplicate_directive" }.count, 1)
    XCTAssertFalse(result.isValid)
  }

  func testSchemaValidatorReportsConflictingFieldsByResponseName() throws {
    let schema = try GraphQLSchemaLoader().loadSDL(
      Data(
        """
        type Query { user: User viewer: User }
        type User { id: ID }
        """.utf8))

    let result = try GraphQLSchemaValidator().validate(
      document: "query { value: user { id } value: viewer { id } }", schema: schema)

    XCTAssertTrue(result.diagnostics.contains { $0.code == "field_conflict" })
    XCTAssertFalse(result.isValid)
  }

  func testSchemaLoaderAcceptsFederationStyleSchemaExtensionWithoutOperationBlock() throws {
    let schema = try GraphQLSchemaLoader().loadSDL(
      Data(
        """
        extend schema @link(url: "https://specs.apollo.dev/federation/v2.0")
        type Query { viewer: String }
        """.utf8))

    XCTAssertEqual(schema.queryTypeName, "Query")
    XCTAssertNotNil(schema.type(named: "Query"))
  }
}
