import BiuCore
import SwiftUI

struct MQTTConnectionEditorView: View {
  @Binding var configuration: MQTTRequestConfiguration
  @Binding var queryParameters: [QueryParameter]
  let endpoint: String
  let proxyConfigured: Bool
  let surface: Color
  let onDeleteAllQueryParameters: () -> Void
  @State private var rememberedWill: MQTTWillConfiguration?
  @State private var rememberedTLS: MQTTTLSConfiguration?
  @State private var rememberedReconnect: MQTTReconnectConfiguration?

  var body: some View {
    Form {
      Section("Protocol") {
        Picker("Version", selection: $configuration.protocolVersion) {
          ForEach(MQTTProtocolVersion.allCases, id: \.self) { version in
            Text(LocalizedStringKey(version.displayName)).tag(version)
          }
        }
        .pickerStyle(.menu)
      }

      if proxyConfigured {
        Label(
          "MQTT does not support the configured workspace proxy",
          systemImage: "exclamationmark.triangle.fill"
        )
        .foregroundStyle(.orange)
        .fixedSize(horizontal: false, vertical: true)
      }

      Section("Session") {
        TextField("Client ID", text: $configuration.clientID)
        Stepper(
          value: $configuration.keepAliveSeconds,
          in: 1...65_535,
          step: 5
        ) {
          LabeledContent("Keep-alive", value: "\(configuration.keepAliveSeconds) s")
        }
        Toggle(cleanSessionLabel, isOn: $configuration.cleanSession)
        if effectiveProtocolVersion == .v5 {
          if configuration.cleanSession {
            Stepper(value: sessionExpiryBinding, in: 0...Int(UInt32.max), step: 60) {
              LabeledContent(
                "Session expiry",
                value: sessionExpiryBinding.wrappedValue == 0
                  ? "0 s" : "\(sessionExpiryBinding.wrappedValue) s")
            }
            Text("The session expires this many seconds after disconnecting.")
              .font(.caption)
              .foregroundStyle(.secondary)
          } else {
            LabeledContent("Session expiry", value: "Persistent")
            Text("Persistent sessions use the broker's maximum expiry.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
      }

      Section("Credentials") {
        TextField("Username (optional)", text: optionalText($configuration.username))
        SecureField("Password (optional)", text: optionalText($configuration.password))
      }

      Section("TLS security") {
        Toggle("Use custom TLS settings", isOn: tlsEnabledBinding)
          .disabled(configuration.tls == nil && !endpoint.isEmpty && !endpointUsesTLS)
        Text("Only applies to mqtts://, mqtt+wss://, and mqtt+quic:// endpoints.")
          .font(.caption)
          .foregroundStyle(.secondary)
        if !endpoint.isEmpty && !endpointUsesTLS {
          Text(
            "Change the endpoint to mqtts://, mqtt+wss://, or mqtt+quic:// before enabling custom TLS settings."
          )
          .font(.caption)
          .foregroundStyle(.orange)
        }
        if configuration.tls != nil {
          TextField("Server name override (optional)", text: tlsOptionalText(\.serverName))
          TextField(
            "CA certificate secret (Base64 DER)", text: tlsOptionalText(\.caCertificate))
          TextField(
            "Client identity secret (Base64 PKCS#12)",
            text: tlsOptionalText(\.clientIdentity))
          SecureField(
            "Client identity password secret (optional)",
            text: tlsOptionalText(\.clientIdentityPassword))
          Text("Certificate and identity values must be stored in Keychain secrets.")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }

      Section("Reconnect") {
        Toggle("Automatically reconnect after a disconnect", isOn: reconnectEnabledBinding)
        if configuration.reconnect != nil {
          Stepper(
            value: reconnectValueBinding(\.maximumAttempts), in: 1...10
          ) {
            LabeledContent(
              "Maximum attempts", value: "\(reconnectBinding.wrappedValue.maximumAttempts)")
          }
          Stepper(
            value: reconnectValueBinding(\.initialDelaySeconds), in: 1...60
          ) {
            LabeledContent(
              "Initial delay", value: "\(reconnectBinding.wrappedValue.initialDelaySeconds) s")
          }
          Stepper(
            value: reconnectValueBinding(\.maximumDelaySeconds), in: 1...300
          ) {
            LabeledContent(
              "Maximum delay", value: "\(reconnectBinding.wrappedValue.maximumDelaySeconds) s")
          }
          Toggle(
            "Queue publishes while reconnecting",
            isOn: reconnectValueBinding(\.queuePublishesWhileReconnecting))
          if reconnectBinding.wrappedValue.queuePublishesWhileReconnecting {
            Stepper(
              value: reconnectValueBinding(\.maximumQueuedPublishes), in: 1...100
            ) {
              LabeledContent(
                "Maximum queued publishes",
                value: "\(reconnectBinding.wrappedValue.maximumQueuedPublishes)")
            }
          }
          Text(
            "Queued messages stay in memory and are sent once after the connection is restored."
          )
          .font(.caption)
          .foregroundStyle(.secondary)
        }
      }

      Section("Last Will") {
        Toggle("Publish a Last Will", isOn: willEnabledBinding)
        Text("The broker publishes this message when the connection ends unexpectedly.")
          .font(.caption)
          .foregroundStyle(.secondary)
        if configuration.will != nil {
          MQTTWillFields(configuration: willBinding)
          Text("Last Will QoS is fixed at QoS 0 by the current MQTT adapter.")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }

      if !queryParameters.isEmpty {
        Section("URL query parameters") {
          Label(
            "MQTT does not support URL query parameters. Remove them before sending.",
            systemImage: "exclamationmark.triangle.fill"
          )
          .foregroundStyle(.orange)
          .fixedSize(horizontal: false, vertical: true)
          Button(role: .destructive, action: onDeleteAllQueryParameters) {
            Label("Remove query parameters", systemImage: "trash")
          }
        }
      }
    }
    .formStyle(.grouped)
    .scrollContentBackground(.hidden)
    .background(surface)
    .padding(.horizontal, 8)
    .onChange(of: configuration.cleanSession) { _, isCleanStart in
      if !isCleanStart {
        configuration.sessionExpirySeconds = nil
      }
    }
    .onChange(of: configuration.protocolVersion) { _, protocolVersion in
      guard protocolVersion != .v5 else { return }
      if protocolVersion == .v311 || parsedEffectiveProtocolVersion == .v311 {
        configuration.sessionExpirySeconds = nil
      }
    }
    .onChange(of: parsedEffectiveProtocolVersion) { oldVersion, newVersion in
      guard let newVersion, newVersion != .v5, oldVersion != newVersion else { return }
      configuration.sessionExpirySeconds = nil
    }
  }

  private var cleanSessionLabel: LocalizedStringKey {
    effectiveProtocolVersion == .v5 ? "Clean start" : "Clean session"
  }

  private var effectiveProtocolVersion: MQTTProtocolVersion {
    parsedEffectiveProtocolVersion ?? configuration.protocolVersion
  }

  private var parsedEffectiveProtocolVersion: MQTTProtocolVersion? {
    configuration.effectiveProtocolVersion(for: endpoint)
  }

  private var endpointUsesTLS: Bool {
    guard let scheme = URL(string: endpoint)?.scheme else { return false }
    return MQTTEndpointTransport(scheme: scheme)?.usesTLS == true
  }

  private var sessionExpiryBinding: Binding<Int> {
    Binding(
      get: { Int(configuration.sessionExpirySeconds ?? 0) },
      set: { configuration.sessionExpirySeconds = UInt32(clamping: $0) })
  }

  private var willEnabledBinding: Binding<Bool> {
    Binding(
      get: { configuration.will != nil },
      set: { isEnabled in
        if isEnabled {
          configuration.will = configuration.will ?? rememberedWill ?? MQTTWillConfiguration()
        } else {
          rememberedWill = configuration.will
          configuration.will = nil
        }
      })
  }

  private var willBinding: Binding<MQTTWillConfiguration> {
    Binding(
      get: { configuration.will ?? MQTTWillConfiguration() },
      set: { configuration.will = $0 })
  }

  private var tlsEnabledBinding: Binding<Bool> {
    Binding(
      get: { configuration.tls != nil },
      set: { isEnabled in
        if isEnabled {
          configuration.tls = configuration.tls ?? rememberedTLS ?? MQTTTLSConfiguration()
        } else {
          rememberedTLS = configuration.tls
          configuration.tls = nil
        }
      })
  }

  private var tlsBinding: Binding<MQTTTLSConfiguration> {
    Binding(
      get: { configuration.tls ?? MQTTTLSConfiguration() },
      set: { configuration.tls = $0 })
  }

  private var reconnectEnabledBinding: Binding<Bool> {
    Binding(
      get: { configuration.reconnect != nil },
      set: { isEnabled in
        if isEnabled {
          configuration.reconnect =
            configuration.reconnect ?? rememberedReconnect
            ?? MQTTReconnectConfiguration()
        } else {
          rememberedReconnect = configuration.reconnect
          configuration.reconnect = nil
        }
      })
  }

  private var reconnectBinding: Binding<MQTTReconnectConfiguration> {
    Binding(
      get: { configuration.reconnect ?? MQTTReconnectConfiguration() },
      set: { configuration.reconnect = $0 })
  }

  private func reconnectValueBinding<T>(
    _ keyPath: WritableKeyPath<MQTTReconnectConfiguration, T>
  ) -> Binding<T> {
    Binding(
      get: { reconnectBinding.wrappedValue[keyPath: keyPath] },
      set: { value in
        var reconnect = reconnectBinding.wrappedValue
        reconnect[keyPath: keyPath] = value
        reconnectBinding.wrappedValue = reconnect
      })
  }

  private func tlsOptionalText(
    _ keyPath: WritableKeyPath<MQTTTLSConfiguration, String?>
  ) -> Binding<String> {
    Binding(
      get: { tlsBinding.wrappedValue[keyPath: keyPath] ?? "" },
      set: { value in
        var tls = tlsBinding.wrappedValue
        tls[keyPath: keyPath] = value.isEmpty ? nil : value
        tlsBinding.wrappedValue = tls
      })
  }

  private func optionalText(_ value: Binding<String?>) -> Binding<String> {
    Binding(
      get: { value.wrappedValue ?? "" },
      set: { value.wrappedValue = $0.isEmpty ? nil : $0 })
  }
}

private struct MQTTWillFields: View {
  @Binding var configuration: MQTTWillConfiguration

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      TextField("Topic", text: $configuration.topic)
        .textFieldStyle(.roundedBorder)
      HStack {
        Picker("Encoding", selection: $configuration.payloadEncoding) {
          ForEach(MQTTPayloadEncoding.allCases, id: \.self) { encoding in
            Text(encoding.displayName).tag(encoding)
          }
        }
        .pickerStyle(.menu)
        Toggle("Retain", isOn: $configuration.retain)
      }
      Text("Payload")
        .font(.headline)
      TextEditor(text: $configuration.payload)
        .font(.system(.body, design: .monospaced))
        .frame(minHeight: 120)
        .padding(6)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(.rect(cornerRadius: 8))
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        }
      if configuration.payloadEncoding == .base64 {
        Text("Base64 payload is decoded before publishing.")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
  }
}

struct MQTTPublishEditorView: View {
  @Binding var publish: MQTTPublishConfiguration?
  let surface: Color
  let accent: Color

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if publish == nil {
        ContentUnavailableView(
          "Publish on connect is disabled",
          systemImage: "arrow.up.circle",
          description: Text("Add a publish message to send data after connecting."))
        Button {
          publish = MQTTPublishConfiguration()
        } label: {
          Label("Add publish message", systemImage: "plus")
        }
        .buttonStyle(.borderedProminent)
        .tint(accent)
      } else {
        VStack(alignment: .leading, spacing: 3) {
          Text("Publish on connect")
            .font(.headline)
          Text("Sent once automatically after subscriptions are ready.")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        MQTTPublishFields(configuration: publishBinding)
        Button(role: .destructive) {
          publish = nil
        } label: {
          Label("Remove publish message", systemImage: "trash")
        }
        .buttonStyle(.borderless)
      }
      Spacer()
    }
    .padding(12)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(surface)
  }

  private var publishBinding: Binding<MQTTPublishConfiguration> {
    Binding(
      get: { publish ?? MQTTPublishConfiguration() },
      set: { publish = $0 })
  }
}

private struct MQTTPublishFields: View {
  @Binding var configuration: MQTTPublishConfiguration

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      TextField("Topic", text: $configuration.topic)
        .textFieldStyle(.roundedBorder)
      HStack {
        MQTTQoSPicker(selection: $configuration.qos)
        Picker("Encoding", selection: $configuration.payloadEncoding) {
          ForEach(MQTTPayloadEncoding.allCases, id: \.self) { encoding in
            Text(encoding.displayName).tag(encoding)
          }
        }
        .pickerStyle(.menu)
        Toggle("Retain", isOn: $configuration.retain)
      }
      Text("Payload")
        .font(.headline)
      TextEditor(text: $configuration.payload)
        .font(.system(.body, design: .monospaced))
        .frame(minHeight: 180)
        .padding(6)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(.rect(cornerRadius: 8))
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        }
      if configuration.payloadEncoding == .base64 {
        Text("Base64 payload is decoded before publishing.")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
  }
}

struct MQTTSubscriptionsEditorView: View {
  @Binding var subscriptions: [MQTTSubscription]
  let surface: Color
  let surfaceRaised: Color
  let accent: Color

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Topics to receive")
          .font(.headline)
        Spacer()
        Button {
          subscriptions.append(MQTTSubscription(topicFilter: "biu/events"))
        } label: {
          Label("Add", systemImage: "plus")
        }
        .buttonStyle(.borderedProminent)
        .tint(accent)
      }

      if subscriptions.isEmpty {
        ContentUnavailableView(
          "No subscriptions",
          systemImage: "arrow.down.circle",
          description: Text("Add a topic filter to receive messages."))
      } else {
        ScrollView {
          LazyVStack(spacing: 8) {
            ForEach($subscriptions) { $subscription in
              HStack(spacing: 8) {
                Toggle("", isOn: $subscription.enabled)
                  .labelsHidden()
                  .accessibilityLabel("Enable subscription")
                  .help("Enable subscription")
                TextField("Topic filter", text: $subscription.topicFilter)
                  .textFieldStyle(.roundedBorder)
                MQTTQoSPicker(selection: $subscription.qos)
                Button(role: .destructive) {
                  subscriptions.removeAll { $0.id == subscription.id }
                } label: {
                  Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Remove subscription")
              }
              .padding(10)
              .background(surfaceRaised)
              .clipShape(.rect(cornerRadius: 8))
            }
          }
        }
      }
      Spacer()
    }
    .padding(12)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(surface)
  }
}

struct MQTTQoSPicker: View {
  @Binding var selection: MQTTQoSLevel

  var body: some View {
    HStack(spacing: 6) {
      Text("QoS")
        .font(.caption)
        .foregroundStyle(.secondary)
      Picker("QoS", selection: $selection) {
        ForEach(MQTTQoSLevel.allCases, id: \.self) { qos in
          Text(verbatim: qos.rawValue.description).tag(qos)
        }
      }
      .labelsHidden()
      .pickerStyle(.segmented)
      .controlSize(.small)
      .frame(width: 96)
      .help("QoS")
    }
  }
}
