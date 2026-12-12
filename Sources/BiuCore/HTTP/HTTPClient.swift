import Foundation

public struct HTTPProxyConfiguration: Sendable, Equatable {
  public let host: String
  public let port: Int

  public init(host: String, port: Int) {
    self.host = host
    self.port = port
  }
}

// NSLock protects cookie snapshots shared by sequential and concurrent runs in one session.
public final class CookieJar: @unchecked Sendable {
  private let lock = NSLock()
  private var cookies: [HTTPCookie]

  public init(cookies: [HTTPCookie] = []) { self.cookies = cookies }

  public func cookies(for url: URL) -> [HTTPCookie] {
    lock.lock()
    defer { lock.unlock() }
    purgeExpiredCookiesLocked()
    return cookies.filter { cookie in
      guard let host = url.host?.lowercased() else { return false }
      let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        .lowercased()
      let matchesDomain = host == domain || host.hasSuffix(".\(domain)")
      let path = cookie.path.isEmpty ? "/" : cookie.path
      let matchesScheme =
        !cookie.isSecure || ["https", "wss"].contains(url.scheme?.lowercased() ?? "")
      let requestPath = url.path.isEmpty ? "/" : url.path
      let matchesPath =
        path == "/" || requestPath == path
        || requestPath.hasPrefix(path.hasSuffix("/") ? path : path + "/")
      return matchesDomain && matchesScheme && matchesPath
    }
  }

  public func header(for url: URL) -> String? {
    let matches = cookies(for: url)
    guard !matches.isEmpty else { return nil }
    return matches.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
  }

  public func merge(responseHeaders: [String: String], for url: URL) {
    merge(
      responseHeaders: responseHeaders.map { HTTPHeader(name: $0.key, value: $0.value) }, for: url)
  }

  public func merge(responseHeaders: [HTTPHeader], for url: URL) {
    let parsed = responseHeaders.filter {
      $0.name.caseInsensitiveCompare("Set-Cookie") == .orderedSame
    }.flatMap { header in
      HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header.value], for: url)
    }
    guard !parsed.isEmpty else { return }
    lock.lock()
    defer { lock.unlock() }
    purgeExpiredCookiesLocked()
    for cookie in parsed {
      cookies.removeAll {
        $0.name == cookie.name && $0.domain == cookie.domain && $0.path == cookie.path
      }
      if cookie.expiresDate.map({ $0 > .now }) ?? true { cookies.append(cookie) }
    }
  }

  public func snapshot() -> [HTTPCookie] {
    lock.lock()
    defer { lock.unlock() }
    purgeExpiredCookiesLocked()
    return cookies
  }

  public func snapshotNames() -> [String] {
    snapshot().map(\.name).sorted()
  }

  private func purgeExpiredCookiesLocked() {
    let now = Date.now
    cookies.removeAll { cookie in
      cookie.expiresDate.map { $0 <= now } ?? false
    }
  }
}

public struct HTTPHeader: Sendable, Hashable {
  public let name: String
  public let value: String

  public init(name: String, value: String) {
    self.name = name
    self.value = value
  }
}

public struct HTTPResponse: Sendable {
  public let statusCode: Int
  public let headers: [String: String]
  public let headerFields: [HTTPHeader]
  public let body: Data
  public let totalBytes: Int
  public let duration: Duration
  public let isTruncated: Bool
  public let fullResponseURL: URL?

  public var errorCategory: BiuErrorCategory? {
    (200..<400).contains(statusCode) ? nil : .http
  }

  public init(
    statusCode: Int, headers: [String: String], body: Data, duration: Duration,
    isTruncated: Bool = false, fullResponseURL: URL? = nil, totalBytes: Int? = nil,
    headerFields: [HTTPHeader]? = nil
  ) {
    self.statusCode = statusCode
    self.headers = headers
    self.headerFields = headerFields ?? headers.map { HTTPHeader(name: $0.key, value: $0.value) }
    self.body = body
    self.totalBytes = totalBytes ?? body.count
    self.duration = duration
    self.isTruncated = isTruncated
    self.fullResponseURL = fullResponseURL
  }
}

public struct HTTPClient: Sendable {
  public var timeout: TimeInterval
  public var maxResponseBytes: Int
  public var fullResponseURL: URL?
  public var mediaResponseDirectory: URL?
  private let managedSession: ManagedURLSession
  private var session: URLSession { managedSession.session }
  private let cookieJar: CookieJar?
  private let proxyConfigured: Bool

  public init(
    timeout: TimeInterval = 30, maxResponseBytes: Int = 10 * 1024 * 1024,
    session: URLSession? = nil, configuration: URLSessionConfiguration? = nil,
    cookieJar: CookieJar? = nil, proxy: HTTPProxyConfiguration? = nil,
    fullResponseURL: URL? = nil, mediaResponseDirectory: URL? = nil
  ) {
    self.timeout = timeout
    self.maxResponseBytes = max(0, maxResponseBytes)
    self.fullResponseURL = fullResponseURL
    self.mediaResponseDirectory = mediaResponseDirectory
    self.cookieJar = cookieJar
    self.proxyConfigured = proxy != nil
    self.managedSession = HTTPTransportSupport.makeManagedSession(
      session: session, configuration: configuration, cookieJar: cookieJar, proxy: proxy)
  }

