import BiuCore
import SwiftUI

struct RequestAssertionsEditor: View {
  @Binding var assertions: [Assertion]
  let requestProtocol: RequestProtocol
  let defaultStatusCode: Int

  static func defaultStatusCode(for requestProtocol: RequestProtocol) -> Int {
    requestProtocol == .grpc ? 0 : 200
  }

  private var isMQTT: Bool { requestProtocol == .mqtt }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 3) {
          Text("Assertions").font(.title3.weight(.semibold))
          Group {
            if isMQTT {
              Text(
                "Assertions run for each incoming MQTT message; failures remain visible in the session panel."
              )
            } else {
              Text("Assertions run after each request; failures appear in the response Tests tab.")
            }
          }
          .font(.callout)
          .foregroundStyle(.secondary)
        }
        Spacer()
        Button {
          if isMQTT {
            assertions.append(Assertion(target: "topic", operatorName: "exists", value: ""))
          } else {
            assertions.append(
              Assertion(target: "status", operatorName: "equals", value: String(defaultStatusCode)))
          }
        } label: {
          Label("Add assertion", systemImage: "plus")
        }
        .buttonStyle(.bordered)
      }

      ScrollView {
        LazyVStack(spacing: 8) {
          ForEach($assertions) { $assertion in
            assertionRow($assertion)
          }
          if assertions.isEmpty {
            Text("No assertions")
              .frame(maxWidth: .infinity, minHeight: 80)
              .foregroundStyle(.secondary)
          }
        }
      }
      Spacer()
    }
    .padding(16)
  }

  private func assertionRow(_ assertion: Binding<Assertion>) -> some View {
    HStack(spacing: 8) {
      Picker("Target", selection: assertion.target) {
        if isMQTT {
          Text("Topic").tag("topic")
          Text("Payload").tag("payload")
          Text("JSON").tag("json")
          Text("QoS").tag("qos")
          Text("Retain").tag("retain")
        } else {
          Text("Status").tag("status")
          Text("Header").tag("header")
          Text("JSON").tag("json")
        }
      }
      .labelsHidden()
      .frame(width: 100)
      TextField(pathPlaceholder, text: pathBinding(for: assertion))
        .textFieldStyle(.roundedBorder)
        .disabled(!supportsPath(for: assertion.wrappedValue.target))
      Picker("Operator", selection: assertion.operatorName) {
        Text("equals").tag("equals")
        Text("contains").tag("contains")
        Text("exists").tag("exists")
      }
      .labelsHidden()
      .frame(width: 110)
      TextField("Expected value", text: assertion.value)
        .textFieldStyle(.roundedBorder)
        .disabled(assertion.wrappedValue.operatorName == "exists")
      Button {
        let id = assertion.wrappedValue.id
        assertions.removeAll { $0.id == id }
      } label: {
        Image(systemName: "minus.circle")
      }
      .buttonStyle(.borderless)
    }
  }

  private func pathBinding(for assertion: Binding<Assertion>) -> Binding<String> {
    Binding(
      get: { assertion.wrappedValue.path ?? "" },
      set: { assertion.wrappedValue.path = $0.isEmpty ? nil : $0 })
  }

  private var pathPlaceholder: LocalizedStringKey {
    isMQTT ? "JSON Pointer (for JSON payloads)" : "JSON Pointer / header name"
  }

  private func supportsPath(for target: String) -> Bool {
    isMQTT ? target.caseInsensitiveCompare("json") == .orderedSame : target != "status"
  }
}
