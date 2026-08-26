import SwiftUI

struct CommandPaletteView: View {
  let requests: [URL]
  let hasWorkspace: Bool
  let hasSelectedRequest: Bool
  let accent: Color
  let onDismiss: () -> Void
  let onCreateWorkspace: () -> Void
  let onOpenWorkspace: () -> Void
  let onCreateRequest: () -> Void
  let onSave: () -> Void
  let onSend: () -> Void
  let onSelectRequest: (URL) -> Void

  @State private var query = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Command palette").font(.title2.weight(.semibold))
        Spacer()
        Button("Cancel", action: onDismiss).keyboardShortcut(.escape)
      }
      TextField("Search commands and requests", text: $query).textFieldStyle(.roundedBorder)
      List {
        Section("Actions") {
          command("New Workspace", action: onCreateWorkspace)
          command("Open Workspace", action: onOpenWorkspace)
          if hasWorkspace { command("New Request", action: onCreateRequest) }
          if hasSelectedRequest {
            command("Save current request", action: onSave)
            command("Send current request", action: onSend)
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
                Text("⌘P").font(.caption).foregroundStyle(.secondary)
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
