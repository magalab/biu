import BiuCore
import SwiftUI

enum RequestTab: String, CaseIterable {
  case params = "Params"
  case body = "Body"
  case auth = "Auth"
  case headers = "Headers"
  case variables = "Variables"
  case tests = "Tests"
}

struct RequestToolbarView: View {
  @Binding var endpointURL: String
  let isFixedProtocol: Bool
  let fixedProtocolName: String?
  let method: HTTPMethod
  let environmentName: String
  let isSending: Bool
  let canSend: Bool
  let isGraphQLSubscription: Bool
  let invalidRequestHelp: LocalizedStringKey
  let isConnected: Bool
  let surface: Color
  let inputSurface: Color
  let onURLChanged: () -> Void
  let onSelectMethod: (HTTPMethod) -> Void
  let onSave: () -> Void
  let onSend: () -> Void
  let onStop: () -> Void
  let onCopyAsCurl: () -> Void

  @State private var isMethodMenuPresented = false
  @State private var isSendMenuPresented = false
  @State private var isMethodHovered = false
  @State private var isURLHovered = false
  @State private var isSendHovered = false
  @State private var isSendMenuHovered = false
  @State private var hoveredMethod: HTTPMethod?
  @State private var hoveredSendAction: String?

  var body: some View {
    HStack(spacing: 10) {
      HStack(spacing: 0) {
        methodButton
        Rectangle()
          .fill(Color.primary.opacity(0.08))
          .frame(width: 1, height: 22)
        TemplateURLField(text: $endpointURL, onTextChanged: onURLChanged)
          .autocorrectionDisabled(true)
          .padding(.horizontal, 12)
          .frame(height: 36)
          .frame(minWidth: 200, idealWidth: 420, maxWidth: .infinity)
          .layoutPriority(1)
      }
      .background(inputSurface)
      .clipShape(.rect(cornerRadius: 9, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
          .stroke(
            Color.primary.opacity(isURLHovered || isMethodHovered ? 0.18 : 0.10),
            lineWidth: 1)
      }
      .onHover { isURLHovered = $0 }

      if EnvironmentSafety().isProduction(environmentName) {
        Label("PRODUCTION", systemImage: "exclamationmark.triangle.fill")
          .font(.caption.weight(.bold))
          .foregroundStyle(.orange)
          .help("Mutating requests require confirmation")
      }

      keyboardShortcuts
      sendButton
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(surface)
    .overlay(alignment: .bottom) {
      Color.primary.opacity(0.06).frame(height: 1)
    }
  }

  @ViewBuilder
  private var methodButton: some View {
    if isFixedProtocol {
      methodLabel(
        title: fixedProtocolDisplayName,
        showChevron: false
      )
      .accessibilityLabel("\(fixedProtocolName ?? "Streaming") request")
    } else {
      Button {
        isMethodMenuPresented.toggle()
      } label: {
        methodLabel(title: method.rawValue, showChevron: true)
      }
      .buttonStyle(.plain)
      .contentShape(Rectangle())
      .onHover { isMethodHovered = $0 }
      .popover(isPresented: $isMethodMenuPresented, arrowEdge: .bottom) {
        VStack(alignment: .leading, spacing: 2) {
          ForEach(HTTPMethod.allCases, id: \.self) { item in
            Button {
              isMethodMenuPresented = false
              onSelectMethod(item)
            } label: {
              HStack {
                Text(item.rawValue)
                  .font(.system(.body, design: .monospaced).weight(.semibold))
                  .lineLimit(1)
                  .foregroundStyle(item.presentationColor)
                Spacer()
                if method == item {
                  Image(systemName: "checkmark").foregroundStyle(item.presentationColor)
                }
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              .contentShape(Rectangle())
              .padding(.horizontal, 10)
              .padding(.vertical, 7)
              .background(
                method == item
                  ? item.presentationColor.opacity(0.10)
                  : hoveredMethod == item ? Color.primary.opacity(0.08) : .clear
              )
              .clipShape(.rect(cornerRadius: 6))
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .onHover { isHovered in
              hoveredMethod = isHovered ? item : nil
            }
          }
        }
        .padding(8)
        .frame(width: 144)
      }
    }
  }

  private var fixedProtocolDisplayName: String {
    switch fixedProtocolName {
    case "WebSocket": return "WS"
    case "GraphQL": return "GQL"
    default: return fixedProtocolName ?? method.rawValue
    }
  }

  private func methodLabel(title: String, showChevron: Bool) -> some View {
    HStack(spacing: 6) {
      Text(verbatim: title)
        .font(.system(.callout, design: .monospaced).weight(.bold))
        .lineLimit(1)
      if showChevron {
        Image(systemName: "chevron.down")
          .font(.system(size: 10, weight: .semibold))
          .opacity(0.75)
      }
    }
    .foregroundStyle(method.presentationColor)
    .padding(.horizontal, 12)
    .frame(width: isFixedProtocol ? 72 : 98, height: 36)
    .background(method.presentationColor.opacity(isMethodHovered ? 0.13 : 0.06))
  }

  private var keyboardShortcuts: some View {
    Group {
      Button("") { onSave() }
        .keyboardShortcut("s", modifiers: [.command])
    }
    .frame(width: 0, height: 0)
    .opacity(0)
  }

  @ViewBuilder
  private var sendButton: some View {
    if fixedProtocolName != nil {
      Button {
        if isSending { onStop() } else { onSend() }
      } label: {
        ZStack {
          Color.clear
          Text(primaryActionLabel)
            .font(.headline)
            .foregroundStyle(.white)
        }
        .frame(width: 84, height: 36)
        .background(isSending ? Color.red.opacity(0.86) : Color.accentColor)
        .overlay {
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Color.white.opacity(isSendHovered ? 0.12 : 0))
        }
        .clipShape(.rect(cornerRadius: 9, style: .continuous))
      }
      .keyboardShortcut(.return, modifiers: [.command])
      .buttonStyle(.plain)
      .disabled(!isSending && !canSend)
      .help(canSend ? "" : invalidRequestHelp)
      .contentShape(Rectangle())
      .onHover { isSendHovered = $0 }
    } else {
      httpSendButton
    }
  }

  private var httpSendButton: some View {
    HStack(spacing: 0) {
      Button {
        if isSending { onStop() } else { onSend() }
      } label: {
        ZStack {
          Color.clear
          Text(isSending ? "Stop" : "Send")
            .font(.headline)
            .foregroundStyle(.white)
        }
        .frame(width: 58, height: 36)
      }
      .keyboardShortcut(.return, modifiers: [.command])
      .buttonStyle(.plain)
      .contentShape(Rectangle())
      .background(Color.white.opacity(isSendHovered ? 0.12 : 0))
      .onHover { isSendHovered = $0 }

      Rectangle()
        .fill(Color.white.opacity(0.22))
        .frame(width: 1, height: 18)

      Button {
        isSendMenuPresented.toggle()
      } label: {
        ZStack {
          Color.clear
          Image(systemName: "chevron.down")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
        }
        .frame(width: 24, height: 36)
        .background(Color.white.opacity(isSendMenuHovered ? 0.12 : 0))
      }
      .buttonStyle(.plain)
      .contentShape(Rectangle())
      .onHover { isSendMenuHovered = $0 }
      .popover(isPresented: $isSendMenuPresented, arrowEdge: .bottom) {
        VStack(alignment: .leading, spacing: 2) {
          actionButton("Send now", id: "send", systemImage: "paperplane.fill", action: onSend)
          Divider().padding(.vertical, 4)
          actionButton(
            "Save request", id: "save", systemImage: "square.and.arrow.down", action: onSave)
          actionButton(
            "Copy as cURL", id: "curl", systemImage: "doc.on.doc", action: onCopyAsCurl)
        }
        .padding(8)
        .frame(width: 210)
      }
    }
    .background(isSending ? Color.red.opacity(0.86) : Color.accentColor)
    .clipShape(.rect(cornerRadius: 9, style: .continuous))
  }

  private var primaryActionLabel: LocalizedStringKey {
    if fixedProtocolName == "GraphQL" && isGraphQLSubscription {
      if isConnected { return "Disconnect" }
      if isSending { return "Connecting…" }
      return "Connect"
    }
    if fixedProtocolName == "gRPC" || fixedProtocolName == "GraphQL" {
      return isSending ? "Stop" : "Send"
    }
    guard fixedProtocolName != nil else { return isSending ? "Stop" : "Send" }
    if isConnected { return "Disconnect" }
    if isSending { return "Connecting…" }
    return "Connect"
  }

  private func actionButton(
    _ title: LocalizedStringKey, id: String, systemImage: String, action: @escaping () -> Void
  ) -> some View {
    Button {
      isSendMenuPresented = false
      action()
    } label: {
      Label(title, systemImage: systemImage)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .background(
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.primary.opacity(hoveredSendAction == id ? 0.08 : 0)))
    }
    .buttonStyle(.plain)
    .frame(maxWidth: .infinity)
    .contentShape(Rectangle())
    .onHover { isHovered in
      hoveredSendAction = isHovered ? id : nil
    }
  }
}

struct RequestTabsView: View {
  @Binding var selection: RequestTab
  let visibleTabs: [RequestTab]
  let requestProtocol: RequestProtocol
  let hasAuthentication: Bool
  let headerCount: Int
  let variableCount: Int
  let assertionCount: Int
  let surface: Color
  let surfaceRaised: Color
  let accent: Color
  @State private var hoveredTab: RequestTab?

  var body: some View {
    HStack(spacing: 0) {
      ForEach(visibleTabs, id: \.self) { tab in
        Button {
          selection = tab
        } label: {
          HStack(spacing: 7) {
            Text(LocalizedStringKey(tab.title(for: requestProtocol)))
            badge(for: tab)
          }
          .foregroundStyle(selection == tab ? .primary : .secondary)
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .background(
            selection == tab
              ? surfaceRaised
              : hoveredTab == tab ? Color.primary.opacity(0.08) : .clear
          )
          .overlay(alignment: .bottom) {
            if selection == tab { Rectangle().fill(accent).frame(height: 2) }
          }
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .onHover { isHovered in
          hoveredTab = isHovered ? tab : nil
        }
      }
      Spacer()
    }
    .background(surface)
  }

  @ViewBuilder
  private func badge(for tab: RequestTab) -> some View {
    if tab == .auth && hasAuthentication {
      Circle().fill(.green).frame(width: 8, height: 8)
    } else if tab == .headers && headerCount > 0 {
      countBadge(headerCount)
    } else if tab == .variables && variableCount > 0 {
      countBadge(variableCount)
    } else if tab == .tests && assertionCount > 0 {
      countBadge(assertionCount)
    }
  }

  private func countBadge(_ count: Int) -> some View {
    Text("\(count)")
      .font(.caption2)
      .padding(.horizontal, 6)
      .padding(.vertical, 2)
      .background(surfaceRaised)
      .clipShape(Capsule())
  }
}

extension RequestTab {
  static func visibleTabs(
    for requestProtocol: RequestProtocol, method: HTTPMethod
  ) -> [RequestTab] {
    allCases.filter { tab in
      if tab == .auth && requestProtocol != .http && requestProtocol != .graphql {
        return false
      }
      if requestProtocol == .http && method == .get && tab == .body {
        return false
      }
      if (requestProtocol == .sse || requestProtocol == .websocket)
        && (tab == .body || tab == .tests)
      {
        return false
      }
      return true
    }
  }

  fileprivate func title(for requestProtocol: RequestProtocol) -> String {
    if requestProtocol == .websocket, self == .params { return "Connection" }
    if requestProtocol == .mqtt {
      switch self {
      case .params: return "Connection"
      case .body: return "Publish on connect"
      case .headers: return "Subscriptions"
      default: return rawValue
      }
    }
    if requestProtocol == .graphql {
      switch self {
      case .body: return "Query"
      case .variables: return "Variables"
      default: return rawValue
      }
    }
    guard requestProtocol == .grpc else { return rawValue }
    switch self {
    case .params: return "RPC"
    case .body: return "Message"
    case .headers: return "Metadata"
    default: return rawValue
    }
  }
}
