# Biu repository guide

This file describes the repository conventions for coding agents and maintainers.

## Project boundaries

- `Sources/BiuCore/Domain`: request models, validation, variables, JSON bodies, GraphQL AST/schema/validation,
  gRPC/MQTT models, assertions, diagnostics, and snapshots.
- `Sources/BiuCore/Workspace`: workspace TOML, migrations, atomic writes, file watching, and
  collection/request mutations.
- `Sources/BiuCore/HTTP`, `SSE`, `WebSocket`, `Execution`: URLSession transport, cookies, headers,
  limits, redirects, SSE/WebSocket clients, execution coordination, and response capture.
- `Sources/BiuCore/Persistence`: disposable local execution history (`LocalDatabase`) and SQLite Lab
  inspection/query/export (`SQLiteInspector`, `SQLiteStatementPolicy`, `SQLiteResultExporter`) backed by GRDB.
- `Sources/BiuCore/Import`, `Export`, `Secrets`, `Tools`: cURL/HAR import, cURL/MQTT export, Keychain
  secret storage, and local developer tools.
- `Sources/BiuCoreGRPC`: dynamic gRPC client, server reflection, schema cache/watcher, and protobuf codec.
- `Sources/BiuCoreMQTT`: MQTT v3.1.1/v5 client session and TCP/TLS/WebSocket/QUIC transport.
- `Sources/BiuApp`: macOS SwiftUI views, request editing, response presentation, protocol session
  services, Developer Tools, SQLite Lab, settings, and window/workspace coordination.
- `Tests`: Core, gRPC, MQTT, integration, and App-level tests.
- `Scripts`: formatting, secret scanning, packaging, icon generation, and DMG verification.

Keep storage, HTTP, validation, and redaction logic in `BiuCore`. Keep presentation and AppKit
window concerns in `BiuApp`. Do not move networking tasks into SwiftUI view bodies.

## Required validation

Run the smallest relevant check while iterating, then run the full check before handoff:

```bash
Scripts/swift.sh lint
swift test
swift build -c release
Scripts/swift.sh check
Scripts/secret-scan.sh
```

For packaging changes, also run:

```bash
VERSION=0.1.0 BUILD_NUMBER=1 Scripts/build-dmg.sh
Scripts/verify-macos.sh dist/Biu.app dist/Biu_0.1.0_arm64.dmg
```

The Swift formatter is strict. Use `Scripts/swift.sh format` for mechanical formatting and
keep formatting-only changes separate from behavior changes when practical.

## Coding conventions

- Target macOS 15 and Swift 6.
- Use two-space indentation in Swift and follow `swift format` output.
- Prefer native SwiftUI controls, especially `Button` for interactive elements.
- Use stable IDs for `ForEach`; do not use array offsets as identity for editable rows.
- Keep state ownership explicit. View-owned state stays private; pass editable state through
  bindings.
- Add or update tests for variable resolution, persistence, HTTP behavior, redaction, and
  workspace mutations when those areas change.
- Route user-visible text through the localization resources in
  `Sources/BiuApp/Resources/`.

## Security and data handling

- Never log URLs, headers, bodies, cookies, environment values, or tokens in clear text.
- Preserve the existing redaction rules when adding snapshots, diagnostics, response views, or
  exports.
- Treat full-response capture as sensitive raw data and keep its explicit opt-in behavior.
- Validate HTTP header names and values before constructing a URLRequest.
- Do not commit credentials, generated `.biu` data, build products, or local workspace files.

## Git and task boundaries

- Preserve unrelated user changes in a dirty worktree.
- Do not run `git reset --hard`, broad deletion commands, or history rewriting.
- Do not create commits, tags, releases, remotes, or push to GitHub unless the user explicitly
  asks for that operation.
- Before handing off, report changed files, validation results, and any untracked files that
  must be included in a future commit.

## Release workflow

Release tags use the `vMAJOR.MINOR.PATCH` form. The release workflow builds the arm64 DMG,
publishes the GitHub Release, and updates `magalab/homebrew-tap` using the
`HOMEBREW_TAP_TOKEN` Actions secret. Do not trigger a release merely to validate a code change.
See [`Docs/release.md`](Docs/release.md).
