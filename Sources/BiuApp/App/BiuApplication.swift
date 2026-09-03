import AppKit
import BiuCore
import SwiftUI

@main
struct BiuApplication: App {
  @NSApplicationDelegateAdaptor(BiuApplicationDelegate.self)
  private var appDelegate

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

@MainActor
private final class BiuApplicationDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_: Notification) {
    NSApp.setActivationPolicy(.regular)
    NSApp.activate()
  }
}