  public func send(_ request: PreparedRequest) async throws -> HTTPResponse {
    let logger = BiuLogger(category: .http)
    logger.debug("request started")
    let urlRequest = try HTTPTransportSupport.makeURLRequest(
      from: request, timeout: timeout, cookieJar: cookieJar)
    let started = ContinuousClock.now
    do {
      let (bytes, response) = try await session.bytes(for: urlRequest)
      guard let http = response as? HTTPURLResponse else {
        throw BiuError.transport("Response was not HTTP")
      }
      let headerFields = HTTPTransportSupport.headerFields(from: http)
      var headers: [String: String] = [:]
      for field in headerFields { headers[field.name] = field.value }
      cookieJar?.merge(responseHeaders: headerFields, for: http.url ?? request.url)
      var data = Data()
      data.reserveCapacity(min(maxResponseBytes, 64 * 1024))
      let responseFileURL: URL?
      if let fullResponseURL {
        responseFileURL = fullResponseURL
      } else if let mediaResponseDirectory,
        let fileExtension = Self.mediaFileExtension(from: headers)
      {
        responseFileURL = mediaResponseDirectory.appendingPathComponent(
          "\(UUID().uuidString).\(fileExtension)")
      } else {
        responseFileURL = nil
      }
      let fileHandle: FileHandle?
      if let responseFileURL {
        try FileManager.default.createDirectory(
          at: responseFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: responseFileURL.path, contents: nil)
        fileHandle = try FileHandle(forWritingTo: responseFileURL)
      } else {
        fileHandle = nil
      }
      var fileBuffer = Data()
      fileBuffer.reserveCapacity(64 * 1024)
      var responseCompleted = false
      defer {
        if let fileHandle, !fileBuffer.isEmpty {
          try? fileHandle.write(contentsOf: fileBuffer)
        }
        try? fileHandle?.close()
        // Keep bytes already received when the caller explicitly cancelled. This makes
        // “Save full response” useful for an interrupted capture. Other failures still
        // discard the incomplete temporary file.
        if !responseCompleted, !Task.isCancelled, let responseFileURL {
          try? FileManager.default.removeItem(at: responseFileURL)
        }
      }
      var totalBytes = 0
      for try await byte in bytes {
        totalBytes += 1
        if data.count < maxResponseBytes { data.append(byte) }
        if let fileHandle {
          fileBuffer.append(byte)
          if fileBuffer.count >= 64 * 1024 {
            try fileHandle.write(contentsOf: fileBuffer)
            fileBuffer.removeAll(keepingCapacity: true)
          }
        }
      }
      if let fileHandle, !fileBuffer.isEmpty {
        try fileHandle.write(contentsOf: fileBuffer)
        fileBuffer.removeAll(keepingCapacity: true)
      }
      logger.info("response completed: \(http.statusCode), \(totalBytes) bytes")
      responseCompleted = true
      return HTTPResponse(
        statusCode: http.statusCode, headers: headers, body: data,
        duration: started.duration(to: .now),
        isTruncated: totalBytes > data.count, fullResponseURL: responseFileURL,
        totalBytes: totalBytes, headerFields: headerFields)
    } catch is CancellationError {
      logger.info("request cancelled")
      throw CancellationError()
    } catch let error as URLError where error.code == .cancelled {
      throw CancellationError()
    } catch let error as URLError {
      let category = HTTPTransportSupport.category(
        for: error.code, proxyConfigured: proxyConfigured)
      logger.error("\(category.rawValue) error")
      throw BiuError.classified(category, error.localizedDescription)
    } catch let error as BiuError {
      logger.error("transport error")
      throw error
    } catch {
      logger.error("transport error")
      throw BiuError.transport(error.localizedDescription)
    }
  }

  private static func mediaFileExtension(from headers: [String: String]) -> String? {
    guard
      let contentType = headers.first(where: {
        $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame
      })?.value
    else { return nil }
    let mime = contentType.split(separator: ";", maxSplits: 1).first.map(String.init)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    guard let mime,
      mime.hasPrefix("image/") || mime.hasPrefix("audio/") || mime.hasPrefix("video/")
    else { return nil }
    switch mime {
    case "image/jpeg": return "jpg"
    case "image/png": return "png"
    case "image/gif": return "gif"
    case "image/webp": return "webp"
    case "image/tiff": return "tiff"
    case "image/bmp": return "bmp"
    case "image/heic": return "heic"
    case "image/avif": return "avif"
    case "audio/mpeg": return "mp3"
    case "audio/wav", "audio/x-wav": return "wav"
    case "audio/mp4": return "m4a"
    case "audio/aac": return "aac"
    case "audio/flac": return "flac"
    case "audio/ogg": return "ogg"
    case "video/mp4": return "mp4"
    case "video/quicktime": return "mov"
    case "video/webm": return "webm"
    case "video/x-matroska": return "mkv"
    default: return "media"
    }
  }

}
