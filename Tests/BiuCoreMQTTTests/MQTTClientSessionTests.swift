import BiuCore
import MQTT
import XCTest

@testable import BiuCoreMQTT

final class MQTTClientSessionTests: XCTestCase {
  func testEventStreamEnforcesPayloadByteBudget() async {
    let stream = MQTTEventStream(maximumEvents: 1_000, maximumBytes: 10)
    stream.send(
      .message(
        BiuCore.MQTTMessage(direction: .incoming, payload: Data(repeating: 1, count: 6))))
    stream.send(
      .message(
        BiuCore.MQTTMessage(direction: .incoming, payload: Data(repeating: 2, count: 6))))

    XCTAssertEqual(stream.droppedCount, 1)
    var iterator = stream.makeAsyncIterator()
    let event = await iterator.next()
    guard case .message(let message) = event else {
      return XCTFail("Expected the newest message to remain in the stream")
    }
    XCTAssertEqual(message.payload, Data(repeating: 2, count: 6))

    stream.finish()
  }

  func testEventStreamDropsOversizedPayloadBeforeQueueing() async {
    let stream = MQTTEventStream(maximumEvents: 10, maximumBytes: 10)
    stream.send(
      .message(
        BiuCore.MQTTMessage(direction: .incoming, payload: Data(repeating: 1, count: 11))))

    XCTAssertEqual(stream.droppedCount, 1)
    stream.finish()
    var iterator = stream.makeAsyncIterator()
    let event = await iterator.next()
    XCTAssertNil(event)
  }

  func testEventStreamFinishesIdempotentlyForSingleConsumer() async {
    let stream = MQTTEventStream()
    stream.send(.status(.opened))
    stream.finish()
    stream.finish()

    var iterator = stream.makeAsyncIterator()
    let firstEvent = await iterator.next()
    let secondEvent = await iterator.next()
    let thirdEvent = await iterator.next()
    XCTAssertNotNil(firstEvent)
    XCTAssertNil(secondEvent)
    XCTAssertNil(thirdEvent)
  }

  func testTCPAndTLSEndpointsCanBeConstructedWithoutDisablingTrust() throws {
    let request = PreparedMQTTRequest(
      endpoint: URL(string: "mqtt://localhost:1883")!,
      protocolVersion: .v311,
      clientID: "test-client",
      keepAliveSeconds: 60,
      cleanSession: true,
      username: nil,
      password: nil,
      subscriptions: [PreparedMQTTSubscription(topicFilter: "events/#", qos: .atMostOnce)],
      publish: nil)
    _ = try MQTTClientSession(prepared: request, timeout: 1)

    let secureRequest = PreparedMQTTRequest(
      endpoint: URL(string: "mqtts://localhost:8883")!,
      protocolVersion: .v5,
      clientID: "test-client",
      keepAliveSeconds: 60,
      cleanSession: true,
      username: nil,
      password: nil,
      subscriptions: [],
      publish: PreparedMQTTPublish(
        topic: "events/test", payload: Data("hello".utf8), qos: .atMostOnce, retain: false))
    _ = try MQTTClientSession(prepared: secureRequest, timeout: 1)
  }

  func testZeroKeepAliveIsRejectedByTheEMQXAdapter() {
    let request = PreparedMQTTRequest(
      endpoint: URL(string: "mqtt://localhost:1883")!,
      protocolVersion: .v311,
      clientID: "test-client",
      keepAliveSeconds: 0,
      cleanSession: true,
      username: nil,
      password: nil,
      subscriptions: [],
      publish: nil)
    XCTAssertThrowsError(try MQTTClientSession(prepared: request))
  }

  func testExpectedClientCloseIncludesSwiftMQTTWrappedReason() {
    XCTAssertTrue(MQTTClientSession.isExpectedClientClose(.clientClose(.normal)))
    XCTAssertTrue(
      MQTTClientSession.isExpectedClientClose(.mqttError(.clientClose(.normal))))
    XCTAssertFalse(
      MQTTClientSession.isExpectedClientClose(.mqttError(.serverClose(.normal))))
  }
}
