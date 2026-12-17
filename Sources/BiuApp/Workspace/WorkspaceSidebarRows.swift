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

private enum SidebarRowLayout {
  static let actionsWidth: CGFloat = 28
}

private struct SidebarDropRowHeightPreferenceKey: PreferenceKey {
  static let defaultValue: CGFloat = 0

  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = nextValue()
  }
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
          .allowsHitTesting(false)
      }
    }
  }

  private var renameRow: some View {
    HStack(spacing: 0) {
      Color.clear
        .frame(width: treeIndent * CGFloat(collection.depth), height: 25)
        .allowsHitTesting(false)
      HStack(spacing: 6) {
        SidebarDisclosureButton(isExpanded: isExpanded, action: onToggle)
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
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
    .onHover(perform: onHover)
  }

  private var displayRow: some View {
    ZStack(alignment: .trailing) {
      HStack(spacing: 0) {
        Color.clear
          .frame(width: treeIndent * CGFloat(collection.depth), height: 25)
          .allowsHitTesting(false)
        HStack(spacing: 6) {
          Color.clear
            .frame(width: 16, height: 25)
            .allowsHitTesting(false)
          Image(systemName: collection.url.lastPathComponent == "collections" ? "tray" : "folder")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(width: 16)
          Text(collection.name)
            .font(.callout.weight(.medium))
            .lineLimit(1)
          Spacer(minLength: 0)
        }
        .padding(.leading, 2)
      }
      .padding(.trailing, SidebarRowLayout.actionsWidth)
      .frame(maxWidth: .infinity, minHeight: 25, maxHeight: .infinity, alignment: .leading)
      .contentShape(Rectangle())
      // A row-level tap gesture is intentional here: a Button consumes the
      // mouse press before macOS can begin a row-level drag.
      .onTapGesture(perform: onToggle)
      .accessibilityAddTraits(.isButton)
      .accessibilityAction(named: "Activate", onToggle)
      .draggable(collection.url.standardizedFileURL.path)
      if isHovered || isSelected || collection.requests.isEmpty {
        actionsMenu
      } else {
        Text("\(collection.requests.count)")
          .font(.caption2.monospacedDigit())
          .foregroundStyle(.tertiary)
          .frame(minWidth: 20, alignment: .trailing)
          .padding(.trailing, 4)
          .allowsHitTesting(false)
      }
    }
    .overlay(alignment: .leading) {
      HStack(spacing: 0) {
        Color.clear
          .frame(width: treeIndent * CGFloat(collection.depth), height: 25)
          .allowsHitTesting(false)
        SidebarDisclosureButton(isExpanded: isExpanded, action: onToggle)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 25, alignment: .leading)
    .contentShape(Rectangle())
    .background(rowBackground)
    .onHover(perform: onHover)
    .dropDestination(for: String.self) { paths, _ in
      onDrop(paths)
    } isTargeted: { isTargeted in
      onDropTargeted(isTargeted)
    }
    .contextMenu { collectionActions }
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
    RequestCreationActions(onCreate: onNewRequest)
    Divider()
    Button(action: onNewFolder) {
      Label("New Folder", systemImage: "folder.badge.plus")
    }
    if collection.url.lastPathComponent != "collections" {
      Button(action: onBeginRename) {
        Label("Rename", systemImage: "pencil")
      }
      Divider()
      Button(role: .destructive, action: onDelete) {
        Label("Delete Folder", systemImage: "trash")
      }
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
        !isSelected && isHovered
          ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05) : .clear)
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
  let onDrop: ([String], CGPoint, CGFloat) -> Bool
  let onDropTargeted: (Bool) -> Void
  @SwiftUI.Environment(\.colorScheme) private var colorScheme
  @State private var dropRowHeight = SidebarDropPlacement.fallbackRowHeight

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
          .allowsHitTesting(false)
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
    ZStack(alignment: .trailing) {
      HStack(spacing: 7) {
        Color.clear
          .frame(width: indent, height: 25)
          .allowsHitTesting(false)
        SidebarMethodBadge(
          method: method, requestProtocol: requestProtocol, isSelected: isSelected)
        Text(title)
          .font(.callout)
          .lineLimit(1)
          .truncationMode(.tail)
          .layoutPriority(1)
        Spacer(minLength: 0)
      }
      .padding(.trailing, SidebarRowLayout.actionsWidth)
      .frame(maxWidth: .infinity, minHeight: 25, maxHeight: .infinity, alignment: .leading)
      .contentShape(Rectangle())
      // Keep the row clickable and draggable on the same surface. Using a
      // Button here prevents macOS from starting the drag session.
      .onTapGesture(perform: onSelect)
      .accessibilityAddTraits(.isButton)
      .accessibilityAction(named: "Activate", onSelect)
      .draggable(request.standardizedFileURL.path)
      actionsMenu
    }
    .frame(maxWidth: .infinity, minHeight: 25, alignment: .leading)
    .contentShape(Rectangle())
    .background(rowBackground)
    .background {
      GeometryReader { proxy in
        Color.clear
          .preference(key: SidebarDropRowHeightPreferenceKey.self, value: proxy.size.height)
      }
    }
    .onHover(perform: onHover)
    .dropDestination(for: String.self) { paths, location in
      onDrop(paths, location, dropRowHeight)
    } isTargeted: { isTargeted in
      onDropTargeted(isTargeted)
    }
    .onPreferenceChange(SidebarDropRowHeightPreferenceKey.self) { height in
      guard height > 0 else { return }
      dropRowHeight = height
    }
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
    .allowsHitTesting(isHovered || isSelected)
    .help("Request actions")
  }

  @ViewBuilder
  private var requestActions: some View {
    Button(action: onBeginRename) {
      Label("Rename", systemImage: "pencil")
    }
    Button(action: onDuplicate) {
      Label("Duplicate", systemImage: "doc.on.doc")
    }
    Divider()
    Button(role: .destructive, action: onDelete) {
      Label("Delete Request", systemImage: "trash")
    }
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
        !isSelected && isHovered
          ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05) : .clear)
  }
}

