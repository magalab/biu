import BiuCore
import GRDB
import XCTest

final class SQLiteInspectorTests: XCTestCase {
  private var temporaryDirectory: URL!

  override func setUpWithError() throws {
    try super.setUpWithError()
    temporaryDirectory = FileManager.default.temporaryDirectory
      .appendingPathComponent("biu-sqlite-inspector-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(
      at: temporaryDirectory, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: temporaryDirectory)
    try super.tearDownWithError()
  }

  func testReadOnlySessionBrowsesSchemaAndRejectsWrites() throws {
    let databaseURL = try makeDatabase()
    let session = try SQLiteInspectorService.openReadOnly(at: databaseURL)

    XCTAssertEqual(session.databaseInfo.mode, .readOnly)
    XCTAssertEqual(session.databaseInfo.tableCount, 1)
    let objects = try session.schemaObjects()
    XCTAssertEqual(objects.map(\.name), ["people"])
    XCTAssertEqual(try session.columns(for: objects[0]).map(\.name), ["id", "name", "payload"])

    guard case .query(let result) = try session.execute("SELECT id, name FROM people ORDER BY id")
    else {
      return XCTFail("Expected a query result")
    }
    XCTAssertEqual(result.columns, ["id", "name"])
    XCTAssertEqual(
      result.rows.map { $0.values }, [[.integer(1), .text("Biu")], [.integer(2), .text("猫")]])
    for statement in [
      "INSERT INTO people (name) VALUES ('changed')",
      "UPDATE people SET name = 'changed'",
      "DELETE FROM people",
      "CREATE TABLE another (id INTEGER)",
      "DROP TABLE people",
    ] {
      XCTAssertThrowsError(try session.execute(statement))
    }

    let database = try DatabaseQueue(path: databaseURL.path)
    XCTAssertEqual(
      try database.read { db in
        try String.fetchOne(db, sql: "SELECT name FROM people WHERE id = 1")
      },
      "Biu")
    try database.close()

    let savedCopyURL = temporaryDirectory.appendingPathComponent("read-only-copy.sqlite")
    try session.saveCopy(to: savedCopyURL)
    XCTAssertTrue(FileManager.default.fileExists(atPath: savedCopyURL.path))
  }

  func testDirectEditUpdatesOriginalAndTableDataUsesStableIdentifiers() throws {
    let databaseURL = try makeDatabase()
    let session = try SQLiteInspectorService.openDirectEdit(at: databaseURL)
    let people = try XCTUnwrap(
      session.schemaObjects().first(where: { $0.kind == .table && $0.name == "people" }))

    let firstPage = try session.tableData(for: people, pageSize: 1)
    XCTAssertEqual(firstPage.columns.map(\.name), ["id", "name", "payload"])
    XCTAssertEqual(firstPage.rows.count, 1)
    XCTAssertTrue(firstPage.hasMore)
    XCTAssertTrue(firstPage.canEdit)

    let secondPage = try session.tableData(for: people, page: 1, pageSize: 1)
    XCTAssertEqual(secondPage.rows.count, 1)
    XCTAssertFalse(secondPage.hasMore)
    guard let firstIdentifier = firstPage.rows[0].identifier,
      let secondIdentifier = secondPage.rows[0].identifier
    else {
      return XCTFail("Expected stable row identifiers")
    }

    let mutation = try session.updateTableRows(
      tableName: "people",
      columns: firstPage.columns,
      changes: [
        SQLiteTableRowUpdate(
          identifier: firstIdentifier,
          updates: [1: .text("Updated"), 2: .null]),
        SQLiteTableRowUpdate(
          identifier: secondIdentifier,
          updates: [1: .text("Updated too")]),
      ])
    XCTAssertEqual(mutation.changes, 2)

    let original = try DatabaseQueue(path: databaseURL.path)
    let names = try original.read { db in
      try String.fetchAll(db, sql: "SELECT name FROM people ORDER BY id")
    }
    XCTAssertEqual(names, ["Updated", "Updated too"])
    try original.close()

    XCTAssertThrowsError(
      try session.updateTableRows(
        tableName: "people",
        columns: firstPage.columns,
        changes: [
          SQLiteTableRowUpdate(
            identifier: firstIdentifier,
            updates: [1: .text("Should roll back")]),
          SQLiteTableRowUpdate(
            identifier: .rowID(999_999),
            updates: [1: .text("Must not be applied")]),
        ]))

    guard case .query(let result) = try session.execute("SELECT name FROM people ORDER BY id")
    else {
      return XCTFail("Expected a query result")
    }
    XCTAssertEqual(result.rows.map(\.values), [[.text("Updated")], [.text("Updated too")]])
  }

