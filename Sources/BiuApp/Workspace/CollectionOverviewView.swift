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

  @State private var selectedProtocol: RequestProtocol?

  private var protocolCounts: [(protocol: RequestProtocol, count: Int)] {
    var counts: [RequestProtocol: Int] = [:]
    for request in requests {
      let proto = requestProtocols[request] ?? .http
      counts[proto, default: 0] += 1
    }
    return RequestProtocol.allCases.compactMap { proto in
      guard let count = counts[proto], count > 0 else { return nil }
      return (proto, count)
    }
  }

  private var filteredRequests: [URL] {
    guard let selectedProtocol else { return requests }
    return requests.filter { (requestProtocols[$0] ?? .http) == selectedProtocol }
  }

  private var gridColumns: [GridItem] {
    [GridItem(.adaptive(minimum: 240), spacing: 10)]
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        HStack(alignment: .center, spacing: 14) {
          Image(systemName: "folder.fill")
            .font(.system(size: 28, weight: .medium))
            .foregroundStyle(accent)
          VStack(alignment: .leading, spacing: 3) {
            Text(collectionName)
              .font(.title2.weight(.semibold))
            Text("Requests count: \(requestCount)")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          Spacer(minLength: 12)
          RequestCreationMenu(onCreate: onCreateRequest) {
            Label("New Request", systemImage: "plus")
          }
        }

        if protocolCounts.count > 1 {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
              protocolFilterChip(title: "All", count: requests.count, protocolFilter: nil)
              ForEach(protocolCounts, id: \.protocol) { entry in
                protocolFilterChip(
                  title: LocalizedStringKey(entry.protocol.displayName),
                  count: entry.count,
                  protocolFilter: entry.protocol)
              }
            }
          }
        }

        if filteredRequests.isEmpty {
          VStack(spacing: 10) {
            Image(systemName: "tray")
              .font(.title2)
              .foregroundStyle(.secondary)
            Text("No requests in this folder.")
              .foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, minHeight: 160)
        } else {
          LazyVGrid(columns: gridColumns, spacing: 10) {
            ForEach(filteredRequests, id: \.self) { request in
              CollectionRequestRow(
                title: requestNames[request] ?? request.deletingPathExtension().lastPathComponent,
                subtitle: request.lastPathComponent,
                method: requestMethods[request] ?? .get,
                requestProtocol: requestProtocols[request] ?? .http,
                accent: accent,
                onSelect: { onSelectRequest(request) })
            }
          }
        }
      }
      .frame(maxWidth: 1_160, alignment: .leading)
      .padding(32)
      .frame(maxWidth: .infinity, alignment: .top)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .background(background)
    .onChange(of: collectionName) { _, _ in
      selectedProtocol = nil
    }
  }

  private func protocolFilterChip(
    title: LocalizedStringKey, count: Int, protocolFilter: RequestProtocol?
  ) -> some View {
    let isSelected = selectedProtocol == protocolFilter
    return Button {
      selectedProtocol = protocolFilter
    } label: {
      HStack(spacing: 5) {
        Text(title)
        Text("\(count)")
          .monospacedDigit()
          .foregroundStyle(isSelected ? Color.white.opacity(0.85) : .secondary)
      }
      .font(.caption.weight(isSelected ? .semibold : .medium))
      .foregroundStyle(isSelected ? Color.white : .primary)
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .background(isSelected ? accent : Color.primary.opacity(0.06), in: Capsule())
    }
    .buttonStyle(.plain)
  }
}

struct CollectionRequestRow: View {
  let title: String
  var subtitle: String? = nil
  let method: HTTPMethod
  let requestProtocol: RequestProtocol
  let accent: Color
  let onSelect: () -> Void
  @State private var isHovered = false
  @SwiftUI.Environment(\.colorScheme) private var colorScheme

  var body: some View {
    Button(action: onSelect) {
      HStack(spacing: 10) {
        SidebarMethodBadge(method: method, requestProtocol: requestProtocol)
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(.callout.weight(.medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .truncationMode(.tail)
          if let subtitle {
            Text(verbatim: subtitle)
              .font(.caption2)
              .foregroundStyle(.tertiary)
              .lineLimit(1)
              .truncationMode(.middle)
          }
        }
        Spacer(minLength: 6)
        Image(systemName: "chevron.right")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(.tertiary)
          .opacity(isHovered ? 1 : 0.6)
      }
      .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .background(cardBackground)
    .overlay {
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .stroke(
          isHovered
            ? accent.opacity(0.35) : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.08),
          lineWidth: 1)
    }
    .clipShape(.rect(cornerRadius: 9, style: .continuous))
    .onHover { isHovered = $0 }
  }

  private var cardBackground: Color {
    if colorScheme == .dark {
      return Color.white.opacity(isHovered ? 0.08 : 0.045)
    }
    return isHovered ? Color.white : Color.white.opacity(0.85)
  }
}
