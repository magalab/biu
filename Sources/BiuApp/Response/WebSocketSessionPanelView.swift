import BiuCore
import Foundation
import SwiftUI

private enum WebSocketComposerMode: String, CaseIterable, Identifiable {
  case text = "Text"
  case json = "JSON"
  case binary = "Binary"

  var id: String { rawValue }

  var title: LocalizedStringKey {
    switch self {
    case .text: return "Text"
    case .json: return "JSON"
    case .binary: return "Binary"
    }
  }
}

private enum WebSocketBinarySource: String, CaseIterable, Identifiable {
  case file = "File"
  case base64 = "Base64"
  case hex = "Hex"

  var id: String { rawValue }

  var title: LocalizedStringKey {
    switch self {
    case .file: return "File"
    case .base64: return "Base64"
    case .hex: return "Hex"
    }
  }
}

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

struct WebSocketSessionPanelView: View {
  let service: WebSocketSessionService
  let surface: Color
  let surfaceRaised: Color
  let accent: Color
  @State private var composerMode = WebSocketComposerMode.text
  @State private var messageText = ""
  @State private var binarySource = WebSocketBinarySource.file
  @State private var binaryBase64 = ""
  @State private var binaryHex = ""
  @State private var binaryFileName: String?
  @State private var binaryFileData: Data?
  @State private var binaryFileError: String?
  @State private var isBinaryFileImporterPresented = false
  @State private var isHandshakeExpanded = false

  var body: some View {
    VStack(spacing: 0) {
      summary
      handshakeSection
      controls
      Divider()
      messageList
      composer
    }
    .background(surface)
    .fileImporter(
      isPresented: $isBinaryFileImporterPresented,
      allowedContentTypes: [.data],
      allowsMultipleSelection: false,
      onCompletion: handleBinaryFileResult)
  }

