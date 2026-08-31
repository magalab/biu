import BiuCore
import SwiftUI

struct WebSocketSessionSummaryView: View {
  let service: WebSocketSessionService
  let surface: Color
  let surfaceRaised: Color

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        Image(systemName: stateSymbol)
          .foregroundStyle(stateColor)
        Text("WebSocket Session")
          .font(.headline)
        Spacer()
        localizedStatusText
          .font(.callout)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
      HStack(spacing: 8) {
        metric("Received", value: "\(service.metadata.receivedCount)")
        metric("Sent", value: "\(service.metadata.sentCount)")
        if service.metadata.droppedCount > 0 {
          metric("Dropped", value: "\(service.metadata.droppedCount)")
        }
        if let subprotocol = service.metadata.negotiatedSubprotocol {
          metric("Subprotocol", value: subprotocol)
        }
        if let closeCode = service.metadata.closeCode {
          metric("Close", value: "\(closeCode)")
        }
        if let latency = service.metadata.lastPingLatencyMilliseconds {
          metric("Pong", value: "\(latency) ms")
        }
      }
      if let reason = service.metadata.closeReason ?? service.metadata.endReason {
        HStack(alignment: .top, spacing: 8) {
          Text(service.metadata.closeReason == nil ? "End reason" : "Close reason")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
          Text(reason)
            .font(.system(.caption, design: .monospaced))
            .textSelection(.enabled)
            .foregroundStyle(.secondary)
            .lineLimit(2)
        }
      }
      if let pingError = service.metadata.lastPingError {
        HStack(alignment: .top, spacing: 8) {
          Text("Ping error")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
          Text(pingError)
            .font(.system(.caption, design: .monospaced))
            .textSelection(.enabled)
            .foregroundStyle(.red)
            .lineLimit(2)
        }
      }
      if let lastPongAt = service.metadata.lastPongAt {
        HStack(spacing: 8) {
          Text("Last pong")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
          Text(lastPongAt, style: .time)
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(.secondary)
        }
      }
    }
    .padding(16)
    .background(surfaceRaised)
  }

  private func metric(_ title: LocalizedStringKey, value: String) -> some View {
    HStack(spacing: 4) {
      Text(title)
      Text(verbatim: value)
    }
    .font(.system(.caption, design: .monospaced))
    .foregroundStyle(.secondary)
    .padding(.horizontal, 8)
    .padding(.vertical, 5)
    .background(surface)
    .clipShape(.rect(cornerRadius: 5))
  }

  private var stateSymbol: String {
    switch service.state {
    case .connected: return "checkmark.circle.fill"
    case .connecting: return "arrow.triangle.2.circlepath"
    case .failed: return "exclamationmark.triangle.fill"
    case .cancelled: return "stop.circle.fill"
    case .completed: return "checkmark.circle"
    case .idle: return "circle"
    }
  }

  private var stateColor: Color {
    switch service.state {
    case .connected: return .green
    case .connecting: return .orange
    case .failed: return .red
    default: return .secondary
    }
  }

  @ViewBuilder
  private var localizedStatusText: some View {
    let status = service.statusMessage
    if status == "Ready" {
      Text("Ready")
    } else if status == "Preparing WebSocket…" {
      Text("Preparing WebSocket…")
    } else if status == "Stopped" {
      Text("Stopped")
    } else if status == "Cancelled" {
      Text("Cancelled")
    } else if status == "Connected" {
      Text("Connected")
    } else if let latency = statusValue(after: "Connected · pong ", in: status),
      status.hasSuffix(" ms")
    {
      Text("Connected · pong \(latency) ms")
    } else if status == "Ping failed" {
      Text("Ping failed")
    } else if let count = statusValue(after: "Connected · sent ", in: status),
      status.hasSuffix(" messages")
    {
      Text("Connected · sent \(count) messages")
    } else if let count = statusValue(after: "Connected · received ", in: status),
      status.hasSuffix(" messages")
    {
      Text("Connected · received \(count) messages")
    } else if let count = statusValue(after: "Completed · received ", in: status),
      status.hasSuffix(" messages")
    {
      Text("Completed · received \(count) messages")
    } else {
      Text(verbatim: status)
    }
  }

  private func statusValue(after prefix: String, in status: String) -> Int? {
    guard status.hasPrefix(prefix) else { return nil }
    let value = status.dropFirst(prefix.count).split(separator: " ").first
    return value.flatMap {
      Int(String($0).trimmingCharacters(in: CharacterSet(charactersIn: "…")))
    }
  }
}
