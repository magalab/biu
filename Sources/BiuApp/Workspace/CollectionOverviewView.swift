import BiuCore
import SwiftUI

struct CollectionOverviewView: View {
  let collectionName: String
  let requestCount: Int
  let requests: [URL]
  let requestNames: [URL: String]
  let requestMethods: [URL: HTTPMethod]
  let requestProtocols: [URL: RequestProtocol]
  let background: Color
  let accent: Color
  let onSelectRequest: (URL) -> Void
  let onCreateRequest: (RequestProtocol) -> Void

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        HStack(spacing: 12) {
          Image(systemName: "folder")
            .font(.system(size: 28, weight: .medium))
            .foregroundStyle(accent)
          VStack(alignment: .leading, spacing: 4) {
            Text("Folder overview")
              .font(.title2.weight(.semibold))
            Text(collectionName)
              .font(.title3)
            Text("Requests count: \(requestCount)")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }

        if requests.isEmpty {
          VStack(spacing: 10) {
            Image(systemName: "tray")
              .font(.title2)
              .foregroundStyle(.secondary)
            Text("No requests in this folder.")
              .foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, minHeight: 160)
        } else {
          LazyVStack(spacing: 6) {
            ForEach(requests, id: \.self) { request in
              CollectionRequestRow(
                title: requestNames[request] ?? request.deletingPathExtension().lastPathComponent,
                method: requestMethods[request] ?? .get,
                requestProtocol: requestProtocols[request] ?? .http,
                accent: accent,
                onSelect: { onSelectRequest(request) })
            }
          }
        }

        RequestCreationMenu(onCreate: onCreateRequest) {
          Label("New Request", systemImage: "plus")
        }
        .buttonStyle(.borderedProminent)
        .tint(accent)
      }
      .frame(maxWidth: 760, alignment: .leading)
      .padding(40)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(background)
  }
}

struct CollectionRequestRow: View {
  let title: String
  let method: HTTPMethod
  let requestProtocol: RequestProtocol
  let accent: Color
  let onSelect: () -> Void
  @State private var isHovered = false

  var body: some View {
    Button(action: onSelect) {
      HStack(spacing: 10) {
        SidebarMethodBadge(method: method, requestProtocol: requestProtocol)
        Text(title)
          .lineLimit(1)
        Spacer(minLength: 8)
        Image(systemName: "chevron.right")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
      .padding(.horizontal, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .background(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(Color.primary.opacity(isHovered ? 0.08 : 0.04))
    )
    .onHover { isHovered = $0 }
  }
}
