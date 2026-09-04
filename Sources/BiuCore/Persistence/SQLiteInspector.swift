import Foundation
import GRDB

public enum SQLiteOpenMode: Sendable, Equatable {
  case readOnly
  case directEdit
  case editableCopy
}

public enum SQLiteSchemaKind: String, CaseIterable, Hashable, Sendable {
  case table
  case view
  case index
  case trigger
}

public struct SQLiteDatabaseInfo: Sendable, Equatable {
  public let sourceURL: URL
  public let mode: SQLiteOpenMode
  public let isBiuInternalDatabase: Bool
  public let hasWAL: Bool
  public let tableCount: Int
  public let fileSize: Int64?
  public let journalMode: String
  public let encoding: String
  public let pageSize: Int
  public let pageCount: Int
  public let freelistCount: Int
  public let userVersion: Int

  public init(
    sourceURL: URL,
    mode: SQLiteOpenMode,
    isBiuInternalDatabase: Bool,
    hasWAL: Bool,
    tableCount: Int,
    fileSize: Int64?,
    journalMode: String = "",
    encoding: String = "",
    pageSize: Int = 0,
    pageCount: Int = 0,
    freelistCount: Int = 0,
    userVersion: Int = 0
  ) {
    self.sourceURL = sourceURL
    self.mode = mode
    self.isBiuInternalDatabase = isBiuInternalDatabase
    self.hasWAL = hasWAL
    self.tableCount = tableCount
    self.fileSize = fileSize
    self.journalMode = journalMode
    self.encoding = encoding
    self.pageSize = pageSize
    self.pageCount = pageCount
    self.freelistCount = freelistCount
    self.userVersion = userVersion
  }
}

public struct SQLiteSchemaObject: Identifiable, Sendable, Equatable {
  public let id: String
  public let kind: SQLiteSchemaKind
  public let name: String
  public let sql: String?

  public init(kind: SQLiteSchemaKind, name: String, sql: String?) {
    self.id = "\(kind.rawValue):\(name)"
    self.kind = kind
    self.name = name
    self.sql = sql
  }
}

public struct SQLiteColumnInfo: Identifiable, Sendable, Equatable {
  public let id: Int
  public let name: String
  public let declaredType: String
  public let isNullable: Bool
  public let defaultValueSQL: String?
  public let primaryKeyPosition: Int

  public init(
    id: Int,
    name: String,
    declaredType: String,
    isNullable: Bool,
    defaultValueSQL: String?,
    primaryKeyPosition: Int
  ) {
    self.id = id
    self.name = name
    self.declaredType = declaredType
    self.isNullable = isNullable
    self.defaultValueSQL = defaultValueSQL
    self.primaryKeyPosition = primaryKeyPosition
  }
}

public struct SQLiteIndexInfo: Identifiable, Sendable, Equatable {
  public let id: String
  public let name: String
  public let isUnique: Bool
  public let origin: String?
  public let columns: [String]
  public let sql: String?

  public init(
    name: String,
    isUnique: Bool,
    origin: String?,
    columns: [String],
    sql: String? = nil
  ) {
    self.id = name
    self.name = name
    self.isUnique = isUnique
    self.origin = origin
    self.columns = columns
    self.sql = sql
  }
}

public struct SQLiteColumnDraft: Sendable, Equatable {
  public let name: String
  public let declaredType: String
  public let isNullable: Bool
  public let defaultValue: SQLiteValue?

  public init(
    name: String,
    declaredType: String,
    isNullable: Bool,
    defaultValue: SQLiteValue?
  ) {
    self.name = name
    self.declaredType = declaredType
    self.isNullable = isNullable
    self.defaultValue = defaultValue
  }
}

public enum SQLiteRowIdentifier: Sendable, Equatable {
  case rowID(Int64)
  case primaryKey([SQLiteValue])
}

public struct SQLiteTableRowUpdate: Sendable, Equatable {
  public let identifier: SQLiteRowIdentifier
  public let updates: [Int: SQLiteValue]

  public init(identifier: SQLiteRowIdentifier, updates: [Int: SQLiteValue]) {
    self.identifier = identifier
    self.updates = updates
  }
}

public struct SQLiteTableRow: Identifiable, Sendable, Equatable {
  public let id: UUID
  public let identifier: SQLiteRowIdentifier?
  public let values: [SQLiteValue]

  public init(
    id: UUID = UUID(),
    identifier: SQLiteRowIdentifier?,
    values: [SQLiteValue]
  ) {
    self.id = id
    self.identifier = identifier
    self.values = values
  }
}

public struct SQLiteTableData: Sendable, Equatable {
  public let tableName: String
  public let columns: [SQLiteColumnInfo]
  public let rows: [SQLiteTableRow]
  public let page: Int
  public let pageSize: Int
  public let hasMore: Bool
  public let canEdit: Bool

  public init(
    tableName: String,
    columns: [SQLiteColumnInfo],
    rows: [SQLiteTableRow],
    page: Int,
    pageSize: Int,
    hasMore: Bool,
    canEdit: Bool
  ) {
    self.tableName = tableName
    self.columns = columns
    self.rows = rows
    self.page = page
    self.pageSize = pageSize
    self.hasMore = hasMore
    self.canEdit = canEdit
  }
}

public enum SQLiteValue: Sendable, Equatable {
  case null
  case integer(Int64)
  case real(Double)
  case text(String)
  case blob(Data)

  public var displayString: String {
    switch self {
    case .null:
      return "NULL"
    case .integer(let value):
      return String(value)
    case .real(let value):
      return String(value)
    case .text(let value):
      return value
    case .blob(let data):
      return "BLOB (\(data.count) bytes)"
    }
  }

