import SwiftUI

struct NewEnvironmentDialog: View {
  @Binding var isPresented: Bool
  @Binding var name: String
  let accent: Color
  let surfaceRaised: Color
  let inputSurface: Color
  let borderColor: Color
  let onCreate: () -> Void

  @FocusState private var isNameFocused: Bool

  private var canCreate: Bool {
    !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    dialogBackdrop {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top, spacing: 12) {
          Image(systemName: "globe.badge.chevron.backward")
            .font(.title2.weight(.semibold))
            .foregroundStyle(accent)
            .frame(width: 34, height: 34)
            .background(accent.opacity(0.13))
            .clipShape(.rect(cornerRadius: 9))

          VStack(alignment: .leading, spacing: 4) {
            Text("Create environment")
              .font(.title3.weight(.semibold))
            Text("Create a workspace-local environment for shared request values.")
              .font(.callout)
              .foregroundStyle(.secondary)
          }

          Spacer(minLength: 12)

          Button {
            isPresented = false
          } label: {
            Image(systemName: "xmark")
              .font(.caption.weight(.bold))
              .frame(width: 26, height: 26)
          }
          .buttonStyle(.borderless)
          .foregroundStyle(.secondary)
          .accessibilityLabel("Cancel")
        }

        VStack(alignment: .leading, spacing: 7) {
          Text("Environment name")
            .font(.subheadline.weight(.medium))
          TextField("e.g. dev", text: $name)
            .textFieldStyle(.plain)
            .padding(.horizontal, 11)
            .frame(height: 36)
            .background(inputSurface)
            .overlay { RoundedRectangle(cornerRadius: 8).stroke(borderColor) }
            .clipShape(.rect(cornerRadius: 8))
            .focused($isNameFocused)
            .onSubmit {
              if canCreate { onCreate() }
            }
          Text("Saved to environments/<name>.toml in the current workspace.")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.top, 22)

        HStack {
          Spacer()
          Button("Cancel") {
            isPresented = false
          }
          .buttonStyle(.bordered)
          Button("Create") {
            onCreate()
          }
          .buttonStyle(.borderedProminent)
          .tint(accent)
          .disabled(!canCreate)
        }
        .padding(.top, 24)
      }
      .padding(22)
      .frame(width: 470)
      .background(surfaceRaised)
      .overlay { RoundedRectangle(cornerRadius: 14).stroke(borderColor) }
      .clipShape(.rect(cornerRadius: 14))
      .shadow(color: .black.opacity(0.28), radius: 24, y: 10)
    }
    .onAppear { isNameFocused = true }
  }
}

struct DeleteEnvironmentDialog: View {
  @Binding var isPresented: Bool
  let name: String
  let surfaceRaised: Color
  let borderColor: Color
  let onDelete: () -> Void

  var body: some View {
    dialogBackdrop {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 12) {
          Image(systemName: "trash.circle.fill")
            .font(.title2)
            .foregroundStyle(.red)
          Text("Delete environment")
            .font(.title3.weight(.semibold))
          Spacer()
          Button {
            isPresented = false
          } label: {
            Image(systemName: "xmark")
              .font(.caption.weight(.bold))
              .frame(width: 26, height: 26)
          }
          .buttonStyle(.borderless)
          .foregroundStyle(.secondary)
          .accessibilityLabel("Cancel")
        }

        HStack(spacing: 6) {
          Text("Environment")
            .foregroundStyle(.secondary)
          Text(name)
            .fontWeight(.semibold)
        }
        .font(.headline)
        .padding(.top, 24)
        Text("Its TOML file and any unsaved values will be removed. This action cannot be undone.")
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, 7)

        HStack {
          Spacer()
          Button("Cancel") {
            isPresented = false
          }
          .buttonStyle(.bordered)
          Button("Delete", role: .destructive) {
            onDelete()
          }
          .buttonStyle(.borderedProminent)
          .tint(.red)
        }
        .padding(.top, 24)
      }
      .padding(22)
      .frame(width: 470)
      .background(surfaceRaised)
      .overlay { RoundedRectangle(cornerRadius: 14).stroke(borderColor) }
      .clipShape(.rect(cornerRadius: 14))
      .shadow(color: .black.opacity(0.28), radius: 24, y: 10)
    }
  }
}

extension View {
  fileprivate func dialogBackdrop<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    ZStack {
      Color.black.opacity(0.34)
        .ignoresSafeArea()
      content()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
