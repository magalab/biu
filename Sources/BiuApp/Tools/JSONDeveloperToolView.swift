import BiuCore
import SwiftUI

private enum JSONToolOperation: String, CaseIterable, Identifiable {
  case format
  case compact
  case validate
  case escape
  case unescape
  case query
  case diff

  var id: String { rawValue }

  var title: LocalizedStringKey {
    switch self {
    case .format: return "Format"
    case .compact: return "Compact"
    case .validate: return "Validate"
    case .escape: return "Escape string"
    case .unescape: return "Unescape string"
    case .query: return "JSONPath"
    case .diff: return "JSON Diff"
    }
  }
}

struct JSONDeveloperToolView: View {
  @State private var input = #"""
    {
      "user": {
        "id": 123,
        "name": "Biu",
        "roles": ["developer", "tester"]
      }
    }
    """#
  @State private var comparisonInput = ""
  @State private var output = ""
  @State private var status: DeveloperStatusMessage?
  @State private var isError = false
  @State private var operation: JSONToolOperation = .format
  @State private var indentation: JSONIndentation = .twoSpaces
  @State private var path = "$.user.roles[*]"

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      DeveloperToolHeader(
        title: "JSON Lab",
        description: "Format, validate, query, compare, and transform JSON locally.",
        systemImage: "curlybraces")

      DeveloperToolControlBar {
        HStack(spacing: 10) {
          DeveloperMenuPicker(
            title: "Operation",
            selection: $operation,
            options: JSONToolOperation.allCases,
            width: 156
          ) { Text($0.title) }

          if operation == .format {
            DeveloperMenuPicker(
              title: "Indentation",
              selection: $indentation,
              options: JSONIndentation.allCases,
              width: 132
            ) { Text($0.displayName) }
          }

          if operation == .query {
            TextField("JSONPath, for example $.user.roles[*]", text: $path)
              .textFieldStyle(.roundedBorder)
              .frame(maxWidth: 360)
          }

          Spacer(minLength: 12)

          Button("Run", systemImage: "play.fill", action: run)
            .buttonStyle(.borderedProminent)
            .fixedSize(horizontal: true, vertical: false)
          Button("Copy output", systemImage: "doc.on.doc") {
            copyDeveloperText(output)
          }
          .fixedSize(horizontal: true, vertical: false)
          Button("Clear", systemImage: "trash", role: .destructive) {
            input = ""
            comparisonInput = ""
            output = ""
            status = nil
          }
          .fixedSize(horizontal: true, vertical: false)
        }
      }

      if operation == .diff {
        HStack(alignment: .top, spacing: 12) {
          DeveloperTextEditor(title: "Left JSON", text: $input)
          DeveloperTextEditor(title: "Right JSON", text: $comparisonInput)
          DeveloperTextEditor(title: "Differences", text: $output, isEditable: false)
        }
      } else {
        HStack(alignment: .top, spacing: 12) {
          DeveloperTextEditor(title: "Input", text: $input)
          DeveloperTextEditor(title: "Output", text: $output, isEditable: false)
        }
      }

      DeveloperStatusView(message: status, isError: isError)
    }
    .padding(22)
    .onChange(of: operation) { _, _ in
      status = nil
      output = ""
    }
  }

  private func run() {
    do {
      switch operation {
      case .format:
        output = try JSONDeveloperTools.format(input, indentation: indentation)
        status = .localized(DeveloperToolStrings.validJSON)
      case .compact:
        output = try JSONDeveloperTools.compact(input)
        status = .localized(DeveloperToolStrings.validJSON)
      case .validate:
        try JSONDeveloperTools.validate(input)
        output = "Valid JSON"
        status = .localized(DeveloperToolStrings.jsonIsValid)
      case .escape:
        output = try JSONDeveloperTools.escapeString(input)
        status = .localized(DeveloperToolStrings.stringEscaped)
      case .unescape:
        output = try JSONDeveloperTools.unescapeString(input)
        status = .localized(DeveloperToolStrings.stringUnescaped)
      case .query:
        let matches = try JSONDeveloperTools.query(input, path: path)
        output =
          matches.isEmpty
          ? "No matches."
          : matches.map { "\($0.path)\n\($0.value)" }.joined(separator: "\n\n")
        status = .verbatim("\(matches.count) match(es).")
      case .diff:
        let entries = try JSONDeveloperTools.diff(input, comparisonInput)
        output =
          entries.isEmpty
          ? "The JSON values are equal."
          : entries.map { entry in
            let left = entry.left ?? "—"
            let right = entry.right ?? "—"
            return "\(entry.kind.rawValue.uppercased()) \(entry.path)\n- \(left)\n+ \(right)"
          }.joined(separator: "\n\n")
        status =
          entries.isEmpty
          ? .localized(DeveloperToolStrings.noDifferences)
          : .verbatim("\(entries.count) difference(s).")
      }
      isError = false
    } catch {
      output = ""
      status = .verbatim(error.localizedDescription)
      isError = true
    }
  }
}
