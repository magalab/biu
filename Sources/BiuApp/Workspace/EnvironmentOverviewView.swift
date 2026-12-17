import BiuCore
import SwiftUI

struct EnvironmentOverviewView: View {
  let environmentNames: [String]
  @Binding var selectedEnvironmentName: String
  @Binding var variables: [VariableRow]
  let background: Color
  let surface: Color
  let surfaceRaised: Color
  let inputSurface: Color
  let dividerColor: Color
  let accent: Color
  let onCreateEnvironment: () -> Void
  let onDeleteEnvironment: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      Divider()
      if selectedEnvironmentName.isEmpty {
        VStack(spacing: 12) {
          Image(systemName: "globe")
            .font(.system(size: 34, weight: .medium))
            .foregroundStyle(accent)
          Text("No environment selected")
            .font(.headline)
          Text("Create an environment to keep base URLs and shared values outside requests.")
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
          Button(action: onCreateEnvironment) {
            Label("New environment", systemImage: "plus")
          }
          .buttonStyle(.borderedProminent)
          .tint(accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
      } else {
        VariableRowsEditor(
          rows: $variables,
          title: "Environment variables",
          note: "Values are used by the selected environment when a request is sent.",
          accent: accent,
          surface: surface,
          surfaceRaised: surfaceRaised,
          inputSurface: inputSurface,
          dividerColor: dividerColor)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(background)
  }

  private var header: some View {
    HStack(spacing: 14) {
      Image(systemName: "globe")
        .font(.system(size: 28, weight: .medium))
        .foregroundStyle(accent)
      VStack(alignment: .leading, spacing: 4) {
        Text(selectedEnvironmentName.isEmpty ? "Environment" : selectedEnvironmentName)
          .font(.title2.weight(.semibold))
        Text("Environment values can be reused across requests in this workspace.")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      Spacer(minLength: 16)
      EnvironmentSelector(
        names: environmentNames,
        selection: $selectedEnvironmentName,
        accent: accent,
        surface: surfaceRaised)
      Button(action: onCreateEnvironment) {
        Image(systemName: "plus")
      }
      .buttonStyle(.bordered)
      .help("New environment")
      if !environmentNames.isEmpty {
        Button(role: .destructive, action: onDeleteEnvironment) {
          Image(systemName: "trash")
        }
        .buttonStyle(.bordered)
        .help("Delete environment")
      }
    }
    .padding(24)
    .background(surface)
  }
}

struct EnvironmentSelector: View {
  let names: [String]
  @Binding var selection: String
  let accent: Color
  let surface: Color
  @State private var isPresented = false
  @State private var hoveredName: String?

  var body: some View {
    Button {
      guard !names.isEmpty else { return }
      isPresented.toggle()
    } label: {
      HStack(spacing: 8) {
        Text(selection.isEmpty ? "No environment selected" : selection)
          .lineLimit(1)
        Spacer(minLength: 8)
        Image(systemName: "chevron.down")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
      .padding(.horizontal, 10)
      .background(surface)
      .overlay {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .stroke(Color.primary.opacity(0.14), lineWidth: 1)
      }
      .clipShape(.rect(cornerRadius: 7))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .frame(width: 160, height: 28, alignment: .leading)
    .disabled(names.isEmpty)
    .opacity(names.isEmpty ? 0.7 : 1)
    .popover(isPresented: $isPresented, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(names, id: \.self) { name in
          Button {
            selection = name
            isPresented = false
          } label: {
            HStack(spacing: 8) {
              Text(name)
                .font(.callout)
                .lineLimit(1)
              Spacer(minLength: 8)
              if selection == name {
                Image(systemName: "checkmark")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(accent)
              }
            }
            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .background(
              RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.primary.opacity(hoveredName == name ? 0.08 : 0)))
          }
          .buttonStyle(.plain)
          .onHover { hoveredName = $0 ? name : nil }
        }
      }
      .padding(6)
      .frame(width: 150)
    }
  }
}
