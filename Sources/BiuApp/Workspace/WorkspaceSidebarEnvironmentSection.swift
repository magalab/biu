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
    HStack(spacing: 6) {
      Button {
        selection = .environment(environmentName)
      } label: {
        Image(systemName: "globe")
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(isSelected ? accent : .secondary)
          .frame(width: 24, height: 24)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help("Environment")
      .accessibilityLabel("Environment")

      if environmentNames.isEmpty {
        Button {
          selection = .environment(environmentName)
        } label: {
          Text("No environment")
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      } else {
        environmentPicker
      }

      environmentActionsMenu
    }
    .padding(.horizontal, 4)
    .padding(.vertical, 3)
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
    .background(
      RoundedRectangle(cornerRadius: 7, style: .continuous)
        .fill(
          isSelected
            ? accent.opacity(0.14)
            : Color.primary.opacity(isEnvironmentHovered ? hoverOpacity : 0))
    )
    .onHover { isEnvironmentHovered = $0 }
  }

  private var environmentPicker: some View {
    Button {
      isEnvironmentMenuPresented.toggle()
    } label: {
      HStack(spacing: 6) {
        Text(environmentName)
          .lineLimit(1)
          .truncationMode(.tail)
        Spacer(minLength: 4)
        Image(systemName: "chevron.up.chevron.down")
          .font(.system(size: 9, weight: .semibold))
          .foregroundStyle(.secondary)
      }
      .font(.callout.weight(.medium))
      .padding(.horizontal, 8)
      .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
      .background(environmentControlSurface)
      .overlay {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .stroke(Color.primary.opacity(0.10), lineWidth: 1)
      }
      .clipShape(.rect(cornerRadius: 6, style: .continuous))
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
                .font(.callout)
                .lineLimit(1)
              Spacer(minLength: 8)
              if environmentName == name {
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
                .fill(Color.primary.opacity(hoveredEnvironmentName == name ? 0.08 : 0)))
          }
          .buttonStyle(.plain)
          .onHover { isHovered in
            hoveredEnvironmentName = isHovered ? name : nil
          }
        }
      }
      .padding(6)
      .frame(width: 140)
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
