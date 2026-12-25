# Playlist Import, Parsing and Storage

**Status:** code-correlated implementation reference.

This document describes the current playlist/import/catalog pipeline as implemented by the Dart and SQLite source in this repository. When older plans, benchmarks, or prose disagree with the code, the code and migration/tests are authoritative.

Related documents:

- [Playlist import performance implementation plan](playlist-import-performance-implementation.md)
- [Current architecture](architecture.md)
- [Import performance measurements](import-performance.md)
- [Catalog import and browsing redesign](catalog-import-and-browsing-redesign.md)
- [Append-only storage migrations](../lib/services/storage/storage_migrations.dart)
- [OTLP telemetry](telemetry.md)

## 1. Executive summary

The current pipeline is isolate-based for download/parse and memory-forward for
the complete parsed playlist:

```text
Configured M3U/Xtream source
  -> PlaylistsController resolves credentials/URL
  -> CatalogSyncService decides cache-first versus network refresh
  -> Eligible unchanged direct sources can complete on HTTP 304
  -> CatalogImportWorker downloads/parses in a separate Dart isolate
  -> CatalogImporter retains all parsed rows in memory
  -> Warm refresh compares against one in-memory key/hash/ordinal snapshot
  -> One SQLite transaction bulk-loads or reconciles the catalog
  -> CatalogSearchIndexer builds FTS in bounded background batches
  -> CatalogQueryService pages results for UI features
```

There are two main import modes:

- **Cold:** no `items` exist for the playlist. All accepted parsed rows are collected in memory, then inserted with groups and FTS queue rows in one transaction that also derives series and marks the session complete.
- **Warm:** one query loads existing `item_key`, `content_hash`, and `ord` values into memory. All incoming parsed rows are retained and compared in memory. Seen keys and changed rows are staged inside the same transaction that reconciles groups, items, removals, moved ordinals and derived series.

The previous warm catalog remains available while a warm import is running. Scratch `import_rows` and `import_seen` rows are cleaned on success or cancellation. Recovery marks abandoned sessions and cleans cold/warm scratch state at startup.

## 2. Implemented source flow

### 2.1 Source configuration

`lib/services/settings/settings_repository.dart` owns source configuration:

- `PlaylistSourceKind.url`: direct M3U/M3U8 URL.
- `PlaylistSourceKind.xtream`: server, username and password.
- Xtream resolves to a combined M3U compatibility URL:

```text
{normalized-server}/get.php
  ?username=...
  &password=...
  &type=m3u_plus
  &output=m3u8
```

The plain source URL is resolved in the settings repository. Credentials remain behind `PlaylistSecretStore` and must not enter URLs/logs/OTLP attributes.

Xtream metadata is a separate lazy provider path. Movie and series metadata APIs do not currently participate in the primary catalog import.

### 2.2 Sync policy

`lib/services/catalog/catalog_sync_service.dart` decides whether to import:

1. Resolve or create the playlist ID.
2. Count existing items.
3. If the cache-only policy is active, return cached rows without network work.
4. If cache-first and the catalog is populated, check refresh settings and `next_refresh_at`.
5. A populated catalog without refresh settings or with an overdue refresh continues to network import.
6. Manual refresh still reaches the importer.
7. The search index is paused during import and resumed afterward.

Refresh scheduling uses `playlist_settings.refresh_enabled`, `refresh_mode`,
and `next_refresh_at`. After a successful full import from a direct response,
a strong ETag can be used in `If-None-Match`. A matching HTTP 304 completes
without downloading or parsing the playlist, loading the warm item snapshot,
or reconciling catalog rows. Previously queued search indexing can still run.

The playlist's body metadata is stored after a completed cold or warm import:

- `source_content_hash`
- `source_content_length`
- `source_etag`
- `source_last_modified`
- `last_checked_at`
- `last_changed_at`

