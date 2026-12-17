import BiuCore
import SwiftUI

struct RequestHeadersEditor: View {
  @Binding var headers: [HeaderField]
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
        HStack(spacing: 8) {
          Text("Request headers")
            .font(.callout.weight(.semibold))
          Spacer(minLength: 8)
          Button {
            headers.append(HeaderField(name: "", value: ""))
          } label: {
            Label("Add", systemImage: "plus")
              .font(.caption.weight(.medium))
          }
          .buttonStyle(.borderless)
          .foregroundStyle(accent)
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(
            accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))

          if headers.contains(where: { !RequestHeaderDefaults.isUserAgent($0.name) }) {
            Button(role: .destructive, action: onDeleteAll) {
              Label("Delete all", systemImage: "trash")
                .font(.caption)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.red)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
          }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
          dividerColor.frame(height: 1)
        }

        columnHeader
        ForEach(headers) { header in
          headerRow(header)
        }
        if let automaticContentType {
          automaticContentTypeRow(automaticContentType)
        }
        if headers.isEmpty && automaticContentType == nil {
          Text("No headers")
            .font(.callout)
            .frame(maxWidth: .infinity, minHeight: 120)
            .foregroundStyle(.tertiary)
        }
      }
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .fixedSize(horizontal: false, vertical: true)
    }
    .scrollContentBackground(.hidden)
    .background(surface)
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
    .padding(.vertical, 8)
    .background(Color.primary.opacity(0.025))
    .overlay(alignment: .bottom) {
      dividerColor.frame(height: 1)
    }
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
