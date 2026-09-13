# Biu architecture

R1 is a local-first API client beta. The macOS GUI uses the shared `BiuCore` library for request
models, workspace persistence, and HTTP execution, with GraphQL over HTTP preparation in `BiuCore`,
and gRPC and MQTT support provided by `BiuCoreGRPC` and `BiuCoreMQTT`.

`BiuCore/Domain` owns request models, validation, variable resolution, assertions, JSON
Builder/Raw conversion, and immutable snapshots. `BiuCore/Workspace` owns TOML files, atomic
writes, migrations, and external-change handling. `BiuCore/Persistence` is the only area that
imports GRDB. `BiuApp` owns the macOS UI and does not move networking tasks into view code.

The source tree follows those boundaries: `BiuApp` is grouped into `App`, `Workspace`,
`RequestEditor`, `Response`, `Settings`, `Services`, and `Tools`; `BiuCore` is grouped into
`Domain`, `Execution`, `HTTP`, `SSE`, `WebSocket`, `Workspace`, `Persistence`, `Secrets`,
`Export`, `Import`, and `Tools`. The GUI is the only executable target; cURL export/import and
developer-tool processing remain small core services.
Protocol-specific third-party adapters stay isolated in `BiuCoreGRPC` and `BiuCoreMQTT`.
The TextKit 2 decision remains deferred until large-document performance justifies it.

The HTTP execution path is:

```text
Request TOML → validate → resolve environment/Keychain → PreparedRequest
             → ExecutionSnapshot → URLSession → redacted response history/result
```

GraphQL over HTTP uses the same transport and execution boundary, but has a protocol-specific
configuration and envelope/response layer:

```text
GraphQL request TOML → parse operation/resolve variables → JSON envelope
                    → ExecutionSnapshot → URLSession → redacted JSON + error summary
```

GraphQL query and mutation requests use POST and the operation kind drives production confirmation:
queries are treated as read-only, while mutations and unparseable documents fail closed. Optional
SDL or endpoint-introspection schemas are loaded by `GraphQLSchemaSessionService`, cached by workspace,
endpoint, kind, and fingerprint, and validated by the Core AST/schema validator without making basic
execution depend on a schema. GraphQL errors remain separate from the response body so partial data
and errors-only responses remain valid JSON for preview, assertions, history, and diff.

The persistent-session path keeps the same preparation and snapshot boundary, then hands the
connection to a protocol-specific client and app service:

```text
Request TOML → validate/resolve → PreparedRequest → session transport
             → SSE/WebSocket/GraphQL WS/MQTT service → Session UI + bounded metadata/history
```

GraphQL Subscription has its own `graphql-transport-ws` state machine. It sends
`connection_init`, waits for `connection_ack`, sends one `subscribe` envelope, handles
`next`/`error`/`complete` and ping/pong, and closes the lower-level WebSocket on cancellation.
Subscription events are redacted and bounded in a dedicated panel; they do not enter the one-shot
HTTP `ResponseState`.

Workspace switching is coordinated as a lifecycle transition. The target manifest, settings,
environment index, request index, local database, and file watcher are prepared before the active
workspace state is replaced. If preparation fails, the current workspace and sidebar selection
remain unchanged. Sidebar selection callbacks own navigation side effects, while row expansion and
selection changes use the same controlled selection path.

`BiuCoreMQTT` owns the EMQX `swift-mqtt` adapter and exposes only prepared MQTT values and
ordered session events to `BiuApp`; it does not leak third-party packet types into the editor.
MQTT supports TCP/TLS, QUIC, and MQTT over WebSocket endpoints, MQTT 3.1.1/5.0, subscriptions,
publish, and bounded message display. Endpoint schemes are `mqtt://`, `mqtts://`, `mqtt+ws://`,
`mqtt+wss://`, and `mqtt+quic://`; WebSocket paths are passed to the broker and default to `/mqtt`.
The default `automatic` protocol selection uses MQTT 5.0 for QUIC and MQTT 3.1.1 for the other
MQTT transports; explicit protocol selections remain available.
The app resolves
request/environment/Keychain variables before constructing the adapter;
the session retains the resolved environment identity for production publish confirmation and
redacts resolved broker, topic, payload, and error values before presentation or history storage.
The event stream is bounded by both 1,000 events and 5 MiB of payload data; an individual payload
larger than 5 MiB is dropped. `MQTTSessionTransport` is the session service boundary:
`events`, `droppedEventCount`, `connect`, `subscribe`, `publish`, and `disconnect` are the only
transport operations. `connect` returns safe CONNACK details, `subscribe` returns one structured
SUBACK result per prepared filter, and `publish` returns optional PUBACK details (QoS 0 has no
PUBACK). `MQTTReasonCode` keeps the packet family, raw code, standard name, and success state;
`MQTTPropertyDetail` is a display-ready property value. The adapter redacts authentication data
and user-property values before creating property details, while the App service applies the
request secret redactor to the remaining broker-provided text. Disconnect events include their
source and reason code when swift-mqtt exposes one. History stores only reason codes and property
counts, never property values; the live App service may retain the complete redacted property list
for the current session panel.

