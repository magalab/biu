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

private struct BiuSettingsCopy {
  let isChinese: Bool

  func text(_ english: String, _ chinese: String) -> String {
    isChinese ? chinese : english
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

  private let responseSizeOptions = [
    1 * 1024 * 1024,
    5 * 1024 * 1024,
    10 * 1024 * 1024,
    50 * 1024 * 1024,
  ]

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
      generalTab
        .tabItem { Label(copy.text("General", "通用"), systemImage: "gearshape") }
      requestTab
        .tabItem { Label(copy.text("Requests", "请求"), systemImage: "arrow.up.right.circle") }
      workspaceTab
        .tabItem { Label(copy.text("Workspace", "工作区"), systemImage: "folder") }
      aboutTab
        .tabItem { Label(copy.text("About", "关于"), systemImage: "info.circle") }
    }
    .padding(20)
    .frame(width: 650, height: 510)
    .navigationTitle(copy.text("Settings", "设置"))
  }

  private var generalTab: some View {
    Form {
      Section {
        Picker(copy.text("Language", "语言"), selection: $languageRaw) {
          ForEach(BiuLanguagePreference.allCases) { language in
            Text(languageTitle(language)).tag(language.rawValue)
          }
        }
        Picker(copy.text("Appearance", "外观"), selection: $appearanceRaw) {
          ForEach(BiuAppearancePreference.allCases) { appearance in
            Text(appearanceTitle(appearance)).tag(appearance.rawValue)
          }
        }
        Picker(copy.text("Launch window", "启动窗口"), selection: $windowLaunchBehaviorRaw) {
          ForEach(BiuWindowLaunchBehavior.allCases) { behavior in
            Text(windowLaunchBehaviorTitle(behavior)).tag(behavior.rawValue)
          }
        }
      } header: {
        Label(copy.text("Interface", "界面"), systemImage: "paintbrush")
      } footer: {
        Text(
          copy.text(
            "Choose whether Biu opens maximized, remembers the last state, or uses its default size.",
            "选择 Biu 启动时最大化、记住上次状态，或使用默认窗口尺寸。"))
      }

      Section {
        Toggle(
          copy.text("Confirm mutating requests in Production", "向生产环境发送变更请求前确认"),
          isOn: $confirmProductionRequests)
        Toggle(
          copy.text("Capture complete responses by default", "默认捕获完整响应"),
          isOn: $captureFullResponseByDefault)
      } header: {
        Label(copy.text("Safety", "安全性"), systemImage: "checkmark.shield")
      } footer: {
        VStack(alignment: .leading, spacing: 4) {
          Text(
            copy.text(
              "Production confirmation only applies to mutating HTTP methods.",
              "生产环境确认仅适用于会修改数据的 HTTP 方法。"))
          Text(
            copy.text(
              "Captured responses are raw bytes and may include cookies, tokens, or other sensitive data.",
              "捕获的响应会以原始字节保存，可能包含 Cookie、Token 或其他敏感数据。"))
        }
      }

      Section {
        Button(copy.text("Restore Defaults", "恢复默认设置"), role: .destructive) {
          restoreDefaults()
        }
      }
    }
    .formStyle(.grouped)
  }

  private var requestTab: some View {
    Form {
      Section {
        HStack {
          Text(copy.text("Request timeout", "请求超时"))
          Spacer()
          Stepper(
            value: $requestTimeout,
            in: 5...300,
            step: 5
          ) {
            Text(copy.text("\(Int(requestTimeout)) seconds", "\(Int(requestTimeout)) 秒"))
              .monospacedDigit()
              .frame(minWidth: 100, alignment: .trailing)
          }
        }
        TextField(copy.text("Default User-Agent", "默认 User-Agent"), text: $defaultUserAgent)
          .textFieldStyle(.roundedBorder)
      } header: {
        Label(copy.text("Transport", "网络传输"), systemImage: "antenna.radiowaves.left.and.right")
      } footer: {
        Text(
          copy.text(
            "The timeout and User-Agent are used for newly loaded requests.",
            "超时和 User-Agent 会用于之后加载的请求。"))
      }

      Section {
        Picker(copy.text("Maximum response size", "最大响应大小"), selection: $maxResponseBytes) {
          ForEach(responseSizeOptions, id: \.self) { size in
            Text(Self.formatBytes(size)).tag(size)
          }
        }
      } header: {
        Label(copy.text("Response limits", "响应限制"), systemImage: "arrow.down.doc")
      } footer: {
        Text(
          copy.text(
            "Larger responses can use more memory. Full capture stores the complete stream temporarily.",
            "更大的响应会占用更多内存；完整捕获会暂时保存完整响应流。"))
      }
    }
    .formStyle(.grouped)
  }

  private var workspaceTab: some View {
    Form {
      Section {
        LabeledContent(copy.text("Current workspace", "当前工作区")) {
          Text(workspacePath ?? copy.text("None", "无"))
            .foregroundStyle(workspacePath == nil ? .secondary : .primary)
            .lineLimit(2)
            .truncationMode(.middle)
            .textSelection(.enabled)
        }
        LabeledContent(copy.text("Recent workspaces", "最近工作区")) {
          Text("\(recentWorkspaceCount)").monospacedDigit()
        }
      } header: {
        Label(copy.text("Workspace status", "工作区状态"), systemImage: "folder.badge.gearshape")
      }

      Section {
        Button(
          copy.text("Clear Recent Workspaces", "清除最近工作区"),
          role: .destructive,
          action: onClearRecentWorkspaces
        )
        .disabled(recentWorkspaceCount == 0)
        Button(
          copy.text("Clear Session Cookies", "清除会话 Cookie"),
          role: .destructive,
          action: onClearCookies)
      } header: {
        Label(copy.text("Maintenance", "维护"), systemImage: "trash")
      } footer: {
        Text(
          copy.text(
            "These actions do not delete workspace files. Cookies are kept only for the current app session.",
            "这些操作不会删除工作区文件。Cookie 只保存在当前应用会话中。"))
      }
    }
    .formStyle(.grouped)
  }

  private var aboutTab: some View {
    VStack(spacing: 14) {
      Image(systemName: "paperplane.circle.fill")
        .font(.system(size: 54))
        .foregroundStyle(.purple)
      Text("Biu")
        .font(.title.weight(.bold))
      Text(copy.text("Native, local-first REST client", "原生、优先本地存储的 REST 客户端"))
        .foregroundStyle(.secondary)
      Text("Version \(BiuProductInfo.version)")
        .font(.caption)
        .foregroundStyle(.tertiary)
      Divider().frame(maxWidth: 320)
      VStack(alignment: .leading, spacing: 8) {
        shortcut("⌘K", copy.text("Open command palette", "打开命令面板"))
        shortcut("⌘↩", copy.text("Send current request", "发送当前请求"))
        shortcut("⌘F", copy.text("Search response", "搜索响应"))
        shortcut("⌘,", copy.text("Open settings", "打开设置"))
      }
      .frame(maxWidth: 320, alignment: .leading)
      Spacer()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(.top, 18)
  }

  private func shortcut(_ key: String, _ title: String) -> some View {
    HStack {
      Text(key)
        .font(.system(.caption, design: .monospaced).weight(.semibold))
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(.quaternary)
        .clipShape(.rect(cornerRadius: 5))
      Text(title).foregroundStyle(.secondary)
    }
  }

  private func languageTitle(_ language: BiuLanguagePreference) -> String {
    switch language {
    case .system: return copy.text("System", "跟随系统")
    case .english: return "English"
    case .chinese: return "中文"
    }
  }

  private func appearanceTitle(_ appearance: BiuAppearancePreference) -> String {
    switch appearance {
    case .system: return copy.text("System", "跟随系统")
    case .light: return copy.text("Light", "浅色")
    case .dark: return copy.text("Dark", "深色")
    }
  }

  private func windowLaunchBehaviorTitle(_ behavior: BiuWindowLaunchBehavior) -> String {
    switch behavior {
    case .maximized: return copy.text("Maximized", "最大化")
    case .remembered: return copy.text("Remember last state", "记住上次状态")
    case .defaultSize: return copy.text("Default size", "默认尺寸")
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

  private static func formatBytes(_ bytes: Int) -> String {
    if bytes >= 1024 * 1024 {
      return "\(bytes / (1024 * 1024)) MB"
    }
    return "\(bytes / 1024) KB"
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
