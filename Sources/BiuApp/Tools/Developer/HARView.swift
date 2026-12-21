import BiuCore
import SwiftUI
import UniformTypeIdentifiers

struct HARView: View {
  let onImportRequest: (RequestDocument) -> Void

  @State private var imported: HARImportResult?
  @State private var selectedEntryID: UUID?
  @State private var isFileImporterPresented = false
  @State private var showLikelyAPIOnly = true
  @State private var removeSensitiveFields = true
  @State private var isDropTargeted = false
  @State private var status: DeveloperStatusMessage?
  @State private var isError = false

  private var visibleEntries: [HARImportedRequest] {
    guard let imported else { return [] }
    return showLikelyAPIOnly ? imported.likelyAPIEntries : imported.entries
  }

  private var selectedEntry: HARImportedRequest? {
    guard let selectedEntryID else { return visibleEntries.first }
    return visibleEntries.first { $0.id == selectedEntryID }
  }

  private func displayedRequest(for entry: HARImportedRequest) -> RequestDocument {
    removeSensitiveFields ? entry.sanitizedRequest() : entry.request
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      ToolHeader(
        title: "Import HAR",
        description: "Preview a browser capture and import one API request into the workspace.",
        systemImage: "arrow.down.doc")

      ToolControlBar {
        HStack(spacing: 10) {
          Button("Choose HAR file…", systemImage: "folder", action: chooseFile)
            .buttonStyle(.borderedProminent)
            .fixedSize(horizontal: true, vertical: false)
          Button("Clear", systemImage: "trash", role: .destructive, action: clear)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(imported == nil)
          if let title = imported?.title, !title.isEmpty {
            Text(title)
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.middle)
          }
          Spacer(minLength: 12)
          Toggle("Likely API only", isOn: $showLikelyAPIOnly)
            .toggleStyle(.checkbox)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(imported == nil)
          Toggle("Remove sensitive fields", isOn: $removeSensitiveFields)
            .toggleStyle(.checkbox)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(imported == nil)
        }
      }

      if let imported {
        HStack(alignment: .top, spacing: 12) {
          entryList(imported)
          entryPreview
        }
      } else {
        Button(action: chooseFile) {
          VStack(spacing: 12) {
            ZStack {
              Circle()
                .fill(Color.primary.opacity(isDropTargeted ? 0.08 : 0.04))
                .frame(width: 56, height: 56)
              Image(systemName: "arrow.down.doc")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)
            }
            Text("No HAR file selected")
              .font(.headline)
              .foregroundStyle(.primary)
            Text("Choose a HAR file to preview captured browser requests.")
              .font(.callout)
              .foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(
            Color.primary.opacity(isDropTargeted ? 0.04 : 0.015),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
          )
          .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
              .strokeBorder(
                isDropTargeted ? Color.accentColor : Color.primary.opacity(0.14),
                style: StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 1, dash: [6, 5]))
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dropDestination(for: URL.self) { urls, _ in
          guard let url = urls.first else { return false }
          loadURL(url)
          return true
        } isTargeted: { targeted in
          isDropTargeted = targeted
        }
      }