The validator is bound to the exact requested source fingerprint, source
revision, import semantics version and committed item count. The latest session
must have succeeded; the 304 transaction rechecks the binding, count and
absence of concurrent imports before recording an `unchanged` session. A source
edit, failed/cancelled import, changed version or missing metadata requires a
full import. Older catalogs need one successful full import to establish this
binding. Weak ETags and Last-Modified alone are not used. Redirected responses
are imported normally; a conditional redirect is retried unconditionally
without forwarding the validator. Unexpected or mismatching 304 responses
fail safely. This relies on providers correctly implementing strong ETags.

### 2.3 UI/controller progress

`lib/state/playlists_controller.dart` owns user-visible refresh state and friendly errors.

It reports:

- root import started/succeeded/failed events;
- phase-specific `CatalogImportProgress` during imports and refreshes, independent
  of the verbose diagnostics preference;
- callback throttling of roughly 200 ms;
- active issue and status transitions;
- cancellation through `CatalogRepository.cancelImport`.

`CatalogImportCoordinator`:

- deduplicates concurrent imports for the same playlist;
- gives subscribers one shared job;
- exposes download, parsing, import, indexing and terminal phases;
- invokes cancellation callbacks;
- exports throttled progress heartbeats and completion events to OTLP when configured.

The UI displays progress for new playlists, phone pairing and refreshes.
Startup and Settings show the current Xtream section when known; changes in
section and the start of its import are reported without waiting for the
normal progress-notification throttle.
The per-playlist **Every startup** interval refreshes the active playlist on
app startup and other playlists on first selection in the session. A successful
refresh is remembered for that source revision in memory; failed attempts can
retry, and existing cached content remains available on automatic failure.
Download bytes and item counts are phase-specific, not a promise that the
catalog has been committed. Finalization is indeterminate; search indexing is
queued in the background rather than reported as already complete.

## 3. Worker download and parsing

### 3.1 Worker lifecycle

`lib/services/catalog/catalog_import_worker.dart` starts an isolate and communicates by `SendPort`/`ReceivePort`.

Worker responsibilities:

- construct a 1,000-row batch target;
- create the HTTP client;
- set User-Agent and Accept headers;
- apply connection, request and idle timeout behavior configured by the HTTP constants;
- decode UTF-8 streaming response chunks;
- incrementally hash the received text;
- feed text slices to `M3uStreamingParser`;
- classify and normalize rows;
- send bounded full-row batches directly when `sendAllRows` is enabled by the cold/warm importers;
- retain each received row batch in the importer until its atomic bulk transaction;
- retain the generic key-selection protocol for callers that need row filtering;
- wait for acknowledgement before advancing;
- cancel immediately by killing the isolate and closing ports.

The worker is responsible for parsing CPU, so the current production path no longer performs a single synchronous whole-playlist `M3uParser.parse()` call on the UI isolate.

### 3.2 Streaming parser behavior

`lib/services/catalog/m3u_parser.dart` and `M3uStreamingParser` consume incremental text.

Implemented characteristics:

- line scanning instead of materializing a list of every source line;
- `#EXTINF` metadata followed by stream URL as one record;
- quoted comma handling for the title separator;
- retained metadata limited to `tvg-id`, `tvg-name`, `tvg-chno`, `xui-id`, `type`, and `content-type`;
- relative URLs resolved against the playlist source URL;
- absolute schemes detected without a full `Uri` parse on the common path;
- live versus VOD/episode classification by hints and Xtream URL paths;
- rejected invalid title/URL records;
- duplicate URL occurrence tracking for stable identity.

Current parser identity inputs are the source namespace, stream URL, title and duplicate occurrence. The catalog key is a 64-bit item key rather than the user's stream URL.

`lib/services/catalog/catalog_hash.dart` derives:

- a stable `item_key`;
- a 64-bit `content_hash` for import comparisons;
- a 64-bit `series_key` for episode-derived series.

