import Foundation

public struct WebSocketClient: Sendable {
  public let timeout: TimeInterval
  public let pingTimeout: TimeInterval
  private let managedSession: ManagedURLSession
  private var session: URLSession { managedSession.session }
  private let cookieJar: CookieJar?
  private let webSocketDelegate: WebSocketSessionDelegate?

  public init(
    timeout: TimeInterval = 30, pingTimeout: TimeInterval = 5, session: URLSession? = nil,
    configuration: URLSessionConfiguration? = nil, cookieJar: CookieJar? = nil,
    proxy: HTTPProxyConfiguration? = nil
  ) {
    self.timeout = timeout
    self.pingTimeout = max(0.001, pingTimeout)
    self.cookieJar = cookieJar
    if let session {
      self.managedSession = ManagedURLSession(session: session, ownsSession: false)
      self.webSocketDelegate = nil
    } else {
      let configuration = configuration ?? URLSessionConfiguration.ephemeral
      if timeout > 0 {
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = .infinity
      }
      let delegate = WebSocketSessionDelegate(cookieJar: cookieJar)
      self.webSocketDelegate = delegate
      self.managedSession = HTTPTransportSupport.makeManagedSession(
        session: nil, configuration: configuration, cookieJar: cookieJar, proxy: proxy,
        delegate: delegate)
    }
  }

  public func connect(
    _ request: PreparedRequest, secretValues: [String] = []
  ) async throws -> WebSocketConnection {
    guard request.method == .get else {
      throw BiuError.validation("WebSocket requests must use GET")
    }
    guard request.body == nil else {
      throw BiuError.validation("WebSocket requests cannot contain a request body")
    }
    guard let scheme = request.url.scheme?.lowercased(), scheme == "ws" || scheme == "wss" else {
      throw BiuError.validation("WebSocket URL must use ws:// or wss://")
    }

    let urlRequest = try HTTPTransportSupport.makeURLRequest(
      from: request, timeout: .infinity, cookieJar: cookieJar)
    var handshakeRequest = urlRequest
    if !request.webSocketSubprotocols.isEmpty {
      guard handshakeRequest.value(forHTTPHeaderField: "Sec-WebSocket-Protocol") == nil else {
        throw BiuError.validation(
          "Configure WebSocket subprotocols in the WebSocket request settings")
      }
      let subprotocolHeader = request.webSocketSubprotocols.joined(separator: ", ")
      guard HTTPHeaderValidation.isValidValue(subprotocolHeader) else {
        throw BiuError.validation("Invalid WebSocket subprotocol")
      }
      handshakeRequest.setValue(
        subprotocolHeader,
        forHTTPHeaderField: "Sec-WebSocket-Protocol")
    }
    let managedSession = self.managedSession
    let task = managedSession.session.webSocketTask(with: handshakeRequest)
    let taskBox = WebSocketTaskBox(task: task, managedSession: managedSession)
    let pingTimeout = self.pingTimeout
    let delegate = webSocketDelegate
    delegate?.register(taskID: task.taskIdentifier, secretValues: secretValues)
    task.resume()
    let openResult: WebSocketOpenResult
    if let delegate {
      do {
        openResult = try await withTaskCancellationHandler(
          operation: {
            try await HTTPTransportSupport.withTimeout(timeout) {
              try await delegate.waitForOpen(taskID: task.taskIdentifier)
            }
          },
          onCancel: {
            taskBox.cancel()
          })
      } catch {
        taskBox.cancel()
        throw error
      }
    } else {
      do {
        openResult = try await HTTPTransportSupport.withTimeout(timeout) {
          while task.response == nil {
            guard task.state != .completed, task.state != .canceling else {
              throw BiuError.transport("WebSocket closed before the handshake completed")
            }
            try await Task.sleep(for: .milliseconds(10))
          }
          guard let response = task.response as? HTTPURLResponse else {
            throw BiuError.transport("WebSocket handshake response was not HTTP")
          }
          guard response.statusCode == 101 else {
            throw BiuError.classified(
              .http, "WebSocket handshake returned HTTP \(response.statusCode)")
          }
          let headers = HTTPTransportSupport.headerFields(from: response)
          if let url = response.url ?? task.currentRequest?.url {
            cookieJar?.merge(responseHeaders: headers, for: url)
          }
          return WebSocketOpenResult(
            handshake: WebSocketHandshake(
              statusCode: response.statusCode,
              headers: HTTPTransportSupport.redactedHeaderFields(
                from: headers, secretValues: secretValues)))
        }
      } catch {
        taskBox.cancel()
        throw error
      }
    }
    return WebSocketConnection(
      url: request.url,
      negotiatedSubprotocol: openResult.negotiatedSubprotocol,
      handshake: openResult.handshake,
      send: { frame in try await taskBox.send(frame) },
      receive: { try await taskBox.receive() },
      ping: { try await taskBox.ping(timeout: pingTimeout) },
      close: { code, reason in taskBox.close(code: code, reason: reason) },
      cancel: { taskBox.cancel() },
      closeMetadata: {
        if let delegate, let close = delegate.closeMetadata(taskID: task.taskIdentifier) {
          return close
        }
        return taskBox.closeMetadata()
      })
  }
}

