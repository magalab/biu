import BiuCore
import SwiftUI

struct TimeAndIDView: View {
  @State private var input = ""
  @State private var inspection: TimeInspection?
  @State private var uuidV4 = TimeAndIDDeveloperTools.uuidV4()
  @State private var uuidV7 = TimeAndIDDeveloperTools.uuidV7()
  @State private var ulid = TimeAndIDDeveloperTools.ulid()
  @State private var status: DeveloperStatusMessage?
  @State private var isError = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        ToolHeader(
          title: "Time & IDs",
          description: "Convert timestamps and generate identifiers for test data.",
          systemImage: "clock.arrow.circlepath")

        ToolControlBar {
          HStack(spacing: 10) {
            TextField("Unix seconds, milliseconds, or ISO 8601", text: $input)
              .textFieldStyle(.roundedBorder)
              .onSubmit(convert)
              .frame(maxWidth: 420)
            Button("Convert", systemImage: "arrow.triangle.2.circlepath", action: convert)
              .fixedSize(horizontal: true, vertical: false)
            Button("Use current time", systemImage: "clock", action: useCurrentTime)
              .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 0)
          }
        }

        if let inspection {
          VStack(alignment: .leading, spacing: 10) {
            HStack {
              Text("Time values")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
              Spacer()
              Text(inspection.date, format: .dateTime.year().month().day().hour().minute().second())
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            Divider()
            CopyableDeveloperValueRow(title: "Unix seconds", value: inspection.unixSeconds)
            CopyableDeveloperValueRow(
              title: "Unix milliseconds", value: inspection.unixMilliseconds)
            CopyableDeveloperValueRow(title: "ISO 8601", value: inspection.iso8601)
          }
          .padding(14)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(
            Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 10, style: .continuous)
          )
          .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .stroke(Color.primary.opacity(0.08), lineWidth: 1)
          }
        }

        VStack(alignment: .leading, spacing: 10) {
          HStack {
            Text("Generated")
              .font(.caption.weight(.semibold))
              .foregroundStyle(.secondary)
            Spacer()
            Button {
              regenerateAllIDs()
            } label: {
              Label("Refresh", systemImage: "arrow.clockwise")
                .font(.caption)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
          }
          Divider()
          idRow(title: "UUID v4", value: uuidV4) {
            uuidV4 = TimeAndIDDeveloperTools.uuidV4()
          }
          idRow(title: "UUID v7", value: uuidV7) {
            uuidV7 = TimeAndIDDeveloperTools.uuidV7()
          }
          idRow(title: "ULID", value: ulid) {
            ulid = TimeAndIDDeveloperTools.ulid()
          }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        }

        DeveloperStatusView(message: status, isError: isError)
      }
      .padding(20)
    }
    .onAppear {
      if inspection == nil {
        useCurrentTime()
      }
    }
    .onChange(of: input) { _, newValue in
      let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else {
        inspection = nil
        status = nil
        isError = false
        return
      }
      if let parsed = try? TimeAndIDDeveloperTools.inspect(trimmed) {
        inspection = parsed
        isError = false
        status = nil
      }
    }
  }

  private func idRow(
    title: LocalizedStringKey, value: String, onRegenerate: @escaping () -> Void
  ) -> some View {
    HStack(spacing: 8) {
      CopyableDeveloperValueRow(title: title, value: value)
      Button(action: onRegenerate) {
        Image(systemName: "arrow.clockwise")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      .buttonStyle(.borderless)
      .help("Refresh")
    }
  }

  private func regenerateAllIDs() {
    uuidV4 = TimeAndIDDeveloperTools.uuidV4()
    uuidV7 = TimeAndIDDeveloperTools.uuidV7()
    ulid = TimeAndIDDeveloperTools.ulid()
  }

  private func convert() {
    do {
      inspection = try TimeAndIDDeveloperTools.inspect(input)
      status = .localized(ToolStrings.timeConverted)
      isError = false
    } catch {
      inspection = nil
      status = .verbatim(error.localizedDescription)
      isError = true
    }
  }

  private func useCurrentTime() {
    let current = TimeAndIDDeveloperTools.now()
    input = current.unixMilliseconds
    inspection = current
    status = .localized(ToolStrings.usingCurrentTime)
    isError = false
  }
}
