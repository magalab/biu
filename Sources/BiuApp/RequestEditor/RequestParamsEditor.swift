import AppKit
import BiuCore
import SwiftUI

struct RequestParamsEditor: View {
  @Binding var url: String
  @Binding var queryDocument: URLQueryDocument
  @Binding var parameters: [QueryParameter]
  @Binding var webSocketSubprotocolsText: String
  let showsWebSocketSubprotocols: Bool
  let accent: Color
  let surface: Color
  let surfaceRaised: Color
  let inputSurface: Color
  let borderColor: Color
  let dividerColor: Color
  let onDeleteAll: () -> Void

  @State private var isDescriptionVisible = false
  @State private var isBulkEditPresented = false
  @State private var bulkText = ""
  @State private var isURLCopied = false
  @State private var copyFeedbackToken = 0
  @State private var parameterDropTarget: UUID?

  private let parameterNameWidth: CGFloat = 180

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if !parameters.isEmpty {
          urlPreview
        }
        if showsWebSocketSubprotocols {
          webSocketSubprotocolSection
        }
        parameterSection
      }
      .frame(maxWidth: .infinity, alignment: .topLeading)
    }
    .scrollContentBackground(.hidden)
    .background(surface)
    .onChange(of: parameters) { _, _ in updateURLFromParameters() }
    .onChange(of: isBulkEditPresented, handleBulkEditChange)
    .onAppear {
      if parameters.isEmpty { syncParametersFromURL() }
    }
    .task(id: copyFeedbackToken) {
      guard copyFeedbackToken > 0 else { return }
      try? await Task.sleep(for: .milliseconds(1400))
      guard !Task.isCancelled else { return }
      isURLCopied = false
    }
  }

  private var parameterSection: some View {
    VStack(alignment: .leading, spacing: 0) {
      sectionHeader
      if isBulkEditPresented {
        bulkEditor
          .padding(.top, 12)
      } else {
        columnHeader
        ForEach(parameters) { parameter in
          parameterRow(parameter)
        }
        if parameters.isEmpty {
          Text("No query parameters")
            .font(.callout)
            .frame(maxWidth: .infinity, minHeight: 120)
            .foregroundStyle(.tertiary)
        }
      }
    }
    .fixedSize(horizontal: false, vertical: true)
  }

  private var webSocketSubprotocolSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        Label("WebSocket subprotocols", systemImage: "arrow.left.arrow.right")
          .font(.title3.weight(.semibold))
        Spacer()
        Text("Sent during handshake")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      TextField("Optional, comma-separated, e.g. chat", text: $webSocketSubprotocolsText)
        .textFieldStyle(.roundedBorder)
        .autocorrectionDisabled(true)
      Text("The server may select one of these protocols during the connection handshake.")
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    .padding(14)
    .background(surfaceRaised)
    .overlay {
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(borderColor, lineWidth: 1)
    }
    .clipShape(.rect(cornerRadius: 10))
    .padding(.horizontal, 10)
    .padding(.top, 18)
  }

  private var urlPreview: some View {
    HStack(spacing: 10) {
      Text("URL")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
      Text(url)
        .font(.system(.body, design: .monospaced))
        .lineLimit(1)
        .textSelection(.enabled)
      Spacer(minLength: 8)
      Button {
        copyURL()
      } label: {
        Image(systemName: isURLCopied ? "checkmark" : "square.on.square")
          .foregroundStyle(isURLCopied ? .green : .secondary)
      }
      .buttonStyle(.borderless)
      .help(isURLCopied ? "Copied" : "Copy URL")
      .accessibilityLabel(isURLCopied ? "Copied" : "Copy URL")
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(surface)
    .overlay { RoundedRectangle(cornerRadius: 7).stroke(borderColor) }
    .padding(.horizontal, 10)
    .padding(.top, 10)
  }

  private var sectionHeader: some View {
    HStack(spacing: 8) {
      Text("Query parameters")
        .font(.callout.weight(.semibold))
      Spacer(minLength: 8)
      Button {
        parameters.append(QueryParameter(name: "", value: ""))
      } label: {
        Label("Add", systemImage: "plus")
          .font(.caption.weight(.medium))
      }
      .buttonStyle(.borderless)
      .foregroundStyle(accent)
      .padding(.horizontal, 8)
      .padding(.vertical, 4)
      .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))

      if !parameters.isEmpty {
        Button(role: .destructive, action: onDeleteAll) {
          Label("Delete all", systemImage: "trash")
            .font(.caption)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.red)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
      }

      Divider()
        .frame(height: 14)

      Button("Import from URL", action: syncParametersFromURL)
        .buttonStyle(.borderless)
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)

      toolbarToggleButton("Bulk Edit", isOn: $isBulkEditPresented)
      toolbarToggleButton("Description", isOn: $isDescriptionVisible)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .overlay(alignment: .bottom) {
      dividerColor.frame(height: 1)
    }
  }

  private func toolbarToggleButton(_ title: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
    Button {
      isOn.wrappedValue.toggle()
    } label: {
      Text(title)
        .font(.caption.weight(isOn.wrappedValue ? .semibold : .regular))
        .foregroundStyle(isOn.wrappedValue ? accent : .secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
          isOn.wrappedValue ? accent.opacity(0.10) : Color.primary.opacity(0.05),
          in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
    .buttonStyle(.plain)
  }

  private var bulkEditor: some View {
    TextEditor(text: $bulkText)
      .font(.system(.body, design: .monospaced))
      .scrollContentBackground(.hidden)
      .padding(10)
      .frame(minHeight: 180, maxHeight: 360)
      .background(inputSurface)
      .overlay { RoundedRectangle(cornerRadius: 7).stroke(borderColor) }
      .padding(.horizontal, 10)
  }

  private var columnHeader: some View {
    HStack(spacing: 12) {
      Color.clear.frame(width: 22)
      Text("Name").frame(width: parameterNameWidth, alignment: .leading)
      Text("Value").frame(maxWidth: .infinity, alignment: .leading)
      if isDescriptionVisible {
        Text("Description").frame(maxWidth: .infinity, alignment: .leading)
      }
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

  private func parameterRow(_ parameter: QueryParameter) -> some View {
    let binding = parameterBinding(for: parameter.id)
    return HStack(spacing: 12) {
      Image(systemName: "line.3.horizontal")
        .foregroundStyle(.secondary)
        .frame(width: 22)
        .contentShape(Rectangle())
        .draggable(parameter.id.uuidString)
      parameterTextField("name", text: binding.name)
        .frame(width: parameterNameWidth)
      parameterTextField("value", text: binding.value)
        .frame(maxWidth: .infinity, alignment: .leading)
      if isDescriptionVisible {
        parameterTextField("description", text: descriptionBinding(binding))
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      Toggle("", isOn: binding.enabled)
        .labelsHidden()
        .toggleStyle(.checkbox)
        .frame(width: 24)
        .tint(accent)
      Button {
        parameters.removeAll { $0.id == parameter.id }
      } label: {
        Image(systemName: "trash")
      }
      .buttonStyle(.borderless)
      .foregroundStyle(.secondary)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity)
    .background(surfaceRaised)
    .overlay(alignment: .top) {
      if parameterDropTarget == parameter.id {
        accent.frame(height: 2)
      }
    }
    .overlay(alignment: .bottom) { dividerColor.frame(height: 1) }
    .dropDestination(for: String.self) { draggedIDs, location in
      guard let draggedIDString = draggedIDs.first,
        let draggedID = UUID(uuidString: draggedIDString),
        moveParameter(draggedID, relativeTo: parameter.id, insertAfter: location.y > 24)
      else { return false }
      parameterDropTarget = nil
      return true
    } isTargeted: { isTargeted in
      parameterDropTarget = isTargeted ? parameter.id : nil
    }
  }

  private func parameterTextField(_ title: String, text: Binding<String>) -> some View {
    TextField(title, text: text)
      .textFieldStyle(.plain)
      .padding(.horizontal, 8)
      .frame(height: 30)
      .background(inputSurface)
      .clipShape(.rect(cornerRadius: 5))
  }

  private func parameterBinding(for id: UUID) -> Binding<QueryParameter> {
    Binding(
      get: {
        parameters.first(where: { $0.id == id })
          ?? QueryParameter(id: id, name: "", value: "")
      },
      set: { updated in
        guard let index = parameters.firstIndex(where: { $0.id == id }) else { return }
        parameters[index] = updated
      })
  }

  private func descriptionBinding(_ parameter: Binding<QueryParameter>) -> Binding<String> {
    Binding(
      get: { parameter.wrappedValue.description ?? "" },
      set: { parameter.wrappedValue.description = $0.isEmpty ? nil : $0 })
  }

  private func syncParametersFromURL() {
    queryDocument = URLQueryEditor().parse(url)
    parameters = queryDocument.parameters
  }

  private func copyURL() {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(url, forType: .string)
    isURLCopied = true
    copyFeedbackToken += 1
  }

  private func moveParameter(
    _ draggedID: UUID,
    relativeTo targetID: UUID,
    insertAfter: Bool
  ) -> Bool {
    guard draggedID != targetID,
      let sourceIndex = parameters.firstIndex(where: { $0.id == draggedID }),
      let targetIndex = parameters.firstIndex(where: { $0.id == targetID })
    else { return false }

    let moved = parameters.remove(at: sourceIndex)
    var destinationIndex = targetIndex + (insertAfter ? 1 : 0)
    if sourceIndex < destinationIndex { destinationIndex -= 1 }
    parameters.insert(moved, at: min(destinationIndex, parameters.count))
    return true
  }

  private func updateURLFromParameters() {
    queryDocument.parameters = parameters
    url = URLQueryEditor().render(queryDocument)
  }

  private func handleBulkEditChange(_ oldValue: Bool, _ isPresented: Bool) {
    if isPresented {
      bulkText =
        parameters
        .filter { !$0.name.isEmpty }
        .map { "\($0.name)=\($0.value)" }
        .joined(separator: "\n")
    } else {
      parameters = bulkText.split(separator: "\n", omittingEmptySubsequences: true)
        .map { line in
          let pieces = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            .map(String.init)
          return QueryParameter(
            name: pieces.first?.trimmingCharacters(in: .whitespaces) ?? "",
            value: pieces.count > 1 ? pieces[1] : "")
        }
        .filter { !$0.name.isEmpty }
    }
  }
}