      DeveloperStatusView(message: status, isError: isError)
    }
    .padding(20)
    .onChange(of: showLikelyAPIOnly) { _, _ in selectFirstVisibleEntry() }
    .fileImporter(
      isPresented: $isFileImporterPresented,
      allowedContentTypes: [.json, .data],
      allowsMultipleSelection: false
    ) { result in
      load(result)
    }
  }

  private func entryList(_ imported: HARImportResult) -> some View {
    ToolPanel {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text("Captured requests")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
          Spacer()
          Text("\(visibleEntries.count) / \(imported.entries.count)")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.tertiary)
        }

        if !imported.warnings.isEmpty {
          VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(imported.warnings.enumerated()), id: \.offset) { _, warning in
              Label(warning, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
            }
          }
        }

        if visibleEntries.isEmpty {
          ContentUnavailableView(
            "No matching requests",
            systemImage: "line.3.horizontal.decrease.circle",
            description: Text("Turn off the API filter to inspect all captured entries.")
          )
        } else {
          List(selection: $selectedEntryID) {
            ForEach(visibleEntries) { entry in
              let request = displayedRequest(for: entry)
              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                  Text(request.method.rawValue)
                    .font(.caption.weight(.bold).monospaced())
                    .foregroundStyle(.tint)
                  Text(request.name)
                    .lineLimit(1)
                  Spacer(minLength: 4)
                  if entry.containsSensitiveFields {
                    Image(systemName: "exclamationmark.shield")
                      .foregroundStyle(.orange)
                      .help("Contains sensitive fields")
                  }
                }
                Text(request.url)
                  .font(.caption.monospaced())
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
                  .truncationMode(.middle)
              }
              .padding(.vertical, 3)
              .tag(entry.id)
            }
          }
          .listStyle(.inset)
        }
      }
    }
    .frame(minWidth: 360, idealWidth: 410, maxWidth: 480)
  }

  @ViewBuilder
  private var entryPreview: some View {
    ToolPanel {
      if let entry = selectedEntry {
        let request = displayedRequest(for: entry)
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            Text("Request preview")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.secondary)
            Spacer()
            Button("Import request", systemImage: "square.and.arrow.down") {
              let request =
                removeSensitiveFields
                ? entry.sanitizedRequest()
                : entry.request
              onImportRequest(request)
            }
            .buttonStyle(.borderedProminent)
            .fixedSize(horizontal: true, vertical: false)
          }

          ScrollView {
            VStack(alignment: .leading, spacing: 8) {
              previewRow("Name", request.name)
              previewRow("Method", request.method.rawValue)
              previewRow("URL", request.url)
              if let resourceType = entry.resourceType, !resourceType.isEmpty {
                previewRow("Resource type", resourceType)
              }
              if let status = entry.responseStatus {
                previewRow("Response", String(status))
              }
              if let mimeType = entry.responseMimeType, !mimeType.isEmpty {
                previewRow("Response type", mimeType)
              }
              previewRow("Headers", "\(request.headers.count)")
              previewRow("Body", bodyDescription(request.body))
              if entry.containsSensitiveFields {
                Label(
                  removeSensitiveFields
                    ? "Sensitive headers, credentials, and obvious form fields will be removed or disabled."
                    : "This request contains captured credentials or other sensitive fields.",
                  systemImage: removeSensitiveFields ? "checkmark.shield" : "exclamationmark.shield"
                )
                .font(.callout)
                .foregroundStyle(removeSensitiveFields ? .green : .orange)
                .padding(.top, 4)
              }
              if !entry.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                  Text("Import warnings")
                    .font(.subheadline.weight(.semibold))
                  ForEach(Array(entry.warnings.enumerated()), id: \.offset) { _, warning in
                    Label(warning, systemImage: "exclamationmark.triangle")
                      .font(.callout)
                      .foregroundStyle(.orange)
                  }
                }
                .padding(.top, 6)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
          }
        }
      } else {
        ContentUnavailableView(
          "No request selected",
          systemImage: "arrow.down.doc",
          description: Text("Select a captured request to inspect it.")
        )
      }
    }
  }

  private func chooseFile() {
    isFileImporterPresented = true
  }

  private func load(_ result: Result<[URL], Error>) {
    do {
      guard let url = try result.get().first else { return }
      loadURL(url)
    } catch {
      imported = nil
      selectedEntryID = nil
      status = .verbatim(error.localizedDescription)
      isError = true
    }
  }

  private func loadURL(_ url: URL) {
    do {
      let hasAccess = url.startAccessingSecurityScopedResource()
      defer {
        if hasAccess { url.stopAccessingSecurityScopedResource() }
      }
      imported = try HARImporter.parse(Data(contentsOf: url))
      selectFirstVisibleEntry()
      status = .verbatim("Loaded \(url.lastPathComponent).")
      isError = false
    } catch {
      imported = nil
      selectedEntryID = nil
      status = .verbatim(error.localizedDescription)
      isError = true
    }
  }

  private func clear() {
    imported = nil
    selectedEntryID = nil
    status = nil
    isError = false
  }

  private func selectFirstVisibleEntry() {
    guard let selectedEntryID, visibleEntries.contains(where: { $0.id == selectedEntryID }) else {
      self.selectedEntryID = visibleEntries.first?.id
      return
    }
  }

  private func previewRow(_ title: LocalizedStringKey, _ value: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Text(title)
        .foregroundStyle(.secondary)
        .frame(width: 100, alignment: .leading)
      Text(value)
        .font(.system(.body, design: .monospaced))
        .textSelection(.enabled)
        .lineLimit(3)
        .truncationMode(.middle)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func bodyDescription(_ body: RequestBody) -> String {
    switch body {
    case .none: return "None"
    case .json(let value): return "JSON (\(value.utf8.count) bytes)"
    case .form(let fields): return "Form (\(fields.count) fields)"
    case .multipart(let parts): return "Multipart (\(parts.count) parts)"
    }
  }
}