  func testSchemaIncludesViewsIndexesAndTriggers() throws {
    let databaseURL = temporaryDirectory.appendingPathComponent("schema.sqlite")
    let database = try DatabaseQueue(path: databaseURL.path)
    try database.write { db in
      try db.execute(sql: "CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT)")
      try db.execute(sql: "CREATE INDEX items_name ON items(name)")
      try db.execute(sql: "CREATE VIEW named_items AS SELECT * FROM items WHERE name IS NOT NULL")
      try db.execute(
        sql:
          "CREATE TRIGGER items_insert AFTER INSERT ON items BEGIN UPDATE items SET name = trim(name) WHERE id = new.id; END"
      )
    }
    try database.close()

    let session = try SQLiteInspectorService.openReadOnly(at: databaseURL)
    let objects = try session.schemaObjects()
    XCTAssertEqual(Set(objects.map(\.kind)), Set([.table, .view, .index, .trigger]))
    XCTAssertTrue(objects.allSatisfy { $0.sql?.isEmpty == false })

    let items = try XCTUnwrap(objects.first(where: { $0.kind == .table && $0.name == "items" }))
    let indexes = try session.indexes(for: items)
    XCTAssertEqual(indexes.map(\.name), ["items_name"])
    XCTAssertEqual(indexes.first?.columns, ["name"])
    XCTAssertFalse(indexes.first?.isUnique ?? true)
    XCTAssertNotNil(indexes.first?.sql)
    XCTAssertEqual(try session.triggers(for: items).map(\.name), ["items_insert"])
    XCTAssertEqual(try session.rowCount(for: items), 0)
    XCTAssertFalse(session.databaseInfo.encoding.isEmpty)
  }

  func testSchemaEditingAddsAndRemovesColumnsAndIndexes() throws {
    let databaseURL = try makeDatabase()
    let session = try SQLiteInspectorService.openDirectEdit(at: databaseURL)
    let people = try XCTUnwrap(
      session.schemaObjects().first(where: { $0.kind == .table && $0.name == "people" }))

    _ = try session.addColumn(
      tableName: people.name,
      draft: SQLiteColumnDraft(
        name: "nickname",
        declaredType: "TEXT",
        isNullable: true,
        defaultValue: nil))
    XCTAssertEqual(
      try session.columns(for: people).map(\.name), ["id", "name", "payload", "nickname"])

    _ = try session.createIndex(
      tableName: people.name,
      indexName: "people_nickname",
      columns: ["nickname"],
      isUnique: false)
    let index = try XCTUnwrap(
      session.indexes(for: people).first(where: { $0.name == "people_nickname" }))
    XCTAssertEqual(index.columns, ["nickname"])

    _ = try session.dropIndex(index)
    XCTAssertFalse(try session.indexes(for: people).contains(where: { $0.name == index.name }))

    _ = try session.dropColumn(tableName: people.name, columnName: "nickname")
    XCTAssertEqual(try session.columns(for: people).map(\.name), ["id", "name", "payload"])
  }

