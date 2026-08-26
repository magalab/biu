import BiuCore
import SwiftUI

struct WebSocketSessionPanelView: View {
  let service: WebSocketSessionService
  let surface: Color
  let surfaceRaised: Color
  let accent: Color

  var body: some View {
    VStack(spacing: 0) {
      WebSocketSessionSummaryView(
        service: service, surface: surface, surfaceRaised: surfaceRaised)
      if let handshake = service.metadata.handshake {
        WebSocketHandshakeSectionView(
          handshake: handshake, surface: surface, accent: accent)
      }
      WebSocketSessionControlsView(service: service, surface: surface)
      Divider()
      WebSocketMessageListView(service: service, surfaceRaised: surfaceRaised, accent: accent)
      WebSocketMessageComposerView(
        service: service, surface: surface, surfaceRaised: surfaceRaised, accent: accent)
    }
    .background(surface)
  }
}
