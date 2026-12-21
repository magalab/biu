import AppKit
import SwiftUI

@MainActor
enum ToolStrings {
  static let validJSON: LocalizedStringKey = "Valid JSON"
  static let jsonIsValid: LocalizedStringKey = "The JSON is valid."
  static let stringEscaped: LocalizedStringKey = "String escaped."
  static let stringUnescaped: LocalizedStringKey = "String unescaped."
  static let noDifferences: LocalizedStringKey = "No differences."
  static let tokenExpired: LocalizedStringKey = "Decoded. Token is expired."
  static let tokenNotExpired: LocalizedStringKey = "Decoded. Token is not expired."
  static let hmacSecretRequiredForVerification: LocalizedStringKey =
    "Enter an HMAC secret to verify this token."
  static let signatureValid: LocalizedStringKey = "Signature is valid."
  static let signatureInvalid: LocalizedStringKey = "Signature is invalid."
  static let hmacSecretRequiredForEncoding: LocalizedStringKey =
    "Enter an HMAC secret to encode a token."
  static let tokenEncoded: LocalizedStringKey = "Token encoded."
  static let fileDigestGenerated: LocalizedStringKey = "File digest generated."
  static let fileSelectionClearedForHMAC: LocalizedStringKey =
    "File selection cleared for HMAC mode."
  static let digestGenerated: LocalizedStringKey = "Digest generated."
  static let hmacGenerated: LocalizedStringKey = "HMAC generated."
  static let timeConverted: LocalizedStringKey = "Time converted."
  static let usingCurrentTime: LocalizedStringKey = "Using the current time."
  static let urlEncoded: LocalizedStringKey = "URL encoded."
  static let urlDecoded: LocalizedStringKey = "URL decoded."
  static let urlInspected: LocalizedStringKey = "URL inspected."
  static let curlParsedSuccessfully: LocalizedStringKey = "cURL parsed successfully."
  static let sqliteLab: LocalizedStringKey = "SQLite Lab"
  static let sqliteQueryCompleted: LocalizedStringKey = "SQLite query completed."
  static let sqliteSaved: LocalizedStringKey = "SQLite copy saved."
  static let sqlitePendingChangesBeforeOpen: LocalizedStringKey =
    "Save or discard pending changes before opening another database."
  static let sqliteOperationCancelled: LocalizedStringKey = "Operation cancelled."
  static let sqliteWriteUnavailableReadOnly: LocalizedStringKey =
    "Write SQL is unavailable while the database is read-only."
  static let sqliteDirectEditUnavailableTitle: LocalizedStringKey =
    "Direct editing unavailable"
  static let sqliteDirectEditUnavailableMessage: LocalizedStringKey =
    "The database could not be opened for direct editing. You can open it read-only instead."
  static let sqliteDirectEditOpenReadOnly: LocalizedStringKey = "Open read-only"
  static let sqlitePendingChanges: LocalizedStringKey =
    "Save or discard the pending table changes before changing the table or page."
  static let sqliteTableChangesSaved: LocalizedStringKey = "SQLite table changes saved."
}

enum DeveloperStatusMessage {
  case localized(LocalizedStringKey)
  /// Keeps runtime and system error text verbatim instead of treating it as a localization key.
  case verbatim(String)
}

func copyDeveloperText(_ value: String) {
  guard !value.isEmpty else { return }
  NSPasteboard.general.clearContents()
  NSPasteboard.general.setString(value, forType: .string)
}

struct ToolHeader: View {
  let title: LocalizedStringKey
  let description: LocalizedStringKey
  let systemImage: String

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: systemImage)
        .font(.title3.weight(.semibold))
        .foregroundStyle(.tint)
        .frame(width: 38, height: 38)
        .background(Color.accentColor.opacity(0.12))
        .clipShape(.rect(cornerRadius: 10))

      VStack(alignment: .leading, spacing: 4) {
        Text(title)
          .font(.title2.weight(.semibold))
        Text(description)
          .font(.callout)
          .foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct ToolControlBar<Content: View>: View {
  private let content: Content

  init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  var body: some View {
    content
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .background(
        Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous)
      )
      .overlay {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .stroke(Color.primary.opacity(0.08), lineWidth: 1)
      }
  }
}

