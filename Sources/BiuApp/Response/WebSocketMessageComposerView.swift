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

struct WebSocketMessageComposerView: View {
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

  var body: some View {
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
        } else if composerMode == .binary {
          Text("Choose a source for the binary payload")
            .font(.caption)
            .foregroundStyle(.secondary)
        } else {
          Text("Message is sent after connection")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
        Button("Send", systemImage: "paperplane.fill", action: sendMessage)
          .fixedSize(horizontal: true, vertical: false)
          .disabled(!canSend)
      }
    }
    .padding(12)
    .background(surfaceRaised)
    .fileImporter(
      isPresented: $isBinaryFileImporterPresented,
      allowedContentTypes: [.data],
      allowsMultipleSelection: false,
      onCompletion: handleBinaryFileResult)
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
}
