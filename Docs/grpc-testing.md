# gRPC testing

Run the focused checks with:

```sh
swift test --filter GRPC
```

The fixture runs a real grpc-swift HTTP/2 server on an ephemeral loopback port.
It requires no Docker service or public endpoint. The TLS test uses
`/usr/bin/openssl` to create a short-lived test certificate and key in a temporary
directory, which is removed when the test finishes. No trust store is modified.

Current coverage:

- Plaintext unary, client-streaming and server-streaming calls, ordered responses, initial metadata
  and trailers, and INVALID_ARGUMENT / UNAUTHENTICATED / INTERNAL status codes.
- Client-streaming sends a JSON array of request message objects and receives one response message;
  the loopback fixture verifies both messages are delivered in order.
- Nested messages, enums, repeated fields, maps and oneof response decoding.
- Local proto imports through explicitly selected import paths, including canonical JSON
  round-trips for `google.protobuf.Timestamp`, `Duration`, `Any`, `int64`, and `bytes`.
- Declared proto2 extension fields, and proto2 group descriptors received through descriptor-set
  loading, preserve JSON and protobuf wire round-trips. Local source files containing group syntax
  are rejected because the current source parser cannot preserve `TYPE_GROUP`.
- Malformed request JSON and truncated protobuf response bytes.
- Unary deadline expiry and cancellation after the server has accepted a request.
- Server-streaming cancellation after multiple messages, with the received messages delivered to
  the App response state before cancellation is reported.
- TLS with a test-local trust root and full certificate verification; rejection
  with system trust; rejection when a trusted client offers only HTTP/1.1 ALPN
  to a server requiring gRPC ALPN.
- Reloading a workspace proto after an atomic replacement changes the catalog
  fingerprint and method discovery.
- Server Reflection descriptors use a bounded in-memory cache keyed by the endpoint,
  enabled metadata, custom-CA digest, and response limit; explicit schema refresh bypasses
  the cache and the cache never stores metadata or certificate bytes. A resolver-level
  integration test verifies that reload re-fetches descriptors, replaces the cached catalog,
  and subsequent loads use the refreshed entry.
- Reflection metadata and deadlines are forwarded to the transport, and cancellation of an
  in-flight reflection request propagates to the caller.
- Client-streaming history records a stable one-response summary, while gRPC failure and
  cancellation paths reload history after recording the final run state.
- App metadata projection masks sensitive initial/trailing metadata, binary
  values, and known secrets.

## Schema compatibility boundary

The runtime schema path currently accepts both proto2 and proto3 descriptors. The tested JSON and
wire-format surface includes scalar fields, `int64`/`uint64` decimal strings, enums (including
numeric enum values), nested messages, repeated fields, maps, oneof fields, proto3 optional
presence, and the imported `Timestamp`, `Duration`, and `Any` well-known types. JSON input is
strict: unknown fields, wrong scalar types, fractional values for integral fields, and multiple
fields from the same oneof are rejected before the upstream dynamic mapper runs.

Declared protobuf extension fields are registered on their extendee when that descriptor is part of
the loaded set, and are covered by strict JSON and binary round-trip tests. Proto2 group fields are
also covered when supplied through a descriptor set or Server Reflection; their group wire type is
preserved. The current `SwiftProtoParser` 0.9.0 public source pipeline loses that wire-type marker,
so local `.proto` files containing group declarations are rejected explicitly instead of being
encoded as ordinary length-delimited messages. Extension ranges without declared fields remain
non-editable and produce a warning when loading the schema.

The following remain intentionally outside the current compatibility matrix: Protobuf Editions and
the semantic execution of custom options. Custom options are retained as descriptor metadata and
produce a non-blocking schema warning; they do not change Biu's JSON/protobuf encoding. Unsupported
schema features must not silently create a partial method or fall back to an older catalog.

This boundary is a product constraint, not a claim that the upstream parser or reflection runtime
cannot represent those features. Expanding it requires a dedicated compatibility fixture and a
review of JSON mapping, wire encoding, and editor behavior.

The fixture preserves test-body errors through graceful server shutdown. It must
not suppress deadline or transport errors in a generic cleanup handler: doing so
can skip subsequent assertions and produce a false pass.

RPC errors raised before the response handler are normalized at the executor
boundary. Deadline expiry remains gRPC status 4. A cancelled calling task surfaces
as `CancellationError`, even if the transport wraps its underlying cancellation.

## Remaining acceptance

These checks do not establish release-wide interoperability. External endpoint
acceptance is intentionally opt-in and must be run only against an endpoint and
schema supplied by the caller. This repository does not document or provide a
shared remote service.

The repeatable opt-in test is kept in
`Tests/BiuCoreGRPCTests/GRPCRemoteAcceptanceTests.swift` and is skipped by the
normal test suite. Enable it with caller-provided values:

```sh
BIU_RUN_GRPC_REMOTE_ACCEPTANCE=1 \
BIU_GRPC_REMOTE_ENDPOINT=http://127.0.0.1:50051 \
BIU_GRPC_REMOTE_PROTO=/path/to/local/acceptance.proto \
swift test --filter GRPCRemoteAcceptanceTests
```

The normal test suite skips the test when either endpoint or schema is not
provided; it never falls back to a public or private infrastructure endpoint.

A separate TLS + metadata-auth fixture is available under
`Tests/Fixtures/GRPCTLSAuth`. It is intended to run locally or on an explicitly
configured test host with a short-lived private CA that is not installed in the
system trust store. The fixture covers authenticated success, `UNAUTHENTICATED`,
`INVALID_ARGUMENT`, trailers, server streaming, and imported/enum/oneof responses.

An optional Reflection fixture may be run from a separately managed test
environment. Its endpoint, authorization metadata, and optional CA must be
provided through environment variables; no shared host, certificate, or token is
part of this repository.

The public Reflection cache acceptance can be repeated with:

```sh
BIU_RUN_GRPC_REFLECTION_FIXTURE=1 \
BIU_GRPC_REFLECTION_ENDPOINT=https://127.0.0.1:19005 \
BIU_GRPC_REFLECTION_AUTHORIZATION="$BIU_TEST_AUTHORIZATION" \
swift test --filter GRPCRemoteAcceptanceTests/testReflectionFixtureSchemaCacheHitAndReloadAcceptance
```

The release acceptance checklist covers TLS, authentication metadata, non-OK status,
deadlines, trailers, proto imports, and enum/oneof messages. Run it from a machine
where the Swift process has direct outbound TCP access, and record the endpoint
implementation/version and sanitized results without credentials.

GUI acceptance should use the local TLS/auth fixture or a separately configured
test environment. Authentication values, certificate paths, and endpoint details
must not be committed to documentation, snapshots, or test source.
Local schema coverage includes automatic editor refresh through `GRPCSchemaFileWatcher`;
server-reflection loads can reuse the bounded in-memory cache, while explicit refresh performs a
network request. The opt-in public fixture test also verifies a real cache hit with an unusable
deadline followed by a forced network reload and cache replacement.

Server-streaming cancellation with retention of already received messages is covered by the local
fixture and App response-state tests. User-facing bidirectional streaming is outside the current
product scope; the underlying bidirectional transport remains for Server Reflection.
Client-streaming core execution and the request editor's JSON-array format are covered locally and by
the grpcbin acceptance run. The TLS/auth fixture and release App GUI/history run cover the remaining
real-endpoint checklist. Reflection protocol, failure paths, cache hit, and explicit reload are
covered for the retained public fixture; the open follow-up item is broader protobuf semantic
compatibility.