struct ToolPanel<Content: View>: View {
  private let content: Content

  init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  var body: some View {
    content
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .padding(12)
      .background(
        Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 10, style: .continuous)
      )
      .overlay {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .stroke(Color.primary.opacity(0.08), lineWidth: 1)
      }
  }
}

struct DeveloperTextEditor: View {
  let title: LocalizedStringKey
  @Binding var text: String
  let isEditable: Bool
  let syntax: CodeSyntaxLanguage
  let showsLineNumbers: Bool

  init(
    title: LocalizedStringKey,
    text: Binding<String>,
    isEditable: Bool = true,
    syntax: CodeSyntaxLanguage = .plain,
    showsLineNumbers: Bool = false
  ) {
    self.title = title
    self._text = text
    self.isEditable = isEditable
    self.syntax = syntax
    self.showsLineNumbers = showsLineNumbers
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text(title)
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
        Spacer()
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .background(Color.primary.opacity(0.025))
      .overlay(alignment: .bottom) {
        Color.primary.opacity(0.07).frame(height: 1)
      }

      if syntax == .json || showsLineNumbers {
        CodeTextEditor(
          text: $text,
          fontSize: 12.5,
          syntax: syntax,
          showsLineNumbers: showsLineNumbers,
          isEditable: isEditable
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
      } else {
        TextEditor(text: $text)
          .font(.system(.body, design: .monospaced))
          .scrollContentBackground(.hidden)
          .padding(10)
          .disabled(!isEditable)
          .textSelection(.enabled)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color(nsColor: .textBackgroundColor))
    .clipShape(.rect(cornerRadius: 9, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .stroke(Color.primary.opacity(0.10), lineWidth: 1)
    }
  }
}

struct DeveloperStatusView: View {
  let message: DeveloperStatusMessage?
  let isError: Bool

  var body: some View {
    if let message {
      Label {
        switch message {
        case .localized(let key):
          Text(key)
        case .verbatim(let value):
          Text(verbatim: value)
        }
      } icon: {
        Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
      }
      .font(.callout)
      .foregroundStyle(isError ? .red : .secondary)
      .textSelection(.enabled)
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background((isError ? Color.red : Color.accentColor).opacity(0.09))
      .overlay {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .stroke((isError ? Color.red : Color.accentColor).opacity(0.16), lineWidth: 1)
      }
      .clipShape(.rect(cornerRadius: 9))
    }
  }
}

struct DeveloperMenuPicker<Option: Hashable>: View {
  let title: LocalizedStringKey
  @Binding var selection: Option
  let options: [Option]
  let width: CGFloat
  let optionLabel: (Option) -> Text

  var body: some View {
    Menu {
      ForEach(options, id: \.self) { option in
        Button {
          selection = option
        } label: {
          HStack {
            optionLabel(option)
            Spacer(minLength: 12)
            if selection == option {
              Image(systemName: "checkmark")
            }
          }
        }
      }
    } label: {
      HStack(spacing: 6) {
        optionLabel(selection)
          .font(.callout.weight(.medium))
          .lineLimit(1)
        Spacer(minLength: 4)
        Image(systemName: "chevron.down")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(.secondary)
      }
      .padding(.horizontal, 10)
      .frame(width: width, height: 28, alignment: .leading)
      .background(Color(nsColor: .textBackgroundColor))
      .overlay {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .stroke(Color.primary.opacity(0.12), lineWidth: 1)
      }
      .clipShape(.rect(cornerRadius: 6, style: .continuous))
      .contentShape(Rectangle())
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    .help(title)
  }
}

struct CopyableDeveloperValueRow: View {
  let title: LocalizedStringKey
  let value: String

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Text(title)
        .frame(width: 150, alignment: .leading)
        .foregroundStyle(.secondary)
      Text(value)
        .font(.system(.body, design: .monospaced))
        .textSelection(.enabled)
        .lineLimit(1)
        .truncationMode(.middle)
      Spacer(minLength: 8)
      Button("Copy") {
        copyDeveloperText(value)
      }
      .buttonStyle(.borderless)
      .fixedSize(horizontal: true, vertical: false)
    }
  }
}
