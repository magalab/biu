import BiuCore
import SwiftUI

private enum URLToolOperation: String, CaseIterable, Identifiable {
  case encode
  case decode
  case inspect

  var id: String { rawValue }

  var title: LocalizedStringKey {
    switch self {
    case .encode: return "Encode"
    case .decode: return "Decode"
    case .inspect: return "Inspect"
    }
  }
}

struct URLDeveloperToolView: View {
  @State private var input = ""
  @State private var output = ""
  @State private var operation: URLToolOperation = .inspect
  @State private var status: DeveloperStatusMessage?
  @State private var isError = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      DeveloperToolHeader(
        title: "URL Tools",
        description: "Encode query values or inspect every component of a URL.",
        systemImage: "link")

      DeveloperToolControlBar {
        HStack(spacing: 10) {
          Picker("Operation", selection: $operation) {
            ForEach(URLToolOperation.allCases) { operation in
              Text(operation.title).tag(operation)
            }
          }
          .pickerStyle(.segmented)
          .frame(width: 260)
          Spacer(minLength: 12)
          Button("Run", systemImage: "play.fill", action: run)
            .buttonStyle(.borderedProminent)
            .fixedSize(horizontal: true, vertical: false)
          Button("Copy output", systemImage: "doc.on.doc") {
            copyDeveloperText(output)
          }
          .fixedSize(horizontal: true, vertical: false)
        }
      }

      HStack(alignment: .top, spacing: 12) {
        DeveloperTextEditor(title: "Input", text: $input)
        DeveloperTextEditor(title: "Output", text: $output, isEditable: false)
      }
      DeveloperStatusView(message: status, isError: isError)
    }
    .padding(22)
  }

  private func run() {
    do {
      switch operation {
      case .encode:
        output = EncodingDeveloperTools.urlEncode(input)
        status = .localized(DeveloperToolStrings.urlEncoded)
      case .decode:
        output = try EncodingDeveloperTools.urlDecode(input)
        status = .localized(DeveloperToolStrings.urlDecoded)
      case .inspect:
        let value = try URLDeveloperTools.inspect(input)
        var lines = [
          "Scheme: \(value.scheme ?? "—")",
          "User: \(value.user ?? "—")",
          "Host: \(value.host ?? "—")",
          "Port: \(value.port.map(String.init) ?? "—")",
          "Path: \(value.path.isEmpty ? "—" : value.path)",
          "Query: \(value.query ?? "—")",
          "Fragment: \(value.fragment ?? "—")",
        ]
        if !value.queryItems.isEmpty {
          lines.append("")
          lines.append("Query items:")
          lines.append(contentsOf: value.queryItems.map { "\($0.name) = \($0.value ?? "")" })
        }
        output = lines.joined(separator: "\n")
        status = .localized(DeveloperToolStrings.urlInspected)
      }
      isError = false
    } catch {
      output = ""
      status = .verbatim(error.localizedDescription)
      isError = true
    }
  }
}
