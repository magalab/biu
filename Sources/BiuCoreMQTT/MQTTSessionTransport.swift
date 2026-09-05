import BiuCore

/// The transport boundary consumed by the MQTT session service.
///
/// Keeping this protocol separate from the third-party MQTT client makes session lifecycle,
/// cancellation, redaction, and UI state testable without requiring a broker.
public protocol MQTTSessionTransport: Sendable {
  /// The single-consumer stream of ordered lifecycle, message, and error events.
  var events: MQTTEventStream { get }

  /// The number of events discarded by the transport's bounded buffer.
  var droppedEventCount: Int { get }

  /// Opens the broker connection and completes after the connection is established.
  func connect() async throws

  /// Subscribes to the prepared filters and returns the broker reason code for each filter.
  func subscribe() async throws -> [MQTTSubscriptionResult]

  /// Publishes one already-resolved message. The transport must not retry it implicitly.
  func publish(_ message: PreparedMQTTPublish) async throws

  /// Stops the connection and completes after the underlying transport has been asked to close.
  func disconnect() async
}