  func testEmptyDatabaseOpensWithoutSchemaObjects() throws {
    let databaseURL = temporaryDirectory.appendingPathComponent("empty.sqlite")
    let database = try DatabaseQueue(path: databaseURL.path)
    try database.close()

    let session = try SQLiteInspectorService.openReadOnly(at: databaseURL)
    XCTAssertEqual(session.databaseInfo.tableCount, 0)
    XCTAssertTrue(try session.schemaObjects().isEmpty)
  }

  func testWALDatabaseKeepsLatestCommittedDataInCopy() throws {
    let databaseURL = temporaryDirectory.appendingPathComponent("wal.sqlite")
    var configuration = Configuration()
    configuration.journalMode = .wal
    let database = try DatabaseQueue(path: databaseURL.path, configuration: configuration)
    try database.write { db in
      try db.execute(sql: "CREATE TABLE events (id INTEGER PRIMARY KEY, value TEXT)")
      try db.execute(sql: "INSERT INTO events (value) VALUES ('latest')")
    }

    let session = try SQLiteInspectorService.openEditableCopy(at: databaseURL)
    XCTAssertTrue(session.databaseInfo.hasWAL)
    guard case .query(let result) = try session.execute("SELECT value FROM events") else {
      return XCTFail("Expected a query result")
    }
    XCTAssertEqual(result.rows.first?.values, [.text("latest")])
    try database.close()
  }

  func testCorruptDatabaseIsNotDeletedOrRebuilt() throws {
    let databaseURL = temporaryDirectory.appendingPathComponent("corrupt.sqlite")
    try Data("not a sqlite database".utf8).write(to: databaseURL)
    let originalData = try Data(contentsOf: databaseURL)

    XCTAssertThrowsError(try SQLiteInspectorService.openReadOnly(at: databaseURL))
    XCTAssertEqual(try Data(contentsOf: databaseURL), originalData)
  }

  func testEditableCopyDoesNotChangeOriginalAndCanRollbackOrSave() throws {
    let databaseURL = try makeDatabase()
    let session = try SQLiteInspectorService.openEditableCopy(at: databaseURL)

    guard
      case .mutation(let mutation) = try session.execute(
        "INSERT INTO people (name, payload) VALUES ('副本', X'0102')")
    else {
      return XCTFail("Expected a mutation result")
    }
    XCTAssertEqual(mutation.changes, 1)

    let original = try DatabaseQueue(path: databaseURL.path)
    XCTAssertEqual(
      try original.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM people") },
      2)
    try original.close()

    try session.rollbackChanges()
    guard case .query(let rolledBack) = try session.execute("SELECT COUNT(*) AS count FROM people")
    else {
      return XCTFail("Expected a query result after rollback")
    }
    XCTAssertEqual(rolledBack.rows.first?.values, [.integer(2)])

    guard
      case .mutation = try session.execute(
        "INSERT INTO people (name, payload) VALUES ('已保存', NULL)")
    else {
      return XCTFail("Expected a mutation result")
    }
    let savedURL = temporaryDirectory.appendingPathComponent("saved.sqlite")
    try session.saveCopy(to: savedURL)

    let saved = try SQLiteInspectorService.openReadOnly(at: savedURL)
    guard case .query(let savedResult) = try saved.execute("SELECT COUNT(*) FROM people") else {
      return XCTFail("Expected a saved query result")
    }
    XCTAssertEqual(savedResult.rows.first?.values, [.integer(3)])
    XCTAssertThrowsError(try session.saveCopy(to: savedURL))
  }

