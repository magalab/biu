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

Request files may set `protocol` to `http`, `sse`, or `websocket`; an omitted protocol is treated
as `http` for compatibility. SSE and WebSocket requests use `GET` and do not have a request body.
WebSocket requests may additionally contain `websocket_subprotocols`, an ordered list of
subprotocol candidates. Connection events, frames, and session-only Ping/Pong activity are not
written into request files.

R1 rewrites only fields owned by the Biu schema. Unknown fields, comments, blank-line layout,
and original field order are not currently guaranteed to survive a Builder save; this boundary
is recorded in `Docs/adr/0001-workspace-toml-scope.md`. Every schema change gets a migration
fixture and a recovery backup before automatic migration.