struct SidebarMethodBadge: View {
  let method: HTTPMethod
  var requestProtocol: RequestProtocol = .http
  var isSelected: Bool = false

  var body: some View {
    Text(protocolLabel)
      .font(.system(size: 10, weight: .bold, design: .monospaced))
      .foregroundStyle(isSelected ? Color.white.opacity(0.92) : protocolColor)
      .frame(width: 34, alignment: .leading)
      .accessibilityLabel(accessibilityText)
  }

  private var protocolLabel: String {
    switch requestProtocol {
    case .http: return method.sidebarLabel
    case .sse: return "SSE"
    case .websocket: return "WS"
    case .grpc: return "gRPC"
    case .mqtt: return "MQTT"
    case .graphql: return "GQL"
    }
  }

  private var protocolColor: Color {
    switch requestProtocol {
    case .http: return method.presentationColor
    case .sse: return Color(red: 0.60, green: 0.30, blue: 0.78)
    case .websocket: return Color(red: 0.08, green: 0.58, blue: 0.54)
    case .grpc: return Color(red: 0.32, green: 0.42, blue: 0.86)
    case .mqtt: return Color(red: 0.80, green: 0.46, blue: 0.14)
    case .graphql: return Color(red: 0.80, green: 0.24, blue: 0.50)
    }
  }

  private var accessibilityText: String {
    switch requestProtocol {
    case .http: return method.rawValue
    case .sse: return "SSE stream"
    case .websocket: return "WebSocket"
    case .grpc: return "gRPC"
    case .mqtt: return "MQTT"
    case .graphql: return "GraphQL"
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
    case .get: return Color(red: 0.16, green: 0.45, blue: 0.88)
    case .post: return Color(red: 0.11, green: 0.60, blue: 0.36)
    case .put: return Color(red: 0.82, green: 0.48, blue: 0.08)
    case .patch: return Color(red: 0.72, green: 0.50, blue: 0.10)
    case .delete: return Color(red: 0.84, green: 0.24, blue: 0.24)
    case .head, .options: return Color(red: 0.12, green: 0.54, blue: 0.72)
    }
  }
}