  func testQueryResultsAreLimitedByRowsAndBytes() throws {
    let databaseURL = try makeDatabase()
    let session = try SQLiteInspectorService.openReadOnly(
      at: databaseURL,
      limits: SQLiteInspectorLimits(maximumRows: 1, maximumDisplayedBytes: 1_000))

    guard case .query(let result) = try session.execute("SELECT * FROM people ORDER BY id") else {
      return XCTFail("Expected a query result")
    }
    XCTAssertEqual(result.rowCount, 1)
    XCTAssertTrue(result.isTruncated)

    let byteLimited = try SQLiteInspectorService.openReadOnly(
      at: databaseURL,
      limits: SQLiteInspectorLimits(maximumRows: 100, maximumDisplayedBytes: 5))
    guard case .query(let limitedResult) = try byteLimited.execute("SELECT name FROM people") else {
      return XCTFail("Expected a query result")
    }
    XCTAssertEqual(limitedResult.rowCount, 1)
    XCTAssertTrue(limitedResult.isTruncated)
  }

  func testReadOnlyPolicyRejectsUnsafeStatements() throws {
    let databaseURL = try makeDatabase()
    let session = try SQLiteInspectorService.openReadOnly(at: databaseURL)

    XCTAssertThrowsError(try session.execute("PRAGMA journal_mode"))
    XCTAssertThrowsError(try session.execute("SELECT load_extension('anything')"))
    XCTAssertThrowsError(try session.execute("SELECT 1; SELECT 2"))
  }

  func testResultExportersPreserveUsefulSQLiteRepresentations() throws {
    let result = SQLiteQueryResult(
      columns: ["name", "name", "data"],
      rows: [
        SQLiteQueryRow(values: [.text("a,b"), .null, .blob(Data([1, 2, 3]))])
      ],
      isTruncated: false,
      displayedByteCount: 10,
      elapsedMilliseconds: 1)

    XCTAssertEqual(
      SQLiteResultExporter.csv(result),
      "name,name,data\n\"a,b\",NULL,AQID\n")
    let json =
      try JSONSerialization.jsonObject(
        with: SQLiteResultExporter.json(result)) as? [[String: Any]]
    XCTAssertEqual(json?.first?["name"] as? String, "a,b")
    XCTAssertEqual(json?.first?["name_2"] as? NSNull, NSNull())
    XCTAssertEqual(json?.first?["data"] as? String, "AQID")
  }

  private func makeDatabase() throws -> URL {
    let url = temporaryDirectory.appendingPathComponent("fixture.sqlite")
    let database = try DatabaseQueue(path: url.path)
    try database.write { db in
      try db.execute(
        sql: """
          CREATE TABLE people (
            id INTEGER PRIMARY KEY,
            name TEXT NOT NULL,
            payload BLOB
          )
          """)
      try db.execute(
        sql: "INSERT INTO people (name, payload) VALUES (?, ?), (?, ?)",
        arguments: ["Biu", Data([0]), "猫", Data([1, 2])])
    }
    try database.close()
    return url
  }

  func testInternalDatabaseDetectionRequiresWorkspaceManifest() throws {
    let userDirectory = temporaryDirectory.appendingPathComponent(".biu", isDirectory: true)
    try FileManager.default.createDirectory(
      at: userDirectory, withIntermediateDirectories: true)
    let userDatabase = userDirectory.appendingPathComponent("local.sqlite")
    let database = try DatabaseQueue(path: userDatabase.path)
    try database.close()

    XCTAssertTrue(SQLiteInspectorService.canDirectEdit(at: userDatabase))

    let workspaceRoot = temporaryDirectory.appendingPathComponent("workspace", isDirectory: true)
    let workspaceDirectory = workspaceRoot.appendingPathComponent(".biu", isDirectory: true)
    try FileManager.default.createDirectory(
      at: workspaceDirectory, withIntermediateDirectories: true)
    try Data("fixture".utf8).write(
      to: workspaceRoot.appendingPathComponent("workspace.toml"), options: .atomic)
    let internalDatabaseURL = workspaceDirectory.appendingPathComponent("local.sqlite")
    let internalDatabase = try DatabaseQueue(path: internalDatabaseURL.path)
    try internalDatabase.close()

    XCTAssertFalse(SQLiteInspectorService.canDirectEdit(at: internalDatabaseURL))
  }
}
