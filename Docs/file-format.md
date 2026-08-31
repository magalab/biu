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

Request files must set `protocol` to `http`, `sse`, `websocket`, or `grpc`. SSE and WebSocket
requests use `GET` and do not have a request body. WebSocket requests may additionally contain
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

R1 rewrites only fields owned by the Biu schema. Unknown fields, comments, blank-line layout,
and original field order are not currently guaranteed to survive a Builder save; this boundary
is recorded in `Docs/adr/0001-workspace-toml-scope.md`.