The content hash covers catalog fields relevant to a refresh. `ord` is tracked separately so moves can be detected without forcing a content update.

### 3.3 Network and cancellation

The worker reports:

- HTTP status;
- response content length;
- ETag;
- Last-Modified;
- bytes received;
- parsed item count;
- items rejected;
- duplicate URL count;
- body hash;
- network and worker diagnostics.

Credential-bearing URL and native error text are redacted before telemetry. `CatalogImportWorkerException` retains sanitized network diagnostics and a redacted stack context.

The worker rejects HTTP 206, responses with `Content-Range`, and multipart
byte-range responses. HTTP framing failures such as a prematurely closed body
also fail the import. Compressed response lengths are not compared to decoded
text lengths.

Cancellation kills the worker isolate, completes cancellation state, and cleans import scratch state. A cancellation that reaches SQL cleanup is marked `cancelled` rather than `failed`.

## 4. Cold import behavior

A cold import is selected when `items` contains no rows for the playlist ID.

### 4.1 Writes

`CatalogImporter._importColdBody()`:

1. Verifies that existing item count is still zero.
2. Inserts an `import_sessions` row with tier `cold_import` and state `running`.
3. Starts the worker with every batch index selected.
4. Collects all accepted rows in `parsedRows` while the worker runs; no catalog rows are written yet.
5. Rejects an empty result or any detected invalid/incomplete record, then opens one bulk-load transaction.
6. Inserts missing groups, resolves group IDs, and inserts up to 50 item rows per multi-row SQL statement.
7. Queues FTS upserts with one set-based `INSERT ... SELECT`.
8. Recounts groups, derives `series_v8`, marks the session `done`, and commits.
9. Notifies the background indexer.

Cold import does not expose a partial catalog: rows become visible when the
single bulk-load transaction commits. The session row exists during download
and collection so progress and cancellation remain observable.

### 4.2 Failure or cancellation

If a cold import fails or is cancelled, the bulk transaction rolls back. The
cleanup path `_cleanupFailedColdImport()` also deletes any rows for the playlist
and marks the session:

- FTS queue rows for the playlist;
- live `items`;
- `series_v8`;
- `groups`.

It then marks the import session `cancelled` or `failed` and records redacted byte/item/error fields.

Startup recovery also deletes the cold catalog and import scratch rows for abandoned sessions.

Because all cold catalog rows and finalization share one transaction, a failed
or cancelled bulk write does not expose a partial catalog. A process kill during
the transaction rolls it back; startup recovery marks the still-running
session aborted and cleans residual session data.

## 5. Warm import behavior

A warm import is selected when `items` contains at least one row for the playlist ID.

### 5.1 In-memory diff

At warm-import start, `_loadWarmItemIndex()` reads the existing
`item_key`, `content_hash`, and `ord` columns once into an in-memory map. The
worker then parses the incoming playlist and the importer retains every parsed
row in memory. After parsing, a Dart pass compares each row against the map:

- missing key -> new;
- existing hash differs -> changed;
- existing hash matches but ordinal differs -> moved;
- equal hash and ordinal -> unchanged.

The current strategy deliberately keeps the full parsed incoming row list and
the existing key/hash/ordinal map in memory. It avoids per-batch database probes
and retains only a changed-row subset for item upserts. Raw HTTP response bytes
are still decoded and parsed incrementally in the worker; a second full raw-body
copy is not retained.

### 5.2 Atomic staging and reconciliation

After the in-memory diff, seen keys and changed/full rows are inserted into
`import_seen` and `import_rows` inside the same transaction that performs final
reconciliation. Item insertion is chunked at 50 rows per multi-row statement;
seen keys are chunked at 300 per statement. The scratch tables remain isolated
by `import_id`; cancellation or an SQL error rolls the transaction back before
the old live catalog changes.

The scratch schema is:

