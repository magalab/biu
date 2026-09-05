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

Request files must set `protocol` to `http`, `sse`, `websocket`, `grpc`, or `mqtt`. SSE, WebSocket,
and MQTT requests use `GET` and do not have a request body. WebSocket requests may additionally contain
`websocket_subprotocols`, an ordered list of subprotocol candidates. Connection events, frames, and
session-only Ping/Pong activity are not written into request files. The current format is strict:
missing required fields and unsupported protocol, body, schema, or authorization types are rejected;
there are no legacy aliases or automatic data migrations.

gRPC requests store their endpoint and schema selection in a `[grpc]` table. `schema_kind` is
`local_proto` or `server_reflection`; local proto requests use `proto_files` and optional
`import_paths`. The selected `service`, `method`, protobuf `request_json`, optional `deadline_ms`,
and discovered `call_type` are stored there as well. Metadata is represented by repeated
`[[grpc.metadata]]` tables:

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

[[grpc.metadata]]
id = "00000000-0000-7000-8000-000000000001"
name = "authorization"
value = "Bearer {{secret:token}}"
enabled = true
is_binary = false
```

For server reflection, set `schema_kind = "server_reflection"` and omit the local file fields.
Disabled metadata rows are retained for editing but are not sent or validated.

MQTT requests store their broker endpoint in `url` using the `mqtt://` or `mqtts://` scheme and
their connection settings in `[mqtt]`. The table contains `protocol_version` (`3.1.1` or `5.0`),
`client_id`, `keep_alive_seconds` (1–65535 seconds), `clean_session`, and optional
`session_expiry_seconds` and `username`/`password` values. `clean_session = false` requests a
persistent session. With the current `swift-mqtt` 1.5.2 public API, persistent sessions use the
maximum session expiry; a custom expiry can be set for MQTT 5 clean-start sessions by setting
`session_expiry_seconds`.
Subscriptions use repeated `[[mqtt.subscriptions]]` tables with stable `id`, `topic_filter`,
`qos`, and `enabled` fields. An optional `[mqtt.publish]` table contains `topic`, `payload`,
`payload_encoding` (`utf8` or `base64`), `qos`, and `retain`. An optional `[mqtt.will]` table
contains `topic`, `payload`, `payload_encoding`, and `retain`. Last Will QoS is currently fixed to
QoS 0 by the current `swift-mqtt` 1.5.2 public API.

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

`mqtt://` defaults to port 1883 and `mqtts://` to 8883. The endpoint cannot contain URL
credentials, query parameters, fragments, or a path other than `/`; HTTP headers, HTTP auth,
and HTTP proxy settings do not apply. Enabled subscription filters must be non-empty, have no
leading or trailing whitespace, and use `+` or `#` only as MQTT wildcard levels (`#` must be the
final level). Enabled filters must also be unique. Disabled subscription rows are retained for
editing and are not sent.

Variable references are resolved in the endpoint, client ID, credentials, subscription filters,
publish topic/payload, and Last Will topic/payload before the MQTT adapter is called. Base64
payloads are decoded after resolution. Resolved secret payloads are displayed as redacted in the
session UI and execution history.

MQTT requests do not use HTTP headers, HTTP authentication, query parameters, or HTTP bodies.
The saved publish payload and credentials may contain variable or Keychain secret references;
execution history stores only redacted MQTT metadata, never the message payload.

R1 rewrites only fields owned by the Biu schema. Unknown fields, comments, blank-line layout,
and original field order are not currently guaranteed to survive a Builder save; this boundary
is recorded in `Docs/adr/0001-workspace-toml-scope.md`.
