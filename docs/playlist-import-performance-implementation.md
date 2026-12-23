# Playlist Import Performance Implementation Plan

## Revised delivery priority (2026-12-23)

The user approved separate M3U and Xtream import strategies. Derive Xtream
endpoints from account credentials; import Live, Movies, Series and EPG as
independently reported sections, preserving the last successful section on
failure. Load episodes when a series is opened and retain them for offline use.
Episode-level search and offline availability cannot include shows not yet
loaded. Provider compatibility and item identity across strategies must be
verified; retain the combined M3U path as an explicit compatibility fallback.

Delivery order: (1) reliable stage and device measurements, (2) visible
progress and last-good safety, (3) unchanged-refresh optimization, (4) Xtream
sections and lazy cached episodes, then independent EPG import, and (5) revisit
bounded-memory work and complete provider, recovery and target-device
acceptance. Direct Xtream section import is a committed goal, not merely an alternative. The
existing implementation descriptions below remain historical/current-code
references, not a change to this priority.

Independent Xtream XMLTV updates now run after successful catalog imports and
on request from Settings, with separate progress in Settings and desktop Live.
Validated staged programmes replace the last-good guide atomically. Synthetic
tests do not establish provider compatibility or device responsiveness; XML
parsing and database writes currently run on the app isolate.

LG measurement was deferred on 2026-12-23 because the TV tooling was unavailable
in the current environment. Phase-specific first-import and refresh progress and
detectable incomplete-response validation are implemented. Empty catalogs,
detected invalid/incomplete records and explicit partial HTTP responses fail
before publication. The previous catalog remains available after refresh
failure; malformed providers that previously had entries skipped may now fail.
Framing errors are detected, but a valid-looking response ending cleanly
between records cannot reliably be distinguished from an intentional removal.

**Current implementation:** the in-memory parsed-row, in-memory-diff and bulk-load
approach is implemented as a Linux-tested first experiment. LG/Android memory,
responsiveness and durability acceptance remain pending. The descriptions and
alternatives below are reference material; the revised delivery priority above
takes precedence. Follow the repository work-package and human-decision rules
before further implementation.

### Synthetic benchmark attribution (2026-12-23)

The benchmark now records existing nested import spans in microseconds, worker
parse and acknowledgement diagnostics, catalog-ready wall time, a separate
FTS drain, indexed-row count and search-ready wall time. Nested spans overlap
and must not be added together. Draining FTS before warm refresh changes the
fixture from older benchmark runs. The timer probe reports the excess interval
between callbacks, without accumulating missed periods; it measures the import
only and does not establish frame responsiveness. RSS still includes the
fixture and test process, and its final values include the FTS drain.

One Windows test-VM loopback run of 20,000 items recorded 994 ms catalog-ready
and 1,114 ms search-ready for the first cold scenario; a separately seeded
identical refresh recorded 569 ms and 570 ms respectively. The 5% churn refresh indexed 991
changed rows. These are single synthetic measurements, not comparable target
device results or evidence of a production speedup. The report is
`build/import-attribution-windows-20k.json` and may be removed by build cleanup.

This plan follows [Playlist Import, Parsing and Storage](playlist-import-and-storage.md), which is the code-correlated reference for current behavior. It proposes alternatives for moving import speed from minutes toward seconds while preserving the previous catalog on cancellation/interruption.

### Conditional refresh measurement (2026-12-23)

In separate Windows test-VM loopback runs of the same 20,000-item synthetic
playlist, a strong-ETag 304 refresh took 18 ms and received/parsed zero body
bytes/items. A full identical refresh without a validator took 527 ms and
received 2,645,096 bytes. Both started from an already imported and indexed
catalog. These single synthetic measurements are not target-device or
real-provider results; the shortcut requires a compliant provider and a
successfully validated local catalog.

## Overview

The objective is to make the common refresh path proportional to change, not playlist size.

Success means:

- identical playlist: download and response validation only;
- small warm change: download plus bounded changed-row writes;
- cold import: staged then published atomically;
- remote UI: progress remains responsive throughout;
- cancellation/interruption: previous successful catalog remains available;
- new/changed/moved/removed/rejected counts: accurate and exportable;
- M3U and Xtream: supported with independent or selectable strategies;
- Android, Windows, Linux and webOS: benchmarked separately; no TV result inferred from desktop.

## Summary

