import AppKit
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

enum BiuSettingsSection: String, CaseIterable, Identifiable, Hashable {
  case general
  case requests
  case workspace
  case shortcuts
  case about

  var id: String { rawValue }

  var systemImage: String {
    switch self {
    case .general: return "gearshape.fill"
    case .requests: return "arrow.up.right.circle.fill"
    case .workspace: return "folder.fill"
    case .shortcuts: return "command"
    case .about: return "info.circle.fill"
    }
  }

  var badgeColor: Color {
    switch self {
    case .general: return .blue
    case .requests: return .indigo
    case .workspace: return .orange
    case .shortcuts: return .purple
    case .about: return .gray
    }
  }

  func title(_ copy: BiuSettingsCopy) -> String {
    switch self {
    case .general: return copy.text("General", "通用")
    case .requests: return copy.text("Requests", "请求")
    case .workspace: return copy.text("Workspace", "工作区")
    case .shortcuts: return copy.text("Shortcuts", "快捷键")
    case .about: return copy.text("About", "关于")
    }
  }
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
  @State private var selectedSection: BiuSettingsSection? = .general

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

  private var activeSection: BiuSettingsSection {
    selectedSection ?? .general
  }

  var body: some View {
    HStack(spacing: 0) {
      List(BiuSettingsSection.allCases, selection: $selectedSection) { section in
        BiuSettingsSidebarRow(section: section, copy: copy)
          .tag(section)
      }
      .listStyle(.sidebar)
      .padding(.top, 28)
      .frame(width: 188)

      Divider()

      VStack(spacing: 0) {
        HStack {
          Text(activeSection.title(copy))
            .font(.headline)
          Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 8)

        detailView
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .frame(width: 720, height: 520)
    .ignoresSafeArea(.container, edges: .top)
    .background(SettingsWindowConfigurator())
  }

  @ViewBuilder
  private var detailView: some View {
    switch activeSection {
    case .general:
      BiuSettingsGeneralTab(
        languageRaw: $languageRaw,
        appearanceRaw: $appearanceRaw,
        windowLaunchBehaviorRaw: $windowLaunchBehaviorRaw,
        confirmProductionRequests: $confirmProductionRequests,
        captureFullResponseByDefault: $captureFullResponseByDefault,
        copy: copy,
        onRestoreDefaults: restoreDefaults
      )
    case .requests:
      BiuSettingsRequestTab(
        requestTimeout: $requestTimeout,
        maxResponseBytes: $maxResponseBytes,
        defaultUserAgent: $defaultUserAgent,
        copy: copy
      )
    case .workspace:
      BiuSettingsWorkspaceTab(
        workspacePath: workspacePath,
        recentWorkspaceCount: recentWorkspaceCount,
        copy: copy,
        onClearRecentWorkspaces: onClearRecentWorkspaces,
        onClearCookies: onClearCookies
      )
    case .shortcuts:
      BiuSettingsShortcutsTab(copy: copy)
    case .about:
      BiuSettingsAboutTab(copy: copy)
    }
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

private struct BiuSettingsSidebarRow: View {
  let section: BiuSettingsSection
  let copy: BiuSettingsCopy

  var body: some View {
    HStack(spacing: 10) {
      ZStack {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(section.badgeColor.gradient)
        Image(systemName: section.systemImage)
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(.white)
      }
      .frame(width: 22, height: 22)

      Text(section.title(copy))
        .font(.body)
    }
    .padding(.vertical, 2)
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
    BiuAppEnvironment.locale(
      for: BiuLanguagePreference(rawValue: languageRaw) ?? .system)
  }

  private var colorScheme: ColorScheme? {
    BiuAppEnvironment.colorScheme(
      for: BiuAppearancePreference(rawValue: appearanceRaw) ?? .system)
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

private struct SettingsWindowConfigurator: NSViewRepresentable {
  func makeNSView(context: Context) -> SettingsWindowConfiguringView {
    SettingsWindowConfiguringView()
  }

  func updateNSView(_ nsView: SettingsWindowConfiguringView, context: Context) {
    nsView.configureWindowIfNeeded()
  }
}

private final class SettingsWindowConfiguringView: NSView {
  private var configuredWindowNumber: Int?

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    configureWindowIfNeeded()
  }

  func configureWindowIfNeeded() {
    guard let window, configuredWindowNumber != window.windowNumber else { return }
    configuredWindowNumber = window.windowNumber
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.styleMask.insert(.fullSizeContentView)
  }
}
