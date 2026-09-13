import BiuCore
import SwiftUI

struct RequestCreationMenu<MenuLabel: View>: View {
  let onCreate: (RequestProtocol) -> Void
  private let label: () -> MenuLabel

  init(
    onCreate: @escaping (RequestProtocol) -> Void,
    @ViewBuilder label: @escaping () -> MenuLabel
  ) {
    self.onCreate = onCreate
    self.label = label
  }

  var body: some View {
    Menu {
      RequestCreationActions(onCreate: onCreate)
    } label: {
      label()
    }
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
