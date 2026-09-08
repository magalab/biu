# ADR 0002: MQTT-over-QUIC compatibility investigation

Status: Accepted

Date: 2026-09-09

## Context

Biu supports an `mqtt+quic://` endpoint through the pinned `swift-mqtt` adapter. The
default Docker integration fixture uses Mosquitto and does not provide an MQTT-over-QUIC
listener, so QUIC cannot be part of the default CI integration command.

## Findings

- A single Biu QUIC client completed MQTT 5.0 connect/subscribe/publish/receive against a
  temporary EMQX listener and the official public EMQX endpoint. An explicit MQTT 3.1.1
  client also completed the initial connection path.
- Opening a second QUIC client in the same macOS process reproduced a reset during the
  connection handshake. The failure occurred before SUBSCRIBE or PUBLISH and was reproduced
  through `swift-mqtt` directly, without Biu's session adapter.
- Two independent macOS processes connected concurrently, while two independent Linux
  NanoMQ clients connected to a local EMQX QUIC listener under both MQTT 5.0 and 3.1.1.
  These controls make a general broker listener failure unlikely.
- Disabling QUIC 0-RTT and changing the temporary `swift-mqtt` content-context experiment
  did not resolve the same-process failure. Packet capture showed distinct ephemeral UDP
  source ports, so direct local-port reuse was not observed.
- The public broker is shared and may route clients to different backend nodes; public
  endpoint results are therefore compatibility evidence, not a deterministic fixture.

## Decision

Keep QUIC integration coverage opt-in. Do not claim complete `swift-mqtt` interoperability
for every broker until same-process concurrent QUIC connections are understood. The normal
MQTT integration suite continues to cover TCP, TLS, WebSocket, and secure WebSocket using
the local Docker fixture.

The product's `automatic` protocol selection remains MQTT 5.0 for QUIC and MQTT 3.1.1 for
the other MQTT transports. This decision does not change that model behavior.

## Follow-up

Investigate the same-process macOS `swift-mqtt`/Network.framework QUIC lifecycle with a
minimal upstream reproducer. Keep broker-specific QUIC checks separate from deterministic
CI tests and record toolchain, broker, and network-path limitations with the result.
