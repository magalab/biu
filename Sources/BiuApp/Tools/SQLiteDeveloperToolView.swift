import AppKit
import BiuCore
import SwiftUI
import UniformTypeIdentifiers

struct SQLiteDeveloperToolView: View {
  @SwiftUI.Environment(\.locale) private var locale
  @SwiftUI.Environment(\.dismiss) private var dismiss
  @SwiftUI.Environment(\.dismissWindow) private var dismissWindow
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
        HStack(spacing: 14) {
          if let session {
            SQLiteToolbarTitle(
              info: session.databaseInfo,
              hasUnsavedChanges: hasUnsavedChanges,
              hasPendingTableChanges: hasPendingTableChanges)
            Divider()
              .frame(height: 24)
            SQLiteWorkspacePicker(selection: $selectedDetail, selectedObject: selectedObject)
          } else {
            Text(DeveloperToolStrings.sqliteLab)
              .font(.headline)
          }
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
      showStatus(.localized(DeveloperToolStrings.sqlitePendingChangesBeforeOpen), error: true)
      return
    }
    let panel = NSOpenPanel()
    panel.title = String(localized: "Open SQLite database", locale: locale)
    panel.message = String(localized: "Choose a SQLite database file.", locale: locale)
    panel.canChooseDirectories = false
    panel.canChooseFiles = true
    panel.allowsMultipleSelection = false
    panel.allowedContentTypes = SQLiteFileDialog.contentTypes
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
      showStatus(.localized(DeveloperToolStrings.sqlitePendingChanges), error: true)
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
      showStatus(.localized(DeveloperToolStrings.sqlitePendingChanges), error: true)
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
      showStatus(.localized(DeveloperToolStrings.sqlitePendingChanges), error: true)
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
        showStatus(.localized(DeveloperToolStrings.sqliteTableChangesSaved), error: false)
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
    showStatus(.localized(DeveloperToolStrings.sqliteOperationCancelled), error: false)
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
        showStatus(.localized(DeveloperToolStrings.sqliteRolledBack), error: false)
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
    panel.allowedContentTypes = SQLiteFileDialog.contentTypes
    panel.nameFieldStringValue = SQLiteFileDialog.defaultCopyFilename(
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
        showStatus(.localized(DeveloperToolStrings.sqliteSaved), error: false)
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
    if hasUnsavedChanges || hasPendingTableChanges {
      showCloseConfirmation = true
    } else {
      closeDatabase()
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
    if !windowCloseController.allowNextCloseAndCloseWindow() {
      dismissWindow(id: "sqlite-lab")
    }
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

@MainActor
final class SQLiteWindowCloseCoordinator {
  static let shared = SQLiteWindowCloseCoordinator()

  private var applicationTerminationReply: ((Bool) -> Void)?
  private var requestClose: (() -> Void)?
  private(set) var hasPendingChanges = false

  var hasPendingTermination: Bool { applicationTerminationReply != nil }

  func update(hasPendingChanges: Bool, requestClose: @escaping () -> Void) {
    self.hasPendingChanges = hasPendingChanges
    self.requestClose = requestClose
  }

  func requestApplicationTermination(reply: @escaping (Bool) -> Void) -> Bool {
    guard hasPendingChanges, let requestClose else { return false }
    guard applicationTerminationReply == nil else {
      reply(false)
      return true
    }
    applicationTerminationReply = reply
    requestClose()
    return true
  }

  func finishApplicationTermination(allowed: Bool) {
    let reply = applicationTerminationReply
    applicationTerminationReply = nil
    reply?(allowed)
  }

  func clear() {
    requestClose = nil
    hasPendingChanges = false
    finishApplicationTermination(allowed: false)
  }
}

@MainActor
private final class SQLiteWindowCloseController: NSObject, NSWindowDelegate {
  private var hasUnsavedChanges = false
  private var requestClose: (() -> Void)?
  private weak var window: NSWindow?
  nonisolated(unsafe) private weak var originalDelegate: NSWindowDelegate?
  private var allowNextClose = false

  func configure(hasUnsavedChanges: Bool, requestClose: @escaping () -> Void) {
    self.hasUnsavedChanges = hasUnsavedChanges
    self.requestClose = requestClose
  }

  func attach(to window: NSWindow) {
    if self.window !== window {
      detach()
      self.window = window
      originalDelegate = window.delegate
    } else if window.delegate !== self {
      originalDelegate = window.delegate
    }
    window.delegate = self
  }

  func detach() {
    if let window, window.delegate === self {
      window.delegate = originalDelegate
    }
    window = nil
    originalDelegate = nil
    requestClose = nil
    allowNextClose = false
  }

  func allowNextCloseAndCloseWindow() -> Bool {
    guard let window else { return false }
    allowNextClose = true
    window.close()
    return true
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if allowNextClose {
      allowNextClose = false
      return originalDelegate?.windowShouldClose?(sender) ?? true
    }
    if hasUnsavedChanges {
      requestClose?()
      return false
    }
    return originalDelegate?.windowShouldClose?(sender) ?? true
  }

  override func responds(to aSelector: Selector!) -> Bool {
    if aSelector == #selector(NSWindowDelegate.windowShouldClose(_:)) {
      return true
    }
    return super.responds(to: aSelector) || originalDelegate?.responds(to: aSelector) == true
  }

  override func forwardingTarget(for aSelector: Selector!) -> Any? {
    if aSelector == #selector(NSWindowDelegate.windowShouldClose(_:)) {
      return nil
    }
    return originalDelegate
  }
}

private struct SQLiteWindowCloseInterceptor: NSViewRepresentable {
  let controller: SQLiteWindowCloseController
  let hasUnsavedChanges: Bool
  let requestClose: () -> Void

