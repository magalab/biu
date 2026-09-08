# MQTT integration testing

The MQTT integration tests use a temporary Mosquitto broker managed by Docker. No external broker,
credentials, or checked-in certificates are required.

Make sure Docker Desktop or OrbStack is running, then run:

```bash
swift test --filter 'BiuCoreMQTTTests.MQTTBrokerIntegrationTests'
```

The fixture starts `eclipse-mosquitto:2`, publishes TCP, TLS, WebSocket, and secure WebSocket
listeners on dynamic localhost ports, creates temporary authenticated and mutual-TLS listeners,
generates a one-day test CA, server certificate, and client PKCS#12 identity, and
removes the container and temporary files during teardown. The tests cover MQTT 3.1.1 and 5.0,
multiple subscriptions, QoS 0/1/2, retained, raw binary, and Base64-decoded messages, structured
CONNACK/SUBACK/PUBACK reason codes, invalid credentials, broker-initiated disconnects, and client
disconnects. TLS tests use both a test-only trust-all option and a generated custom CA; the mutual-TLS
path also requires the generated client identity. The product adapter continues to use the system
trust chain by default when no custom CA is configured. MQTT 5 packet properties are exposed to the session panel through
the adapter's safe `MQTTPropertyDetail` values; authentication data and user-property values are
always redacted. The lifecycle test also verifies Last Will publication, MQTT 5 persistent session
resumption, and expiry of a clean-start session with a one-second expiry interval. The
`swift-mqtt 1.5.2` public API currently fixes Last Will QoS at 0 and uses maximum expiry when
clean start is disabled; the editor and file format expose those semantics explicitly.

If Docker or OpenSSL is unavailable, the integration tests are skipped with an explicit reason.
The regular unit test suite remains independent of Docker and does not contact a public broker.
Set `BIU_SKIP_MQTT_BROKER_TESTS=1` when a local run should skip the Docker-backed integration
suite explicitly.

The App-level `MQTTSessionServiceTests` use the same transport boundary to verify bounded reconnect,
request cancellation, request switching, two-layer event limits, redaction, and flushing a manual
publish queued during a reconnect. They also verify that a failed queue flush requeues the message
for the next bounded attempt and that an initial publish failure is reported without an automatic
duplicate publish. These tests intentionally use a one-second minimum delay from the production
validation rules; broker integration tests do not depend on timing-sensitive retry behavior.

Core tests also cover MQTT assertion evaluation, including JSON Pointer, QoS, retain, UTF-8, and
binary payloads, plus case-insensitive metadata filtering, full-payload search, and deterministic
CSV/JSON export with message IDs and fractional timestamps. App tests cover assertion aggregation
across multiple incoming messages and expose the MQTT Tests tab.
The exporter accepts only the redacted messages held by the session service; it does not provide a
path around the service's redaction or memory limits.

## MQTT over QUIC validation

The default Docker fixture intentionally uses Mosquitto and covers TCP, TLS, WebSocket, and secure
WebSocket transports. It does not provide an MQTT over QUIC listener, so QUIC is not part of the
default broker integration command.

R5 includes the `mqtt+quic://` model, TLS preparation, adapter construction, cURL import, and
documentation paths. A real broker round trip remains a compatibility check rather than a CI
fixture. Current findings are recorded in
[`ADR 0002`](adr/0002-mqtt-quic-investigation.md): the single-client path works in tested
environments, but same-process concurrent QUIC connections fail through the pinned
`swift-mqtt`/Network.framework path. Keep QUIC integration tests opt-in and do not claim
interoperability with every broker until that issue is resolved.
