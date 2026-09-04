import BiuCore
import SwiftUI

enum SQLiteDetailTab: Hashable {
  case tableData
  case structure
  case triggers
  case info
  case query
}

struct SQLiteTableDataView: View {
  @SwiftUI.Environment(\.locale) private var locale
  let data: SQLiteTableData
  let editedRows: [UUID: SQLiteTableRow]
  let isBusy: Bool
  let reload: () -> Void
  let previousPage: () -> Void
  let nextPage: () -> Void
  let save: () -> Void
  let discard: () -> Void
  let editCell: (SQLiteTableRow, Int, SQLiteValue) -> Void
  let reportError: (String) -> Void

  @State private var editingCell: EditingCell?
  @State private var editingText = ""
  @State private var columnWidths: [Int: CGFloat] = [:]
  @State private var hiddenColumnIDs: Set<Int> = []
  @State private var isColumnPickerPresented = false
  @State private var resizingColumnID: Int?
  @State private var resizeStartWidth: CGFloat = 180

  private var hasEdits: Bool { !editedRows.isEmpty }
  private var visibleColumns: [SQLiteColumnInfo] {
    data.columns.filter { !hiddenColumnIDs.contains($0.id) }
  }
  private var tableWidth: CGFloat {
    visibleColumns.reduce(0) { $0 + columnWidth(for: $1.id) }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      header
      table
      footer
    }
    .padding(.horizontal, 14)
    .padding(.bottom, 8)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .onExitCommand(perform: cancelEditing)
    .onChange(of: data.tableName) { _, _ in
      columnWidths = [:]
      hiddenColumnIDs = []
    }
    .onChange(of: data.columns.map(\.id)) { _, columnIDs in
      let validIDs = Set(columnIDs)
      hiddenColumnIDs.formIntersection(validIDs)
      columnWidths = columnWidths.filter { validIDs.contains($0.key) }
    }
  }

  private var header: some View {
    HStack(spacing: 10) {
      Label(data.tableName, systemImage: "tablecells")
        .font(.headline)
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

      if hasEdits {
        Label(
          String(
            format: String(localized: "%lld pending changes", locale: locale),
            Int64(editedRows.count)),
          systemImage: "pencil.circle"
        )
        .font(.caption)
        .foregroundStyle(.orange)
      }

      Spacer(minLength: 0)

      Button {
        isColumnPickerPresented.toggle()
      } label: {
        Image(systemName: "rectangle.3.group")
      }
      .buttonStyle(.borderless)
      .help("Show columns")
      .accessibilityLabel("Show columns")
      .popover(
        isPresented: $isColumnPickerPresented,
        attachmentAnchor: .point(.topTrailing),
        arrowEdge: .bottom
      ) {
        SQLiteColumnVisibilityPopover(
          columns: data.columns,
          hiddenColumnIDs: $hiddenColumnIDs,
          reset: {
            hiddenColumnIDs = []
            columnWidths = [:]
          },
          reportError: reportError)
      }

      Button("Refresh", systemImage: "arrow.clockwise", action: reload)
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .help("Refresh table data")
        .disabled(isBusy || hasEdits)
    }
    .padding(.vertical, 6)
  }

  private var table: some View {
    GeometryReader { geometry in
      ScrollView([.horizontal, .vertical]) {
        VStack(alignment: .leading, spacing: 0) {
          HStack(spacing: 0) {
            ForEach(visibleColumns) { column in
              SQLiteTableHeader(
                column: column,
                width: columnWidth(for: column.id),
                resizeChanged: { translation in
                  resizeColumn(column.id, translation: translation)
                },
                resizeEnded: { resizingColumnID = nil })
            }
          }
          .background(Color.primary.opacity(0.06))

          ForEach(data.rows) { row in
            HStack(spacing: 0) {
              ForEach(visibleColumns) { column in
                if let columnIndex = data.columns.firstIndex(where: { $0.id == column.id }) {
                  cell(
                    row: row,
                    columnIndex: columnIndex,
                    width: columnWidth(for: column.id))
                }
              }
            }
            .overlay(alignment: .bottom) {
              Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 1)
            }
          }

          if visibleColumns.isEmpty {
            Text("Keep at least one column visible.")
              .foregroundStyle(.secondary)
              .padding(16)
          } else if data.rows.isEmpty {
            Text("No rows")
              .foregroundStyle(.secondary)
              .padding(16)
          }
        }
        .frame(
          minWidth: max(tableWidth, 1),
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
    }
  }

  @ViewBuilder
  private func cell(row: SQLiteTableRow, columnIndex: Int, width: CGFloat) -> some View {
    let value = editedRows[row.id]?.values[columnIndex] ?? row.values[columnIndex]
    let isEditing = editingCell == EditingCell(rowID: row.id, columnIndex: columnIndex)

    if isEditing {
      TextField("", text: $editingText)
        .textFieldStyle(.roundedBorder)
        .font(.system(.callout, design: .monospaced))
        .frame(width: max(width - 16, 80))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .onSubmit {
          _ = commitEditing()
        }
    } else {
      Text(verbatim: value.displayString)
        .font(.system(.callout, design: .monospaced))
        .foregroundStyle(value.isEditable ? .primary : .secondary)
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(width: width - 16, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .help(value.copyString)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
          beginEditing(row: row, columnIndex: columnIndex, value: value)
        }
        .contextMenu {
          Button("Copy cell") {
            copyDeveloperText(value.copyString)
          }
        }
    }
  }

  private var footer: some View {
    HStack(spacing: 8) {
      Button("Previous page", systemImage: "chevron.left", action: previousPage)
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .disabled(isBusy || data.page == 0 || hasEdits)

      Text(String(format: String(localized: "Page %lld", locale: locale), Int64(data.page + 1)))
        .font(.caption)
        .foregroundStyle(.secondary)

      Button("Next page", systemImage: "chevron.right", action: nextPage)
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .disabled(isBusy || !data.hasMore || hasEdits)

      Spacer()

      if hasEdits {
        Button("Discard") {
          cancelEditing()
          discard()
        }
        .buttonStyle(.borderless)
        Button("Save changes", systemImage: "checkmark") {
          guard commitEditing() else { return }
          save()
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut("s", modifiers: [.command])
        .disabled(isBusy)
      }
    }
  }

  private func beginEditing(row: SQLiteTableRow, columnIndex: Int, value: SQLiteValue) {
    guard data.canEdit, value.isEditable else { return }
    editingCell = EditingCell(rowID: row.id, columnIndex: columnIndex)
    editingText = value.editingText
  }

  @discardableResult
  private func commitEditing() -> Bool {
    guard let editingCell,
      let row = data.rows.first(where: { $0.id == editingCell.rowID })
    else {
      cancelEditing()
      return true
    }
    let originalValue = row.values[editingCell.columnIndex]
    guard let value = SQLiteTableValueParser.parse(editingText, as: originalValue) else {
      reportError(SQLiteTableValueParser.errorMessage(for: originalValue))
      return false
    }
    editCell(row, editingCell.columnIndex, value)
    cancelEditing()
    return true
  }

  private func cancelEditing() {
    editingCell = nil
    editingText = ""
  }

  private func columnWidth(for columnID: Int) -> CGFloat {
    min(max(columnWidths[columnID] ?? 180, 110), 520)
  }

  private func resizeColumn(_ columnID: Int, translation: CGFloat) {
    if resizingColumnID != columnID {
      resizingColumnID = columnID
      resizeStartWidth = columnWidth(for: columnID)
    }
    columnWidths[columnID] = min(max(resizeStartWidth + translation, 110), 520)
  }

  private struct EditingCell: Equatable {
    let rowID: UUID
    let columnIndex: Int
  }
}

private struct SQLiteColumnVisibilityPopover: View {
  let columns: [SQLiteColumnInfo]
  @Binding var hiddenColumnIDs: Set<Int>
  let reset: () -> Void
  let reportError: (String) -> Void

  private var visibleColumnCount: Int {
    columns.count - hiddenColumnIDs.count
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Columns")
        .font(.headline)

      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 4) {
          ForEach(columns) { column in
            Toggle(
              isOn: Binding(
                get: { !hiddenColumnIDs.contains(column.id) },
                set: { isVisible in
                  if isVisible {
                    hiddenColumnIDs.remove(column.id)
                  } else if visibleColumnCount > 1 {
                    hiddenColumnIDs.insert(column.id)
                  } else {
                    reportError("Keep at least one column visible.")
                  }
                })
            ) {
              Text(column.name)
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .toggleStyle(.checkbox)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .frame(maxHeight: 300)

      Divider()

      Button("Reset columns", action: reset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .buttonStyle(.borderless)
    }
    .padding(12)
    .frame(width: 260, alignment: .leading)
  }
}

private struct SQLiteTableHeader: View {
  let column: SQLiteColumnInfo
  let width: CGFloat
  let resizeChanged: (CGFloat) -> Void
  let resizeEnded: () -> Void

  var body: some View {
    HStack(spacing: 0) {
      HStack(spacing: 4) {
        Text(column.name)
          .lineLimit(1)
          .truncationMode(.middle)
        if column.primaryKeyPosition > 0 {
          Image(systemName: "key.fill")
            .font(.system(size: 9))
            .foregroundStyle(.orange)
        }
      }
      .frame(width: width - 6, alignment: .leading)
      .padding(.leading, 8)
      .padding(.vertical, 7)

      Rectangle()
        .fill(Color.primary.opacity(0.16))
        .frame(width: 6)
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 1)
            .onChanged { value in
              resizeChanged(value.translation.width)
            }
            .onEnded { _ in
              resizeEnded()
            })
    }
    .font(.caption.weight(.semibold))
    .foregroundStyle(.secondary)
    .frame(width: width, alignment: .leading)
    .fixedSize(horizontal: false, vertical: true)
    .help(column.declaredType)
  }
}

private enum SQLiteTableValueParser {
  static func parse(_ text: String, as original: SQLiteValue) -> SQLiteValue? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.caseInsensitiveCompare("NULL") == .orderedSame {
      return .null
    }
    switch original {
    case .integer:
      guard let value = Int64(trimmed) else { return nil }
      return .integer(value)
    case .real:
      guard let value = Double(trimmed), value.isFinite else { return nil }
      return .real(value)
    case .text, .null:
      return .text(text)
    case .blob:
      return nil
    }
  }

  static func errorMessage(for value: SQLiteValue) -> String {
    switch value {
    case .integer:
      return "Enter a valid integer or NULL."
    case .real:
      return "Enter a valid number or NULL."
    case .blob:
      return "BLOB values cannot be edited in the table view yet."
    case .text, .null:
      return "The value could not be edited."
    }
  }
}

extension SQLiteValue {
  fileprivate var isEditable: Bool {
    if case .blob = self { return false }
    return true
  }

  fileprivate var editingText: String {
    switch self {
    case .null:
      return ""
    default:
      return displayString
    }
  }
}
