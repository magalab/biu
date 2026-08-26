import BiuCore
import SwiftUI

struct WebSocketHandshakeSectionView: View {
  let handshake: WebSocketHandshake
  let surface: Color
  let accent: Color
  @State private var isExpanded = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button {
        isExpanded.toggle()
      } label: {
        HStack(spacing: 8) {
          Image(systemName: "arrow.left.arrow.right")
            .foregroundStyle(accent)
          Text("Handshake")
            .font(.subheadline.weight(.semibold))
          Spacer()
          Text("HTTP \(handshake.statusCode)")
            .font(.system(.caption, design: .monospaced).weight(.semibold))
            .foregroundStyle(.green)
          if !handshake.headers.isEmpty {
            Text("Response headers")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if isExpanded {
        if headerRows.isEmpty {
          Text("No handshake response headers")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        } else {
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
              ForEach(headerRows) { row in
                HStack(alignment: .top, spacing: 10) {
                  Text(row.name)
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .frame(width: 150, alignment: .leading)
                  Text(row.value)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .overlay(alignment: .bottom) {
                  Color.primary.opacity(0.08).frame(height: 1)
                }
              }
            }
          }
          .frame(maxHeight: 180)
        }
      }
    }
    .background(surface)
    .overlay(alignment: .bottom) { Color.primary.opacity(0.08).frame(height: 1) }
  }

  private var headerRows: [ResponseHeaderRow] {
    handshake.headers.enumerated().map { index, header in
      ResponseHeaderRow(id: "websocket-handshake-\(index)", name: header.name, value: header.value)
    }
  }
}
