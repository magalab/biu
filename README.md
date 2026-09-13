# Biu

Biu is a native, local-first API client for macOS, with REST, GraphQL, SSE, WebSocket, gRPC, and MQTT
support. Requests, collections, and environments are stored as ordinary files so a workspace can
be inspected, backed up, and versioned with Git.

> Biu is currently an R1 beta. The file format and product surface may still evolve.

## Features

- Workspaces with nested collections and Git-friendly TOML request files
- Query parameters, headers, authentication, JSON, form, and multipart request bodies
- Request and environment variables such as `{{base_url}}`
- JSON, image, audio, and video response previews
- Response headers, cookies, search, assertions, and execution history
- SSE event sessions with reconnect, bounded buffering, and connection metadata
- WebSocket sessions with text/binary frames, subprotocols, close metadata, and ping/pong
- gRPC unary, client-streaming, and server-streaming calls with local proto files or server reflection
- GraphQL query/mutation over HTTP, SDL or endpoint introspection schema diagnostics, completion metadata,
  and one-operation `graphql-transport-ws` subscriptions with bounded redacted events
- MQTT 3.1.1/5.0 sessions over TCP/TLS, WebSocket/WSS, and MQTT-over-QUIC endpoints with subscriptions, publish, custom CA,
  mTLS via Keychain references, bounded opt-in reconnect with optional in-memory publish queue,
  per-message assertions, filtering, and CSV/JSON export
- cURL export/import and a local developer toolbox for JSON, JWT/Base64, Hash/HMAC, time/ID, URL,
  and SQLite workflows
- Optional full-response capture
- English and Simplified Chinese UI
- Native SwiftUI interface for macOS 15 or later

## Install

After the first tagged release, install the Homebrew cask with:

```bash
brew install --cask magalab/tap/biu
```

Prebuilt DMGs are also published on the [GitHub Releases page](https://github.com/magalab/biu/releases).
The beta builds are ad-hoc signed rather than notarized. macOS may require opening the app
from Finder and confirming **Open** in Privacy & Security.

## Build from source

Requirements:

- macOS 15 or later
- Swift 6 and macOS Command Line Tools

```bash
git clone https://github.com/magalab/biu.git
cd biu
swift package resolve
Scripts/swift.sh check
swift run biu
```

To create a local DMG:

```bash
VERSION=0.1.0 BUILD_NUMBER=1 Scripts/build-dmg.sh
Scripts/verify-macos.sh \
  dist/Biu.app \
  dist/Biu_0.1.0_arm64.dmg
```

The package script targets Apple Silicon (`arm64`) macOS builds.

The gRPC compatibility boundary and opt-in acceptance checks are documented in
[`Docs/grpc-testing.md`](Docs/grpc-testing.md).

The DMG build uses the checked-in `AppIcon.icns`, so normal development and packaging do
not require the full Xcode application. To intentionally regenerate the icon after changing
`logo.png`, run `Scripts/create-icon.sh` on macOS, review the result, and commit the updated
`AppIcon.icns`.

## Workspace and data

A workspace is a directory containing `workspace.toml`, request collections, and optional
environment files. Biu keeps local execution history and response captures under `.biu/`; that
directory is ignored by Git by default.

MQTT requests open a long-lived session. Configure `mqtt://`, `mqtts://`, `mqtt+ws://`,
`mqtt+wss://`, or `mqtt+quic://` endpoints, subscriptions, and an optional publish-on-connect
message, Last Will, MQTT 5 session behavior, and optional TLS/PKCS#12 settings in the request file;
certificate material must be stored in Keychain secrets. Once connected, the MQTT session panel can
publish additional messages. Persistent sessions use `clean_session = false`; custom MQTT 5 expiry
is available for clean-start sessions. The current adapter sends Last Will at QoS 0.
Incoming messages can be checked against request assertions, filtered in the bounded session list,
and exported as redacted CSV or JSON.
The QUIC endpoint is implemented through the pinned `swift-mqtt` adapter and has model, TLS,
construction, and import coverage. New MQTT requests use automatic protocol selection: MQTT 5.0
for QUIC and MQTT 3.1.1 for other MQTT transports; explicit protocol versions remain available.
The default local Mosquitto fixture does not provide a QUIC listener, so broker-specific QUIC
interoperability remains an explicit follow-up validation.
See [`Docs/file-format.md`](Docs/file-format.md) for the MQTT TOML schema and
[`Docs/architecture.md`](Docs/architecture.md) for transport boundaries and limits.
See [`Docs/mqtt-testing.md`](Docs/mqtt-testing.md) for the local broker integration test setup.
See [`Docs/developer-tools.md`](Docs/developer-tools.md) for the local developer toolbox and
cURL import behavior.

Full-response capture stores raw bytes and may include cookies, authorization headers, tokens,
or other sensitive data. Review captured files before sharing them. See
[`Docs/file-format.md`](Docs/file-format.md) for the workspace format and
[`Docs/architecture.md`](Docs/architecture.md) for the application boundaries.

## Development

The repository uses Swift Format in strict mode:

```bash
Scripts/swift.sh format  # format Sources/ and Tests/
Scripts/swift.sh lint    # strict formatting check
Scripts/swift.sh check   # strict lint plus the full test suite
```

CI also runs the secret scan, debug and release builds, and the macOS packaging verification.
Tagged releases build an arm64 DMG, publish a GitHub Release, and update the cask in
`magalab/homebrew-tap`. See [`Docs/release.md`](Docs/release.md) for the release workflow.

## License

Biu is distributed under the [MIT License](LICENSE).