- `import_rows(import_id, item_key, content_hash, ord, kind, group_kind, group_title, title, sort_title, stream_url, logo_url, tvg_id, tvg_name, tvg_chno, xui_id, series_key, series_title, season_number, episode_number)`;
- `import_seen(import_id, item_key, new_ord)`;
- `import_sessions`.

Both staging tables use `WITHOUT ROWID` and compound primary keys where appropriate.

### 5.3 Final reconciliation

After download and parsing finish, `_finalizeWarmImport()` runs one SQLite transaction:

1. Mark the session `reconciling`.
2. Count and classify removed rows.
3. Determine whether episode/series derivation must rebuild.
4. Insert/update groups from `import_rows`.
5. Queue FTS upserts for staged rows.
6. Queue FTS deletes for removed rows.
7. Upsert staged items.
8. Queue FTS upserts for newly assigned item IDs.
9. Apply changed ordinals from `import_seen`.
10. Delete items absent from `import_seen`.
11. Recount and reorder groups.
12. Rebuild `series_v8` if episode changes exist, or update moved series ordinals.
13. Mark the session `done`.
14. Store body and response metadata on `playlists`.
15. Delete scratch `import_rows` and `import_seen`.

Before reconciliation, an empty result or any detected invalid/incomplete
record fails the entire import, retaining the old catalog and recording the
rejected count in the failed session. This is stricter than skipping malformed
entries and may reject some providers. Defensive deletion guards remain in
reconciliation, but a successfully validated import has no rejected records.
Valid shorter playlists can still remove items. A response ending cleanly
between records cannot reliably be distinguished from an intentional removal.

Warm reconciliation is set-based SQL and does not contain a per-row savepoint fallback. Generic fallback and silent slow-path behavior have been removed from this pipeline.

### 5.4 Warm interruption

On an application kill or startup recovery:

- old live `items` remain unchanged;
- warm `import_rows` and `import_seen` are deleted;
- the import session becomes `aborted`;
- no new validator metadata is committed unless a full catalog publication completed;
- FTS queue entries created before the interrupted reconciliation may remain, and search indexing can resume them.

Cancelled warm imports clean the same scratch rows and mark `cancelled`.

## 6. SQLite catalog model

The v9 migration creates the live catalog:

- `groups`: playlist, kind, title, sort title, ordinal and item count;
- `items`: integer row ID, playlist, 64-bit item key, content hash, ordinal, kind, group, title, URLs and optional series/episode fields;
- `series_v8`: derived series by 64-bit series key;
- `items_fts_queue`: pending external FTS operations;
- `import_sessions`, `import_rows`, `import_seen`: import state and scratch data;
- favorites, playback progress and watch-history tables keyed independently by profile/playlist/item identity.

Catalog browsing is paged through `CatalogQueryService` and `SqliteCatalogQueryService`. UI state does not load a production playlist into memory.

`items_fts_queue` is drained by `SqliteCatalogSearchIndexer` in transactions of 2,000 rows. Queue and live item operations are paused during playlist reconciliation to reduce writer competition. FTS remains background work after the catalog is published.

Database configuration:

- foreign keys enabled;
- `PRAGMA synchronous = NORMAL`;
- `PRAGMA cache_size = -8000` (8 MiB); 
- WAL deliberately disabled because the import benchmark showed a severe regression;
- Cold and warm import publication use one transaction per import; row SQL is
  chunked inside the transaction, not committed per chunk.

## 7. Xtream behavior

Normal loads select the separate API path for verified, enabled Xtream Codes
sources and standard Xtream playlist URLs. Standard URLs use `get.php` with
only username, password, optional `type=m3u` or `m3u_plus`, and an explicit
`output=ts` or `output=m3u8`. The chosen Live output is preserved. Custom
parameters, other endpoints, missing or unsupported output, unverified sources
and other playlist types use the existing M3U path. The source revision and
resolved URL are checked before selection.

Implemented Xtream behavior:

