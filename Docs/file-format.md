# Biu workspace file format

The source of truth is a directory owned by the user:

```text
workspace.toml
collections/**/*.toml
environments/*.toml
.biu/                  # local and gitignored
```

`workspace.toml` contains `schema_version`, a UUIDv7 `id`, `name`, optional `default_environment`, and explicit collection ordering. Request files contain one request each. IDs remain stable when a request is renamed or moved.

R1 supports simple string interpolation such as `{{base_url}}/users/{{user_id}}` and `{{secret:token}}`. Expressions, scripts, and Postman variable compatibility are not supported.

Request files must set `protocol` to `http`, `sse`, `websocket`, `grpc`, `mqtt`, or `graphql`. SSE, WebSocket,
and MQTT requests use `GET` and do not have a request body. GraphQL requests use `POST` and store their
operation document in a dedicated `[graphql]` table rather than the generic HTTP body. WebSocket requests may additionally contain
`websocket_subprotocols`, an ordered list of subprotocol candidates. Connection events, frames, and
session-only Ping/Pong activity are not written into request files. The current format is strict:
missing required fields and unsupported protocol, body, schema, or authorization types are rejected;
there are no legacy aliases or automatic data migrations.

GraphQL requests reuse the HTTP URL, query parameters, headers, authentication, variables, assertions,
CookieJar, proxy, timeout, response limit, cancellation, and redaction behavior. The `[graphql]` table
contains `query`, `variables_json` (a JSON object, defaulting to `{}`), and an optional `operation_name`.
The request editor parses the document to identify the selected query, mutation, or subscription operation.
An optional `schema_kind` of `local_sdl` or `introspection` enables schema diagnostics and completion;
`schema_path` is relative to the workspace and `schema_fingerprint` identifies the loaded schema.
`subscription_url` overrides the derived `ws://`/`wss://` endpoint for a Subscription, and
`connection_init_payload_json` is an optional JSON object sent in `connection_init`. Header/Auth
credentials are not copied into that payload automatically. Query and Mutation use GraphQL over HTTP;
Subscription uses a separate `graphql-transport-ws` session.

```toml
protocol = "graphql"
method = "POST"
url = "https://api.example.test/graphql"

[graphql]
query = "query GetUser($id: ID!) { user(id: $id) { id name } }"
variables_json = "{\"id\": \"{{user_id}}\"}"
operation_name = "GetUser"
schema_kind = "local_sdl"
schema_path = "schema/api.graphql"
schema_fingerprint = "<64 hex characters after loading>"
```

GraphQL sends the standard JSON envelope with `query`, `variables`, and (when selected)
`operationName`. It advertises `application/graphql-response+json, application/json` and accepts both
the current GraphQL response media type and the legacy JSON media type. Responses with `data` and
`errors` retain the legal JSON body and show errors in a separate response summary.

For a Subscription request, keep `method = "POST"` in the request file—the method selects the
GraphQL editor and is not sent as a WebSocket method. Biu derives the WebSocket URL from the
GraphQL endpoint unless `subscription_url` is set:

```toml
[graphql]
query = "subscription Events { events { id value } }"
variables_json = "{}"
subscription_url = "wss://api.example.test/graphql"
connection_init_payload_json = "{\"tenant\":\"demo\"}"
```

The first Subscription release supports one active operation per session and bounds event count,
individual payload size, cumulative payload size, and error count. It implements only
`graphql-transport-ws`; legacy `subscriptions-transport-ws` and GraphQL-over-SSE are not implied.

gRPC requests store their endpoint and schema selection in a `[grpc]` table. `schema_kind` is
`local_proto` or `server_reflection`; local proto requests use `proto_files` and optional
`import_paths`. The selected `service`, `method`, protobuf `request_json`, optional `deadline_ms`,
and discovered `call_type` are stored there as well. Metadata is represented by repeated
`[[grpc.metadata]]` tables.

