import BiuCore
import SwiftUI

struct VariableRow: Identifiable, Hashable, Sendable {
  let id: UUID
  var name: String
  var value: String

  init(id: UUID = BiuID.uuidv7(), name: String, value: String) {
    self.id = id
    self.name = name
    self.value = value
  }

  static func rows(from values: [String: String]) -> [VariableRow] {
    values.keys.sorted().map { VariableRow(name: $0, value: values[$0] ?? "") }
  }
}

struct RequestVariablesEditor: View {
  @Binding var requestVariables: [VariableRow]
  let note: LocalizedStringKey
  let accent: Color
  let surface: Color
  let surfaceRaised: Color
  let inputSurface: Color
  let dividerColor: Color

  var body: some View {
    VariableRowsEditor(
      rows: $requestVariables,
      title: "Request variables",
      note: note,
      accent: accent,
      surface: surface,
      surfaceRaised: surfaceRaised,
      inputSurface: inputSurface,
      dividerColor: dividerColor)
  }
}

struct VariableRowsEditor: View {
  @Binding var rows: [VariableRow]
  let title: LocalizedStringKey
  let note: LocalizedStringKey
  let accent: Color
  let surface: Color
  let surfaceRaised: Color
  let inputSurface: Color
  let dividerColor: Color

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top, spacing: 12) {
          VStack(alignment: .leading, spacing: 3) {
            Text(title)
              .font(.title3.weight(.semibold))
            Text(note)
              .font(.callout)
              .foregroundStyle(.secondary)
          }
          Spacer(minLength: 12)
          Button {
            rows.append(VariableRow(name: "", value: ""))
          } label: {
            Label("Add variable", systemImage: "plus")
          }
          .buttonStyle(.borderless)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)

        columnHeader
        ForEach(rows) { row in
          variableRow(row)
        }
        if rows.isEmpty {
          VStack(spacing: 8) {
            Image(systemName: "text.badge.plus")
              .font(.title2)
              .foregroundStyle(.tertiary)
            Text("No variables")
              .font(.callout)
              .foregroundStyle(.tertiary)
          }
          .frame(maxWidth: .infinity, minHeight: 100)
        }
      }
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .fixedSize(horizontal: false, vertical: true)
    }
    .scrollContentBackground(.hidden)
    .background(surface)
  }

  private var columnHeader: some View {
    HStack(spacing: 12) {
      Text("Name")
        .frame(maxWidth: .infinity, alignment: .leading)
      Text("Value")
        .frame(maxWidth: .infinity, alignment: .leading)
      Color.clear.frame(width: 28)
    }
    .font(.caption.weight(.semibold))
    .foregroundStyle(.secondary)
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .background(Color.primary.opacity(0.025))
    .overlay(alignment: .bottom) {
      dividerColor.frame(height: 1)
    }
  }

  private func variableRow(_ row: VariableRow) -> some View {
    let binding = rowBinding(for: row.id)
    return HStack(spacing: 12) {
      TextField("name", text: binding.name)
        .textFieldStyle(.plain)
        .font(.system(.body, design: .monospaced))
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(inputSurface)
        .clipShape(.rect(cornerRadius: 5))
      TextField("value", text: binding.value)
        .textFieldStyle(.plain)
        .font(.system(.body, design: .monospaced))
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(inputSurface)
        .clipShape(.rect(cornerRadius: 5))
      Button {
        rows.removeAll { $0.id == row.id }
      } label: {
        Image(systemName: "trash")
      }
      .buttonStyle(.borderless)
      .foregroundStyle(.secondary)
      .frame(width: 28)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity)
    .background(surface)
    .overlay(alignment: .bottom) { dividerColor.frame(height: 1) }
  }

  private func rowBinding(for id: UUID) -> Binding<VariableRow> {
    Binding(
      get: {
        rows.first(where: { $0.id == id }) ?? VariableRow(id: id, name: "", value: "")
      },
      set: { updated in
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index] = updated
      })
  }
}