  func makeCoordinator() -> SQLiteWindowCloseController {
    controller
  }

  func makeNSView(context: Context) -> SQLiteWindowResolvingView {
    SQLiteWindowResolvingView { window in
      context.coordinator.attach(to: window)
    }
  }

  func updateNSView(_ nsView: SQLiteWindowResolvingView, context: Context) {
    context.coordinator.configure(
      hasUnsavedChanges: hasUnsavedChanges,
      requestClose: requestClose)
    SQLiteWindowCloseCoordinator.shared.update(
      hasPendingChanges: hasUnsavedChanges,
      requestClose: requestClose)
    if let window = nsView.window {
      context.coordinator.attach(to: window)
    }
  }

  static func dismantleNSView(
    _ nsView: SQLiteWindowResolvingView,
    coordinator: SQLiteWindowCloseController
  ) {
    coordinator.detach()
    SQLiteWindowCloseCoordinator.shared.clear()
  }
}

private final class SQLiteWindowResolvingView: NSView {
  private let onResolve: (NSWindow) -> Void

  init(onResolve: @escaping (NSWindow) -> Void) {
    self.onResolve = onResolve
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if let window { onResolve(window) }
  }
}

private enum SQLiteFileDialog {
  private static let supportedExtensions = ["db", "sqlite", "sqlite3"]

  static let contentTypes = supportedExtensions.compactMap {
    UTType(filenameExtension: $0)
  }

  static func defaultCopyFilename(for url: URL) -> String {
    let sourceExtension = url.pathExtension
    let copyExtension =
      supportedExtensions.contains(sourceExtension.lowercased())
      ? sourceExtension
      : "sqlite"
    return url.deletingPathExtension().lastPathComponent + "-copy." + copyExtension
  }
}

private enum SQLiteSchemaDeletion {
  case column(SQLiteColumnInfo)
  case index(SQLiteIndexInfo)

  func confirmationMessage(locale: Locale) -> String {
    switch self {
    case .column(let column):
      return String(
        format: String(localized: "Delete field \"%@\"? This cannot be undone.", locale: locale),
        column.name)
    case .index(let index):
      return String(
        format: String(localized: "Delete index \"%@\"? This cannot be undone.", locale: locale),
        index.name)
    }
  }
}

private struct SQLiteEmptyState: View {
  let openAction: () -> Void

