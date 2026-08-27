import BiuCore
import SwiftUI

extension Notification.Name {
  static let biuClearSessionCookies = Notification.Name("biu.clearSessionCookies")
}

enum BiuLanguagePreference: String, CaseIterable, Identifiable {
  case system
  case english
  case chinese

  var id: String { rawValue }

  var localeIdentifier: String? {
    switch self {
    case .system: return nil
    case .english: return "en"
    case .chinese: return "zh-Hans"
    }
  }

  var titleKey: LocalizedStringKey {
    switch self {
    case .system: return "System"
    case .english: return "English"
    case .chinese: return "中文"
    }
  }
}

enum BiuAppearancePreference: String, CaseIterable, Identifiable {
  case system
  case light
  case dark

  var id: String { rawValue }

  var titleKey: LocalizedStringKey {
    switch self {
    case .system: return "System"
    case .light: return "Light"
    case .dark: return "Dark"
    }
  }
}

enum BiuWindowLaunchBehavior: String, CaseIterable, Identifiable {
  case maximized
  case remembered
  case defaultSize

  var id: String { rawValue }
}

struct BiuAppearanceToggle: View {
  @Binding var appearanceRaw: String
  @SwiftUI.Environment(\.colorScheme) private var colorScheme

  var body: some View {
    Button {
      appearanceRaw = (colorScheme == .dark ? BiuAppearancePreference.light : .dark).rawValue
    } label: {
      Image(systemName: colorScheme == .dark ? "sun.max.circle" : "moon.circle")
        .imageScale(.large)
        .accessibilityLabel("Toggle appearance")
    }
    .buttonStyle(.borderless)
    .help("Toggle appearance")
  }
}

struct BiuSettingsView: View {
  @Binding var languageRaw: String
  @Binding var appearanceRaw: String
  @Binding var windowLaunchBehaviorRaw: String
  @Binding var requestTimeout: Double
  @Binding var maxResponseBytes: Int
  @Binding var defaultUserAgent: String
  @Binding var confirmProductionRequests: Bool
  @Binding var captureFullResponseByDefault: Bool

  let workspacePath: String?
  let recentWorkspaceCount: Int
  let onClearRecentWorkspaces: () -> Void
  let onClearCookies: () -> Void

  @SwiftUI.Environment(\.locale) private var locale

  private var copy: BiuSettingsCopy {
    let preference = BiuLanguagePreference(rawValue: languageRaw) ?? .system
    let isChinese: Bool
    switch preference {
    case .chinese:
      isChinese = true
    case .english:
      isChinese = false
    case .system:
      isChinese = locale.identifier.lowercased().hasPrefix("zh")
    }
    return BiuSettingsCopy(isChinese: isChinese)
  }

  var body: some View {
    TabView {
      BiuSettingsGeneralTab(
        languageRaw: $languageRaw,
        appearanceRaw: $appearanceRaw,
        windowLaunchBehaviorRaw: $windowLaunchBehaviorRaw,
        confirmProductionRequests: $confirmProductionRequests,
        captureFullResponseByDefault: $captureFullResponseByDefault,
        copy: copy,
        onRestoreDefaults: restoreDefaults
      )
      .tabItem { Label(copy.text("General", "通用"), systemImage: "gearshape") }
      BiuSettingsRequestTab(
        requestTimeout: $requestTimeout,
        maxResponseBytes: $maxResponseBytes,
        defaultUserAgent: $defaultUserAgent,
        copy: copy
      )
      .tabItem { Label(copy.text("Requests", "请求"), systemImage: "arrow.up.right.circle") }
      BiuSettingsWorkspaceTab(
        workspacePath: workspacePath,
        recentWorkspaceCount: recentWorkspaceCount,
        copy: copy,
        onClearRecentWorkspaces: onClearRecentWorkspaces,
        onClearCookies: onClearCookies
      )
      .tabItem { Label(copy.text("Workspace", "工作区"), systemImage: "folder") }
      BiuSettingsShortcutsTab(copy: copy)
        .tabItem { Label(copy.text("Shortcuts", "快捷键"), systemImage: "command") }
      BiuSettingsAboutTab(copy: copy)
        .tabItem { Label(copy.text("About", "关于"), systemImage: "info.circle") }
    }
    .padding(20)
    .frame(width: 650, height: 510)
    .navigationTitle(copy.text("Settings", "设置"))
  }

