import Foundation

public struct Environment: Codable, Hashable, Sendable {
  public var name: String
  public var values: [String: String]

  public init(name: String, values: [String: String] = [:]) {
    self.name = name
    self.values = values
  }
}

public struct WorkspaceManifest: Codable, Hashable, Sendable {
  public var schemaVersion: Int
  public var id: UUID
  public var name: String
  public var defaultEnvironment: String?
  public var collectionOrder: [String]
  public var requestOrder: [String]

  public init(
    schemaVersion: Int = 1, id: UUID = BiuID.uuidv7(), name: String,
    defaultEnvironment: String? = nil, collectionOrder: [String] = [],
    requestOrder: [String] = []
  ) {
    self.schemaVersion = schemaVersion
    self.id = id
    self.name = name
    self.defaultEnvironment = defaultEnvironment
    self.collectionOrder = collectionOrder
    self.requestOrder = requestOrder
  }
}
