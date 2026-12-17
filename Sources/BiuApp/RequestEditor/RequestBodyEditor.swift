import BiuCore
import Foundation
import SwiftUI

enum BodyMode: String, CaseIterable {
  case none = "No Body"
  case json = "JSON"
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
  @State private var isBodyModeHovered = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      toolbar
      if bodyMode == .json, jsonEditorMode == .raw, let jsonValidationMessage {
        HStack(spacing: 6) {
          Image(systemName: "exclamationmark.triangle.fill")
            .font(.caption)
          Text(jsonValidationMessage)
            .font(.caption)
        }
        .foregroundStyle(.orange)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08))
        .overlay(alignment: .bottom) {
          dividerColor.frame(height: 1)
        }
      }
      bodyContent
      jsonContent
    }
    .background(surface)
    .clipped()
    .onChange(of: jsonEditorMode, handleJSONEditorModeChange)
    .onChange(of: bodyText) { _, value in
      let normalized = normalizeJSONQuotes(value)
      if bodyMode == .json, normalized != value {
        bodyText = normalized
      }
    }
  }

  private var toolbar: some View {
    HStack(spacing: 10) {
      modePicker
      if bodyMode == .json {
        Divider()
          .frame(height: 16)
        jsonModeSwitcher
        Spacer(minLength: 8)
        if jsonEditorMode == .builder {
          Button {
            jsonBuilderItems.append(JSONBuilderItem(key: "key", value: ""))
          } label: {
            Label("Add field", systemImage: "plus")
              .font(.caption.weight(.medium))
          }
          .buttonStyle(.borderless)
          .foregroundStyle(accent)
          .padding(.horizontal, 8)
          .padding(.vertical, 5)
          .background(
            accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else if jsonEditorMode == .raw {
          Button(action: formatJSONBody) {
            Label("Format", systemImage: "wand.and.stars")
              .font(.caption.weight(.medium))
          }
          .buttonStyle(.borderless)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 8)
          .padding(.vertical, 5)
          .background(
            Color.primary.opacity(0.05),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
      } else {
        Spacer(minLength: 0)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .background(surface)
    .overlay(alignment: .bottom) {
      dividerColor.frame(height: 1)
    }
  }

  private var modePicker: some View {
    Button {
      isBodyModeMenuPresented.toggle()
    } label: {
      HStack(spacing: 6) {
        Text(LocalizedStringKey(bodyMode.rawValue))
          .font(.callout.weight(.medium))
          .lineLimit(1)
        Spacer(minLength: 4)
        Image(systemName: "chevron.down")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(.secondary)
      }
      .foregroundStyle(.primary)
      .padding(.horizontal, 10)
      .frame(width: 118, height: 28)
      .background(inputSurface)
      .overlay {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .stroke(
            Color.primary.opacity(isBodyModeHovered ? 0.18 : 0.10),
            lineWidth: 1)
      }
      .clipShape(.rect(cornerRadius: 6, style: .continuous))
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
                .font(.callout)
              Spacer()
              if bodyMode == item {
                Image(systemName: "checkmark")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(accent)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(bodyMode == item ? accentSoft : .clear)
            .clipShape(.rect(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .frame(maxWidth: .infinity)
        }
      }
      .padding(6)
      .frame(width: 148)
    }
  }

  private var jsonModeSwitcher: some View {
    HStack(spacing: 2) {
      ForEach(JSONEditorMode.allCases, id: \.self) { mode in
        let isSelected = jsonEditorMode == mode
        Button {
          jsonEditorMode = mode
        } label: {
          Text(LocalizedStringKey(mode.rawValue))
            .font(.caption.weight(isSelected ? .semibold : .regular))
            .foregroundStyle(isSelected ? .primary : .secondary)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(
              isSelected ? surfaceRaised : .clear,
              in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .shadow(color: isSelected ? .black.opacity(0.06) : .clear, radius: 1, y: 0.5)
        }
        .buttonStyle(.plain)
      }
    }
    .padding(2)
    .background(
      Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
  }

  @ViewBuilder
  private var bodyContent: some View {
    switch bodyMode {
    case .none:
      VStack(spacing: 10) {
        Image(systemName: "doc.plaintext")
          .font(.system(size: 28, weight: .medium))
          .foregroundStyle(.tertiary)
        Text("No request body")
          .font(.headline)
        Text("This request sends headers and parameters only.")
          .font(.callout)
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    case .json:
      EmptyView()
    case .form:
      FormBodyFieldsEditor(
        fields: $formFields,
        accent: accent,
        surface: surface,
        inputSurface: inputSurface,
        dividerColor: dividerColor,
        onDeleteAll: onDeleteAllFormFields)
    case .multipart:
      MultipartBodyPartsEditor(
        parts: $multipartParts,
        accent: accent,
        surface: surface,
        inputSurface: inputSurface,
        dividerColor: dividerColor,
        onDeleteAll: onDeleteAllMultipartParts,
        onChooseFile: onChooseMultipartFile)
    }
  }

  @ViewBuilder
  private var jsonContent: some View {
    if bodyMode == .json {
      if jsonEditorMode == .builder {
        JSONBuilderEditor(items: $jsonBuilderItems)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        CodeTextEditor(
          text: $bodyText,
          fontSize: 12.5,
          syntax: .json,
          showsLineNumbers: true
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(surface)
        .clipped()
      }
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
    guard let formatted = try? JSONDeveloperTools.format(bodyText, indentation: .twoSpaces) else {
      onMessage("Invalid JSON; nothing to format")
      return
    }
    bodyText = formatted
  }

  private func normalizeJSONQuotes(_ value: String) -> String {
    value
      .replacingOccurrences(of: "“", with: "\"")
      .replacingOccurrences(of: "”", with: "\"")
      .replacingOccurrences(of: "„", with: "\"")
  }
}
