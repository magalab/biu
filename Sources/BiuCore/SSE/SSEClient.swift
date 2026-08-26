import Foundation

public struct SSEClient: Sendable {
  public let timeout: TimeInterval
  private let session: URLSession
  private let cookieJar: CookieJar?
  private let proxyConfigured: Bool

  public init(
    timeout: TimeInterval = 30, session: URLSession? = nil,
    configuration: URLSessionConfiguration? = nil, cookieJar: CookieJar? = nil,
    proxy: HTTPProxyConfiguration? = nil
  ) {
    self.timeout = timeout
    self.cookieJar = cookieJar
    self.proxyConfigured = proxy != nil
    if let session {
      self.session = session
    } else {
      let configuration = configuration ?? URLSessionConfiguration.ephemeral
      if timeout > 0 {
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = .infinity
      }
      self.session = HTTPTransportSupport.makeSession(
        session: nil, configuration: configuration, cookieJar: cookieJar, proxy: proxy)
    }
  }

  public func connect(
    _ request: PreparedRequest, lastEventID: String? = nil, connectionGeneration: Int = 0
  ) async throws -> SSEConnection {
    guard request.method == .get else {
      throw BiuError.validation("SSE requests must use GET")
    }
    guard request.body == nil else {
      throw BiuError.validation("SSE requests cannot contain a request body")
    }
    let urlRequest = try HTTPTransportSupport.makeURLRequest(
      from: request, timeout: .infinity, cookieJar: cookieJar, lastEventID: lastEventID)
    let logger = BiuLogger(category: .http)
    do {
      let (bytes, response) = try await HTTPTransportSupport.withTimeout(timeout) {
        try await session.bytes(for: urlRequest)
      }
      guard let http = response as? HTTPURLResponse else {
        throw BiuError.transport("SSE response was not HTTP")
      }
      let headers = HTTPTransportSupport.headerFields(from: http)
      let contentType =
        headers.first {
          $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame
        }?.value ?? ""
      guard (200..<300).contains(http.statusCode) else {
        throw BiuError.classified(.http, "SSE endpoint returned HTTP \(http.statusCode)")
      }
      guard Self.isEventStream(contentType) else {
        throw BiuError.classified(
          .parse, "SSE endpoint must return Content-Type: text/event-stream")
      }
      cookieJar?.merge(responseHeaders: headers, for: http.url ?? request.url)
      let metadata = SSEResponseMetadata(
        statusCode: http.statusCode, headers: headers, url: http.url ?? request.url,
        contentType: contentType)
      let taskBox = SSETaskBox()
      let retryState = SSERetryState()
      let dropState = SSEStreamDropState()
      let eventIDState = SSELastEventIDState(initialValue: lastEventID)
      let stream = AsyncThrowingStream<SSEEvent, Error>(
        bufferingPolicy: .bufferingOldest(1)
      ) { continuation in
        let task = Task {
          var parser = SSEParser()
          do {
            for try await byte in bytes {
              let output = try parser.feed(byte, receivedAt: .now)
              for item in output {
                switch item {
                case .event(let parsed):
                  if let id = parsed.id { eventIDState.set(id) }
                  let result = continuation.yield(
                    SSEEvent(
                      event: parsed.event, data: parsed.data, id: parsed.id,
                      receivedAt: parsed.receivedAt, connectionGeneration: connectionGeneration))
                  if case .dropped = result { dropState.increment() }
                case .lastEventID(let id):
                  eventIDState.set(id)
                case .retry(let milliseconds):
                  retryState.set(milliseconds: milliseconds)
                }
              }
            }
            let output = try parser.finish()
            for item in output {
              switch item {
              case .lastEventID(let id): eventIDState.set(id)
              case .retry(let milliseconds):
                retryState.set(milliseconds: milliseconds)
              case .event: break
              }
            }
            continuation.finish()
          } catch is CancellationError {
            continuation.finish(throwing: CancellationError())
          } catch let error as URLError where error.code == .cancelled {
            continuation.finish(throwing: CancellationError())
          } catch let error as URLError {
            continuation.finish(
              throwing: BiuError.classified(
                HTTPTransportSupport.category(
                  for: error.code, proxyConfigured: proxyConfigured), error.localizedDescription))
          } catch {
            continuation.finish(throwing: error)
          }
        }
        taskBox.set(task)
        continuation.onTermination = { @Sendable _ in taskBox.cancel() }
      }
      logger.info("SSE connected: \(http.statusCode)")
      return SSEConnection(
        metadata: metadata,
        events: stream,
        retryDelay: { retryState.duration() },
        droppedEventCount: { dropState.value },
        lastEventID: { eventIDState.value },
        cancel: { taskBox.cancel() })
    } catch is CancellationError {
      throw CancellationError()
    } catch let error as URLError where error.code == .cancelled {
      throw CancellationError()
    } catch let error as URLError {
      let category = HTTPTransportSupport.category(
        for: error.code, proxyConfigured: proxyConfigured)
      throw BiuError.classified(category, error.localizedDescription)
    } catch let error as BiuError {
      throw error
    } catch {
      throw BiuError.transport(error.localizedDescription)
    }
  }

  private static func isEventStream(_ value: String) -> Bool {
    value.split(separator: ";", maxSplits: 1).first.map {
      $0.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("text/event-stream")
        == .orderedSame
    } ?? false
  }
}

private final class SSETaskBox: @unchecked Sendable {
  private let lock = NSLock()
  private var task: Task<Void, Never>?

  func set(_ task: Task<Void, Never>) {
    lock.lock()
    self.task = task
    lock.unlock()
  }

  func cancel() {
    lock.lock()
    let task = self.task
    lock.unlock()
    task?.cancel()
  }
}

private final class SSERetryState: @unchecked Sendable {
  private let lock = NSLock()
  private var milliseconds: Int?

  func set(milliseconds: Int) {
    lock.lock()
    self.milliseconds = milliseconds
    lock.unlock()
  }

  func duration() -> Duration? {
    lock.lock()
    let milliseconds = self.milliseconds
    lock.unlock()
    guard let milliseconds else { return nil }
    return .milliseconds(milliseconds)
  }
}

private final class SSEStreamDropState: @unchecked Sendable {
  private let lock = NSLock()
  private var storedValue = 0

  var value: Int {
    lock.lock()
    defer { lock.unlock() }
    return storedValue
  }

  func increment() {
    lock.lock()
    storedValue += 1
    lock.unlock()
  }
}

private final class SSELastEventIDState: @unchecked Sendable {
  private let lock = NSLock()
  private var storedValue: String?

  init(initialValue: String?) {
    storedValue = initialValue
  }

  var value: String? {
    lock.lock()
    defer { lock.unlock() }
    return storedValue
  }

  func set(_ value: String?) {
    lock.lock()
    storedValue = value
    lock.unlock()
  }
}
