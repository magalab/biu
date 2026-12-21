import BiuCore
import SwiftUI

private enum JWTBase64Mode: String, CaseIterable, Identifiable {
  case jwt
  case base64

  var id: String { rawValue }

  var title: LocalizedStringKey {
    switch self {
    case .jwt: return "JWT"
    case .base64: return "Base64"
    }
  }
}

struct JWTBase64View: View {
  @State private var mode: JWTBase64Mode = .jwt

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      ToolHeader(
        title: "JWT / Base64",
        description: "Inspect tokens and encode data without sending it over the network.",
        systemImage: "lock.shield")

      Picker("Tool", selection: $mode) {
        ForEach(JWTBase64Mode.allCases) { mode in
          Text(mode.title).tag(mode)
        }
      }
      .labelsHidden()
      .pickerStyle(.segmented)
      .frame(width: 240)

      Group {
        switch mode {
        case .jwt:
          JWTView()
        case .base64:
          Base64View()
        }
      }
    }
    .padding(20)
  }
}

private struct JWTView: View {
  @State private var token = ""
  @State private var header = #"{"typ":"JWT"}"#
  @State private var payload = #"{"sub":"biu"}"#
  @State private var key = ""
  @State private var algorithm: HMACAlgorithm = .sha256
  @State private var status: DeveloperStatusMessage?
  @State private var isError = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 12) {
        ToolPanel {
          VStack(alignment: .leading, spacing: 10) {
            Text("Token")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.secondary)

            TextEditor(text: $token)
              .font(.system(.body, design: .monospaced))
              .scrollContentBackground(.hidden)
              .padding(8)
              .background(Color(nsColor: .textBackgroundColor))
              .clipShape(.rect(cornerRadius: 8))
              .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                  .stroke(Color.primary.opacity(0.12), lineWidth: 1)
              }
              .textSelection(.enabled)

            HStack(spacing: 8) {
              Button("Decode", systemImage: "arrow.down.left", action: decode)
                .fixedSize(horizontal: true, vertical: false)
              Button("Verify", systemImage: "checkmark.seal", action: verify)
                .fixedSize(horizontal: true, vertical: false)
              Button("Copy token", systemImage: "doc.on.doc") {
                copyDeveloperText(token)
              }
              .fixedSize(horizontal: true, vertical: false)
            }
          }
        }
        .frame(minWidth: 300)

        VStack(alignment: .leading, spacing: 10) {
          DeveloperTextEditor(
            title: "Header JSON", text: $header, syntax: .json, showsLineNumbers: true)
          DeveloperTextEditor(
            title: "Payload JSON", text: $payload, syntax: .json, showsLineNumbers: true)
          ToolControlBar {
            HStack(spacing: 8) {
              SecureField("HMAC secret (never saved)", text: $key)
                .textFieldStyle(.roundedBorder)

              DeveloperMenuPicker(
                title: "Algorithm",
                selection: $algorithm,
                options: HMACAlgorithm.allCases,
                width: 140
              ) { Text($0.displayName) }

              Button("Encode", systemImage: "arrow.up.right", action: encode)
                .fixedSize(horizontal: true, vertical: false)
            }
          }
        }
        .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
      }

      DeveloperStatusView(message: status, isError: isError)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onChange(of: token) { _, newToken in
      let trimmed = newToken.trimmingCharacters(in: .whitespacesAndNewlines)
      guard trimmed.split(separator: ".").count == 3 else { return }
      if let inspection = try? JWTDeveloperTools.inspect(trimmed) {
        header = inspection.header
        payload = inspection.payload
        status =
          inspection.isExpired
          ? .localized(ToolStrings.tokenExpired)
          : .localized(ToolStrings.tokenNotExpired)
        isError = false
      }
    }
  }

  private func decode() {
    do {
      let inspection = try JWTDeveloperTools.inspect(token)
      header = inspection.header
      payload = inspection.payload
      status =
        inspection.isExpired
        ? .localized(ToolStrings.tokenExpired)
        : .localized(ToolStrings.tokenNotExpired)
      isError = false
    } catch {
      status = .verbatim(error.localizedDescription)
      isError = true
    }
  }

  private func verify() {
    guard !key.isEmpty else {
      status = .localized(ToolStrings.hmacSecretRequiredForVerification)
      isError = true
      return
    }
    do {
      let isValid = try JWTDeveloperTools.verifyHMAC(token, key: key)
      status =
        isValid
        ? .localized(ToolStrings.signatureValid)
        : .localized(ToolStrings.signatureInvalid)
      isError = !isValid
    } catch {
      status = .verbatim(error.localizedDescription)
      isError = true
    }
  }

  private func encode() {
    guard !key.isEmpty else {
      status = .localized(ToolStrings.hmacSecretRequiredForEncoding)
      isError = true
      return
    }
    do {
      token = try JWTDeveloperTools.encodeHMAC(
        headerJSON: header, payloadJSON: payload, key: key, algorithm: algorithm)
      status = .localized(ToolStrings.tokenEncoded)
      isError = false
    } catch {
      status = .verbatim(error.localizedDescription)
      isError = true
    }
  }
}

private struct Base64View: View {
  @State private var input = ""
  @State private var output = ""
  @State private var variant: Base64Variant = .standard
  @State private var isEncoding = true
  @State private var status: DeveloperStatusMessage?
  @State private var isError = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ToolControlBar {
        HStack(spacing: 10) {
          Picker("Operation", selection: $isEncoding) {
            Text("Encode").tag(true)
            Text("Decode").tag(false)
          }
          .labelsHidden()
          .pickerStyle(.segmented)
          .frame(width: 160)

          DeveloperMenuPicker(
            title: "Variant",
            selection: $variant,
            options: Base64Variant.allCases,
            width: 136
          ) { Text($0.displayName) }

          Spacer(minLength: 12)

          Button("Run", systemImage: "play.fill", action: run)
            .buttonStyle(.borderedProminent)
            .fixedSize(horizontal: true, vertical: false)
          Button("Copy output", systemImage: "doc.on.doc") {
            copyDeveloperText(output)
          }
          .fixedSize(horizontal: true, vertical: false)
        }
      }

      HStack(alignment: .top, spacing: 12) {
        DeveloperTextEditor(title: isEncoding ? "Text input" : "Base64 input", text: $input)
        DeveloperTextEditor(title: "Output", text: $output, isEditable: false)
      }
      DeveloperStatusView(message: status, isError: isError)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onChange(of: input) { _, _ in autoRun() }
    .onChange(of: isEncoding) { _, _ in autoRun() }
    .onChange(of: variant) { _, _ in autoRun() }
  }

  private func autoRun() {
    guard !input.isEmpty else {
      output = ""
      status = nil
      isError = false
      return
    }
    run()
  }

  private func run() {
    do {
      if isEncoding {
        output = EncodingDeveloperTools.encodeBase64(input, variant: variant)
        status = .verbatim("Encoded \(input.utf8.count) bytes.")
      } else {
        let data = try EncodingDeveloperTools.decodeBase64(input, variant: variant)
        guard let decoded = String(data: data, encoding: .utf8) else {
          throw DeveloperToolError.invalidBase64
        }
        output = decoded
        status = .verbatim("Decoded \(data.count) bytes.")
      }
      isError = false
    } catch {
      output = ""
      status = .verbatim(error.localizedDescription)
      isError = true
    }
  }
}
