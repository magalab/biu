# Biu architecture

R1 is a local-first API client beta. The macOS GUI uses the shared `BiuCore` library for request
models, workspace persistence, and HTTP execution, with gRPC support provided by `BiuCoreGRPC`.

`BiuCore/Domain` owns request models, validation, variable resolution, assertions, JSON
Builder/Raw conversion, and immutable snapshots. `BiuCore/Workspace` owns TOML files, atomic
writes, migrations, and external-change handling. `BiuCore/Persistence` is the only area that
imports GRDB. `BiuApp` owns the macOS UI and does not move networking tasks into view code.

The source tree follows those boundaries: `BiuApp` is grouped into `App`, `Workspace`,
`RequestEditor`, `Response`, `Settings`, and `Services`; `BiuCore` is grouped into
`Domain`, `Execution`, `HTTP`, `SSE`, `WebSocket`, `Workspace`, `Persistence`, `Secrets`,
and `Export`. The GUI is the only executable target; cURL export remains a small core service.
The TextKit 2 decision remains deferred until large-document performance justifies it.

The HTTP execution path is:

```text
Request TOML → validate → resolve environment/Keychain → PreparedRequest
             → ExecutionSnapshot → URLSession → redacted history/result
```

The persistent-session path keeps the same preparation and snapshot boundary, then hands the
connection to a protocol-specific client and app service:

```text
Request TOML → validate/resolve → PreparedRequest → session transport
             → SSE/WebSocket service → Session UI + bounded metadata/history
```

The gRPC execution path validates and resolves the request, loads a local proto or server
reflection schema, then uses the dynamic codec and NIO transport:

```text
Request TOML → validate/resolve → schema catalog → dynamic codec → gRPC transport
             → ExecutionSnapshot → redacted history/result
```

The request editors use native SwiftUI text controls. The HTTP client keeps cookies in a
`CookieJar` owned by the workspace/environment session,
bounds response memory at 10 MiB by default, preserves cancellation, limits concurrent runs
to four, supports an explicit proxy configuration, and strips sensitive headers on cross-origin
redirects. SQLite history is disposable: migrations add execution metadata, old runs are purged
after 30 days, and a corrupt database is copied aside before being rebuilt. An explicit full-body
capture streams to `.biu/responses/` without replacing the bounded in-memory response cache.
OSLog lifecycle events use fixed categories and never include request bodies; an opt-in
diagnostics exporter writes only run metadata and already-redacted snapshots.

SSE and WebSocket are separate session transports layered beside the R1 HTTP path. Their
services own the networking tasks and their session panels expose protocol-specific metadata;
they must not widen the R1 HTTP model by pretending persistent sessions are ordinary responses.
SSE core and WebSocket first-stage support are implemented. gRPC supports unary and
server-streaming calls with local proto files or server reflection; client-streaming and
bidirectional-streaming calls remain unsupported by the current execution UI.
