import AppKit
import BiuCore
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class SQLiteLabLaunchState {
  private(set) var pendingURL: URL?
  private(set) var requestID = 0

  func requestOpen(at url: URL) {
    pendingURL = url
    requestID &+= 1
  }

  func takePendingURL() -> URL? {
    defer { pendingURL = nil }
    return pendingURL
  }
}

enum SQLiteDatabaseFileDialog {
  private static let supportedExtensions = ["db", "sqlite", "sqlite3"]

  static let contentTypes = supportedExtensions.compactMap {
    UTType(filenameExtension: $0)
  }

  @MainActor
  static func openPanel(locale: Locale) -> NSOpenPanel {
    let panel = NSOpenPanel()
    panel.title = String(localized: "Open SQLite database", locale: locale)
    panel.message = String(localized: "Choose a SQLite database file.", locale: locale)
    panel.canChooseDirectories = false
    panel.canChooseFiles = true
    panel.allowsMultipleSelection = false
    panel.allowedContentTypes = contentTypes
    return panel
  }

  static func defaultCopyFilename(for url: URL) -> String {
    let sourceExtension = url.pathExtension
    let copyExtension =
      supportedExtensions.contains(sourceExtension.lowercased())
      ? sourceExtension
      : "sqlite"
    return url.deletingPathExtension().lastPathComponent + "-copy." + copyExtension
  }
}

private struct SQLiteLabLaunchStateKey: EnvironmentKey {
  static let defaultValue: SQLiteLabLaunchState? = nil
}

extension EnvironmentValues {
  var sqliteLabLaunchState: SQLiteLabLaunchState? {
    get { self[SQLiteLabLaunchStateKey.self] }
    set { self[SQLiteLabLaunchStateKey.self] = newValue }
  }

  var developerToolsBridge: DeveloperToolsBridge? {
    get { self[DeveloperToolsBridgeKey.self] }
    set { self[DeveloperToolsBridgeKey.self] = newValue }
  }
}

@MainActor
@Observable
final class DeveloperToolsBridge {
  var onImportRequest: ((RequestDocument) -> Void)?
}

private struct DeveloperToolsBridgeKey: EnvironmentKey {
  static let defaultValue: DeveloperToolsBridge? = nil
}
