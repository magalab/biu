import BiuCore
import SwiftUI

struct TimeAndIDDeveloperToolView: View {
  @State private var input = ""
  @State private var inspection: TimeInspection?
  @State private var generatedID = ""
  @State private var status: DeveloperStatusMessage?
  @State private var isError = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      DeveloperToolHeader(
        title: "Time & IDs",
        description: "Convert timestamps and generate identifiers for test data.",
        systemImage: "clock.arrow.circlepath")

      DeveloperToolControlBar {
        HStack(spacing: 10) {
          TextField("Unix seconds, milliseconds, or ISO 8601", text: $input)
            .textFieldStyle(.roundedBorder)
            .onSubmit(convert)
            .frame(maxWidth: 420)
          Button("Convert", systemImage: "arrow.triangle.2.circlepath", action: convert)
            .fixedSize(horizontal: true, vertical: false)
          Button("Use current time", systemImage: "clock", action: useCurrentTime)
            .fixedSize(horizontal: true, vertical: false)
        }
      }

      if let inspection {
        VStack(alignment: .leading, spacing: 8) {
          Text("Time values")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
          CopyableDeveloperValueRow(title: "Unix seconds", value: inspection.unixSeconds)
          CopyableDeveloperValueRow(title: "Unix milliseconds", value: inspection.unixMilliseconds)
          CopyableDeveloperValueRow(title: "ISO 8601", value: inspection.iso8601)
          Text(inspection.date, format: .dateTime.year().month().day().hour().minute().second())
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035))
        .overlay {
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .clipShape(.rect(cornerRadius: 12))
      }

      DeveloperToolControlBar {
        HStack(spacing: 8) {
          Button("UUID v4") {
            generatedID = TimeAndIDDeveloperTools.uuidV4()
          }
          .fixedSize(horizontal: true, vertical: false)
          Button("UUID v7") {
            generatedID = TimeAndIDDeveloperTools.uuidV7()
          }
          .fixedSize(horizontal: true, vertical: false)
          Button("ULID") {
            generatedID = TimeAndIDDeveloperTools.ulid()
          }
          .fixedSize(horizontal: true, vertical: false)
          if !generatedID.isEmpty {
            Divider()
              .frame(height: 18)
            CopyableDeveloperValueRow(title: "Generated", value: generatedID)
          }
        }
      }

      DeveloperStatusView(message: status, isError: isError)
      Spacer()
    }
    .padding(22)
  }

  private func convert() {
    do {
      inspection = try TimeAndIDDeveloperTools.inspect(input)
      status = .localized(DeveloperToolStrings.timeConverted)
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
    status = .localized(DeveloperToolStrings.usingCurrentTime)
    isError = false
  }
}
