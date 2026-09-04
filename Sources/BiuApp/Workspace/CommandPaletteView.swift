import SwiftUI

enum CommandPaletteMode: Equatable {
  case commands
  case requests
}

struct CommandPaletteView: View {
  let requests: [URL]
  let mode: CommandPaletteMode
  let hasWorkspace: Bool
  let hasSelectedRequest: Bool
  let accent: Color
  let onDismiss: () -> Void
  let onCreateWorkspace: () -> Void
  let onOpenWorkspace: () -> Void
  let onCreateRequest: () -> Void
  let onSave: () -> Void
  let onSend: () -> Void
  let onOpenDeveloperTools: () -> Void
  let onOpenSQLiteDatabase: () -> Void
  let onSelectRequest: (URL) -> Void

  @State private var query = ""
  @FocusState private var isQueryFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(title).font(.title2.weight(.semibold))
        Spacer()
        Button("Cancel", action: onDismiss).keyboardShortcut(.escape)
      }
      TextField(queryPrompt, text: $query)
        .textFieldStyle(.roundedBorder)
        .focused($isQueryFocused)
      List {
        if mode == .commands, hasVisibleActions {
          Section("Actions") {
            if matchesAction(english: "New Workspace", chinese: "新建工作区") {
              command("New Workspace", action: onCreateWorkspace)
            }
            if matchesAction(english: "Open Workspace", chinese: "打开工作区") {
              command("Open Workspace", action: onOpenWorkspace)
            }
            if hasWorkspace, matchesAction(english: "New Request", chinese: "新建请求") {
              command("New Request", action: onCreateRequest)
            }
            if hasSelectedRequest,
              matchesAction(english: "Save current request", chinese: "保存当前请求")
            {
              command("Save current request", action: onSave)
            }
            if hasSelectedRequest,
              matchesAction(english: "Send current request", chinese: "发送当前请求")
            {
              command("Send current request", action: onSend)
            }
            if matchesAction(english: "Developer Tools", chinese: "开发工具箱") {
              command("Developer Tools", action: onOpenDeveloperTools)
            }
            if matchesAction(english: "Open SQLite database", chinese: "打开 SQLite 数据库") {
              command("Open SQLite database", action: onOpenSQLiteDatabase)
            }
          }
        }
        Section("Requests") {
          ForEach(filteredRequests, id: \.self) { request in
            Button {
              onSelectRequest(request)
              onDismiss()
            } label: {
              HStack {
                Image(systemName: "arrow.right.circle").foregroundStyle(accent)
                Text(request.deletingPathExtension().lastPathComponent)
                Spacer()
              }
            }
            .buttonStyle(.plain)
          }
        }
      }
      .listStyle(.sidebar)
    }
    .padding(20)
    .frame(minWidth: 520, minHeight: 480)
    .onAppear {
      query = ""
      isQueryFocused = true
    }
    .onChange(of: mode) { _, _ in
      query = ""
      isQueryFocused = true
    }
  }

  private var title: LocalizedStringKey {
    mode == .commands ? "Command palette" : "Quick-open requests"
  }

  private var queryPrompt: LocalizedStringKey {
    mode == .commands ? "Search commands and requests" : "Search requests"
  }

  private var normalizedQuery: String {
    query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  }

  private var hasVisibleActions: Bool {
    matchesAction(english: "New Workspace", chinese: "新建工作区")
      || matchesAction(english: "Open Workspace", chinese: "打开工作区")
      || (hasWorkspace && matchesAction(english: "New Request", chinese: "新建请求"))
      || (hasSelectedRequest
        && matchesAction(english: "Save current request", chinese: "保存当前请求"))
      || (hasSelectedRequest
        && matchesAction(english: "Send current request", chinese: "发送当前请求"))
      || matchesAction(english: "Developer Tools", chinese: "开发工具箱")
      || matchesAction(english: "Open SQLite database", chinese: "打开 SQLite 数据库")
  }

  private func matchesAction(english: String, chinese: String) -> Bool {
    guard !normalizedQuery.isEmpty else { return true }
    return english.localizedCaseInsensitiveContains(normalizedQuery)
      || chinese.localizedCaseInsensitiveContains(normalizedQuery)
  }

  private var filteredRequests: [URL] {
    let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { return requests }
    return requests.filter {
      $0.deletingPathExtension().lastPathComponent.localizedCaseInsensitiveContains(value)
    }
  }

  private func command(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
    Button(title) {
      onDismiss()
      action()
    }
  }
}
