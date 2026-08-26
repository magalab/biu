import BiuCore
import Foundation
import SwiftUI

enum BodyMode: String, CaseIterable {
  case none = "No Body"
  case json = "JSON"
  case text = "Text"
  case form = "Form"
  case multipart = "Form Data"
}

enum MultipartValueKind: String, CaseIterable, Identifiable {
  case text = "Text"
  case multiline = "Multiline text"
  case file = "File"

  var id: String { rawValue }
}

enum JSONEditorMode: String, CaseIterable {
  case raw = "Raw"
  case builder = "Builder"
}

struct RequestBodyEditor: View {
  @Binding var bodyMode: BodyMode
  @Binding var jsonEditorMode: JSONEditorMode
  @Binding var jsonBuilderItems: [JSONBuilderItem]
  @Binding var jsonBuilderSupported: Bool
  @Binding var bodyText: String
  @Binding var formFields: [FormField]
  @Binding var multipartParts: [MultipartPart]
  @Binding var status: String

  let accent: Color
  let accentSoft: Color
  let surface: Color
  let surfaceRaised: Color
  let inputSurface: Color
  let dividerColor: Color
  let onDeleteAllFormFields: () -> Void
  let onDeleteAllMultipartParts: () -> Void
  let onChooseMultipartFile: (UUID) -> Void

