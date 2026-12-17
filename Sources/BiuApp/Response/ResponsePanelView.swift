import AppKit
import BiuCore
import SwiftUI

enum ResponseTab: String, CaseIterable {
  case preview = "Preview"
  case headers = "Headers"
  case cookies = "Cookies"
  case tests = "Tests"

  static func visibleTabs(for protocolName: String) -> [ResponseTab] {
    protocolName.caseInsensitiveCompare("gRPC") == .orderedSame
      ? [.preview, .headers, .tests]
      : allCases
  }
}

enum ResponseBodyMode: String, CaseIterable {
  case raw = "Raw"
  case pretty = "Pretty JSON"
  case tree = "Tree"

  var pickerTitle: LocalizedStringKey {
    switch self {
    case .raw: "Raw"
    case .pretty: "JSON"
    case .tree: "Tree"
    }
  }
}

struct ResponsePanelView: View {
  let surface: Color
  let surfaceRaised: Color
  let accent: Color
  let status: String
  let isSending: Bool
  let protocolName: String
  let statusCode: Int?
  let duration: String
  let byteCount: Int
  let response: String
  let bodyData: Data?
  let contentType: String
  let headerRows: [ResponseHeaderRow]
  let cookieRows: [ResponseCookieRow]
  let prettyResponse: String
  let responseTree: [JSONTreeNode]
  let graphqlErrors: [GraphQLError]
  let responseIsTruncated: Bool
  let mediaPreviewURL: URL?
  let fullResponseCaptureSupported: Bool
  let assertionEvaluations: [AssertionEvaluation]
  @Binding var responseTab: ResponseTab
  @Binding var bodyMode: ResponseBodyMode
  @Binding var isSearchPresented: Bool
  @Binding var searchText: String
  @Binding var captureFullResponse: Bool
  let workspaceAvailable: Bool
  let canSaveFullResponse: Bool
  let onSaveFullResponse: () -> Void
  let responseRunID: UUID?
  let responseHistory: [RunSummary]
  @State private var isBodyModeHovered = false
  @State private var isCopyHovered = false
  @State private var isResponseCopied = false
  @State private var copyFeedbackToken = 0
  @State private var isSearchHovered = false
  @State private var isCaptureHovered = false
  @State private var diffRequest: ResponseDiffRequest?

  private var normalizedContentType: String {
    contentType.split(separator: ";", maxSplits: 1).first.map(String.init)?.lowercased() ?? ""
  }

  private var isJSON: Bool {
    normalizedContentType == "application/json"
      || normalizedContentType.hasSuffix("+json")
      || !prettyResponse.isEmpty
  }

  private var isImage: Bool { normalizedContentType.hasPrefix("image/") }
  private var isAudio: Bool { normalizedContentType.hasPrefix("audio/") }
  private var isVideo: Bool { normalizedContentType.hasPrefix("video/") }

  private var availableBodyModes: [ResponseBodyMode] {
    var modes: [ResponseBodyMode] = [.raw]
    if isJSON && !prettyResponse.isEmpty { modes.append(.pretty) }
    if isJSON && !responseTree.isEmpty { modes.append(.tree) }
    return modes
  }

  private var comparableHistory: [RunSummary] {
    guard let responseRunID,
      let latestRun = responseHistory.first,
      latestRun.id == responseRunID,
      latestRun.responseBody != nil
    else { return [] }
    return responseHistory.filter { !($0.responseBody ?? "").isEmpty }
  }

  private var canCompareResponses: Bool {
    responseTab == .preview && isJSON && comparableHistory.count >= 2
  }

  private var hasResponseContent: Bool {
    statusCode != nil
      || !response.isEmpty
      || bodyData != nil
      || !headerRows.isEmpty
      || !cookieRows.isEmpty
      || !assertionEvaluations.isEmpty
      || !graphqlErrors.isEmpty
  }

  private var shouldShowToolbar: Bool {
    hasResponseContent || captureFullResponse || isSearchPresented
  }

