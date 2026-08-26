import AppKit
import BiuCore
import SwiftUI

struct WelcomeView: View {
  let background: Color
  let onOpenWorkspace: () -> Void
  let onCreateWorkspace: () -> Void

  var body: some View {
    VStack(spacing: 18) {
      logoImage
        .resizable()
        .scaledToFit()
        .frame(width: 116, height: 116)
        .accessibilityLabel("Biu logo")
        .padding(.bottom, 4)
      Text("Welcome to Biu")
        .font(.system(size: 30, weight: .bold, design: .rounded))
      Text("A native, local-first REST client for your Git-tracked workspaces.")
        .foregroundStyle(.secondary)
      HStack(spacing: 10) {
        Button("Open Workspace", action: onOpenWorkspace).buttonStyle(.borderedProminent)
        Button("New Workspace", action: onCreateWorkspace).buttonStyle(.bordered)
      }
      Text("Open or create a workspace to start sending requests")
        .font(.caption)
        .foregroundStyle(.tertiary)
        .padding(.top, 8)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(background)
  }

  private var logoImage: Image {
    if let url = Bundle.module.url(forResource: "AppIcon", withExtension: "icns"),
      let logo = NSImage(contentsOf: url)
    {
      return Image(nsImage: logo)
    }
    if let logo = NSApp.applicationIconImage { return Image(nsImage: logo) }
    return Image(systemName: "paperplane.fill")
  }
}

struct WorkspaceEmptyView: View {
  let background: Color
  let accent: Color
  let onCreateRequest: (RequestProtocol) -> Void

  var body: some View {
    VStack(spacing: 16) {
      Image(systemName: "folder.badge.plus")
        .font(.system(size: 52, weight: .medium))
        .foregroundStyle(accent)
      Text("Workspace is ready").font(.title2.weight(.semibold))
      Text("Create your first request to start building this workspace.")
        .foregroundStyle(.secondary)
      RequestCreationMenu(onCreate: onCreateRequest) {
        Label("New Request", systemImage: "plus")
      }
      .buttonStyle(.borderedProminent)
      .tint(accent)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(background)
  }
}

struct WorkspaceOverviewView: View {
  let workspaceName: String
  let workspacePath: String
  let requestCount: Int
  let collectionCount: Int
  let environmentName: String
  let recentRequests: [URL]
  let requestNames: [URL: String]
  let requestMethods: [URL: HTTPMethod]
  let requestProtocols: [URL: RequestProtocol]
  let background: Color
  let accent: Color
  let onCreateRequest: (RequestProtocol) -> Void
  let onSelectRequest: (URL) -> Void

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        HStack(spacing: 14) {
          Image(systemName: "folder.fill")
            .font(.system(size: 30, weight: .medium))
            .foregroundStyle(accent)
          VStack(alignment: .leading, spacing: 4) {
            Text("Workspace overview")
              .font(.title2.weight(.semibold))
            Text(workspaceName)
              .font(.title3)
            Text(workspacePath)
              .font(.system(.caption, design: .monospaced))
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.middle)
          }
        }

        HStack(spacing: 12) {
          overviewMetric("Requests", value: requestCount, systemImage: "arrow.right.circle")
          overviewMetric("Folders", value: collectionCount, systemImage: "folder")
          overviewMetric(
            "Environment", value: environmentName.isEmpty ? "—" : environmentName,
            systemImage: "globe")
        }