  @State private var isBodyModeMenuPresented = false
  @State private var isJSONEditorMenuPresented = false
  @State private var isBodyModeHovered = false
  @State private var hoveredJSONEditorMode: JSONEditorMode?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      modePicker
      bodyContent
      jsonContent
    }
    .background(surface)
    .overlay(alignment: .top) {
      Rectangle()
        .fill(dividerColor)
        .frame(height: 1)
    }
    .clipped()
    .onChange(of: jsonEditorMode, handleJSONEditorModeChange)
    .onChange(of: bodyText) { _, value in
      let normalized = normalizeJSONQuotes(value)
      if bodyMode == .json, normalized != value {
        bodyText = normalized
      }
    }
  }

  private var modePicker: some View {
    Button {
      isBodyModeMenuPresented.toggle()
    } label: {
      HStack(spacing: 8) {
        Text(LocalizedStringKey(bodyMode.rawValue)).font(.headline)
        Spacer(minLength: 8)
        Image(systemName: "chevron.down")
          .font(.caption.weight(.bold))
      }
      .foregroundStyle(.primary)
      .padding(.horizontal, 12)
      .frame(width: 180, height: 38)
      .background(surfaceRaised)
      .overlay {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(Color.primary.opacity(isBodyModeHovered ? 0.08 : 0))
      }
      .clipShape(.rect(cornerRadius: 7))
    }
    .buttonStyle(.plain)
    .contentShape(Rectangle())
    .onHover { isBodyModeHovered = $0 }
    .popover(isPresented: $isBodyModeMenuPresented, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 2) {
        ForEach([BodyMode.none, .json, .form, .multipart], id: \.self) { item in
          Button {
            bodyMode = item
            isBodyModeMenuPresented = false
          } label: {
            HStack(spacing: 8) {
              Text(LocalizedStringKey(item.rawValue))
              Spacer()
              if bodyMode == item {
                Image(systemName: "checkmark")
              }
            }
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .contentShape(Rectangle())
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(bodyMode == item ? accentSoft : .clear)
            .clipShape(.rect(cornerRadius: 6))
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .frame(maxWidth: .infinity)
        }
        if bodyMode == .text {
          Divider().padding(.vertical, 4)
          Text("Legacy Text body")
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
        }
      }
      .padding(8)
      .frame(width: 180)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(surface)
  }

  @ViewBuilder
  private var bodyContent: some View {
    switch bodyMode {
    case .none:
      VStack(spacing: 10) {
        Image(systemName: "doc.plaintext")
          .font(.system(size: 28, weight: .medium))
          .foregroundStyle(accent)
        Text("No request body")
          .font(.headline)
        Text("This request sends headers and parameters only.")
          .foregroundStyle(.secondary)
        Text("Choose a body type above when the endpoint needs a payload.")
          .font(.caption)
          .foregroundStyle(.tertiary)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    case .json:
      jsonToolbar
    case .form:
      FormBodyFieldsEditor(
        fields: $formFields,
        accent: accent,
        surface: surfaceRaised,
        inputSurface: inputSurface,
        dividerColor: dividerColor,
        onDeleteAll: onDeleteAllFormFields)
    case .multipart:
      MultipartBodyPartsEditor(
        parts: $multipartParts,
        accent: accent,
        surface: surfaceRaised,
        inputSurface: inputSurface,
        dividerColor: dividerColor,
        onDeleteAll: onDeleteAllMultipartParts,
        onChooseFile: onChooseMultipartFile)
    case .text:
      TextEditor(text: $bodyText)
        .font(.system(.body, design: .monospaced))
        .autocorrectionDisabled(true)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(8)
        .background(surfaceRaised)
    }
  }

  private var jsonToolbar: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        jsonEditorPicker
        if jsonEditorMode == .builder {
          Button {
            jsonBuilderItems.append(JSONBuilderItem(key: "key", value: ""))
          } label: {
            Label("Add field", systemImage: "plus")
          }
          .buttonStyle(.bordered)
        } else if jsonEditorMode == .raw {
          Button(action: formatJSONBody) {
            Label("Format", systemImage: "wand.and.stars")
          }
          .buttonStyle(.bordered)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      if jsonEditorMode == .raw, let jsonValidationMessage {
        Label(jsonValidationMessage, systemImage: "exclamationmark.triangle")
          .font(.caption)
          .foregroundStyle(.orange)
          .padding(.horizontal, 12)
          .padding(.bottom, 8)
      }
    }
  }

  @ViewBuilder
  private var jsonContent: some View {
    if bodyMode == .json {
      if jsonEditorMode == .builder {
        JSONBuilderEditor(items: $jsonBuilderItems)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        TextEditor(text: $bodyText)
          .font(.system(.body, design: .monospaced))
          .autocorrectionDisabled(true)
          .scrollContentBackground(.hidden)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .padding(8)
          .background(surfaceRaised)
      }
    }
  }

  private var jsonEditorPicker: some View {
    Button {
      isJSONEditorMenuPresented.toggle()
    } label: {
      HStack(spacing: 8) {
        Text(LocalizedStringKey(jsonEditorMode.rawValue))
          .font(.headline)
        Spacer(minLength: 8)
        Image(systemName: "chevron.down")
          .font(.caption.weight(.bold))
      }
      .frame(width: 136, height: 34, alignment: .leading)
      .padding(.horizontal, 10)
      .background(surfaceRaised)
      .overlay {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .stroke(Color.primary.opacity(0.14), lineWidth: 1)
      }
      .clipShape(.rect(cornerRadius: 7))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .popover(isPresented: $isJSONEditorMenuPresented, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(JSONEditorMode.allCases, id: \.self) { mode in
          Button {
            jsonEditorMode = mode
            isJSONEditorMenuPresented = false
          } label: {
            HStack(spacing: 8) {
              Text(LocalizedStringKey(mode.rawValue))
              Spacer(minLength: 8)
              if jsonEditorMode == mode {
                Image(systemName: "checkmark")
                  .foregroundStyle(accent)
              }
            }
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .background(
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(hoveredJSONEditorMode == mode ? 0.08 : 0)))
          }
          .buttonStyle(.plain)
          .onHover { hoveredJSONEditorMode = $0 ? mode : nil }
        }
      }
      .padding(8)
      .frame(width: 150)
    }
  }

  private var jsonValidationMessage: LocalizedStringKey? {
    guard !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return "JSON body is empty"
    }
    guard let data = bodyText.data(using: .utf8),
      (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil
    else {
      return "Invalid JSON; request cannot be sent"
    }
    return nil
  }

  private func handleJSONEditorModeChange(_ oldMode: JSONEditorMode, _ mode: JSONEditorMode) {
    switch mode {
    case .raw:
      if let rendered = JSONBodyBuilder().render(jsonBuilderItems) {
        bodyText = rendered
      }
    case .builder:
      if bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        bodyText = "{}"
        jsonBuilderItems = []
        jsonBuilderSupported = true
        return
      }
      guard let parsed = JSONBodyBuilder().parse(bodyText) else {
        jsonEditorMode = .raw
        jsonBuilderSupported = false
        status = "Nested JSON stays in Raw mode"
        return
      }
      jsonBuilderItems = parsed
      jsonBuilderSupported = true
    }
  }

  private func formatJSONBody() {
    guard let data = bodyText.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
      let formatted = try? JSONSerialization.data(
        withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
      let text = String(data: formatted, encoding: .utf8)
    else {
      status = "Invalid JSON; nothing to format"
      return
    }
    bodyText = text
  }

  private func normalizeJSONQuotes(_ value: String) -> String {
    value
      .replacingOccurrences(of: "“", with: "\"")
      .replacingOccurrences(of: "”", with: "\"")
      .replacingOccurrences(of: "„", with: "\"")
  }
}

private struct FormBodyFieldsEditor: View {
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

private struct MultipartBodyPartsEditor: View {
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