  private func restoreDefaults() {
    languageRaw = BiuLanguagePreference.system.rawValue
    appearanceRaw = BiuAppearancePreference.system.rawValue
    windowLaunchBehaviorRaw = BiuWindowLaunchBehavior.maximized.rawValue
    requestTimeout = 30
    maxResponseBytes = 10 * 1024 * 1024
    defaultUserAgent = BiuProductInfo.defaultUserAgent
    confirmProductionRequests = true
    captureFullResponseByDefault = false
  }
}

struct BiuSettingsSceneView: View {
  @AppStorage("biu.language") private var languageRaw = BiuLanguagePreference.system.rawValue
  @AppStorage("biu.appearance") private var appearanceRaw = BiuAppearancePreference.system.rawValue
  @AppStorage("biu.window.launchBehavior")
  private var windowLaunchBehaviorRaw = BiuWindowLaunchBehavior.maximized.rawValue
  @AppStorage("biu.request.timeout") private var requestTimeout = 30.0
  @AppStorage("biu.request.maxResponseBytes") private var maxResponseBytes = 10 * 1024 * 1024
  @AppStorage("biu.request.defaultUserAgent")
  private var defaultUserAgent = BiuProductInfo.defaultUserAgent
  @AppStorage("biu.request.confirmProduction") private var confirmProductionRequests = true
  @AppStorage("biu.request.captureFullResponseByDefault")
  private var captureFullResponseByDefault = false
  @AppStorage("biu.currentWorkspacePath") private var currentWorkspacePath = ""
  @State private var recentWorkspaceCount = 0

  private var locale: Locale {
    switch BiuLanguagePreference(rawValue: languageRaw) ?? .system {
    case .system: return .current
    case .english: return Locale(identifier: "en")
    case .chinese: return Locale(identifier: "zh-Hans")
    }
  }

  private var colorScheme: ColorScheme? {
    switch BiuAppearancePreference(rawValue: appearanceRaw) ?? .system {
    case .system: return nil
    case .light: return .light
    case .dark: return .dark
    }
  }

  var body: some View {
    BiuSettingsView(
      languageRaw: $languageRaw,
      appearanceRaw: $appearanceRaw,
      windowLaunchBehaviorRaw: $windowLaunchBehaviorRaw,
      requestTimeout: $requestTimeout,
      maxResponseBytes: $maxResponseBytes,
      defaultUserAgent: $defaultUserAgent,
      confirmProductionRequests: $confirmProductionRequests,
      captureFullResponseByDefault: $captureFullResponseByDefault,
      workspacePath: currentWorkspacePath.isEmpty ? nil : currentWorkspacePath,
      recentWorkspaceCount: recentWorkspaceCount,
      onClearRecentWorkspaces: clearRecentWorkspaces,
      onClearCookies: {
        NotificationCenter.default.post(name: .biuClearSessionCookies, object: nil)
      }
    )
    .environment(\SwiftUI.EnvironmentValues.locale, locale)
    .preferredColorScheme(colorScheme)
    .onAppear(perform: refreshRecentWorkspaceCount)
  }

  private func refreshRecentWorkspaceCount() {
    recentWorkspaceCount = RecentWorkspaceStore().load().count
  }

  private func clearRecentWorkspaces() {
    let store = RecentWorkspaceStore()
    for recent in store.load() {
      try? store.remove(recent)
    }
    refreshRecentWorkspaceCount()
  }
}