  var body: some View {
    VStack(spacing: 0) {
      ResponsePanelHeader(
        surface: surface,
        surfaceRaised: surfaceRaised,
        accent: accent,
        status: status,
        isSending: isSending,
        protocolName: protocolName,
        statusCode: statusCode,
        duration: duration,
        byteCount: byteCount,
        headerRows: headerRows,
        cookieRows: cookieRows,
        assertionEvaluations: assertionEvaluations,
        responseTab: $responseTab
      )
      if shouldShowToolbar {
        toolbar
      }
      content
    }
    .background(surface)
    .onChange(of: responseTab) { _, _ in
      isSearchPresented = false
      searchText = ""
    }
    .onChange(of: protocolName) { _, _ in
      if !visibleResponseTabs.contains(responseTab) {
        responseTab = .preview
      }
    }
    .sheet(item: $diffRequest) { request in
      ResponseDiffView(
        runs: request.runs, surface: surface, surfaceRaised: surfaceRaised, accent: accent)
    }
    .task(id: copyFeedbackToken) {
      guard copyFeedbackToken > 0 else { return }
      try? await Task.sleep(for: .milliseconds(1400))
      guard !Task.isCancelled else { return }
      isResponseCopied = false
    }
  }

  private var toolbar: some View {
    HStack(spacing: 10) {
      if responseTab == .preview && availableBodyModes.count > 1 {
        Picker("Body view", selection: $bodyMode) {
          ForEach(availableBodyModes, id: \.self) { mode in
            Text(mode.pickerTitle).tag(mode)
          }
        }
        .labelsHidden()
        .frame(width: 126)
        .padding(3)
        .background(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.primary.opacity(isBodyModeHovered ? 0.08 : 0))
        )
        .onHover { isBodyModeHovered = $0 }
      }
      if responseTab == .preview && isImage {
        Label("Image preview", systemImage: "photo")
          .font(.caption)
          .foregroundStyle(.secondary)
      } else if responseTab == .preview && (isAudio || isVideo) {
        Label("Media preview", systemImage: isVideo ? "film" : "waveform")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      if isSearchPresented && responseTab != .tests {
        TextField("Find in response", text: $searchText)
          .textFieldStyle(.roundedBorder)
          .frame(minWidth: 150, maxWidth: 240)
      }
      Spacer()
      if canCompareResponses {
        Button {
          diffRequest = ResponseDiffRequest(runs: comparableHistory)
        } label: {
          Label("Compare", systemImage: "arrow.left.arrow.right")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help("Compare this response with a previous JSON response")
      }
      if responseTab == .preview && !isImage && !isAudio && !isVideo
        && (!response.isEmpty || !prettyResponse.isEmpty)
      {
        Button {
          let textToCopy =
            effectiveBodyMode == .pretty && !prettyResponse.isEmpty ? prettyResponse : response
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(textToCopy, forType: .string)
          isResponseCopied = true
          copyFeedbackToken += 1
        } label: {
          Image(systemName: isResponseCopied ? "checkmark" : "doc.on.doc")
            .foregroundStyle(isResponseCopied ? .green : .secondary)
            .frame(width: 22, height: 22)
        }
        .buttonStyle(.borderless)
        .padding(3)
        .background(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.primary.opacity(isCopyHovered ? 0.08 : 0))
        )
        .onHover { isCopyHovered = $0 }
        .help(isResponseCopied ? "Copied" : "Copy response")
        .accessibilityLabel(isResponseCopied ? "Copied" : "Copy response")
      }
      if responseTab != .tests {
        Button {
          isSearchPresented.toggle()
          if !isSearchPresented { searchText = "" }
        } label: {
          Image(systemName: isSearchPresented ? "xmark" : "magnifyingglass")
            .frame(width: 22, height: 22)
        }
        .buttonStyle(.borderless)
        .padding(3)
        .background(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.primary.opacity(isSearchHovered ? 0.08 : 0))
        )
        .onHover { isSearchHovered = $0 }
        .help("Find in response (⌘F)")
      }
      if responseTab == .preview && workspaceAvailable && fullResponseCaptureSupported {
        fullResponseMenu
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
    .background(surface)
  }

  private var fullResponseMenu: some View {
    Menu {
      Toggle("Capture full", isOn: $captureFullResponse)
        .toggleStyle(.checkbox)
        .help(
          "Capture the complete response to a temporary file on the next send. It may contain cookies, tokens, or other sensitive data."
        )

      if captureFullResponse {
        Label("May include sensitive data", systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(.orange)
          .help(
            "Captured responses are raw bytes and may include cookies, tokens, or other sensitive data."
          )
      }

      if canSaveFullResponse {
        Divider()
        Button(action: onSaveFullResponse) {
          Label("Save full response", systemImage: "square.and.arrow.down")
        }
        .help(
          "Save full response. The saved file may include cookies, tokens, or other sensitive data."
        )
      }
    } label: {
      Image(systemName: captureFullResponse ? "doc.badge.arrow.down.fill" : "ellipsis.circle")
        .frame(width: 22, height: 22)
    }
    .menuStyle(.borderlessButton)
    .controlSize(.small)
    .accessibilityLabel("More response actions")
    .help("More response actions")
    .frame(width: 30, height: 28)
    .fixedSize(horizontal: true, vertical: false)
    .onHover { isCaptureHovered = $0 }
    .background(
      RoundedRectangle(cornerRadius: 6, style: .continuous)
        .fill(Color.primary.opacity(isCaptureHovered ? 0.08 : 0))
    )
  }

  @ViewBuilder
  private var content: some View {
    switch responseTab {
    case .preview:
      previewContent
    case .headers:
      ResponseHeadersTableView(
        rows: filteredHeaderRows, surface: surface, surfaceRaised: surfaceRaised)
    case .cookies:
      ResponseCookiesTableView(
        rows: filteredCookieRows, surface: surface, surfaceRaised: surfaceRaised)
    case .tests:
      ScrollView {
        AssertionResultsView(evaluations: assertionEvaluations)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(16)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  @ViewBuilder
  private var previewContent: some View {
    VStack(spacing: 0) {
      if protocolName.caseInsensitiveCompare("GraphQL") == .orderedSame, !graphqlErrors.isEmpty {
        GraphQLErrorsSummaryView(errors: graphqlErrors)
      }
      ResponsePreviewView(
        accent: accent,
        response: response,
        bodyData: bodyData,
        prettyResponse: prettyResponse,
        responseTree: responseTree,
        responseIsTruncated: responseIsTruncated,
        mediaPreviewURL: mediaPreviewURL,
        isJSON: isJSON,
        isImage: isImage,
        isAudio: isAudio,
        isVideo: isVideo,
        bodyMode: effectiveBodyMode,
        searchText: searchText)
    }
  }

  private var effectiveBodyMode: ResponseBodyMode {
    availableBodyModes.contains(bodyMode) ? bodyMode : .raw
  }

  private var visibleResponseTabs: [ResponseTab] {
    ResponseTab.visibleTabs(for: protocolName)
  }

  private var filteredHeaderRows: [ResponseHeaderRow] {
    guard !searchText.isEmpty else { return headerRows }
    return headerRows.filter {
      $0.name.localizedCaseInsensitiveContains(searchText)
        || $0.value.localizedCaseInsensitiveContains(searchText)
    }
  }

  private var filteredCookieRows: [ResponseCookieRow] {
    guard !searchText.isEmpty else { return cookieRows }
    return cookieRows.filter {
      [$0.name, $0.value, $0.domain, $0.path]
        .contains { $0.localizedCaseInsensitiveContains(searchText) }
    }
  }

}

private struct GraphQLErrorsSummaryView: View {
  let errors: [GraphQLError]

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Label("GraphQL errors", systemImage: "exclamationmark.triangle.fill")
        .font(.headline)
        .foregroundStyle(.orange)
      ForEach(errors.indices, id: \.self) { index in
        let error = errors[index]
        VStack(alignment: .leading, spacing: 2) {
          Text(error.message)
          if let path = error.path, !path.isEmpty {
            Text("Path: \(path)")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .textSelection(.enabled)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(Color.orange.opacity(0.08))
  }
}