        HStack(alignment: .firstTextBaseline) {
          VStack(alignment: .leading, spacing: 3) {
            Text("Recent requests")
              .font(.headline)
            Text("Select a request to continue editing.")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          Spacer(minLength: 12)
          RequestCreationMenu(onCreate: onCreateRequest) {
            Label("New Request", systemImage: "plus")
          }
          .buttonStyle(.borderedProminent)
          .tint(accent)
        }

        if recentRequests.isEmpty {
          Text("No requests yet")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
            .background(Color.primary.opacity(0.04))
            .clipShape(.rect(cornerRadius: 10))
        } else {
          LazyVStack(spacing: 6) {
            ForEach(recentRequests, id: \.self) { request in
              CollectionRequestRow(
                title: requestNames[request] ?? request.deletingPathExtension().lastPathComponent,
                method: requestMethods[request] ?? .get,
                requestProtocol: requestProtocols[request] ?? .http,
                accent: accent,
                onSelect: { onSelectRequest(request) })
            }
          }
        }
      }
      .frame(maxWidth: 980, alignment: .leading)
      .padding(40)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(background)
  }

  private func overviewMetric(_ title: LocalizedStringKey, value: Int, systemImage: String)
    -> some View
  {
    VStack(alignment: .leading, spacing: 6) {
      Label(title, systemImage: systemImage)
        .font(.caption)
        .foregroundStyle(.secondary)
      Text("\(value)")
        .font(.title3.weight(.semibold))
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(14)
    .background(Color.primary.opacity(0.06))
    .clipShape(.rect(cornerRadius: 10))
  }

  private func overviewMetric(_ title: LocalizedStringKey, value: String, systemImage: String)
    -> some View
  {
    VStack(alignment: .leading, spacing: 6) {
      Label(title, systemImage: systemImage)
        .font(.caption)
        .foregroundStyle(.secondary)
      Text(value)
        .font(.title3.weight(.semibold))
        .lineLimit(1)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(14)
    .background(Color.primary.opacity(0.06))
    .clipShape(.rect(cornerRadius: 10))
  }
}

struct EnvironmentOverviewView: View {
  let environmentNames: [String]
  @Binding var selectedEnvironmentName: String
  @Binding var variables: [VariableRow]
  let background: Color
  let surface: Color
  let surfaceRaised: Color
  let inputSurface: Color
  let dividerColor: Color
  let accent: Color
  let onCreateEnvironment: () -> Void
  let onDeleteEnvironment: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      Divider()
      if selectedEnvironmentName.isEmpty {
        VStack(spacing: 12) {
          Image(systemName: "globe")
            .font(.system(size: 34, weight: .medium))
            .foregroundStyle(accent)
          Text("No environment selected")
            .font(.headline)
          Text("Create an environment to keep base URLs and shared values outside requests.")
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
          Button(action: onCreateEnvironment) {
            Label("New environment", systemImage: "plus")
          }
          .buttonStyle(.borderedProminent)
          .tint(accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
      } else {
        VariableRowsEditor(
          rows: $variables,
          title: "Environment variables",
          note: "Values are used by the selected environment when a request is sent.",
          accent: accent,
          surface: surface,
          surfaceRaised: surfaceRaised,
          inputSurface: inputSurface,
          dividerColor: dividerColor)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(background)
  }

  private var header: some View {
    HStack(spacing: 14) {
      Image(systemName: "globe")
        .font(.system(size: 28, weight: .medium))
        .foregroundStyle(accent)
      VStack(alignment: .leading, spacing: 4) {
        Text(selectedEnvironmentName.isEmpty ? "Environment" : selectedEnvironmentName)
          .font(.title2.weight(.semibold))
        Text("Environment values can be reused across requests in this workspace.")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      Spacer(minLength: 16)
      EnvironmentSelector(
        names: environmentNames,
        selection: $selectedEnvironmentName,
        accent: accent,
        surface: surfaceRaised)
      Button(action: onCreateEnvironment) {
        Image(systemName: "plus")
      }
      .buttonStyle(.bordered)
      .help("New environment")
      if !environmentNames.isEmpty {
        Button(role: .destructive, action: onDeleteEnvironment) {
          Image(systemName: "trash")
        }
        .buttonStyle(.bordered)
        .help("Delete environment")
      }
    }
    .padding(24)
    .background(surface)
  }
}

struct EnvironmentSelector: View {
  let names: [String]
  @Binding var selection: String
  let accent: Color
  let surface: Color
  @State private var isPresented = false
  @State private var hoveredName: String?

  var body: some View {
    Button {
      guard !names.isEmpty else { return }
      isPresented.toggle()
    } label: {
      HStack(spacing: 8) {
        Text(selection.isEmpty ? "No environment selected" : selection)
          .lineLimit(1)
        Spacer(minLength: 8)
        Image(systemName: "chevron.down")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
      .padding(.horizontal, 10)
      .background(surface)
      .overlay {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .stroke(Color.primary.opacity(0.14), lineWidth: 1)
      }
      .clipShape(.rect(cornerRadius: 7))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .frame(width: 220, height: 32, alignment: .leading)
    .disabled(names.isEmpty)
    .opacity(names.isEmpty ? 0.7 : 1)
    .popover(isPresented: $isPresented, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(names, id: \.self) { name in
          Button {
            selection = name
            isPresented = false
          } label: {
            HStack(spacing: 8) {
              Text(name)
                .lineLimit(1)
              Spacer(minLength: 8)
              if selection == name {
                Image(systemName: "checkmark")
                  .foregroundStyle(accent)
              }
            }
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .background(
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(hoveredName == name ? 0.08 : 0)))
          }
          .buttonStyle(.plain)
          .onHover { hoveredName = $0 ? name : nil }
        }
      }
      .padding(8)
      .frame(width: 220)
    }
  }
}

struct CollectionOverviewView: View {
  let collectionName: String
  let requestCount: Int
  let requests: [URL]
  let requestNames: [URL: String]
  let requestMethods: [URL: HTTPMethod]
  let requestProtocols: [URL: RequestProtocol]
  let background: Color
  let accent: Color
  let onSelectRequest: (URL) -> Void
  let onCreateRequest: (RequestProtocol) -> Void

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        HStack(spacing: 12) {
          Image(systemName: "folder")
            .font(.system(size: 28, weight: .medium))
            .foregroundStyle(accent)
          VStack(alignment: .leading, spacing: 4) {
            Text("Folder overview")
              .font(.title2.weight(.semibold))
            Text(collectionName)
              .font(.title3)
            Text("Requests count: \(requestCount)")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }

        if requests.isEmpty {
          VStack(spacing: 10) {
            Image(systemName: "tray")
              .font(.title2)
              .foregroundStyle(.secondary)
            Text("No requests in this folder.")
              .foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, minHeight: 160)
        } else {
          LazyVStack(spacing: 6) {
            ForEach(requests, id: \.self) { request in
              CollectionRequestRow(
                title: requestNames[request] ?? request.deletingPathExtension().lastPathComponent,
                method: requestMethods[request] ?? .get,
                requestProtocol: requestProtocols[request] ?? .http,
                accent: accent,
                onSelect: { onSelectRequest(request) })
            }
          }
        }

        RequestCreationMenu(onCreate: onCreateRequest) {
          Label("New Request", systemImage: "plus")
        }
        .buttonStyle(.borderedProminent)
        .tint(accent)
      }
      .frame(maxWidth: 760, alignment: .leading)
      .padding(40)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(background)
  }
}

private struct CollectionRequestRow: View {
  let title: String
  let method: HTTPMethod
  let requestProtocol: RequestProtocol
  let accent: Color
  let onSelect: () -> Void
  @State private var isHovered = false

  var body: some View {
    Button(action: onSelect) {
      HStack(spacing: 10) {
        SidebarMethodBadge(method: method, requestProtocol: requestProtocol)
        Text(title)
          .lineLimit(1)
        Spacer(minLength: 8)
        Image(systemName: "chevron.right")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
      .padding(.horizontal, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .background(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(Color.primary.opacity(isHovered ? 0.08 : 0.04))
    )
    .onHover { isHovered = $0 }
  }
}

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