```toml
protocol = "grpc"

[grpc]
endpoint = "https://api.example.test:443"
schema_kind = "local_proto"
proto_files = ["proto/greeter.proto"]
import_paths = ["proto"]
service = "demo.Greeter"
method = "SayHello"
request_json = "{\"name\":\"Biu\"}"
deadline_ms = 10000
call_type = "unary"

[grpc.tls]
ca_certificate_path = "Certificates/company-root-ca.pem"

[[grpc.metadata]]
id = "00000000-0000-7000-8000-000000000001"
name = "authorization"
value = "Bearer {{secret:token}}"
enabled = true
is_binary = false
```

HTTPS gRPC requests use the operating system trust store by default. An optional `[grpc.tls]`
table can select a PEM CA bundle through `ca_certificate_path`; the path may be absolute or
relative to the workspace. Biu adds that CA to the trust roots while retaining certificate
hostname verification. Certificate bytes are read only when loading the schema or executing the
request and are never written into request files, snapshots, or history. Client certificates and
insecure certificate bypasses are not supported.

For `call_type = "client_streaming"`, `request_json` is a JSON array and each element is one
protobuf request message. The call returns one response message. Bidirectional streaming is not
executable in the current UI.

For server reflection, set `schema_kind = "server_reflection"` and omit the local file fields.
Disabled metadata rows are retained for editing but are not sent or validated.

The local parser does not download imported schemas. If a proto imports Google well-known types,
add an import path containing the matching `google/protobuf/*.proto` files (for example
`timestamp.proto`, `duration.proto`, or `any.proto`). `Any` JSON type URLs are resolved only
against the loaded descriptor registry; Biu never contacts a type URL as a network endpoint.

The current gRPC runtime compatibility matrix covers proto2 and proto3 descriptors, scalar and
nested message fields, repeated fields, maps, enums, oneof fields, proto3 optional presence, and
the tested `Timestamp`, `Duration`, and `Any` well-known types. Declared extension fields are
available when their extendee is in the loaded descriptor set, and descriptor-set/reflection proto2
groups preserve their group wire type. JSON request objects reject unknown fields, invalid scalar
types, fractional integral values, and multiple fields from one oneof. Local `.proto` group syntax is
rejected because the current source parser loses the `TYPE_GROUP` marker; use Server Reflection for
such schemas. Protobuf Editions, extension ranges without declared fields,
and the semantic execution of custom options remain outside the current matrix; loading those
descriptors may succeed with a non-blocking schema warning.

MQTT requests store their broker endpoint in `url` using one of the `mqtt://`, `mqtts://`,
`mqtt+ws://`, `mqtt+wss://`, or `mqtt+quic://` schemes and their connection settings in `[mqtt]`. The table contains
`protocol_version` (`automatic`, `3.1.1`, or `5.0`),
`client_id`, `keep_alive_seconds` (1–65535 seconds), `clean_session`, and optional
`session_expiry_seconds` and `username`/`password` values. `automatic` selects MQTT 5.0 for
`mqtt+quic://` and MQTT 3.1.1 for the other MQTT transports; `3.1.1` and `5.0` remain explicit
selections. `clean_session = false` requests a
persistent session. With the current `swift-mqtt` 1.5.2 public API, persistent sessions use the
maximum session expiry; a custom expiry can be set for MQTT 5 clean-start sessions by setting
`session_expiry_seconds`.
Subscriptions use repeated `[[mqtt.subscriptions]]` tables with stable `id`, `topic_filter`,
`qos`, and `enabled` fields. An optional `[mqtt.publish]` table contains `topic`, `payload`,
`payload_encoding` (`utf8` or `base64`), `qos`, and `retain`. An optional `[mqtt.will]` table
contains `topic`, `payload`, `payload_encoding`, and `retain`. Last Will QoS is currently fixed to
QoS 0 by the current `swift-mqtt` 1.5.2 public API.

An optional `[mqtt.tls]` table is valid only for `mqtts://`, `mqtt+wss://`, and `mqtt+quic://` endpoints. Its
`server_name` field overrides the TLS SNI name when needed. `ca_certificate`, `client_identity`,
and `client_identity_password` must be `{{secret:name}}` references resolved from Keychain
secrets; the CA value is Base64-encoded DER and the client identity is Base64-encoded PKCS#12.
The password is optional when the PKCS#12 archive uses an empty password. Certificate material is
never stored inline in the request file or included in snapshots.

