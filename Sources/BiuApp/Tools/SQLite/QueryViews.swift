import BiuCore
import Foundation
import SwiftUI

struct SQLiteQueryEditor: View {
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
        Text("Read-only SQL is safe; write SQL requires a confirmation in direct edit mode.")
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

enum SQLiteExportFormat {
  case csv
  case json
}

struct SQLiteQueryResultView: View {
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
          Label(ToolStrings.sqliteQueryCompleted, systemImage: "checkmark.circle")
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
