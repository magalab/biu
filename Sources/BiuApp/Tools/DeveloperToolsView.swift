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

  var id: String { rawValue }

  var title: LocalizedStringKey {
    switch self {
    case .json: return "JSON Lab"
    case .jwtBase64: return "JWT / Base64"
    case .hash: return "Hash / HMAC"
    case .timeAndID: return "Time & IDs"
    case .url: return "URL Tools"
    case .curl: return "Import cURL"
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
    }
  }
}

struct DeveloperToolsView: View {
  let onImportRequest: (RequestDocument) -> Void
  @SwiftUI.Environment(\.dismiss) private var dismiss
  @State private var selectedTool: DeveloperTool = .json

  var body: some View {
    NavigationSplitView {
      List(DeveloperTool.allCases, selection: $selectedTool) { tool in
        Label(tool.title, systemImage: tool.systemImage)
          .tag(tool)
          .listRowSeparator(.hidden)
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
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
