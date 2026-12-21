import AppKit
import BiuCore
import SwiftUI

@main
struct BiuApplication: App {
  @NSApplicationDelegateAdaptor(BiuApplicationDelegate.self)
  private var appDelegate
  @State private var sqliteLabLaunchState = SQLiteLabLaunchState()
  @State private var developerToolsBridge = DeveloperToolsBridge()

  init() {
    ResponseStorage.cleanupStaleSpools()
  }

  var body: some Scene {
    Window("Biu", id: "main") {
      ContentView()
        .environment(\.sqliteLabLaunchState, sqliteLabLaunchState)
        .environment(\.developerToolsBridge, developerToolsBridge)
    }
    .defaultSize(
      width: BiuProductInfo.defaultWindowSize.width,
      height: BiuProductInfo.defaultWindowSize.height
    )
    .windowToolbarStyle(.unifiedCompact)

    Window("Developer Tools", id: "developer-tools") {
      DeveloperToolsWindowView()
        .environment(\.developerToolsBridge, developerToolsBridge)
    }
    .defaultSize(width: 1_080, height: 720)
    .windowToolbarStyle(.unifiedCompact)
    .windowResizability(.contentMinSize)
    .commandsRemoved()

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

private struct DeveloperToolsWindowView: View {
  @AppStorage("biu.language") private var languageRaw = BiuLanguagePreference.system.rawValue
  @AppStorage("biu.appearance") private var appearanceRaw = BiuAppearancePreference.system.rawValue
  @SwiftUI.Environment(\.developerToolsBridge) private var developerToolsBridge
  @SwiftUI.Environment(\.colorScheme) private var colorScheme

  private var locale: Locale {
    BiuAppEnvironment.locale(
      for: BiuLanguagePreference(rawValue: languageRaw) ?? .system)
  }

  private var preferredScheme: ColorScheme? {
    BiuAppEnvironment.colorScheme(
      for: BiuAppearancePreference(rawValue: appearanceRaw) ?? .system)
  }

  private var theme: BiuTheme {
    BiuTheme(colorScheme: preferredScheme ?? colorScheme)
  }

  var body: some View {
    ToolboxView { request in
      developerToolsBridge?.onImportRequest?(request)
    }
    .tint(theme.accent)
    .environment(\.locale, locale)
    .preferredColorScheme(preferredScheme)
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