- source verification and credential storage;
- M3U URL resolution for bulk import;
- lazy movie metadata through the Xtream API;
- lazy series metadata and episode membership;
- provider metadata caching in separate append-only migrations;
- provider metadata excluded from primary catalog import reconciliation.
- Live/Movies sections:
  category and stream responses are validated, then one section is reconciled
  transactionally through the existing import and search-index machinery.
  The caller supplies the Live output format. Unrecognized existing streams
  are retained, and ambiguous provider identities fail without publication.
  A successful section invalidates the combined-M3U conditional validator.
- the Series section publishes summaries transactionally.
  Episodes are loaded on demand, checked against existing episode identities,
  and cached for offline use. Matching existing series by title and group alone
  remains provisional until membership is verified. Episode-level search cannot
  include episodes that have not yet been loaded.
  Series refresh can fill a missing cover on a provisional match from the
  `get_series` summary without replacing existing artwork, verifying episode
  membership, or fetching episodes.
  If multiple Xtream IDs match the same unbound M3U series, the Series
  transaction publishes separate provider-keyed summaries and retires only
  that M3U summary and its cached episodes. Watch history, favorites and resume
  records are not deleted or reassigned. Episodes for the replacements load on
  demand, and this collision does not require a combined M3U download.

Sections run under one coordinated, cancellable operation, with progress for
each section. If a section fails, the combined M3U is downloaded and validated,
but only that section is reconciled. A failed fallback leaves that section's
last-good content intact and returns a warning; other sections can still
complete. An entirely failed first import reports an error. If several sections
need fallback, the combined playlist is currently downloaded once per section.
After a successful catalog import, verified Xtream Codes sources separately
update their XMLTV guide in the background. Settings also offers a per-playlist
**Update TV guide** action; the desktop Live guide shows non-blocking status.
XMLTV is streamed and staged in batches with a 256 MiB decoded-input and two
million programme limit. Publication replaces the previous guide in a
transaction only after validation and a source-revision check. Failed updates
retain the previous guide; cached programmes are matched by `tvg-id`, with
per-stream Xtream EPG as fallback. Time values require at least minute
precision; absent offsets use UTC. Invalid programme entries are skipped and
logged by reason. A malformed XML document or a feed with no valid programmes
leaves the last good guide intact. Parsing and database writes still
run on the app isolate, and real-provider compatibility, performance and TV
responsiveness have not been validated.

## 8. Telemetry

The current OpenTelemetry pipeline exports traces, logs and metrics when enabled.

Existing import events/spans include:

- `playlist.import` root job;
- `playlist.import.cold` / `playlist.import.warm`;
- `http.playlist.headers`;
- `http.playlist.status`;
- `playlist.import.worker` parsing/selection/acknowledgement diagnostics;
- `db.import.snapshot`;
- `playlist.import.select_rows` and `playlist.import.collect_rows`;
- `playlist.import.diff.memory`;
- `db.import.stage`;
- `db.import.bulk_load`;
- `db.import.finalize`;
- `db.import.cleanup`;
- `db.index.*`;
- `playlist.import.counts`.

New count records include:

- sanitized source kind;
- import path;
- body hash;
- elapsed milliseconds;
- parsed/new/changed/moved/removed/rejected/accepted counts;
- byte count.

OTLP implementation uses a service/device alias and allowlisted attributes. It rejects or redacts credentials and URLs. Import work should not add provider hosts, raw stream URLs, titles or native error text as attributes.

## 9. Measured historical evidence

Historical measurements are evidence but not a current LG certification.

Earlier developer-machine benchmarks found:

- the old UI-isolate whole text parse was visible and could freeze frames;
- FTS maintenance was previously quadratic;
- warm and cold bulk database writes dominated wall time;
- 200k cold and churned warm imports were roughly tens of seconds after set-based and FTS optimizations;
- identical and 5%/reorder benchmark scenarios need to be rerun against the current worker pipeline.

