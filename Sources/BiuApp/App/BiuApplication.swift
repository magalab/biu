import BiuCore
import SwiftUI

@main
struct BiuApplication: App {
  init() {
    ResponseStorage.cleanupStaleSpools()
  }

  var body: some Scene {
    WindowGroup("Biu") { ContentView() }
      .defaultSize(
        width: BiuProductInfo.defaultWindowSize.width,
        height: BiuProductInfo.defaultWindowSize.height
      )
      .windowToolbarStyle(.unifiedCompact)

    Settings {
      BiuSettingsSceneView()
    }
  }
}