  var body: some View {
    VStack(spacing: 14) {
      Image(systemName: "cylinder.split.1x2")
        .font(.system(size: 38, weight: .medium))
        .foregroundStyle(.tint)
      Text("No SQLite database open")
        .font(.title2.weight(.semibold))
      Text("Open a .db, .sqlite, or .sqlite3 file to browse its schema and run SQL.")
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
      Button("Open SQLite database", action: openAction)
        .buttonStyle(.borderedProminent)
      Text("The database opens in direct edit mode. You can switch to read-only at any time.")
        .font(.caption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
    .frame(maxWidth: 440)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(24)
  }
}

private struct SQLiteToolbarTitle: View {
  let info: SQLiteDatabaseInfo
  let hasUnsavedChanges: Bool
  let hasPendingTableChanges: Bool

  var body: some View {
    VStack(spacing: 1) {
      Text(verbatim: info.sourceURL.lastPathComponent)
        .font(.headline)
        .lineLimit(1)
        .truncationMode(.middle)

      HStack(spacing: 5) {
        Image(systemName: modeIcon)
        Text(modeTitle)
        if hasUnsavedChanges || hasPendingTableChanges {
          Image(systemName: "circle.fill")
            .font(.system(size: 5))
            .foregroundStyle(.orange)
          Text("Unsaved changes")
        }
      }
      .font(.caption)
      .foregroundStyle(hasUnsavedChanges || hasPendingTableChanges ? .orange : .secondary)
    }
    .frame(minWidth: 180, maxWidth: 300)
    .help(info.sourceURL.path)
  }

  private var modeIcon: String {
    switch info.mode {
    case .readOnly: return "lock"
    case .directEdit, .editableCopy: return "square.and.pencil"
    }
  }

  private var modeTitle: LocalizedStringKey {
    switch info.mode {
    case .readOnly: return "Read-only"
    case .directEdit: return "Editing source"
    case .editableCopy: return "Editing a copy"
    }
  }
}

private struct SQLiteWorkspacePicker: View {
  @Binding var selection: SQLiteDetailTab
  let selectedObject: SQLiteSchemaObject?

  var body: some View {
    Picker("View", selection: $selection) {
      Text("Structure").tag(SQLiteDetailTab.structure)
      Text("Data")
        .tag(SQLiteDetailTab.tableData)
        .disabled(selectedObject?.kind != .table && selectedObject?.kind != .view)
      Text("Triggers")
        .tag(SQLiteDetailTab.triggers)
        .disabled(selectedObject?.kind != .table)
      Text("Info")
        .tag(SQLiteDetailTab.info)
        .disabled(selectedObject == nil)
      Text("SQL query").tag(SQLiteDetailTab.query)
    }
    .pickerStyle(.segmented)
    .labelsHidden()
    .frame(width: 500)
  }
}

private struct SQLiteTableStructureView: View {
  let object: SQLiteSchemaObject
  let columns: [SQLiteColumnInfo]
  let indexes: [SQLiteIndexInfo]
  let canEdit: Bool
  let isBusy: Bool
  @Binding var selectedColumnID: Int?
  @Binding var selectedIndexName: String?
  let addColumn: () -> Void
  let deleteColumn: () -> Void
  let refreshColumns: () -> Void
  let addIndex: () -> Void
  let deleteIndex: () -> Void
  let refreshIndexes: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if object.kind == .table {
        VSplitView {
          SQLiteColumnStructureList(
            columns: columns,
            selection: $selectedColumnID,
            canEdit: canEdit,
            isBusy: isBusy,
            add: addColumn,
            delete: deleteColumn,
            refresh: refreshColumns
          )
          .frame(minHeight: 160)
          SQLiteIndexesSection(
            indexes: indexes,
            selection: $selectedIndexName,
            canEdit: canEdit,
            isBusy: isBusy,
            add: addIndex,
            delete: deleteIndex,
            refresh: refreshIndexes
          )
          .frame(minHeight: 120, idealHeight: 170, maxHeight: 250)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      } else {
        SQLiteColumnStructureList(
          columns: columns,
          selection: $selectedColumnID,
          canEdit: false,
          isBusy: isBusy,
          add: {},
          delete: {},
          refresh: refreshColumns
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }

    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

private struct SQLiteColumnStructureList: View {
  let columns: [SQLiteColumnInfo]
  @Binding var selection: Int?
  let canEdit: Bool
  let isBusy: Bool
  let add: () -> Void
  let delete: () -> Void
  let refresh: () -> Void
  @State private var filterText = ""

  private var filteredColumns: [SQLiteColumnInfo] {
    let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return columns }
    return columns.filter {
      $0.name.localizedCaseInsensitiveContains(query)
        || $0.declaredType.localizedCaseInsensitiveContains(query)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass")
          .foregroundStyle(.secondary)
        TextField("Filter", text: $filterText)
          .textFieldStyle(.plain)
          .autocorrectionDisabled()
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .background(Color(nsColor: .textBackgroundColor))
      .clipShape(.rect(cornerRadius: 7))
      .overlay {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .stroke(Color.primary.opacity(0.12), lineWidth: 1)
      }
      .frame(maxWidth: 320, alignment: .leading)
      .padding(.horizontal, 12)
      .padding(.vertical, 8)

      SQLiteStructureHeader()
      ScrollView(.vertical) {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(filteredColumns) { column in
            Button {
              selection = column.id
            } label: {
              SQLiteStructureRow(column: column, isSelected: selection == column.id)
            }
            .buttonStyle(.plain)
          }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
      }
      .defaultScrollAnchor(.top)

      SQLiteSchemaActionBar(
        add: add,
        delete: delete,
        refresh: refresh,
        canAdd: canEdit && !isBusy,
        canDelete: canEdit && selection != nil && !isBusy,
        canRefresh: !isBusy)
    }
  }
}

private struct SQLiteIndexesSection: View {
  let indexes: [SQLiteIndexInfo]
  @Binding var selection: String?
  let canEdit: Bool
  let isBusy: Bool
  let add: () -> Void
  let delete: () -> Void
  let refresh: () -> Void

  private var canDeleteSelection: Bool {
    guard let selection,
      let index = indexes.first(where: { $0.name == selection })
    else { return false }
    return index.origin == "c" || index.origin == nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Label("Indexes", systemImage: "list.number")
          .font(.headline)
        Spacer()
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 8)

      if indexes.isEmpty {
        Text("No indexes")
          .foregroundStyle(.secondary)
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
        Spacer(minLength: 0)
      } else {
        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
              Text("Name")
                .frame(width: 220, alignment: .leading)
              Text("Unique")
                .frame(width: 90, alignment: .leading)
              Text("Columns")
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.06))

            ForEach(indexes) { index in
              Button {
                selection = index.name
              } label: {
                HStack(spacing: 0) {
                  Label(index.name, systemImage: "list.number")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: 220, alignment: .leading)
                  Text(index.isUnique ? LocalizedStringKey("Yes") : LocalizedStringKey("No"))
                    .foregroundStyle(.secondary)
                    .frame(width: 90, alignment: .leading)
                  Text(verbatim: index.columns.joined(separator: ", "))
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(selection == index.name ? Color.accentColor.opacity(0.28) : .clear)
              }
              .buttonStyle(.plain)
              .overlay(alignment: .bottom) {
                Rectangle()
                  .fill(Color.primary.opacity(0.06))
                  .frame(height: 1)
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.top)
      }

      SQLiteSchemaActionBar(
        add: add,
        delete: delete,
        refresh: refresh,
        canAdd: canEdit && !isBusy,
        canDelete: canEdit && canDeleteSelection && !isBusy,
        canRefresh: !isBusy)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }
}

private struct SQLiteSchemaActionBar: View {
  let add: () -> Void
  let delete: () -> Void
  let refresh: () -> Void
  let canAdd: Bool
  let canDelete: Bool
  let canRefresh: Bool

  var body: some View {
    HStack(spacing: 4) {
      Button("Add", systemImage: "plus", action: add)
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .help("Add")
        .disabled(!canAdd)
      Button("Delete", systemImage: "minus", action: delete)
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .help("Delete")
        .disabled(!canDelete)
      Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .help("Refresh")
        .disabled(!canRefresh)
      Spacer()
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .background(Color.primary.opacity(0.04))
  }
}

private struct SQLiteSQLCodeView: View {
  let title: LocalizedStringKey
  let sqls: [String]

  init(sql: String?, title: LocalizedStringKey = "CREATE SQL") {
    self.title = title
    self.sqls = sql.map { [$0] } ?? []
  }

  init(sqls: [String], title: LocalizedStringKey) {
    self.title = title
    self.sqls = sqls
  }

  private var statements: [String] {
    sqls.flatMap(SQLiteSQLFormatter.splitStatements)
  }

  private var combinedSQL: String {
    statements
      .map { sql in
        let formatted = SQLiteSQLFormatter.format(sql)
        return formatted.hasSuffix(";") ? formatted : "\(formatted);"
      }
      .joined(separator: "\n\n")
  }

  private var copyableSQL: String {
    statements
      .map { sql in
        let trimmed = sql.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix(";") ? trimmed : "\(trimmed);"
      }
      .joined(separator: "\n\n")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(title)
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
        Spacer()
        if !statements.isEmpty {
          SQLiteCopySQLButton(sql: copyableSQL)
        }
      }

      if statements.isEmpty {
        Text("No CREATE SQL available.")
          .foregroundStyle(.secondary)
          .frame(minHeight: 84, alignment: .topLeading)
      } else {
        ScrollView(.vertical) {
          Text(verbatim: combinedSQL)
            .font(.system(.callout, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .frame(minHeight: 84, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(.rect(cornerRadius: 8))
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        }
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
  }
}

private struct SQLiteCopySQLButton: View {
  let sql: String
  @State private var didCopy = false
  @State private var copyGeneration = 0

  private var label: LocalizedStringKey {
    didCopy ? "Copied" : "Copy CREATE SQL"
  }

  var body: some View {
    Button {
      copyDeveloperText(sql)
      didCopy = true
      copyGeneration += 1
    } label: {
      ZStack {
        Image(systemName: "doc.on.doc")
          .opacity(didCopy ? 0 : 1)
        Image(systemName: "checkmark")
          .opacity(didCopy ? 1 : 0)
      }
      .frame(width: 16, height: 16)
    }
    .buttonStyle(.borderless)
    .frame(width: 24, height: 24)
    .help(label)
    .accessibilityLabel(label)
    .onChange(of: sql) { _, _ in
      didCopy = false
      copyGeneration += 1
    }
    .task(id: copyGeneration) {
      guard copyGeneration > 0, didCopy else { return }
      try? await Task.sleep(for: .seconds(1.5))
      guard !Task.isCancelled else { return }
      didCopy = false
    }
  }
}

private struct SQLiteTriggersView: View {
  let object: SQLiteSchemaObject?
  let triggers: [SQLiteSchemaObject]
  let refresh: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        if let object {
          Label("Triggers for \(object.name)", systemImage: "bolt")
            .font(.title3.weight(.semibold))
            .lineLimit(1)
            .truncationMode(.middle)
        } else {
          Label("Triggers", systemImage: "bolt")
            .font(.title3.weight(.semibold))
        }
        Spacer()
        Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
          .labelStyle(.iconOnly)
          .buttonStyle(.borderless)
          .help("Refresh triggers")
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)

      Divider()

      if object == nil {
        ContentUnavailableView(
          "Select a table",
          systemImage: "bolt",
          description: Text("Select a table in Schema to inspect its triggers.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if triggers.isEmpty {
        ContentUnavailableView(
          "No triggers",
          systemImage: "bolt.slash",
          description: Text("This table does not define any triggers.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView(.vertical) {
          LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(triggers) { trigger in
              SQLiteTriggerRow(trigger: trigger)
            }
          }
          .padding(14)
          .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .defaultScrollAnchor(.top)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

private struct SQLiteTriggerRow: View {
  let trigger: SQLiteSchemaObject
  @State private var isExpanded = true

  var body: some View {
    DisclosureGroup(isExpanded: $isExpanded) {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text("CREATE SQL")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
          Spacer()
          Button("Copy CREATE SQL") {
            copyDeveloperText(trigger.sql ?? "")
          }
          .buttonStyle(.borderless)
        }
        Text(verbatim: SQLiteSQLFormatter.format(trigger.sql ?? "—"))
          .font(.system(.callout, design: .monospaced))
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(12)
          .background(Color(nsColor: .textBackgroundColor))
          .clipShape(.rect(cornerRadius: 8))
      }
      .padding(.top, 6)
    } label: {
      Label(trigger.name, systemImage: "bolt")
        .font(.headline)
        .lineLimit(1)
        .truncationMode(.middle)
    }
    .padding(12)
    .background(Color(nsColor: .controlBackgroundColor))
    .clipShape(.rect(cornerRadius: 8))
    .overlay {
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .stroke(Color.primary.opacity(0.10), lineWidth: 1)
    }
  }
}

private struct SQLiteTableInfoView: View {
  @SwiftUI.Environment(\.locale) private var locale
  let object: SQLiteSchemaObject?
  let columns: [SQLiteColumnInfo]
  let indexes: [SQLiteIndexInfo]
  let triggers: [SQLiteSchemaObject]
  let rowCount: Int64?
  let refresh: () -> Void

  var body: some View {
    if let object {
      VStack(alignment: .leading, spacing: 0) {
        HStack {
          Label(object.name, systemImage: object.kind == .view ? "eye" : "tablecells")
            .font(.title3.weight(.semibold))
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer()
          Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Refresh table information")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)

        Divider()

        VStack(alignment: .leading, spacing: 10) {
          SQLiteInfoSection(title: "Object") {
            SQLiteInfoGrid {
              SQLiteInfoCard(
                label: "Type",
                value: object.kind == .view
                  ? LocalizedStringKey("View")
                  : LocalizedStringKey("Table"))
              SQLiteInfoCard(
                label: "Rows",
                value: rowCount.map { String($0) }
                  ?? String(localized: "Loading…", locale: locale))
              SQLiteInfoCard(label: "Fields", value: String(columns.count))
              SQLiteInfoCard(label: "Indexes", value: String(indexes.count))
              SQLiteInfoCard(label: "Triggers", value: String(triggers.count))
            }
          }

          SQLiteSQLCodeView(
            sqls: [object.sql].compactMap { $0 } + indexes.compactMap(\.sql),
            title: "CREATE SQL"
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    } else {
      ContentUnavailableView(
        "Select a table",
        systemImage: "info.circle",
        description: Text("Select a table in Schema to inspect its information.")
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

}

private struct SQLiteInfoSection<Content: View>: View {
  let title: LocalizedStringKey
  @ViewBuilder let content: () -> Content

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title)
        .font(.headline)
      content()
    }
  }
}

private struct SQLiteInfoGrid<Content: View>: View {
  @ViewBuilder let content: () -> Content

  var body: some View {
    LazyVGrid(
      columns: [GridItem(.flexible(minimum: 160)), GridItem(.flexible(minimum: 160))],
      alignment: .leading,
      spacing: 6
    ) {
      content()
    }
  }
}

private struct SQLiteInfoCard: View {
  let label: LocalizedStringKey
  let value: String?
  let localizedValue: LocalizedStringKey?

  init(label: LocalizedStringKey, value: String) {
    self.label = label
    self.value = value
    localizedValue = nil
  }

  init(label: LocalizedStringKey, value: LocalizedStringKey) {
    self.label = label
    self.value = nil
    localizedValue = value
  }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(label)
        .foregroundStyle(.secondary)
      Spacer(minLength: 4)
      if let localizedValue {
        Text(localizedValue)
          .lineLimit(1)
          .truncationMode(.middle)
      } else {
        Text(verbatim: value ?? "")
          .lineLimit(1)
          .truncationMode(.middle)
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background(Color(nsColor: .controlBackgroundColor))
    .clipShape(.rect(cornerRadius: 7))
  }
}

private struct SQLiteAddColumnSheet: View {
  @SwiftUI.Environment(\.dismiss) private var dismiss
  let tableName: String
  let add: (SQLiteColumnDraft) -> Void
  @State private var name = ""
  @State private var declaredType = "TEXT"
  @State private var isNullable = true
  @State private var defaultValue = ""
  @State private var validationMessage: String?

  private let types = ["TEXT", "INTEGER", "REAL", "BLOB", "NUMERIC"]

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Add field")
        .font(.title2.weight(.semibold))
      Text("Add a field to \(tableName). SQLite does not reorder existing fields here.")
        .foregroundStyle(.secondary)

      Form {
        TextField("Field name", text: $name)
        Picker("Type", selection: $declaredType) {
          ForEach(types, id: \.self) { type in
            Text(type).tag(type)
          }
        }
        Toggle("Allow NULL", isOn: $isNullable)
        TextField("Default literal (optional)", text: $defaultValue)
      }
      .formStyle(.grouped)

      if let validationMessage {
        Label(validationMessage, systemImage: "exclamationmark.triangle")
          .foregroundStyle(.red)
          .font(.callout)
      }

      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { dismiss() }
        Button("Add") { submit() }
          .buttonStyle(.borderedProminent)
          .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
    .padding(22)
    .frame(width: 480, height: 390)
  }

  private func submit() {
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedName.isEmpty else {
      validationMessage = "Enter a field name."
      return
    }
    let trimmedDefault = defaultValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let parsedDefault: SQLiteValue?
    if trimmedDefault.isEmpty {
      parsedDefault = nil
    } else {
      switch declaredType {
      case "INTEGER":
        guard let value = Int64(trimmedDefault) else {
          validationMessage = "The default must be an integer."
          return
        }
        parsedDefault = .integer(value)
      case "REAL":
        guard let value = Double(trimmedDefault), value.isFinite else {
          validationMessage = "The default must be a number."
          return
        }
        parsedDefault = .real(value)
      default:
        parsedDefault = .text(defaultValue)
      }
    }
    add(
      SQLiteColumnDraft(
        name: trimmedName,
        declaredType: declaredType,
        isNullable: isNullable,
        defaultValue: parsedDefault))
  }
}

private struct SQLiteIndexDraft: Sendable {
  let name: String?
  let columns: [String]
  let isUnique: Bool
}

private struct SQLiteAddIndexSheet: View {
  @SwiftUI.Environment(\.dismiss) private var dismiss
  let tableName: String
  let columns: [SQLiteColumnInfo]
  let add: (SQLiteIndexDraft) -> Void
  @State private var name = ""
  @State private var selectedColumnIDs: Set<Int> = []
  @State private var isUnique = false
  @State private var validationMessage: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Add index")
        .font(.title2.weight(.semibold))

      Form {
        Picker("Key type", selection: $isUnique) {
          Text("INDEX").tag(false)
          Text("UNIQUE INDEX").tag(true)
        }
        .pickerStyle(.menu)
        TextField("Index name (optional)", text: $name)
      }
      .formStyle(.grouped)

      Text("Fields")
        .font(.headline)
      List(selection: $selectedColumnIDs) {
        ForEach(columns) { column in
          Label(column.name, systemImage: "circle.fill")
            .tag(column.id)
        }
      }
      .listStyle(.bordered)
      .frame(minHeight: 120)

      if let validationMessage {
        Label(validationMessage, systemImage: "exclamationmark.triangle")
          .foregroundStyle(.red)
          .font(.callout)
      }

      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { dismiss() }
        Button("Add") { submit() }
          .buttonStyle(.borderedProminent)
          .disabled(selectedColumnIDs.isEmpty)
      }
    }
    .padding(22)
    .frame(width: 480, height: 500)
  }

  private func submit() {
    let selectedColumns = columns.filter { selectedColumnIDs.contains($0.id) }
    guard !selectedColumns.isEmpty else {
      validationMessage = "Choose at least one field."
      return
    }
    add(
      SQLiteIndexDraft(
        name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : name,
        columns: selectedColumns.map(\.name),
        isUnique: isUnique))
  }
}

private enum SQLiteSQLFormatter {
  static func splitStatements(_ sql: String) -> [String] {
    let characters = Array(sql)
    var statements: [String] = []
    var statement = ""
    var quote: Character?
    var index = 0

    func appendStatement() {
      let trimmed = statement.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        statements.append(trimmed)
      }
      statement = ""
    }

    while index < characters.count {
      let character = characters[index]
      statement.append(character)

      if let activeQuote = quote {
        if character == activeQuote {
          if index + 1 < characters.count, characters[index + 1] == activeQuote {
            statement.append(characters[index + 1])
            index += 1
          } else {
            quote = nil
          }
        }
      } else if character == "'" || character == "\"" || character == "`" {
        quote = character
      } else if character == ";" {
        statement.removeLast()
        appendStatement()
      }

      index += 1
    }

    appendStatement()
    return statements
  }

  static func format(_ sql: String) -> String {
    let characters = Array(sql.trimmingCharacters(in: .whitespacesAndNewlines))
    var output = ""
    var pendingSpace = false
    var parentheses = 0
    var index = 0

    func appendPendingSpace() {
      guard pendingSpace, !output.isEmpty, output.last != "\n" else {
        pendingSpace = false
        return
      }
      output.append(" ")
      pendingSpace = false
    }

    func trimTrailingWhitespace() {
      while output.last == " " || output.last == "\n" {
        output.removeLast()
      }
    }

    while index < characters.count {
      let character = characters[index]

      if character == "'" || character == "\"" || character == "`" {
        appendPendingSpace()
        output.append(character)
        index += 1
        while index < characters.count {
          let quotedCharacter = characters[index]
          output.append(quotedCharacter)
          index += 1
          if quotedCharacter == character {
            if index < characters.count, characters[index] == character {
              output.append(characters[index])
              index += 1
            } else {
              break
            }
          }
        }
        continue
      }

      if character.isWhitespace {
        pendingSpace = true
        index += 1
        continue
      }

      if character == "(" {
        appendPendingSpace()
        output.append(character)
        parentheses += 1
        if parentheses == 1 {
          output.append("\n  ")
        }
        index += 1
        continue
      }

      if character == ")" {
        trimTrailingWhitespace()
        parentheses = max(parentheses - 1, 0)
        if parentheses == 0 {
          output.append("\n)")
        } else {
          output.append(character)
        }
        index += 1
        continue
      }

      if character == "," && parentheses == 1 {
        trimTrailingWhitespace()
        output.append(",\n  ")
        index += 1
        continue
      }

      appendPendingSpace()
      output.append(character)
      index += 1
    }

    return output.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

private struct SQLiteStructureHeader: View {
  var body: some View {
    HStack(spacing: 0) {
      Text("Field")
        .frame(width: 250, alignment: .leading)
      Text("Type")
        .frame(width: 150, alignment: .leading)
      Text("Nullable")
        .frame(width: 120, alignment: .leading)
      Text("Default")
        .frame(minWidth: 180, alignment: .leading)
    }
    .font(.caption.weight(.semibold))
    .foregroundStyle(.secondary)
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
    .background(Color.primary.opacity(0.06))
  }
}

private struct SQLiteStructureRow: View {
  let column: SQLiteColumnInfo
  let isSelected: Bool

  var body: some View {
    HStack(spacing: 0) {
      HStack(spacing: 6) {
        Image(systemName: column.primaryKeyPosition > 0 ? "key.fill" : "circle.fill")
          .font(.system(size: 8))
          .foregroundStyle(column.primaryKeyPosition > 0 ? .orange : .secondary)
        Text(column.name)
          .lineLimit(1)
          .truncationMode(.middle)
      }
      .frame(width: 250, alignment: .leading)

      Text(column.declaredType.isEmpty ? "—" : column.declaredType)
        .font(.system(.callout, design: .monospaced))
        .foregroundStyle(.secondary)
        .frame(width: 150, alignment: .leading)

      Text(column.isNullable ? LocalizedStringKey("Yes") : LocalizedStringKey("No"))
        .foregroundStyle(.secondary)
        .frame(width: 120, alignment: .leading)

      Text(verbatim: column.defaultValueSQL ?? "—")
        .font(.system(.callout, design: .monospaced))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(minWidth: 180, alignment: .leading)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
    .background(isSelected ? Color.accentColor.opacity(0.28) : .clear)
    .overlay(alignment: .bottom) {
      Rectangle()
        .fill(Color.primary.opacity(0.06))
        .frame(height: 1)
    }
  }
}

private struct SQLiteSchemaSidebar: View {
  let info: SQLiteDatabaseInfo
  let objects: [SQLiteSchemaObject]
  let selectedObjectID: String?
  let selectObject: (SQLiteSchemaObject) -> Void
  let openTableData: (SQLiteSchemaObject) -> Void
  @State private var searchText = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Schema")
        .font(.headline)
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)

      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass")
          .foregroundStyle(.secondary)
        TextField("Filter", text: $searchText)
          .textFieldStyle(.plain)
          .autocorrectionDisabled()
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .background(Color(nsColor: .textBackgroundColor))
      .clipShape(.rect(cornerRadius: 7))
      .overlay {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .stroke(Color.primary.opacity(0.12), lineWidth: 1)
      }
      .padding(.horizontal, 12)
      .padding(.bottom, 8)

      List {
        ForEach([SQLiteSchemaKind.table, .view], id: \.self) { kind in
          let kindObjects = filteredObjects.filter { $0.kind == kind }
          if !kindObjects.isEmpty {
            Section(schemaTitle(kind)) {
              ForEach(kindObjects) { object in
                Button {
                  selectObject(object)
                } label: {
                  Label(object.name, systemImage: schemaIcon(kind))
                    .lineLimit(1)
                    .truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .listRowBackground(
                  selectedObjectID == object.id
                    ? Color.accentColor.opacity(0.45)
                    : Color.clear
                )
                .highPriorityGesture(
                  TapGesture(count: 2).onEnded {
                    guard object.kind == .table || object.kind == .view else { return }
                    openTableData(object)
                  }
                )
                .contextMenu {
                  Button("Copy CREATE SQL") {
                    copyDeveloperText(object.sql ?? "")
                  }
                }
              }
            }
          }
        }
      }
      .listStyle(.sidebar)

      Divider()
      SQLiteDatabaseInfoPanel(info: info, objects: objects)
    }
    .frame(maxHeight: .infinity)
  }

  private var filteredObjects: [SQLiteSchemaObject] {
    let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return objects }
    return objects.filter { $0.name.localizedCaseInsensitiveContains(query) }
  }

  private func schemaTitle(_ kind: SQLiteSchemaKind) -> LocalizedStringKey {
    switch kind {
    case .table: return "Tables"
    case .view: return "Views"
    case .index: return "Indexes"
    case .trigger: return "Triggers"
    }
  }

  private func schemaIcon(_ kind: SQLiteSchemaKind) -> String {
    switch kind {
    case .table: return "tablecells"
    case .view: return "eye"
    case .index: return "list.number"
    case .trigger: return "bolt"
    }
  }
}

private struct SQLiteDatabaseInfoPanel: View {
  let info: SQLiteDatabaseInfo
  let objects: [SQLiteSchemaObject]

  private var tables: Int {
    objects.filter { $0.kind == .table }.count
  }

  private var views: Int {
    objects.filter { $0.kind == .view }.count
  }

  private var indexes: Int {
    objects.filter { $0.kind == .index }.count
  }

  private var triggers: Int {
    objects.filter { $0.kind == .trigger }.count
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("Database info")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)

      SQLiteInfoValueRow(label: "Tables", value: "\(tables)")
      SQLiteInfoValueRow(label: "Views", value: "\(views)")
      SQLiteInfoValueRow(label: "Indexes", value: "\(indexes)")
      SQLiteInfoValueRow(label: "Triggers", value: "\(triggers)")
      SQLiteInfoValueRow(label: "Size", value: fileSize)
      SQLiteInfoValueRow(label: "Journal", value: info.journalMode.isEmpty ? "—" : info.journalMode)

      if info.hasWAL {
        Label("WAL detected", systemImage: "bolt.horizontal")
          .font(.caption)
          .foregroundStyle(.orange)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color(nsColor: .controlBackgroundColor))
    .help(info.sourceURL.path)
  }

  private var fileSize: String {
    guard let fileSize = info.fileSize else { return "—" }
    return ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
  }
}

private struct SQLiteInfoValueRow: View {
  let label: LocalizedStringKey
  let value: String

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "circle.fill")
        .font(.system(size: 6))
        .foregroundStyle(.secondary)
      Text(label)
        .foregroundStyle(.secondary)
      Spacer(minLength: 4)
      Text(verbatim: value)
        .lineLimit(1)
        .truncationMode(.tail)
    }
    .font(.caption)
  }
}

private struct SQLiteQueryEditor: View {
  @Binding var sql: String
  let isBusy: Bool
  let run: () -> Void
  let clear: () -> Void
  let cancel: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label("SQL query", systemImage: "terminal")
          .font(.headline)
        Spacer()
        Text("One statement")
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      TextEditor(text: $sql)
        .font(.system(.body, design: .monospaced))
        .scrollContentBackground(.hidden)
        .padding(8)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(.rect(cornerRadius: 8))
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        }
        .textSelection(.enabled)

      HStack(spacing: 8) {
        Button("Run", systemImage: "play.fill", action: run)
          .buttonStyle(.borderedProminent)
          .disabled(isBusy || sql.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        if isBusy {
          Button("Cancel", action: cancel)
            .buttonStyle(.bordered)
        } else {
          Button("Clear", action: clear)
            .buttonStyle(.borderless)
        }
        Spacer()
        Text("Read-only SQL is safe; write SQL requires a confirmation and edit mode.")
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color(nsColor: .controlBackgroundColor))
  }
}

private enum SQLiteExportFormat {
  case csv
  case json
}

private struct SQLiteQueryResultView: View {
  @SwiftUI.Environment(\.locale) private var locale
  let result: SQLiteQueryResult?
  let export: (SQLiteExportFormat) -> Void
  @State private var isExportMenuPresented = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label("Query result", systemImage: "tablecells")
          .font(.headline)
        Spacer()
        if let result {
          Text(String(format: String(localized: "%lld rows", locale: locale), result.rowCount))
            .font(.caption)
            .foregroundStyle(.secondary)
          if result.isTruncated {
            Label("Result truncated", systemImage: "exclamationmark.triangle")
              .font(.caption)
              .foregroundStyle(.orange)
          }
          Label(DeveloperToolStrings.sqliteQueryCompleted, systemImage: "checkmark.circle")
            .font(.caption)
            .foregroundStyle(.secondary)
          Button {
            isExportMenuPresented.toggle()
          } label: {
            Image(systemName: "square.and.arrow.up")
          }
          .buttonStyle(.borderless)
          .help("Export query result")
          .accessibilityLabel("Export query result")
          .popover(
            isPresented: $isExportMenuPresented,
            attachmentAnchor: .point(.topTrailing),
            arrowEdge: .bottom
          ) {
            VStack(alignment: .leading, spacing: 4) {
              Button("Export CSV", systemImage: "tablecells") {
                isExportMenuPresented = false
                export(.csv)
              }
              .buttonStyle(.borderless)
              .frame(maxWidth: .infinity, alignment: .leading)

              Button("Export JSON", systemImage: "curlybraces") {
                isExportMenuPresented = false
                export(.json)
              }
              .buttonStyle(.borderless)
              .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(8)
            .frame(width: 160, alignment: .leading)
          }
        }
      }

      if let result {
        SQLiteResultTable(result: result)
      } else {
        ContentUnavailableView(
          "No query result",
          systemImage: "tablecells",
          description: Text("Run a read-only SQL query to see rows here.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color(nsColor: .windowBackgroundColor))
  }
}

private struct SQLiteResultTable: View {
  let result: SQLiteQueryResult

  private let tableTopID = "sqlite-query-result-top"

  private var columns: [SQLiteResultColumn] {
    result.columns.enumerated().map { SQLiteResultColumn(position: $0.offset, name: $0.element) }
  }

  private var tableWidth: CGFloat {
    CGFloat(max(columns.count, 1)) * 180
  }

  var body: some View {
    GeometryReader { geometry in
      ScrollViewReader { proxy in
        ScrollView([.horizontal, .vertical]) {
          VStack(alignment: .leading, spacing: 0) {
            Color.clear
              .frame(width: 1, height: 1)
              .id(tableTopID)

            HStack(spacing: 0) {
              ForEach(columns) { column in
                Text(column.name.isEmpty ? "column" : column.name)
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(.secondary)
                  .frame(width: 180, alignment: .leading)
                  .padding(.horizontal, 8)
                  .padding(.vertical, 7)
                  .fixedSize(horizontal: false, vertical: true)
              }
            }
            .background(Color.primary.opacity(0.06))

            ForEach(result.rows) { row in
              HStack(spacing: 0) {
                ForEach(values(for: row)) { item in
                  SQLiteResultCell(value: item.value)
                    .frame(width: 180, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
              }
              .overlay(alignment: .bottom) {
                Rectangle()
                  .fill(Color.primary.opacity(0.06))
                  .frame(height: 1)
              }
            }
          }
          .frame(
            minWidth: tableWidth,
            minHeight: geometry.size.height,
            alignment: .topLeading
          )
          .textSelection(.enabled)
        }
        .defaultScrollAnchor(.topLeading)
        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.45))
        .clipShape(.rect(cornerRadius: 8))
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .onAppear {
          scheduleScrollToTop(proxy)
        }
        .onChange(of: result.rowCount) { _, _ in
          scheduleScrollToTop(proxy)
        }
        .onChange(of: result.columns) { _, _ in
          scheduleScrollToTop(proxy)
        }
      }
    }
  }

  private func scheduleScrollToTop(_ proxy: ScrollViewProxy) {
    Task { @MainActor in
      await Task.yield()
      proxy.scrollTo(tableTopID, anchor: .topLeading)
    }
  }

  private func values(for row: SQLiteQueryRow) -> [SQLiteResultValue] {
    row.values.enumerated().map { SQLiteResultValue(position: $0.offset, value: $0.element) }
  }
}

private struct SQLiteResultColumn: Identifiable {
  let position: Int
  let name: String

  var id: Int { position }
}

private struct SQLiteResultValue: Identifiable {
  let position: Int
  let value: SQLiteValue

  var id: Int { position }
}

private struct SQLiteResultCell: View {
  let value: SQLiteValue

  var body: some View {
    Text(verbatim: value.displayString)
      .font(.system(.callout, design: .monospaced))
      .foregroundStyle(foregroundStyle)
      .lineLimit(1)
      .truncationMode(.tail)
      .help(value.copyString)
      .contextMenu {
        Button("Copy cell") {
          copyDeveloperText(value.copyString)
        }
      }
  }

  private var foregroundStyle: Color {
    switch value {
    case .null: return .secondary
    case .blob: return .orange
    default: return .primary
    }
  }
}