  public var copyString: String {
    switch self {
    case .null:
      return "NULL"
    case .integer(let value):
      return String(value)
    case .real(let value):
      return String(value)
    case .text(let value):
      return value
    case .blob(let data):
      return data.base64EncodedString()
    }
  }

  fileprivate var estimatedByteCount: Int {
    switch self {
    case .null:
      return 4
    case .integer(let value):
      return String(value).utf8.count
    case .real(let value):
      return String(value).utf8.count
    case .text(let value):
      return value.utf8.count
    case .blob(let data):
      return data.count
    }
  }
}

public struct SQLiteQueryRow: Identifiable, Sendable, Equatable {
  public let id: UUID
  public let values: [SQLiteValue]

  public init(id: UUID = UUID(), values: [SQLiteValue]) {
    self.id = id
    self.values = values
  }
}

public struct SQLiteQueryResult: Sendable, Equatable {
  public let columns: [String]
  public let rows: [SQLiteQueryRow]
  public let isTruncated: Bool
  public let displayedByteCount: Int
  public let elapsedMilliseconds: Int

  public init(
    columns: [String],
    rows: [SQLiteQueryRow],
    isTruncated: Bool,
    displayedByteCount: Int,
    elapsedMilliseconds: Int
  ) {
    self.columns = columns
    self.rows = rows
    self.isTruncated = isTruncated
    self.displayedByteCount = displayedByteCount
    self.elapsedMilliseconds = elapsedMilliseconds
  }

  public var rowCount: Int { rows.count }
}

public struct SQLiteMutationResult: Sendable, Equatable {
  public let changes: Int
  public let lastInsertedRowID: Int64

  public init(changes: Int, lastInsertedRowID: Int64) {
    self.changes = changes
    self.lastInsertedRowID = lastInsertedRowID
  }
}

public enum SQLiteExecutionResult: Sendable, Equatable {
  case query(SQLiteQueryResult)
  case mutation(SQLiteMutationResult)
}

public struct SQLiteInspectorLimits: Sendable, Equatable {
  public let maximumRows: Int
  public let maximumDisplayedBytes: Int

  public init(maximumRows: Int = 1_000, maximumDisplayedBytes: Int = 10 * 1024 * 1024) {
    self.maximumRows = maximumRows
    self.maximumDisplayedBytes = maximumDisplayedBytes
  }

  public static let `default` = Self()
}

public enum SQLiteInspectorError: Error, LocalizedError, Equatable, Sendable {
  case emptySQL
  case statementMustBeReadOnly
  case readOnlyDatabase
  case unsupportedStatement(String)
  case multipleStatements
  case destinationExists
  case originalDatabaseWriteBlocked
  case directEditOfInternalDatabaseBlocked
  case tableCannotBeEdited
  case tableRowNotFound
  case invalidTableChange
  case invalidSchemaChange(String)
  case automaticIndexCannotBeDeleted

  public var errorDescription: String? {
    switch self {
    case .emptySQL:
      return "Enter a SQL statement."
    case .statementMustBeReadOnly:
      return "Read-only mode only allows read-only SQL statements."
    case .readOnlyDatabase:
      return "Write SQL is only available in an editable mode."
    case .unsupportedStatement(let statement):
      return "This SQLite statement is not supported: \(statement)."
    case .multipleStatements:
      return "Run one SQL statement at a time."
    case .destinationExists:
      return "The destination file already exists. Choose another path."
    case .originalDatabaseWriteBlocked:
      return "The Biu internal database can only be saved as a separate copy."
    case .directEditOfInternalDatabaseBlocked:
      return "The Biu internal database can only be opened read-only or as an edit copy."
    case .tableCannotBeEdited:
      return "This table does not have a stable row identifier and cannot be edited safely."
    case .tableRowNotFound:
      return "The row no longer exists or was changed by another process. Reload the table first."
    case .invalidTableChange:
      return "The table change is invalid. Reload the table and try again."
    case .invalidSchemaChange(let reason):
      return "The schema change is invalid: \(reason)."
    case .automaticIndexCannotBeDeleted:
      return "SQLite-managed indexes cannot be deleted directly."
    }
  }
}

public final class SQLiteInspectorSession: @unchecked Sendable {
  public let databaseInfo: SQLiteDatabaseInfo
  private let database: DatabaseQueue
  private let rollbackSource: DatabaseQueue?
  private let limits: SQLiteInspectorLimits
  private let stagingDirectoryURL: URL?

  fileprivate init(
    database: DatabaseQueue,
    rollbackSource: DatabaseQueue?,
    databaseInfo: SQLiteDatabaseInfo,
    limits: SQLiteInspectorLimits,
    stagingDirectoryURL: URL? = nil
  ) {
    self.database = database
    self.rollbackSource = rollbackSource
    self.databaseInfo = databaseInfo
    self.limits = limits
    self.stagingDirectoryURL = stagingDirectoryURL
  }

  deinit {
    try? database.close()
    try? rollbackSource?.close()
    if let stagingDirectoryURL {
      try? FileManager.default.removeItem(at: stagingDirectoryURL)
    }
  }

  public func schemaObjects() throws -> [SQLiteSchemaObject] {
    try database.read { db in
      let rows = try Row.fetchAll(
        db,
        sql: """
          SELECT type, name, sql
          FROM sqlite_schema
          WHERE name NOT LIKE 'sqlite_%'
            AND type IN ('table', 'view', 'index', 'trigger')
          ORDER BY CASE type
            WHEN 'table' THEN 0
            WHEN 'view' THEN 1
            WHEN 'index' THEN 2
            WHEN 'trigger' THEN 3
            ELSE 4
          END, name COLLATE NOCASE
          """)

      return rows.compactMap { row in
        guard let typeString: String = row["type"],
          let kind = SQLiteSchemaKind(rawValue: typeString),
          let name: String = row["name"]
        else {
          return nil
        }
        return SQLiteSchemaObject(kind: kind, name: name, sql: row["sql"])
      }
    }
  }