Selected first solution: retain the complete parsed playlist as rows in memory,
load a compact existing key/hash/ordinal index for warm diffs, and use a single
bulk-load transaction for cold imports. The raw network body is streamed
through the worker parser and is not retained as a second full representation.
Strong-ETag HTTP 304 shortcuts are implemented; body-digest shortcuts remain
follow-up work. See
[Selected first solution](#selected-first-solution-in-memory-parsed-rows-in-memory-diff-and-bulk-load)
for the current implementation and gates. A full snapshot rebuild remains an
alternative; direct Xtream section import is now selected for verified Xtream
Codes sources.

## Selected first solution: in-memory parsed rows, in-memory diff, and bulk load

### Current implementation

- The worker downloads and incrementally parses the response off the UI
  isolate. It sends parsed row batches to the importer; raw response bytes are
  not accumulated or retained after parsing.
- **Cold import:** all accepted `CatalogImportRow` values are collected in
  memory. Groups, item rows, the FTS queue, derived series and the completed
  session are inserted/finalized in one SQLite transaction. Item rows use
  multi-row inserts of 50 (900 bind values for 18 columns). Cancellation is
  checked between SQL chunks; throwing rolls the transaction back.
- **Warm import:** one query loads existing `(item_key, content_hash, ord)`
  values into an in-memory map. The complete parsed row list is retained, and
  new/changed/moved counts plus the changed-row subset are computed in memory.
  One transaction stages seen keys and changed rows, reconciles the catalog,
  updates FTS work, and marks the session complete. Cancellation during staging
  rolls the transaction back, leaving the prior live catalog unchanged.
- Progress reports collection, in-memory diff/staging, and bulk writing. The
  worker remains isolated; SQLite stays on the application isolate.

This is the first measured experiment, not yet proof that the memory profile is
safe on webOS. Direct sources with a safely bound strong ETag can short-circuit
on HTTP 304; Last-Modified and body-hash shortcuts are not implemented. The existing body hash is
not a cryptographic digest and must not be used as a collision-resistant
integrity guarantee.

### Linux first-trial measurements

Measured on 2026-11-29 with the synthetic loopback/SQLite-FFI benchmark after
the memory-first implementation. Times are wall-clock per import. RSS is the
test process high-water mark, includes the synthetic source/HTTP fixture, and
is not an app-only or device memory measurement.

The 20k and 100k rows below were captured before the final direct-row worker
protocol; the 500k rows are the post-protocol trial. Treat these as directional
observations rather than a controlled comparison.

| Items | Cold | Identical refresh | 5% churn refresh | Reorder refresh | Process peak RSS |
|---:|---:|---:|---:|---:|---:|
| 20,000 | 2.192 s | 1.083 s | 1.335 s | 1.371 s | 241.7 MB |
| 100,000 | 9.139 s | 5.216 s | 6.702 s | 7.718 s | 428.5 MB |
| 500,000 | 49.567-50.099 s | 26.183 s | 34.972 s | Not run | 1,058.8 MB |

At 500k, cold import improved from the earlier Linux 125.009 s baseline to
about 50 s (about 2.5x faster). The 500k churn refresh reported 24,891 changed
rows. A warm 500k run peaked just above 1 GB in the synthetic test process;
this is a material TV memory risk and requires LG resource-monitor validation
before enabling this policy generally. The Linux benchmark's event-loop delay
probe is known to accumulate missed timer periods and is not a reliable
dropped-frame measurement.

Machine-readable post-change reports are in `build/`:

- `import-memory-first-linux-20k.json`
- `import-memory-first-linux-100k.json`
- `import-memory-first-linux-500k-cold.json`
- `import-memory-first-linux-500k-identical.json`
- `import-memory-first-linux-500k-churn5.json`
- `import-memory-first-linux-500k-identical-v2.json`
- `import-memory-first-linux-500k-churn5-v2.json`

The focused importer, worker, concurrency and telemetry tests pass, including
cancel-during-cold-write and cancel-during-warm-staging rollback coverage.

## LG observation

The user reports that importing approximately 500,000 entities into a new
database took about **five minutes** on an LG webOS TV. This is a valuable
real-device cold-import observation, but source, model, app/runtime version,
network, stage timings, search readiness, memory and repeatability were not
provided. Do not compare it as an apples-to-apples benchmark against the
synthetic loopback numbers below, or assume where the time was spent. Reproduce
and instrument on that device before and after the change. The user states that
target devices have at least 1 GB physical RAM, with LG TVs at 1.5-4 GB;
physical RAM is not an app allocation guarantee.

## Measured Linux baseline

Recorded on this Linux development device on 2026-11-29 using the repository
benchmark with loopback HTTP and SQLite FFI. These are software baselines only;
they do not certify webOS or LG TV performance.

### 20,000 items

| Scenario | Wall time | Peak RSS | Peak RSS delta | Max event-loop delay | Delayed ticks |
|---|---:|---:|---:|---:|---:|
| Cold | 2.660 s | 203.2 MB | 55.5 MB | 15 ms | 0 |
| Identical refresh | 1.275 s | 213.7 MB | 2.4 MB | 2 ms | 0 |
| 5% churn refresh | 1.666 s | 219.5 MB | 5.5 MB | 5 ms | 0 |
| Reorder refresh | 1.409 s | 224.9 MB | 5.3 MB | 5 ms | 0 |

At 20k, the warm identical refresh still performs the complete download and
warm database diff. At the time it did not use HTTP `304` or a body-digest
short-circuit, so it is 1.275 seconds in this loopback environment.

### 500,000 items

| Scenario | Wall time | Peak RSS | Peak RSS delta | Max event-loop delay | Delayed ticks |
|---|---:|---:|---:|---:|---:|
| Cold | 125.009 s | 629.9 MB | 241.8 MB | 581 ms | 7,776 |
| Identical refresh | Pending separate run | — | — | — | — |

The confirmed cold run processed 65.1 MB, 500,000 items, and produced no
rejected rows. The machine-readable report is
`build/import-baseline-linux-500k-cold.json`. The measured peak RSS increase
was 241.8 MB and the event loop delayed by 581 ms at maximum. A 500k identical
refresh run is still pending; a run on LG is also required to validate TV
storage and CPU behavior.

Benchmark and test cancellation/recovery at each meaningful implementation gate.

## Measured Windows baseline

Recorded on 2026-11-29 at commit `e25dfe5`, before performance changes. This
is a synthetic development-machine baseline, not a Windows release-build,
real-provider, Android, or LG TV measurement.

- Microsoft Surface Laptop 7th Edition; Snapdragon X Elite X1E80100, 12 cores,
  32 GB RAM; Windows 11 Pro ARM64, version 10.0.26300, NTFS.
- Flutter 3.38.5, Dart 3.10.4; Flutter test VM, SQLite FFI, loopback HTTP,
  synthetic fixture seed 42. The installed Flutter test runner is `windows-x64`,
  so these results do not represent a native ARM64 production build.
- One measured run per refresh scenario. Each refresh is preceded by its own
  cold import into a new database; 20k and 100k scenarios run sequentially in
  one test process per size, whereas each 500k refresh uses a separate process.
  The three 500k cold runs also provide a limited indication of variability.

| Items | Scenario | Wall time | Process peak RSS (MiB) | High-water increase (MiB) | Result |
|---:|---|---:|---:|---:|---|
| 20,000 | Cold | 3.352 s | 221.9 | 60.1 | 20,000 new |
| 20,000 | Identical refresh | 1.234 s | 237.6 | 10.7 | No changes |
| 20,000 | 5% churn refresh | 1.422 s | 246.2 | 8.6 | 991 changed |
| 20,000 | Reorder refresh | 1.401 s | 251.4 | 5.2 | 19,999 moved |
| 100,000 | Cold | 16.303 s | 291.2 | 76.0 | 100,000 new |
| 100,000 | Identical refresh | 5.683 s | 329.6 | 24.0 | No changes |
| 100,000 | 5% churn refresh | 8.547 s | 344.2 | 14.6 | 4,886 changed |
| 100,000 | Reorder refresh | 11.056 s | 360.7 | 16.5 | 99,998 moved |
| 500,000 | Cold, identical seed run | 133.223 s | 628.7 | 244.6 | 500,000 new |
| 500,000 | Identical refresh | 42.630 s | 718.2 | 89.5 | No changes |
| 500,000 | 5% churn refresh | 65.957 s | 800.2 | 173.5 | 24,891 changed |
| 500,000 | Reorder refresh | 80.878 s | 798.7 | 147.3 | 499,998 moved |

All reported imports completed with zero rejected and removed rows. The
additional 500k cold imports before churn and reorder took 120.172 s and
133.620 s respectively. The 500k fixture was 68,212,937 bytes before changes.
The benchmark's seeded title-change fixture reports changed rows in the current
v9 pipeline; historical statements that it necessarily produces delete/insert
counts do not describe these results.

**Interpretation and limitations:**

- The 500k cold result is close to the single Linux cold result of 125.009 s,
  but machine differences, test runtime and run-to-run variance prevent a
  meaningful platform ranking. The proposed sub-minute cold target is not met.
- Even with no changed rows, a 500k refresh took 42.630 s on loopback. Current
  code downloads and parses the whole body, probes existing keys and stages
  seen keys before reconciliation; that historical run had no HTTP 304 or body-digest shortcut.
  This supports investigating shortcuts, but does not measure a real provider's
  network latency or prove which stage dominates.
- `CatalogImporter` is invoked directly with no-op telemetry. The output has no
  download/parse/diff/finalization breakdown and stops when the import completes;
  it queues search indexing but does not drain it. These times are not
  end-to-end search-ready or user-interaction measurements. The older
  [import performance history](import-performance.md) describes a superseded
  harness and must not be used to interpret these measurements.
- RSS includes the synthetic fixture, HTTP server and test process. Peak is the
  process-lifetime high-water mark, and the reported increase is the change in
  that high-water mark, not peak memory above the start of the individual
  import. Later scenarios in a shared process inherit earlier peaks. Neither
  number establishes production app memory use.
- The JSON event-loop probe advances its expected deadline by one 16 ms period
  per callback even when periodic timer ticks are skipped. Its maximum delay and
  delayed-tick count can therefore accumulate missed periods and do not reliably
  measure individual stalls or dropped frames. This limitation also applies to
  the Linux results above. Use corrected instrumentation and real device frame
  measurements before drawing responsiveness conclusions.
- This is a baseline, not completion of WP-import-measurement: stage attribution,
  5% removals, malformed/cancellation/recovery scenarios, reproducible LG
  stage-level measurements and Android evidence remain outstanding.

Reproduce on Windows PowerShell, running sequentially to avoid benchmark
contention:

```powershell
foreach ($count in 20000, 100000) {
  flutter test --no-pub test\benchmark\import_benchmark.dart `
    --dart-define=BENCHMARK_COUNT=$count `
    --dart-define=BENCHMARK_SCENARIO=all `
    --dart-define=BENCHMARK_OUT=build\import-baseline-windows-$($count / 1000)k.json
}
foreach ($scenario in 'identical', 'churn5', 'reorder') {
  flutter test --no-pub test\benchmark\import_benchmark.dart `
    --dart-define=BENCHMARK_COUNT=500000 `
    --dart-define=BENCHMARK_SCENARIO=$scenario `
    --dart-define=BENCHMARK_OUT=build\import-baseline-windows-500k-$scenario.json
}
```

The original machine-readable outputs are in `build/` as
`import-baseline-windows-20k.json`, `import-baseline-windows-100k.json`,
`import-baseline-windows-500k-identical.json`,
`import-baseline-windows-500k-churn5.json`, and
`import-baseline-windows-500k-reorder.json`. `build/` is gitignored and can be
removed by cleaning the build; the table above preserves the key results.

## Earlier proposal: buffered body + in-memory diff + bulk load

This upstream proposal is retained for its safety and measurement guidance.
It describes a different, unimplemented design; the parsed-row experiment
above is the current implementation.

### Intent and scope

The user wants to try keeping the complete downloaded playlist in memory and,
for an existing catalog, reading its keys into memory before comparing the
download. For a new catalog, skip the diff and pump SQLite as fast as safely
possible. This applies to M3U sources, including the combined M3U currently
used for Xtream. It does not depend on direct Xtream APIs or provider support
for deltas. Backward compatibility is not a product requirement for this
optimization; nevertheless, do not lose user data or silently change item
identity, favorites, history or playback progress. Existing append-only
migration and architecture rules still apply. Any deliberate reset or identity
change affecting user data requires an explicit product decision.

The design is a **proposal**, not a claim that the current importer behaves
this way or that it will meet a specific speed target. Preserve paged UI reads,
remote responsiveness, failure reporting and cancellation semantics. No full
catalog belongs in UI state. The body and compact index belong to the import
job, have explicit lifetimes, and are released on every completion path.

```text
warm: snapshot compact existing keys/hashes/ordinals
       -> conditional request -> collect bounded raw bytes + strong digest
       -> 304 / equal digest: validated no-op
       -> otherwise parse bytes in bounded batches + compare in memory
       -> stage additions/changes/moves/removals -> validate -> atomic apply
cold:  conditional request is not applicable without a valid local catalog
       -> collect bounded raw bytes -> parse batches -> dedicated bulk load
       -> validate/finalize -> catalog ready; background search indexing
oversize/resource limit: bounded disk spool or existing streaming path,
       with the same correctness/cancellation guarantees and explicit telemetry
```

Preloading the warm index before downloading is the initial design. Measure
its cost even when HTTP returns 304; an implementation may defer loading the
index until a changed body is known if that is faster and preserves the same
consistency guarantees. An unchanged body cannot skip index loading unless the
persisted digest and current catalog can be trusted as described below.

### Memory budget and data representation

- The Windows synthetic 500k fixture is 68,212,937 UTF-8 bytes, approximately
  65.1 MiB. Real playlists can be substantially larger. Do not equate file
  size with total app peak, or physical device RAM with the process limit.
- Use a raw byte buffer or bounded byte chunks, not a full decoded string,
  `List<String>` of all lines, and 500,000 parsed Dart objects simultaneously.
  Avoid hidden copies when growing or transferring buffers across isolates;
  include any unavoidable transient copy in the measured peak.
- A compact warm snapshot has 8-byte key, 8-byte content hash and a 4-byte
  ordinal per item: 500,000 x 20 bytes is about 9.54 MiB of raw fields; a
  500,000-bit seen bitmap adds about 0.06 MiB. This excludes hash-table
  capacity, slot/index arrays, alignment, duplicates, temporary SQL results,
  batches, parser state, bytes, isolate transfers, SQLite and all other app
  memory. It is not a measured total. Use typed arrays and a compact lookup
  structure; size ordinals safely and do not reserve a valid signed key as an
  unambiguous empty-slot sentinel. Compare a compact hash table with sorted
  arrays/binary search before choosing.
- Read the existing snapshot in bounded database pages or chunks into the
  compact representation; a single query returning 500,000 boxed maps can
  erase the memory benefit. Do not expose it through `CatalogQueryService` UI
  state. Record snapshot-load time and actual allocated/peak memory.
- Set explicit configurable limits for buffered body, total import memory,
  item count, parser/batch queues and temp disk. Choose and document initial
  values only after measuring the lowest supported target's **app** budget;
  1 GB physical RAM is not a safe default allocation. Account for compressed
  and decompressed sizes and enforce limits during streaming even with missing
  or dishonest Content-Length. Backpressure must bound in-flight batches.
- If buffering cannot stay inside the budget, switch deterministically before
  exceeding it to a bounded spool/streaming path; never drop items, truncate,
  or report success. The fallback must support the same diff, validation,
  cancellation and reporting semantics. Treat temporary playlist bytes as
  sensitive: app-private storage, no raw URLs/content in logs, deletion on
  success, failure and cancellation, and recovery cleanup after process death.
  Surface disk-full, permission and cleanup failures using existing error
  reporting; do not silently produce a partial catalog.
- Do not rely on catching out-of-memory after allocation as the budget policy.
  Verify process survival, peak memory and cleanup on LG as well as desktops.

### Warm refresh algorithm

1. Acquire the existing per-playlist import coordination/deduplication and
   establish a consistent snapshot of `(item_key, content_hash, ord)` for the
   **same playlist and active catalog generation**. Prevent concurrent catalog
   mutations from making the snapshot stale, or detect a generation/revision
   change and restart safely. Browsing may continue against the old catalog.
2. Send conditional HTTP headers only when validators are tied to the same
   source and a valid completed local catalog with compatible
   parser/normalization/identity versions. A correctly scoped 304 can
   complete without parsing, catalog writes or FTS work. Do not treat an
   unexpected 304 without a usable catalog/validator as success; retry
   unconditionally or report failure. Preserve manual versus automatic
   refresh behavior; manual refresh must not be silently suppressed by a
   cooldown.
3. Otherwise validate the HTTP response and download the complete body as raw
   bytes, enforcing limits and timeouts while incrementally computing a strong
   digest such as SHA-256. Define the hashed representation consistently
   (the bytes passed to the parser after any HTTP content decoding) and record
   its algorithm/version and length. Do not confuse this with the existing
   64-bit FNV body hash: it is not the proposed strong digest.
4. Compare only against a digest committed with a successful, valid catalog for
   the same source, representation and parser/normalization/identity version.
   A matching digest means no parse, diff, catalog reconciliation or FTS writes.
   A source/configuration change, missing metadata, changed algorithm or parser
   semantics, invalid/incomplete catalog, prior failed import or incompatible
   version invalidates the shortcut and requires a full import. Store/update
   validators and digest only after validation and successful catalog commit;
   never advance them for a partial, failed or cancelled import. An identical
   check may update safe check-time/validator metadata without modifying the
   catalog. A refresh with rejected entries is not eligible to establish a
   future unchanged shortcut if doing so could suppress a later retry or stale
   removal; retain or invalidate shortcut metadata accordingly. Never log the
   body or credential-bearing URLs.
5. On a changed body, decode incrementally from the buffer in a worker and
   parse bounded batches. For each accepted item look up its key; mark an
   existing slot seen, compare hash and ordinal, and classify new, changed,
   moved or unchanged. A row can be both changed and moved: define and test
   whether counters overlap and always apply both effects. Stage complete
   rows only for new/changed items and compact ordinal changes for moves. Avoid
   per-item database round trips; bulk-stage changed/moved rows under the import
   session and handle an all-changed playlist with bounded memory/disk.
6. Once download and parse are complete and validated, derive removed keys
   from unseen existing entries. Current validation fails the whole import when
   any record is rejected or the catalog is empty, rather than publishing a
   partial result while suppressing stale deletion. Detect HTTP truncation
   where possible; a clean EOF alone cannot prove semantic completeness. Do not
   use arbitrary size thresholds or claim perfect truncation detection.
7. Apply staged additions, changes, moves and permitted removals in a durable
   atomic transaction or a proven equivalent publication mechanism. Reconcile
   affected groups, series and FTS queue entries, commit session and source
   metadata with the catalog, and only then notify completion. Rollback or
   recovery must leave the previous successful catalog available on failure,
   cancellation or process termination. Clean the index and staging state.

The current warm implementation probes keys in chunks and writes every seen
key to `import_seen`; replacing that work is the central experiment. A compact
index does not itself solve durable staging, atomic publication or SQL updates:
prove those end-to-end, including all-changed and reordered catalogs.

### Cold import algorithm

1. Confirm this playlist has no usable catalog. Do not load an existing-key
   index, perform warm probes, or run the warm key-selection handshake.
2. Download into the same bounded byte buffer with the same fallback and
   validation protections. Decode/parse from the buffer into bounded batches
   and send rows directly to the bulk writer. Unlike the existing streaming
   path, this initial design finishes buffering before parsing; do not claim
   that downloading overlaps parsing. Profile this trade-off, and only overlap
   if measured gains justify a revised design without extra full copies.
3. Bulk insert with measured transaction and statement sizes, obeying the
   deployed SQLite parameter limit. Cache or batch group resolution; avoid
   unnecessary post-insert lookups. Test prepared/multi-row statements and
   larger transactions on real webOS storage instead of assuming a batch size.
   Evaluate building nonessential indexes after loading in a separate
   generation; never drop shared live indexes while other playlists use them.
   WAL remains disabled unless separately justified by target benchmarks.
4. Keep required browsing/group/series data correct before reporting catalog
   ready. Queue FTS work and make search readiness distinct from import
   readiness; indexing must be resumable and not monopolize UI/DB resources.
   Time both catalog-ready and search-ready; do not count queued work as done.
5. Finalize only after a valid nonempty catalog, counts and metadata are
   durable. A partial cold import must not be presented as complete, and
   cancellation/failure/restart must clean or safely resume it. Evaluate a
   staged generation versus the current live writes and cleanup; an atomic
   cold-generation design is a separate publication choice, not a proven speed
   improvement or permission to expose partial results.

### Identity, concurrency and recovery invariants

- The current `itemKey` in `catalog_hash.dart` hashes the stream URL for the
  first occurrence; subsequent duplicates include title and occurrence. A
  changed URL may become removal plus insertion, and duplicate reorder/rename
  can change identity. Do not assume titles are always identity or that a
  title change always creates a new row. Preserve and test current semantics
  for the initial experiment; investigate stable provider IDs separately,
  including collisions, missing/nonunique IDs and source changes.
- Keep playlist/profile boundaries and user-library keys intact. Verify that
  favorites, progress, history, hidden groups and paged query behavior survive
  changes/reordering. A digest must be scoped to source configuration without
  persisting secrets in logs or exported attributes.
- Test duplicate URLs, hash collisions, signed keys, ordinal overflow,
  changed-and-moved items, reorder-only, additions, removals, all-changed,
  empty/malformed bodies and rejected entries. A key/hash collision must not
  silently cause an incorrect match; define the collision-detection or
  resolution strategy before shipping, not merely a low probability claim.
- Coordinate same-playlist imports, cancellation, background indexing, browsing
  and source edits. Test cancellation during download, snapshot loading,
  parsing, staging and finalization; inject failures and process termination
  before/during/after commit and verify recovery and cleanup. Publish only one
  complete catalog state. Surface failures instead of a success-shaped fallback.

### Measurement and execution handoff

This is the first solution to try; it is **not yet implemented**. Before
editing, the implementing agent must read this section, the repository
architecture work-package/status table, `docs/decisions.md`, relevant skills,
and the code listed below. Select or define an unblocked work package under the
repository's work-package rules; update its status with evidence when complete.
Do not treat this proposal as authorization for unrelated work or silently
combine packages. The current plan's later steps are alternatives/reference,
not an instruction to implement SQL-only staging instead of the selected
in-memory diff.

1. Instrument the current LG path first: download and bytes, snapshot read,
   parse, diff, staging, finalization, catalog-ready, FTS drain/search-ready,
   true process peak memory and real UI/frame responsiveness. Measure multiple
   runs on the same device, source and app build; record TV model, runtime,
   network, fixture/provider and cold/warm state without exposing credentials.
   The reported five minutes is not a stage breakdown.
2. Measure each scenario in a fresh process where feasible; distinguish
   fixture/server memory from importer/app memory. The updated benchmark
   reports existing import spans and drains FTS separately; its corrected
   event-loop probe still does not measure rendered frames.
3. Implement and verify the buffer/fallback and digest gates, compact snapshot
   and warm diff, and dedicated cold bulk load as small independently testable
   changes. Compare against the same source, device and scenario; preserve
   reproducible baselines and machine-readable reports outside product data.
4. Test cold and warm at 20k, 100k and 500k: unchanged, additions, changes,
   mixed changes/moves, reorder, 5% removals, all changed, invalid/truncated,
   oversized body and limits. Include 304, digest hit/miss/invalidation, disk
   fallback/failure, concurrent jobs and cancellation/restart. Assert exact
   counts, catalog/FTS contents, user data and zero catalog writes on a valid
   unchanged shortcut. Check the actual number of DB operations, not only time.
5. Measure LG cold catalog-ready and search-ready, unchanged and 5%-changed
   refresh, responsiveness and peak memory; repeat on Windows and other
   available targets. A material improvement over the same-device baseline,
   without OOM or correctness regressions, is the gate. The sub-minute LG cold
   goal remains aspirational until measured; no speedup is promised. Run
   `flutter analyze` and `flutter test` for code changes, and use the supported
   Linux/WSL webOS build workflow.

Starting points: `lib/services/catalog/catalog_import_worker.dart`,
`catalog_import_protocol.dart`, `catalog_importer.dart`,
`catalog_importer_warm.dart`, `catalog_import_coordinator.dart`,
`catalog_sync_service.dart`, `catalog_hash.dart`, `m3u_parser.dart`,
`catalog_search_indexer.dart`, `lib/services/storage/database_adapter.dart`
and append-only migrations, `lib/platform/` for implementation selection,
`test/catalog_import*_test.dart`, `test/benchmark/import_benchmark.dart`,
`tool/benchmark_import.dart`, and the telemetry tests. Existing spans and
progress are documented in [Playlist Import, Parsing and Storage](playlist-import-and-storage.md).

## Proposed architecture

The following diagram and alternatives capture the earlier proposal. They are
not the selected first implementation: use the parsed-row implementation
above when details differ.

```text
Source
  -> streaming HTTP and parser worker
  -> complete parsed rows retained in application memory
  -> warm-only compact SQLite key/hash/ordinal snapshot in memory
  -> in-memory diff to new/changed/moved/unchanged/removed sets
  -> one SQLite transaction with bulk writes and set-based reconciliation
  -> commit complete catalog, or roll back without exposing partial changes
  -> resumable background FTS and metadata indexing
```

The current platform-channel SQLite path is managed on the main isolate. The
worker owns download, decode, parse, normalize and hashing. The application
isolate retains parsed rows and the warm comparison index. Moving DB work off
the UI isolate is a platform-specific experiment, not an assumed capability.
Keep cancellation checks between SQL chunks and yield during large in-memory
diff passes. The UI consumes phase/count progress from the coordinator.

## Strategy alternatives

### Option A: conditional HTTP plus body digest

**When it wins:** providers support validators or return a byte-identical document.

**Implementation:**

- send stored ETag or Last-Modified;
- handle `304 Not Modified`;
- stream/download to the worker while calculating a strong digest;
- compare a stored strong source digest before parsing;
- return quickly for identical content;
- mark identical imports with a short-circuit tier.

**Tradeoffs:**

- 304 support depends on provider behavior;
- a body digest still requires downloading the document;
- digest storage requires no credentials or playlist content;
- server timestamps and HTTP validators are not proof of exact bytes.

**Preferred fast-path order:**

1. HTTP 304.
2. Strong body digest unchanged.
3. Per-row diff for a changed body.

### Option B: bulk staging and set-based diff

**When it wins:** providers do not return validators or the body changed slightly.

**Implementation:**

- use one staging generation per import;
- receive compact key/hash/ordinal batches;
- write staging rows in larger multi-row transactions;
- stop the worker while a staging transaction is active;
- produce a final diff in SQL rather than round-tripping keys and rows one batch at a time;
- write only full rows for new or changed items.

**Tradeoffs:**

- staging doubles writes for a fully changed playlist;
- eMMC performance varies strongly with transaction size;
- 64-bit integer identity keeps staging compact;
- batch size must be measured instead of assumed.

### Option C: direct Xtream API catalog import

**When it wins:** an Xtream provider exposes live/VOD/series/category APIs and combined M3U output is slow or incomplete.

**Implementation:**

- fetch live categories, live streams, VOD categories, VOD streams and series categories;
- fetch series summaries during import and episodes lazily when a series opens;
- normalize each API result into the same catalog row model;
- publish live, movie and series sections independently;
- retain M3U as fallback for providers with incomplete API support;
- use section digests to avoid refreshing unchanged sections.

**Tradeoffs:**

- API endpoints and response shapes vary;
- credentials and account state need separate import-safe handling;
- each section can publish independently, but a failed section must not partially replace another section;
- provider metadata remains separate from catalog identity.

### Option D: platform-specific spool and batch policy

**When it wins:** an LG TV or Android device has less memory or slower SQLite than desktop.

**Implementation:**

- worker spools the downloaded body to a bounded temporary file on memory-constrained targets;
- webOS/Android use smaller staging batches and longer HTTP idle timeouts;
- desktop/Linux/Windows may use larger batches;
- each target records the chosen values in telemetry.

**Tradeoffs:**

- temporary file cleanup must be reliable;
- disk speed may dominate a larger playlist;
- no device-specific behavior should leak into shared UI;
- platform selection must remain in `lib/platform/` and composition.

## Earlier proposed steps

The steps below are retained for detail and historical context. The selected
solution and handoff above supersede their sequence, SQL-only warm staging and
assumptions about publication. Do not mark the selected solution implemented
merely because one of these older steps is complete.

## Step 1: establish a reliable baseline

### Scope

Instrument the current code before implementation behavior changes.

### Work

Add stage timing around:

- HTTP headers;
- first response byte;
- download complete;
- bytes decoded;
- streaming parse complete;
- key-batch diff;
- seen-row staging;
- full-row staging;
- reconciliation transaction;
- group update;
- series rebuild;
- FTS queueing;
- FTS drain;
- session completion;
- RSS/event-loop delay.

Add counts:

- bytes;
- parsed;
- accepted;
- rejected;
- duplicate URLs;
- new;
- changed;
- moved;
- removed;
- staged;
- indexed.

Add dimensions:

- cold/warm;
- source kind;
- short-circuit tier;
- platform/target alias;
- benchmark versus real import;
- cancellation/failure state.

Do not export:

- playlist URL;
- credential parameters;
- stream URL;
- titles;
- group names;
- provider host;
- native error text.

### Scenarios

Run:

- cold 20k;
- cold 100k;
- cold 500k;
- identical warm;
- 5% changed;
- reorder only;
- 5% removals;
- malformed/truncated response;
- cancel during download;
- cancel during staging;
- kill during reconciliation;
- process restart and recovery.

### Exit criteria

- stage timing distinguishes download, parse, diff, staging and reconciliation;
- one real LG run has reproducible stage totals;
- cancellation and recovery have test/device evidence;
- telemetry does not contain credential-bearing data;
- benchmark output is machine-readable and stored outside product data.

## Step 2: conditional HTTP and body digest

### Scope

Implement T1/T2 short-circuits in the existing importer without changing the database model or warm reconciliation.

### Work

- Read and attach stored ETag/Last-Modified.
- Send conditional request headers from settings/catalog data.
- Handle 304.
- Compare a strong raw-body digest before parsing.
- Store response metadata after warm completion.
- Store body metadata after cold completion as well.
- Record `shortCircuitTier`: `none`, `http304`, `cooldown`, or `bodyHash`.
- Add manual-versus-automatic refresh behavior if a cooldown is introduced.

### Cooldown policy

Automatic refresh may skip a catalog if `last_checked_at` is inside `min_refresh_interval_s`. Manual refresh should remain an explicit network request.

This policy requires consistent refresh timing in `CatalogSyncService` and tests.

### Exit criteria

- repeated identical refresh performs no catalog SQL reconciliation;
- 304 leaves item/group/series tables unchanged;
- body digest leaves tables unchanged;
- manual refresh bypasses cooldown;
- mismatch/proxy behavior falls back safely to the normal pipeline;
- cancellation leaves the previous warm catalog intact.

## Alternative: SQL staging instead of the selected in-memory diff

This is not the selected first approach. Revisit only if the in-memory snapshot
or changed-row collection exceeds the measured device memory budget.

### Scope

Reduce isolate/SQlite round trips before changing final publication semantics.

### Work

- Define an import generation/session with a unique staging namespace.
- Combine key and full-row data where sending compact data plus later full data has proven slower.
- Increase batch size behind a target-specific policy.
- Insert staging rows in larger multi-row statements.
- Remove the separate `import_seen` transaction from the key diff where SQL staging can combine both operations.
- Use set-based key lookup instead of repeated 400-key probes if benchmark evidence supports it.
- Retain one batch in flight and strict worker acknowledgement.

### Candidate batch policy

Start with a 5,000-row webOS/Android batch and an 10,000-row desktop batch. These are hypotheses, not defaults.

Tune against:

- eMMC write cost;
- platform-channel latency;
- RSS peak;
- event-loop delay;
- SQLite transaction duration.

### Exit criteria

- warm key round trips are materially lower;
- 500k import still has bounded RSS;
- no >100 ms UI event-loop delay in benchmark or device testing;
- cancellation during staging is durable;
- 5% churn remains faster than a cold import.

## Alternative: generation-based cold publication

This is not required for the selected first approach: the cold import's one
transaction keeps partial rows invisible and rolls back on cancellation/error.
Consider generation tables/views only if one transaction proves too slow or
blocks other database work unacceptably on target devices.

### Scope

Make the cold catalog replace live state only after a complete validated staging generation is ready.

### Work

- Add an append-only migration only if a new generation column/table is required.
- Download, parse and stage into generation-specific tables.
- Insert groups/series in staging or derive them in a reconciliation transaction.
- Validate playable item count and rejected-row policy.
- Atomically publish or swap the generation.
- Clean old staging after publication.
- Mark the import session complete only after publication succeeds.
- Search queue only changed/published FTS entries.

### Publication model

Choose one of:

- **Copy staging to live in one transaction:** slower but simpler.
- **Generation columns and views:** faster publication but wider query changes.
- **Temporary live catalog generation:** requires query rewrites and atomic active-generation selection.

The copy approach is safest first. Generation columns are a later optimization only if copy timing remains too slow.

### Exit criteria

- no partial cold catalog remains after cancellation or process kill;
- a valid cold publication succeeds atomically;
- an invalid/truncated cold import removes staging and exposes no partial live catalog;
- old catalog remains valid for warm imports;
- FTS can resume after kill.

## Step 5: warm reconciliation optimization

### Scope

Keep set-based reconciliation but reduce unnecessary work.

### Work

- process only the changed subset for item upserts;
- fail rejected or detectably truncated imports before reconciliation;
- update moved rows with set-based ordinals;
- rebuild series only when episode membership, season, series title or ordinals changed;
- avoid queueing unchanged FTS titles;
- merge delete/upsert queue operations in one SQL statement;
- update only affected group counts and ordinals;
- remove dead scratch data after finalization.

### Exit criteria

- reorder-only refresh updates only ordinals and related series order;
- identical body never reaches warm reconciliation;
- 5% content churn changes only changed/stale/item/FTS rows;
- no silent fallback to a per-item update path;
- old warm data remains until the transaction commits.

## Step 6: Xtream section import

### Scope

Implement direct Xtream API sections after the measurement, progress/safety,
and refresh-optimization groundwork described in the revised priority.

### Work

- **Source boundary implemented (2026-12-23):** A client can fetch and validate
  categories followed by entries for one Live, Movies or Series section.
  Malformed, empty, interrupted, oversized or inconsistent responses return
  failure without partial section data. The response is still buffered and
  decoded as a whole; limits are 128 MiB and 20 million JSON nodes per request.
  A synthetic 15,000-entry test passes, but this is not a speed or device
  benchmark.
- **Live/Movies publication:**
  Sections use scoped atomic reconciliation and section-labelled progress.
  Existing Series and non-Xtream streams are retained. Automatic verified
  Xtream loads use the configured M3U output format (`m3u8`) for new Live
  streams; existing Live stream URLs are preserved.
  Windows 20,000-item synthetic M3U regression after this work: 974 ms cold and
  547 ms identical refresh in one loopback run. This does not measure Xtream or
  establish real-provider or target-device performance.
- **Series and automatic routing:** Verified Xtream Codes loads publish each
  section separately and fetch episodes lazily. Failed API sections try the
  corresponding portion of a validated combined M3U; a failed fallback retains
  last-good content and reports a warning. A full M3U refresh reconciles mapped
  summaries even when episode rows are unchanged. Each fallback currently
  downloads the combined M3U separately. Real-provider and target-device
  validation remains outstanding.
- fetch live categories and live streams;
- fetch VOD categories and VOD streams;
- fetch series categories and series summaries;
- fetch episodes lazily when a series is opened and retain them for offline use;
- normalize API rows to the existing import row model;
- store section body/dataset digests;
- publish sections in independent transactions;
- fall back to combined M3U if API sections fail or are unsupported.

### Identity

Direct API rows must preserve stable item identity across M3U and API imports where possible. Identity tests must cover:

- stream URL changes;
- title changes;
- duplicate stream URLs;
- provider IDs;
- series/season/episode numbers;
- switching back to M3U fallback.

### Exit criteria

- live/movies/series publish separately;
- one section failure does not remove another section;
- API refresh can skip identical section payloads;
- provider metadata is never required to populate the catalog;
- credentials are not logged or exported.

## Step 7: platform tuning and acceptance

### Scope

Use measurements to tune batch size and transaction policy per target.

### Targets

- LG webOS 4K;
- Android phone and TV if available;
- Windows;
- Linux development only.

### Acceptance metrics

- identical refresh: close to download/HTTP time;
- 5% warm refresh: a target-specific material reduction from baseline;
- cold 500k: target is a proposed user-ready catalog in less than one minute; accept only after LG evidence;
- UI remote responsiveness: no interaction freeze;
- cancellation: previous catalog remains usable;
- interrupt: abandoned session cleans and previous catalog remains;
- RSS: no growth proportional to multiple full representations;
- FTS: no UI-critical delay or unrecoverable queue.

No desktop or synthetic benchmark can certify LG behavior.

## Testing matrix

Add or extend tests for:

- conditional HTTP 304;
- ETag/Last-Modified request headers;
- body-hash identical return;
- cold staged atomic publication;
- warm scratch cleanup;
- warm cancellation during key diff;
- warm cancellation during row staging;
- kill/restart during reconciliation;
- malformed/truncated playlist rejection;
- removed rows and rejected rows;
- duplicate URL identity;
- reorder-only refresh;
- content-only change;
- series rebuild versus moved-series update;
- FTS queue resume;
- concurrent refresh dedupe;
- direct Xtream section failure/partial publication;
- source switching;
- OTLP redaction;
- all supported database migrations.

## Benchmark commands

Synthetic benchmark:

```bash
flutter test test/benchmark/import_benchmark.dart \
  --dart-define=BENCHMARK_COUNT=500000 \
  --dart-define=BENCHMARK_SCENARIO=all \
  --dart-define=BENCHMARK_OUT=build/import-baseline.json
```

Focused telemetry tests:

```bash
flutter test test/services/telemetry/import_telemetry_test.dart
flutter test test/catalog_import_concurrency_test.dart
flutter test test/catalog_import_coordinator_test.dart
flutter test test/catalog_import_worker_test.dart
flutter test test/catalog_importer_test.dart
```

Full validation:

```bash
flutter analyze
flutter test
bash tool/build-webos.sh
```

## Implementation work packages

Performance-plan work packages do not replace the authoritative status table in
the architecture plan; establish and track any implementation package there
before editing:

| Package | Status | Scope | Dependencies | Gate |
|---|---|---|---|---|
| WP-import-measurement | TODO | Accurate stage spans, LG/Android/Desktop baseline, benchmark reports | None | Real timing evidence |
| WP-import-buffer-shortcuts | TODO | Bounded in-memory body, safe fallback, conditional HTTP and strong digest | WP-import-measurement | Identical import and memory-limit proof |
| WP-import-memory-diff | TODO | Compact snapshot, warm in-memory diff and atomic bulk changes | WP-import-buffer-shortcuts | Warm benchmark and recovery proof |
| WP-import-cold-bulk | TODO | Dedicated cold bulk loader, index and publication evaluation | WP-import-measurement | Cold benchmark and recovery proof |
| WP-import-xtream-sections | PLANNED | Direct live/movie/series API import and lazy cached episodes | Measurement, safety and refresh optimizations | Provider-compatible section and identity proof |
| WP-import-hardware-acceptance | TODO | LG/Android real-world validation | Selected solution implementation | Device acceptance |

The implemented experiment and additional follow-ups are tracked separately:

| Package | Scope | Status | Gate |
|---|---|---|---|
| WP-import-memory-first | Retain parsed rows, one warm key/hash/ordinal snapshot, in-memory diff, atomic bulk writes | Implemented; synthetic Linux-tested | LG/Android RSS, responsiveness, and cancellation/recovery evidence |
| WP-import-http-shortcuts | ETag, Last-Modified, 304, strong body digest, optional cooldown | Strong-ETag 304 implemented; other shortcuts not started | Compatible 304 imports avoid parsing/reconciliation |
| WP-import-memory-tuning | Tune retention and SQL chunk sizes from device measurements | Not started | Target memory budget and import time |
| WP-import-warm-reconcile | Narrow series/group/FTS work for small diffs | Follow-up | Change-specific SQL measurement |
| WP-import-xtream-sections | Direct live/movie/series API import | Planned | Provider compatibility, cached lazy episodes and atomic section behavior |
| WP-import-device-acceptance | LG/Android real-world validation | Pending | Device evidence |

Digest metadata or other schema work may require a new append-only migration;
use the next available version only when the exact schema is decided. Do not
edit existing migrations.

## Final review checklist

Before approval, decide:

1. What measured per-device app memory and disk budgets and fallback thresholds
   are safe, including peak temporary copies?
2. How should the cold catalog be published, and when should search be
   presented as ready?
3. What batch and transaction sizes are safe and fastest on each target?
4. What identity/collision policy and incomplete-source/removal policy are
   acceptable without risking user data?
5. What is the manual/automatic refresh policy, including any cooldown?
6. What wall-time and responsiveness targets are realistic after LG stage
   measurements? Which real interruption tests are required for acceptance?
7. Later, which Xtream APIs are sufficiently reliable and what offline/search
   implications would lazy episodes have?
8. How long should FTS continue before it is considered incomplete?

The memory-first path is implemented as an experiment; it is not release-ready
until device memory, progress responsiveness, cancellation and restart recovery
are measured on LG. Use source and migrations as the correctness authority.
