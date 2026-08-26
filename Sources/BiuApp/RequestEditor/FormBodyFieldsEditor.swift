import BiuCore
import SwiftUI

struct FormBodyFieldsEditor: View {
  @Binding var fields: [FormField]
  let accent: Color
  let surface: Color
  let inputSurface: Color
  let dividerColor: Color
  let onDeleteAll: () -> Void

  private let fieldNameWidth: CGFloat = 180

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        actions
        columnHeader
        ForEach(fields) { field in
          fieldRow(field)
        }
        if fields.isEmpty {
          Text("No form fields")
            .frame(maxWidth: .infinity, minHeight: 96)
            .foregroundStyle(.secondary)
            .background(surface)
        }
      }
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .padding(12)
      .background(surface)
      .overlay {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .stroke(Color.primary.opacity(0.12), lineWidth: 1)
      }
      .compositingGroup()
      .clipShape(.rect(cornerRadius: 10))
      .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
      .padding(12)
    }
    .scrollContentBackground(.hidden)
    .background(surface)
  }

  private var actions: some View {
    HStack(spacing: 12) {
      Button {
        fields.append(FormField(name: "", value: ""))
      } label: {
        Label("Add", systemImage: "plus")
      }
      .buttonStyle(.borderless)
      Button(role: .destructive, action: onDeleteAll) {
        Label("Delete all", systemImage: "trash")
      }
      .buttonStyle(.borderless)
      .foregroundStyle(.red)
      .disabled(fields.isEmpty)
      Spacer()
    }
    .padding(.horizontal, 16)
    .padding(.top, 2)
    .padding(.bottom, 14)
  }

  private var columnHeader: some View {
    HStack(spacing: 12) {
      Color.clear.frame(width: 22)
      Text("Name").frame(width: fieldNameWidth, alignment: .leading)
      Text("Value").frame(maxWidth: .infinity, alignment: .leading)
      Color.clear.frame(width: 24)
      Color.clear.frame(width: 28)
    }
    .font(.caption.weight(.semibold))
    .foregroundStyle(.secondary)
    .padding(.horizontal, 16)
    .padding(.vertical, 9)
    .background(surface)
  }

  private func fieldRow(_ field: FormField) -> some View {
    let binding = fieldBinding(for: field.id)
    return HStack(spacing: 12) {
      Image(systemName: "line.3.horizontal")
        .foregroundStyle(.secondary)
        .frame(width: 22)
      TextField("name", text: binding.name)
        .textFieldStyle(.plain)
        .padding(.horizontal, 8)
        .frame(width: fieldNameWidth, height: 30)
        .background(inputSurface)
        .clipShape(.rect(cornerRadius: 5))
      TextField("value", text: binding.value)
        .textFieldStyle(.plain)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        .background(inputSurface)
        .clipShape(.rect(cornerRadius: 5))
      Toggle("", isOn: binding.enabled)
        .labelsHidden()
        .toggleStyle(.checkbox)
        .frame(width: 24)
        .tint(accent)
      Button {
        fields.removeAll { $0.id == field.id }
      } label: {
        Image(systemName: "trash")
      }
      .buttonStyle(.borderless)
      .foregroundStyle(.secondary)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity)
    .background(surface)
    .overlay(alignment: .bottom) { dividerColor.frame(height: 1) }
  }

  private func fieldBinding(for id: UUID) -> Binding<FormField> {
    Binding(
      get: { fields.first(where: { $0.id == id }) ?? FormField(id: id, name: "", value: "") },
      set: { updatedField in
        guard let index = fields.firstIndex(where: { $0.id == id }) else { return }
        fields[index] = updatedField
      })
  }
}