  public func columns(for object: SQLiteSchemaObject) throws -> [SQLiteColumnInfo] {
    guard object.kind == .table || object.kind == .view else { return [] }
    let identifier = Self.quoteIdentifier(object.name)
    return try database.read { db in
      try Row.fetchAll(db, sql: "PRAGMA table_info(\"\(identifier)\")").compactMap { row in
        guard let id: Int = row["cid"], let name: String = row["name"] else { return nil }
        return SQLiteColumnInfo(
          id: id,
          name: name,
          declaredType: (row["type"] as String?) ?? "",
          isNullable: ((row["notnull"] as Int?) ?? 0) == 0,
          defaultValueSQL: row["dflt_value"],
          primaryKeyPosition: (row["pk"] as Int?) ?? 0)
      }
    }
  }

  public func indexes(for object: SQLiteSchemaObject) throws -> [SQLiteIndexInfo] {
    guard object.kind == .table else { return [] }
    let identifier = Self.quoteIdentifier(object.name)
    return try database.read { db in
      let indexRows = try Row.fetchAll(db, sql: "PRAGMA index_list(\"\(identifier)\")")
      return try indexRows.compactMap { row -> SQLiteIndexInfo? in
        guard let name: String = row["name"] else { return nil }
        let indexIdentifier = Self.quoteIdentifier(name)
        let columns = try Row.fetchAll(
          db,
          sql: "PRAGMA index_info(\"\(indexIdentifier)\")"
        ).compactMap { indexRow in
          indexRow["name"] as String?
        }
        let sql: String? = try String.fetchOne(
          db,
          sql: "SELECT sql FROM sqlite_schema WHERE type = 'index' AND name = ?",
          arguments: [name])
        return SQLiteIndexInfo(
          name: name,
          isUnique: ((row["unique"] as Int?) ?? 0) != 0,
          origin: row["origin"],
          columns: columns,
          sql: sql)
      }
    }
  }

