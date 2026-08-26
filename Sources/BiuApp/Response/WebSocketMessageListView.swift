import BiuCore
import SwiftUI

struct WebSocketMessageListView: View {
  let service: WebSocketSessionService
  let surfaceRaised: Color
  let accent: Color

  var body: some View {
    if service.messages.isEmpty {
      VStack(spacing: 8) {
        Image(systemName: "network")
          .font(.system(size: 28))
          .foregroundStyle(accent)
        if service.isActive {
          Text("Waiting for messages")
            .font(.headline)
        } else {
          Text("Connect to start exchanging messages")
            .font(.headline)
        }
        Text("Incoming and outgoing WebSocket frames will appear here.")
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .padding(24)
    } else {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 10) {
          ForEach(service.messages) { message in
            messageRow(message)
          }
        }
        .padding(16)
      }
    }
  }

  private func messageRow(_ message: WebSocketMessage) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text(message.direction == .incoming ? LocalizedStringKey("IN") : LocalizedStringKey("OUT"))
          .font(.system(.caption, design: .monospaced).weight(.bold))
          .foregroundStyle(message.direction == .incoming ? .green : accent)
        Text(
          message.frame.kind == "text" ? LocalizedStringKey("TEXT") : LocalizedStringKey("BINARY")
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        Spacer()
        Text(message.createdAt, style: .time)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      Text(frameText(message.frame))
        .font(.system(.body, design: .monospaced))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(12)
    .background(surfaceRaised)
    .clipShape(.rect(cornerRadius: 8))
  }

  private func frameText(_ frame: WebSocketFrame) -> String {
    switch frame {
    case .text(let value): return value
    case .binary(let data): return "\(data.count) bytes"
    }
  }
}
