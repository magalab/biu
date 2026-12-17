import AppKit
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

  @State private var isRestoreConfirmationPresented = false

  var body: some View {
    Form {
      Section(copy.text("Appearance", "外观")) {
        HStack(spacing: 12) {
          ForEach(BiuAppearancePreference.allCases) { appearance in
            BiuAppearanceOptionCard(
              appearance: appearance,
              title: appearanceTitle(appearance),
              isSelected: appearanceRaw == appearance.rawValue
            ) {
              appearanceRaw = appearance.rawValue
            }
          }
        }
        .padding(.vertical, 4)
      }

      Section {
        Picker(copy.text("Language", "语言"), selection: $languageRaw) {
          ForEach(BiuLanguagePreference.allCases) { language in
            Text(languageTitle(language)).tag(language.rawValue)
          }
        }
        Picker(copy.text("Launch window", "启动窗口"), selection: $windowLaunchBehaviorRaw) {
          ForEach(BiuWindowLaunchBehavior.allCases) { behavior in
            Text(windowLaunchBehaviorTitle(behavior)).tag(behavior.rawValue)
          }
        }
      } header: {
        Text(copy.text("Interface", "界面"))
      } footer: {
        Text(
          copy.text(
            "Choose whether Biu opens maximized, remembers the last state, or uses its default size.",
            "选择 Biu 启动时最大化、记住上次状态，或使用默认窗口尺寸。"))
      }

      Section(copy.text("Safety", "安全性")) {
        Toggle(isOn: $confirmProductionRequests) {
          VStack(alignment: .leading, spacing: 2) {
            Text(copy.text("Confirm mutating requests in Production", "向生产环境发送变更请求前确认"))
            Text(
              copy.text(
                "Applies to mutating HTTP/GraphQL requests, gRPC calls, and MQTT publishes.",
                "适用于修改数据的 HTTP/GraphQL 请求、gRPC 调用以及 MQTT 发布。")
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }
        }
        Toggle(isOn: $captureFullResponseByDefault) {
          VStack(alignment: .leading, spacing: 2) {
            Text(copy.text("Capture complete responses by default", "默认捕获完整响应"))
            Text(
              copy.text(
                "Stores raw response bytes locally, which may include cookies or tokens.",
                "以原始字节保存在本地，可能包含 Cookie、Token 或其他敏感数据。")
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }
        }
      }

      Section {
        LabeledContent {
          Button(copy.text("Restore Defaults…", "恢复默认…"), role: .destructive) {
            isRestoreConfirmationPresented = true
          }
        } label: {
          VStack(alignment: .leading, spacing: 2) {
            Text(copy.text("Reset Settings", "重置设置"))
            Text(
              copy.text(
                "Restore language, appearance, request limits, and safety options.",
                "将语言、外观、请求限制和安全性恢复为默认值。")
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }
        }
      }
    }
    .formStyle(.grouped)
    .confirmationDialog(
      copy.text("Restore default settings?", "恢复默认设置？"),
      isPresented: $isRestoreConfirmationPresented,
      titleVisibility: .visible
    ) {
      Button(copy.text("Restore Defaults", "恢复默认设置"), role: .destructive) {
        onRestoreDefaults()
      }
      Button(copy.text("Cancel", "取消"), role: .cancel) {}
    } message: {
      Text(
        copy.text(
          "Your workspace files and Keychain secrets will not be affected.",
          "你的工作区文件和钥匙串密钥不会受到影响。"))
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
}

private struct BiuAppearanceOptionCard: View {
  let appearance: BiuAppearancePreference
  let title: String
  let isSelected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(spacing: 8) {
        preview
          .frame(maxWidth: .infinity)
          .frame(height: 62)
          .clipShape(.rect(cornerRadius: 8, style: .continuous))
          .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .stroke(
                isSelected ? Color.accentColor : Color.primary.opacity(0.14),
                lineWidth: isSelected ? 2 : 1)
          }
          .shadow(color: .black.opacity(isSelected ? 0.10 : 0.04), radius: 3, y: 1)

        Text(title)
          .font(.callout.weight(isSelected ? .semibold : .regular))
          .foregroundStyle(isSelected ? .primary : .secondary)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .frame(maxWidth: .infinity)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  @ViewBuilder
  private var preview: some View {
    switch appearance {
    case .light:
      miniWindow(isDark: false)
    case .dark:
      miniWindow(isDark: true)
    case .system:
      GeometryReader { proxy in
        ZStack(alignment: .leading) {
          miniWindow(isDark: true)
          miniWindow(isDark: false)
            .frame(width: proxy.size.width / 2, alignment: .leading)
            .clipped()
        }
      }
    }
  }

  private func miniWindow(isDark: Bool) -> some View {
    let chrome = isDark ? Color(white: 0.18) : Color(white: 0.93)
    let sidebar = isDark ? Color(white: 0.14) : Color(white: 0.96)
    let canvas = isDark ? Color(white: 0.11) : Color.white
    let bar = isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.10)
    let barStrong = isDark ? Color.accentColor.opacity(0.85) : Color.accentColor.opacity(0.75)

    return VStack(spacing: 0) {
      HStack(spacing: 3) {
        Circle().fill(Color.red.opacity(0.8)).frame(width: 5, height: 5)
        Circle().fill(Color.yellow.opacity(0.8)).frame(width: 5, height: 5)
        Circle().fill(Color.green.opacity(0.8)).frame(width: 5, height: 5)
        Spacer()
      }
      .padding(.horizontal, 7)
      .frame(height: 14)
      .background(chrome)

      HStack(spacing: 0) {
        VStack(alignment: .leading, spacing: 4) {
          RoundedRectangle(cornerRadius: 1.5).fill(barStrong).frame(width: 18, height: 4)
          RoundedRectangle(cornerRadius: 1.5).fill(bar).frame(width: 14, height: 3)
          RoundedRectangle(cornerRadius: 1.5).fill(bar).frame(width: 16, height: 3)
          Spacer()
        }
        .padding(6)
        .frame(width: 34)
        .background(sidebar)

        VStack(alignment: .leading, spacing: 5) {
          RoundedRectangle(cornerRadius: 2).fill(bar).frame(height: 6)
          RoundedRectangle(cornerRadius: 2).fill(bar.opacity(0.65)).frame(width: 44, height: 4)
          RoundedRectangle(cornerRadius: 2).fill(bar.opacity(0.5)).frame(width: 32, height: 4)
          Spacer()
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(canvas)
      }
    }
  }
}

struct BiuSettingsRequestTab: View {
  @Binding var requestTimeout: Double
  @Binding var maxResponseBytes: Int
  @Binding var defaultUserAgent: String
  let copy: BiuSettingsCopy

  private let timeoutPresets: [Double] = [15, 30, 60, 120]
  private let responseSizeOptions = [
    1 * 1024 * 1024,
    5 * 1024 * 1024,
    10 * 1024 * 1024,
    50 * 1024 * 1024,
  ]

  var body: some View {
    Form {
      Section {
        LabeledContent(copy.text("Request timeout", "请求超时")) {
          HStack(spacing: 8) {
            HStack(spacing: 4) {
              ForEach(timeoutPresets, id: \.self) { preset in
                let isSelected = Int(requestTimeout) == Int(preset)
                Button("\(Int(preset))s") {
                  requestTimeout = preset
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(isSelected ? .accentColor : .secondary)
              }
            }
            Stepper(value: $requestTimeout, in: 5...300, step: 5) {
              Text(copy.text("\(Int(requestTimeout))s", "\(Int(requestTimeout)) 秒"))
                .monospacedDigit()
                .frame(minWidth: 48, alignment: .trailing)
            }
          }
        }

        LabeledContent(copy.text("Default User-Agent", "默认 User-Agent")) {
          HStack(spacing: 6) {
            TextField(
              copy.text("Default User-Agent", "默认 User-Agent"),
              text: $defaultUserAgent
            )
            .labelsHidden()
            .multilineTextAlignment(.trailing)

            if defaultUserAgent != BiuProductInfo.defaultUserAgent {
              Button {
                defaultUserAgent = BiuProductInfo.defaultUserAgent
              } label: {
                Image(systemName: "arrow.counterclockwise")
              }
              .buttonStyle(.borderless)
              .help(copy.text("Reset to default User-Agent", "重置为默认 User-Agent"))
              .accessibilityLabel(copy.text("Reset to default User-Agent", "重置为默认 User-Agent"))
            }
          }
        }
      } header: {
        Text(copy.text("Network", "网络传输"))
      } footer: {
        Text(
          copy.text(
            "Timeout and User-Agent apply to newly executed requests unless overridden by request headers.",
            "超时和 User-Agent 会应用于之后发送的请求（请求头中显式设置时优先）。"))
      }

      Section {
        Picker(copy.text("Maximum response size", "最大响应大小"), selection: $maxResponseBytes) {
          ForEach(responseSizeOptions, id: \.self) { size in
            Text(Self.formatBytes(size)).tag(size)
          }
        }
        .pickerStyle(.segmented)
      } header: {
        Text(copy.text("Response Limits", "响应限制"))
      } footer: {
        Text(
          copy.text(
            "Larger responses use more memory. Full capture spools the complete response stream to disk temporarily.",
            "更大的响应会占用更多内存；完整捕获会暂时将完整响应流写入本地临时文件。"))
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

  @State private var copiedWorkspacePath = false
  @State private var clearedCookiesFeedback = false

  var body: some View {
    Form {
      Section(copy.text("Workspace Status", "工作区状态")) {
        LabeledContent(copy.text("Current workspace", "当前工作区")) {
          HStack(spacing: 8) {
            Text(workspacePath ?? copy.text("None", "无"))
              .foregroundStyle(workspacePath == nil ? .secondary : .primary)
              .lineLimit(1)
              .truncationMode(.middle)
              .textSelection(.enabled)

            if let workspacePath {
              Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(workspacePath, forType: .string)
                copiedWorkspacePath = true
                Task { @MainActor in
                  try? await Task.sleep(for: .seconds(1.5))
                  copiedWorkspacePath = false
                }
              } label: {
                Image(systemName: copiedWorkspacePath ? "checkmark" : "doc.on.doc")
                  .foregroundStyle(copiedWorkspacePath ? .green : .secondary)
              }
              .buttonStyle(.borderless)
              .help(copy.text("Copy workspace path", "复制工作区路径"))
              .accessibilityLabel(copy.text("Copy workspace path", "复制工作区路径"))

              Button {
                NSWorkspace.shared.activateFileViewerSelecting([
                  URL(fileURLWithPath: workspacePath)
                ])
              } label: {
                Image(systemName: "folder")
                  .foregroundStyle(.secondary)
              }
              .buttonStyle(.borderless)
              .help(copy.text("Reveal in Finder", "在 Finder 中显示"))
              .accessibilityLabel(copy.text("Reveal in Finder", "在 Finder 中显示"))
            }
          }
        }

        LabeledContent(copy.text("Recent workspaces", "最近工作区")) {
          Text("\(recentWorkspaceCount)")
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
      }

      Section {
        LabeledContent {
          Button(
            copy.text("Clear", "清除"),
            role: .destructive,
            action: onClearRecentWorkspaces
          )
          .disabled(recentWorkspaceCount == 0)
        } label: {
          VStack(alignment: .leading, spacing: 2) {
            Text(copy.text("Recent Workspaces List", "最近工作区记录"))
            Text(
              copy.text(
                "Removes entries from the welcome screen without deleting files on disk.",
                "仅清空欢迎页的快捷记录，不会删除磁盘上的工作区文件。")
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }
        }

        LabeledContent {
          Button(role: .destructive) {
            onClearCookies()
            clearedCookiesFeedback = true
            Task { @MainActor in
              try? await Task.sleep(for: .seconds(1.5))
              clearedCookiesFeedback = false
            }
          } label: {
            Text(clearedCookiesFeedback ? copy.text("Cleared", "已清除") : copy.text("Clear", "清除"))
          }
        } label: {
          VStack(alignment: .leading, spacing: 2) {
            Text(copy.text("Session Cookies", "会话 Cookie"))
            Text(
              copy.text(
                "Clears in-memory cookies collected during the current app session.",
                "清空当前应用会话期间暂存在内存中的 Cookie。")
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }
        }
      } header: {
        Text(copy.text("Maintenance", "维护"))
      }
    }
    .formStyle(.grouped)
  }
}

struct BiuSettingsShortcutsTab: View {
  let copy: BiuSettingsCopy

  var body: some View {
    Form {
      Section(copy.text("Navigation & Search", "导航与搜索")) {
        BiuSettingsShortcutRow(
          title: copy.text("Open command palette", "打开命令面板"),
          keys: ["⌘", "K"])
        BiuSettingsShortcutRow(
          title: copy.text("Quick-open requests", "快速打开请求"),
          keys: ["⌘", "P"])
        BiuSettingsShortcutRow(
          title: copy.text("Search commands and requests", "搜索命令和请求"),
          keys: ["⌘", "⇧", "F"])
        BiuSettingsShortcutRow(
          title: copy.text("Find in response", "在响应中查找"),
          keys: ["⌘", "F"])
        BiuSettingsShortcutRow(
          title: copy.text("Focus URL bar", "聚焦地址栏"),
          keys: ["⌘", "L"])
        BiuSettingsShortcutRow(
          title: copy.text("Toggle sidebar", "收起或展开侧栏"),
          keys: ["⌘", "B"])
      }

      Section(copy.text("Request Actions", "请求操作")) {
        BiuSettingsShortcutRow(
          title: copy.text("New request", "新建请求"),
          keys: ["⌘", "N"])
        BiuSettingsShortcutRow(
          title: copy.text("Send or stop current request", "发送或停止当前请求"),
          keys: ["⌘", "↩"])
        BiuSettingsShortcutRow(
          title: copy.text("Save current request", "保存当前请求"),
          keys: ["⌘", "S"])
        BiuSettingsShortcutRow(
          title: copy.text("Copy as cURL", "复制为 cURL"),
          keys: ["⌘", "⇧", "C"])
      }

      Section(copy.text("General", "通用")) {
        BiuSettingsShortcutRow(
          title: copy.text("Close temporary UI or cancel operation", "关闭临时界面或取消操作"),
          keys: ["Esc"])
        BiuSettingsShortcutRow(
          title: copy.text("Open settings", "打开设置"),
          keys: ["⌘", ","])
      }
    }
    .formStyle(.grouped)
  }
}

private struct BiuSettingsShortcutRow: View {
  let title: String
  let keys: [String]

  var body: some View {
    LabeledContent(title) {
      HStack(spacing: 4) {
        ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
          Text(key)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(.primary)
            .frame(minWidth: key.count == 1 ? 22 : 30, minHeight: 21)
            .padding(.horizontal, key.count == 1 ? 0 : 5)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(.rect(cornerRadius: 5, style: .continuous))
            .overlay {
              RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(Color.primary.opacity(0.16), lineWidth: 0.75)
            }
            .shadow(color: .black.opacity(0.06), radius: 0.5, y: 1)
        }
      }
    }
    .accessibilityElement(children: .combine)
  }
}

struct BiuSettingsAboutTab: View {
  let copy: BiuSettingsCopy

  @State private var copiedVersion = false

  private let capabilities = [
    "HTTP", "GraphQL", "gRPC", "WebSocket", "SSE", "MQTT", "SQLite Lab",
  ]

  var body: some View {
    ScrollView {
      VStack(spacing: 16) {
        appIconImage
          .resizable()
          .scaledToFit()
          .frame(width: 84, height: 84)
          .shadow(color: .black.opacity(0.14), radius: 8, y: 4)

        VStack(spacing: 6) {
          Text("Biu")
            .font(.system(size: 26, weight: .bold, design: .rounded))

          Text(
            copy.text(
              "Native, local-first API client for macOS",
              "原生、本地优先的 macOS API 客户端")
          )
          .foregroundStyle(.secondary)

          Button {
            let info =
              "Biu \(BiuProductInfo.version) (macOS \(ProcessInfo.processInfo.operatingSystemVersionString))"
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(info, forType: .string)
            copiedVersion = true
            Task { @MainActor in
              try? await Task.sleep(for: .seconds(1.5))
              copiedVersion = false
            }
          } label: {
            HStack(spacing: 5) {
              Text(
                copiedVersion
                  ? copy.text("Version copied", "已复制版本信息")
                  : copy.text("Version \(BiuProductInfo.version)", "版本 \(BiuProductInfo.version)")
              )
              .monospacedDigit()
              Image(systemName: copiedVersion ? "checkmark" : "doc.on.doc")
                .font(.caption2)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(copiedVersion ? .green : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(.quaternary.opacity(0.7), in: Capsule())
          }
          .buttonStyle(.plain)
          .help(copy.text("Copy version info", "复制版本信息"))
          .padding(.top, 2)
        }

        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 76), spacing: 6)],
          spacing: 6
        ) {
          ForEach(capabilities, id: \.self) { item in
            Text(item)
              .font(.caption.weight(.medium))
              .foregroundStyle(.secondary)
              .frame(maxWidth: .infinity)
              .padding(.vertical, 4)
              .padding(.horizontal, 8)
              .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
              .overlay {
                Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
              }
          }
        }
        .frame(maxWidth: 340)
        .padding(.top, 4)

        Divider()
          .frame(maxWidth: 320)
          .padding(.vertical, 4)

        Text(
          copy.text(
            "Built for focused, Git-friendly, local-first API workflows on macOS.",
            "为 macOS 上专注、Git 友好、本地优先的 API 工作流而生。")
        )
        .font(.callout)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 340)

        HStack(spacing: 12) {
          if let repoURL = URL(string: "https://github.com/magalab/biu") {
            Link(destination: repoURL) {
              Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
          }
          if let issuesURL = URL(string: "https://github.com/magalab/biu/issues") {
            Link(destination: issuesURL) {
              Label(copy.text("Report Issue", "反馈问题"), systemImage: "exclamationmark.bubble")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
          }
        }
        .padding(.top, 2)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 32)
      .padding(.horizontal, 24)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var appIconImage: Image {
    if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
      let logo = NSImage(contentsOf: url)
    {
      return Image(nsImage: logo)
    }
    if let logo = NSApp.applicationIconImage {
      return Image(nsImage: logo)
    }
    return Image(systemName: "paperplane.circle.fill")
  }
}
