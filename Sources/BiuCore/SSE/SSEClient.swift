import Foundation
import os

public struct SSEClient: Sendable {
  public let timeout: TimeInterval
  private let managedSession: ManagedURLSession
  private var session: URLSession { managedSession.session }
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
      self.managedSession = ManagedURLSession(session: session, ownsSession: false)
    } else {
      let configuration = configuration ?? URLSessionConfiguration.ephemeral
      if timeout > 0 {
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = .infinity
      }
      self.managedSession = HTTPTransportSupport.makeManagedSession(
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
    let managedSession = self.managedSession
    do {
      let (bytes, response) = try await HTTPTransportSupport.withTimeout(timeout) {
        try await managedSession.session.bytes(for: urlRequest)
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
      let state = OSAllocatedUnfairLock(initialState: SSEStreamState(lastEventID: lastEventID))
      let stream = AsyncThrowingStream<SSEEvent, Error>(
        bufferingPolicy: .bufferingOldest(1)
      ) { continuation in
        let task = Task {
          _ = managedSession
          var parser = SSEParser()
          do {
            for try await byte in bytes {
              let output = try parser.feed(byte, receivedAt: .now)
              for item in output {
                switch item {
                case .event(let parsed):
                  if let id = parsed.id {
                    state.withLock { $0.lastEventID = id }
                  }
                  let result = continuation.yield(
                    SSEEvent(
                      event: parsed.event, data: parsed.data, id: parsed.id,
                      receivedAt: parsed.receivedAt, connectionGeneration: connectionGeneration))
                  if case .dropped = result {
                    state.withLock { $0.droppedEvents += 1 }
                  }
                case .lastEventID(let id):
                  state.withLock { $0.lastEventID = id }
                case .retry(let milliseconds):
                  state.withLock { $0.retryMilliseconds = milliseconds }
                }
              }
            }
            let output = try parser.finish()
            for item in output {
              switch item {
              case .lastEventID(let id):
                state.withLock { $0.lastEventID = id }
              case .retry(let milliseconds):
                state.withLock { $0.retryMilliseconds = milliseconds }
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
        state.withLock { $0.task = task }
        continuation.onTermination = { @Sendable _ in
          state.withLock { $0.task }?.cancel()
        }
      }
      logger.info("SSE connected: \(http.statusCode)")
      return SSEConnection(
        metadata: metadata,
        events: stream,
        retryDelay: {
          state.withLock { $0.retryMilliseconds }.map { .milliseconds($0) }
        },
        droppedEventCount: {
          state.withLock { $0.droppedEvents }
        },
        lastEventID: {
          state.withLock { $0.lastEventID }
        },
        cancel: {
          state.withLock { $0.task }?.cancel()
        })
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

private struct SSEStreamState: Sendable {
  var task: Task<Void, Never>?
  var retryMilliseconds: Int?
  var droppedEvents = 0
  var lastEventID: String?
}
