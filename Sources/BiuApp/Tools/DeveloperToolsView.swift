import AppKit
import BiuCore
import SwiftUI

enum DeveloperTool: String, CaseIterable, Hashable, Identifiable {
  case json
  case jwtBase64
  case hash
  case timeAndID
  case url
  case curl
  case sqlite

  var id: String { rawValue }

  var title: LocalizedStringKey {
    switch self {
    case .json: return "JSON Lab"
    case .jwtBase64: return "JWT / Base64"
    case .hash: return "Hash / HMAC"
    case .timeAndID: return "Time & IDs"
    case .url: return "URL Tools"
    case .curl: return "Import cURL"
    case .sqlite: return "SQLite Lab"
    }
  }

  var systemImage: String {
    switch self {
    case .json: return "curlybraces"
    case .jwtBase64: return "lock.shield"
    case .hash: return "number"
    case .timeAndID: return "clock.arrow.circlepath"
    case .url: return "link"
    case .curl: return "arrow.down.doc"
    case .sqlite: return "cylinder.split.1x2"
    }
  }
}

struct DeveloperToolsView: View {
  let onImportRequest: (RequestDocument) -> Void
  @SwiftUI.Environment(\.openWindow) private var openWindow
  @SwiftUI.Environment(\.dismiss) private var dismiss
  @State private var selectedTool: DeveloperTool = .json

  var body: some View {
    NavigationSplitView {
      List(selection: $selectedTool) {
        Section("Tools") {
          ForEach(DeveloperTool.allCases.filter { $0 != .sqlite }) { tool in
            Label(tool.title, systemImage: tool.systemImage)
              .tag(tool)
              .listRowSeparator(.hidden)
          }
        }

        Section("Database") {
          Button {
            dismiss()
            openWindow(id: "sqlite-lab")
          } label: {
            Label(DeveloperTool.sqlite.title, systemImage: DeveloperTool.sqlite.systemImage)
          }
        }
      }
      .navigationTitle("Developer Tools")
      .listStyle(.sidebar)
      .frame(minWidth: 200, idealWidth: 220, maxWidth: 250)
    } detail: {
      DeveloperToolDetail(
        tool: selectedTool, onImportRequest: onImportRequest
      )
      .background(Color(nsColor: .windowBackgroundColor))
    }
    .navigationSplitViewStyle(.balanced)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Done", action: dismiss.callAsFunction)
          .fixedSize(horizontal: true, vertical: false)
      }
    }
    .frame(minWidth: 1_060, minHeight: 700)
  }
}

private struct DeveloperToolDetail: View {
  let tool: DeveloperTool
  let onImportRequest: (RequestDocument) -> Void

  var body: some View {
    Group {
      switch tool {
      case .json:
        JSONDeveloperToolView()
      case .jwtBase64:
        JWTBase64DeveloperToolView()
      case .hash:
        HashDeveloperToolView()
      case .timeAndID:
        TimeAndIDDeveloperToolView()
      case .url:
        URLDeveloperToolView()
      case .curl:
        CurlDeveloperToolView(onImportRequest: onImportRequest)
      case .sqlite:
        ContentUnavailableView(
          "SQLite Lab",
          systemImage: DeveloperTool.sqlite.systemImage,
          description: Text("Open SQLite Lab in its own window from the Database section."))
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
