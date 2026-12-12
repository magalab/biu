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
- **Import HAR** reads browser Network exports, filters likely API requests, previews a selected
  request, and removes captured credentials by default before import. Unsupported entries are
  skipped with a warning; multipart file fields require choosing the local file again.
- **SQLite Lab** opens local SQLite databases in an independent window, browses schema, table data,
  and structure, runs bounded SQL queries, edits data, and exports query results as CSV or JSON.

## SQLite Lab

SQLite Lab is intended for local development data, migration checks, test fixtures, and cache
inspection. It opens as a separate, resizable window so the schema, table data, and SQL result
views have enough space. Databases open directly against the selected file by default:

- **Read-only** can be enabled from the toolbar lock control to prevent mutations.
- **Save copy** explicitly exports the current database state to a new database file.
- Table row changes are staged until **Save changes**. Write SQL is confirmed and committed
  immediately in one transaction; schema changes are also committed immediately, with destructive
  changes requiring confirmation.

Opening a database never runs Biu migrations. Direct edit can write to the selected file, so use it
only when that is intentional; Biu's own `.biu/local.sqlite` is opened read-only because it is an
internal database.
Direct editing requires the selected location to be writable and able to create SQLite sidecars when
needed. If the direct-edit connection cannot be opened, SQLite Lab offers an explicit read-only
retry; it never silently switches to a writable temporary copy.
Files chosen from Finder or a sandbox-protected location keep their security-scoped access for the
whole open session. If a read-only SQLite connection cannot open the source directory (for example,
when a WAL database cannot create its shared-memory sidecar), SQLite Lab retries from a temporary
snapshot that includes the existing `-wal` and `-shm` files.
The read-only session accepts one read-only statement at a time; `ATTACH`, `DETACH`, extension
loading, mutating pragmas, and other write statements are rejected.

The left **Schema** navigator lists tables and views; indexes and triggers are shown in the selected
table's detail workspace instead of taking up navigation space. The bottom of the navigator shows
basic database information such as object counts, file size, journal mode, and WAL state. Select a
table or view to inspect its columns and indexes; double-click it to open its table-data view. Rows
are paginated, and
tables with a primary key or usable `rowid` support inline editing for NULL, text, integer, and
real values. Pending cell edits can be discarded or committed together with **Save changes** /
`Command-S`; BLOB cells, views, and tables without a stable row identifier remain read-only.
Use the workspace tabs to switch between **Structure**, **Data**, **Triggers**, **Info**, and
**SQL query**. The structure workspace has flat field and index panes with refresh controls.
In a direct-edit session, fields can be added or dropped, and user-created indexes can be added or
dropped; each schema change runs in a transaction and requires confirmation for deletion. SQLite
managed indexes, views, virtual-table limitations, and unsupported table migrations remain
protected by SQLite's own validation. Query result grids are read-only. The data grid supports column
resizing and temporary column hiding. The Info workspace shows the table definition and explicit
index definitions as separate semicolon-terminated statements in one CREATE SQL panel.

Query results are limited to 1,000 rows and 10 MiB of displayed values. Long values are truncated
in the table but can be copied from the cell context menu. CSV exports quote values according to
the CSV format and encode BLOB values as Base64; JSON exports represent SQL NULL as `null` and
also encode BLOB values as Base64. Database contents and SQL are kept in the current session and
are not written to the log.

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

cURL import preserves the request protocol for `ws://`, `wss://`, `mqtt://`, `mqtts://`,
`mqtt+ws://`, `mqtt+wss://`, and `mqtt+quic://`
schemes. An `Accept: text/event-stream` header is recognized as an SSE request; other supported
URLs are imported as HTTP requests. Imported requests are written using the same workspace
storage path as requests created in the main editor.

The cURL parser intentionally supports a common command subset rather than the complete cURL
command language. It currently covers request methods, URLs, headers, cookies, basic auth, JSON,
form data, URL-encoded data, multipart fields, and the common transport flags that do not change
the request model.

HAR import accepts HAR 1.x JSON files up to 50 MiB. It imports HTTP and HTTPS requests, including
query parameters, headers, cookies, JSON, URL-encoded forms, and multipart metadata. XHR/fetch,
GraphQL, non-GET, and JSON requests are marked as likely API requests. Authorization headers are
converted to the supported Bearer or Basic auth fields when possible; captured credentials,
cookies, token-like headers, and obvious sensitive form fields are removed or disabled by the safe
default import path. The current UI imports one selected request; collection/batch import remains
a future enhancement.

## Code boundaries

The SwiftUI entry point and individual tool views live under `Sources/BiuApp/Tools/`. Shared
presentation components and localized status labels are in `Sources/BiuApp/Tools/Shared/ToolSupport.swift`. Parsing
and cryptographic or data-processing logic lives in `Sources/BiuCore/Tools/`; cURL and HAR parsing
lives in `Sources/BiuCore/Import/`, so tool views do not own networking tasks.