The prepared request carries the validated reconnect policy alongside the resolved connection
values, so the service does not re-read retry behavior from the editable request after preparation.
`MQTTSessionService` has a production default using `MQTTClientSession` and `KeychainSecretStore`,
while tests can inject a transport factory and a secret lookup without touching a broker or the
real Keychain. The adapter explicitly leaves swift-mqtt's retrier disabled; when a request opts into
the bounded reconnect policy, the session service owns the limited attempts and capped exponential
backoff. It never implicitly retries a publish whose delivery result is uncertain. Optional manual
publishes may be kept in a bounded in-memory queue while reconnecting, then sent once after a new
connection is ready; if a queued publish fails during a flush, it is put back at the front of the
queue and the failed connection consumes a reconnect attempt. An initial publish-on-connect
failure is reported as a terminal session failure rather than retried, because the broker may
have received the publish before its result became uncertain. MQTT custom CA trust and mutual TLS
are configured through Keychain secret references; raw certificate material never enters TOML, snapshots, or history. Configured HTTP proxy support
applies to the HTTP/SSE/WebSocket URLSession transports. MQTT and gRPC reject a configured workspace
HTTP proxy because their current native transports do not expose a compatible proxy path; MQTT over
QUIC also requires a broker/client combination that supports the same QUIC stream mode. MQTT
requests can configure an MQTT Last Will and MQTT 5 session expiry. A clean session requests a new
session; a persistent session resumes by client ID and uses the maximum expiry supported by the
current swift-mqtt API. A custom MQTT 5 expiry is available for clean-start sessions. The public
swift-mqtt 1.5.2 API exposes Last Will QoS as QoS 0, so Biu does not present an unsupported Will QoS
control in the editor.

MQTT request assertions are evaluated by `MQTTSessionService` for every incoming message and are
aggregated for the lifetime of the session. The supported message targets are topic, UTF-8/raw
Base64 payload, JSON Pointer, QoS, and retain; the first failure is retained while later messages
continue to be counted. The session panel filters the bounded, already-redacted message buffer
and exports the visible rows as CSV or JSON. Text payloads are exported as UTF-8 and binary
payloads as Base64; export does not read raw payloads or bypass the service redaction boundary.

The session service intentionally keeps three related but distinct outcomes. `MQTTSessionState`
is the internal lifecycle (`idle`, `connecting`, `reconnecting`, `connected`, `subscribed`, `stopping`, or
`failed`); `MQTTSessionStatus` is the user-facing status text such as `subscribing`, `published`,
or `received`; and execution history stores terminal strings such as `completed`, `cancelled`,
or `failed`. A normal broker close ends in `idle`/`disconnected`, while an explicit stop records a
cancelled history entry. Preparation failures occur before an execution snapshot is started and
therefore do not create a history record; connection and session failures after start do.

An MQTT request starts one session: subscriptions are sent after the connection opens, the
optional publish-on-connect message is sent after subscriptions succeed, and the session panel
can issue additional publishes while the session remains connected. Session operations carry a
generation token so a stop, request switch, or remote close cannot append late publish results to
a newer session. A normal disconnect preserves a persistent session but suppresses its Last Will;
an unexpected broker-visible disconnect allows the configured Last Will to be published. Production
publish confirmation is shared by the request send action and the session-panel publish action.

The gRPC execution path validates and resolves the request, loads a local proto or server
reflection schema, then uses the dynamic codec and NIO transport. HTTPS uses system trust by
default; an optional workspace or security-scoped PEM CA is passed to both reflection and RPC
transports without disabling hostname verification:

```text
Request TOML → validate/resolve → schema catalog → dynamic codec → gRPC transport
             → ExecutionSnapshot → redacted history/result
```

The request editors use native SwiftUI text controls. The HTTP client keeps cookies in a
`CookieJar` owned by the workspace/environment session,
bounds response memory at 10 MiB by default, preserves cancellation, limits concurrent runs
to four, supports an explicit proxy configuration, and strips sensitive headers on cross-origin
redirects. SQLite history is disposable: migrations add execution metadata and bounded redacted JSON
response data, old runs are purged after 30 days, and a corrupt database is copied aside before being
rebuilt. An explicit full-body capture streams to `.biu/responses/` without replacing the bounded
in-memory response cache.
OSLog lifecycle events use fixed categories and never include request bodies; an opt-in
diagnostics exporter writes only run metadata and already-redacted snapshots.

The developer toolbox is a local-only SwiftUI surface. Its views handle input state and
presentation, while JSON, URL, time/ID, encoding, hashing, JWT, cURL parsing, and SQLite inspection
logic stays in `BiuCore`. The toolbox does not create networking tasks. cURL import returns a
request document; workspace coordination then performs the normal persistence and selection
transition. SQLite Inspector uses an independent read-only connection, staging a temporary
read-only snapshot only when the source directory cannot support that connection. Direct-edit
connections point at the user-selected file; if that connection cannot be opened, the UI offers an
explicit read-only retry instead of creating a writable temporary copy. The SQLite Lab is hosted in
its own resizable SwiftUI window; table row edits are parameterized in `BiuCore` and committed as
one transaction. It never reuses `LocalDatabase` migrations for user-selected files.

SSE, WebSocket, and MQTT are separate session transports layered beside the R1 HTTP path. Their
services own the networking tasks and their session panels expose protocol-specific metadata;
they must not widen the R1 HTTP model by pretending persistent sessions are ordinary responses.
SSE core, WebSocket support, and MQTT TCP/TLS/WebSocket support are implemented. gRPC supports unary,
client-streaming, and server-streaming calls with local proto files or server reflection. Client-streaming
requests use a JSON array with one protobuf message per element; bidirectional-streaming calls remain
unsupported by the current execution UI.
