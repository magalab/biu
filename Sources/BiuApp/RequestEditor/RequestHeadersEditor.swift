import BiuCore
import SwiftUI

struct RequestHeadersEditor: View {
  @Binding var headers: [HeaderField]
  let automaticAccept: String?
  let automaticContentType: String?
  let accent: Color
  let surface: Color
  let inputSurface: Color
  let dividerColor: Color
  let onDeleteAll: () -> Void

  @State private var headerDropTarget: UUID?

  private let headerNameWidth: CGFloat = 180

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 12) {
          Button {
            headers.append(HeaderField(name: "", value: ""))
          } label: {
            Label("Add", systemImage: "plus")
          }
          .buttonStyle(.borderless)
          Button(role: .destructive, action: onDeleteAll) {
            Label("Delete all", systemImage: "trash")
          }
          .buttonStyle(.borderless)
          .foregroundStyle(.red)
          .disabled(!headers.contains { !RequestHeaderDefaults.isUserAgent($0.name) })
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 14)

        columnHeader
        if let automaticAccept {
          automaticAcceptRow(automaticAccept)
        }
        ForEach(headers) { header in
          headerRow(header)
        }
        if let automaticContentType {
          automaticContentTypeRow(automaticContentType)
        }
        if headers.isEmpty && automaticAccept == nil {
          Text("No headers")
            .frame(maxWidth: .infinity, minHeight: 64)
            .foregroundStyle(.secondary)
            .background(surface)
        }
      }
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .padding(12)
      .background(surface)
      .overlay {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .stroke(dividerColor, lineWidth: 1)
      }
      .compositingGroup()
      .clipShape(.rect(cornerRadius: 10))
      .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
      .padding(.horizontal, 10)
      .padding(.top, 14)
      .fixedSize(horizontal: false, vertical: true)
    }
    .scrollContentBackground(.hidden)
    .background(Color.clear)
  }

  private var columnHeader: some View {
    HStack(spacing: 12) {
      Color.clear.frame(width: 22)
      Text("Name").frame(width: headerNameWidth, alignment: .leading)
      Text("Value").frame(maxWidth: .infinity, alignment: .leading)
      Color.clear.frame(width: 24)
      Color.clear.frame(width: 28)
    }
    .font(.caption.weight(.semibold))
    .foregroundStyle(.secondary)
    .padding(.horizontal, 16)
    .padding(.vertical, 9)
    .background(surface)
  }

  private func headerRow(_ header: HeaderField) -> some View {
    let binding = headerBinding(for: header.id)
    let isUserAgent = RequestHeaderDefaults.isUserAgent(header.name)
    return HStack(spacing: 12) {
      Image(systemName: isUserAgent ? "lock.fill" : "line.3.horizontal")
        .foregroundStyle(.secondary)
        .frame(width: 22)
        .contentShape(Rectangle())
        .draggable(header.id.uuidString)
      TextField("name", text: binding.name)
        .textFieldStyle(.plain)
        .padding(.horizontal, 8)
        .frame(width: headerNameWidth, height: 30)
        .background(inputSurface)
        .clipShape(.rect(cornerRadius: 5))
        .disabled(isUserAgent)
      TextField("value", text: binding.value)
        .textFieldStyle(.plain)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        .background(inputSurface)
        .clipShape(.rect(cornerRadius: 5))
      Toggle("", isOn: binding.enabled)
        .labelsHidden()
        .toggleStyle(.checkbox)
        .frame(width: 24)
        .tint(accent)
      if isUserAgent {
        Button {
        } label: {
          Image(systemName: "trash")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.tertiary)
        .frame(width: 28)
        .disabled(true)
        .help("User-Agent cannot be deleted")
      } else {
        Button {
          headers.removeAll { $0.id == header.id }
        } label: {
          Image(systemName: "trash")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .frame(width: 28)
        .help("Delete header")
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity)
    .background(surface)
    .overlay(alignment: .top) {
      if headerDropTarget == header.id {
        accent.frame(height: 2)
      }
    }
    .overlay(alignment: .bottom) { dividerColor.frame(height: 1) }
    .dropDestination(for: String.self) { draggedIDs, location in
      guard let draggedIDString = draggedIDs.first,
        let draggedID = UUID(uuidString: draggedIDString),
        moveHeader(draggedID, relativeTo: header.id, insertAfter: location.y > 24)
      else { return false }
      headerDropTarget = nil
      return true
    } isTargeted: { isTargeted in
      headerDropTarget = isTargeted ? header.id : nil
    }
  }

  private func automaticAcceptRow(_ value: String) -> some View {
    HStack(spacing: 12) {
      Image(systemName: "lock.fill")
        .foregroundStyle(accent)
        .frame(width: 22)
      Text(RequestHeaderDefaults.acceptName)
        .frame(width: headerNameWidth, alignment: .leading)
      Text(value)
        .font(.system(.body, design: .monospaced))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
      Text("Fixed")
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(width: 44)
      Color.clear.frame(width: 28)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity)
    .background(surface)
    .overlay(alignment: .bottom) { dividerColor.frame(height: 1) }
    .help("Accept is fixed to */* for HTTP requests")
  }

  private func automaticContentTypeRow(_ value: String) -> some View {
    HStack(spacing: 12) {
      Image(systemName: "wand.and.stars")
        .foregroundStyle(accent)
        .frame(width: 22)
      Image(systemName: "checkmark.square.fill")
        .foregroundStyle(.secondary)
      Text("Content-Type")
        .frame(width: headerNameWidth, alignment: .leading)
      Text(value)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
      Text("Auto")
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(width: 44)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity)
    .background(surface)
    .overlay(alignment: .bottom) { dividerColor.frame(height: 1) }
  }

  private func headerBinding(for id: UUID) -> Binding<HeaderField> {
    Binding(
      get: { headers.first(where: { $0.id == id }) ?? HeaderField(id: id, name: "", value: "") },
      set: { updatedHeader in
        guard let index = headers.firstIndex(where: { $0.id == id }) else { return }
        if RequestHeaderDefaults.isAccept(updatedHeader.name) {
          headers.remove(at: index)
          return
        }
        headers[index] = updatedHeader
      })
  }

  private func moveHeader(
    _ draggedID: UUID,
    relativeTo targetID: UUID,
    insertAfter: Bool
  ) -> Bool {
    guard draggedID != targetID,
      let sourceIndex = headers.firstIndex(where: { $0.id == draggedID }),
      let targetIndex = headers.firstIndex(where: { $0.id == targetID })
    else { return false }

    let moved = headers.remove(at: sourceIndex)
    var destinationIndex = targetIndex + (insertAfter ? 1 : 0)
    if sourceIndex < destinationIndex { destinationIndex -= 1 }
    headers.insert(moved, at: min(destinationIndex, headers.count))
    return true
  }
}
