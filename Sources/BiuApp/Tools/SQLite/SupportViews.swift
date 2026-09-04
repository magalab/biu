import AppKit
import BiuCore
import SwiftUI

@MainActor
final class SQLiteWindowCloseController: NSObject, NSWindowDelegate {
  private var hasUnsavedChanges = false
  private var requestClose: (() -> Void)?
  private weak var window: NSWindow?
  nonisolated(unsafe) private weak var originalDelegate: NSWindowDelegate?

  func configure(hasUnsavedChanges: Bool, requestClose: @escaping () -> Void) {
    self.hasUnsavedChanges = hasUnsavedChanges
    self.requestClose = requestClose
  }

  func attach(to window: NSWindow) {
    if self.window !== window {
      detach()
      self.window = window
      originalDelegate = window.delegate
    } else if window.delegate !== self {
      originalDelegate = window.delegate
    }
    window.delegate = self
  }

  func detach() {
    if let window, window.delegate === self {
      window.delegate = originalDelegate
    }
    window = nil
    originalDelegate = nil
    requestClose = nil
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if hasUnsavedChanges {
      requestClose?()
      return false
    }
    return originalDelegate?.windowShouldClose?(sender) ?? true
  }

  override func responds(to aSelector: Selector!) -> Bool {
    if aSelector == #selector(NSWindowDelegate.windowShouldClose(_:)) {
      return true
    }
    return originalDelegate?.responds(to: aSelector) == true || super.responds(to: aSelector)
  }

  override func forwardingTarget(for aSelector: Selector!) -> Any? {
    if aSelector == #selector(NSWindowDelegate.windowShouldClose(_:)) {
      return nil
    }
    return originalDelegate
  }
}

struct SQLiteWindowCloseInterceptor: NSViewRepresentable {
  let controller: SQLiteWindowCloseController
  let hasUnsavedChanges: Bool
  let requestClose: () -> Void

  func makeCoordinator() -> SQLiteWindowCloseController {
    controller
  }

  func makeNSView(context: Context) -> SQLiteWindowResolvingView {
    SQLiteWindowResolvingView { window in
      context.coordinator.attach(to: window)
    }
  }

  func updateNSView(_ nsView: SQLiteWindowResolvingView, context: Context) {
    context.coordinator.configure(
      hasUnsavedChanges: hasUnsavedChanges,
      requestClose: requestClose)
    SQLiteWindowCloseCoordinator.shared.update(
      hasPendingChanges: hasUnsavedChanges,
      requestClose: requestClose)
    if let window = nsView.window {
      context.coordinator.attach(to: window)
    }
  }

  static func dismantleNSView(
    _ nsView: SQLiteWindowResolvingView,
    coordinator: SQLiteWindowCloseController
  ) {
    coordinator.detach()
    SQLiteWindowCloseCoordinator.shared.clear()
  }
}

final class SQLiteWindowResolvingView: NSView {
  private let onResolve: (NSWindow) -> Void

  init(onResolve: @escaping (NSWindow) -> Void) {
    self.onResolve = onResolve
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if let window { onResolve(window) }
  }
}

enum SQLiteSchemaDeletion {
  case column(SQLiteColumnInfo)
  case index(SQLiteIndexInfo)

  func confirmationMessage(locale: Locale) -> String {
    switch self {
    case .column(let column):
      return String(
        format: String(localized: "Delete field \"%@\"? This cannot be undone.", locale: locale),
        column.name)
    case .index(let index):
      return String(
        format: String(localized: "Delete index \"%@\"? This cannot be undone.", locale: locale),
        index.name)
    }
  }
}

struct SQLiteEmptyState: View {
  let openAction: () -> Void

  var body: some View {
    VStack(spacing: 14) {
      Image(systemName: "cylinder.split.1x2")
        .font(.system(size: 38, weight: .medium))
        .foregroundStyle(.tint)
      Text("No SQLite database open")
        .font(.title2.weight(.semibold))
      Text("Open a .db, .sqlite, or .sqlite3 file to browse its schema and run SQL.")
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
      Button("Open SQLite database", action: openAction)
        .buttonStyle(.borderedProminent)
      Text("The database opens in direct edit mode. You can switch to read-only at any time.")
        .font(.caption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
    .frame(maxWidth: 440)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(24)
  }
}

struct SQLiteWorkspacePicker: View {
  @Binding var selection: SQLiteDetailTab
  let selectedObject: SQLiteSchemaObject?

  var body: some View {
    Picker("View", selection: $selection) {
      Text("Structure").tag(SQLiteDetailTab.structure)
      Text("Data")
        .tag(SQLiteDetailTab.tableData)
        .disabled(selectedObject?.kind != .table && selectedObject?.kind != .view)
      Text("Triggers")
        .tag(SQLiteDetailTab.triggers)
        .disabled(selectedObject?.kind != .table)
      Text("Info")
        .tag(SQLiteDetailTab.info)
        .disabled(selectedObject == nil)
      Text("SQL query").tag(SQLiteDetailTab.query)
    }
    .pickerStyle(.segmented)
    .labelsHidden()
    .frame(width: 500)
  }
}
