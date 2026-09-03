# Developer tools

Biu includes a local-only developer toolbox. Open it from the toolbar or the Command Palette;
the tools do not send input to a network service.

## Available tools

- **JSON Lab** formats, compacts, validates, escapes, unescapes, queries with JSONPath, and
  compares JSON documents.
- **JWT / Base64** inspects JWT header and payload data, verifies or creates HMAC tokens, and
  encodes or decodes Base64 text.
- **Hash / HMAC** calculates text digests, HMAC values, and file digests using the supported
  CryptoKit algorithms.
- **Time & IDs** converts Unix seconds, Unix milliseconds, and ISO 8601 values and generates
  UUID v4, UUID v7, and ULID values.
- **URL Tools** encodes and decodes URL values and displays URL components and query items.
- **Import cURL** parses common cURL commands and previews the resulting request before adding it
  to the active workspace.

## Response Diff

The response panel can compare the latest valid JSON response for the current request with an older
execution. The comparison uses the existing structured JSON diff, shows paths and baseline/current
values, and is available after at least two comparable responses have been recorded.

Only pretty-printed, redacted JSON is retained for this feature. Raw response bytes, cookies, and
tokens are not stored in the comparison history; an individual stored body is limited to 2 MiB.
Status, headers, plain-text bodies, and a standalone history browser remain future enhancements.

## Input and state behavior

Hash file input is available only in **Digest** mode. Switching to **HMAC** clears a previously
selected file, disables the file picker, and leaves HMAC operating on the text input and secret.
HMAC secrets are held by the view for the current operation and are not saved by the tool.

cURL import preserves the request protocol for `ws://`, `wss://`, `mqtt://`, and `mqtts://`
schemes. An `Accept: text/event-stream` header is recognized as an SSE request; other supported
URLs are imported as HTTP requests. Imported requests are written using the same workspace
storage path as requests created in the main editor.

The cURL parser intentionally supports a common command subset rather than the complete cURL
command language. It currently covers request methods, URLs, headers, cookies, basic auth, JSON,
form data, URL-encoded data, multipart fields, and the common transport flags that do not change
the request model.

## Code boundaries

The SwiftUI entry point and individual tool views live under `Sources/BiuApp/Tools/`. Shared
presentation components and localized status labels are in `DeveloperToolSupport.swift`. Parsing
and cryptographic or data-processing logic lives in `Sources/BiuCore/Tools/` and cURL parsing
lives in `Sources/BiuCore/Import/`, so tool views do not own networking tasks.
