import AppKit
import BiuCore
import SwiftUI

struct SQLiteLabView: View {
  @SwiftUI.Environment(\.locale) private var locale
  @SwiftUI.Environment(\.dismiss) private var dismiss
  @SwiftUI.Environment(\.dismissWindow) private var dismissWindow
  @SwiftUI.Environment(\.sqliteLabLaunchState) private var sqliteLabLaunchState
  @State private var session: SQLiteInspectorSession?
  @State private var schemaObjects: [SQLiteSchemaObject] = []
  @State private var selectedObjectID: String?
  @State private var selectedColumns: [SQLiteColumnInfo] = []
  @State private var sql = "SELECT name FROM sqlite_schema WHERE type = 'table' ORDER BY name;"
  @State private var result: SQLiteQueryResult?
  @State private var status: DeveloperStatusMessage?
  @State private var isStatusError = false
  @State private var isBusy = false
  @State private var hasUnsavedChanges = false
  @State private var showCloseConfirmation = false
  @State private var showMutationConfirmation = false
  @State private var pendingMutationSQL: String?
  @State private var actionTask: Task<Void, Never>?
  @State private var schemaTask: Task<Void, Never>?
  @State private var securityScopedURLs: [URL] = []
  @State private var pendingSecurityScopedURLs: [URL] = []
  @State private var selectedDetail: SQLiteDetailTab = .query
  @State private var selectedObject: SQLiteSchemaObject?
  @State private var tableData: SQLiteTableData?
  @State private var selectedIndexes: [SQLiteIndexInfo] = []
  @State private var selectedTriggers: [SQLiteSchemaObject] = []
  @State private var selectedRowCount: Int64?
  @State private var selectedColumnID: Int?
  @State private var selectedIndexName: String?
  @State private var editedTableRows: [UUID: SQLiteTableRow] = [:]
  @State private var showAddColumnSheet = false
  @State private var showAddIndexSheet = false
  @State private var showSchemaDeleteConfirmation = false
  @State private var pendingSchemaDeletion: SQLiteSchemaDeletion?
  @State private var windowCloseController = SQLiteWindowCloseController()
  @State private var isWindowClosePending = false
  @State private var databaseLoadGeneration = 0

  private var hasPendingTableChanges: Bool { !editedTableRows.isEmpty }

