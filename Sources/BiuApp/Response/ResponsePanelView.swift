import AVFoundation
import AVKit
import AppKit
import BiuCore
import SwiftUI

enum ResponseTab: String, CaseIterable {
  case preview = "Preview"
  case headers = "Response Headers"
  case cookies = "Cookies"
  case tests = "Tests"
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
  let assertionEvaluations: [AssertionEvaluation]
  @Binding var responseTab: ResponseTab
  @Binding var bodyMode: ResponseBodyMode
  @Binding var isSearchPresented: Bool
  @Binding var searchText: String
  @Binding var captureFullResponse: Bool
  let workspaceAvailable: Bool
  let canSaveFullResponse: Bool
  let onSaveFullResponse: () -> Void
  @State private var hoveredResponseTab: ResponseTab?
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
      summary
      tabs
      toolbar
      content
    }
    .background(surface)
    .onChange(of: responseTab) { _, _ in
      isSearchPresented = false
      searchText = ""
    }
  }

  private var summary: some View {
    HStack(spacing: 10) {
      Text("Response")
        .font(.headline)
      Spacer()
      if let statusCode {
        Text("HTTP \(statusCode)")
          .font(.headline.weight(.semibold))
          .foregroundStyle(.white)
          .padding(.horizontal, 12)
          .padding(.vertical, 7)
          .background(statusCode >= 200 && statusCode < 400 ? .green : .red)
          .clipShape(.rect(cornerRadius: 5))
        if !duration.isEmpty { metric(duration) }
        metric("\(byteCount) B")
      } else {
        Text(isSending ? "Sending…" : status)
          .font(.callout)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(surfaceRaised)
  }

  private func metric(_ value: String) -> some View {
    Text(value)
      .font(.system(.callout, design: .monospaced))
      .foregroundStyle(.secondary)
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .background(surface)
      .clipShape(.rect(cornerRadius: 5))
  }

  private var tabs: some View {
    HStack(spacing: 0) {
      ForEach(ResponseTab.allCases, id: \.self) { tab in
        Button {
          responseTab = tab
        } label: {
          HStack(spacing: 7) {
            Text(LocalizedStringKey(tab.rawValue))
            tabBadge(tab)
          }
          .font(.callout.weight(responseTab == tab ? .semibold : .regular))
          .foregroundStyle(responseTab == tab ? .primary : .secondary)
          .padding(.horizontal, 16)
          .padding(.vertical, 10)
          .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
              .fill(
                Color.primary.opacity(
                  hoveredResponseTab == tab && responseTab != tab ? 0.08 : 0))
          )
          .overlay(alignment: .bottom) {
            if responseTab == tab { Rectangle().fill(accent).frame(height: 2) }
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered in
          hoveredResponseTab = isHovered ? tab : nil
        }
      }
      Spacer()
    }
    .background(surface)
  }

  @ViewBuilder
  private func tabBadge(_ tab: ResponseTab) -> some View {
    switch tab {
    case .headers where !headerRows.isEmpty:
      countBadge(headerRows.count)
    case .cookies where !cookieRows.isEmpty:
      countBadge(cookieRows.count)
    case .tests where !assertionEvaluations.isEmpty:
      countBadge(assertionEvaluations.count)
    default:
      EmptyView()
    }
  }

  private func countBadge(_ count: Int) -> some View {
    Text("\(count)")
      .font(.caption2)
      .padding(.horizontal, 6)
      .padding(.vertical, 2)
      .background(surfaceRaised)
      .clipShape(Capsule())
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
      if responseTab == .preview && workspaceAvailable {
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
      ResponseHeadersTable(
        rows: filteredHeaderRows, surface: surface, surfaceRaised: surfaceRaised)
    case .cookies:
      ResponseCookiesTable(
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
    if responseIsTruncated && (isImage || isAudio || isVideo) {
      emptyState(
        title: "Media preview unavailable",
        message: "The response is truncated. Enable Capture full and send again to preview it.",
        systemImage: "exclamationmark.triangle")
    } else if isImage, let image = previewImage {
      ScrollView {
        Image(nsImage: image)
          .resizable()
          .scaledToFit()
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .padding(24)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if isAudio, let mediaPreviewURL, !responseIsTruncated {
      AudioResponsePreview(url: mediaPreviewURL)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
    } else if isVideo, let mediaPreviewURL, !responseIsTruncated {
      VideoResponsePreview(url: mediaPreviewURL)
        .frame(minWidth: 240, minHeight: 180)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
    } else if effectiveBodyMode == .tree && !responseTree.isEmpty {
      ScrollView {
        JSONResponseTree(nodes: responseTree)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(16)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      let displayedContent =
        effectiveBodyMode == .pretty && !prettyResponse.isEmpty
        ? prettyResponse
        : (response.isEmpty ? "Response will appear here" : response)
      ScrollView {
        if isJSON && effectiveBodyMode == .pretty && searchText.isEmpty {
          JSONSyntaxText(text: displayedContent, accent: accent)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
          Text(ResponseTextSearch().filter(displayedContent, query: searchText))
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(response.isEmpty ? .secondary : .primary)
        }
      }
      .font(.system(.body, design: .monospaced))
      .textSelection(.enabled)
      .padding(16)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private var previewImage: NSImage? {
    if let mediaPreviewURL, let image = NSImage(contentsOf: mediaPreviewURL) {
      return image
    }
    if !responseIsTruncated, let bodyData { return NSImage(data: bodyData) }
    return nil
  }

  private var effectiveBodyMode: ResponseBodyMode {
    availableBodyModes.contains(bodyMode) ? bodyMode : .raw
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

  private func emptyState(
    title: LocalizedStringKey, message: LocalizedStringKey, systemImage: String
  )
    -> some View
  {
    VStack(spacing: 10) {
      Image(systemName: systemImage)
        .font(.title2)
        .foregroundStyle(.secondary)
      Text(title).font(.headline)
      Text(message)
        .font(.callout)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(24)
  }
}

private struct ResponseHeadersTable: View {
  let rows: [ResponseHeaderRow]
  let surface: Color
  let surfaceRaised: Color

  var body: some View {
    if rows.isEmpty {
      emptyState
    } else {
      GeometryReader { proxy in
        ScrollView([.horizontal, .vertical]) {
          LazyVStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
              Text("Name").frame(width: 190, alignment: .topLeading)
              Text("Value").frame(width: 520, alignment: .topLeading)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(surfaceRaised)
            ForEach(rows) { row in
              HStack(alignment: .top, spacing: 0) {
                Text(row.name)
                  .fixedSize(horizontal: false, vertical: true)
                  .frame(width: 190, alignment: .topLeading)
                Text(row.value)
                  .fixedSize(horizontal: false, vertical: true)
                  .frame(width: 520, alignment: .topLeading)
                  .textSelection(.enabled)
              }
              .font(.system(.body, design: .monospaced))
              .padding(.horizontal, 16)
              .padding(.vertical, 10)
              .background(surface)
              .overlay(alignment: .bottom) { Color.secondary.opacity(0.12).frame(height: 1) }
            }
          }
          .frame(minWidth: 726, minHeight: proxy.size.height, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private var emptyState: some View {
    VStack(spacing: 10) {
      Image(systemName: "list.bullet.rectangle")
        .font(.title2)
        .foregroundStyle(.secondary)
      Text("No response headers")
        .font(.headline)
      Text("Response headers will appear here")
        .font(.callout)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

private struct ResponseCookiesTable: View {
  let rows: [ResponseCookieRow]
  let surface: Color
  let surfaceRaised: Color

  var body: some View {
    if rows.isEmpty {
      VStack(spacing: 10) {
        Image(systemName: "circle.grid.2x2")
          .font(.title2)
          .foregroundStyle(.secondary)
        Text("No response cookies")
          .font(.headline)
        Text("Cookies set by the response will appear here")
          .font(.callout)
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      GeometryReader { proxy in
        ScrollView([.horizontal, .vertical]) {
          LazyVStack(spacing: 0) {
            cookieHeader
            ForEach(rows) { row in cookieRow(row) }
          }
          .frame(minWidth: 1_060, minHeight: proxy.size.height, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private var cookieHeader: some View {
    HStack(alignment: .top, spacing: 0) {
      Text("Name").frame(width: 140, alignment: .topLeading)
      Text("Value").frame(width: 260, alignment: .topLeading)
      Text("Domain").frame(width: 180, alignment: .topLeading)
      Text("Path").frame(width: 110, alignment: .topLeading)
      Text("Expires").frame(width: 180, alignment: .topLeading)
      Text("Secure").frame(width: 80, alignment: .center)
      Text("HTTP only").frame(width: 100, alignment: .center)
    }
    .font(.caption.weight(.semibold))
    .foregroundStyle(.secondary)
    .padding(.horizontal, 16)
    .padding(.vertical, 9)
    .background(surfaceRaised)
  }

  private func cookieRow(_ row: ResponseCookieRow) -> some View {
    HStack(alignment: .top, spacing: 0) {
      Text(row.name).frame(width: 140, alignment: .topLeading)
      Text(row.value).frame(width: 260, alignment: .topLeading)
      Text(row.domain).frame(width: 180, alignment: .topLeading)
      Text(row.path).frame(width: 110, alignment: .topLeading)
      Group {
        if let expires = row.expires {
          Text(expires, format: .dateTime.year().month().day().hour().minute())
        } else {
          Text("Session")
        }
      }
      .frame(width: 180, alignment: .topLeading)
      cookieFlag(row.isSecure).frame(width: 80)
      cookieFlag(row.isHTTPOnly).frame(width: 100)
    }
    .font(.system(.body, design: .monospaced))
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(surface)
    .overlay(alignment: .bottom) { Color.secondary.opacity(0.12).frame(height: 1) }
  }

  private func cookieFlag(_ value: Bool) -> some View {
    Image(systemName: value ? "checkmark.circle.fill" : "minus")
      .foregroundStyle(value ? .green : .secondary)
  }
}

private struct AudioResponsePreview: View {
  let url: URL
  @State private var player: AVAudioPlayer?
  @State private var loadError: String?

  var body: some View {
    Group {
      if let loadError {
        MediaPlaybackErrorView(title: "Audio preview unavailable", message: loadError)
      } else if let player {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
          VStack(spacing: 16) {
            Image(systemName: "waveform.circle.fill")
              .font(.system(size: 54))
              .foregroundStyle(.tint)
            Text("Audio response")
              .font(.headline)
              .lineLimit(1)
              .truncationMode(.middle)
              .frame(maxWidth: 360)
            Slider(
              value: Binding(
                get: { player.currentTime },
                set: { player.currentTime = $0 }),
              in: 0...max(player.duration, 0.001))
            HStack {
              Text(Self.formatTime(player.currentTime))
              Spacer()
              Text(Self.formatTime(player.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            HStack(spacing: 18) {
              Button {
                player.currentTime = 0
              } label: {
                Image(systemName: "backward.end.fill")
              }
              .buttonStyle(.borderless)
              .accessibilityLabel("Restart audio")
              Button {
                if player.isPlaying {
                  player.pause()
                } else {
                  player.play()
                }
              } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                  .font(.system(size: 34))
              }
              .buttonStyle(.borderless)
              .accessibilityLabel(player.isPlaying ? "Pause audio" : "Play audio")
              Button {
                player.currentTime = player.duration
                player.pause()
              } label: {
                Image(systemName: "forward.end.fill")
              }
              .buttonStyle(.borderless)
              .accessibilityLabel("End audio")
            }
          }
          .frame(maxWidth: 420)
          .padding(24)
        }
      } else {
        ProgressView()
      }
    }
    .task(id: url) {
      loadPlayer()
    }
    .onDisappear {
      player?.stop()
      player = nil
    }
  }

  private func loadPlayer() {
    player?.stop()
    do {
      let audioPlayer = try AVAudioPlayer(contentsOf: url)
      audioPlayer.prepareToPlay()
      player = audioPlayer
      loadError = nil
    } catch {
      player = nil
      loadError = error.localizedDescription
    }
  }

  private static func formatTime(_ value: TimeInterval) -> String {
    guard value.isFinite, value >= 0 else { return "0:00" }
    let seconds = Int(value.rounded(.down))
    return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
  }
}

private struct VideoResponsePreview: NSViewRepresentable {
  let url: URL

  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    view.controlsStyle = .floating
    view.showsFullScreenToggleButton = true
    view.videoGravity = AVLayerVideoGravity.resizeAspect
    view.player = AVPlayer(url: url)
    return view
  }

  func updateNSView(_ nsView: AVPlayerView, context: Context) {
    let currentURL = (nsView.player?.currentItem?.asset as? AVURLAsset)?.url
    guard currentURL != url else { return }
    nsView.player?.pause()
    nsView.player = AVPlayer(url: url)
  }

  static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
    nsView.player?.pause()
    nsView.player = nil
  }
}

private struct MediaPlaybackErrorView: View {
  let title: LocalizedStringKey
  let message: String

  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: "exclamationmark.triangle")
        .font(.title2)
        .foregroundStyle(.secondary)
      Text(title).font(.headline)
      Text(message)
        .font(.callout)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .textSelection(.enabled)
    }
    .frame(maxWidth: 420)
    .padding(24)
  }
}

private struct JSONSyntaxText: View {
  let text: String
  let accent: Color

  var body: some View {
    Text(highlightedText)
  }

  private var highlightedText: AttributedString {
    var result = AttributedString()
    let source = text as NSString
    let pattern =
      #""(?:\\.|[^"\\])*"|-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?|\b(?:true|false|null)\b"#
    let regex = try? NSRegularExpression(pattern: pattern)
    let range = NSRange(location: 0, length: source.length)
    var cursor = 0
    for match in regex?.matches(in: text, range: range) ?? [] {
      if match.range.location > cursor {
        result.append(
          AttributedString(
            source.substring(
              with: NSRange(
                location: cursor, length: match.range.location - cursor))))
      }
      let token = source.substring(with: match.range)
      var styled = AttributedString(token)
      styled.foregroundColor = tokenColor(
        token, suffix: source.substring(from: NSMaxRange(match.range)))
      result.append(styled)
      cursor = NSMaxRange(match.range)
    }
    if cursor < source.length {
      result.append(AttributedString(source.substring(from: cursor)))
    }
    return result
  }

  private func tokenColor(_ token: String, suffix: String) -> Color {
    if token.hasPrefix("\"") {
      return suffix.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(":")
        ? accent : .green
    }
    if token == "true" || token == "false" || token == "null" { return .purple }
    return .orange
  }
}
