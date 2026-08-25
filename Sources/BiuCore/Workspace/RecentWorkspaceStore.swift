import Foundation

public struct RecentWorkspace: Codable, Hashable, Identifiable, Sendable {
  public let path: String
  public var name: String
  public var lastOpenedAt: Date

  public var id: String { path }

  public init(path: String, name: String, lastOpenedAt: Date = .now) {
    self.path = path
    self.name = name
    self.lastOpenedAt = lastOpenedAt
  }
}

public struct RecentWorkspaceStore: Sendable {
  private let fileURL: URL
  private let maxEntries = 12

  public init(fileURL: URL? = nil) {
    self.fileURL = fileURL ?? Self.defaultURL()
  }

  public func load() -> [RecentWorkspace] {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard let data = try? Data(contentsOf: fileURL),
      let entries = try? decoder.decode([RecentWorkspace].self, from: data)
    else { return [] }
    return entries.filter { FileManager.default.fileExists(atPath: $0.path) }
  }

  public func record(root: URL, name: String) throws {
    let path = root.standardizedFileURL.path
    var entries = load()
    entries.removeAll { $0.path == path }
    entries.insert(RecentWorkspace(path: path, name: name), at: 0)
    entries = Array(entries.prefix(maxEntries))
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(entries)
    try FileManager.default.createDirectory(
      at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: fileURL, options: .atomic)
  }

  public func remove(_ entry: RecentWorkspace) throws {
    let entries = load().filter { $0.id != entry.id }
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    try encoder.encode(entries).write(to: fileURL, options: .atomic)
  }

  private static func defaultURL() -> URL {
    let applicationSupport =
      FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask
      ).first
      ?? FileManager.default.temporaryDirectory
    return applicationSupport.appendingPathComponent("Biu/recent-workspaces.json")
  }
}