  var body: some View {
    VStack(spacing: 0) {
      if let session {
        databaseContent(session: session)
      } else {
        SQLiteEmptyState(openAction: openDatabase)
      }

      DeveloperStatusView(message: status, isError: isStatusError)
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }
    .frame(minWidth: 980, minHeight: 620)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color(nsColor: .windowBackgroundColor))
    .background {
      SQLiteWindowCloseInterceptor(
        controller: windowCloseController,
        hasUnsavedChanges: hasUnsavedChanges || hasPendingTableChanges,
        requestClose: requestWindowClose)
    }
    .toolbar {
      ToolbarItem(placement: .navigation) {
        Button(action: openDatabase) {
          Label("Open database", systemImage: "folder")
        }
        .disabled(isBusy || hasUnsavedChanges || hasPendingTableChanges)
      }

      ToolbarItem(placement: .principal) {
        if session != nil {
          SQLiteWorkspacePicker(selection: $selectedDetail, selectedObject: selectedObject)
        } else {
          Text(ToolStrings.sqliteLab)
            .font(.headline)
        }
      }

      if let session {
        ToolbarItemGroup(placement: .primaryAction) {
          if session.databaseInfo.mode != .editableCopy {
            Button {
              toggleReadOnly()
            } label: {
              Label(
                session.databaseInfo.mode == .readOnly ? "Enable editing" : "Lock read-only",
                systemImage: session.databaseInfo.mode == .readOnly ? "lock.open" : "lock")
            }
            .disabled(
              isBusy || hasUnsavedChanges || hasPendingTableChanges
                || (session.databaseInfo.mode == .readOnly
                  && session.databaseInfo.isBiuInternalDatabase)
            )
            .help(
              session.databaseInfo.mode == .readOnly
                ? "Enable editing"
                : "Lock read-only")
          }

          if hasPendingTableChanges {
            Button("Save changes", systemImage: "checkmark", action: { saveTableChanges() })
              .buttonStyle(.borderedProminent)
              .disabled(isBusy)
          }

          Button {
            saveCopy(closeAfterSave: false)
          } label: {
            Label("Save copy", systemImage: "arrow.down.doc")
          }
          .disabled(isBusy || hasPendingTableChanges)

          Menu {
            Button("Export CSV", systemImage: "tablecells") {
              export(.csv)
            }
            .disabled(result == nil)
            Button("Export JSON", systemImage: "curlybraces") {
              export(.json)
            }
            .disabled(result == nil)
          } label: {
            Label("Export", systemImage: "square.and.arrow.up")
          }

          if session.databaseInfo.mode == .editableCopy {
            Button("Rollback", role: .destructive, action: rollbackChanges)
              .disabled(isBusy || !hasUnsavedChanges || hasPendingTableChanges)
          }

          Button("Close database", action: closeRequested)
            .disabled(isBusy)
        }
      }

      if isBusy {
        ToolbarItem(placement: .automatic) {
          HStack(spacing: 6) {
            ProgressView()
              .controlSize(.small)
            Button("Cancel", action: cancelAction)
          }
        }
      }
    }
    .alert("Unsaved database changes", isPresented: $showCloseConfirmation) {
      if hasPendingTableChanges {
        Button("Save table changes") {
          saveTableChanges(
            closeAfterSave: !hasUnsavedChanges,
            closeWindowAfterSave: isWindowClosePending)
        }
      }
      if hasUnsavedChanges {
        Button("Save copy") {
          saveCopy(closeAfterSave: true, closeWindowAfterSave: isWindowClosePending)
        }
        .disabled(hasPendingTableChanges)
      }
      Button("Discard changes", role: .destructive) {
        discardChangesAndClose()
      }
      Button("Cancel", role: .cancel) {
        cancelCloseRequest()
      }
    } message: {
      if session?.databaseInfo.mode == .directEdit {
        Text("Save or discard the pending table changes before closing SQLite Lab?")
      } else if hasPendingTableChanges {
        Text("Save the pending table changes before closing SQLite Lab?")
      } else {
        Text("Save the edited copy before closing SQLite Lab?")
      }
    }
    .alert("Run write SQL?", isPresented: $showMutationConfirmation) {
      Button("Run SQL", role: .destructive) {
        guard let pendingMutationSQL else { return }
        self.pendingMutationSQL = nil
        executeSQL(pendingMutationSQL)
      }
      Button("Cancel", role: .cancel) {
        pendingMutationSQL = nil
      }
    } message: {
      Text(
        session?.databaseInfo.mode == .directEdit
          ? "This will modify the opened database in an atomic transaction."
          : "This will modify the temporary edit copy in an atomic transaction. The affected row count will be shown after execution."
      )
    }
    .alert("Delete schema item?", isPresented: $showSchemaDeleteConfirmation) {
      Button("Delete", role: .destructive) {
        deletePendingSchemaItem()
      }
      Button("Cancel", role: .cancel) {
        pendingSchemaDeletion = nil
      }
    } message: {
      if let pendingSchemaDeletion {
        Text(verbatim: pendingSchemaDeletion.confirmationMessage(locale: locale))
      }
    }
    .sheet(isPresented: $showAddColumnSheet) {
      if let selectedObject {
        SQLiteAddColumnSheet(tableName: selectedObject.name, add: addColumn)
      }
    }
    .sheet(isPresented: $showAddIndexSheet) {
      if let selectedObject {
        SQLiteAddIndexSheet(
          tableName: selectedObject.name,
          columns: selectedColumns,
          add: addIndex)
      }
    }
    .onDisappear {
      actionTask?.cancel()
      schemaTask?.cancel()
      session?.interrupt()
      endSecurityScopedAccess()
      SQLiteWindowCloseCoordinator.shared.clear()
    }
    .task(id: sqliteLabLaunchState?.requestID) {
      guard let sqliteLabLaunchState else { return }
      await Task.yield()
      guard !Task.isCancelled else { return }
      guard !isBusy, !hasUnsavedChanges, !hasPendingTableChanges else {
        showStatus(.localized(ToolStrings.sqlitePendingChangesBeforeOpen), error: true)
        return
      }
      guard let url = sqliteLabLaunchState.takePendingURL() else { return }
      loadDatabase(
        at: url,
        mode: preferredOpenMode(for: url),
        retainSecurityScopedAccess: true)
    }
    .onDrop(of: [.fileURL], isTargeted: nil) { providers in
      handleDrop(providers)
    }
    .onChange(of: selectedDetail) { _, detail in
      guard detail == .tableData, tableData == nil, !isBusy, let selectedObject else { return }
      loadTableData(for: selectedObject, page: 0)
    }
  }

  private func databaseContent(session: SQLiteInspectorSession) -> some View {
    VStack(spacing: 0) {
      HSplitView {
        SQLiteSchemaSidebar(
          info: session.databaseInfo,
          objects: schemaObjects,
          selectedObjectID: selectedObjectID,
          selectObject: selectObject,
          openTableData: { loadTableData(for: $0, page: 0) }
        )
        .frame(minWidth: 220, idealWidth: 270, maxWidth: 360)

        VStack(spacing: 0) {
          if selectedDetail == .query {
            VSplitView {
              SQLiteQueryEditor(
                sql: $sql,
                isBusy: isBusy,
                run: runSQL,
                clear: clearSQL,
                cancel: cancelAction
              )
              .frame(minHeight: 160, idealHeight: 220, maxHeight: 340)

              SQLiteQueryResultView(result: result, export: export)
                .frame(minHeight: 220)
            }
          } else if selectedDetail == .tableData {
            if let tableData {
              SQLiteTableDataView(
                data: tableData,
                editedRows: editedTableRows,
                isBusy: isBusy,
                reload: { loadTableData(for: selectedObject, page: tableData.page) },
                previousPage: { loadTableData(for: selectedObject, page: tableData.page - 1) },
                nextPage: { loadTableData(for: selectedObject, page: tableData.page + 1) },
                save: { saveTableChanges() },
                discard: discardTableChanges,
                editCell: stageTableEdit,
                reportError: { showStatus(.localized(LocalizedStringKey($0)), error: true) })
            } else if selectedObject != nil {
              ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
              ContentUnavailableView(
                "Select a table",
                systemImage: "tablecells",
                description: Text("Double-click a table in Schema to browse its rows.")
              )
              .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
          } else if selectedDetail == .triggers {
            SQLiteTriggersView(
              object: selectedObject,
              triggers: selectedTriggers,
              refresh: refreshSelectedObject)
          } else if selectedDetail == .info {
            SQLiteTableInfoView(
              object: selectedObject,
              columns: selectedColumns,
              indexes: selectedIndexes,
              triggers: selectedTriggers,
              rowCount: selectedRowCount,
              refresh: refreshSelectedObject)
          } else {
            if let selectedObject {
              SQLiteTableStructureView(
                object: selectedObject,
                columns: selectedColumns,
                indexes: selectedIndexes,
                canEdit: session.databaseInfo.mode != .readOnly,
                isBusy: isBusy,
                selectedColumnID: $selectedColumnID,
                selectedIndexName: $selectedIndexName,
                addColumn: { showAddColumnSheet = true },
                deleteColumn: requestDeleteSelectedColumn,
                refreshColumns: refreshSelectedObject,
                addIndex: { showAddIndexSheet = true },
                deleteIndex: requestDeleteSelectedIndex,
                refreshIndexes: refreshSelectedObject)
            } else {
              ContentUnavailableView(
                "Select a table",
                systemImage: "tablecells",
                description: Text("Select a table in Schema to inspect its structure.")
              )
              .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
          }
        }
        .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private func openDatabase() {
    guard !isBusy, !hasUnsavedChanges, !hasPendingTableChanges else {
      showStatus(.localized(ToolStrings.sqlitePendingChangesBeforeOpen), error: true)
      return
    }
    let panel = SQLiteDatabaseFileDialog.openPanel(locale: locale)
    guard panel.runModal() == .OK, let url = panel.url else { return }
    loadDatabase(
      at: url,
      mode: preferredOpenMode(for: url),
      retainSecurityScopedAccess: true)
  }

  private func preferredOpenMode(for url: URL) -> SQLiteOpenMode {
    SQLiteInspectorService.canDirectEdit(at: url) ? .directEdit : .readOnly
  }

  private func toggleReadOnly() {
    guard let session else { return }
    guard !hasUnsavedChanges, !hasPendingTableChanges else {
      showStatus(.localized(ToolStrings.sqlitePendingChanges), error: true)
      return
    }
    switch session.databaseInfo.mode {
    case .readOnly:
      guard SQLiteInspectorService.canDirectEdit(at: session.databaseInfo.sourceURL) else {
        showStatus(.localized("This Biu internal database is read-only."), error: true)
        return
      }
      loadDatabase(at: session.databaseInfo.sourceURL, mode: .directEdit, preserveSelection: true)
    case .directEdit:
      loadDatabase(at: session.databaseInfo.sourceURL, mode: .readOnly, preserveSelection: true)
    case .editableCopy:
      break
    }
  }

  private func loadDatabase(
    at url: URL,
    mode: SQLiteOpenMode,
    retainSecurityScopedAccess: Bool = false,
    preserveSelection: Bool = false
  ) {
    let objectIDToRestore = preserveSelection ? selectedObjectID : nil
    let detailToRestore = preserveSelection ? selectedDetail : .structure
    let pageToRestore =
      preserveSelection && detailToRestore == .tableData
      ? tableData?.page
      : nil
    databaseLoadGeneration &+= 1
    let loadGeneration = databaseLoadGeneration
    session?.interrupt()
    actionTask?.cancel()
    schemaTask?.cancel()
    discardPendingSecurityScopedAccess()
    if retainSecurityScopedAccess { beginSecurityScopedAccess(for: url) }
    isBusy = true
    result = nil
    selectedObjectID = nil
    selectedColumns = []
    selectedIndexes = []
    selectedTriggers = []
    selectedRowCount = nil
    selectedColumnID = nil
    selectedIndexName = nil
    status = nil

    actionTask = Task {
      do {
        let openedSession = try await Task.detached(priority: .userInitiated) {
          switch mode {
          case .readOnly:
            return try SQLiteInspectorService.openReadOnly(at: url)
          case .directEdit:
            return try SQLiteInspectorService.openDirectEdit(at: url)
          case .editableCopy:
            return try SQLiteInspectorService.openEditableCopy(at: url)
          }
        }.value
        let objects = try await Task.detached(priority: .userInitiated) {
          try openedSession.schemaObjects()
        }.value
        let restoredObject = objectIDToRestore.flatMap { objectID in
          objects.first(where: { $0.id == objectID })
        }
        let restoredTableData: SQLiteTableData?
        if detailToRestore == .tableData, let restoredObject {
          restoredTableData = try await Task.detached(priority: .userInitiated) {
            try openedSession.tableData(for: restoredObject, page: pageToRestore ?? 0)
          }.value
        } else {
          restoredTableData = nil
        }
        guard loadGeneration == databaseLoadGeneration else { return }
        guard !Task.isCancelled else {
          discardPendingSecurityScopedAccess()
          return
        }
        session = openedSession
        schemaObjects = objects
        hasUnsavedChanges = false
        selectedDetail = detailToRestore
        selectedObject = nil
        selectedIndexes = []
        selectedTriggers = []
        selectedRowCount = nil
        selectedColumnID = nil
        selectedIndexName = nil
        tableData = restoredTableData
        editedTableRows = [:]
        if let restoredObject {
          selectedObjectID = restoredObject.id
          selectedObject = restoredObject
          loadObjectMetadata(for: restoredObject)
        }
        commitPendingSecurityScopedAccess()
        isBusy = false
      } catch {
        guard loadGeneration == databaseLoadGeneration else { return }
        discardPendingSecurityScopedAccess()
        guard !Task.isCancelled else { return }
        isBusy = false
        showStatus(.verbatim(error.localizedDescription), error: true)
      }
    }
  }

  private func selectObject(_ object: SQLiteSchemaObject) {
    guard editedTableRows.isEmpty else {
      showStatus(.localized(ToolStrings.sqlitePendingChanges), error: true)
      return
    }
    selectedObjectID = object.id
    selectedDetail = .structure
    tableData = nil
    if object.kind == .table || object.kind == .view {
      let quotedName = object.name.replacingOccurrences(of: "\"", with: "\"\"")
      sql = "SELECT * FROM \"\(quotedName)\" LIMIT 100;"
    }
    selectedObject = object
    loadObjectMetadata(for: object)
  }

  private func loadObjectMetadata(for object: SQLiteSchemaObject) {
    selectedColumns = []
    selectedIndexes = []
    selectedTriggers = []
    selectedRowCount = nil
    selectedColumnID = nil
    selectedIndexName = nil
    guard let session, object.kind == .table || object.kind == .view else { return }
    schemaTask?.cancel()
    schemaTask = Task {
      do {
        let metadata = try await Task.detached(priority: .userInitiated) {
          let columns = try session.columns(for: object)
          let indexes = try session.indexes(for: object)
          let triggers = try session.triggers(for: object)
          let rowCount = try session.rowCount(for: object)
          return (columns, indexes, triggers, rowCount)
        }.value
        guard !Task.isCancelled, selectedObjectID == object.id, selectedObject?.id == object.id
        else {
          return
        }
        selectedColumns = metadata.0
        selectedIndexes = metadata.1
        selectedTriggers = metadata.2
        selectedRowCount = metadata.3
      } catch {
        guard !Task.isCancelled, selectedObjectID == object.id, selectedObject?.id == object.id
        else {
          return
        }
        selectedColumns = []
        selectedIndexes = []
        selectedTriggers = []
        selectedRowCount = nil
      }
    }
  }

  private func refreshSelectedObject() {
    guard let selectedObject else { return }
    guard let refreshedObject = schemaObjects.first(where: { $0.id == selectedObject.id }) else {
      refreshSchema()
      return
    }
    self.selectedObject = refreshedObject
    loadObjectMetadata(for: refreshedObject)
  }

  private func loadTableData(for object: SQLiteSchemaObject?, page: Int) {
    guard let object, page >= 0 else { return }
    guard editedTableRows.isEmpty else {
      showStatus(.localized(ToolStrings.sqlitePendingChanges), error: true)
      return
    }
    guard let session else { return }
    let objectChanged = selectedObject?.id != object.id
    selectedObjectID = object.id
    selectedObject = object
    if objectChanged {
      loadObjectMetadata(for: object)
    }
    selectedDetail = .tableData
    tableData = nil
    actionTask?.cancel()
    isBusy = true
    actionTask = Task {
      do {
        let data = try await Task.detached(priority: .userInitiated) {
          try session.tableData(for: object, page: page)
        }.value
        guard !Task.isCancelled, selectedObjectID == object.id, selectedObject?.id == object.id
        else {
          return
        }
        tableData = data
        editedTableRows = [:]
        isBusy = false
      } catch {
        guard !Task.isCancelled, selectedObjectID == object.id, selectedObject?.id == object.id
        else {
          return
        }
        isBusy = false
        showStatus(.verbatim(error.localizedDescription), error: true)
      }
    }
  }

  private func stageTableEdit(row: SQLiteTableRow, columnIndex: Int, value: SQLiteValue) {
    var editedRow = editedTableRows[row.id] ?? row
    guard columnIndex >= 0, columnIndex < editedRow.values.count else { return }
    var values = editedRow.values
    values[columnIndex] = value
    editedRow = SQLiteTableRow(id: row.id, identifier: row.identifier, values: values)
    if editedRow.values == row.values {
      editedTableRows.removeValue(forKey: row.id)
    } else {
      editedTableRows[row.id] = editedRow
    }
  }

  private func discardTableChanges() {
    editedTableRows = [:]
  }

  private func saveTableChanges(
    closeAfterSave: Bool = false,
    closeWindowAfterSave: Bool = false
  ) {
    guard let session, let tableData, !editedTableRows.isEmpty else {
      if closeAfterSave {
        closeDatabaseAndWindowIfNeeded(closeWindowAfterSave)
      }
      return
    }
    let originalRows = Dictionary(uniqueKeysWithValues: tableData.rows.map { ($0.id, $0) })
    let changes = editedTableRows.compactMap { rowID, editedRow -> SQLiteTableRowUpdate? in
      guard let originalRow = originalRows[rowID], let identifier = originalRow.identifier else {
        return nil
      }
      let updates = editedRow.values.indices.reduce(into: [Int: SQLiteValue]()) { result, index in
        if editedRow.values[index] != originalRow.values[index] {
          result[index] = editedRow.values[index]
        }
      }
      guard !updates.isEmpty else { return nil }
      return SQLiteTableRowUpdate(identifier: identifier, updates: updates)
    }
    guard !changes.isEmpty else {
      editedTableRows = [:]
      if closeAfterSave {
        closeDatabaseAndWindowIfNeeded(closeWindowAfterSave)
      }
      return
    }

    isBusy = true
    actionTask?.cancel()
    actionTask = Task {
      do {
        _ = try await Task.detached(priority: .userInitiated) {
          try session.updateTableRows(
            tableName: tableData.tableName,
            columns: tableData.columns,
            changes: changes)
        }.value
        let refreshed = try await Task.detached(priority: .userInitiated) {
          try session.tableData(
            for: SQLiteSchemaObject(kind: .table, name: tableData.tableName, sql: nil),
            page: tableData.page,
            pageSize: tableData.pageSize)
        }.value
        guard !Task.isCancelled else { return }
        self.tableData = refreshed
        editedTableRows = [:]
        if session.databaseInfo.mode == .editableCopy {
          hasUnsavedChanges = true
        }
        isBusy = false
        showStatus(.localized(ToolStrings.sqliteTableChangesSaved), error: false)
        if closeAfterSave {
          closeDatabaseAndWindowIfNeeded(closeWindowAfterSave)
        } else if isWindowClosePending && hasUnsavedChanges {
          showCloseConfirmation = true
        }
      } catch {
        guard !Task.isCancelled else { return }
        isBusy = false
        showStatus(.verbatim(error.localizedDescription), error: true)
      }
    }
  }

  private func runSQL() {
    guard let session else { return }
    let query = sql
    do {
      let isReadonly = try session.isReadOnlyStatement(query)
      if !isReadonly {
        pendingMutationSQL = query
        showMutationConfirmation = true
        return
      }
    } catch {
      showStatus(.verbatim(error.localizedDescription), error: true)
      return
    }
    executeSQL(query)
  }

  private func executeSQL(_ query: String) {
    guard let session else { return }
    actionTask?.cancel()
    isBusy = true
    result = nil
    status = nil
    actionTask = Task {
      do {
        let execution = try await Task.detached(priority: .userInitiated) {
          try session.execute(query)
        }.value
        guard !Task.isCancelled else { return }
        switch execution {
        case .query(let queryResult):
          result = queryResult
          isBusy = false
        case .mutation(let mutation):
          result = nil
          let isDirectEdit = session.databaseInfo.mode == .directEdit
          hasUnsavedChanges = !isDirectEdit
          isBusy = false
          showStatus(
            .verbatim(
              String(
                format: String(
                  localized: isDirectEdit
                    ? "SQLite changes applied: %lld rows. The opened database was updated."
                    : "SQLite changes applied: %lld rows. The edit copy has unsaved changes."
                ),
                Int64(mutation.changes))),
            error: false)
          refreshSchema()
        }
      } catch {
        guard !Task.isCancelled else { return }
        isBusy = false
        showStatus(.verbatim(error.localizedDescription), error: true)
      }
    }
  }

  private func requestDeleteSelectedColumn() {
    guard let selectedColumnID,
      let column = selectedColumns.first(where: { $0.id == selectedColumnID })
    else { return }
    pendingSchemaDeletion = .column(column)
    showSchemaDeleteConfirmation = true
  }

  private func requestDeleteSelectedIndex() {
    guard let selectedIndexName,
      let index = selectedIndexes.first(where: { $0.name == selectedIndexName })
    else { return }
    guard index.origin == "c" || index.origin == nil else {
      showStatus(.verbatim("SQLite-managed indexes cannot be deleted directly."), error: true)
      return
    }
    pendingSchemaDeletion = .index(index)
    showSchemaDeleteConfirmation = true
  }

  private func deletePendingSchemaItem() {
    guard let session, let selectedObject, let pendingSchemaDeletion else { return }
    self.pendingSchemaDeletion = nil
    switch pendingSchemaDeletion {
    case .column(let column):
      runSchemaMutation {
        try session.dropColumn(tableName: selectedObject.name, columnName: column.name)
      }
    case .index(let index):
      runSchemaMutation {
        try session.dropIndex(index)
      }
    }
  }

  private func addColumn(_ draft: SQLiteColumnDraft) {
    guard let session, let selectedObject, selectedObject.kind == .table else { return }
    showAddColumnSheet = false
    runSchemaMutation {
      try session.addColumn(tableName: selectedObject.name, draft: draft)
    }
  }

  private func addIndex(_ draft: SQLiteIndexDraft) {
    guard let session, let selectedObject, selectedObject.kind == .table else { return }
    showAddIndexSheet = false
    let defaultName =
      "idx_\(selectedObject.name)_\(draft.columns.joined(separator: "_"))"
    let name = draft.name?.trimmingCharacters(in: .whitespacesAndNewlines)
    runSchemaMutation {
      try session.createIndex(
        tableName: selectedObject.name,
        indexName: name?.isEmpty == false ? name! : defaultName,
        columns: draft.columns,
        isUnique: draft.isUnique)
    }
  }

  private func runSchemaMutation(
    _ operation: @escaping @Sendable () throws -> SQLiteMutationResult
  ) {
    guard let session else { return }
    actionTask?.cancel()
    isBusy = true
    actionTask = Task {
      do {
        let mutation = try await Task.detached(priority: .userInitiated) {
          try operation()
        }.value
        guard !Task.isCancelled else { return }
        selectedColumnID = nil
        selectedIndexName = nil
        if session.databaseInfo.mode == .editableCopy {
          hasUnsavedChanges = true
        }
        isBusy = false
        showStatus(
          .verbatim(
            String(
              format: String(localized: "SQLite schema updated: %lld change(s).", locale: locale),
              Int64(mutation.changes))),
          error: false)
        refreshSchema()
      } catch {
        guard !Task.isCancelled else { return }
        isBusy = false
        showStatus(.verbatim(error.localizedDescription), error: true)
      }
    }
  }

  private func refreshSchema() {
    guard let session else { return }
    actionTask = Task {
      do {
        let objects = try await Task.detached(priority: .userInitiated) {
          try session.schemaObjects()
        }.value
        guard !Task.isCancelled else { return }
        schemaObjects = objects
        tableData = nil
        editedTableRows = [:]
        if let selectedObjectID,
          let refreshedObject = objects.first(where: { $0.id == selectedObjectID })
        {
          selectedObject = refreshedObject
          loadObjectMetadata(for: refreshedObject)
        } else if selectedObjectID != nil {
          self.selectedObject = nil
          self.selectedObjectID = nil
          selectedColumns = []
          selectedIndexes = []
          selectedTriggers = []
          selectedRowCount = nil
        }
      } catch {
        // The mutation result already gives the user useful feedback.
      }
    }
  }

  private func clearSQL() {
    sql = ""
    result = nil
    status = nil
    pendingMutationSQL = nil
  }

  private func cancelAction() {
    session?.interrupt()
    actionTask?.cancel()
    discardPendingSecurityScopedAccess()
    actionTask = nil
    isBusy = false
    showStatus(.localized(ToolStrings.sqliteOperationCancelled), error: false)
  }

  private func rollbackChanges() {
    guard let session else { return }
    isBusy = true
    actionTask = Task {
      do {
        try await Task.detached(priority: .userInitiated) {
          try session.rollbackChanges()
        }.value
        guard !Task.isCancelled else { return }
        hasUnsavedChanges = false
        result = nil
        schemaObjects = try await Task.detached(priority: .userInitiated) {
          try session.schemaObjects()
        }.value
        isBusy = false
        showStatus(.localized(ToolStrings.sqliteRolledBack), error: false)
      } catch {
        guard !Task.isCancelled else { return }
        isBusy = false
        showStatus(.verbatim(error.localizedDescription), error: true)
      }
    }
  }

  private func saveCopy(closeAfterSave: Bool, closeWindowAfterSave: Bool = false) {
    guard let session else { return }
    let panel = NSSavePanel()
    panel.title = String(localized: "Save SQLite copy", locale: locale)
    panel.message = String(localized: "Save the edited database as a new file.", locale: locale)
    panel.canCreateDirectories = true
    panel.allowedContentTypes = SQLiteDatabaseFileDialog.contentTypes
    panel.nameFieldStringValue = SQLiteDatabaseFileDialog.defaultCopyFilename(
      for: session.databaseInfo.sourceURL)
    guard panel.runModal() == .OK, let url = panel.url else { return }

    isBusy = true
    actionTask = Task {
      do {
        try await Task.detached(priority: .userInitiated) {
          try session.saveCopy(to: url)
        }.value
        guard !Task.isCancelled else { return }
        hasUnsavedChanges = false
        isBusy = false
        showStatus(.localized(ToolStrings.sqliteSaved), error: false)
        if closeAfterSave {
          closeDatabaseAndWindowIfNeeded(closeWindowAfterSave)
        }
      } catch {
        guard !Task.isCancelled else { return }
        isBusy = false
        showStatus(.verbatim(error.localizedDescription), error: true)
      }
    }
  }

  private func export(_ format: SQLiteExportFormat) {
    guard let result else { return }
    let panel = NSSavePanel()
    panel.title = String(localized: "Export query result", locale: locale)
    panel.canCreateDirectories = true
    switch format {
    case .csv:
      panel.allowedContentTypes = [.commaSeparatedText]
      panel.nameFieldStringValue = "query-result.csv"
    case .json:
      panel.allowedContentTypes = [.json]
      panel.nameFieldStringValue = "query-result.json"
    }
    guard panel.runModal() == .OK, let url = panel.url else { return }

    do {
      let data: Data
      switch format {
      case .csv:
        data = Data(SQLiteResultExporter.csv(result).utf8)
      case .json:
        data = try SQLiteResultExporter.json(result)
      }
      try data.write(to: url, options: .atomic)
      showStatus(
        .verbatim(
          String(
            format: String(localized: "Exported %lld rows.", locale: locale),
            Int64(result.rowCount))),
        error: false)
    } catch {
      showStatus(.verbatim(error.localizedDescription), error: true)
    }
  }

  private func closeRequested() {
    isWindowClosePending = true
    if hasUnsavedChanges || hasPendingTableChanges {
      showCloseConfirmation = true
    } else {
      closeDatabaseAndWindowIfNeeded(true)
    }
  }

  private func requestWindowClose() {
    guard !showCloseConfirmation else { return }
    isWindowClosePending = true
    showCloseConfirmation = true
  }

  private func cancelCloseRequest() {
    isWindowClosePending = false
    SQLiteWindowCloseCoordinator.shared.finishApplicationTermination(allowed: false)
  }

  private func discardChangesAndClose() {
    let shouldCloseWindow = isWindowClosePending
    isWindowClosePending = false
    closeDatabase()
    let isTerminating = SQLiteWindowCloseCoordinator.shared.hasPendingTermination
    SQLiteWindowCloseCoordinator.shared.finishApplicationTermination(allowed: true)
    if shouldCloseWindow && !isTerminating {
      closeWindow()
    }
  }

  private func closeDatabaseAndWindowIfNeeded(_ closeWindowAfterSave: Bool) {
    let shouldCloseWindow = closeWindowAfterSave && isWindowClosePending
    isWindowClosePending = false
    closeDatabase()
    let isTerminating = SQLiteWindowCloseCoordinator.shared.hasPendingTermination
    SQLiteWindowCloseCoordinator.shared.finishApplicationTermination(allowed: true)
    if shouldCloseWindow && !isTerminating {
      closeWindow()
    }
  }

  private func closeWindow() {
    dismissWindow(id: "sqlite-lab")
  }

  private func closeDatabase() {
    actionTask?.cancel()
    schemaTask?.cancel()
    session?.interrupt()
    actionTask = nil
    schemaTask = nil
    session = nil
    endSecurityScopedAccess()
    schemaObjects = []
    selectedObjectID = nil
    selectedColumns = []
    selectedIndexes = []
    selectedTriggers = []
    selectedRowCount = nil
    selectedColumnID = nil
    selectedIndexName = nil
    result = nil
    selectedDetail = .structure
    selectedObject = nil
    tableData = nil
    editedTableRows = [:]
    pendingMutationSQL = nil
    showMutationConfirmation = false
    hasUnsavedChanges = false
    status = nil
    isBusy = false
  }

  private func showStatus(_ message: DeveloperStatusMessage, error: Bool) {
    status = message
    isStatusError = error
  }

  private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
    guard !isBusy, !hasUnsavedChanges, !hasPendingTableChanges,
      let provider = providers.first
    else {
      return false
    }
    _ = provider.loadObject(ofClass: URL.self) { object, _ in
      guard let url = object else { return }
      Task { @MainActor in
        guard !isBusy, !hasUnsavedChanges, !hasPendingTableChanges else { return }
        loadDatabase(
          at: url,
          mode: preferredOpenMode(for: url),
          retainSecurityScopedAccess: true)
      }
    }
    return true
  }

  private func beginSecurityScopedAccess(for url: URL) {
    let normalizedURL = url.standardizedFileURL
    discardPendingSecurityScopedAccess()
    guard !securityScopedURLs.contains(where: { $0.path == normalizedURL.path }) else { return }
    let resources = [
      normalizedURL.deletingLastPathComponent().standardizedFileURL,
      normalizedURL,
    ]
    pendingSecurityScopedURLs = resources.filter {
      $0.startAccessingSecurityScopedResource()
    }
  }

  private func commitPendingSecurityScopedAccess() {
    guard !pendingSecurityScopedURLs.isEmpty else { return }
    for url in securityScopedURLs {
      url.stopAccessingSecurityScopedResource()
    }
    securityScopedURLs = pendingSecurityScopedURLs
    pendingSecurityScopedURLs = []
  }

  private func discardPendingSecurityScopedAccess() {
    for url in pendingSecurityScopedURLs {
      url.stopAccessingSecurityScopedResource()
    }
    pendingSecurityScopedURLs = []
  }

  private func endSecurityScopedAccess() {
    discardPendingSecurityScopedAccess()
    for url in securityScopedURLs {
      url.stopAccessingSecurityScopedResource()
    }
    securityScopedURLs = []
  }
}
