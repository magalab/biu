import AppKit
import SwiftUI

struct JSONTreeNode: Identifiable {
  let id: UUID
  let key: String
  let value: String
  let pointer: String
  let children: [JSONTreeNode]?

  init(
    key: String, value: String, pointer: String, children: [JSONTreeNode]? = nil,
    id: UUID = UUID()
  ) {
    self.id = id
    self.key = key
    self.value = value
    self.pointer = pointer
    self.children = children
  }

  func filtered(by query: String) -> JSONTreeNode? {
    guard !query.isEmpty else { return self }
    let matchingChildren = children?.compactMap { $0.filtered(by: query) }
    let matches =
      key.localizedCaseInsensitiveContains(query) || value.localizedCaseInsensitiveContains(query)
    guard matches || !(matchingChildren?.isEmpty ?? true) else { return nil }
    return JSONTreeNode(
      key: key, value: value, pointer: pointer, children: matchingChildren, id: id)
  }
}

struct JSONResponseTree: View {
  let nodes: [JSONTreeNode]
  @State private var searchText = ""
  @State private var copiedPointer: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      TextField("Search JSON tree", text: $searchText)
        .textFieldStyle(.roundedBorder)
        .frame(maxWidth: 260)
      OutlineGroup(nodes.compactMap { $0.filtered(by: searchText) }, children: \.children) { node in
        HStack(spacing: 8) {
          Text(node.key)
            .font(.system(.body, design: .monospaced).weight(.semibold))
          Text(node.value)
            .font(.system(.body, design: .monospaced))
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
          Spacer()
          Button {
            let pointer = node.pointer.isEmpty ? "/" : node.pointer
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(pointer, forType: .string)
            copiedPointer = pointer
          } label: {
            Image(systemName: copiedPointer == node.pointer ? "checkmark" : "link")
          }
          .buttonStyle(.borderless)
          .help("Copy JSON Pointer")
        }
        .padding(.vertical, 2)
      }
    }
  }
}