private struct WebSocketOpenResult: Sendable {
  let negotiatedSubprotocol: String?
  let handshake: WebSocketHandshake?

  init(negotiatedSubprotocol: String? = nil, handshake: WebSocketHandshake? = nil) {
    self.negotiatedSubprotocol = negotiatedSubprotocol
    self.handshake = handshake
  }
}

private final class WebSocketSessionDelegate:
  SensitiveRedirectDelegate, URLSessionWebSocketDelegate, @unchecked Sendable
{
  private enum OpenState {
    case waiting
    case pending(CheckedContinuation<WebSocketOpenResult, Error>)
    case opened(WebSocketOpenResult)
    case failed(Error)
  }

  private let lock = NSLock()
  private let cookieJar: CookieJar?
  private var states: [Int: OpenState] = [:]
  private var secretValuesByTask: [Int: [String]] = [:]
  private var closeMetadataByTask: [Int: WebSocketCloseMetadata] = [:]

  init(cookieJar: CookieJar?) {
    self.cookieJar = cookieJar
    super.init()
  }

  func register(taskID: Int, secretValues: [String] = []) {
    lock.lock()
    states[taskID] = .waiting
    secretValuesByTask[taskID] = secretValues
    lock.unlock()
  }

  func waitForOpen(taskID: Int) async throws -> WebSocketOpenResult {
    try await withTaskCancellationHandler(
      operation: {
        try await withCheckedThrowingContinuation { continuation in
          lock.lock()
          let state = states[taskID]
          switch state {
          case .waiting where Task.isCancelled:
            states.removeValue(forKey: taskID)
            lock.unlock()
            continuation.resume(throwing: CancellationError())
          case .waiting:
            states[taskID] = .pending(continuation)
            lock.unlock()
          case .opened(let result):
            states.removeValue(forKey: taskID)
            lock.unlock()
            continuation.resume(returning: result)
          case .failed(let error):
            states.removeValue(forKey: taskID)
            lock.unlock()
            continuation.resume(throwing: error)
          case .pending, .none:
            lock.unlock()
            continuation.resume(throwing: BiuError.transport("WebSocket open wait is invalid"))
          }
        }
      },
      onCancel: { [weak self] in self?.cancelWait(taskID: taskID) })
  }

  func urlSession(
    _ session: URLSession, webSocketTask: URLSessionWebSocketTask,
    didOpenWithProtocol protocolName: String?
  ) {
    let secretValues: [String] = {
      lock.lock()
      defer { lock.unlock() }
      return secretValuesByTask.removeValue(forKey: webSocketTask.taskIdentifier) ?? []
    }()
    let handshake = (webSocketTask.response as? HTTPURLResponse).map { response in
      let headers = HTTPTransportSupport.headerFields(from: response)
      if let url = response.url ?? webSocketTask.currentRequest?.url {
        cookieJar?.merge(responseHeaders: headers, for: url)
      }
      return WebSocketHandshake(
        statusCode: response.statusCode,
        headers: HTTPTransportSupport.redactedHeaderFields(
          from: headers, secretValues: secretValues))
    }
    resolve(
      .opened(
        WebSocketOpenResult(negotiatedSubprotocol: protocolName, handshake: handshake)),
      taskID: webSocketTask.taskIdentifier)
  }

  func urlSession(
    _ session: URLSession, webSocketTask: URLSessionWebSocketTask,
    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?
  ) {
    let metadata = WebSocketCloseMetadata(
      code: closeCode.rawValue,
      reason: reason.map { String(decoding: $0, as: UTF8.self) })
    lock.lock()
    closeMetadataByTask[webSocketTask.taskIdentifier] = metadata
    lock.unlock()
  }

  func closeMetadata(taskID: Int) -> WebSocketCloseMetadata? {
    lock.lock()
    defer { lock.unlock() }
    return closeMetadataByTask[taskID]
  }

  private func cancelWait(taskID: Int) {
    lock.lock()
    secretValuesByTask.removeValue(forKey: taskID)
    guard let state = states.removeValue(forKey: taskID) else {
      lock.unlock()
      return
    }
    lock.unlock()
    if case .pending(let continuation) = state {
      continuation.resume(throwing: CancellationError())
    }
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?
  ) {
    lock.lock()
    secretValuesByTask.removeValue(forKey: task.taskIdentifier)
    lock.unlock()
    resolve(
      .failed(
        error ?? BiuError.transport("WebSocket closed before the handshake completed")),
      taskID: task.taskIdentifier)
  }

  private func resolve(_ state: OpenState, taskID: Int) {
    lock.lock()
    guard let current = states[taskID] else {
      lock.unlock()
      return
    }
    switch current {
    case .pending(let continuation):
      states.removeValue(forKey: taskID)
      lock.unlock()
      switch state {
      case .opened(let result): continuation.resume(returning: result)
      case .failed(let error): continuation.resume(throwing: error)
      case .waiting, .pending:
        continuation.resume(throwing: BiuError.transport("Invalid WebSocket open state"))
      }
    case .waiting:
      states[taskID] = state
      lock.unlock()
    case .opened, .failed:
      lock.unlock()
    }
  }
}

