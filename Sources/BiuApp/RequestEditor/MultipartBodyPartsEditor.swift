import BiuCore
import Foundation
import SwiftUI

struct MultipartBodyPartsEditor: View {
  @Binding var parts: [MultipartPart]
  let accent: Color
  let surface: Color
  let inputSurface: Color
  let dividerColor: Color
  let onDeleteAll: () -> Void
  let onChooseFile: (UUID) -> Void

  private let partNameWidth: CGFloat = 180

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        actions
        columnHeader
        ForEach(parts) { part in
          partRow(part)
        }
        if parts.isEmpty {
          Text("No form-data fields")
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
        parts.append(
          MultipartPart(name: "", value: "", valueKind: MultipartValueKind.text.rawValue))
      } label: {
        Label("Add", systemImage: "plus")
      }
      .buttonStyle(.borderless)
      Button(role: .destructive, action: onDeleteAll) {
        Label("Delete all", systemImage: "trash")
      }
      .buttonStyle(.borderless)
      .foregroundStyle(.red)
      .disabled(parts.isEmpty)
      Spacer()
    }
    .padding(.horizontal, 16)
    .padding(.top, 2)
    .padding(.bottom, 14)
  }

  private var columnHeader: some View {
    HStack(spacing: 12) {
      Color.clear.frame(width: 22)
      Text("Name").frame(width: partNameWidth, alignment: .leading)
      Text("Value").frame(maxWidth: .infinity, alignment: .leading)
      Color.clear.frame(width: 118)
      Color.clear.frame(width: 24)
      Color.clear.frame(width: 28)
    }
    .font(.caption.weight(.semibold))
    .foregroundStyle(.secondary)
    .padding(.horizontal, 16)
    .padding(.vertical, 9)
    .background(surface)
  }

  private func partRow(_ part: MultipartPart) -> some View {
    let binding = partBinding(for: part.id)
    let kind = valueKind(for: binding.wrappedValue)
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 12) {
        Image(systemName: "line.3.horizontal")
          .foregroundStyle(.secondary)
          .frame(width: 22)
        TextField("name", text: binding.name)
          .textFieldStyle(.plain)
          .padding(.horizontal, 8)
          .frame(width: partNameWidth, height: 30)
          .background(inputSurface)
          .clipShape(.rect(cornerRadius: 5))
        valueEditor(binding, kind: kind, id: part.id)
        valueKindMenu(binding, kind: kind)
        Toggle("", isOn: binding.enabled)
          .labelsHidden()
          .toggleStyle(.checkbox)
          .frame(width: 24)
          .tint(accent)
        Button {
          parts.removeAll { $0.id == part.id }
        } label: {
          Image(systemName: "trash")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity)
    .background(surface)
    .overlay(alignment: .bottom) { dividerColor.frame(height: 1) }
  }

  private func valueKindMenu(
    _ part: Binding<MultipartPart>,
    kind: MultipartValueKind
  ) -> some View {
    Menu {
      ForEach(MultipartValueKind.allCases) { valueKind in
        Button {
          updateValueKind(valueKind, in: part)
        } label: {
          HStack {
            Text(LocalizedStringKey(valueKind.rawValue))
            Spacer()
            if valueKind == kind {
              Image(systemName: "checkmark")
            }
          }
        }
      }
    } label: {
      HStack(spacing: 6) {
        Text(LocalizedStringKey(kind.rawValue))
          .lineLimit(1)
        Spacer(minLength: 4)
      }
      .foregroundStyle(.primary)
      .padding(.horizontal, 8)
      .frame(width: 118, height: 30)
      .background(inputSurface)
      .overlay {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
          .stroke(Color.primary.opacity(0.12), lineWidth: 1)
      }
      .clipShape(.rect(cornerRadius: 5))
      .contentShape(Rectangle())
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
  }

  @ViewBuilder
  private func valueEditor(
    _ binding: Binding<MultipartPart>,
    kind: MultipartValueKind,
    id: UUID
  ) -> some View {
    switch kind {
    case .text:
      TextField("value", text: valueBinding(binding))
        .textFieldStyle(.plain)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        .background(inputSurface)
        .clipShape(.rect(cornerRadius: 5))
    case .multiline:
      TextEditor(text: valueBinding(binding))
        .font(.system(.body, design: .monospaced))
        .autocorrectionDisabled(true)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: .infinity, minHeight: 52, maxHeight: 52, alignment: .leading)
        .padding(4)
        .background(inputSurface)
        .clipShape(.rect(cornerRadius: 5))
    case .file:
      HStack(spacing: 6) {
        TextField("file path", text: filePathBinding(binding))
          .textFieldStyle(.plain)
        Button {
          onChooseFile(id)
        } label: {
          Label("Choose", systemImage: "folder")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
      }
      .padding(.horizontal, 8)
      .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
      .background(inputSurface)
      .clipShape(.rect(cornerRadius: 5))
    }
  }

  private func partBinding(for id: UUID) -> Binding<MultipartPart> {
    Binding(
      get: { parts.first(where: { $0.id == id }) ?? MultipartPart(id: id, name: "") },
      set: { updatedPart in
        guard let index = parts.firstIndex(where: { $0.id == id }) else { return }
        parts[index] = updatedPart
      })
  }

  private func valueKind(for part: MultipartPart) -> MultipartValueKind {
    if let valueKind = part.valueKind, let kind = MultipartValueKind(rawValue: valueKind) {
      return kind
    }
    if part.filePath != nil { return .file }
    if part.value?.contains("\n") == true { return .multiline }
    return .text
  }

  private func updateValueKind(_ kind: MultipartValueKind, in part: Binding<MultipartPart>) {
    part.wrappedValue.valueKind = kind.rawValue
    switch kind {
    case .file:
      part.wrappedValue.value = nil
    case .text, .multiline:
      part.wrappedValue.filePath = nil
      if part.wrappedValue.value == nil { part.wrappedValue.value = "" }
    }
  }

  private func valueBinding(_ part: Binding<MultipartPart>) -> Binding<String> {
    Binding(
      get: { part.wrappedValue.value ?? "" },
      set: { part.wrappedValue.value = $0 })
  }

  private func filePathBinding(_ part: Binding<MultipartPart>) -> Binding<String> {
    Binding(
      get: { part.wrappedValue.filePath ?? "" },
      set: { part.wrappedValue.filePath = $0 })
  }
}
