import BiuCore
import SwiftUI

struct AssertionResultsView: View {
  let evaluations: [AssertionEvaluation]
  @SwiftUI.Environment(\.locale) private var locale: Locale

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if evaluations.isEmpty {
        Text("No assertion results for this run")
          .foregroundStyle(.secondary)
      } else {
        ForEach(evaluations) { evaluation in
          HStack(alignment: .top, spacing: 8) {
            Image(systemName: evaluation.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
              .foregroundStyle(evaluation.passed ? .green : .red)
            VStack(alignment: .leading, spacing: 2) {
              Text(
                "\(evaluation.assertion.target) · \(evaluation.assertion.operatorName)"
              )
              .font(.system(.body, design: .monospaced).weight(.semibold))
              Text(verbatim: localizedMessage(evaluation.message))
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            }
          }
        }
      }
    }
  }

  private func localizedMessage(_ message: String) -> String {
    let messagePrefix = "message "
    if message.hasPrefix(messagePrefix), let separator = message.firstIndex(of: ":") {
      let numberStart = message.index(message.startIndex, offsetBy: messagePrefix.count)
      if let number = Int(message[numberStart..<separator]) {
        let detailStart = message.index(after: separator)
        let detail = message[detailStart...].trimmingCharacters(in: .whitespaces)
        let format = String(localized: "Message %lld: %@", locale: locale)
        return String(format: format, Int64(number), detail)
      }
    }

    let passedPrefix = "passed for all "
    let passedSuffix = " messages"
    if message.hasPrefix(passedPrefix), message.hasSuffix(passedSuffix) {
      let numberStart = message.index(message.startIndex, offsetBy: passedPrefix.count)
      let numberEnd = message.index(message.endIndex, offsetBy: -passedSuffix.count)
      if let number = Int(message[numberStart..<numberEnd]) {
        let format = String(localized: "Passed for all %lld messages", locale: locale)
        return String(format: format, Int64(number))
      }
    }
    return message
  }
}

struct JSONBuilderEditor: View {
  @Binding var items: [JSONBuilderItem]

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 8) {
        if items.isEmpty {
          VStack(spacing: 8) {
            Image(systemName: "curlybraces.square")
              .font(.title2)
              .foregroundStyle(.secondary)
            Text("No fields yet")
              .foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, minHeight: 120)
        }
        ForEach($items) { item in
          JSONBuilderItemEditor(
            item: item,
            depth: 0,
            onDelete: {
              let id = item.wrappedValue.id
              items.removeAll { $0.id == id }
            })
        }
      }
      .padding(12)
    }
    .scrollContentBackground(.hidden)
  }
}

private struct JSONBuilderItemEditor: View {
  @Binding var item: JSONBuilderItem
  let depth: Int
  let onDelete: () -> Void
  @State private var isHovered = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        Image(systemName: "line.3.horizontal")
          .foregroundStyle(.secondary)
          .frame(width: 22)
        TextField("Key", text: $item.key)
          .textFieldStyle(.plain)
          .padding(.horizontal, 9)
          .frame(minWidth: 150, maxWidth: .infinity, minHeight: 32, alignment: .leading)
          .background(Color.primary.opacity(0.07))
          .clipShape(.rect(cornerRadius: 6))
        JSONBuilderTypeSelector(selection: $item.type)
        valueEditor
        Button(action: onDelete) {
          Image(systemName: "minus.circle")
            .font(.body.weight(.medium))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .frame(width: 26)
        .help("Delete field")
      }

      if item.type == .object {
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Label("Nested fields", systemImage: "curlybraces")
              .font(.caption.weight(.semibold))
              .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button {
              item.children.append(JSONBuilderItem(key: "key", value: ""))
            } label: {
              Label("Add nested field", systemImage: "plus")
            }
            .buttonStyle(.borderless)
          }
          if item.children.isEmpty {
            Text("This object is empty")
              .font(.caption)
              .foregroundStyle(.tertiary)
              .padding(.leading, 24)
          } else {
            ForEach(item.children) { child in
              JSONBuilderItemEditor(
                item: childBinding(for: child.id),
                depth: depth + 1,
                onDelete: { removeChild(child.id) })
            }
          }
        }
        .padding(.leading, 32)
        .padding(.top, 2)
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 9)
    .background(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .fill(Color.primary.opacity(isHovered ? 0.08 : 0.045))
    )
    .overlay {
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .stroke(Color.primary.opacity(0.10), lineWidth: 1)
    }
    .onHover { isHovered = $0 }
  }

  @ViewBuilder
  private var valueEditor: some View {
    switch item.type {
    case .object:
      Label("Object", systemImage: "curlybraces")
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(width: 150, alignment: .leading)
    case .null:
      Text("Null")
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(width: 150, alignment: .leading)
    default:
      TextField("Value", text: $item.value)
        .textFieldStyle(.plain)
        .padding(.horizontal, 9)
        .frame(minWidth: 150, maxWidth: .infinity, minHeight: 32, alignment: .leading)
        .background(Color.primary.opacity(0.07))
        .clipShape(.rect(cornerRadius: 6))
    }
  }

  private func childBinding(for id: UUID) -> Binding<JSONBuilderItem> {
    Binding(
      get: {
        item.children.first(where: { $0.id == id })
          ?? JSONBuilderItem(id: id, key: "key", value: "")
      },
      set: { updated in
        guard let index = item.children.firstIndex(where: { $0.id == id }) else { return }
        item.children[index] = updated
      })
  }

  private func removeChild(_ id: UUID) {
    item.children.removeAll { $0.id == id }
  }
}

private struct JSONBuilderTypeSelector: View {
  @Binding var selection: JSONBuilderValueType
  @State private var isPresented = false
  @State private var hoveredType: JSONBuilderValueType?

  var body: some View {
    Button {
      isPresented.toggle()
    } label: {
      HStack(spacing: 8) {
        Text(LocalizedStringKey(selection.rawValue))
          .lineLimit(1)
        Spacer(minLength: 8)
        Image(systemName: "chevron.down")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
      }
      .frame(width: 124, height: 32, alignment: .leading)
      .padding(.horizontal, 9)
      .background(Color.primary.opacity(0.07))
      .overlay {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .stroke(Color.primary.opacity(0.12), lineWidth: 1)
      }
      .clipShape(.rect(cornerRadius: 6))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .popover(isPresented: $isPresented, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(JSONBuilderValueType.allCases, id: \.self) { type in
          Button {
            selection = type
            isPresented = false
          } label: {
            HStack(spacing: 8) {
              Text(LocalizedStringKey(type.rawValue))
              Spacer(minLength: 8)
              if selection == type {
                Image(systemName: "checkmark")
              }
            }
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .background(
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(hoveredType == type ? 0.08 : 0)))
          }
          .buttonStyle(.plain)
          .onHover { hoveredType = $0 ? type : nil }
        }
      }
      .padding(8)
      .frame(width: 170)
    }
  }
}
