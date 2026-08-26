import BiuCore
import SwiftUI

struct SSESessionPanelView: View {
  let service: SSESessionService
  let surface: Color
  let surfaceRaised: Color
  let accent: Color
  @State private var searchText = ""

  private var filteredEvents: [SSEEvent] {
    let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return service.events }
    return service.events.filter { event in
      event.event.localizedCaseInsensitiveContains(query)
        || event.data.localizedCaseInsensitiveContains(query)
        || (event.id?.localizedCaseInsensitiveContains(query) ?? false)
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      summary
      controls
      Divider()
      if filteredEvents.isEmpty {
        emptyState
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(filteredEvents, id: \.eventID) { event in
              eventRow(event)
            }
          }
          .padding(16)
        }
      }
    }
    .background(surface)
  }

  private var summary: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        Image(systemName: stateSymbol)
          .foregroundStyle(stateColor)
        Text("SSE Session")
          .font(.headline)
        Spacer()
        localizedStatusText
          .font(.callout)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
      HStack(spacing: 8) {
        metric("Events", value: "\(service.metadata.eventCount)")
        metric("Generation", value: "\(service.metadata.connectionGeneration)")
        metric("Dropped", value: "\(service.metadata.droppedCount)")
        if let lastEventID = service.metadata.lastEventID, !lastEventID.isEmpty {
          metric("Last ID", value: lastEventID)
        }
      }
    }
    .padding(16)
    .background(surfaceRaised)
  }

  private var controls: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 14) {
        Toggle(
          "Pause",
          isOn: Binding(
            get: { service.isPaused },
            set: { service.setPaused($0) })
        )
        .toggleStyle(.checkbox)
        .fixedSize(horizontal: true, vertical: false)
        Toggle(
          "Auto-reconnect",
          isOn: Binding(
            get: { service.automaticReconnect },
            set: { service.automaticReconnect = $0 })
        )
        .toggleStyle(.checkbox)
        .fixedSize(horizontal: true, vertical: false)
        Spacer(minLength: 8)
        Button("Reconnect", systemImage: "arrow.clockwise") {
          service.reconnect()
        }
        .fixedSize(horizontal: true, vertical: false)
        .disabled(!service.canReconnect)
        Button("Stop", systemImage: "stop.fill") {
          service.stop()
        }
        .fixedSize(horizontal: true, vertical: false)
        .disabled(!service.isActive)
      }
      HStack(spacing: 10) {
        TextField("Search events", text: $searchText)
          .textFieldStyle(.roundedBorder)
          .frame(maxWidth: .infinity)
        Button("Clear", systemImage: "trash") {
          service.clearEvents()
        }
        .fixedSize(horizontal: true, vertical: false)
        .disabled(service.events.isEmpty)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(surface)
  }

  private var emptyState: some View {
    VStack(spacing: 8) {
      Image(systemName: "dot.radiowaves.left.and.right")
        .font(.system(size: 28))
        .foregroundStyle(accent)
      localizedStatusText
        .font(.headline)
      Text("Events will appear here while the SSE session is connected.")
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(24)
  }

  private func eventRow(_ event: SSEEvent) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text(event.event)
          .font(.headline)
        if event.id != nil {
          HStack(spacing: 4) {
            Text("id")
            Text(verbatim: event.idForDisplay)
          }
          .font(.system(.caption, design: .monospaced))
          .foregroundStyle(.secondary)
        }
        HStack(spacing: 4) {
          Text("generation")
          Text(verbatim: "\(event.connectionGeneration)")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        Spacer()
        Text(event.receivedAt, style: .time)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      Text(event.data)
        .font(.system(.body, design: .monospaced))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(12)
    .background(surfaceRaised)
    .clipShape(.rect(cornerRadius: 8))
  }

  private var stateSymbol: String {
    switch service.state {
    case .connected: return "checkmark.circle.fill"
    case .connecting, .reconnecting: return "arrow.triangle.2.circlepath"
    case .failed: return "exclamationmark.triangle.fill"
    case .cancelled: return "stop.circle.fill"
    case .completed: return "checkmark.circle"
    case .idle: return "circle"
    }
  }

  private var stateColor: Color {
    switch service.state {
    case .connected: return .green
    case .failed: return .red
    case .connecting, .reconnecting: return .orange
    default: return .secondary
    }
  }

  @ViewBuilder
  private var localizedStatusText: some View {
    let status = service.statusMessage
    if status == "Ready" {
      Text("Ready")
    } else if status == "Preparing SSE…" {
      Text("Preparing SSE…")
    } else if status == "Reconnecting…" {
      Text("Reconnecting…")
    } else if let reconnecting = reconnectingStatus(in: status) {
      Text("Reconnecting · attempt \(reconnecting.attempt) · \(reconnecting.delay)")
    } else if status == "Stopped" {
      Text("Stopped")
    } else if status == "Cancelled" {
      Text("Cancelled")
    } else if let generation = statusValue(after: "Connecting · generation ", in: status),
      status.hasSuffix("…")
    {
      Text("Connecting · generation \(generation)…")
    } else if let generation = statusValue(after: "Connected · generation ", in: status) {
      Text("Connected · generation \(generation)")
    } else if let count = statusValue(after: "Connected · ", in: status),
      status.hasSuffix(" events")
    {
      Text("Connected · \(count) events")
    } else if let count = statusValue(after: "Connected · dropped ", in: status),
      status.hasSuffix(" events")
    {
      Text("Connected · dropped \(count) events")
    } else if let count = statusValue(after: "Completed · ", in: status),
      status.hasSuffix(" events")
    {
      Text("Completed · \(count) events")
    } else {
      Text(verbatim: status)
    }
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

  private func statusValue(after prefix: String, in status: String) -> Int? {
    guard status.hasPrefix(prefix) else { return nil }
    let value = status.dropFirst(prefix.count).split(separator: " ").first
    return value.flatMap {
      Int(String($0).trimmingCharacters(in: CharacterSet(charactersIn: "…")))
    }
  }

  private func reconnectingStatus(in status: String) -> (attempt: Int, delay: String)? {
    let prefix = "Reconnecting · attempt "
    guard status.hasPrefix(prefix) else { return nil }
    let value = status.dropFirst(prefix.count)
    guard let separator = value.range(of: " · "),
      let attempt = Int(value[..<separator.lowerBound])
    else { return nil }
    return (attempt, String(value[separator.upperBound...]))
  }
}
