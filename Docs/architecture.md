# Biu architecture

R1 is a local-first REST beta. The macOS GUI uses the shared `BiuCore` library for request
models, workspace persistence, and HTTP execution.

`BiuCore/Domain` owns request models, validation, variable resolution, assertions, JSON
Builder/Raw conversion, and immutable snapshots. `BiuCore/Workspace` owns TOML files, atomic
writes, migrations, and external-change handling. `BiuCore/Persistence` is the only area that
imports GRDB. `BiuApp` owns the macOS UI and does not move networking tasks into view code.

The source tree follows those boundaries: `BiuApp` is grouped into `App`, `Workspace`,
`RequestEditor`, `Response`, `Settings`, and `Services`; `BiuCore` is grouped into
`Domain`, `Execution`, `HTTP`, `Workspace`, `Persistence`, `Secrets`, and `Export`.
The GUI is the only executable target; cURL export remains a small core service, while
cURL import, the old CLI, the unused TextKit adapter, and the deferred WebSocket placeholder
are not part of the current product surface.

The R1 execution path is:

```text
Request TOML → validate → resolve environment/Keychain → PreparedRequest
             → ExecutionSnapshot → URLSession → redacted history/result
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

SSE, WebSocket, and gRPC are separate follow-on transports. They must not widen the R1 HTTP model by pretending persistent sessions are ordinary responses.
