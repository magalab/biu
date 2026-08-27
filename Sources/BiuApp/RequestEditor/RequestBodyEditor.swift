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
  let onMessage: (String) -> Void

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
        onMessage("Nested JSON stays in Raw mode")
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
      onMessage("Invalid JSON; nothing to format")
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
