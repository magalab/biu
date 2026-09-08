import AppKit
import BiuCore
import BiuCoreMQTT
import SwiftUI
import UniformTypeIdentifiers

struct MQTTSessionPanelView: View {
  @Bindable var service: MQTTSessionService
  let surface: Color
  let surfaceRaised: Color
  let accent: Color
  let onPublish: () -> Void
  @State private var isProtocolDetailsExpanded = false
  @State private var messageFilter = ""
  @State private var exportFeedback: ExportFeedback?
  @State private var exportFeedbackID = UUID()
  @State private var isExporting = false

  private enum ExportFeedback {
    case noMessages
    case exported(Int)
    case failed(String)
  }

  init(
    service: MQTTSessionService, surface: Color, surfaceRaised: Color, accent: Color,
    onPublish: @escaping () -> Void
  ) {
    self._service = Bindable(wrappedValue: service)
    self.surface = surface
    self.surfaceRaised = surfaceRaised
    self.accent = accent
    self.onPublish = onPublish
  }

  var body: some View {
    VStack(spacing: 0) {
      sessionSummary
      Divider()
      messageList
      Divider()
      composer
    }
    .background(surface)
    .task(id: exportFeedbackID) {
      guard exportFeedback != nil else { return }
      try? await Task.sleep(for: .seconds(3))
      guard !Task.isCancelled else { return }
      exportFeedback = nil
    }
  }

