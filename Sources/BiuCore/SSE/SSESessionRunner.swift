import Foundation

public enum SSESessionUpdate: Sendable {
  case connecting(generation: Int)
  case connected(metadata: SSEResponseMetadata, generation: Int)
  case lastEventID(String?)
  case event(SSEEvent)
  case eventsDropped(count: Int)
  case reconnecting(attempt: Int, delay: Duration)
  case completed
}

public struct SSESessionRunner: Sendable {
  public init() {}

  @discardableResult
  public func run(
    request: PreparedRequest, timeout: TimeInterval = 30, cookieJar: CookieJar? = nil,
    proxy: HTTPProxyConfiguration? = nil, session: URLSession? = nil,
    policy: SSEReconnectPolicy = .init(),
    policyProvider: (@Sendable () async -> SSEReconnectPolicy)? = nil,
    lastEventID: String? = nil, initialGeneration: Int = 1, initialDroppedCount: Int = 0,
    onUpdate: @escaping @Sendable (SSESessionUpdate) async -> Void
  ) async throws -> SSESessionMetadata {
    var metadata = SSESessionMetadata(
      state: .connecting, connectionGeneration: max(1, initialGeneration),
      droppedCount: max(0, initialDroppedCount), lastEventID: lastEventID)
    var generation = max(1, initialGeneration)
    var reconnectAttempts = 0
    var nextEventID = lastEventID
    var serverRetryDelay: Duration?
    var totalDroppedCount = max(0, initialDroppedCount)
    var observedDroppedCount = 0

    while true {
      try Task.checkCancellation()
      let loopPolicy = await policyProvider?() ?? policy
      if reconnectAttempts > 0 && !loopPolicy.automatic {
        metadata.state = .completed
        await onUpdate(.completed)
        return metadata
      }
      metadata.state = reconnectAttempts == 0 ? .connecting : .reconnecting
      await onUpdate(.connecting(generation: generation))
      let connection: SSEConnection
      do {
        connection = try await SSEClient(
          timeout: timeout, session: session, cookieJar: cookieJar, proxy: proxy
        ).connect(request, lastEventID: nextEventID, connectionGeneration: generation)
      } catch is CancellationError {
        metadata.state = .cancelled
        throw CancellationError()
      } catch {
        let currentPolicy = await policyProvider?() ?? policy
        if !currentPolicy.automatic || reconnectAttempts >= currentPolicy.maximumAttempts {
          throw error
        }
        reconnectAttempts += 1
        let delay = reconnectDelay(
          attempt: reconnectAttempts, serverRetryDelay: serverRetryDelay, policy: currentPolicy)
        metadata.reconnectCount = reconnectAttempts
        metadata.state = .reconnecting
        await onUpdate(.reconnecting(attempt: reconnectAttempts, delay: delay))
        try await sleep(for: delay)
        generation += 1
        continue
      }

      metadata.statusCode = connection.metadata.statusCode
      metadata.contentType = connection.metadata.contentType
      metadata.state = .connected
      metadata.connectionGeneration = generation
      observedDroppedCount = 0
      await onUpdate(.connected(metadata: connection.metadata, generation: generation))
      do {
        try await withTaskCancellationHandler(
          operation: {
            for try await event in connection.events {
              try Task.checkCancellation()
              metadata.eventCount += 1
              nextEventID = connection.lastEventID() ?? event.id ?? nextEventID
              metadata.lastEventID = nextEventID
              await onUpdate(.event(event))
              let droppedCount = connection.droppedEventCount()
              if droppedCount > observedDroppedCount {
                totalDroppedCount += droppedCount - observedDroppedCount
                observedDroppedCount = droppedCount
                metadata.droppedCount = totalDroppedCount
                await onUpdate(.eventsDropped(count: totalDroppedCount))
              }
            }
          },
          onCancel: {
            connection.cancel()
          })
        let previousEventID = nextEventID
        nextEventID = connection.lastEventID() ?? nextEventID
        metadata.lastEventID = nextEventID
        if nextEventID != previousEventID {
          await onUpdate(.lastEventID(nextEventID))
        }
        let droppedCount = connection.droppedEventCount()
        if droppedCount > observedDroppedCount {
          totalDroppedCount += droppedCount - observedDroppedCount
          observedDroppedCount = droppedCount
          metadata.droppedCount = totalDroppedCount
          await onUpdate(.eventsDropped(count: totalDroppedCount))
        }
        serverRetryDelay = connection.retryDelay()
        connection.cancel()
      } catch is CancellationError {
        connection.cancel()
        metadata.state = .cancelled
        throw CancellationError()
      } catch {
        let previousEventID = nextEventID
        nextEventID = connection.lastEventID() ?? nextEventID
        metadata.lastEventID = nextEventID
        if nextEventID != previousEventID {
          await onUpdate(.lastEventID(nextEventID))
        }
        let droppedCount = connection.droppedEventCount()
        if droppedCount > observedDroppedCount {
          totalDroppedCount += droppedCount - observedDroppedCount
          observedDroppedCount = droppedCount
          metadata.droppedCount = totalDroppedCount
          await onUpdate(.eventsDropped(count: totalDroppedCount))
        }
        connection.cancel()
        let currentPolicy = await policyProvider?() ?? policy
        if !currentPolicy.automatic || reconnectAttempts >= currentPolicy.maximumAttempts {
          throw error
        }
        serverRetryDelay = connection.retryDelay()
        reconnectAttempts += 1
        let delay = reconnectDelay(
          attempt: reconnectAttempts, serverRetryDelay: serverRetryDelay, policy: currentPolicy)
        metadata.reconnectCount = reconnectAttempts
        metadata.state = .reconnecting
        await onUpdate(.reconnecting(attempt: reconnectAttempts, delay: delay))
        try await sleep(for: delay)
        generation += 1
        continue
      }

      let currentPolicy = await policyProvider?() ?? policy
      if !currentPolicy.automatic || reconnectAttempts >= currentPolicy.maximumAttempts {
        metadata.state = .completed
        await onUpdate(.completed)
        return metadata
      }
      reconnectAttempts += 1
      let delay = reconnectDelay(
        attempt: reconnectAttempts, serverRetryDelay: serverRetryDelay, policy: currentPolicy)
      metadata.reconnectCount = reconnectAttempts
      metadata.state = .reconnecting
      await onUpdate(.reconnecting(attempt: reconnectAttempts, delay: delay))
      try await sleep(for: delay)
      generation += 1
    }
  }

  private func reconnectDelay(
    attempt: Int, serverRetryDelay: Duration?, policy: SSEReconnectPolicy
  ) -> Duration {
    let maximumSeconds = durationSeconds(policy.maximumDelay)
    let initialSeconds = durationSeconds(policy.initialDelay)
    let serverSeconds = serverRetryDelay.map(durationSeconds)
    let exponential = min(
      maximumSeconds, initialSeconds * pow(2, Double(max(0, attempt - 1))))
    let base = min(maximumSeconds, serverSeconds ?? exponential)
    let jitter = base * policy.jitterFraction * Double.random(in: -1...1)
    return .milliseconds(max(0, Int((base + jitter) * 1_000)))
  }

  private func sleep(for duration: Duration) async throws {
    let seconds = duration.components.seconds
    let attoseconds = duration.components.attoseconds
    let nanoseconds =
      UInt64(max(0, seconds)) * 1_000_000_000
      + UInt64(max(0, attoseconds) / 1_000_000_000)
    try await Task.sleep(nanoseconds: nanoseconds)
  }

  private func durationSeconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
  }
}