private final class WebSocketTaskBox: @unchecked Sendable {
  private let task: URLSessionWebSocketTask
  private let managedSession: ManagedURLSession

  init(task: URLSessionWebSocketTask, managedSession: ManagedURLSession) {
    self.task = task
    self.managedSession = managedSession
  }

  func send(_ frame: WebSocketFrame) async throws {
    switch frame {
    case .text(let value): try await task.send(.string(value))
    case .binary(let value): try await task.send(.data(value))
    }
  }

  func receive() async throws -> WebSocketFrame {
    switch try await task.receive() {
    case .string(let value): return .text(value)
    case .data(let value): return .binary(value)
    @unknown default:
      throw BiuError.transport("Unknown WebSocket message type")
    }
  }

  func ping(timeout: TimeInterval) async throws -> WebSocketPingResult {
    let waiter = WebSocketPingWaiter()
    let startedAt = DispatchTime.now().uptimeNanoseconds
    let timeoutNanoseconds = UInt64(max(0.001, timeout) * 1_000_000_000)

    return try await withTaskCancellationHandler(
      operation: {
        try await withCheckedThrowingContinuation { continuation in
          waiter.install(continuation)
          task.sendPing { error in
            if let error {
              waiter.resolve(.failure(error))
              return
            }
            let elapsed = DispatchTime.now().uptimeNanoseconds - startedAt
            waiter.resolve(
              .success(WebSocketPingResult(latency: TimeInterval(elapsed) / 1_000_000_000)))
          }
          waiter.startTimeout(nanoseconds: timeoutNanoseconds)
        }
      },
      onCancel: {
        waiter.resolve(.failure(CancellationError()))
      })
  }

  func close(code: Int, reason: String?) {
    let closeCode = URLSessionWebSocketTask.CloseCode(rawValue: code) ?? .normalClosure
    task.cancel(with: closeCode, reason: reason.map { Data($0.utf8) })
  }

  func cancel() {
    task.cancel(with: .goingAway, reason: nil)
  }

  func closeMetadata() -> WebSocketCloseMetadata? {
    let code = task.closeCode.rawValue
    guard code != 0 else { return nil }
    return WebSocketCloseMetadata(
      code: code, reason: task.closeReason.map { String(decoding: $0, as: UTF8.self) })
  }
}

private final class WebSocketPingWaiter: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<WebSocketPingResult, Error>?
  private var result: Result<WebSocketPingResult, Error>?
  private var timeoutTask: Task<Void, Never>?

  func install(_ continuation: CheckedContinuation<WebSocketPingResult, Error>) {
    lock.lock()
    if let result {
      lock.unlock()
      continuation.resume(with: result)
    } else {
      self.continuation = continuation
      lock.unlock()
    }
  }

  func startTimeout(nanoseconds: UInt64) {
    let timeoutTask = Task { [weak self] in
      do {
        try await Task.sleep(nanoseconds: nanoseconds)
      } catch {
        return
      }
      self?.resolve(
        .failure(BiuError.classified(.timeout, "WebSocket pong timed out")))
    }
    lock.lock()
    if result != nil {
      lock.unlock()
      timeoutTask.cancel()
    } else {
      self.timeoutTask = timeoutTask
      lock.unlock()
    }
  }

  func resolve(_ result: Result<WebSocketPingResult, Error>) {
    lock.lock()
    guard self.result == nil else {
      lock.unlock()
      return
    }
    self.result = result
    let continuation = self.continuation
    self.continuation = nil
    let timeoutTask = self.timeoutTask
    self.timeoutTask = nil
    lock.unlock()
    timeoutTask?.cancel()
    continuation?.resume(with: result)
  }
}
