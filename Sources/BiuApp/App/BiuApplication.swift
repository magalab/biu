import BiuCore
import SwiftUI

@main
struct BiuApplication: App {
  var body: some Scene {
    WindowGroup("Biu") { ContentView() }
      .defaultSize(width: 1_420, height: 900)
      .windowToolbarStyle(.unifiedCompact)

    Settings {
      BiuSettingsSceneView()
    }
  }
}
