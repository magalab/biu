import AppKit
import BiuCore
import SwiftUI

/// Displays the response body in the selected raw, pretty, tree, or media representation.
struct ResponsePreviewView: View {
  let accent: Color
  let response: String
  let bodyData: Data?
  let prettyResponse: String
  let responseTree: [JSONTreeNode]
  let responseIsTruncated: Bool
  let mediaPreviewURL: URL?
  let isJSON: Bool
  let isImage: Bool
  let isAudio: Bool
  let isVideo: Bool
  let bodyMode: ResponseBodyMode
  let searchText: String

  @State private var decodedImage: NSImage?

  private var imageLoadKey: String {
    guard isImage, !responseIsTruncated else { return "" }
    if let mediaPreviewURL { return "url:\(mediaPreviewURL.path)" }
    if let bodyData { return "data:\(bodyData.count):\(bodyData.hashValue)" }
    return ""
  }

  var body: some View {
    Group {
      if responseIsTruncated && (isImage || isAudio || isVideo) {
        emptyState(
          title: "Media preview unavailable",
          message: "The response is truncated. Enable Capture full and send again to preview it.",
          systemImage: "exclamationmark.triangle")
      } else if isImage, let image = decodedImage {
        ScrollView {
          Image(nsImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if isAudio, let mediaPreviewURL, !responseIsTruncated {
        AudioResponsePreviewView(url: mediaPreviewURL)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .padding(16)
      } else if isVideo, let mediaPreviewURL, !responseIsTruncated {
        VideoResponsePreviewView(url: mediaPreviewURL)
          .frame(minWidth: 240, minHeight: 180)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .padding(16)
      } else if bodyMode == .tree && !responseTree.isEmpty {
        ScrollView {
          JSONResponseTree(nodes: responseTree)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if response.isEmpty && !(bodyMode == .pretty && !prettyResponse.isEmpty) {
        VStack(spacing: 14) {
          ZStack {
            Circle()
              .fill(Color.primary.opacity(0.035))
              .frame(width: 52, height: 52)
            Image(systemName: "paperplane")
              .font(.system(size: 20, weight: .regular))
              .foregroundStyle(.secondary.opacity(0.75))
          }
          VStack(spacing: 6) {
            Text("Response will appear here", bundle: BiuLocalization.bundle)
              .font(.callout.weight(.medium))
              .foregroundStyle(.secondary)
            HStack(spacing: 5) {
              keycap("⌘")
              keycap("↩")
              Text("Send", bundle: BiuLocalization.bundle)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.leading, 2)
            }
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
      } else {
        let displayedContent =
          bodyMode == .pretty && !prettyResponse.isEmpty
          ? prettyResponse
          : response
        ScrollView {
          if isJSON && bodyMode == .pretty && searchText.isEmpty {
            JSONSyntaxText(text: displayedContent, accent: accent)
              .frame(maxWidth: .infinity, alignment: .leading)
          } else {
            Text(ResponseTextSearch().filter(displayedContent, query: searchText))
              .frame(maxWidth: .infinity, alignment: .leading)
              .foregroundStyle(.primary)
          }
        }
        .font(.system(.body, design: .monospaced))
        .textSelection(.enabled)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .task(id: imageLoadKey) {
      guard isImage, !responseIsTruncated else {
        decodedImage = nil
        return
      }
      let url = mediaPreviewURL
      let data = bodyData
      let loadedData: Data?
      if let url {
        loadedData = await Task.detached(priority: .userInitiated) {
          try? Data(contentsOf: url)
        }.value
      } else {
        loadedData = data
      }
      guard !Task.isCancelled else { return }
      decodedImage = loadedData.flatMap(NSImage.init(data:))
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

  private func keycap(_ symbol: String) -> some View {
    Text(verbatim: symbol)
      .font(.system(size: 10.5, weight: .medium, design: .rounded))
      .foregroundStyle(.secondary)
      .frame(minWidth: 20, minHeight: 20)
      .padding(.horizontal, 4)
      .background(
        Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 5, style: .continuous)
      )
      .overlay {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
          .stroke(Color.primary.opacity(0.10), lineWidth: 0.75)
      }
  }
}
