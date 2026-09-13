import BiuCore
import SwiftUI

enum ToolKind: String, CaseIterable, Hashable, Identifiable {
  case json
  case jwtBase64
  case hash
  case timeAndID
  case url
  case curl
  case har

  var id: String { rawValue }

  var title: LocalizedStringKey {
    switch self {
    case .json: return "JSON Lab"
    case .jwtBase64: return "JWT / Base64"
    case .hash: return "Hash / HMAC"
    case .timeAndID: return "Time & IDs"
    case .url: return "URL Tools"
    case .curl: return "Import cURL"
    case .har: return "Import HAR"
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
    case .har: return "arrow.down.doc.fill"
    }
  }
}

struct ToolboxView: View {
  let onImportRequest: (RequestDocument) -> Void
  @SwiftUI.Environment(\.dismiss) private var dismiss
  @State private var selectedTool: ToolKind = .json

  var body: some View {
    NavigationSplitView {
      List(selection: $selectedTool) {
        Section("Tools") {
          ForEach(ToolKind.allCases) { tool in
            Label(tool.title, systemImage: tool.systemImage)
              .tag(tool)
              .listRowSeparator(.hidden)
          }
        }
      }
      .navigationTitle("Developer Tools")
      .listStyle(.sidebar)
      .frame(minWidth: 200, idealWidth: 220, maxWidth: 250)
    } detail: {
      ToolDetail(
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

private struct ToolDetail: View {
  let tool: ToolKind
  let onImportRequest: (RequestDocument) -> Void

  var body: some View {
    Group {
      switch tool {
      case .json:
        JSONView()
      case .jwtBase64:
        JWTBase64View()
      case .hash:
        HashView()
      case .timeAndID:
        TimeAndIDView()
      case .url:
        URLView()
      case .curl:
        CurlView(onImportRequest: onImportRequest)
      case .har:
        HARView(onImportRequest: onImportRequest)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
