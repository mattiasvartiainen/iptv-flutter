---
name: playback-engineering
description: "Use when changing or testing IPTV playback adapters, player lifecycle, seek, resume, completion, native video surfaces, or playback progress on Android, Windows, or webOS."
---

# Playback Engineering

## Read first

1. Select the applicable work package and check D-7/D-11 in
   [decisions](../../../docs/decisions.md). Check the current
   [continuity plan](../../../docs/design-evolution-implementation-plan.md)
   before changing completion, progress, or resume.
2. Read the [contract](../../../lib/services/playback/playback_contract.dart),
   [session](../../../lib/services/playback/playback_session.dart),
   [controller](../../../lib/features/player/player_controller.dart), and the
   relevant backend and tests. Inspect composition when wiring dependencies.

## Preserve the contract

* `PlaybackSession` serializes commands and uses generations to reject obsolete
  work. Exercise load cancellation, same-item replacement, stop, disposal and
  late callbacks. Do not equate an item ID with a session generation.
* Preserve D-7: stop on route exit; pause playing VOD in background and resume
  only the same active session; stop Live. Keep only one stream active.
* Backends own stable resource-scoped video surfaces; controls use advertised
  capabilities and typed errors. Keep platform selection in `lib/platform/`.
* Raw completion callbacks, position-derived `isCompleted`, a seek to duration,
  and explicit stop are not proof of natural end. MediaKit's reused player does
  not attribute its boolean completion stream to a resource. Do not mark
  progress complete from these signals without a verified causal contract.
* Movie progress and resume are enabled on all platforms and write to the real
  library; native-device validation and natural-end attribution remain incomplete.
  Use a disposable library for experiments and preserve session/profile/playlist identity.
* Never log or display credential-bearing URLs or native error text that could
  contain them. The [webOS build wrapper](../../../tool/build-webos.sh) verifies
  and patches pinned native logging; do not bypass it or set its safety marker.

## Verify

Run focused tests for the changed contract, session, controller and adapter;
use the [controlled adapter](../../../test/support/controlled_playback.dart)
for deterministic races. Test seek versus natural end, delayed callbacks,
unknown duration and failures where relevant. Run analysis and the full suite
as required by the work-package plan; see [validation](../../../README.md#validation).
Report target-device evidence separately: fake events and Windows tests do not
establish webOS behavior.