  private var summary: some View {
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
        metric("Dropped", value: "\(service.metadata.droppedCount)")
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

  @ViewBuilder
  private var handshakeSection: some View {
    if let handshake = service.metadata.handshake {
      VStack(alignment: .leading, spacing: 0) {
        Button {
          isHandshakeExpanded.toggle()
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
            Image(systemName: isHandshakeExpanded ? "chevron.up" : "chevron.down")
              .font(.caption.weight(.semibold))
              .foregroundStyle(.secondary)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 10)
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if isHandshakeExpanded {
          if handshakeHeaderRows.isEmpty {
            Text("No handshake response headers")
              .font(.caption)
              .foregroundStyle(.secondary)
              .padding(.horizontal, 16)
              .padding(.bottom, 10)
          } else {
            ScrollView {
              LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(handshakeHeaderRows) { row in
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
  }

  private var handshakeHeaderRows: [ResponseHeaderRow] {
    guard let handshake = service.metadata.handshake else { return [] }
    return handshake.headers.enumerated().map { index, header in
      ResponseHeaderRow(id: "websocket-handshake-\(index)", name: header.name, value: header.value)
    }
  }

  private var controls: some View {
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

  @ViewBuilder
  private var messageList: some View {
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

  private var composer: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        Picker("Message format", selection: $composerMode) {
          ForEach(WebSocketComposerMode.allCases) { mode in
            Text(mode.title).tag(mode)
          }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 260)

        Spacer()
        Text(composerHint)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }

      switch composerMode {
      case .text, .json:
        messageEditor
      case .binary:
        binaryEditor
      }

      HStack(spacing: 8) {
        if let composerError {
          Label(LocalizedStringKey(composerError), systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(.red)
        } else {
          if composerMode == .binary {
            Text("Choose a source for the binary payload")
              .font(.caption)
              .foregroundStyle(.secondary)
          } else {
            Text("Message is sent after connection")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        Spacer()
        Button("Send", systemImage: "paperplane.fill", action: sendMessage)
          .fixedSize(horizontal: true, vertical: false)
          .disabled(!canSend)
      }
    }
    .padding(12)
    .background(surfaceRaised)
  }

  private var messageEditor: some View {
    ZStack(alignment: .topLeading) {
      CodeTextEditor(text: $messageText)
        .frame(minHeight: 64, maxHeight: 100)

      if messageText.isEmpty {
        Group {
          if composerMode == .json {
            Text(verbatim: #"{ "message": "hello" }"#)
          } else {
            Text("Message")
          }
        }
        .font(.system(.body, design: .monospaced))
        .foregroundStyle(.tertiary)
        .padding(8)
        .allowsHitTesting(false)
      }
    }
    .background(surface)
    .clipShape(.rect(cornerRadius: 6))
  }

  private var binaryEditor: some View {
    VStack(alignment: .leading, spacing: 8) {
      Picker("Binary source", selection: $binarySource) {
        ForEach(WebSocketBinarySource.allCases) { source in
          Text(source.title).tag(source)
        }
      }
      .pickerStyle(.segmented)

      switch binarySource {
      case .file:
        fileBinaryInput
      case .base64:
        CodeTextEditor(text: $binaryBase64)
          .frame(minHeight: 64, maxHeight: 100)
          .background(surface)
          .clipShape(.rect(cornerRadius: 6))
      case .hex:
        TextField("Hex bytes, for example 01 FF 2A", text: $binaryHex)
          .textFieldStyle(.roundedBorder)
          .font(.system(.body, design: .monospaced))
          .autocorrectionDisabled(true)
          .onSubmit(sendMessage)
      }
    }
  }

  private var fileBinaryInput: some View {
    HStack(spacing: 10) {
      Image(systemName: binaryFileName == nil ? "doc.badge.plus" : "doc.fill")
        .font(.title3)
        .foregroundStyle(accent)
      VStack(alignment: .leading, spacing: 3) {
        if let binaryFileName {
          Text(binaryFileName)
            .lineLimit(1)
          if let binaryFileData {
            Text(
              ByteCountFormatter.string(
                fromByteCount: Int64(binaryFileData.count), countStyle: .file)
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }
        } else {
          Text("Choose a file to send as binary")
            .foregroundStyle(.secondary)
        }
      }
      Spacer()
      Button("Choose…", systemImage: "folder") {
        isBinaryFileImporterPresented = true
      }
      .fixedSize(horizontal: true, vertical: false)
    }
    .padding(10)
    .background(surface)
    .clipShape(.rect(cornerRadius: 6))
  }

  private var composerHint: LocalizedStringKey {
    switch composerMode {
    case .text: return "UTF-8 text frame"
    case .json: return "Sent as a text frame"
    case .binary: return "Binary frame"
    }
  }

  private var composerError: String? {
    switch composerMode {
    case .text:
      return nil
    case .json:
      let value = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !value.isEmpty else { return nil }
      guard let data = value.data(using: .utf8),
        (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil
      else {
        return "Invalid JSON"
      }
      return nil
    case .binary:
      switch binarySource {
      case .file:
        return binaryFileError
      case .base64:
        let value = binaryBase64.filter { !$0.isWhitespace }
        guard !value.isEmpty else { return nil }
        return Data(base64Encoded: value) == nil ? "Enter valid Base64 data" : nil
      case .hex:
        let value = binaryHex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        return Self.hexData(value) == nil ? "Enter complete hexadecimal byte pairs" : nil
      }
    }
  }

  private var canSend: Bool {
    guard service.canSend, composerError == nil else { return false }
    switch composerMode {
    case .text, .json:
      return !messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    case .binary:
      return binaryData != nil
    }
  }

  private func sendMessage() {
    switch composerMode {
    case .text, .json:
      let text = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
      guard canSend else { return }
      if service.sendText(text) { messageText = "" }
    case .binary:
      guard canSend, let data = binaryData else { return }
      _ = service.sendBinary(data)
    }
  }

  private var binaryData: Data? {
    switch binarySource {
    case .file:
      return binaryFileData
    case .base64:
      let value = binaryBase64.filter { !$0.isWhitespace }
      return value.isEmpty ? nil : Data(base64Encoded: value)
    case .hex:
      return Self.hexData(binaryHex)
    }
  }

  private func handleBinaryFileResult(_ result: Result<[URL], Error>) {
    switch result {
    case .success(let urls):
      guard let url = urls.first else { return }
      let didStartAccessing = url.startAccessingSecurityScopedResource()
      defer {
        if didStartAccessing { url.stopAccessingSecurityScopedResource() }
      }
      do {
        binaryFileData = try Data(contentsOf: url)
        binaryFileName = url.lastPathComponent
        binaryFileError = nil
      } catch {
        binaryFileData = nil
        binaryFileName = url.lastPathComponent
        binaryFileError = "Could not read file: \(error.localizedDescription)"
      }
    case .failure(let error):
      binaryFileData = nil
      binaryFileName = nil
      binaryFileError = error.localizedDescription
    }
  }

  private static func hexData(_ value: String) -> Data? {
    let normalized = value.filter { !$0.isWhitespace }
    guard !normalized.isEmpty, normalized.count.isMultiple(of: 2) else { return nil }

    var data = Data()
    data.reserveCapacity(normalized.count / 2)
    var index = normalized.startIndex
    while index < normalized.endIndex {
      let next = normalized.index(index, offsetBy: 2)
      guard let byte = UInt8(String(normalized[index..<next]), radix: 16) else { return nil }
      data.append(byte)
      index = next
    }
    return data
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
}
