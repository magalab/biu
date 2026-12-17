import BiuCore
import SwiftUI

struct RequestCreationMenu<MenuLabel: View>: View {
  let onCreate: (RequestProtocol) -> Void
  private let label: () -> MenuLabel

  @State private var isPresented = false
  @State private var isHovered = false
  @State private var hoveredProtocol: RequestProtocol?
  @SwiftUI.Environment(\.colorScheme) private var colorScheme

  init(
    onCreate: @escaping (RequestProtocol) -> Void,
    @ViewBuilder label: @escaping () -> MenuLabel
  ) {
    self.onCreate = onCreate
    self.label = label
  }

  private var accent: Color {
    BiuTheme(colorScheme: colorScheme).accent
  }

  var body: some View {
    Button {
      isPresented.toggle()
    } label: {
      HStack(spacing: 6) {
        label()
          .font(.callout.weight(.semibold))
        Image(systemName: "chevron.down")
          .font(.system(size: 9.5, weight: .semibold))
          .opacity(0.85)
      }
      .foregroundStyle(.white)
      .padding(.horizontal, 12)
      .frame(height: 32)
      .background(accent)
      .overlay {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .fill(Color.white.opacity(isHovered ? 0.12 : 0))
      }
      .clipShape(.rect(cornerRadius: 7, style: .continuous))
    }
    .buttonStyle(.plain)
    .fixedSize()
    .onHover { isHovered = $0 }
    .popover(isPresented: $isPresented, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 2) {
        protocolRow(.http, title: "HTTP Request", systemImage: "arrow.right.circle")
        protocolRow(.sse, title: "SSE Stream", systemImage: "dot.radiowaves.left.and.right")
        Divider().padding(.vertical, 4)
        protocolRow(.websocket, title: "WebSocket", systemImage: "network")
        protocolRow(.grpc, title: "gRPC", systemImage: "shippingbox")
        protocolRow(
          .graphql, title: "GraphQL", systemImage: "point.3.connected.trianglepath.dotted")
        protocolRow(.mqtt, title: "MQTT", systemImage: "antenna.radiowaves.left.and.right")
      }
      .padding(5)
      .frame(width: 138)
    }
  }

  private func protocolRow(
    _ requestProtocol: RequestProtocol,
    title: LocalizedStringKey,
    systemImage: String
  ) -> some View {
    Button {
      isPresented = false
      onCreate(requestProtocol)
    } label: {
      Label(title, systemImage: systemImage)
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
          RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(Color.primary.opacity(hoveredProtocol == requestProtocol ? 0.08 : 0))
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hoveredProtocol = $0 ? requestProtocol : nil }
  }
}

struct RequestCreationActions: View {
  let onCreate: (RequestProtocol) -> Void

  var body: some View {
    Group {
      Button {
        onCreate(.http)
      } label: {
        Label("HTTP Request", systemImage: "arrow.right.circle")
      }

      Button {
        onCreate(.sse)
      } label: {
        Label("SSE Stream", systemImage: "dot.radiowaves.left.and.right")
      }

      Divider()

      Button {
        onCreate(.websocket)
      } label: {
        Label("WebSocket", systemImage: "network")
      }

      Button {
        onCreate(.grpc)
      } label: {
        Label("gRPC", systemImage: "shippingbox")
      }

      Button {
        onCreate(.graphql)
      } label: {
        Label("GraphQL", systemImage: "point.3.connected.trianglepath.dotted")
      }

      Button {
        onCreate(.mqtt)
      } label: {
        Label("MQTT", systemImage: "antenna.radiowaves.left.and.right")
      }
    }
  }
}
