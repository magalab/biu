import BiuCore
import SwiftUI

struct CurlView: View {
  let onImportRequest: (RequestDocument) -> Void
  @State private var command = """
    curl --request POST https://api.example.test/users \\
      --header 'Content-Type: application/json' \\
      --data-raw '{"name":"Biu"}'
    """
  @State private var parsedRequest: RequestDocument?
  @State private var status: DeveloperStatusMessage?
  @State private var isError = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      ToolHeader(
        title: "Import cURL",
        description: "Turn a common cURL command into a request in the current workspace.",
        systemImage: "terminal")

      ToolControlBar {
        HStack(spacing: 8) {
          Button("Parse", systemImage: "doc.text.magnifyingglass", action: parse)
            .buttonStyle(.borderedProminent)
            .fixedSize(horizontal: true, vertical: false)
          Button("Clear", systemImage: "trash", role: .destructive) {
            command = ""
            parsedRequest = nil
            status = nil
          }
          .fixedSize(horizontal: true, vertical: false)
          Spacer(minLength: 12)
          Button("Import request", systemImage: "square.and.arrow.down") {
            if let parsedRequest {
              onImportRequest(parsedRequest)
            }
          }
          .buttonStyle(.bordered)
          .fixedSize(horizontal: true, vertical: false)
          .disabled(parsedRequest == nil)
        }
      }

      HStack(alignment: .top, spacing: 12) {
        DeveloperTextEditor(title: "cURL command", text: $command)
        ToolPanel {
          VStack(alignment: .leading, spacing: 10) {
            Text("Request preview")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.secondary)

            if let parsedRequest {
              ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                  previewRow("Name", parsedRequest.name)
                  previewRow("Method", parsedRequest.method.rawValue)
                  previewRow("URL", parsedRequest.url)
                  previewRow("Headers", "\(parsedRequest.headers.count)")
                  previewRow("Body", bodyDescription(parsedRequest.body))
                  if parsedRequest.auth.enabled {
                    previewRow("Auth", parsedRequest.auth.kind)
                  }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
              }
            } else {
              ContentUnavailableView(
                "No request parsed",
                systemImage: "arrow.down.doc",
                description: Text("Paste a cURL command and choose Parse.")
              )
              .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
          }
        }
      }
      DeveloperStatusView(message: status, isError: isError)
    }
    .padding(20)
    .onAppear {
      if parsedRequest == nil && !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        parse()
      }
    }
    .onChange(of: command) { _, newValue in
      guard !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        parsedRequest = nil
        status = nil
        isError = false
        return
      }
      parse()
    }
  }

  private func parse() {
    do {
      parsedRequest = try CurlImporter.parse(command)
      status = .localized(ToolStrings.curlParsedSuccessfully)
      isError = false
    } catch {
      parsedRequest = nil
      status = .verbatim(error.localizedDescription)
      isError = true
    }
  }

  private func previewRow(_ title: LocalizedStringKey, _ value: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Text(title)
        .foregroundStyle(.secondary)
        .frame(width: 90, alignment: .leading)
      Text(value)
        .font(.system(.body, design: .monospaced))
        .textSelection(.enabled)
        .lineLimit(2)
        .truncationMode(.middle)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func bodyDescription(_ body: RequestBody) -> String {
    switch body {
    case .none: return "None"
    case .json(let value): return "JSON (\(value.utf8.count) bytes)"
    case .form(let fields): return "Form (\(fields.count) fields)"
    case .multipart(let parts): return "Multipart (\(parts.count) parts)"
    }
  }
}
