import AppKit
import BiuCore
import SwiftUI

enum ResponseTab: String, CaseIterable {
  case preview = "Preview"
  case headers = "Response Headers"
  case cookies = "Cookies"
  case tests = "Tests"

  static func visibleTabs(for protocolName: String) -> [ResponseTab] {
    protocolName.caseInsensitiveCompare("gRPC") == .orderedSame
      ? [.preview, .headers, .tests]
      : allCases
  }

  func title(for protocolName: String) -> String {
    if self == .headers && protocolName.caseInsensitiveCompare("gRPC") == .orderedSame {
      return "Metadata"
    }
    return rawValue
  }
}

enum ResponseBodyMode: String, CaseIterable {
  case raw = "Raw"
  case pretty = "Pretty JSON"
  case tree = "Tree"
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
  @State private var isBodyModeHovered = false
  @State private var isSearchHovered = false
  @State private var isCaptureHovered = false
  @State private var isSaveHovered = false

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
      toolbar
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
  }

  private var toolbar: some View {
    HStack(spacing: 10) {
      if responseTab == .preview && availableBodyModes.count > 1 {
        Picker("Body view", selection: $bodyMode) {
          ForEach(availableBodyModes, id: \.self) { mode in
            Text(LocalizedStringKey(mode.rawValue)).tag(mode)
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
        Toggle("Capture full", isOn: $captureFullResponse)
          .toggleStyle(.checkbox)
          .font(.caption)
          .padding(.horizontal, 4)
          .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
              .fill(Color.primary.opacity(isCaptureHovered ? 0.08 : 0))
          )
          .onHover { isCaptureHovered = $0 }
          .help(
            "Capture the complete response to a temporary file on the next send. It may contain cookies, tokens, or other sensitive data."
          )
        if captureFullResponse {
          Label("May include sensitive data", systemImage: "exclamationmark.triangle")
            .font(.caption2)
            .foregroundStyle(.orange)
            .help(
              "Captured responses are raw bytes and may include cookies, tokens, or other sensitive data."
            )
        }
        Button(action: onSaveFullResponse) {
          Image(systemName: "square.and.arrow.down")
            .frame(width: 22, height: 22)
        }
        .buttonStyle(.borderless)
        .padding(3)
        .background(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.primary.opacity(isSaveHovered ? 0.08 : 0))
        )
        .onHover { isSaveHovered = $0 }
        .help(
          "Save full response. The saved file may include cookies, tokens, or other sensitive data."
        )
        .disabled(!canSaveFullResponse)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
    .background(surface)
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
