import BiuCore
import Foundation
import SwiftUI

struct SQLiteTableStructureView: View {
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

struct SQLiteTriggersView: View {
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

struct SQLiteTableInfoView: View {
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

struct SQLiteSchemaSidebar: View {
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

      HStack(spacing: 8) {
        Image(systemName: "cylinder.split.1x2")
          .font(.caption)
          .foregroundStyle(.tint)
        Text(verbatim: info.sourceURL.lastPathComponent)
          .font(.headline)
          .lineLimit(1)
          .truncationMode(.middle)
      }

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