An optional `[mqtt.reconnect]` table enables a bounded reconnect policy after an established
connection is lost. `maximum_attempts` is limited to 1–10, the delays use capped exponential
backoff, and `queue_publishes_while_reconnecting` can keep up to `maximum_queued_publishes` manual
publishes in memory. Queued publishes are not persisted and are sent once after a connection is
restored; a publish whose delivery result is uncertain is never retried automatically.

For example:

```toml
protocol = "mqtt"
url = "mqtts://broker.example.test:8883"

[mqtt]
protocol_version = "5.0"
client_id = "biu-client"
keep_alive_seconds = 60
clean_session = true
session_expiry_seconds = 300
username = "{{secret:mqtt_username}}"
password = "{{secret:mqtt_password}}"

[mqtt.tls]
server_name = "broker.example.test"
ca_certificate = "{{secret:mqtt_ca_der_base64}}"
client_identity = "{{secret:mqtt_client_pkcs12_base64}}"
client_identity_password = "{{secret:mqtt_client_pkcs12_password}}"

[mqtt.reconnect]
maximum_attempts = 3
initial_delay_seconds = 1
maximum_delay_seconds = 30
queue_publishes_while_reconnecting = true
maximum_queued_publishes = 20

[[mqtt.subscriptions]]
id = "00000000-0000-7000-8000-000000000001"
topic_filter = "biu/events/#"
qos = 1
enabled = true

[mqtt.publish]
topic = "biu/hello"
payload = "{\"source\":\"Biu\"}"
payload_encoding = "utf8"
qos = 1
retain = false

[mqtt.will]
topic = "biu/status"
payload = "offline"
payload_encoding = "utf8"
retain = true
```

`mqtt://` defaults to port 1883, `mqtts://` to 8883, `mqtt+ws://` to 8083, `mqtt+wss://` to
8084, and `mqtt+quic://` to 14567. TCP/TLS/QUIC endpoints cannot contain a path other than `/`; WebSocket endpoints default to the
`/mqtt` path when omitted and may use a broker-specific path. No endpoint may contain URL
credentials, query parameters, or fragments; HTTP headers, HTTP auth, and HTTP proxy settings do not
apply. Enabled subscription filters must be non-empty, have no leading or trailing whitespace, and
use `+` or `#` only as MQTT wildcard levels (`#` must be the final level). Enabled filters must also
be unique. Disabled subscription rows are retained for editing and are not sent.

Workspace HTTP proxy settings apply to HTTP, SSE, and WebSocket URLSession transports. They do not
apply to MQTT requests; a configured proxy is rejected before an MQTT session is opened. QUIC
endpoints also do not fall back to an HTTP proxy.

Variable references are resolved in the endpoint, client ID, credentials, subscription filters,
publish topic/payload, and Last Will topic/payload before the MQTT adapter is called. Base64
payloads are decoded after resolution. Resolved secret payloads are displayed as redacted in the
session UI and execution history.

MQTT requests do not use HTTP headers, HTTP authentication, query parameters, or HTTP bodies.
The saved publish payload and credentials may contain variable or Keychain secret references;
execution history stores only redacted MQTT metadata, never the message payload.

Assertions are request-level `[[assertions]]` tables and use the same `id`, `target`, `path`,
`operator`, and `value` fields as other protocols. MQTT sessions evaluate them for each incoming
message. Supported targets are `topic`, `payload`, `json`, `qos`, and `retain`; `path` is used only
for the `json` target as a JSON Pointer. `payload` compares UTF-8 text when the payload is valid
UTF-8 and its Base64 representation otherwise. The session panel keeps the first failure and
continues counting subsequent messages.

The MQTT session panel can filter its bounded message list and export the currently visible,
already-redacted rows as CSV or JSON. UTF-8 payloads use `payload_encoding = "utf8"`; binary
payloads use `payload_encoding = "base64"`. Exported messages are not written to execution
history.

R1 rewrites only fields owned by the Biu schema. Unknown fields, comments, blank-line layout,
and original field order are not currently guaranteed to survive a Builder save; this boundary
is recorded in `Docs/adr/0001-workspace-toml-scope.md`.
