import BiuCore
import SwiftUI

struct ResponseDiffRequest: Identifiable {
  let id = UUID()
  let runs: [RunSummary]
}

struct ResponseDiffView: View {
  let runs: [RunSummary]
  let surface: Color
  let surfaceRaised: Color
  let accent: Color

  @SwiftUI.Environment(\.dismiss) private var dismiss
  @State private var baselineID: UUID?
  @State private var entries: [JSONDiffEntry] = []
  @State private var errorMessage: String?

  private var currentRun: RunSummary? { runs.first }

  private var baselineRuns: [RunSummary] {
    Array(runs.dropFirst())
  }

  private var baselineRun: RunSummary? {
    guard let baselineID else { return nil }
    return baselineRuns.first { $0.id == baselineID }
  }

  init(runs: [RunSummary], surface: Color, surfaceRaised: Color, accent: Color) {
    self.runs = runs
    self.surface = surface
    self.surfaceRaised = surfaceRaised
    self.accent = accent
    _baselineID = State(initialValue: runs.dropFirst().first?.id)
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        controls
        Divider()
        diffContent
      }
      .background(surface)
      .navigationTitle("Response Diff")
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
        }
      }
      .onAppear(perform: updateDiff)
      .onChange(of: baselineID) { _, _ in updateDiff() }
    }
    .frame(minWidth: 720, minHeight: 520)
  }

  private var controls: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top, spacing: 12) {
        runCard(title: "Current response", run: currentRun, tint: accent)
        Image(systemName: "arrow.left.arrow.right")
          .foregroundStyle(.secondary)
          .frame(maxHeight: .infinity)
        runCard(title: "Baseline", run: baselineRun, tint: .secondary)
      }

      if !baselineRuns.isEmpty {
        HStack(spacing: 10) {
          Text("Compare with")
            .font(.callout.weight(.medium))
          Picker("Compare with", selection: $baselineID) {
            ForEach(baselineRuns) { run in
              Text(runDescription(run)).tag(run.id as UUID?)
            }
          }
          .labelsHidden()
          .frame(minWidth: 260, alignment: .leading)
        }
      }
    }
    .padding(16)
    .background(surfaceRaised)
  }

  @ViewBuilder
  private var diffContent: some View {
    if let errorMessage {
      ContentUnavailableView(
        "Diff unavailable", systemImage: "exclamationmark.triangle",
        description: Text(verbatim: errorMessage))
    } else if currentRun == nil || baselineRun == nil {
      ContentUnavailableView(
        "No comparable JSON responses", systemImage: "doc.text.magnifyingglass",
        description: Text("Select a previous response to compare."))
    } else if entries.isEmpty {
      ContentUnavailableView(
        "No differences.", systemImage: "checkmark.circle",
        description: Text("Responses are identical."))
    } else {
      VStack(alignment: .leading, spacing: 0) {
        Text("Differences: \(entries.count)")
          .font(.callout.weight(.semibold))
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
        List(entries) { entry in
          diffRow(entry)
        }
        .listStyle(.inset)
      }
    }
  }

  private func runCard(title: LocalizedStringKey, run: RunSummary?, tint: Color) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(title)
        .font(.caption.weight(.semibold))
        .foregroundStyle(tint)
      if let run {
        Text(run.startedAt, style: .date)
          .font(.callout)
        Text(run.startedAt, style: .time)
          .font(.caption)
          .foregroundStyle(.secondary)
        HStack(spacing: 8) {
          Text(run.status.capitalized)
          if let environment = run.environment, !environment.isEmpty {
            Text(environment)
          }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
      } else {
        Text("No response body available.")
          .font(.callout)
          .foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(12)
    .background(surface)
    .clipShape(.rect(cornerRadius: 8))
  }

  private func diffRow(_ entry: JSONDiffEntry) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text(kindTitle(entry.kind))
          .font(.caption.weight(.semibold))
          .foregroundStyle(kindColor(entry.kind))
        Text(verbatim: entry.path)
          .font(.system(.callout, design: .monospaced))
          .textSelection(.enabled)
      }
      if let left = entry.left {
        valueRow(title: "Baseline", value: left, tint: .red)
      }
      if let right = entry.right {
        valueRow(title: "Current", value: right, tint: .green)
      }
    }
    .padding(.vertical, 5)
  }

  private func valueRow(title: LocalizedStringKey, value: String, tint: Color) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Text(title)
        .font(.caption)
        .foregroundStyle(tint)
        .frame(width: 72, alignment: .leading)
      Text(verbatim: value)
        .font(.system(.caption, design: .monospaced))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func updateDiff() {
    guard let currentBody = currentRun?.responseBody,
      let baselineBody = baselineRun?.responseBody
    else {
      entries = []
      errorMessage = nil
      return
    }
    do {
      entries = try JSONDeveloperTools.diff(baselineBody, currentBody)
      errorMessage = nil
    } catch {
      entries = []
      errorMessage = error.localizedDescription
    }
  }

  private func runDescription(_ run: RunSummary) -> String {
    let date = run.startedAt.formatted(date: .abbreviated, time: .shortened)
    if let environment = run.environment, !environment.isEmpty {
      return "\(date) · \(environment)"
    }
    return date
  }

  private func kindTitle(_ kind: JSONDiffKind) -> LocalizedStringKey {
    switch kind {
    case .added: return "Added"
    case .removed: return "Removed"
    case .changed: return "Changed"
    }
  }

  private func kindColor(_ kind: JSONDiffKind) -> Color {
    switch kind {
    case .added: return .green
    case .removed: return .red
    case .changed: return .orange
    }
  }
}
