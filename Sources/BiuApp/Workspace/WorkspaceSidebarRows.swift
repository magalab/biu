import BiuCore
import Foundation
import SwiftUI

struct SidebarCollection: Identifiable {
  let url: URL
  let requests: [URL]
  let depth: Int
  let hasChildren: Bool

  var id: URL { url }
  var name: String { url.lastPathComponent == "collections" ? "Unfiled" : url.lastPathComponent }
}

enum SidebarRenameTarget: Hashable {
  case collection(URL)
  case request(URL)
}

enum SidebarFocus: Hashable {
  case list
  case rename(SidebarRenameTarget)
}

struct SidebarDisclosureButton: View {
  let isExpanded: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(.secondary)
        .frame(width: 18, height: 28)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(isExpanded ? "Collapse" : "Expand")
  }
}

struct SidebarCollectionRow: View {
  let collection: SidebarCollection
  let treeIndent: CGFloat
  let isExpanded: Bool
  let isSelected: Bool
  let isHovered: Bool
  let isRenaming: Bool
  @Binding var renameText: String
  let renameFocus: FocusState<SidebarFocus?>.Binding
  let accent: Color
  let isDropTarget: Bool
  let onToggle: () -> Void
  let onSubmitRename: () -> Void
  let onCancelRename: () -> Void
  let onBeginRename: () -> Void
  let onNewFolder: () -> Void
  let onNewRequest: (RequestProtocol) -> Void
  let onDelete: () -> Void
  let onHover: (Bool) -> Void
  let onDrop: ([String]) -> Bool
  let onDropTargeted: (Bool) -> Void
  @SwiftUI.Environment(\.colorScheme) private var colorScheme

  private var sidebarControlColor: Color {
    colorScheme == .dark ? .white : .black
  }

