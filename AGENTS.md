# Agent Guide

## Product
TV-first IPTV app targeting Android (phone and TV), Windows, and LG webOS. Linux desktop is for development/testing. Preserve the current architecture; do not introduce new state-management, DI, or model-generation packages without a concrete need.

## Start Here
- Start with the compact [agent navigation index](docs/agent-navigation.md), then read only the relevant references.
- Before implementation, read [docs/architecture-code-improvements.md](docs/architecture-code-improvements.md) and choose one unblocked work package. Read its touched files and listed skills first.
- Treat `test/architecture/architecture_rules_test.dart` as the executable source of truth for platform and layer boundaries; update its allowlist when a known exception is removed.
- For Flutter or Dart work outside a listed work package, check `.agents/skills/` and read only the skill(s) relevant to the task before editing.
- Check [docs/decisions.md](docs/decisions.md) before making a choice reserved for a human. Record completed work in the plan's status table.
- Use [docs/architecture.md](docs/architecture.md) for current architecture intent, [docs/playlist-import-and-storage.md](docs/playlist-import-and-storage.md) for the code-correlated playlist/import/storage reference, and [docs/playlist-import-performance-implementation.md](docs/playlist-import-performance-implementation.md) for the staged performance implementation plan.
- For import work, the source and migrations are master. Consult [docs/catalog-import-and-browsing-redesign.md](docs/catalog-import-and-browsing-redesign.md) and [docs/implementation-steps-2026-09-28.md](docs/implementation-steps-2026-09-28.md) for lineage only, not as current findings.

## Non-negotiable Rules
- Keep platform detection and platform-specific implementation selection inside `lib/platform/` (until that package exists, don't add new scattered platform checks). Shared UI chooses layouts from constraints and available input, not OS names.
- Keep UI independent of databases, HTTP clients, native media packages, and storage implementations. Depend on interfaces and inject dependencies.
- Keep catalog browsing paged through `CatalogQueryService`; never load a full production playlist into UI state.
- Add database changes as new append-only migrations; never edit an existing migration. WAL is intentionally disabled due to measured import regression.
- Every interactive TV control must be reachable and usable by remote/keyboard, with visible focus and working Back. Add key-event widget tests for navigation/focus changes.
- Never display or log credential-bearing playlist/stream URLs. Keep secrets behind `PlaylistSecretStore`.
- Preserve existing behavior unless the selected work package explicitly changes it. Avoid unrelated refactors.

## Verify
Run `flutter analyze` and `flutter test` for code changes. The analyzer baseline is clean after WP-0.2. For webOS builds, use `tool/build-webos.sh` from the supported Linux/WSL/DevContainer environment; see the plan and repo docs for platform setup.
The optional `tool/validate.ps1` runs analysis and architecture tests first, then selected tests or the full suite. See the [validation instructions](README.md#validation).

## Test/Toolchain Notes
- `testWidgets` uses FakeAsync: advance time with `tester.pump(duration)`; real delays/timers won't elapse on their own.
- Fire-and-forget database work must tolerate the database closing during test teardown.
- The import benchmark must be invoked with `flutter test test/benchmark/import_benchmark.dart`, not `dart run`.
- A killed native-assets test/benchmark process can leave `flutter_tester.exe`/`dart.exe` holding `build/native_assets`; see the cleanup command in [docs/architecture-code-improvements.md](docs/architecture-code-improvements.md).
