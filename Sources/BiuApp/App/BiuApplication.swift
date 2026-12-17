import AppKit
import BiuCore
import SwiftUI

@main
struct BiuApplication: App {
  @NSApplicationDelegateAdaptor(BiuApplicationDelegate.self)
  private var appDelegate
  @State private var sqliteLabLaunchState = SQLiteLabLaunchState()

  init() {
    ResponseStorage.cleanupStaleSpools()
  }

  var body: some Scene {
    Window("Biu", id: "main") {
      ContentView()
        .environment(\.sqliteLabLaunchState, sqliteLabLaunchState)
    }
    .defaultSize(
      width: BiuProductInfo.defaultWindowSize.width,
      height: BiuProductInfo.defaultWindowSize.height
    )
    .windowToolbarStyle(.unifiedCompact)

    Window("SQLite Lab", id: "sqlite-lab") {
      SQLiteLabWindowView()
        .environment(\.sqliteLabLaunchState, sqliteLabLaunchState)
    }
    .defaultSize(width: 1_200, height: 780)
    .windowToolbarStyle(.unifiedCompact)
    .windowResizability(.contentMinSize)
    .commandsRemoved()

    Settings {
      BiuSettingsSceneView()
    }
  }
}

private struct SQLiteLabWindowView: View {
  @AppStorage("biu.language") private var languageRaw = BiuLanguagePreference.system.rawValue
  @AppStorage("biu.appearance") private var appearanceRaw = BiuAppearancePreference.system.rawValue

  private var locale: Locale {
    BiuAppEnvironment.locale(
      for: BiuLanguagePreference(rawValue: languageRaw) ?? .system)
  }

  private var colorScheme: ColorScheme? {
    BiuAppEnvironment.colorScheme(
      for: BiuAppearancePreference(rawValue: appearanceRaw) ?? .system)
  }

  var body: some View {
    SQLiteLabView()
      .environment(\.locale, locale)
      .preferredColorScheme(colorScheme)
  }
}

@MainActor
private final class BiuApplicationDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_: Notification) {
    NSApp.setActivationPolicy(.regular)
    NSApp.activate()
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if SQLiteWindowCloseCoordinator.shared.hasPendingTermination {
      sender.reply(toApplicationShouldTerminate: false)
      return .terminateLater
    }
    let terminationIsPending =
      SQLiteWindowCloseCoordinator.shared.requestApplicationTermination { allowed in
        sender.reply(toApplicationShouldTerminate: allowed)
      }
    if terminationIsPending {
      return .terminateLater
    }
    return .terminateNow
  }
}