  var body: some View {
    HStack(spacing: 0) {
      Color.clear
        .frame(width: treeIndent * CGFloat(collection.depth + 1), height: 28)
        .contentShape(Rectangle())
        .draggable(collection.url.standardizedFileURL.path)
      HStack(spacing: 6) {
        SidebarDisclosureButton(isExpanded: isExpanded, action: onToggle)
        label
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
    .onHover(perform: onHover)
    .overlay {
      if isDropTarget {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .stroke(accent, lineWidth: 1.5)
      }
    }
  }

  @ViewBuilder
  private var label: some View {
    if isRenaming {
      HStack(spacing: 7) {
        Image(systemName: "folder")
          .foregroundStyle(.secondary)
          .frame(width: 18)
        TextField("Folder name", text: $renameText)
          .textFieldStyle(.plain)
          .focused(renameFocus, equals: .rename(.collection(collection.url)))
          .onSubmit(onSubmitRename)
          .onExitCommand(perform: onCancelRename)
        Spacer(minLength: 0)
      }
      .padding(.leading, 4)
      .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
      .background(selectionBackground(opacity: 0.16))
    } else {
      HStack(spacing: 4) {
        Button(action: onToggle) {
          HStack(spacing: 7) {
            Image(systemName: collection.url.lastPathComponent == "collections" ? "tray" : "folder")
              .foregroundStyle(.secondary)
              .frame(width: 18)
            Text(collection.name)
              .lineLimit(1)
            Spacer(minLength: 0)
          }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .contentShape(Rectangle())
        .draggable(collection.url.standardizedFileURL.path)
        .dropDestination(for: String.self) { paths, _ in
          onDrop(paths)
        } isTargeted: { isTargeted in
          onDropTargeted(isTargeted)
        }
        actionsMenu
      }
      .padding(.leading, 4)
      .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
      .contentShape(Rectangle())
      .background(rowBackground)
      .contextMenu { collectionActions }
    }
  }

  private var actionsMenu: some View {
    Menu {
      collectionActions
    } label: {
      Image(systemName: "plus")
        .symbolRenderingMode(.monochrome)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(sidebarControlColor)
        .frame(width: 24, height: 24)
        .contentShape(Rectangle())
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .tint(sidebarControlColor)
    .foregroundStyle(sidebarControlColor)
    .frame(width: 24, height: 24)
    .help("Folder actions")
  }

  @ViewBuilder
  private var collectionActions: some View {
    Button("New Folder", action: onNewFolder)
    if collection.url.lastPathComponent != "collections" {
      Button("Rename", action: onBeginRename)
    }
    RequestCreationActions(onCreate: onNewRequest)
    if collection.url.lastPathComponent != "collections" {
      Divider()
      Button("Delete Folder", role: .destructive, action: onDelete)
    }
  }

  @ViewBuilder
  private func selectionBackground(opacity: Double) -> some View {
    if isSelected {
      RoundedRectangle(cornerRadius: 6, style: .continuous)
        .fill(accent.opacity(opacity))
    }
  }

  private var rowBackground: some View {
    RoundedRectangle(cornerRadius: 6, style: .continuous)
      .fill(
        isSelected
          ? accent.opacity(0.16)
          : Color.primary.opacity(isHovered ? (colorScheme == .dark ? 0.08 : 0.06) : 0))
  }
}

struct SidebarRequestRow: View {
  let request: URL
  let title: String
  let method: HTTPMethod
  let requestProtocol: RequestProtocol
  let indent: CGFloat
  let isSelected: Bool
  let isHovered: Bool
  let isRenaming: Bool
  @Binding var renameText: String
  let renameFocus: FocusState<SidebarFocus?>.Binding
  let accent: Color
  let isDropTarget: Bool
  let onSelect: () -> Void
  let onSubmitRename: () -> Void
  let onCancelRename: () -> Void
  let onBeginRename: () -> Void
  let onDuplicate: () -> Void
  let onDelete: () -> Void
  let onHover: (Bool) -> Void
  let onDrop: ([String], CGPoint) -> Bool
  let onDropTargeted: (Bool) -> Void
  @SwiftUI.Environment(\.colorScheme) private var colorScheme

  private var sidebarControlColor: Color {
    colorScheme == .dark ? .white : .black
  }

  var body: some View {
    Group {
      if isRenaming {
        renameRow
      } else {
        displayRow
      }
    }
    .overlay {
      if isDropTarget {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .stroke(accent, lineWidth: 1.5)
      }
    }
  }

  private var renameRow: some View {
    HStack(spacing: 8) {
      SidebarMethodBadge(method: method, requestProtocol: requestProtocol)
      TextField("Request name", text: $renameText)
        .textFieldStyle(.plain)
        .focused(renameFocus, equals: .rename(.request(request)))
        .onSubmit(onSubmitRename)
        .onExitCommand(perform: onCancelRename)
      Spacer(minLength: 0)
    }
    .padding(.leading, indent)
    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
    .background(selectionBackground)
  }

  private var displayRow: some View {
    HStack(spacing: 4) {
      Button(action: onSelect) {
        HStack(spacing: 8) {
          SidebarMethodBadge(method: method, requestProtocol: requestProtocol)
          Text(title)
            .lineLimit(1)
            .truncationMode(.tail)
            .layoutPriority(1)
          Spacer(minLength: 0)
        }
      }
      .buttonStyle(.plain)
      .padding(.leading, indent)
      .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
      .contentShape(Rectangle())
      .draggable(request.standardizedFileURL.path)
      .dropDestination(for: String.self) { paths, location in
        onDrop(paths, location)
      } isTargeted: { isTargeted in
        onDropTargeted(isTargeted)
      }
      actionsMenu
    }
    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
    .contentShape(Rectangle())
    .background(rowBackground)
    .onHover(perform: onHover)
    .contextMenu { requestActions }
  }

  private var actionsMenu: some View {
    Menu {
      requestActions
    } label: {
      Image(systemName: "ellipsis")
        .symbolRenderingMode(.monochrome)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(sidebarControlColor)
        .frame(width: 24, height: 24)
        .contentShape(Rectangle())
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .tint(sidebarControlColor)
    .foregroundStyle(sidebarControlColor)
    .frame(width: 24, height: 24)
    .opacity(isHovered || isSelected ? 1 : 0)
    .help("Request actions")
  }

  @ViewBuilder
  private var requestActions: some View {
    Button("Rename", action: onBeginRename)
    Button("Duplicate", action: onDuplicate)
    Button("Delete Request", role: .destructive, action: onDelete)
  }

  @ViewBuilder
  private var selectionBackground: some View {
    if isSelected {
      RoundedRectangle(cornerRadius: 6, style: .continuous)
        .fill(accent.opacity(0.18))
    }
  }

  private var rowBackground: some View {
    RoundedRectangle(cornerRadius: 6, style: .continuous)
      .fill(
        isSelected
          ? accent.opacity(0.18)
          : Color.primary.opacity(isHovered ? (colorScheme == .dark ? 0.08 : 0.06) : 0))
  }
}

struct SidebarMethodBadge: View {
  let method: HTTPMethod
  var requestProtocol: RequestProtocol = .http

  var body: some View {
    Text(protocolLabel)
      .font(.system(size: 9, weight: .bold, design: .monospaced))
      .foregroundStyle(.white)
      .frame(width: 38, height: 18)
      .background(protocolColor.opacity(0.82))
      .clipShape(.rect(cornerRadius: 3))
      .accessibilityLabel(accessibilityText)
  }

  private var protocolLabel: String {
    switch requestProtocol {
    case .http: return method.sidebarLabel
    case .sse: return "SSE"
    case .websocket: return "WS"
    case .grpc: return "gRPC"
    case .mqtt: return "MQTT"
    }
  }

  private var protocolColor: Color {
    switch requestProtocol {
    case .http: return method.presentationColor
    case .sse: return Color(red: 0.86, green: 0.34, blue: 0.68)
    case .websocket: return Color(red: 0.16, green: 0.64, blue: 0.58)
    case .grpc: return Color(red: 0.20, green: 0.48, blue: 0.88)
    case .mqtt: return Color(red: 0.90, green: 0.58, blue: 0.18)
    }
  }

  private var accessibilityText: String {
    switch requestProtocol {
    case .http: return method.rawValue
    case .sse: return "SSE stream"
    case .websocket: return "WebSocket"
    case .grpc: return "gRPC"
    case .mqtt: return "MQTT"
    }
  }
}

extension HTTPMethod {
  var sidebarLabel: String {
    switch self {
    case .delete: return "DEL"
    case .options: return "OPT"
    default: return rawValue
    }
  }

  var presentationColor: Color {
    switch self {
    case .get: return Color(red: 0.56, green: 0.45, blue: 0.91)
    case .post: return Color(red: 0.39, green: 0.72, blue: 0.20)
    case .put: return Color(red: 1.00, green: 0.56, blue: 0.10)
    case .patch: return Color(red: 0.95, green: 0.82, blue: 0.16)
    case .delete: return Color(red: 0.94, green: 0.23, blue: 0.14)
    case .head, .options: return Color(red: 0.20, green: 0.72, blue: 0.88)
    }
  }
}
