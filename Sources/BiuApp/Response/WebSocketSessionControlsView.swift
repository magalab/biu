import SwiftUI

private enum WebSocketHeartbeatInterval: Int, CaseIterable, Identifiable {
  case fifteenSeconds = 15
  case thirtySeconds = 30
  case sixtySeconds = 60

  var id: Int { rawValue }

  var title: LocalizedStringKey {
    switch self {
    case .fifteenSeconds: return "15 seconds"
    case .thirtySeconds: return "30 seconds"
    case .sixtySeconds: return "60 seconds"
    }
  }
}

struct WebSocketSessionControlsView: View {
  let service: WebSocketSessionService
  let surface: Color

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        Text("Messages")
          .font(.subheadline.weight(.medium))
          .foregroundStyle(.secondary)
        Spacer()
        Button("Clear", systemImage: "trash") {
          service.clearMessages()
        }
        .fixedSize(horizontal: true, vertical: false)
        .disabled(service.messages.isEmpty)
        Button("Stop", systemImage: "stop.fill") {
          service.stop()
        }
        .fixedSize(horizontal: true, vertical: false)
        .disabled(!service.isActive)
      }
      HStack(spacing: 10) {
        Button("Ping", systemImage: "waveform.path.ecg") {
          service.ping()
        }
        .fixedSize(horizontal: true, vertical: false)
        .disabled(!service.canPing)
        Toggle(
          "Auto heartbeat",
          isOn: Binding(
            get: { service.automaticHeartbeat },
            set: { service.automaticHeartbeat = $0 })
        )
        .toggleStyle(.checkbox)
        .fixedSize(horizontal: true, vertical: false)
        Picker(
          "Heartbeat interval",
          selection: Binding(
            get: { Int(service.heartbeatIntervalSeconds) },
            set: { service.heartbeatIntervalSeconds = Double($0) })
        ) {
          ForEach(WebSocketHeartbeatInterval.allCases) { interval in
            Text(interval.title).tag(interval.rawValue)
          }
        }
        .pickerStyle(.menu)
        .fixedSize(horizontal: true, vertical: false)
        .disabled(!service.automaticHeartbeat)
        Spacer(minLength: 0)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(surface)
  }
}
