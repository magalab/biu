import BiuCore
import SwiftUI

/// Renders the response summary and response-tab navigation.
struct ResponsePanelHeader: View {
  let surface: Color
  let surfaceRaised: Color
  let accent: Color
  let status: String
  let isSending: Bool
  let protocolName: String
  let statusCode: Int?
  let duration: String
  let byteCount: Int
  let headerRows: [ResponseHeaderRow]
  let cookieRows: [ResponseCookieRow]
  let assertionEvaluations: [AssertionEvaluation]
  @Binding var responseTab: ResponseTab
  @State private var hoveredResponseTab: ResponseTab?

  var body: some View {
    VStack(spacing: 0) {
      summary
      tabs
    }
  }

  private var summary: some View {
    HStack(spacing: 10) {
      Text("Response", bundle: BiuLocalization.bundle)
        .font(.headline)
      Spacer()
      if let statusCode {
        let tone = statusTone(statusCode)
        Text("\(protocolName) \(statusCode)")
          .font(.system(.callout, design: .monospaced).weight(.semibold))
          .foregroundStyle(tone)
          .padding(.horizontal, 10)
          .padding(.vertical, 5)
          .background(tone.opacity(0.13))
          .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
              .stroke(tone.opacity(0.26), lineWidth: 0.75)
          }
          .clipShape(.rect(cornerRadius: 6, style: .continuous))
        if !duration.isEmpty { metric(duration) }
        metric(formattedByteCount(byteCount))
      } else {
        Text(LocalizedStringKey(isSending ? "Sending…" : status), bundle: BiuLocalization.bundle)
          .font(.callout)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .padding(.horizontal, 16)
    .frame(height: 56)
    .background(surface)
    .overlay(alignment: .bottom) {
      Color.primary.opacity(0.06).frame(height: 1)
    }
  }

  private func metric(_ value: String) -> some View {
    Text(value)
      .font(.system(.caption, design: .monospaced).weight(.medium))
      .foregroundStyle(.secondary)
      .padding(.horizontal, 9)
      .padding(.vertical, 5)
      .background(surfaceRaised)
      .overlay {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
      }
      .clipShape(.rect(cornerRadius: 6, style: .continuous))
  }

  private func statusTone(_ statusCode: Int) -> Color {
    if isSuccess(statusCode) { return .green }
    if protocolName.caseInsensitiveCompare("gRPC") != .orderedSame,
      statusCode >= 400 && statusCode < 500
    {
      return .orange
    }
    return .red
  }

  private func formattedByteCount(_ bytes: Int) -> String {
    if bytes < 1024 { return "\(bytes) B" }
    let kb = Double(bytes) / 1024.0
    if kb < 1024 { return String(format: "%.1f KB", kb) }
    return String(format: "%.2f MB", kb / 1024.0)
  }

  private func isSuccess(_ statusCode: Int) -> Bool {
    protocolName.caseInsensitiveCompare("gRPC") == .orderedSame
      ? statusCode == 0
      : statusCode >= 200 && statusCode < 400
  }

  private var tabs: some View {
    HStack(spacing: 0) {
      ForEach(ResponseTab.visibleTabs(for: protocolName), id: \.self) { tab in
        Button {
          responseTab = tab
        } label: {
          HStack(spacing: 7) {
            tabTitle(tab)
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
    .overlay(alignment: .bottom) {
      Color.primary.opacity(0.06).frame(height: 1)
    }
  }

  @ViewBuilder
  private func tabTitle(_ tab: ResponseTab) -> some View {
    switch tab {
    case .preview:
      Text("Preview", bundle: BiuLocalization.bundle)
    case .headers:
      if protocolName.caseInsensitiveCompare("gRPC") == .orderedSame {
        Text("Metadata", bundle: BiuLocalization.bundle)
      } else {
        Text("Headers", bundle: BiuLocalization.bundle)
      }
    case .cookies:
      Text("Cookies", bundle: BiuLocalization.bundle)
    case .tests:
      Text("Tests", bundle: BiuLocalization.bundle)
    }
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
}
