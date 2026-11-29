# Agent Navigation

Read [AGENTS.md](../AGENTS.md) for rules. Before implementation, select an
unblocked package in the [work-package plan](architecture-code-improvements.md)
and check relevant [decisions](decisions.md). Status entries supersede older
plan notes; source and tests establish current behavior.

| Task | Start with | Related tests and references |
|---|---|---|
| Playback and continuity | [Playback contract](../lib/services/playback/playback_contract.dart), [session](../lib/services/playback/playback_session.dart), [player controller](../lib/features/player/player_controller.dart) | [Playback skill](../.agents/skills/playback-engineering/SKILL.md), [continuity plan](design-evolution-implementation-plan.md) |
| Platform and webOS | [Platform profile](../lib/platform/platform_profile.dart), [webOS adapter](../lib/platform/webos_playback_adapter.dart) | [Architecture rules](../test/architecture/architecture_rules_test.dart), [webOS build wrapper](../tool/build-webos.sh), [packaging guide](../README.md#webos-packaging-and-deployment) |
| Catalog, imports, paging | [Import/storage code reference](playlist-import-and-storage.md), [performance implementation](playlist-import-performance-implementation.md), [Catalog services](../lib/services/catalog/), [catalog state](../lib/state/catalog_view_state.dart) | [Catalog redesign](catalog-import-and-browsing-redesign.md), [dated import performance](import-performance.md), [import tests](../test/catalog_importer_test.dart) |
| Storage and migrations | [Database adapter](../lib/services/storage/database_adapter.dart), [storage migrations](../lib/services/storage/storage_migrations.dart) | [Migration tests](../test/services/storage/database_migrations_test.dart); append migrations, never edit applied ones |
| TV focus, navigation and layout | [Navigation controller](../lib/app/navigation/navigation_controller.dart), [features](../lib/features/), [shared UI](../lib/ui/) | [Navigation focus tests](../test/features/navigation_focus_test.dart), [design guidelines](design-guidelines.md) |
| Testing and validation | [Dart testing skill](../.agents/skills/dart-add-unit-test/SKILL.md) | [Validation instructions](../README.md#validation), [architecture tests](../test/architecture/architecture_rules_test.dart) |

Use the [documentation index](README.md) for other plans and historical
context. Do not treat a plan, mock test or desktop run as device validation.
