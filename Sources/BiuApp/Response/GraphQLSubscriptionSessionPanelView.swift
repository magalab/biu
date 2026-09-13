import BiuCore
import SwiftUI

struct GraphQLSubscriptionSessionPanelView: View {
  let service: GraphQLSubscriptionSessionService
  let surface: Color
  let surfaceRaised: Color
  let accent: Color

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      Divider()
      if service.events.isEmpty {
        ContentUnavailableView(
          "No subscription events",
          systemImage: "dot.radiowaves.left.and.right",
          description: Text("Start the subscription to receive GraphQL events.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(service.events) { event in
              eventRow(event)
            }
          }
          .padding(12)
        }
      }
    }
    .background(surface)
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label("GraphQL Subscription", systemImage: "dot.radiowaves.left.and.right")
          .font(.headline)
        Spacer()
        Text(stateTitle)
          .font(.caption.weight(.semibold))
          .foregroundStyle(accent)
      }
      Text(service.statusMessage)
        .font(.caption)
        .foregroundStyle(.secondary)
      HStack(spacing: 12) {
        Text(
          String(
            format: String(localized: "Events: %lld"), Int64(service.dataEventCount)))
        if service.droppedCount > 0 {
          Text(
            String(
              format: String(localized: "Dropped: %lld"), Int64(service.droppedCount)))
        }
        if let protocolName = service.negotiatedSubprotocol {
          Text(protocolName)
        }
        Spacer()
        Button("Clear") { service.clearEvents() }
          .buttonStyle(.borderless)
          .disabled(service.events.isEmpty)
      }
      .font(.caption2)
      .foregroundStyle(.secondary)
    }
    .padding(12)
    .background(surfaceRaised)
  }

  private var stateTitle: String {
    switch service.state {
    case .idle: return String(localized: "Idle")
    case .connecting: return String(localized: "Connecting")
    case .awaitingConnectionAck: return String(localized: "Awaiting acknowledgement")
    case .active: return String(localized: "Active")
    case .completed: return String(localized: "Completed")
    case .failed: return String(localized: "Failed")
    case .cancelled: return String(localized: "Cancelled")
    }
  }

  private func eventRow(_ event: GraphQLSubscriptionEvent) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text(event.kind.rawValue.split(separator: "_").joined(separator: " ").uppercased())
          .font(.caption.weight(.semibold))
          .foregroundStyle(event.kind == .error ? .red : accent)
        Spacer()
        Text(event.createdAt, style: .time)
          .font(.caption2)
          .foregroundStyle(.secondary)
      }
      if let message = event.message {
        Text(message).font(.caption).textSelection(.enabled)
      }
      if let payload = event.payloadJSON {
        Text(payload)
          .font(.system(.caption, design: .monospaced))
          .textSelection(.enabled)
          .lineLimit(12)
      }
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(surfaceRaised)
    .clipShape(.rect(cornerRadius: 8))
  }
}
