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
      Text("A native, local-first API client for your Git-tracked workspaces.")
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
    if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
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
          .tint(accent)
        }

        if recentRequests.isEmpty {
          Text("No requests yet")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
            .background(Color.primary.opacity(0.04))
            .clipShape(.rect(cornerRadius: 10))
        } else {
          LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 240), spacing: 10)],
            spacing: 10
          ) {
            ForEach(recentRequests, id: \.self) { request in
              CollectionRequestRow(
                title: requestNames[request] ?? request.deletingPathExtension().lastPathComponent,
                subtitle: request.lastPathComponent,
                method: requestMethods[request] ?? .get,
                requestProtocol: requestProtocols[request] ?? .http,
                accent: accent,
                onSelect: { onSelectRequest(request) })
            }
          }
        }
      }
      .frame(maxWidth: 1_160, alignment: .leading)
      .padding(32)
      .frame(maxWidth: .infinity, alignment: .top)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
    .background(Color.primary.opacity(0.04))
    .overlay {
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
    }
    .clipShape(.rect(cornerRadius: 10, style: .continuous))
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
    .background(Color.primary.opacity(0.04))
    .overlay {
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
    }
    .clipShape(.rect(cornerRadius: 10, style: .continuous))
  }
}