  private var sessionSummary: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label("MQTT session", systemImage: "antenna.radiowaves.left.and.right")
          .font(.headline)
        Spacer()
        Menu {
          Button("Export visible CSV", systemImage: "tablecells") {
            exportMessages(.csv)
          }
          Button("Export visible JSON", systemImage: "curlybraces") {
            exportMessages(.json)
          }
        } label: {
          Image(systemName: "square.and.arrow.up")
        }
        .menuStyle(.borderlessButton)
        .controlSize(.small)
        .accessibilityLabel("Export MQTT messages")
        .help("Export the messages currently visible after filtering")
        .disabled(filteredMessages.isEmpty || isExporting)
        Button("Clear") { service.clearMessages() }
          .buttonStyle(.borderless)
          .disabled(service.messages.isEmpty)
      }

      exportFeedbackView

      HStack(spacing: 8) {
        Circle()
          .fill(stateColor)
          .frame(width: 8, height: 8)
          .accessibilityHidden(true)
        localizedStatusText
          .font(.subheadline.weight(.medium))
          .foregroundStyle(.primary)
          .lineLimit(1)
        Spacer()
      }

      if !service.broker.isEmpty {
        Text(service.broker)
          .font(.system(.caption, design: .monospaced))
          .lineLimit(1)
      }
      if !service.clientID.isEmpty {
        HStack(spacing: 4) {
          Text(LocalizedStringKey(service.protocolVersion.displayName))
          Text("·")
          Text(service.clientID)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
      }
      if service.state != .idle && !service.subscriptionResults.isEmpty {
        Label {
          subscriptionResultText
            .lineLimit(2)
        } icon: {
          Image(
            systemName: service.subscriptionResultAccepted == true
              ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
          )
          .foregroundStyle(service.subscriptionResultAccepted == true ? .green : .orange)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface)
        .clipShape(.rect(cornerRadius: 6))
      }

      if service.hasProtocolDetails {
        DisclosureGroup("Protocol details", isExpanded: $isProtocolDetailsExpanded) {
          protocolDetails
            .padding(.top, 4)
        }
        .font(.caption)
      }

      if service.assertionMessageCount > 0 && !service.assertionEvaluations.isEmpty {
        DisclosureGroup("Assertions") {
          VStack(alignment: .leading, spacing: 6) {
            Text("Evaluated against \(service.assertionMessageCount) messages")
              .font(.caption2)
              .foregroundStyle(.secondary)
            AssertionResultsView(evaluations: service.assertionEvaluations)
          }
          .padding(.top, 4)
        }
        .font(.caption)
      }

      HStack(spacing: 8) {
        sessionMetric("Received", value: service.receivedCount)
        sessionMetric("Sent", value: service.sentCount)
        sessionMetric("Dropped", value: service.droppedCount)
      }
    }
    .padding(12)
    .background(surfaceRaised)
  }

  private var stateColor: Color {
    switch service.state {
    case .connected, .subscribed:
      return .green
    case .failed:
      return .red
    case .idle:
      return .secondary
    case .connecting, .reconnecting, .stopping:
      return .orange
    }
  }

  @ViewBuilder
  private var localizedStatusText: some View {
    switch service.status {
    case .ready:
      Text("Ready")
    case .preparing:
      Text("Preparing MQTT…")
    case .reconnecting(let attempt, let delay):
      Text("Reconnecting · attempt \(attempt) · \(String(format: "%.1fs", delay))")
    case .subscribing:
      Text("Connected · subscribing")
    case .connected:
      Text("Connected")
    case .published:
      Text("Connected · published")
    case .subscriptionRejected:
      Text("Subscription rejected")
    case .received(let messageCount):
      Text("Connected · received \(messageCount) messages")
    case .publishFailed(let message):
      Text("Publish failed: \(message)")
    case .publishQueued(let count):
      Text("Queued · \(count) messages")
    case .disconnected:
      Text("Disconnected")
    case .failed(let message):
      Text(verbatim: message)
    }
  }

  @ViewBuilder
  private var subscriptionResultText: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(service.subscriptionResultAccepted == true ? "Subscribed" : "Subscription result")
      ForEach(service.subscriptionResults) { result in
        HStack(spacing: 4) {
          Text(verbatim: result.topicFilter)
          Text(verbatim: "·")
          localizedReasonName(result.reason)
          Text(verbatim: "(\(result.reason.rawValue))")
        }
      }
    }
  }

  private func localizedReasonName(_ reason: MQTTReasonCode) -> Text {
    if reason.name.hasPrefix("Unknown reason (0x") {
      let hex = String(format: "%02X", reason.rawValue)
      return Text("Unknown reason (0x\(hex))")
    }
    return Text(LocalizedStringKey(reason.name))
  }

  private var protocolDetails: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let details = service.connectionDetails {
        packetDetails(
          title: "CONNACK", reason: details.reason, properties: details.properties,
          metadata: [
            ("Session present", details.sessionPresent ? "Yes" : "No")
          ])
      }
      ForEach(service.subscriptionResults) { result in
        packetDetails(
          title: "SUBACK", reason: result.reason, properties: result.properties,
          metadata: [
            ("Topic filter", result.topicFilter),
            ("Requested QoS", String(result.requestedQoS.rawValue)),
          ])
      }
      if let details = service.lastPublishDetails {
        packetDetails(title: "PUBACK", reason: details.reason, properties: details.properties)
      }
      if let details = service.lastDisconnectDetails {
        packetDetails(
          title: "DISCONNECT", reason: details.reason, properties: details.properties,
          source: details.source)
      }
    }
    .padding(8)
    .background(surface)
    .clipShape(.rect(cornerRadius: 6))
  }

  private func packetDetails(
    title: String, reason: MQTTReasonCode?, properties: [MQTTPropertyDetail],
    metadata: [(String, String)] = [], source: MQTTDisconnectSource? = nil
  ) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(verbatim: title)
          .font(.caption.weight(.semibold).monospaced())
        Spacer()
        if let reason {
          HStack(spacing: 2) {
            localizedReasonName(reason)
            Text(verbatim: "(\(reason.rawValue))")
          }
          .font(.caption2.monospaced())
          .foregroundStyle(reason.isSuccess ? .green : .orange)
        } else {
          Text("No reason code")
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
      }
      ForEach(metadata, id: \.0) { item in
        detailRow(label: item.0, value: item.1)
      }
      if let source {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text("Source")
            .foregroundStyle(.secondary)
          Spacer(minLength: 8)
          disconnectSourceName(source)
        }
      }
      if !properties.isEmpty {
        Text("Properties")
          .font(.caption2.weight(.medium))
          .foregroundStyle(.secondary)
        ForEach(properties) { property in
          detailRow(label: property.name, value: property.value)
        }
      } else {
        Text("No properties")
          .font(.caption2)
          .foregroundStyle(.secondary)
      }
    }
  }

  private func detailRow(label: String, value: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(label)
        .foregroundStyle(.secondary)
      Spacer(minLength: 8)
      Text(verbatim: value)
        .multilineTextAlignment(.trailing)
        .lineLimit(2)
    }
    .font(.caption2)
  }

  @ViewBuilder
  private func disconnectSourceName(_ source: MQTTDisconnectSource) -> some View {
    switch source {
    case .client:
      Text("Client")
    case .server:
      Text("Server")
    case .network:
      Text("Network")
    case .timeout:
      Text("Timeout")
    case .error:
      Text("Error")
    }
  }

  private func sessionMetric(_ title: LocalizedStringKey, value: Int) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(value, format: .number)
        .font(.headline.monospacedDigit())
      Text(title)
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 8)
    .padding(.vertical, 6)
    .background(surface)
    .clipShape(.rect(cornerRadius: 6))
  }

  private var messageList: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Image(systemName: "line.3.horizontal.decrease.circle")
          .foregroundStyle(.secondary)
        TextField("Filter messages", text: $messageFilter)
          .textFieldStyle(.plain)
        if !messageFilter.isEmpty {
          Button {
            messageFilter = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }
          .buttonStyle(.borderless)
          .foregroundStyle(.secondary)
        }
        if !service.messages.isEmpty {
          Text("\(filteredMessages.count)/\(service.messages.count)")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .background(surfaceRaised)

      ScrollView {
        LazyVStack(alignment: .leading, spacing: 8) {
          if service.messages.isEmpty {
            ContentUnavailableView(
              "No MQTT messages",
              systemImage: "bubble.left.and.bubble.right",
              description: Text("Connect and subscribe to start receiving messages.")
            )
            .frame(maxWidth: .infinity, minHeight: 180)
          } else if filteredMessages.isEmpty {
            ContentUnavailableView(
              "No matching messages",
              systemImage: "line.3.horizontal.decrease.circle",
              description: Text("Try a different message filter.")
            )
            .frame(maxWidth: .infinity, minHeight: 180)
          } else {
            ForEach(filteredMessages) { message in
              MQTTMessageRow(message: message, surfaceRaised: surfaceRaised)
            }
          }
        }
        .padding(12)
      }
      .frame(maxHeight: .infinity)
    }
  }

  private var composer: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Session publish")
          .font(.headline)
        Spacer()
      }
      HStack {
        MQTTQoSPicker(selection: $service.composerQoS)
        Toggle("Retain", isOn: $service.composerRetain)
          .toggleStyle(.checkbox)
        Spacer()
      }
      Text(
        service.queuesPublishesWhileReconnecting
          ? "Messages are queued in memory while reconnecting."
          : "Publishes immediately while this session is connected."
      )
      .font(.caption2)
      .foregroundStyle(.secondary)
      TextField("Topic", text: $service.composerTopic)
        .textFieldStyle(.roundedBorder)
      HStack(alignment: .bottom, spacing: 8) {
        TextEditor(text: $service.composerPayload)
          .font(.system(.body, design: .monospaced))
          .frame(minHeight: 64, maxHeight: 110)
          .padding(4)
          .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
              .stroke(Color.primary.opacity(0.12), lineWidth: 1)
          }
        Button {
          onPublish()
        } label: {
          Image(systemName: "paperplane.fill")
            .frame(width: 32, height: 32)
        }
        .buttonStyle(.borderedProminent)
        .tint(accent)
        .accessibilityLabel("Publish message")
        .disabled(!service.canPublish || service.composerTopic.isEmpty)
      }
      Picker("Encoding", selection: $service.composerPayloadEncoding) {
        ForEach(MQTTPayloadEncoding.allCases, id: \.self) { encoding in
          Text(encoding.displayName).tag(encoding)
        }
      }
      .pickerStyle(.segmented)
    }
    .padding(12)
    .background(surfaceRaised)
  }

  private var filteredMessages: [BiuCore.MQTTMessage] {
    MQTTMessageFilter(query: messageFilter).filter(service.messages)
  }

  private enum MQTTMessageExportFormat: Sendable {
    case csv
    case json

    var fileExtension: String {
      switch self {
      case .csv: return "csv"
      case .json: return "json"
      }
    }

    var contentType: UTType {
      switch self {
      case .csv: return .commaSeparatedText
      case .json: return .json
      }
    }
  }

  private func exportMessages(_ format: MQTTMessageExportFormat) {
    let messages = filteredMessages
    guard !messages.isEmpty else {
      showExportFeedback(.noMessages)
      return
    }

    let panel = NSSavePanel()
    panel.allowedContentTypes = [format.contentType]
    panel.canCreateDirectories = true
    panel.nameFieldStringValue = "mqtt-messages.\(format.fileExtension)"
    guard panel.runModal() == .OK, let url = panel.url else { return }

    isExporting = true
    Task { @MainActor in
      do {
        try await Task.detached(priority: .userInitiated) {
          let data: Data
          switch format {
          case .csv:
            data = Data(MQTTMessageExporter.csv(messages).utf8)
          case .json:
            data = try MQTTMessageExporter.json(messages)
          }
          try data.write(to: url, options: .atomic)
        }.value
        showExportFeedback(.exported(messages.count))
      } catch is CancellationError {
        // The view may disappear while an export is being prepared.
      } catch {
        showExportFeedback(.failed(error.localizedDescription))
      }
      isExporting = false
    }
  }

  private func showExportFeedback(_ feedback: ExportFeedback) {
    exportFeedback = feedback
    exportFeedbackID = UUID()
  }

  @ViewBuilder
  private var exportFeedbackView: some View {
    switch exportFeedback {
    case .noMessages:
      Text("No messages to export")
        .font(.caption2)
        .foregroundStyle(.secondary)
    case .exported(let count):
      Text("Exported \(count) messages")
        .font(.caption2)
        .foregroundStyle(.secondary)
    case .failed(let message):
      Text("Export failed: \(message)")
        .font(.caption2)
        .foregroundStyle(.red)
        .textSelection(.enabled)
    case nil:
      EmptyView()
    }
  }
}

private struct MQTTMessageRow: View {
  let message: BiuCore.MQTTMessage
  let surfaceRaised: Color

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text(message.direction == .incoming ? "IN" : "OUT")
          .font(.caption2.weight(.bold).monospaced())
          .foregroundStyle(message.direction == .incoming ? .green : .blue)
        if let topic = message.topic {
          Text(topic)
            .font(.system(.caption, design: .monospaced))
            .lineLimit(1)
        }
        if let qos = message.qos {
          Text("QoS \(qos.rawValue)")
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        if message.retain {
          Text("Retain")
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        Spacer()
        Text(message.timestamp, style: .time)
          .font(.caption2)
          .foregroundStyle(.secondary)
      }
      Text(message.payloadPreview.isEmpty ? "<empty>" : message.payloadPreview)
        .font(.system(.body, design: .monospaced))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lineLimit(8)
    }
    .padding(10)
    .background(surfaceRaised)
    .clipShape(.rect(cornerRadius: 8))
  }
}