Run the benchmark through Flutter:

```bash
flutter test test/benchmark/import_benchmark.dart \
  --dart-define=BENCHMARK_COUNT=50000 \
  --dart-define=BENCHMARK_SCENARIO=all
```

Use 20k, 100k and 500k sizes only after the process and native assets are stable. The 500k real workload is not proven fast or slow until measured on webOS.

## 10. Known correctness constraints

- The UI never loads an entire production catalog into paged state.
- Warm reconciliation is atomic at the transaction boundary.
- Warm interruption preserves the previous live catalog.
- Any detected rejected record or empty catalog fails before cold publication or warm reconciliation.
- HTTP framing and explicit partial responses fail; clean record-boundary truncation is not reliably detectable.
- Cold cancellation deletes partial live rows.
- Favourites/progress/history are independent enough to survive catalog row refresh.
- Search indexing is incremental and resumable.
- Platform-channel SQLite remains on the UI/main isolate; the worker only performs HTTP/CPU work.
- WAL remains disabled unless a real import benchmark proves its benefit on a supported target.
- Database changes must be append-only migrations.
- Credential-bearing URLs and stream URLs must not be logged or exported.

## 11. Current risks and follow-up bottlenecks

The first Linux trial improved 500k cold import from about 125 seconds to about
50 seconds, but synthetic-process peak RSS is about 1.06 GB. These timings do
not establish LG performance. Current risks and follow-up bottlenecks are:

1. HTTP repeat: only compliant strong-ETag 304 responses short-circuit; no body-digest shortcut exists.
2. Memory: the application retains every parsed row; warm refresh also holds the existing key/hash/ordinal map and a changed-row list. Validate peak RSS on actual TVs and low-memory Android devices.
3. Bulk transaction duration: one large atomic transaction avoids hundreds of commits but can hold the SQLite writer for a long time and delay unrelated database writes.
4. Warm staging SQL: all seen keys and changed rows are inserted inside that transaction; measure these writes separately.
5. In-memory diff: it yields every 10,000 rows, but real remote responsiveness must still be measured.
6. Final warm reconciliation: set-based SQL updates groups, FTS queue and derived series; narrow it only if stage telemetry shows it dominates.
7. FTS: queueing is part of publication, while draining remains background work.
8. EMMC/page-cache behavior and transaction size need LG-specific measurements.
9. Direct Xtream M3U may return a combined very large document instead of category API data.

## 12. Source map

- `lib/state/playlists_controller.dart`: refresh state, progress UI, friendly errors.
- `lib/services/catalog/catalog_sync_service.dart`: cache/network policy and refresh timing.
- `lib/services/catalog/catalog_import_coordinator.dart`: deduplication, cancellation and shared progress.
- `lib/services/catalog/catalog_import_worker.dart`: isolate HTTP/download/parser protocol.
- `lib/services/catalog/m3u_parser.dart`: M3U parsing and normalization.
- `lib/services/catalog/catalog_hash.dart`: stable identity and content/series hashes.
- `lib/services/catalog/catalog_importer.dart`: cold import and session behavior.
- `lib/services/catalog/catalog_importer_warm.dart`: warm diff, staging and reconciliation.
- `lib/services/catalog/catalog_search_indexer.dart`: incremental FTS queue drain.
- `lib/services/catalog/catalog_query_service.dart` and `sqlite_catalog_query_service.dart`: paged reads.
- `lib/services/storage/storage_migrations.dart`: executable database schema.
- `lib/services/settings/settings_repository.dart`: source configuration and resolved URLs.
- `lib/services/telemetry/otlp_app_telemetry.dart`: trace/log/metric export.
- `test/benchmark/import_benchmark.dart` and `tool/benchmark_import.dart`: synthetic import benchmarks.
- `test/services/telemetry/import_telemetry_test.dart`: import telemetry/redaction regressions.
