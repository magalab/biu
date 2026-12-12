import BiuCore
import SwiftUI

struct GRPCMetadataEditorView: View {
  @Binding var metadata: [GRPCMetadataField]
  let accent: Color
  let surfaceRaised: Color

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Label("Metadata", systemImage: "list.bullet.rectangle")
            .font(.headline)
            .foregroundStyle(accent)
          Spacer()
          Button {
            metadata.append(GRPCMetadataField(name: ""))
          } label: {
            Label("Add metadata", systemImage: "plus")
          }
          .buttonStyle(.borderless)
        }

        if metadata.isEmpty {
          Text("No metadata")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
          ForEach($metadata) { $field in
            HStack(spacing: 8) {
              Toggle("Enabled", isOn: $field.enabled)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .accessibilityLabel("Enable metadata \(field.name)")
              TextField("Name", text: $field.name)
                .textFieldStyle(.roundedBorder)
              TextField("Value or {{secret:name}}", text: $field.value)
                .textFieldStyle(.roundedBorder)
              Toggle("Binary", isOn: $field.isBinary)
                .toggleStyle(.checkbox)
                .help("Binary metadata values use base64")
              Button {
                metadata.removeAll { $0.id == field.id }
              } label: {
                Image(systemName: "trash")
              }
              .buttonStyle(.borderless)
              .accessibilityLabel("Delete metadata \(field.name)")
            }
          }
        }
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .background(surfaceRaised)
      .clipShape(.rect(cornerRadius: 8))
    }
    .scrollContentBackground(.hidden)
  }
}

struct GRPCMessageEditorView: View {
  @Binding var configuration: GRPCRequestConfiguration
  let accent: Color
  let surfaceRaised: Color

  private var isValidJSON: Bool {
    if configuration.callType == .clientStreaming {
      return GRPCRequestExecutionService.isValidClientStreamingRequestJSON(
        configuration.requestJSON)
    }
    guard let data = configuration.requestJSON.data(using: .utf8) else { return false }
    return (try? JSONSerialization.jsonObject(with: data)) != nil
  }

  private var requestLabel: LocalizedStringKey {
    configuration.callType == .clientStreaming
      ? "Request messages JSON array" : "Request message JSON"
  }

  private var requestAccessibilityLabel: LocalizedStringKey {
    configuration.callType == .clientStreaming
      ? "gRPC request messages JSON array" : "gRPC request message JSON"
  }

  private var requestHelp: LocalizedStringKey {
    configuration.callType == .clientStreaming
      ? "Use a JSON array; each item is one protobuf request message."
      : "The JSON is validated against the selected protobuf message when sent."
  }

  var body: some View {
    let validJSON = isValidJSON
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label(requestLabel, systemImage: "curlybraces")
          .font(.headline)
          .foregroundStyle(accent)
        Spacer()
        Button {
          if let formatted = Self.formatJSON(configuration.requestJSON) {
            configuration.requestJSON = formatted
          }
        } label: {
          Label("Format JSON", systemImage: "text.alignleft")
        }
        .buttonStyle(.borderless)
        .disabled(!validJSON)
        Text(validJSON ? "Valid JSON" : "Invalid JSON")
          .font(.caption.weight(.medium))
          .foregroundStyle(validJSON ? .green : .red)
      }
      CodeTextEditor(text: $configuration.requestJSON, fontSize: 13)
        .frame(minHeight: 240, idealHeight: 320)
        .background(surfaceRaised)
        .clipShape(.rect(cornerRadius: 8))
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .accessibilityLabel(requestAccessibilityLabel)
      Text(requestHelp)
        .font(.caption)
        .foregroundStyle(.secondary)
    }
  }

  static func formatJSON(_ value: String) -> String? {
    guard let data = value.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data),
      let formattedData = try? JSONSerialization.data(
        withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    else { return nil }
    return String(data: formattedData, encoding: .utf8)
  }
}
