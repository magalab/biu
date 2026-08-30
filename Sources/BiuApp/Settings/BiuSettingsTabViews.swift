import BiuCore
import SwiftUI

struct BiuSettingsCopy {
  let isChinese: Bool

  func text(_ english: String, _ chinese: String) -> String {
    isChinese ? chinese : english
  }
}

struct BiuSettingsGeneralTab: View {
  @Binding var languageRaw: String
  @Binding var appearanceRaw: String
  @Binding var windowLaunchBehaviorRaw: String
  @Binding var confirmProductionRequests: Bool
  @Binding var captureFullResponseByDefault: Bool
  let copy: BiuSettingsCopy
  let onRestoreDefaults: () -> Void

  var body: some View {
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
              "Production confirmation applies to mutating HTTP requests and gRPC calls.",
              "生产环境确认适用于会修改数据的 HTTP 请求以及 gRPC 调用。"))
          Text(
            copy.text(
              "Captured responses are raw bytes and may include cookies, tokens, or other sensitive data.",
              "捕获的响应会以原始字节保存，可能包含 Cookie、Token 或其他敏感数据。"))
        }
      }

      Section {
        Button(copy.text("Restore Defaults", "恢复默认设置"), role: .destructive) {
          onRestoreDefaults()
        }
      }
    }
    .formStyle(.grouped)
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
}

struct BiuSettingsRequestTab: View {
  @Binding var requestTimeout: Double
  @Binding var maxResponseBytes: Int
  @Binding var defaultUserAgent: String
  let copy: BiuSettingsCopy

  private let responseSizeOptions = [
    1 * 1024 * 1024,
    5 * 1024 * 1024,
    10 * 1024 * 1024,
    50 * 1024 * 1024,
  ]

  var body: some View {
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

  private static func formatBytes(_ bytes: Int) -> String {
    if bytes >= 1024 * 1024 {
      return "\(bytes / (1024 * 1024)) MB"
    }
    return "\(bytes / 1024) KB"
  }
}

struct BiuSettingsWorkspaceTab: View {
  let workspacePath: String?
  let recentWorkspaceCount: Int
  let copy: BiuSettingsCopy
  let onClearRecentWorkspaces: () -> Void
  let onClearCookies: () -> Void

  var body: some View {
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
}

struct BiuSettingsAboutTab: View {
  let copy: BiuSettingsCopy

  var body: some View {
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
      Text(
        copy.text(
          "Built for focused, local-first API work on macOS.",
          "为 macOS 上专注、本地优先的 API 工作而生。")
      )
      .foregroundStyle(.secondary)
      .multilineTextAlignment(.center)
      .frame(maxWidth: 320)
      Spacer()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(.top, 18)
  }
}

struct BiuSettingsShortcutsTab: View {
  let copy: BiuSettingsCopy

  var body: some View {
    Form {
      Section {
        BiuSettingsShortcutRow(
          key: "⌘K",
          title: copy.text("Open command palette", "打开命令面板"))
        BiuSettingsShortcutRow(
          key: "⌘P",
          title: copy.text("Quick-open requests", "快速打开请求"))
        BiuSettingsShortcutRow(
          key: "⌘↩",
          title: copy.text("Send or stop current request", "发送或停止当前请求"))
        BiuSettingsShortcutRow(
          key: "⌘S",
          title: copy.text("Save current request", "保存当前请求"))
        BiuSettingsShortcutRow(
          key: "⌘F",
          title: copy.text("Find in response", "搜索响应"))
        BiuSettingsShortcutRow(
          key: "⌘⇧F",
          title: copy.text("Search commands and requests", "搜索命令和请求"))
        BiuSettingsShortcutRow(
          key: "Esc",
          title: copy.text("Close temporary UI or cancel an operation", "关闭临时界面或取消操作"))
        BiuSettingsShortcutRow(
          key: "⌘,",
          title: copy.text("Open settings", "打开设置"))
      } header: {
        Label(copy.text("Keyboard Shortcuts", "键盘快捷键"), systemImage: "command")
      } footer: {
        Text(
          copy.text(
            "Some shortcuts are available only when a request is selected. ⌘, is provided by macOS.",
            "部分快捷键仅在选中请求时可用；⌘, 由 macOS 提供。"))
      }
    }
    .formStyle(.grouped)
  }
}

private struct BiuSettingsShortcutRow: View {
  let key: String
  let title: String

  var body: some View {
    HStack {
      Text(key)
        .font(.system(.caption, design: .monospaced).weight(.semibold))
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(.quaternary)
        .clipShape(.rect(cornerRadius: 5))
      Text(title).foregroundStyle(.secondary)
      Spacer()
    }
    .accessibilityElement(children: .combine)
  }
}
