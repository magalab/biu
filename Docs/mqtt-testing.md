# MQTT integration testing

The MQTT integration tests use a temporary Mosquitto broker managed by Docker. No external broker,
credentials, or checked-in certificates are required.

Make sure Docker Desktop or OrbStack is running, then run:

```bash
swift test --filter 'BiuCoreMQTTTests.MQTTBrokerIntegrationTests'
```

The fixture starts `eclipse-mosquitto:2`, publishes both TCP and TLS listeners on dynamic localhost
ports, creates a temporary authenticated listener, generates a one-day test certificate, and
removes the container and temporary files during teardown. The tests cover MQTT 3.1.1 and 5.0,
multiple subscriptions, QoS 0/1/2, retained, raw binary, and Base64-decoded messages, structured
CONNACK/SUBACK/PUBACK reason codes, invalid credentials, broker-initiated disconnects, and client
disconnects. TLS tests use a test-only trust-all option; the product adapter continues to use the
system trust chain by default. MQTT 5 packet properties are exposed to the session panel through
the adapter's safe `MQTTPropertyDetail` values; authentication data and user-property values are
always redacted. The lifecycle test also verifies Last Will publication, MQTT 5 persistent session
resumption, and expiry of a clean-start session with a one-second expiry interval. The
`swift-mqtt 1.5.2` public API currently fixes Last Will QoS at 0 and uses maximum expiry when
clean start is disabled; the editor and file format expose those semantics explicitly.

If Docker or OpenSSL is unavailable, the integration tests are skipped with an explicit reason.
The regular unit test suite remains independent of Docker and does not contact a public broker.
