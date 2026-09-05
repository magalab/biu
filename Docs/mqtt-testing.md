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
multiple subscriptions, QoS 0/1/2, retained, raw binary, and Base64-decoded messages, invalid
credentials, broker-initiated disconnects, and client disconnects. TLS tests use a test-only
trust-all option; the product adapter continues to use the system trust chain by default.

If Docker or OpenSSL is unavailable, the integration tests are skipped with an explicit reason.
The regular unit test suite remains independent of Docker and does not contact a public broker.