  public func triggers(for object: SQLiteSchemaObject) throws -> [SQLiteSchemaObject] {
    guard object.kind == .table else { return [] }
    return try database.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT type, name, sql
          FROM sqlite_schema
          WHERE type = 'trigger' AND tbl_name = ?
          ORDER BY name COLLATE NOCASE
          """,
        arguments: [object.name]
      ).compactMap { row in
        guard let typeString: String = row["type"],
          let kind = SQLiteSchemaKind(rawValue: typeString),
          let name: String = row["name"]
        else {
          return nil
        }
        return SQLiteSchemaObject(kind: kind, name: name, sql: row["sql"])
      }
    }
  }

  public func rowCount(for object: SQLiteSchemaObject) throws -> Int64 {
    guard object.kind == .table || object.kind == .view else { return 0 }
    let identifier = Self.quoteIdentifier(object.name)
    return try database.read { db in
      try Int64.fetchOne(db, sql: "SELECT COUNT(*) FROM \"\(identifier)\"") ?? 0
    }
  }

  public func addColumn(tableName: String, draft: SQLiteColumnDraft) throws -> SQLiteMutationResult
  {
    guard databaseInfo.mode == .editableCopy || databaseInfo.mode == .directEdit else {
      throw SQLiteInspectorError.readOnlyDatabase
    }
    let name = try Self.validIdentifier(draft.name, label: "column name")
    let type = try Self.validColumnType(draft.declaredType)
    var definition = "\"\(Self.quoteIdentifier(name))\" \(type)"
    if !draft.isNullable {
      definition += " NOT NULL"
    }
    if let defaultValue = draft.defaultValue {
      definition += " DEFAULT \(Self.sqlLiteral(defaultValue))"
    }
    let table = try Self.validIdentifier(tableName, label: "table name")
    let sql =
      "ALTER TABLE \"\(Self.quoteIdentifier(table))\" ADD COLUMN \(definition)"
    return try executeMutation(sql)
  }

  public func dropColumn(tableName: String, columnName: String) throws -> SQLiteMutationResult {
    guard databaseInfo.mode == .editableCopy || databaseInfo.mode == .directEdit else {
      throw SQLiteInspectorError.readOnlyDatabase
    }
    let table = try Self.validIdentifier(tableName, label: "table name")
    let column = try Self.validIdentifier(columnName, label: "column name")
    let sql =
      "ALTER TABLE \"\(Self.quoteIdentifier(table))\" DROP COLUMN \"\(Self.quoteIdentifier(column))\""
    return try executeMutation(sql)
  }

  public func createIndex(
    tableName: String,
    indexName: String,
    columns: [String],
    isUnique: Bool
  ) throws -> SQLiteMutationResult {
    guard databaseInfo.mode == .editableCopy || databaseInfo.mode == .directEdit else {
      throw SQLiteInspectorError.readOnlyDatabase
    }
    let table = try Self.validIdentifier(tableName, label: "table name")
    let index = try Self.validIdentifier(indexName, label: "index name")
    guard !columns.isEmpty else {
      throw SQLiteInspectorError.invalidSchemaChange("choose at least one column")
    }
    let quotedColumns = try columns.map { columnName -> String in
      let column = try Self.validIdentifier(columnName, label: "column name")
      return "\"\(Self.quoteIdentifier(column))\""
    }.joined(separator: ", ")
    let unique = isUnique ? "UNIQUE " : ""
    let sql: String =
      "CREATE \(unique)INDEX \"\(Self.quoteIdentifier(index))\" ON \"\(Self.quoteIdentifier(table))\" (\(quotedColumns))"
    return try executeMutation(sql)
  }

  public func dropIndex(_ index: SQLiteIndexInfo) throws -> SQLiteMutationResult {
    guard databaseInfo.mode == .editableCopy || databaseInfo.mode == .directEdit else {
      throw SQLiteInspectorError.readOnlyDatabase
    }
    guard index.origin == "c" || index.origin == nil else {
      throw SQLiteInspectorError.automaticIndexCannotBeDeleted
    }
    let name = try Self.validIdentifier(index.name, label: "index name")
    return try executeMutation("DROP INDEX \"\(Self.quoteIdentifier(name))\"")
  }

  public func execute(_ sql: String) throws -> SQLiteExecutionResult {
    let statementSQL = try Self.validateSQLText(sql)

    let isReadonly = try isReadOnlyStatement(statementSQL)

    if isReadonly {
      return .query(try executeReadOnly(statementSQL))
    }

    guard databaseInfo.mode == .editableCopy || databaseInfo.mode == .directEdit else {
      throw SQLiteInspectorError.readOnlyDatabase
    }
    return .mutation(try executeMutation(statementSQL))
  }

  public func tableData(
    for object: SQLiteSchemaObject,
    page: Int = 0,
    pageSize requestedPageSize: Int = 100
  ) throws -> SQLiteTableData {
    guard object.kind == .table || object.kind == .view else {
      throw SQLiteInspectorError.tableCannotBeEdited
    }
    guard page >= 0 else { throw SQLiteInspectorError.invalidTableChange }

    let pageSize = min(max(requestedPageSize, 1), min(limits.maximumRows, 500))
    let tableColumns = try columns(for: object)
    let primaryKeyColumns =
      tableColumns
      .filter { $0.primaryKeyPosition > 0 }
      .sorted { $0.primaryKeyPosition < $1.primaryKeyPosition }
    let primaryKeyIndices = primaryKeyColumns.compactMap { column in
      tableColumns.firstIndex(where: { $0.id == column.id })
    }

    return try database.read { db in
      let tableSQL: String? = try String.fetchOne(
        db,
        sql: "SELECT sql FROM sqlite_schema WHERE type = ? AND name = ?",
        arguments: [object.kind == .table ? "table" : "view", object.name])
      let supportsRowID =
        object.kind == .table
        && !(tableSQL?.localizedCaseInsensitiveContains("WITHOUT ROWID") ?? false)
        && !(tableSQL?.localizedCaseInsensitiveContains("CREATE VIRTUAL TABLE") ?? false)
      let includesRowID = object.kind == .table && primaryKeyIndices.isEmpty && supportsRowID
      let selectList = includesRowID ? "rowid AS \"__biu_rowid\", *" : "*"
      let orderBy: String
      if includesRowID {
        orderBy = " ORDER BY rowid"
      } else if !primaryKeyColumns.isEmpty {
        orderBy =
          " ORDER BY "
          + primaryKeyColumns
          .map { "\"\(Self.quoteIdentifier($0.name))\"" }
          .joined(separator: ", ")
      } else {
        orderBy = ""
      }
      let offset = page * pageSize
      let fetchedRows = try Row.fetchAll(
        db,
        sql:
          "SELECT \(selectList) FROM \"\(Self.quoteIdentifier(object.name))\"\(orderBy) LIMIT ? OFFSET ?",
        arguments: [pageSize + 1, offset])

      let tableRows = fetchedRows.prefix(pageSize).map { row -> SQLiteTableRow in
        var databaseValues = Array(row.databaseValues)
        let rowID = includesRowID ? Int64.fromDatabaseValue(databaseValues.removeFirst()) : nil
        let values = databaseValues.map(Self.makeValue)
        let identifier: SQLiteRowIdentifier?
        if let rowID {
          identifier = .rowID(rowID)
        } else if !primaryKeyIndices.isEmpty,
          primaryKeyIndices.allSatisfy({ $0 < values.count })
        {
          identifier = .primaryKey(primaryKeyIndices.map { values[$0] })
        } else {
          identifier = nil
        }
        return SQLiteTableRow(identifier: identifier, values: values)
      }

      return SQLiteTableData(
        tableName: object.name,
        columns: tableColumns,
        rows: tableRows,
        page: page,
        pageSize: pageSize,
        hasMore: fetchedRows.count > pageSize,
        canEdit: databaseInfo.mode != .readOnly
          && object.kind == .table
          && (includesRowID || !primaryKeyIndices.isEmpty)
          && tableRows.allSatisfy { $0.identifier != nil })
    }
  }

  public func updateTableRow(
    tableName: String,
    columns: [SQLiteColumnInfo],
    identifier: SQLiteRowIdentifier,
    updates: [Int: SQLiteValue]
  ) throws -> SQLiteMutationResult {
    try updateTableRows(
      tableName: tableName,
      columns: columns,
      changes: [SQLiteTableRowUpdate(identifier: identifier, updates: updates)])
  }

  public func updateTableRows(
    tableName: String,
    columns: [SQLiteColumnInfo],
    changes: [SQLiteTableRowUpdate]
  ) throws -> SQLiteMutationResult {
    guard databaseInfo.mode == .editableCopy || databaseInfo.mode == .directEdit else {
      throw SQLiteInspectorError.readOnlyDatabase
    }

    let tableExists = try database.read { db in
      try Int.fetchOne(
        db,
        sql: "SELECT COUNT(*) FROM sqlite_schema WHERE type = 'table' AND name = ?",
        arguments: [tableName]) == 1
    }
    guard tableExists else { throw SQLiteInspectorError.tableCannotBeEdited }

    let primaryKeyColumns =
      columns
      .filter { $0.primaryKeyPosition > 0 }
      .sorted { $0.primaryKeyPosition < $1.primaryKeyPosition }
    guard !changes.isEmpty else { throw SQLiteInspectorError.invalidTableChange }

    let statements = try changes.map { change in
      try Self.tableUpdateStatement(
        tableName: tableName,
        columns: columns,
        primaryKeyColumns: primaryKeyColumns,
        change: change)
    }

    return try database.writeWithoutTransaction { db in
      var result = SQLiteMutationResult(changes: 0, lastInsertedRowID: db.lastInsertedRowID)
      try db.inTransaction {
        for (sql, values) in statements {
          let statement = try db.makeStatement(sql: sql)
          try SQLStatementPolicy.validateMutation(statement: statement, sql: sql)
          let arguments = StatementArguments(values.map(Self.databaseValueConvertible))
          try statement.execute(arguments: arguments)
          guard db.changesCount > 0 else {
            throw SQLiteInspectorError.tableRowNotFound
          }
          result = SQLiteMutationResult(
            changes: result.changes + db.changesCount,
            lastInsertedRowID: db.lastInsertedRowID)
        }
        return .commit
      }
      return result
    }
  }

  public func isReadOnlyStatement(_ sql: String) throws -> Bool {
    let statementSQL = try Self.validateSQLText(sql)
    return try database.read { db in
      try db.makeStatement(sql: statementSQL).isReadonly
    }
  }

  public func executeReadOnly(_ sql: String) throws -> SQLiteQueryResult {
    let statementSQL = try Self.validateSQLText(sql)
    let started = ContinuousClock.now

    let result = try database.read { db in
      let statement = try db.makeStatement(sql: statementSQL)
      try SQLStatementPolicy.validateReadOnly(statement: statement, sql: statementSQL)
      let columns = statement.columnNames
      let cursor = try Row.fetchCursor(statement)
      var rows: [SQLiteQueryRow] = []
      rows.reserveCapacity(min(limits.maximumRows, 64))
      var displayedByteCount = 0
      var truncated = false

      while let row = try cursor.next() {
        let values = Array(row.databaseValues).map(Self.makeValue)
        let rowByteCount = values.reduce(0) { $0 + $1.estimatedByteCount }
        if rows.count >= limits.maximumRows
          || (displayedByteCount + rowByteCount > limits.maximumDisplayedBytes && !rows.isEmpty)
        {
          truncated = true
          break
        }
        rows.append(SQLiteQueryRow(values: values))
        displayedByteCount += rowByteCount
      }

      return SQLiteQueryResult(
        columns: columns,
        rows: rows,
        isTruncated: truncated,
        displayedByteCount: displayedByteCount,
        elapsedMilliseconds: 0)
    }

    let elapsed = started.duration(to: .now)
    return SQLiteQueryResult(
      columns: result.columns,
      rows: result.rows,
      isTruncated: result.isTruncated,
      displayedByteCount: result.displayedByteCount,
      elapsedMilliseconds: max(
        0,
        Int(
          elapsed.components.seconds * 1_000
            + elapsed.components.attoseconds / 1_000_000_000_000_000)))
  }

  public func rollbackChanges() throws {
    guard databaseInfo.mode == .editableCopy else {
      throw SQLiteInspectorError.readOnlyDatabase
    }
    guard let rollbackSource else { return }

    try database.erase()
    try rollbackSource.backup(to: database)
  }

  public func saveCopy(to destinationURL: URL) throws {
    if databaseInfo.isBiuInternalDatabase
      && destinationURL.standardizedFileURL == databaseInfo.sourceURL.standardizedFileURL
    {
      throw SQLiteInspectorError.originalDatabaseWriteBlocked
    }
    let fileManager = FileManager.default
    guard !fileManager.fileExists(atPath: destinationURL.path) else {
      throw SQLiteInspectorError.destinationExists
    }
    try fileManager.createDirectory(
      at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)

    let temporaryURL = destinationURL.deletingLastPathComponent()
      .appendingPathComponent(".biu-sqlite-\(UUID().uuidString).sqlite")
    defer {
      try? fileManager.removeItem(at: temporaryURL)
    }

    let destination = try DatabaseQueue(path: temporaryURL.path)
    try database.backup(to: destination)
    try destination.close()
    try fileManager.moveItem(at: temporaryURL, to: destinationURL)
  }

  public func interrupt() {
    database.interrupt()
  }

  private func executeMutation(_ sql: String) throws -> SQLiteMutationResult {
    try executeMutation(sql, values: [])
  }

  private func executeMutation(_ sql: String, values: [SQLiteValue]) throws -> SQLiteMutationResult
  {
    try database.writeWithoutTransaction { db in
      try SQLStatementPolicy.validateMutation(sql: sql)
      var result = SQLiteMutationResult(changes: 0, lastInsertedRowID: db.lastInsertedRowID)
      try db.inTransaction {
        let statement = try db.makeStatement(sql: sql)
        try SQLStatementPolicy.validateMutation(statement: statement, sql: sql)
        let arguments = StatementArguments(values.map(Self.databaseValueConvertible))
        try statement.execute(arguments: arguments)
        result = SQLiteMutationResult(
          changes: db.changesCount, lastInsertedRowID: db.lastInsertedRowID)
        return .commit
      }
      return result
    }
  }

  private static func tableUpdateStatement(
    tableName: String,
    columns: [SQLiteColumnInfo],
    primaryKeyColumns: [SQLiteColumnInfo],
    change: SQLiteTableRowUpdate
  ) throws -> (sql: String, values: [SQLiteValue]) {
    let updates = change.updates
    guard !updates.isEmpty,
      updates.keys.allSatisfy({ $0 >= 0 && $0 < columns.count })
    else {
      throw SQLiteInspectorError.invalidTableChange
    }

    let sortedIndices = updates.keys.sorted()
    let assignments =
      sortedIndices
      .map { "\"\(Self.quoteIdentifier(columns[$0].name))\" = ?" }
      .joined(separator: ", ")
    var values = sortedIndices.compactMap { updates[$0] }
    let whereSQL: String
    switch change.identifier {
    case .rowID(let rowID):
      whereSQL = "rowid = ?"
      values.append(.integer(rowID))
    case .primaryKey(let keyValues):
      guard keyValues.count == primaryKeyColumns.count, !primaryKeyColumns.isEmpty else {
        throw SQLiteInspectorError.invalidTableChange
      }
      whereSQL =
        primaryKeyColumns
        .map { "\"\(Self.quoteIdentifier($0.name))\" IS ?" }
        .joined(separator: " AND ")
      values.append(contentsOf: keyValues)
    }

    return (
      "UPDATE \"\(Self.quoteIdentifier(tableName))\" SET \(assignments) WHERE \(whereSQL)",
      values
    )
  }

  private static func validateSQLText(_ sql: String) throws -> String {
    let trimmed = sql.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw SQLiteInspectorError.emptySQL }
    return trimmed
  }

  private static func validIdentifier(_ identifier: String, label: String) throws -> String {
    let value = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty, !value.contains("\0") else {
      throw SQLiteInspectorError.invalidSchemaChange("enter a valid \(label)")
    }
    return value
  }

  private static func validColumnType(_ declaredType: String) throws -> String {
    let type = declaredType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    let allowed = ["INTEGER", "REAL", "TEXT", "BLOB", "NUMERIC"]
    guard allowed.contains(type) else {
      throw SQLiteInspectorError.invalidSchemaChange("choose a supported SQLite column type")
    }
    return type
  }

  private static func sqlLiteral(_ value: SQLiteValue) -> String {
    switch value {
    case .null:
      return "NULL"
    case .integer(let value):
      return String(value)
    case .real(let value):
      return String(value)
    case .text(let value):
      return "'\(value.replacingOccurrences(of: "'", with: "''"))'"
    case .blob(let value):
      return "X'\(value.map { String(format: "%02x", $0) }.joined())'"
    }
  }

  private static func makeValue(_ value: DatabaseValue) -> SQLiteValue {
    switch value.storage {
    case .null:
      return .null
    case .int64(let value):
      return .integer(value)
    case .double(let value):
      return .real(value)
    case .string(let value):
      return .text(value)
    case .blob(let value):
      return .blob(value)
    }
  }

  private static func databaseValueConvertible(
    _ value: SQLiteValue
  ) -> (any DatabaseValueConvertible)? {
    switch value {
    case .null:
      return nil
    case .integer(let value):
      return value
    case .real(let value):
      return value
    case .text(let value):
      return value
    case .blob(let value):
      return value
    }
  }

  private static func quoteIdentifier(_ identifier: String) -> String {
    identifier.replacingOccurrences(of: "\"", with: "\"\"")
  }
}

public enum SQLiteInspectorService {
  public static func openReadOnly(
    at url: URL,
    limits: SQLiteInspectorLimits = .default
  ) throws -> SQLiteInspectorSession {
    let source = try openReadableSource(at: url)
    return try makeSession(
      database: source.database,
      rollbackSource: nil,
      sourceURL: url,
      mode: .readOnly,
      sourceHasWAL: nil,
      limits: limits,
      stagingDirectoryURL: source.stagingDirectoryURL)
  }

  public static func openDirectEdit(
    at url: URL,
    limits: SQLiteInspectorLimits = .default
  ) throws -> SQLiteInspectorSession {
    guard canDirectEdit(at: url) else {
      throw SQLiteInspectorError.directEditOfInternalDatabaseBlocked
    }
    let database = try DatabaseQueue(path: url.path)
    return try makeSession(
      database: database,
      rollbackSource: nil,
      sourceURL: url,
      mode: .directEdit,
      sourceHasWAL: nil,
      limits: limits)
  }

  public static func canDirectEdit(at url: URL) -> Bool {
    !isBiuInternalDatabase(url)
  }

  public static func openEditableCopy(
    at url: URL,
    limits: SQLiteInspectorLimits = .default
  ) throws -> SQLiteInspectorSession {
    let source = try openReadableSource(at: url)
    do {
      let sourceHasWAL = try source.database.read { db in
        let journalMode: String = try String.fetchOne(db, sql: "PRAGMA journal_mode") ?? ""
        return journalMode.caseInsensitiveCompare("wal") == .orderedSame
      }
      let database = try DatabaseQueue.temporaryCopy(fromPath: source.path)
      let rollbackSource = try DatabaseQueue.inMemoryCopy(fromPath: source.path)
      try source.database.close()
      removeStagingDirectory(source.stagingDirectoryURL)
      return try makeSession(
        database: database,
        rollbackSource: rollbackSource,
        sourceURL: url,
        mode: .editableCopy,
        sourceHasWAL: sourceHasWAL,
        limits: limits)
    } catch {
      try? source.database.close()
      removeStagingDirectory(source.stagingDirectoryURL)
      throw error
    }
  }

  private static func makeSession(
    database: DatabaseQueue,
    rollbackSource: DatabaseQueue?,
    sourceURL: URL,
    mode: SQLiteOpenMode,
    sourceHasWAL: Bool?,
    limits: SQLiteInspectorLimits,
    stagingDirectoryURL: URL? = nil
  ) throws -> SQLiteInspectorSession {
    do {
      let hasWAL =
        try sourceHasWAL
        ?? database.read { db in
          let journalMode: String = try String.fetchOne(db, sql: "PRAGMA journal_mode") ?? ""
          return journalMode.caseInsensitiveCompare("wal") == .orderedSame
        }
      let tableCount = try database.read { db in
        try Int.fetchOne(
          db,
          sql:
            "SELECT COUNT(*) FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
          ?? 0
      }
      let pragmaInfo = try database.read { db in
        (
          journalMode: try String.fetchOne(db, sql: "PRAGMA journal_mode") ?? "",
          encoding: try String.fetchOne(db, sql: "PRAGMA encoding") ?? "",
          pageSize: try Int.fetchOne(db, sql: "PRAGMA page_size") ?? 0,
          pageCount: try Int.fetchOne(db, sql: "PRAGMA page_count") ?? 0,
          freelistCount: try Int.fetchOne(db, sql: "PRAGMA freelist_count") ?? 0,
          userVersion: try Int.fetchOne(db, sql: "PRAGMA user_version") ?? 0
        )
      }
      let fileSize =
        try FileManager.default.attributesOfItem(atPath: sourceURL.path)[.size] as? Int64
      let info = SQLiteDatabaseInfo(
        sourceURL: sourceURL,
        mode: mode,
        isBiuInternalDatabase: Self.isBiuInternalDatabase(sourceURL),
        hasWAL: hasWAL,
        tableCount: tableCount,
        fileSize: fileSize,
        journalMode: pragmaInfo.journalMode,
        encoding: pragmaInfo.encoding,
        pageSize: pragmaInfo.pageSize,
        pageCount: pragmaInfo.pageCount,
        freelistCount: pragmaInfo.freelistCount,
        userVersion: pragmaInfo.userVersion)
      return SQLiteInspectorSession(
        database: database,
        rollbackSource: rollbackSource,
        databaseInfo: info,
        limits: limits,
        stagingDirectoryURL: stagingDirectoryURL)
    } catch {
      try? database.close()
      try? rollbackSource?.close()
      removeStagingDirectory(stagingDirectoryURL)
      throw error
    }
  }

  private struct ReadableSource {
    let database: DatabaseQueue
    let path: String
    let stagingDirectoryURL: URL?
  }

  private static func openReadableSource(at url: URL) throws -> ReadableSource {
    var configuration = Configuration()
    configuration.readonly = true
    do {
      return ReadableSource(
        database: try DatabaseQueue(path: url.path, configuration: configuration),
        path: url.path,
        stagingDirectoryURL: nil)
    } catch let error as DatabaseError
      where error.resultCode.primaryResultCode == .SQLITE_CANTOPEN
    {
      let staged = try stageDatabase(at: url)
      do {
        return ReadableSource(
          database: try DatabaseQueue(path: staged.databaseURL.path, configuration: configuration),
          path: staged.databaseURL.path,
          stagingDirectoryURL: staged.directoryURL)
      } catch {
        removeStagingDirectory(staged.directoryURL)
        throw error
      }
    }
  }

  private struct StagedDatabase {
    let databaseURL: URL
    let directoryURL: URL
  }

  private static func stageDatabase(at url: URL) throws -> StagedDatabase {
    let fileManager = FileManager.default
    let directoryURL = fileManager.temporaryDirectory
      .appendingPathComponent("biu-sqlite-source-\(UUID().uuidString)", isDirectory: true)
    do {
      try fileManager.createDirectory(
        at: directoryURL, withIntermediateDirectories: true)
      let databaseURL = directoryURL.appendingPathComponent(url.lastPathComponent)
      try fileManager.copyItem(at: url, to: databaseURL)

      for suffix in ["-wal", "-shm"] {
        let sidecarURL = URL(fileURLWithPath: url.path + suffix)
        guard fileManager.fileExists(atPath: sidecarURL.path) else { continue }
        try fileManager.copyItem(
          at: sidecarURL,
          to: URL(fileURLWithPath: databaseURL.path + suffix))
      }
      return StagedDatabase(databaseURL: databaseURL, directoryURL: directoryURL)
    } catch {
      removeStagingDirectory(directoryURL)
      throw error
    }
  }

  private static func removeStagingDirectory(_ url: URL?) {
    guard let url else { return }
    try? FileManager.default.removeItem(at: url)
  }

  private static func isBiuInternalDatabase(_ url: URL) -> Bool {
    let normalizedURL = url.standardizedFileURL
    guard normalizedURL.lastPathComponent == "local.sqlite" else { return false }
    let biuDirectory = normalizedURL.deletingLastPathComponent()
    guard biuDirectory.lastPathComponent == ".biu" else { return false }

    let workspaceManifest = biuDirectory.deletingLastPathComponent()
      .appendingPathComponent("workspace.toml")
    return FileManager.default.fileExists(atPath: workspaceManifest.path)
  }
}

private enum SQLStatementPolicy {
  static func validateReadOnly(statement: Statement, sql: String) throws {
    guard statement.columnCount > 0 else {
      throw SQLiteInspectorError.statementMustBeReadOnly
    }
    guard statement.isReadonly else {
      throw SQLiteInspectorError.statementMustBeReadOnly
    }
    let tokens = SQLTokenScanner.tokens(in: sql)
    if tokens.contains("LOAD_EXTENSION") || tokens.contains("ATTACH") || tokens.contains("DETACH") {
      throw SQLiteInspectorError.unsupportedStatement("external database or extension access")
    }
    if tokens.first == "PRAGMA" && !isAllowedReadOnlyPragma(tokens) {
      throw SQLiteInspectorError.unsupportedStatement("this PRAGMA")
    }
  }

  static func validateMutation(statement: Statement, sql: String) throws {
    guard !statement.isReadonly else {
      throw SQLiteInspectorError.unsupportedStatement("read-only SQL in edit mode")
    }
    try validateMutation(sql: sql)
  }

  static func validateMutation(sql: String) throws {
    let tokens = SQLTokenScanner.tokens(in: sql)
    let blocked: Set<String> = [
      "ATTACH", "DETACH", "LOAD_EXTENSION", "VACUUM", "BEGIN", "COMMIT", "ROLLBACK",
      "SAVEPOINT", "RELEASE", "PRAGMA",
    ]
    if let token = tokens.first(where: blocked.contains) {
      throw SQLiteInspectorError.unsupportedStatement(token)
    }
  }

  private static func isAllowedReadOnlyPragma(_ tokens: [String]) -> Bool {
    guard tokens.count >= 2 else { return false }
    let allowed: Set<String> = [
      "TABLE_INFO", "TABLE_XINFO", "INDEX_LIST", "INDEX_INFO", "INDEX_XINFO",
      "FOREIGN_KEY_LIST", "SCHEMA_VERSION", "USER_VERSION", "PAGE_COUNT", "FREELIST_COUNT",
      "INTEGRITY_CHECK", "QUICK_CHECK",
    ]
    return allowed.contains(tokens[1])
  }
}

private enum SQLTokenScanner {
  static func tokens(in sql: String) -> [String] {
    let characters = Array(sql.utf8)
    var tokens: [String] = []
    var index = 0

    while index < characters.count {
      let byte = characters[index]
      if byte == 45, index + 1 < characters.count, characters[index + 1] == 45 {
        index += 2
        while index < characters.count && characters[index] != 10 { index += 1 }
        continue
      }
      if byte == 47, index + 1 < characters.count, characters[index + 1] == 42 {
        index += 2
        while index + 1 < characters.count {
          if characters[index] == 42 && characters[index + 1] == 47 {
            index += 2
            break
          }
          index += 1
        }
        continue
      }
      if byte == 39 || byte == 34 || byte == 96 {
        let quote = byte
        index += 1
        while index < characters.count {
          if characters[index] == quote {
            if index + 1 < characters.count && characters[index + 1] == quote {
              index += 2
            } else {
              index += 1
              break
            }
          } else {
            index += 1
          }
        }
        continue
      }
      if byte == 91 {
        index += 1
        while index < characters.count && characters[index] != 93 { index += 1 }
        if index < characters.count { index += 1 }
        continue
      }
      if isWordByte(byte) {
        let start = index
        index += 1
        while index < characters.count && isWordByte(characters[index]) { index += 1 }
        tokens.append(String(decoding: characters[start..<index], as: UTF8.self).uppercased())
      } else {
        index += 1
      }
    }
    return tokens
  }

  private static func isWordByte(_ byte: UInt8) -> Bool {
    (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57)
      || byte == 95
  }
}

public enum SQLiteResultExporter {
  public static func csv(_ result: SQLiteQueryResult) -> String {
    let rows = [result.columns] + result.rows.map(\.values).map { $0.map(Self.csvValue) }
    return rows.map { $0.map(Self.csvField).joined(separator: ",") }.joined(separator: "\n") + "\n"
  }

  public static func json(_ result: SQLiteQueryResult) throws -> Data {
    let columns = uniqueColumnNames(result.columns)
    let values = result.rows.map { row in
      Dictionary(uniqueKeysWithValues: zip(columns, row.values.map(Self.jsonValue)))
    }
    return try JSONEncoder.prettySorted.encode(values)
  }

  private static func csvValue(_ value: SQLiteValue) -> String {
    switch value {
    case .blob(let data):
      return data.base64EncodedString()
    default:
      return value.copyString
    }
  }

  private static func csvField(_ value: String) -> String {
    guard
      value.contains(",") || value.contains("\n") || value.contains("\r") || value.contains("\"")
    else { return value }
    return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
  }

  private static func jsonValue(_ value: SQLiteValue) -> JSONValue {
    switch value {
    case .null:
      return .null
    case .integer(let value):
      return .integer(value)
    case .real(let value):
      return value.isFinite ? .real(value) : .text(String(value))
    case .text(let value):
      return .text(value)
    case .blob(let value):
      return .text(value.base64EncodedString())
    }
  }

  private static func uniqueColumnNames(_ columns: [String]) -> [String] {
    var counts: [String: Int] = [:]
    return columns.map { column in
      let base = column.isEmpty ? "column" : column
      let count = (counts[base] ?? 0) + 1
      counts[base] = count
      return count == 1 ? base : "\(base)_\(count)"
    }
  }

  private enum JSONValue: Encodable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)

    func encode(to encoder: Encoder) throws {
      var container = encoder.singleValueContainer()
      switch self {
      case .null:
        try container.encodeNil()
      case .integer(let value):
        try container.encode(value)
      case .real(let value):
        try container.encode(value)
      case .text(let value):
        try container.encode(value)
      }
    }
  }
}

extension JSONEncoder {
  fileprivate static var prettySorted: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return encoder
  }
}
