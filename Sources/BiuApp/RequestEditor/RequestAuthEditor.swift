import BiuCore
import SwiftUI

struct RequestAuthEditor: View {
  @Binding var auth: AuthDefinition
  let accent: Color
  let accentSoft: Color
  let surface: Color
  let surfaceRaised: Color
  let borderColor: Color

  @State private var isTypeMenuPresented = false
  @State private var isBearerTokenRevealed = false
  @State private var isTypeButtonHovered = false
  @State private var hoveredAuthType: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      if auth.kind == "none" {
        emptyState
      } else {
        fields
      }
    }
    .background(surface)
  }

  private var header: some View {
    HStack(spacing: 12) {
      Button {
        isTypeMenuPresented.toggle()
      } label: {
        HStack(spacing: 6) {
          Text(authTypeTitle)
            .font(.callout.weight(.medium))
            .lineLimit(1)
          Spacer(minLength: 4)
          Image(systemName: "chevron.down")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .frame(width: 136, height: 28)
        .background(Color.primary.opacity(0.03))
        .overlay {
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .stroke(
              Color.primary.opacity(isTypeButtonHovered ? 0.18 : 0.10),
              lineWidth: 1)
        }
        .clipShape(.rect(cornerRadius: 6, style: .continuous))
      }
      .buttonStyle(.plain)
      .contentShape(Rectangle())
      .onHover { isTypeButtonHovered = $0 }
      .popover(isPresented: $isTypeMenuPresented, arrowEdge: .bottom) {
        VStack(alignment: .leading, spacing: 2) {
          ForEach(authTypeOptions) { option in
            authTypeOption(option.title, kind: option.kind)
          }
        }
        .padding(6)
        .frame(width: 148)
      }
      if auth.kind != "none" {
        Toggle("Enabled", isOn: $auth.enabled)
          .toggleStyle(.checkbox)
          .tint(accent)
      }
      Spacer()
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .background(surface)
    .overlay(alignment: .bottom) {
      borderColor.opacity(0.7).frame(height: 1)
    }
  }

  private var emptyState: some View {
    VStack(spacing: 10) {
      Image(systemName: "lock.open")
        .font(.system(size: 28, weight: .medium))
        .foregroundStyle(.secondary)
      Text("No authorization").font(.headline)
      Text("This request will be sent without generated authorization headers.")
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 24)
  }

  @ViewBuilder
  private var fields: some View {
    VStack(alignment: .leading, spacing: 18) {
      switch auth.kind {
      case "bearer":
        authFieldRow("Token") {
          HStack(spacing: 6) {
            if isBearerTokenRevealed {
              TextField("Token or {{secret:name}}", text: optionalBinding(\.token))
            } else {
              SecureField("Token or {{secret:name}}", text: optionalBinding(\.token))
            }
            Button {
              isBearerTokenRevealed.toggle()
            } label: {
              Image(systemName: isBearerTokenRevealed ? "eye.slash" : "eye")
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(isBearerTokenRevealed ? "Hide token" : "Show token")
          }
        }
      case "basic":
        authFieldRow("Username") {
          TextField("Username", text: optionalBinding(\.username))
            .textFieldStyle(.plain)
        }
        authFieldRow("Password") {
          SecureField("Password or {{secret:name}}", text: optionalBinding(\.password))
            .textFieldStyle(.plain)
        }
      case "api-key":
        authFieldRow("Key") {
          TextField("Header name or query parameter", text: optionalBinding(\.key))
            .textFieldStyle(.plain)
        }
        authFieldRow("Value") {
          SecureField("Value or {{secret:name}}", text: optionalBinding(\.value))
            .textFieldStyle(.plain)
        }
        HStack(spacing: 14) {
          Text("Add to")
            .font(.callout.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(width: 100, alignment: .leading)
          Picker("Location", selection: locationBinding) {
            Text("Header").tag("header")
            Text("Query parameters").tag("query")
          }
          .pickerStyle(.segmented)
          .frame(maxWidth: 280, alignment: .leading)
        }
      default:
        EmptyView()
      }
      if showsHeaderPrecedenceNote {
        Label(
          "Generated authentication values take precedence over a matching header.",
          systemImage: "info.circle"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
      }
    }
    .padding(18)
  }

  private var showsHeaderPrecedenceNote: Bool {
    guard auth.enabled else { return false }
    switch auth.kind {
    case "bearer", "basic":
      return true
    case "api-key":
      return (auth.location ?? "header") == "header"
    default:
      return false
    }
  }

  private var authTypeTitle: String {
    switch auth.kind {
    case "basic": return "Basic"
    case "bearer": return "Bearer Token"
    case "api-key": return "API Key"
    default: return "None"
    }
  }

  private var authTypeOptions: [AuthTypeOption] {
    [
      AuthTypeOption(title: "None", kind: "none"),
      AuthTypeOption(title: "Basic", kind: "basic"),
      AuthTypeOption(title: "Bearer Token", kind: "bearer"),
      AuthTypeOption(title: "API Key", kind: "api-key"),
    ]
  }

  private func authTypeOption(_ title: String, kind: String) -> some View {
    Button {
      auth.kind = kind
      isTypeMenuPresented = false
      if kind != "bearer" { isBearerTokenRevealed = false }
    } label: {
      HStack(spacing: 8) {
        Text(title)
        Spacer()
        if auth.kind == kind { Image(systemName: "checkmark") }
      }
      .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
      .contentShape(Rectangle())
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .background(
        auth.kind == kind
          ? accentSoft
          : hoveredAuthType == kind ? Color.primary.opacity(0.08) : .clear
      )
      .clipShape(.rect(cornerRadius: 5))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .frame(maxWidth: .infinity)
    .onHover { isHovered in
      hoveredAuthType = isHovered ? kind : nil
    }
  }

  private func authFieldRow<Content: View>(
    _ title: String,
    @ViewBuilder content: () -> Content
  ) -> some View {
    HStack(spacing: 14) {
      Text(title)
        .font(.callout.weight(.semibold))
        .foregroundStyle(.secondary)
        .frame(width: 100, alignment: .leading)
      content()
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(surface)
        .clipShape(.rect(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).stroke(borderColor) }
    }
  }

  private func optionalBinding(
    _ keyPath: WritableKeyPath<AuthDefinition, String?>
  ) -> Binding<String> {
    Binding(
      get: { auth[keyPath: keyPath] ?? "" },
      set: { auth[keyPath: keyPath] = $0.isEmpty ? nil : $0 })
  }

  private var locationBinding: Binding<String> {
    Binding(
      get: { auth.location ?? "header" },
      set: { auth.location = $0 })
  }
}

private struct AuthTypeOption: Identifiable {
  let title: String
  let kind: String

  var id: String { kind }
}
