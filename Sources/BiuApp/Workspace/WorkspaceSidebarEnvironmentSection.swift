import BiuCore
import SwiftUI

enum SidebarEnvironmentSelection {
  static func updatedSelection(
    _ selection: SidebarSelection?, oldName: String, newName: String
  ) -> SidebarSelection? {
    selection == .environment(oldName) ? .environment(newName) : selection
  }
}

/// Renders the environment node in the workspace sidebar.
///
/// The picker and its actions have their own transient hover/popover state, so keeping them
/// together prevents the main sidebar list from owning unrelated presentation details.
struct WorkspaceSidebarEnvironmentSection: View {
  @Binding var environmentName: String
  @Binding var selection: SidebarSelection?
  let environmentNames: [String]
  let accent: Color
  let treeIndent: CGFloat
  let onCreateEnvironment: () -> Void
  let onDeleteEnvironment: () -> Void

  @SwiftUI.Environment(\.colorScheme) private var colorScheme
  @State private var isEnvironmentHovered = false
  @State private var isEnvironmentMenuPresented = false
  @State private var hoveredEnvironmentName: String?

  init(
    environmentName: Binding<String>,
    selection: Binding<SidebarSelection?>,
    environmentNames: [String],
    accent: Color,
    treeIndent: CGFloat,
    onCreateEnvironment: @escaping () -> Void,
    onDeleteEnvironment: @escaping () -> Void
  ) {
    self._environmentName = environmentName
    self._selection = selection
    self.environmentNames = environmentNames
    self.accent = accent
    self.treeIndent = treeIndent
    self.onCreateEnvironment = onCreateEnvironment
    self.onDeleteEnvironment = onDeleteEnvironment
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 6) {
        Button {
          selection = .environment(environmentName)
        } label: {
          Label("Environment", systemImage: "globe")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        Spacer(minLength: 4)
        environmentActionsMenu
      }
      if environmentNames.isEmpty {
        Text("No environment selected")
          .font(.callout)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        environmentPicker
      }
    }
    .padding(.leading, treeIndent + 4)
    .padding(.trailing, 4)
    .padding(.vertical, 6)
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
    .background(
      RoundedRectangle(cornerRadius: 6, style: .continuous)
        .fill(
          isSelected
            ? accent.opacity(0.18)
            : Color.primary.opacity(isEnvironmentHovered ? hoverOpacity : 0))
    )
    .onHover { isEnvironmentHovered = $0 }
    .tag(SidebarSelection.environment(environmentName))
  }

  private var environmentPicker: some View {
    Button {
      isEnvironmentMenuPresented.toggle()
    } label: {
      HStack(spacing: 8) {
        Text(environmentName)
          .lineLimit(1)
        Spacer(minLength: 4)
        Image(systemName: "chevron.down")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
      }
      .font(.body.weight(.medium))
      .padding(.horizontal, 10)
      .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
      .background(environmentControlSurface)
      .overlay {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
          .stroke(Color.primary.opacity(0.14), lineWidth: 1)
      }
      .clipShape(.rect(cornerRadius: 7))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Environment")
    .accessibilityValue(environmentName)
    .popover(isPresented: $isEnvironmentMenuPresented, arrowEdge: .trailing) {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(environmentNames, id: \.self) { name in
          Button {
            let updatedSelection = SidebarEnvironmentSelection.updatedSelection(
              selection, oldName: environmentName, newName: name)
            environmentName = name
            selection = updatedSelection
            isEnvironmentMenuPresented = false
          } label: {
            HStack(spacing: 8) {
              Text(name)
                .lineLimit(1)
              Spacer(minLength: 4)
              if environmentName == name {
                Image(systemName: "checkmark")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(accent)
              }
            }
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .background(
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(hoveredEnvironmentName == name ? 0.08 : 0)))
          }
          .buttonStyle(.plain)
          .onHover { isHovered in
            hoveredEnvironmentName = isHovered ? name : nil
          }
        }
      }
      .padding(8)
      .frame(width: 190)
    }
  }

  private var environmentActionsMenu: some View {
    Menu {
      Button {
        onCreateEnvironment()
      } label: {
        Label("New environment", systemImage: "plus")
      }
      if !environmentNames.isEmpty {
        Divider()
        Button(role: .destructive) {
          onDeleteEnvironment()
        } label: {
          Label("Delete environment", systemImage: "trash")
        }
      }
    } label: {
      Image(systemName: "ellipsis")
        .font(.system(size: 12, weight: .semibold))
        .frame(width: 24, height: 24)
        .contentShape(Rectangle())
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .tint(sidebarControlColor)
    .foregroundStyle(sidebarControlColor)
    .frame(width: 24, height: 24)
    .help("Environment actions")
  }

  private var sidebarControlColor: Color {
    colorScheme == .dark ? .white : .black
  }

  private var isSelected: Bool {
    selection == .environment(environmentName)
  }

  private var environmentControlSurface: Color {
    colorScheme == .dark ? Color.white.opacity(0.13) : Color.white
  }

  private var hoverOpacity: Double {
    colorScheme == .dark ? 0.08 : 0.06
  }
}
