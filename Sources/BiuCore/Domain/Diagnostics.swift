import OSLog

public enum BiuLogCategory: String, CaseIterable, Sendable {
  case workspace
  case execution
  case http
  case sse
  case websocket
  case grpc
  case secrets
  case importCategory = "import"
}

public struct BiuLogger: Sendable {
  private let logger: Logger

  public init(category: BiuLogCategory) {
    logger = Logger(subsystem: "dev.biu.api-client", category: category.rawValue)
  }

  public func debug(_ message: String, secrets: [String] = []) {
    logger.debug("\(Self.sanitize(message, secrets: secrets), privacy: .private)")
  }

  public func info(_ message: String, secrets: [String] = []) {
    logger.info("\(Self.sanitize(message, secrets: secrets), privacy: .private)")
  }

  public func error(_ message: String, secrets: [String] = []) {
    logger.error("\(Self.sanitize(message, secrets: secrets), privacy: .private)")
  }

  public static func sanitize(_ message: String, secrets: [String] = []) -> String {
    Redactor().redact(message, secrets: secrets)
  }
}
