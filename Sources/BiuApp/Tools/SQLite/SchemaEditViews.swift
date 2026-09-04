import BiuCore
import Foundation
import SwiftUI

struct SQLiteAddColumnSheet: View {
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

struct SQLiteIndexDraft: Sendable {
  let name: String?
  let columns: [String]
  let isUnique: Bool
}

struct SQLiteAddIndexSheet: View {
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
