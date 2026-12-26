# Architecture & Code Improvements Plan

> **Audience:** AI coding agents first, humans second.
> **Source:** Audit performed against [flutter-architecture-engineering-audit.md](flutter-architecture-engineering-audit.md) on 2026-10-03 (commit `357bb4a`, "Add search").
> **Targets:** Android (phone + Android TV), Windows, LG webOS (TV). Linux desktop is a development target only.
> **Authority:** Section 1 tracks current delivery; section 5 and the
> [architecture tests](../test/architecture/architecture_rules_test.dart) define
> guardrails. Sections 2-4 retain the 2026-10-03 audit snapshot with later
> annotations, not a current defect list. Use [current architecture](architecture.md)
> and the [documentation index](README.md) when old descriptions disagree.

---

## 0. How an agent must use this document

1. **Pick exactly one work package (WP)** whose dependencies are all `DONE` in the [status table](#1-work-package-status). Do not combine work packages in one change unless the WP says so.
2. **Read the WP fully**, then read every file listed under *Touches* before editing. Line numbers in this document are hints from the audit snapshot; re-locate code by symbol name.
3. **Read the skills listed in the WP** (paths under `.agents/skills/`) before implementing.
4. **Preserve behaviour** unless the WP explicitly changes it. These are refactors and fixes, not rewrites.
5. **Verify** with the commands under *Verify*. The baseline for every WP is:
   ```powershell
   flutter analyze
   flutter test
   ```
   Both must be green (analyzer: no *new* issues) before you mark a WP done.
6. **Update the status table** in this file (`TODO` → `DONE`, add the date and a one-line note). If you discover the WP is wrong or blocked, set it to `BLOCKED` and write why — do not improvise a different design.
7. **Respect [Open decisions](#9-open-decisions-requiring-a-human).** If a WP depends on an undecided item, stop and ask.
8. Never weaken the [architecture rules](#5-architecture-rules-the-contract) to make a change pass. If a rule blocks a legitimate change, record it in the WP notes and ask.

Known toolchain gotchas (from repo memory, keep in mind):

- `testWidgets` runs in a FakeAsync zone: real `Future.delayed`/`Timer` never fires unless the test pumps time.
- Fire-and-forget DB work must tolerate the database being closed by a test's `tearDown`.
- Killed benchmark/test runs can leave `flutter_tester.exe` holding `build\native_assets\...\sqlite3.dll`. Fix: `Get-Process flutter_tester,dart | Stop-Process -Force; Remove-Item -Recurse -Force build\native_assets`.
- `tool/benchmark_import.dart` can only run via `flutter test test/benchmark/import_benchmark.dart`.

---

## 1. Work package status

WP-import-bounded-rows replaces full parsed-row retention with bounded worker
batches staged in the existing session-scoped SQLite scratch tables for both
cold imports and warm diffs. Dependency: WP-import-conditional-refresh (DONE).
Touches: catalog importer and warm extension, importer/worker/recovery tests,
benchmark and import references, and this status table. Skills:
dart-add-unit-test, dart-run-static-analysis. Preserve atomic publication,
existing diff/identity semantics, conditional 304, cancellation and startup
recovery; never expose or log scratch URLs. Compare the same 100k synthetic
workload before/after, including peak process RSS and timings. The warm key
index and duplicate tracking still grow with item count, so do not claim a
strict overall memory limit or device validation.

WP-import-conditional-refresh skips parsing and reconciliation when a direct
playlist request receives a valid HTTP 304 for a strong ETag bound to the same
source, parser version and complete last-good catalog. Dependency:
WP-import-last-good-validation (DONE). Touches: catalog worker/protocol,
cold/warm importers, append-only storage migration, focused import/worker and
migration tests, synthetic benchmark, import references, README and this status table. Skills:
dart-add-unit-test, dart-run-static-analysis. Preserve normal full imports for
missing/unsafe validators, failed imports, changed sources and redirects;
never expose credentials. No digest-based shortcut or memory redesign here.

WP-import-last-good-validation rejects detectable incomplete or malformed
playlist responses before publication, preserving the last successful catalog.
Dependency: WP-import-visible-progress (DONE). Touches: catalog import worker,
cold/warm importers, focused worker/import/session tests, import/storage and
performance references, README and this status table. Skills: dart-add-unit-test,
dart-run-static-analysis. Reject partial HTTP responses and any rejected
records; report a safe failure and retain rejection counts. Test compressed
responses, intentional valid removals, failed refreshes and cached fallback.
Do not infer incompleteness from item counts or claim clean EOF proves it.

WP-import-visible-progress exposes phase-specific progress during first imports,
phone pairing and refreshes without requiring verbose diagnostics. Dependency:
WP-import-benchmark-attribution (DONE). Touches: playlist controller, settings
progress/editor/pairing widgets, catalog importer finalization progress, their
focused tests, README, import/storage reference and this status table. Skills:
dart-add-unit-test, dart-run-static-analysis, dart-use-pattern-matching.
Keep old catalog publication and error behavior unchanged; distinguish
finalization and queued indexing from completed import or search readiness.

WP-import-benchmark-attribution prepares the first stage of the approved
playlist-import redesign. Dependency: none. Touches: synthetic import
benchmark, its focused test, import performance plan and this status table.
Skills: dart-add-unit-test, dart-run-static-analysis, dart-use-path-package. Correct the timer probe,
report existing stage spans and distinguish catalog-ready from search-ready
without changing production behavior. Do not treat synthetic measurements as
device acceptance.

WP-android-foreground-screen keeps the Android screen awake while Bubo's
activity is visible, including browsing and paused playback. Dependencies:
none. Touches: Android MainActivity, README and this status table. Use Android's
native window flag so backgrounding restores normal timeout without adding
packages, wake-lock permissions or platform checks to shared Flutter code.
Verify Android compilation and the actual foreground window flag on the phone;
keep normal background behavior and never bypass device locking.

WP-local-mock-playlist adds a repository-owned M3U fixture with original
artwork and short generated media. The user-approved expanded catalog has
12 Live channels, 18 movies and 9 series, each with 2 seasons and 3 episodes
per season, grouped into three categories per section. Six original generated
cinematic scenes become portrait posters with fictional titles and credits.
All 84 entries reuse the same three media files with distinct query parameters.
Dependencies: none. Touches: mockdata,
the existing catalog importer test and README. Skills: dart-add-unit-test,
dart-run-static-analysis, dart-use-path-package, playback-engineering.
Use the unchanged production importer/browser/player and a loopback-only
standard HTTP server with Android USB forwarding. Preserve real playlists,
keep fixtures out of production assets, and label the finite HLS clip as demo
media. Verify the exact imported kinds/counts/season/episode, local image/media
responses, generated codecs/durations, real app import/browsing/playback,
analysis and the full suite. No signing or Play Console changes.

WP-google-play-phone-artwork prepares phone-first Play listing artwork from
the existing Bubo branding. Dependencies: WP-android-play-identity (DONE).
Touches: images/google-play, README and this status table. No application-code,
signing or Play Console changes. Follow current Google Play asset requirements:
512x512 32-bit sRGB PNG icon under 1024 KB, 1024x500 opaque feature graphic,
and genuine app screenshots without credentials or unlicensed third-party
artwork. Verify exported dimensions/color formats and visually inspect assets.
Phone screenshots require a connected Android device and safe public content;
do not substitute desktop screenshots or test goldens as phone captures.
The user subsequently requested current-playlist private drafts, with public
content replacement deferred. Those drafts must remain outside the repository
and must not be presented as ready for upload.

Evidence (2026-12-20): exported and visually inspected the Bubo icon and
feature graphic. PNG header/CRC validation confirms required dimensions,
8-bit RGBA/RGB formats, sRGB metadata and icon size below 1024 KB. The user
approved both assets. Four genuine phone drafts were then captured from the
current playlist without showing connection fields. Opaque 1080x2124 PNGs pass
dimension/aspect/file-size/CRC checks and were visually inspected; system bars
were cropped without stretching. Original rotation settings were restored and
verified. Previous Live group restoration was requested; its final verification
could not complete once the Bubo interface was no longer accessible. Public
content clearance/replacement and release-build recapture remain outstanding.
The user accepted the four screenshots as private drafts with final content
replacement deferred. No application code or Play Console settings changed.

WP-android-play-identity applies the user-approved Android application ID and
namespace `com.smulsoft.buboiptv`, keeping version `1.0.0+1`. Dependencies: none.
Touches: Android app Gradle configuration, Kotlin activity package/path and
README. Skill: dart-run-static-analysis. Keep SDK defaults, signing, other
platform identities and existing installed data unchanged. Document that the
new Android ID installs separately from the old test app. Verify an ARM64
debug APK's compiled package/version/activity, analysis and the full suite.
No Play Console, signing-key or release-track changes in this work package.

Evidence (2026-12-20): ARM64 debug APK builds; Android build-tools inspection
confirms package `com.smulsoft.buboiptv`, launcher
`com.smulsoft.buboiptv.MainActivity`, version name `1.0.0` and version code `1`.
Resolved compile/target SDK are 36 and minimum SDK is 24. Analysis is clean
and all 1281 executed Flutter tests pass (two skipped). The APK was not
installed or uploaded; release signing and Play availability remain unverified.

WP-playlist-url-trimming trims leading/trailing whitespace from user-entered
playlist URLs and Xtream server addresses before verification and saving.
Dependencies: WP-playlist-connection-feedback (DONE). Touches: playlist editor
controller, existing editor tests and README. Skills: dart-add-unit-test,
dart-run-static-analysis. Reuse existing validation and pairing normalization;
preserve URL contents, encoded query parameters and exact passwords. Verify
normalized verifier/save inputs, editor import, analysis and the full suite.

Evidence (2026-12-20): regressions fail before the fix and pass after trimming
editor draft URLs/server addresses. Verification, saving and first import
receive trimmed addresses; encoded query contents and exact passwords remain
unchanged. All 79 focused tests and 1281 full-suite tests pass (two skipped);
analysis is clean. Windows debug hot reload succeeds without runtime errors.

WP-playlist-connection-feedback adds user-friendly EPG and refresh errors,
a bounded background HTTP check of the active playlist at startup, and an
immediate first import after adding a playlist. Dependencies: none. Touches:
EPG repository/status UI, playlist error mapping, catalog sync results,
playlist controller/composition, shell warning, editor and focused tests.
Skills: dart-add-unit-test, dart-run-static-analysis. Keep cached content usable
after failed automatic refresh, preserve scheduled refresh policy and inactive
playlist selection, suppress stale connection results, never reveal URLs or
credentials, and never block Home on the connection check. Verify error/retry,
new-playlist import/failure without duplication, startup/disposal races,
remote controls, analysis and the full suite.

Evidence (2026-12-20): safe EPG/refresh warnings and Retry/settings actions,
cached-content fallback, immediate first import without duplicate saves, and
nonblocking startup/stale/disposal checks pass. Analysis is clean; all 1281
executed Flutter tests pass (two skipped). Windows ARM64 debug builds and hot
reload succeeds without runtime errors. A subsequent cold launch loads the
existing catalog, verifies the active account through the small Xtream API
request and retrieves EPG without the earlier full-playlist probe timeout.
Phone/webOS hardware and representative stream playback were not validated.

WP-windows-debug-hot-reload fixes the ARM64 ANGLE header compatibility error
and validates native Windows desktop hot reload. Dependencies: none.
Touches: Windows CMake target settings, VS Code run task and README.
Preserve the pinned native libraries, D3D11-first playback selection, x64
builds and installed data. Restore only the removed legacy enum required by
the current video plugin; do not modify generated sources or the package cache.
Verify the Windows ARM64 debug build, running app and successful hot reload,
then run analysis and the full suite.

Evidence (2026-12-20): the Windows ARM64 debug build passes and the native
`bubo_iptv.exe` runs in the VS Code Flutter terminal with its video libraries
registered. A temporary desktop header label was compiled and hot reloaded,
verified in the live widget tree, then restored and reloaded without changing
the process or main isolate. The app stays responsive and reports no runtime
errors. Windows build-wrapper tests pass, analysis is clean and all 1258
executed Flutter tests pass (two skipped). Representative stream playback
is not established by this hot-reload check.

WP-startup-refresh-progress shows startup and playlist-refresh progress beneath
the owl while retaining the existing refresh-before-Home policy. Dependencies:
WP-bubo-startup-loader (DONE). Touches: startup UI, playlist progress callback,
startup tests and README. Skills: flutter-build-responsive-layout,
dart-add-unit-test, dart-run-static-analysis. Show progress independently of the
verbose-refresh setting, avoid displaying source URLs, retain failure/retry and
first-run behavior, and verify compact and large-text layouts.

WP-home-remembered-vod-groups makes Home Movies/Series previews use their saved
catalog selections, including named groups and built-in collections. Dependencies:
WP-home-section-shortcuts (DONE). Touches: catalog view state, Home group labels,
existing Home tests and README. Skills: dart-add-unit-test,
dart-run-static-analysis. Preserve Live previews, bounded paging, automatic
content filtering, per-playlist persistence and fallback for unavailable groups.
Refresh previews when selection changes, reject obsolete Home requests and
verify returning Home, restored selections, built-in collections and fallback,
then run analysis and the full suite.

Evidence (2026-12-20): widget regressions verify Movies/Series previews update
after selection and return to Home, retain selections after rebind, and fall back
when a named group disappears. All groups, Favourites and Recent previews use
the matching bounded queries; Live previews remain unchanged. Analysis is clean
and all 1243 tests pass. No physical-device validation was performed for this slice.

WP-bubo-startup-loader shows only the supplied owl while application startup
loads storage, preferences, saved playlists and initial Home previews.
Dependencies: WP-bubo-branding (DONE). Touches: app initialization composition,
testing dependency factory, existing startup tests and README. Skills:
flutter-build-responsive-layout, dart-add-unit-test, dart-run-static-analysis.
Gate on the existing startup future, not timers or artwork/network completion.
Do not mount empty Home before startup settles. Preserve first-run Add playlist,
existing playlist failure reporting and background indexing; show a safe retry
screen for uncaught startup failures. Verify delayed storage, delayed previews,
first-run completion, failure/retry, disposal, analysis and the full suite.

Evidence (2026-12-20): controlled widget tests hold storage and Home group
queries independently, proving the owl remains visible and Add playlist/empty
Home do not appear early. First run, safe failure/retry and completion after
unmount pass. Analysis is clean, all 1240 tests pass and the debug ARM64 APK
builds. The previously connected phone is unavailable, so this APK has not
been installed or startup-validated on the physical device.

WP-home-section-shortcuts makes the Live TV, Movies and Series Home titles
open their existing catalog pages and adds a Favourites shortcut beside See all
for each section. Dependencies: WP-home-compact-three-cards (DONE). Touches:
Home section headers, app navigation/controller, catalog group selection,
existing Home tests, directly affected visual baselines and documentation.
Skills: flutter-build-responsive-layout, dart-add-unit-test,
dart-run-static-analysis. Reuse paged Favourites and remembered selections,
preserve See all and Back, support touch, pointer and remote focus, and avoid
overflow at compact widths or large text. Verify all kinds and empty favourites,
keyboard/remote activation and Back, affected visual baselines, analysis and
the full suite.

Evidence (2026-12-19): phone and desktop widget tests exercise all three
title/Favourites/See all journeys, paged favorite results and remembered
selection. Remote arrow/OK/Back and empty favorites pass; compact large-text
headers wrap without overflow. Reviewed the five affected Home snapshots.
Analysis is clean; all 1236 tests pass and the debug ARM64 APK builds.
The previously connected phone disconnected during validation, so this
follow-up APK has not yet been installed or checked on the physical phone.

WP-home-compact-three-cards fits three Home preview cards across compact
touch layouts, including Recent, Live TV, Movies and Series. Dependencies:
WP-bubo-branding (DONE). Touches: Home strips, compact Live preview tile
presentation, existing Home widget tests and directly related documentation.
Skills: flutter-build-responsive-layout, dart-add-unit-test,
dart-run-static-analysis. Base layout on available space and input capability;
preserve pointer/remote layouts, list preference, artwork, activation, EPG and
accessibility. Verify exact three-card fit across multiple phone widths,
large-text behavior, unaffected desktop/remote layouts, analysis and full tests.

Evidence (2026-12-19): focused tests verify all four strips at 320/390 logical
pixels, 2x text, wider touch windows and narrow pointer/remote windows, plus
horizontal scrolling and activation. Existing desktop/remote visual baselines
and list-view tests pass. Analysis is clean and all 1232 tests pass. The debug
ARM64 APK was installed in place on the connected Samsung; Home accessibility
bounds confirm three cards fit across populated rows, and no current app-process
runtime error entries were observed.

WP-bubo-android-icon replaces the Flutter Android launcher artwork with the
existing Bubo owl. Dependencies: WP-bubo-branding (DONE). Touches: five legacy
launcher PNG densities, an adaptive foreground/background and API 26+ launcher
resource, README, decisions and this plan. No Dart skills are needed for native
assets. Preserve the existing manifest resource name, application ID, user data
and Android TV banner. Keep the owl inside the adaptive icon's safe circle so
launcher masks do not crop it. Verify generated dimensions, actual APK resources,
build/update and phone appearance. May share final analysis, suite validation
and phone deployment with WP-bubo-compact-brand at the user's request.

Android icon/header evidence (2026-12-18): generated 48/72/96/144/192px
legacy icons and a 432px adaptive foreground fitted to the 66dp safe circle.
The rebuilt APK contains all five densities and the API 26 adaptive resource
with matching background/foreground references. Updated the connected Samsung
in place; visually checked the owl in Android app info and before the full
Bubo IPTV Player header title. Playlists/settings were preserved; no current
app-process runtime error entries were observed. Shared final analysis is
clean and all 1225 tests pass, including narrow/large-text Settings/Back checks
and the reviewed compact Home snapshot.

WP-bubo-compact-brand places the supplied owl immediately before the Bubo
IPTV Player title in the compact Home app bar. Dependencies: WP-bubo-branding
(DONE). Touches: shell app bar, existing layout tests, compact Home snapshot
and related documentation. Skills: flutter-build-responsive-layout,
dart-add-unit-test, dart-run-static-analysis. Preserve page titles, Back,
toolbar actions, fullscreen video and desktop branding. Verify narrow/large
text layouts, Settings/Back navigation, the affected snapshot, analysis and
the full suite; rebuild/install on the connected phone without clearing data.

WP-bubo-android-validation builds and smoke-tests the current app on the
user-connected Android phone. Dependencies: WP-bubo-branding (DONE).
The user approved upgrading the Android build toolchain after Flutter 3.50.2
rejected the old Gradle configuration. Touches: Android Gradle wrapper,
plugin versions, Kotlin compiler settings, the existing secure-storage
plugin's compile SDK override, Flutter-managed compatibility
properties and related documentation. Match the installed Flutter SDK's
supported template versions without bypassing dependency checks. Preserve
application ID, existing phone data, touch-first layouts and playback policy.
Verify APK build/install/launch and available on-device smoke scenarios;
report playlist/playback scenarios separately when user input is required.
On-device testing reproduced automatic Live resume on foreground. Keep
lifecycle ownership in PlayerController rather than the native video plugin;
include the adapter and a focused regression in this package.
Run analysis and the full Flutter suite after build-configuration changes.
Use playback-engineering; consult focused Dart/UI skills before runtime edits.

Android evidence (2026-12-18): debug ARM64 APK builds and updates the existing
installation without clearing data on a physical Samsung phone running
Android 17. Verified catalog import/activation, touch navigation, Search,
Back, saved theme across process restart, and Home Recent with the viewed
Live channel. The user confirmed Live picture and sound. A controlled device
test reproduced automatic Live resume before disabling the plugin lifecycle
observer; the rebuilt/reinstalled fix remains Stopped after a confirmed Android
activity stop and foreground return. No app-process Flutter/Android runtime
error entries were observed in the final checks. The temporary USB screen-awake
setting and original Midnight theme were restored. Movie seek/resume,
subtitle behavior and portrait/landscape transitions remain unverified on this
phone. The legacy Settings "Import: never" label was not updated by successful
catalog imports; use import completion events and loaded catalog content as
evidence, not that label. Its status-field reconciliation is a separate follow-up.

WP-bubo-windows-icon embeds the supplied Bubo owl in the Windows executable
and native window icon. Dependencies: WP-bubo-build-outputs (DONE). Touches:
the existing Windows ICO resource and directly related documentation. Generate
standard Windows icon sizes from the existing owl crop without changing the
original image, application identity or other platforms. No Dart skills are
needed for this native asset change. Verify the ICO frames, actual Windows
release build and embedded icon, analysis and the full Flutter suite.

WP-bubo-build-outputs renames native executables to `bubo_iptv.exe` on Windows
and `bubo_iptv` on Linux/webOS, following the user's build-output request.
Dependencies: WP-bubo-branding (DONE). Touches: Windows/Linux CMake binary
names and legacy Windows install-prefix cache migration, Windows
version-resource filename metadata, webOS manifest entrypoint,
README, decisions and this plan. No Dart skills are needed for native metadata
changes. Preserve application/package IDs, Windows company/product names,
Linux GTK identity, data locations and platform package filename conventions.
Verify the actual Windows release executable and its version resource,
existing build-wrapper checks, analysis and the full Flutter suite. Linux
and webOS native builds require their supported Linux environment.

WP-bubo-ambient-background refines the approved Bubo themes after visual
feedback: retain an almost-black canvas and add faint theme-accent and
complementary-color gradients instead of a uniform tinted background.
Dependencies: WP-bubo-branding (DONE). Touches: app theme, shell background,
existing theme/visual tests and directly related documentation. Skills:
flutter-build-responsive-layout, dart-add-unit-test, dart-run-static-analysis.
Keep the gradient static (no animation/timers), preserve readable layered
panels, focus/Back, saved themes and black/transparent video surfaces. Verify
background luminance/contrast, reviewed snapshots, existing playback/focus
regressions, analysis and the full suite.

WP-bubo-branding adds the approved Bubo IPTV Player display name and supplied
owl artwork, a left-aligned desktop brand with centered navigation when space
permits, and three saved dark themes: Midnight (default), Twilight and Graphite.
Use semantic theme surfaces and restrained gradients to distinguish groups,
channels and programme data. Dependencies: none. Touches: app composition,
theme/tokens, shell, group sidebar, desktop EPG, preference service/controller,
Settings, display-name metadata, assets, related tests and documentation.
Skills: flutter-build-responsive-layout, dart-add-unit-test,
dart-run-static-analysis. Preserve package IDs, binary names, storage paths,
playback surfaces, catalog paging and existing focus/Back behavior. Verify
preference persistence/failure, contrast, keyboard/remote theme selection,
centered and narrow header layouts, reviewed Flutter snapshots, analysis and
the full suite. Platform packaging and native-device appearance remain
separate validation.

Validation (2026-12-18): analysis clean; all 1222 tests pass, including saved
theme/error handling, contrast, keyboard/remote selection, header centering,
narrow windows and stable active video/session across theme changes.
Reviewed and regenerated all 17 directly affected compact/wide snapshots for
the new global palette/branding/button typography, plus six desktop
Home/Settings theme snapshots. This supersedes the older four visual-baseline
mismatches; it does not claim unrelated playback fixes. Reviewed desktop Live
captures for all three themes. Windows ARM64 release builds through
`tool/build-windows.ps1 -Architecture arm64`; the direct debug build hits the
existing media_kit_video/ANGLE missing `EGL_PLATFORM_ANGLE_TYPE_D3D9_ANGLE`
definition. No dependency or native-media workaround is added. Native
appearance/input and other platform packages still require device validation.
The Windows debug limitation is superseded by WP-windows-debug-hot-reload
(2026-12-20); its target-scoped legacy enum compatibility preserves the pinned
libraries and existing renderer selection.

WP-recent-query-planning fixes the Recent-series startup regression on large
catalogs. Dependencies: none (correctness repair). Touches:
`sqlite_catalog_query_service.dart`, existing user-library query tests and
this plan. Skills: dart-add-unit-test, dart-run-static-analysis. Drive Recent
queries from watch history before evaluating catalog/series filters; preserve
date ordering, pagination and hidden/adult filtering. Reuse existing indexes,
without changing user data or migrations. Verify a scaled sparse-history
regression, the exact production queries against a read-only real catalog,
focused tests, analysis and the full suite.

WP-home-recent-artwork extends WP-home-personalization with paged Recent
groups for Live, Movies and Series, remembering the selection. Home combines
up to three entries per section in descending viewing-date order; series
history opens one overview per series. Record episode starts for Recent only,
without enabling episode progress or resume. Move Home Live logos to the left
and resolve missing movie/series posters through existing metadata repositories,
with bounded preview requests and cancellation. Dependencies:
WP-home-personalization (DONE). Touches: catalog query models/services/facade,
catalog state, group selectors, Home/media tiles, player history, focused tests
and documentation. Skills: flutter-build-responsive-layout,
playback-engineering, dart-add-unit-test, dart-run-static-analysis. Preserve
raw Live query pages, hidden/adult filtering, keyboard/Back, movie continuity
and provider credential safety. Verify architecture/focused tests, analysis
and the full suite; review only directly changed Home goldens.

WP-home-personalization adds a prominent Add playlist action to empty Home,
Live previews with channel names, right-aligned logos and available EPG, and
full-artwork movie/series previews with hover/focus information. Collapse Live
duplicates by the existing presentation grouping key, retaining the first
preview. Add a bounded Recent row above the other sections, shown only when
watch history has visible items; record Live starts separately from movie
progress. Dependencies: none. Touches: Home, shared media tiles, catalog
queries/state, player history, composition, tests and documentation. Skills:
flutter-build-responsive-layout, playback-engineering, dart-add-unit-test,
dart-run-static-analysis. Preserve hidden/adult filtering, focus/Back, catalog
paging, movie progress and existing activation routes.

WP-playlist-visibility adds playlist refresh-interval editing and group
visibility controls. Reuse existing refresh and hidden-group storage, retain
existing playlist intervals, and default new playlists to three days. On normal
playlist load, refresh due playlists before displaying them. Hidden groups and
their content are excluded from browsing, Search and Favourites. Group switches
show eye icons and visible/hidden labels, and save immediately even if the
playlist editor is cancelled. Existing playlist intervals also save immediately;
source edits and new playlist creation require Save. Preserve paging, secret
handling, keyboard/remote navigation and append-only migrations.
Skills: dart-add-unit-test, dart-run-static-analysis,
flutter-build-responsive-layout.

WP-desktop-xtream-epg adds a pointer-first Live group programme timeline
using the verified Xtream account's per-stream EPG endpoints. Dependencies:
WP-desktop-navigation and WP-desktop-live-variants. Touches: Xtream client,
EPG repository and desktop Live workspace, dependency wiring, focused tests
and decisions. Use paged channels and bounded requests with in-memory caching;
show the timeline below a smaller video with channel information beside it.
Preserve active playback and touch/remote layouts. No database migration or
full XMLTV download. Skills: playback-engineering, dart-add-unit-test,
dart-run-static-analysis, flutter-build-responsive-layout.

WP-desktop-epg-persistent-cache is a deferred follow-up to
WP-desktop-xtream-epg. Consider a bounded persistent SQLite cache keyed by
playlist, connection revision and stream identity, without storing credentials
or credential-bearing URLs. Show cached programmes immediately when they cover
the current time, and refresh in the background when they are old or upcoming
coverage is low. Retain cached data and indicate possible staleness if refresh
fails. Programme coverage does not guarantee schedule accuracy, and providers
have no universal validity period; choose and validate refresh, retry, cleanup
and invalidation policies before implementation. Six hours is a proposed
starting point, not an approved provider guarantee. The existing five-minute
in-memory cache remains unchanged until this follow-up is undertaken.

WP-desktop-navigation revisits WP-first-playlist-group and
WP-desktop-live-workspace for the 2026-12-16 user request. Pointer-first
navigation moves to the top, with a persistent group sidebar for Live, Movies
and Series. Remember explicit selections per playlist and section; restore
them with automatic adult filtering. Preserve touch/remote layouts and inline
Live player ownership. Skills: flutter-build-responsive-layout,
playback-engineering, dart-add-unit-test, dart-run-static-analysis.

WP-desktop-live-variants groups desktop Live streams in presentation only by
non-empty `tvg-id`, shows the best available version by default (FHD, HD, SD),
and exposes the other streams through a count control. Fetch raw variants for
the currently loaded page without changing catalog paging or schema. Keep blank
IDs separate, and leave touch/remote and non-Live catalog queries unchanged.
Skills: playback-engineering, dart-add-unit-test, dart-run-static-analysis.

WP-desktop-live-workspace implements the user-approved pointer-first Live
catalog viewing layout. Dependencies: completed WP-live-channel-rows and
WP-live-activation. Touches: Live catalog/player presentation, inline playback
route ownership, shell/group visibility, focused player/activation tests and
design documentation.
Skills: flutter-build-responsive-layout, playback-engineering,
dart-add-unit-test, dart-run-static-analysis. Preserve paged queries, one
active stream, stop on route exit and existing touch/remote presentation.
Keep an always-compact groups dropdown above narrow paged channel rows on the
left, and video/information on the right, inside the existing Live catalog route.
Video clicks and a hover-revealed control toggle in-app fullscreen without
reloading or pushing a player route. The initial unavailable programme guide is
superseded by WP-desktop-xtream-epg; portrait-phone changes remain deferred.

WP-windows-arm64-build supports native ARM64 and x64 Windows builds with
architecture-specific media libraries. Dependency: none. Touches: Windows
build wrapper, native plugin packaging, dependency manifests, README and this
plan. Preserve the existing MediaKit playback backend and x64 library versions;
verify both architectures separately and do not infer playback validation from
a successful build.

WP-windows-build-sdk makes the Windows build wrapper reproducible on ARM64
hosts with the current x64 native libraries. Dependency: none. Touches:
Windows build wrapper, README and this plan. Use the verified cached Flutter
3.41.9 SDK on ARM64 hosts, allow an explicit SDK override, and preserve PATH
selection on other hosts. Verify the user's direct wrapper command and script
diagnostics; do not modify plugins, global SDK configuration or playback.

WP-playback-header-comparison tests a provider-compatibility hypothesis from
comparison with the user's working IPTV_PLAY app. Dependency: none. Touches:
shared desktop/Android playback headers, existing native-header test and this
plan. Skills: playback-engineering, dart-add-unit-test,
dart-run-static-analysis. Match the working app's VLC-style User-Agent and omit
the explicit HLS Accept header. Preserve lifecycle, backend selection, import
headers, stream URLs and webOS behavior; LG custom headers are unsupported.
The reported 30-60-second interruption remains unconfirmed until the same
provider stream is tested beyond that interval with credential-free tracing.

WP-import-memory-first implements the selected full-parsed-row in-memory
pipeline: bulk cold insert, one warm key/hash/ordinal snapshot, in-memory diff,
and one atomic transaction for staging/reconciliation. Dependency: none. Touches:
catalog worker/importer, focused import/worker/telemetry tests, code-correlated
import reference and performance plan. Skills: dart-add-unit-test,
dart-run-static-analysis. Preserve old warm data until commit, check cancellation
before commit, keep raw response bytes streaming rather than retaining a second
full copy, and do not claim device memory safety from synthetic RSS.

WP-agent-workflow adds a compact navigation index, project-specific testing
guidance, an on-demand playback skill, and a validation script. Dependency:
none. Touches: agent guidance, skills, README, this plan, and validation
tooling. Preserve existing required checks and application behavior.

WP-continuity-preparation integrates the progress foundation behind a
disabled-by-default experimental build flag and prepares an explicit resume
command without UI activation; it also documents MediaKit attribution evidence.
Dependency: WP-progress-foundation. Touches: player controller, playback
session and progress foundation, app composition, build flags, focused
playback/player tests, and design documentation. Skills: dart-add-unit-test,
dart-run-static-analysis, dart-write-documentation,
flutter-apply-architecture-best-practices. Preserve D-7 and keep DE-12/DE-13
blocked until completion attribution and target validation are established.

The 2026-12-18 movie continuity request adds a Continue Watching group and
revises the movie threshold to 98%; unknown-duration movies remain until
manually removed when a natural end cannot be confirmed. See D-11 in
[decisions](decisions.md). The user approved enabling this movie flow on all
platforms; general DE-12/DE-13 delivery and device validation remain open.

WP-experimental-movie-continuity implements the approved movie flow behind the
former default-off experimental flag. Dependency: WP-continuity-preparation.
Touches: playback progress and session integration, catalog query and library
storage, movie Details, group navigation, focused tests and this plan. Skills:
playback-engineering, dart-add-unit-test, dart-run-static-analysis,
dart-write-documentation, flutter-build-responsive-layout. Do not infer
natural completion or change episode policy; preserve D-7 and hidden groups.

WP-playback-reentrant-state addresses reentrant commands issued from synchronous
playback-state listeners. Dependency: WP-continuity-preparation. Touches:
playback session, session tests, and design documentation. Skills:
playback-engineering, dart-add-unit-test, dart-run-static-analysis. Preserve
generation guards and stop behavior; this
does not unblock progress or resume.

WP-movie-continuity-rollout enables the approved movie flow on all platforms
and exposes the paged continuity query through the production catalog façade.
Dependency: WP-experimental-movie-continuity. Touches: composition, catalog
façade and state, player, tests and continuity documentation. Skills:
playback-engineering, dart-add-unit-test, dart-run-static-analysis. Preserve
the 30-second threshold, movie-only rollout, hidden groups and D-7.

WP-movie-progress-time-format aligns saved movie and Resume timestamps with
the player display. Dependency: WP-movie-continuity-rollout. Touches: movie
Details, playback integration tests and documentation. Skills:
playback-engineering, dart-add-unit-test, dart-run-static-analysis. Preserve
saved positions and resume behavior.

WP-desktop-native-resume starts MediaKit movies at the saved position and
confirms the native position. Dependency: WP-movie-continuity-rollout. Touches:
the playback contract, session, desktop adapter, focused tests and continuity
documentation. Skills: playback-engineering, dart-add-unit-test,
dart-run-static-analysis, dart-write-documentation. Preserve cancellation,
session generations and saved progress on failure.

WP-subtitle-preferences remembers the last manually selected subtitle language
for movies and series. It adds autosaved automatic/preferred-language settings
and matches newly discovered tracks by language rather than resource-local ID.
Dependency: none. Touches: playback metadata/adapters/controller, preferences,
Settings, tests and documentation. Skills: playback-engineering,
dart-add-unit-test, dart-run-static-analysis. Preserve manual override, session
replacement, error visibility, native logging safeguards and Live behavior.

WP-progress-foundation prepares an inert DE-12 checkpointing foundation.
Dependency: WP-playback-library-identity. Touches: a playback progress policy
and serialized coordinator, an atomic SQLite checkpoint store, focused tests,
and design documentation. Skills: dart-add-unit-test,
dart-run-static-analysis, dart-write-documentation. Do not connect it to the
player or infer natural end; DE-12 and device validation remain blocked.

WP-completion-device-trace prepares opt-in, credential-free playback event
diagnostics and a repeatable LG TV seek/end test procedure. Dependency:
WP-raw-end-session. Touches: playback session, webOS and MediaKit adapters,
build flags, diagnostics, focused tests, and design documentation. Skills: dart-add-unit-test,
dart-run-static-analysis, dart-write-documentation. Preserve playback behavior,
the webOS logging safeguard, and the distinction between raw and confirmed end.

WP-raw-end-session carries unclassified end notifications from the standard and
webOS controller facades through their adapters and PlaybackSession. Dependencies:
WP-standard-raw-completion and WP-webos-raw-completion. Touches: playback
contract, session, both video-player adapters, focused tests and design docs.
Skills: dart-add-unit-test, dart-run-static-analysis, dart-write-documentation.
Preserve current player behavior and do not infer natural completion or write
progress. MediaKit resource attribution and physical native validation remain
separate prerequisites.

WP-webos-raw-completion adds a pinned local webOS Dart controller facade and
raw event tests while retaining the existing verified isolated native plugin.
Dependency: WP-standard-raw-completion. Touches: local controller package,
dependency manifests, webOS playback adapter and tests, and design documentation.
Skills: dart-add-unit-test, dart-run-static-analysis, dart-write-documentation.
Do not treat raw events as natural completion or modify native logging guards.

WP-standard-raw-completion adds a pinned local standard video-player controller
patch exposing raw platform completion events without classifying their cause.
Dependency: WP-completion-evidence. Touches: vendored video_player package,
dependency manifests, standard playback tests, and design documentation.
Skills: dart-add-unit-test, dart-run-static-analysis,
dart-write-documentation. Preserve playback behavior and do not infer natural
completion, write progress, or change the webOS logging safeguard.

WP-completion-evidence characterizes the existing video-player completion
signals before the DE-12 prerequisite. Dependency: WP-playback-library-identity.
Touches: standard and webOS playback tests and design documentation. Skills:
dart-add-unit-test, dart-run-static-analysis,
flutter-apply-architecture-best-practices. Exercise the real plugin controllers
through fake platform events; do not infer native-device seek behavior.

WP-session-progress covers DE-12. Dependency: WP-playback-library-identity.
Touches: player session and playback completion contract/adapters, user-library
persistence, focused player/storage tests, and design documentation. Skills:
dart-add-unit-test, dart-run-static-analysis,
flutter-apply-architecture-best-practices. Preserve D-7 and apply D-11 without
inferring completion from a seek or a manual stop.

WP-playback-library-identity completes DE-11. Dependency: WP-continuity-policy.
Touches: catalog item identity and lookup, activation, player session,
dependency composition, focused catalog/player tests, and design documentation.
Skills: dart-add-unit-test, dart-run-static-analysis,
flutter-apply-architecture-best-practices. Preserve playback behavior and do
not write viewing progress.

WP-continuity-policy completes DE-10. Dependency: WP-presentation-checkpoint.
Touches: decisions, design guidelines, and the design evolution plan. Record
the user's approved policy and representative scenarios without changing
application code or the existing player lifecycle.

WP-presentation-checkpoint completes DE-09. Dependencies: WP-adaptive-details,
WP-adaptive-episodes and WP-catalog-context (Live DE-05 is complete).
Touches: cross-feature presentation and playback journey tests, test harness,
visual baseline review, and design documentation. Skills:
flutter-build-responsive-layout, dart-add-unit-test, dart-run-static-analysis.
Preserve routes, playback and paging. Document native device checks separately;
do not infer them from widget tests.

WP-catalog-context completes DE-08. Dependencies: WP-poster-catalog and
WP-artwork-baseline (Live DE-05 is complete). Touches: CatalogScreen, a
feature-local context panel, MediaTile focus callbacks, PagedGridView resize
anchoring, scoped widget and visual tests, and design documentation. Skills:
flutter-build-responsive-layout, dart-add-unit-test, dart-run-static-analysis.
Keep queries paged and focus separate from activation; do not fetch item
details or start playback on focus. Preserve focus and scrolling on resize.

WP-adaptive-episodes completes DE-07. Dependencies: WP-artwork-baseline.
Touches: episode presentation in SeriesDetailsScreen and the compatibility
EpisodesRoute, shared MediaTile and layout sizing, scoped widget tests, and
design documentation. Skills: flutter-build-responsive-layout,
dart-add-unit-test, dart-run-static-analysis. Preserve inline season selection,
compatibility routes, paging, activation, focus, and existing view preferences.

WP-poster-catalog completes DE-06. Dependencies: WP-artwork-baseline.
Touches: MediaTile, MediaArtwork, AppTokens, movie and series catalog grids, scoped
widget and visual tests, and design documentation. Skills:
flutter-build-responsive-layout, dart-add-unit-test, dart-run-static-analysis.
Keep Home, Live, list-view preferences, activation and paged queries unchanged.
Use bounded artwork with titles below images and verify text scaling, focus,
artwork fallbacks, responsive density, sorting and keyboard navigation.

WP-adaptive-details completes DE-03. Dependencies: WP-artwork-baseline.
Touches: Details screen, Details widget tests, deterministic visual baseline
and design-plan documentation. Skills: flutter-build-responsive-layout,
dart-add-unit-test, dart-run-static-analysis. Preserve local and provider
metadata, Play and Back behavior; verify compact, wide and short layouts,
long content, missing artwork and keyboard focus.

WP-series-shared-fetch-test resolves the user-approved full-suite concurrency
blocker. Dependencies: none. Touches: SQLite series metadata repository,
shared-fetch cancellation tests and status documentation. Skills:
dart-add-unit-test, dart-run-static-analysis. Preserve cancellation and
deduplication behavior; synchronize the test on actual reader attachment
instead of elapsed time and retain all assertions.

WP-artwork-baseline completes the shared artwork checks in DE-02.
Dependencies: WP-design-visual-baseline. Touches: MediaArtwork, MediaTile,
artwork widget tests, synthetic visual fixtures and design-plan documentation.
Skills: flutter-build-responsive-layout, dart-add-unit-test,
dart-run-static-analysis. Preserve existing tile and Details appearance,
activation and bounded decoding; verify loading, failure, missing artwork,
poster/landscape/logo fitting, semantics and the existing golden baseline.

WP-analyzer-baseline resolves the two existing analyzer diagnostics blocking
the user-approved testing baseline. Dependencies: none. Touches: the focus
widget test, generated webOS tooling analysis configuration and related
documentation. Skills: dart-add-unit-test, dart-run-static-analysis. Await the
dialog result after it closes; preserve generated files and all other analyzer
diagnostics. The [webOS SDK generator](https://github.com/lg-flutter-webos/flutter-webos/blob/main/lib/webos_plugins.dart)
regenerates its entrypoint with an unawaited application `main`; the scoped
exception does not change that generated runtime behavior. Revisit it when
the SDK generator changes.

WP-test-baseline-blockers addresses the user-approved full-suite blockers
holding up the design baseline. Dependencies: none. Touches: Settings dialog
focus ownership and keyboard tests, telemetry widget test scheduling and
related documentation; extend the scope only if diagnosis identifies a
directly coupled cause. Skills: dart-add-unit-test,
dart-run-static-analysis, flutter-build-responsive-layout. Preserve keyboard
and remote behavior, real telemetry configuration coverage, and explicit
failure reporting. Do not skip tests or weaken assertions.

WP-design-visual-baseline records the current Home, Live, Movies, Series,
Episodes and Details screens before further design work. Dependencies: none.
Touches: visual golden tests, synthetic image fixture helper, golden images
and design-plan docs. Skills: flutter-build-responsive-layout,
dart-add-unit-test, dart-use-path-package, dart-run-static-analysis. Use
offline synthetic data and artwork; cover compact/wide, large text and
empty/error states. Do not modify application behavior.

WP-live-channel-rows combines the Live channel row and paged presentation as
one vertical slice. Dependencies: WP-first-playlist-group,
WP-safe-automatic-catalog. Touches: catalog screen, group sidebar, shared media
tile, shell view toggle, settings preferences and their tests, and current
design docs.
Skills: flutter-build-responsive-layout, dart-add-unit-test,
dart-run-static-analysis. Live defaults to rows and has its own persisted
card/row preference; other sections retain their existing shared preference.
Reuse the lazy paged grid and existing focus/activation behavior. No preview,
EPG, playback lifecycle, import or schema changes.

WP-compact-group-strip adds a responsive, horizontally scrollable group row
above compact Live, Movies and Series results, retaining the existing picker
and wide sidebar. Dependencies: WP-first-playlist-group, WP-safe-automatic-catalog.
Touches: group sidebar/compact strip, compact group widget tests and current
architecture/design-plan docs. Skills: flutter-build-responsive-layout,
dart-add-unit-test, dart-run-static-analysis. Preserve playlist-first defaults,
Favourites/All and explicit selection, adult filtering, paging, sorting, focus,
Back and current activation. No playback, import, data or schema changes.

WP-favourite-group adds a paged, explicitly selected Favourites group before
All groups in Live, Movies and Series. Dependencies: WP-safe-automatic-catalog.
Touches: catalog query contract/implementations, catalog view state, player
favourite invalidation, group picker, catalog/SQLite/state/widget tests and
current docs. Skills: dart-add-unit-test, dart-run-static-analysis,
flutter-build-responsive-layout. Retain the playlist-first default, per-kind
sorting, hidden-group policy and automatic adult filtering. Series favourites
are the distinct series containing at least one favourite episode. No import
or schema changes.

WP-safe-automatic-catalog excludes adult-labeled groups and explicitly marked
items from Home and automatic initial catalog views only. Dependencies:
WP-first-playlist-group. Touches: catalog query contract/implementations,
catalog view state, policy helper, state/SQLite/widget tests and current docs.
Skills: dart-add-unit-test, dart-run-static-analysis. Preserve paged results,
sort preferences, explicit group selection/Search, and import performance.
An all-adult catalog must not fall back to unfiltered All. Detection is
best-effort and not a parental control; future automatic history must reuse it.

WP-first-playlist-group selects the first visible playlist-ordered group for
Home previews and when opening Live, Movies or Series. Dependencies:
WP-live-activation, WP-3.1. Touches: catalog view state, navigation facade,
Home and group selector widgets, related state/widget/SQLite tests and docs.
Skills: flutter-build-responsive-layout, dart-add-unit-test,
dart-run-static-analysis. Preserve paged queries and per-kind item sort
preferences; explicitly selecting All or another group remains available at
every width. No changes to import, schema, native playback or search.

WP-live-activation starts selected Live channels without intermediate Details.
Dependencies: WP-player-guardrails, WP-XM-series. Touches: shared item activation,
AppScope/catalog/Home/Search callbacks, activation/navigation tests and docs.
Skills: dart-add-unit-test, dart-run-static-analysis. This approved behavioral
change applies only to resolved ContentType.live items. Movies/series episodes
retain Details; opening a section never auto-plays. Reuse PlayerController
and existing lookup generation/binding guards, remote/Back/focus and paging.
No metadata, import, migration, native backend or extra player-screen work.

WP-player-guardrails updates boundary checks and documentation authority.
Dependencies: WP-player-updates. Touches: architecture tests/helpers, playback
barrel/import consumers, docs index/current architecture and historical plans.
Skills: dart-add-unit-test, dart-use-path-package, dart-run-static-analysis.
Check direct directives and local re-export chains, including conditional
targets; keep playback contracts separate from native/fake implementations.
Label dated plans/audits as historical without discarding measurement evidence.
No playback behavior, dependencies, schema, import pipeline or product changes.

Implemented source-level direct/export/part checks with self-package URI
resolution, conditional-branch coverage and cycle-safe traversal. Shared UI
cannot expose native media, SQL, HTTP/storage packages or platform
implementations; only injected environment/capability surfaces are allowed.
Playback compatibility exports contain contracts/errors only; native/fake
consumers import their implementations explicitly. Presentation/behavior
separation and Material boundaries also check local re-exports.

The docs index separates current authority, active plans and historical
evidence. Original scaffold/import plans, MVP exclusions, audit snapshot and
reference SQL are labeled without removing old measurements. Current
architecture/root README now describe actual ownership, paging, persistence,
platform selection and implemented playback; native relaunch/hardware work
remains explicitly pending. Private imports of allowed libraries are not
traversed by these source-level checks; interface-type leaks still need review.

Verification: 15 architecture/fixture tests and 120 focused app/contract tests
pass. Broad regression: 918 passes and the two known Settings focus failures,
excluding the previously stalled telemetry file. Analyzer retains only two
baseline infos; Windows debug build passes. Changed local documentation links
resolve and the whitespace check passes.

WP-player-updates narrows position-driven rebuilds and metadata remapping.
Dependencies: WP-player-presentation. Touches: player screen/controls/dialog,
selected-value builder, Android/LG metadata mapping and related tests/docs.
Skills: dart-add-unit-test, dart-run-static-analysis, dart-write-documentation.
Preserve every playback event, control/focus/Back behavior and metadata update.
Subscribe presentation slices only to their consumed values; suspend hidden
position presentation. Reuse native metadata when its inputs are unchanged,
reset caches on resource replacement and retain credential-safe track labels.
No import, database, backend selection, new packages or frame-rate throttling.

Implemented selected-value presentation listeners: position changes update only
visible seek/time and optional diagnostics, not header/buttons/volume/dialogs.
Hidden position slices detach and catch up on reveal; dialog list/selection and
surface identity changes remain reactive. LG caches mapped tracks by verified
pinned-plugin list identity; selection/dimension changes reuse track lists.
Android retains media info until mapped dimensions change. Invalid FPS/size
values do not cause needless tick rebuilds/remapping. Cache disposal/replacement
clears credential filters and maps; playlist import remains untouched.

Verification: 130 focused tests pass, including 100-tick zero-rebuild selection
tests, hidden listener cleanup/reveal, metadata-object/track-list reuse,
volume/status/duration/metadata updates, chooser focus and stream replacement.
Broad regression: 907 passes and the two known Settings focus failures,
excluding the previously stalled telemetry file. Analyzer retains two baseline
infos; Windows debug build passes. Real Android/LG hardware profiling is pending.

WP-player-presentation separates adaptive layout/theme policy from playback.
Dependencies: WP-player-contract. Touches: player screen/presentation widgets,
new player layout policy/theme extension, AppTheme and related tests/docs.
Skills: flutter-build-responsive-layout, dart-add-unit-test,
dart-write-documentation, dart-run-static-analysis. Preserve existing geometry,
palette, capability gates, focus/Back, hide timers and track chooser lifetime.
Use available constraints for layout and inherited app input/accessibility
styling; no OS checks, backend-selection changes or Android TV detection work.
Keep presentation policy independent of controllers and native media services.

Implemented `PlayerLayout` for compact/regular overlay geometry and bounded
track-dialog sizing, and a customizable `PlayerTheme` extension for player
colors/scrims/fade motion. Shared app input sizing, typography and focus styling
remain inherited; native-plane transparency overrides themed video background.
Playback/controller/session code is unchanged. Architecture tests protect
policy/behavior separation. Resize tests retain the native surface, session and
focus across compact/portrait/TV-sized windows without another load.

Verification: 114 focused layout/theme/widget/input/controller/session tests
pass; Windows debug build passes. Analyzer retains the two baseline infos.
Broad regression: 897 passes and the two known Settings focus failures,
excluding the previously stalled telemetry file. Native Android/LG hardware
validation and Android TV profile detection remain separate.

WP-player-contract clarifies capabilities, surface lifetime and typed errors.
Dependencies: WP-player-widgets. Touches: playback contract/errors/session,
native adapters, PlayerController and related tests/docs. Skills:
dart-add-unit-test, dart-write-documentation, dart-run-static-analysis.
Keep backend selection and UI/input policy unchanged. Define capability flags
as backend support rather than current stream availability; reject unsupported
session commands before native calls. Let adapters own stable, resource-scoped
surfaces with reactive aspect ratio; remove controller first-widget caching.
Preserve safe typed media failures through the controller, including LG loads.
No import, database, new package or device-specific layout work.

Implemented fixed backend capability semantics and session-level unsupported
command gates, including track-interface validation and Play independent of
Pause. Adapters own stable native-resource surfaces; Android/LG aspect ratios
react without replacing the native child. Controller queries current surfaces
and preserves safe typed initialization errors, including LG classification.
Unsupported item selection stops previous output and reports the requested item.

Verification: final 127 focused contract/controller/native/UI tests pass;
Windows debug build passes; analyzer retains only the two baseline infos.
Broad regression: 881 passes and the two known Settings focus failures,
excluding the previously stalled telemetry file. Real Android/LG hardware
validation remains pending.

WP-player-widgets extracts focused player presentation without behavior changes.
Dependencies: WP-player-session. Touches: PlayerScreen, player controls/header,
seek bar, track dialog/error panel, their widget tests and architecture docs.
Skills: flutter-apply-architecture-best-practices, dart-add-unit-test,
dart-run-static-analysis. Keep focus nodes, timers, seek preview, chooser/session
guards and input/navigation policy in PlayerScreen. Preserve widget keys,
layout constraints, labels, capability gates and controller commands. No backend,
import, device-policy or state-management changes.

PlayerScreen is reduced from 815 to 380 lines; extracted stateless widgets are
60-243 lines each. Existing pointer/remote/Back, scrubbing, chooser/retry,
favourite, large-text layout and video-surface identity tests remain unchanged.
Isolated widget tests cover callback delegation, controlled seek preview,
technical/status labels, capability gating, diagnostics and remote selection.
Verification: 69 focused tests pass; Windows debug build passes; analyzer
retains only the two baseline infos. Broad regression: 840 passes and the two
known Settings focus failures, excluding the previously stalled telemetry file.

WP-player-session defines and verifies latest-request-wins playback ownership.
Dependencies: WP-player-overlay. Touches: playback contract/session boundary,
native and fake adapters, PlayerController, owned-resource teardown and their
tests. Skills: dart-add-unit-test, dart-write-documentation,
dart-run-static-analysis. Serialize ordinary native commands, interrupt pending
loads on replacement/Back, discard stale state/errors and await native disposal.
Preserve Live stop/manual restart, VOD pause/conditional resume, UI controls and
import isolation. No layout decomposition or new packages in this slice.

Implemented one shared latest-request-wins command boundary with interruptible
native initialization/restart and awaitable, idempotent disposal. Back and
background cancellation cannot later autoplay; obsolete loads/commands cannot
overwrite or stop their replacements. A cancelled queued load retains the
requested item for explicit restart, not the previous native item/surface.
Owned teardown awaits native cleanup, still releases other resources on failure,
and logs errors even when Flutter cannot await disposal.

Verification: 103 focused tests pass, including mocked MediaKit, Android and LG
native interfaces, controller lifecycle, ownership teardown and existing player
UI/remote controls. Windows debug build passes; analyzer retains only the two
existing infos. Broad regression: 824 passes, the two known Settings focus
failures and one timing-sensitive Series fetch-sharing failure; all 18 Series
repository tests pass in isolation. The previously reproduced stalled telemetry
test file remains excluded. Native hardware validation remains pending.

WP-player-overlay is the approved combined player slice: app-owned fullscreen
controls, stream diagnostics, embedded audio/subtitle selection, persisted
favourites and LG video_player_drm integration. Dependencies: WP-XM-medium.
Touches: playback contracts/adapters, platform profile/pubspec/webOS manifest,
PlayerController/PlayerScreen, selected-item identity/user-library composition,
related tests and docs. Skills: dart-add-unit-test, dart-run-static-analysis,
flutter-build-responsive-layout. Preserve Escape/media keys and local playback;
capability-gate unavailable features, never guess stream facts, no import work.

The pinned LG plugin logs complete stream URLs and native media events.
The supported `tool/build-webos.sh` wrapper now restores into an isolated
`.dart_tool/webos-pub-cache`, verifies the complete pinned plugin tree and
disables its native logging sink before building with the safe-build marker.
It does not modify a shared package cache. Direct builds without this verified
step refuse playback with a setup error. The conflicting legacy LG plugin
dependency was removed; Dart-side safe error/status reporting remains enabled.
Keep the pin and patch verification in sync when upgrading the LG dependency.

Player verification covers pointer reveal, remote OK/D-pad, Space/media keys,
Escape/system Back, chooser focus/selection/cancellation, one seek per scrub,
stable persisted favourites and nonfatal errors. Twenty position updates retain
one video view without rebuilding its widget. Compact/portrait/TV controls
fit at 2x text scale without overlapping the seek control or technical labels.
Windows debug build passes. The full suite still has the two known Settings
focus failures and the reproduced telemetry-endpoint stall; LG hardware and a
real supported-toolchain webOS package remain pending.

Final evidence: 63 focused Flutter tests pass; the pinned-source Node test and
Bash wrapper checks pass. `flutter analyze` reports only the two existing
unawaited-future infos. Final regression: 784 passes, two baseline Settings
focus failures, excluding only the reproduced stalled telemetry test file.

WP-DB-migration-tests validates real persisted upgrades from every historical
schema through the production adapter, including schema parity, preserved
settings/catalog/metadata, SQLite integrity and failed-upgrade rollback/retry.
Dependencies: WP-XM-medium. Touches: storage migration tests and this plan only.
Skills: dart-add-unit-test, dart-run-static-analysis. Use temporary databases;
never open a user's application database.

Run the persisted migration matrix explicitly with
`flutter test test\services\storage\database_migrations_test.dart`; it also runs
in the normal test suite. Historical fixtures use the real append-only migrations,
not schema downgrades/drop-table reconstruction. The matrix requires updating
when a new production migration is registered. Settings survive every upgrade;
v9+ catalog and v14/v15+ metadata are preserved. Intentional legacy-cache removal
and v7 search-index invalidation remain migration behavior, not data-loss failures.
SQLite integrity/foreign-key/FTS checks and fresh-schema parity complement the
focused trigger/index tests. These are desktop SQLite tests, not native device
certification or snapshots of every previously shipped application database.

WP-XM-medium combines the three approved medium metadata findings. Dependencies:
WP-XM-hardening. Touches: Series membership/cache repository and append-only
lookup-index migration, movie cache decoding/recovery, Xtream response buffering/
decoding, their regression tests and schema-upgrade expectations.
Skills: dart-add-unit-test, dart-run-static-analysis. Validate every local episode
once atomically, preserve Retry/local playback, bound response buffers and JSON
complexity, and measure import performance before completion.

WP-XM-hardening combines the two user-approved high-priority review fixes:
indexed/scoped Series-cache invalidation (append-only v16) and generation-safe
shared item activation. Dependencies: WP-XM-series and WP-3.1. Touches: migration
registration/schema upgrade tests, AppController/CatalogViewState, shell error
notification and focused regression/performance tests. Skills: dart-add-unit-test,
dart-run-static-analysis. Preserve Details/Player behavior and metadata matching;
measure populated-cache import overhead and verify Back/repeated OK/playlist
switch/error handling before marking done.

Series enrichment follow-up (2026-11-25): WP-XM-series is implemented.
This explicitly combined vertical slice implements XM-06 selected-show mapping
and XM-08a/b overview/inline browsing. Dependencies: completed movie metadata,
typed routes and paged query services. It preserves M3U playback/local episode
availability and leaves Live activation/external providers unchanged. Touches:
Xtream client/series decoder, series cache migration/repository, composition,
Series overview controller/view, catalog activation and related tests.
Skills: flutter-apply-architecture-best-practices, flutter-build-responsive-layout,
dart-add-unit-test, dart-run-static-analysis. Verify focused tests, architecture
rules, flutter analyze and flutter test; update completion evidence here.

| WP | Title | Batch | Depends on | Size | Status |
|----|-------|-------|-----------|------|--------|
| WP-vod-full-width | Remove the focused-item panel from Movies and Series | Design | WP-catalog-context | S | IMPLEMENTED: Movies and Series use the full width beside the groups sidebar. Live retains its context panel. Layout, focus on resize, and wide snapshots verified. |
| WP-home-catalog-posters | Match Home movie and series cards to catalog posters | Design | WP-poster-catalog, WP-home-recent-artwork | S | IMPLEMENTED: Home and Recent use the catalog poster presentation, width and height rules in horizontal rows. Live previews and list-mode behavior remain. Reviewed compact and wide Home snapshots; analysis clean and 1,396 tests pass (two skipped). |
| WP-catalog-artwork-entrance | Stagger catalog posters and logos on entry | Design | WP-poster-catalog, WP-artwork-baseline | S | IMPLEMENTED: Catalog grids and the Live guide start image requests in display order over 256 ms and fade ready artwork in over 100 ms. Titles and focus remain immediate; reduced motion skips both effects. Analysis clean; 1,396 tests pass (two skipped). Native visual validation pending. |
| WP-xtream-series-covers | Fill missing artwork on provisional M3U matches | Catalog | WP-import-xtream-series | S | IMPLEMENTED: Series refresh backfills missing covers from API summaries without fetching episodes, verifying membership, or overwriting cached artwork. Analysis clean; 1,393 tests pass (two skipped). Patched Release validation pending. |
| WP-xtream-series-collision | Recover contested M3U series during Xtream refresh | Catalog | WP-import-xtream-series, WP-xtream-failure-logs | S | IMPLEMENTED: A single Series transaction publishes distinct provider-keyed summaries, retires the contested cache entry, and leaves user data untouched. Other identity failures retain fallback; episodes still load on demand. Analysis clean; 1,392 tests pass (two skipped). Patched Release reproduction pending. |
| WP-xtream-failure-logs | Export descriptive Xtream section failures | Diagnostics | WP-import-xtream-series, WP-9.3a | S | DONE (2026-12-25): Aspire receives section, safe failure reason, and API action/HTTP status when available for API and M3U fallback failures. Series warnings distinguish ambiguous matches, entries sharing a local key, and key collisions within or across playlists. Shared-key collisions immediately log both provider IDs and sanitized titles locally without exporting them. Tests cover default logging, credential exclusion, fallback, and OTLP fields. Analysis clean; 1,391 tests pass (two skipped). |
| WP-xtream-url-sections | Route standard verified Xtream URLs to section import | Catalog | WP-import-xtream-series | S | IMPLEMENTED: Verified standard `get.php` URL sources use Live, Movies and Series imports with their requested Live output. Customized, unsupported and unverified URLs retain M3U. Routing, progress and compatibility are covered by tests. Analysis clean; 1,386 tests pass (two skipped). Provider and device validation pending. |
| WP-interval-autosave | Save playlist update interval immediately | Settings | WP-startup-interval | S | IMPLEMENTED: Existing playlist interval changes save independently of source edits, preserve refresh history and report failures. New playlists save their interval on creation. Keyboard, failure/retry, concurrent editor visits and persistence are covered by tests. Analysis clean; 1,383 tests pass (two skipped). Device validation pending. |
| WP-startup-interval | Refresh playlists on startup | Settings | WP-playlist-visibility | S | IMPLEMENTED (2026-12-23): Per-playlist Every startup mode refreshes the active playlist on startup and others on first selection, retaining cached data on failure. V22 preserves existing schedules; keyboard selection, restart, source changes and retries are tested. Analysis clean; 1,376 tests pass (two skipped). Device validation pending. |
| WP-startup-refresh-progress | Show startup refresh progress | UI | WP-bubo-startup-loader | S | IMPLEMENTED (2026-12-20; updated 2026-12-23): Startup shows refresh progress without verbose settings; Xtream section changes and import phases are reported immediately. Compact large-text startup and section transitions pass; analysis clean, 1,377 tests pass (two skipped). Device validation pending. |
| WP-playlist-visibility | Playlist refresh and group visibility | Settings | WP-3.1 | L | IMPLEMENTED: Playlist editing supports refresh intervals and Live/Movies/Series group visibility, with existing intervals preserved and new playlists defaulting to three days. Due playlists refresh before loading; hidden content is excluded from browsing, Search and Favourites. Visibility switches save immediately, independently of source edits, without a migration. Interval autosave is covered by WP-interval-autosave. Switches have eye icons and state labels, tested with keyboard and large text. Analyzer clean; full suite has 1150 passes and four known visual-baseline failures. Physical-device validation remains separate. |
| WP-desktop-xtream-epg | Desktop Live group programme timeline | Catalog | WP-desktop-navigation, WP-desktop-live-variants | M | IN PROGRESS: Desktop displays a scrollable time grid aligned with paged channels, delayed programme details and on-air channel activation, with enlarged inline video and bottom controls. Verified account-bound stream IDs use bounded per-stream EPG with short-EPG fallback and in-memory caching. Live seeking awaits stream-level seekability; full XMLTV ingestion is tracked in WP-import-xtream-guide. Programme hover descriptions wrap at a readable width. Analysis clean; 1,397 tests pass (two skipped). Provider validation remains outstanding. |
| WP-desktop-epg-persistent-cache | Persist and refresh desktop EPG | Catalog | WP-desktop-xtream-epg | M | DEFERRED: Consider persistent, bounded caching and background refresh; freshness and invalidation policy require validation. |
| WP-desktop-navigation | Top navigation and remembered groups | Navigation | WP-first-playlist-group, WP-live-channel-rows | M | IMPLEMENTED (2026-12-16): Pointer top navigation and group sidebars; filtered group restoration per playlist and section. The Favourites shortcut is marked with a heart icon. Desktop Live rows show playlist logos with a fallback. Analyzer and focused artwork, navigation and playback tests pass; the full suite has 1116 passes and four previously documented visual-baseline failures. Native-device validation remains separate. |
| WP-desktop-live-variants | Group desktop Live stream variants | Catalog | WP-desktop-navigation | S | IMPLEMENTED (2026-12-16): Desktop UI groups non-empty `tvg-id` variants over raw paged results, defaults to FHD > HD > SD, and offers a sorted stream menu. Blank IDs and touch/remote routes remain ungrouped; no schema migration or database collapsing. Focused query/UI and architecture tests pass; analysis is clean. Full suite: 1121 passed with the four known visual-baseline failures. Native-device validation remains separate. |
| WP-desktop-live-workspace | Add desktop Live viewing workspace | Player | WP-live-channel-rows, WP-live-activation | M | IMPLEMENTED (2026-12-11): Live catalog retains its route with a groups dropdown, narrow channels and inline video/details. Final 139 focused tests pass; full suite reached 1110 passes with the four documented visual baseline failures. Analyzer has no errors/warnings and 72 SDK deprecation infos. Windows ARM64 release builds. Fullscreen retains the video surface; route exit and background stop Live. Native provider playback, EPG and phone changes remain separate. Navigation and group placement superseded by WP-desktop-navigation. |
| WP-windows-arm64-build | Build Windows ARM64 and x64 | Tooling | None | M | VERIFIED (2026-12-07): Flutter 3.50.2 builds ARM64 and x64 releases on Windows ARM64, including a switch back to ARM64; wrapper selection and failure tests pass. Bundled executables and DLLs match their targets; ARM64 media DLLs load and libmpv initializes. Analysis reports 71 deprecation infos; full suite has 1100 passes and four existing visual failures. Representative native playback remains unverified. |
| WP-windows-debug-hot-reload | Fix Windows ARM64 debug and verify hot reload | Tooling | None | S | DONE (2026-12-20): Target-scoped ANGLE enum compatibility; ARM64 debug build and same-process UI hot reload/restoration verified, no runtime errors. Build-wrapper tests pass; analysis clean and all 1258 executed tests pass (two skipped). |
| WP-playlist-connection-feedback | Report connection failures and import new playlists | Reliability | None | M | DONE (2026-12-20): Actionable EPG/refresh warnings, cached-content fallback, bounded nonblocking account/HEAD check and immediate first import without duplicate saves. Analysis clean; all 1281 executed tests pass (two skipped). Windows debug build, hot reload and cold-start account/EPG requests verified. |
| WP-playlist-url-trimming | Trim user-entered URL whitespace | Reliability | WP-playlist-connection-feedback | XS | DONE (2026-12-20): Editor trims URL/server whitespace before verification/save; preserves URL contents and passwords. Regressions fail before the fix; 79 focused and all 1281 full-suite tests pass (two skipped), analysis clean, Windows hot reload verified. |
| WP-android-play-identity | Configure approved Android package identity | Tooling | None | XS | DONE (2026-12-20): com.smulsoft.buboiptv namespace/application ID and Kotlin activity aligned; ARM64 debug APK package/activity/version 1.0.0+1 verified. Compile/target SDK 36, min SDK 24; analysis clean and all 1281 executed tests pass (two skipped). Signing, installation and Play Console deferred. |
| WP-google-play-phone-artwork | Prepare phone-first Play listing artwork | Branding | WP-android-play-identity | S | IN PROGRESS (2026-12-20): Icon and feature graphic verified and user-approved; four genuine 1080x2124 phone drafts verified and accepted for private review. Drafts retained outside repository; phone rotation restoration verified. Public content replacement/clearance and release-build recapture remain pending; no Play Console changes. |
| WP-local-mock-playlist | Add locally served original demo content | Testing | None | S | DONE (2026-12-20): Expanded 84-entry import, exact series seasons/episodes, 39 images and all media/HLS HTTP responses verified; original portrait posters and cache-safe artwork URLs generated. Final demo refreshed/selected on the phone while preserving the real playlist; movie/series posters, season-two browsing and actual HLS/movie/S02E03 video verified. Movie progress advanced to 00:03/00:15; each playback stopped with Back. All 18 importer and 1282 full-suite tests pass (two skipped); analysis clean. Loopback server and USB forwarding retained for local testing; no Play Console changes. |
| WP-android-foreground-screen | Keep Android screen awake in foreground | Android | None | XS | DONE (2026-12-20): Native activity window flag implemented without new packages or permissions; ARM64 APK built/updated without deleting app data. Phone Home stayed awake for 130 seconds with unchanged user-activity time, beyond its 120-second timeout. Backgrounding released the OS screen-on request; foreground restoration reacquired it. Analysis clean and all 1282 full-suite tests pass (two skipped). |
| WP-windows-build-sdk | Select compatible Windows build SDK | Tooling | None | XS | VERIFIED (2026-12-07): Direct .\tool\build-windows.ps1 selects cached Flutter 3.41.9 on this ARM64 host and builds build/windows/x64/runner/Release/iptv_flutter.exe. Script diagnostics clean; global PATH unchanged. CMake policy warnings remain nonfatal. Dart analysis and full tests were not rerun for this wrapper-only change; prior playback validation limitations remain. |
| WP-playback-header-comparison | Compare working-player HTTP headers | Player | None | XS | IN PROGRESS (2026-12-07): Desktop/Android VLC-style User-Agent and no explicit Accept header match IPTV_PLAY; native-header regression passes. Flutter 3.50.2 full suite: 1100 pass, four visual golden failures; analysis reports 148 issues including vendored-controller errors. Cached 3.41.9 requires SDK-pinned lockfile updates and successfully builds the Windows x64 release via WP-windows-build-sdk. webOS custom headers remain unsupported. No app is connected for hot restart. Provider playback beyond 60 seconds and a causal trace are still required. |
| WP-live-manual-reconnect | Reopen interrupted Live on Play | Player | WP-raw-end-session | S | IN PROGRESS (2026-11-30): Explicit Play after a session-accepted Live raw end starts a fresh generation-safe load; normal pause/resume and VOD behavior are unchanged. Analyzer clean; 115 focused session, webOS, controller and widget tests pass (2 diagnostic tests skipped), and 7 desktop adapter tests pass separately; full-suite runner crashed in native Dart/Flutter test processes. Debug IPK deployed; LG retry and underlying interruption cause remain unverified. Raw end remains unclassified and does not trigger automatic retries or progress completion. |
| WP-webos-playback-stall-trace | Diagnose LG playback stalls | Player | WP-raw-end-session | S | IMPLEMENTED (2026-11-30): Opt-in debug player overlay displays a bounded credential-free playback trace including lifecycle, buffering, raw-end and play command events; debug IPK deployed to LG. Native screensaver cause is not directly exposed; on-device reproduction and event interpretation remain pending. |
| WP-import-xtream-guide | Import Xtream TV guides separately | Catalog | WP-import-xtream-series | M | IMPLEMENTED (2026-12-23): Automatic and manual XMLTV updates stage and atomically publish per-source guide data, preserve old data on failure, and report status in Settings and desktop Live. Source changes and shutdown block stale publication; cached schedules fall back to per-stream EPG. Follow-up (2026-12-25): Aspire warnings export the failure stage, exception type, safe reason and numeric diagnostics. Invalid programmes are skipped and logged at error severity with counts by reason; malformed or all-invalid feeds keep the published guide. Analysis clean; 1,397 tests pass (two skipped). Provider compatibility, responsiveness and target-device performance remain unverified. |
| WP-import-xtream-series | Publish series summaries and cache lazy episodes | Catalog | WP-import-xtream-live-movies | L | IMPLEMENTED (2026-12-23): Verified Xtream Codes loads coordinate independent Live, Movies and Series publication with section progress and cancellable, section-scoped M3U fallback. Lazy episodes use provisional membership validation and offline caching. Failed fallbacks retain last-good sections and report a warning; other playlist types retain M3U. Analyzer clean; 1,358 tests passed (two skipped). Provider/device performance remains pending; independent guide import is tracked above. |
| WP-import-xtream-live-movies | Publish Xtream Live and Movies sections | Catalog | WP-import-xtream-source | L | IMPLEMENTED (2026-12-23): Atomic per-section reconciliation, progress, identity/FTS preservation, cancellation and conflict handling. Automatic routing and fallback are recorded in WP-import-xtream-series. A Windows 20k synthetic M3U run measured 974 ms cold and 547 ms identical refresh; no Xtream speed, provider or device validation. |
| WP-import-xtream-source | Fetch validated Xtream catalog sections | Catalog | WP-import-conditional-refresh | M | DONE (2026-12-23): API fetches each section's categories then entries, validates whole responses and preserves failures without returning partial results. The 15k-entry synthetic test exceeds metadata JSON limits. Automatic routing and lazy episodes are recorded in WP-import-xtream-series; independent EPG import and provider/device validation remain pending. |
| WP-import-bounded-rows | Stage bounded parsed-row batches | Catalog | WP-import-conditional-refresh | L | BLOCKED (2026-12-23): User prioritized Xtream sections and deferred memory work. Prototype discarded after one Windows 100k synthetic run took 5.34 s cold versus 4.05 s baseline; process peak fell from 322 MB to 303 MB, including fixture memory. Not LG evidence. |
| WP-import-conditional-refresh | Skip unchanged validated refreshes | Catalog | WP-import-last-good-validation | M | DONE (2026-12-23): Scoped strong-ETag 304 skips body, parsing and reconciliation; unsafe validators, redirects, failures and source changes use full import or fail safely. V18 migration and upgrade matrix verified; 130 affected tests and all 1,308 full-suite tests passed (two skipped); analysis clean. Synthetic 20k loopback: 18 ms conditional versus 527 ms full refresh; device/provider validation pending. |
| WP-import-last-good-validation | Reject detectable incomplete imports | Catalog | WP-import-visible-progress | S | DONE (2026-12-23): Reject empty/malformed records and partial HTTP responses before publication; preserve the last-good catalog and rejected counts. Verified interrupted framing, gzip, valid removals and cached fallback; clean record-boundary truncation remains undetectable. 41 focused and 1,297 full-suite tests passed (two skipped); analysis clean. |
| WP-import-visible-progress | Show phase-specific import progress | Catalog | WP-import-benchmark-attribution | S | DONE (2026-12-23): First import, phone pairing and refresh show phase-specific progress without verbose diagnostics; finalization and queued indexing are distinguished. 104 focused and 1288 full-suite tests pass (two skipped); analysis clean. TV validation remains pending. |
| WP-import-benchmark-attribution | Import stage and search-ready measurement | Catalog | None | S | DONE (2026-12-23): Corrected timer probe and added import spans plus separate search-ready measurement. Synthetic 20k scenarios and output invariants pass; analysis clean, 1284 tests pass (two skipped). Real-device measurement remains separate. |
| WP-import-memory-first | In-memory diff and atomic bulk load | Catalog | None | M | IMPLEMENTED (2026-11-29): Cold/warm parsed rows are retained in memory; cold bulk load and warm diff/reconcile are atomic; direct-row worker protocol avoids key-selection round trips. Focused importer, worker, concurrency and telemetry tests pass; analyzer clean; webOS ARM release build passes. 500k Linux cold ~50 s, identical refresh 26.2 s, 5% churn 35.0 s; synthetic process peak ~1.06 GB. LG/Android memory, responsiveness and interruption acceptance remain pending. |
| WP-completion-device-trace | Prepare completion device validation | Design | WP-raw-end-session | M | BLOCKED (2026-11-28): Opt-in traces and test cases are prepared; the installed-IPK Dart log capture workflow still needs verification on a TV. Analyzer clean; all 1069 Flutter tests and native logging patch test pass. |
| WP-raw-end-session | Carry raw end notifications through session | Design | WP-standard-raw-completion, WP-webos-raw-completion | M | DONE (2026-11-28): Standard and webOS raw notifications are session-guarded; MediaKit reports unsupported. Analyzer clean; all 1067 Flutter tests pass. Natural completion remains unresolved. |
| WP-webos-raw-completion | Expose webOS raw completion events | Design | WP-standard-raw-completion | M | DONE (2026-11-28): Local controller facade preserves pinned native plugin and logging verification; focused tests, analyzer and all 1063 Flutter tests pass. Native device behavior remains unverified. |
| WP-standard-raw-completion | Expose standard raw completion events | Design | WP-completion-evidence | S | DONE (2026-11-27): Pinned standard controller exposes raw events; tests cover seek, unknown duration, replacement and disposal failure. Analyzer clean and all 1061 Flutter tests pass. No natural-completion inference or progress writes. |
| WP-completion-evidence | Characterize completion signals | Testing | WP-playback-library-identity | S | DONE (2026-11-27): Both controller flags can indicate completion after a seek or unknown-duration startup; focused tests, analyzer and all 1059 Flutter tests pass. No completion signal was implemented. |
| WP-agent-workflow | Improve agent navigation and validation | Tooling | None | M | DONE (2026-11-28): Added navigation index, testing guidance, playback skill and locked validation script. Script tests, analyzer, architecture checks and all 1092 Flutter tests pass. |
| WP-experimental-movie-continuity | Implement experimental movie continuity | Playback | WP-continuity-preparation | L | DONE experimentally: Default-off movie progress, Resume/Start Over and paged Continue Watching; focused tests and analyzer pass. Windows ARM64 synthetic-audio resume probe passes. Full suite: 1165 passed, four known visual-baseline failures. Natural-end attribution and representative device/stream validation remain open. |
| WP-movie-continuity-rollout | Enable movie continuity | Playback | WP-experimental-movie-continuity | S | DONE: Enabled on all platforms with the approved 30-second threshold; production catalog binding, remote navigation and focused playback tests pass. Flutter analysis is clean; full suite: 1166 pass and four previously observed visual-baseline failures. Android/webOS validation and natural-end attribution remain open. |
| WP-movie-progress-time-format | Align movie progress timestamps | Playback | WP-movie-continuity-rollout | XS | DONE: Details and Resume use the player time format; focused playback and widget tests pass and analysis is clean. Full suite: 1168 pass, four previously observed visual-baseline failures. |
| WP-desktop-native-resume | Fix MediaKit movie resume | Playback | WP-movie-continuity-rollout | M | DONE: Delayed-HTTP Windows ARM64 probe reproduces the early-seek failure and confirms the native-start fix at 1:33:54. Analysis is clean; full suite: 1176 pass, four previously observed visual-baseline failures. Provider video and other devices remain unverified. |
| WP-subtitle-preferences | Remember subtitle languages | Playback | None | M | DONE (2026-12-18): Autosaved automatic/preferred/last-used language policy for movies and series, late-track/session handling and keyboard/failure tests. Analysis clean; 130 focused tests pass; full suite: 1193 pass and the same four known visual-baseline failures. Native-device behavior remains unverified. |
| WP-home-personalization | Improve Home previews and Recent | Home | None | M | DONE (2026-12-18): Add-playlist prompt, first-variant Live previews with logos/EPG, hover/focus artwork cards and persisted Recent. Focused UI/history/persistence/architecture tests pass; reviewed compact/wide Home snapshots updated. Analysis clean; full suite: 1204 pass and four remaining visual-baseline failures (Live/Details). Device validation remains pending. |
| WP-home-recent-artwork | Extend Recent and load Home posters | Home | WP-home-personalization | M | IMPLEMENTED (2026-12-18): Paged and remembered Recent groups, three-per-type chronological Home history, series-overview aggregation, episode-start history and cancellable missing-poster resolution. Live logos moved left; reviewed Home snapshots updated. Architecture and focused tests pass; analysis clean. Full suite: 1209 pass, the same four pre-existing Live/Details visual-baseline failures remain; not marked DONE while that baseline is red. Native-device validation remains pending. |
| WP-recent-query-planning | Bound Recent-series query work | Catalog | None | S | IMPLEMENTED: History-first joins and the existing partial episode index reduce Recent-series from over 45 seconds to 3 ms on the 269,454-item catalog, verified read-only. Scaled sparse-history regression and 28 focused tests pass; analysis clean. Full suite: 1210 pass, the same four pre-existing Live/Details visual-baseline failures remain; not marked DONE while that baseline is red. Rebuilt native-app validation remains pending. |
| WP-bubo-branding | Brand Bubo and distinguish browsing surfaces | UI | None | M | DONE (2026-12-18): Bubo display names, supplied owl header, centered/responsive desktop menu, saved Midnight/Twilight/Graphite themes and separated browsing surfaces. Analysis clean; all 1222 tests pass with reviewed rebrand snapshots. Windows ARM64 release builds; debug ANGLE dependency error and native-device verification remain separate (see validation above). |
| WP-home-remembered-vod-groups | Follow remembered Movies and Series groups on Home | UI | WP-home-section-shortcuts | S | DONE (2026-12-20): Home uses remembered Movies/Series groups and built-in collections, refreshes on selection and rejects obsolete requests; shared named-group fallback matches browsing. Three focused regressions pass; analysis clean and all 1243 tests pass. |
| WP-bubo-startup-loader | Hide transient Home states during startup | UI | WP-bubo-branding | S | DONE (2026-12-20): Owl-only startup gate waits for initialization and initial Home queries; safe failure/retry and true first-run setup preserved. Four focused widget regressions pass; analysis clean, all 1240 tests pass and Android APK builds. Physical phone validation awaits connection. |
| WP-home-compact-three-cards | Fit three Home cards on compact touch layouts | UI | WP-bubo-branding | S | DONE (2026-12-19): Three across compact touch Recent, Live, Movies and Series; preserves wider/pointer/remote layouts and list preference. Focused geometry, large-text and interaction tests pass; analysis clean, all 1232 tests pass and Samsung in-place update verified. |
| WP-home-section-shortcuts | Add Home catalog and favourites links | UI | WP-home-compact-three-cards | S | DONE (2026-12-19): Titles share See all navigation; per-section Favourites reuses paged, remembered selection. Touch/pointer/remote and large-text tests pass, five Home snapshots reviewed; analysis clean, all 1236 tests pass and Android APK builds. Physical phone update awaits reconnection. |
| WP-bubo-compact-brand | Show the owl before the compact app title | UI | WP-bubo-branding | S | DONE (2026-12-18): Decorative owl precedes the compact brand title; narrow/large-text layouts and Settings/Back pass. Reviewed compact Home snapshot and actual phone header. Analysis clean; all 1225 tests pass. |
| WP-bubo-android-icon | Use the Bubo owl as the Android launcher icon | Build | WP-bubo-branding | S | DONE (2026-12-18): Five legacy densities and mask-safe adaptive owl packaged and installed in place. Verified compiled resource references and actual Android app icon; user data preserved. Shares clean analysis and all 1225 tests with the compact-header follow-up. |
| WP-bubo-ambient-background | Refine near-black Bubo backgrounds | UI | WP-bubo-branding | S | DONE (2026-12-18): Almost-black neutral canvas, darker layered panels and static accent/complementary gradients in browsing/header only. Luminance and contrast checks pass; 57 focused tests and all 1222 suite tests pass; analysis clean. Reviewed all 23 affected snapshots. Native rebuild/device review remains pending. |
| WP-bubo-build-outputs | Rename Bubo native executables | Build | WP-bubo-branding | S | DONE (2026-12-18): Windows/Linux/webOS outputs renamed without changing app IDs or data-path identities. Windows ARM64 release produces bubo_iptv.exe with verified filename/product/company metadata and migrates the existing CMake install-prefix cache. Wrapper checks pass; analysis clean; all 1222 Flutter tests pass. Linux/webOS native builds remain unverified here; supported devcontainer unavailable. |
| WP-bubo-windows-icon | Embed the Bubo Windows icon | Build | WP-bubo-build-outputs | S | DONE (2026-12-18): Existing Windows resource now contains the supplied owl at 16/24/32/48/64/128/256px. ARM64 release rebuilt; all seven embedded frames match the ICO and decode through native Windows APIs. Source and decoded pixels reviewed. Analysis clean; all 1222 Flutter tests pass. Other platform icons unchanged. |
| WP-bubo-release-branding | Finish release branding and license Bubo code | Tooling | WP-bubo-build-outputs, WP-windows-installer | S | IMPLEMENTED (2026-12-25): Confirmed Smulsoft publisher and copyright metadata on built x64 and ARM64 executables and installers. Linux GTK uses `com.smulsoft.buboiptv`; native Linux validation pending. Added Smulsoft MIT license for Bubo code and included it in Setup. User reported a successful clean Windows install of the earlier build. Bundled native dependency redistribution review is still open. |
| WP-windows-installer | Package per-user x64 and ARM64 installers | Tooling | WP-bubo-build-outputs, WP-windows-arm64-build | S | IMPLEMENTED (2026-12-25): First Windows package version is 0.0.1, with a shared stable AppId and no change to other platforms' versions. Both bundles passed silent install/uninstall, payload integrity, and launch on Windows ARM64 (x64 under emulation); ARM64 executable and DLL headers verified native. Installer builds store SQLite under Local AppData instead of depending on the shortcut's working directory; both initialized the current schema with working-directory database storage blocked. Interactive Setup reruns offer reinstall or uninstall; an isolated ARM64 smoke test verified confirmation, removal, data retention, and unchanged silent installs. Manual GitHub Actions release gates both installer builds on analysis and tests, verifies SHA-256 files, and publishes both packages together against the tested commit. Actionlint, local packaging, and simulated publication passed; hosted execution, clean-machine prerequisites, upgrades, and WinGet submission remain unverified. |
| WP-bubo-android-validation | Build and test Bubo on Android | Build | WP-bubo-branding | M | DONE (2026-12-18): Approved Gradle/AGP/Kotlin update and scoped secure-storage compile-SDK compatibility fix. Debug ARM64 APK built and installed in place; native Live playback, background stop, catalog/Recent, touch/Back and saved themes verified (see evidence above). Fixed competing plugin lifecycle observer with a failing-before regression; 77 focused tests and all 1223 suite tests pass; analysis clean. Remaining device scenarios and legacy import-label follow-up are explicit above. |
| WP-playback-reentrant-state | Protect playback state listeners | Playback | WP-continuity-preparation | S | DONE: Synchronous listeners can request replacement or stop without reentrant stream delivery; a superseded resume cannot seek the replacement. Windows ARM64 MediaKit probe, focused tests and analyzer passed. Full suite: 1154 passed, four known visual-baseline failures. Continuity remains incomplete. |
| WP-continuity-preparation | Prepare gated continuity and resume | Design | WP-progress-foundation | L | DONE (2026-11-28): Default-off experimental checkpoint lifecycle and unused resume command prepared; analyzer clean, all 1092 Flutter tests pass. MediaKit attribution and native validation remain unresolved. |
| WP-progress-foundation | Prepare inert progress checkpointing | Design | WP-playback-library-identity | M | DONE (2026-11-28): Inert sampled-playback policy, serialized sessions and atomic checkpoint store; analyzer clean and all 1079 Flutter tests pass. Player integration and natural completion remain blocked. |
| WP-session-progress | Session-safe progress and history | Design | WP-playback-library-identity | L | BLOCKED (2026-11-27): Playback contract does not distinguish natural completion from stop; webOS plugin completion state is also set by seeking to duration. Resolve reliable completion signaling before recording under D-11. |
| WP-playback-library-identity | Stable playback library identity | Design | WP-continuity-policy | M | DONE (2026-11-27): Scoped stable catalog lookup and player identity; analyzer clean, all 1055 tests pass. No progress writes. |
| WP-continuity-policy | Approve viewing continuity policy | Design | WP-presentation-checkpoint | S | DONE (2026-11-27): User approved continuity policy and scenarios; implementation remains in DE-11 through DE-18. |
| WP-presentation-checkpoint | Cross-device presentation checkpoint | Design | WP-adaptive-details, WP-adaptive-episodes, WP-catalog-context | M | DONE (2026-11-27): 1047 tests pass; analyzer clean. Native validation and remaining matrix checks are recorded in DE-09. |
| WP-catalog-context | Focus-following catalog context | Design | WP-poster-catalog, WP-artwork-baseline | M | DONE (2026-11-27): Responsive Live/movie/series context uses paged summaries; focus, resize, group reset, removal and activation checks pass. Analyzer clean; all 1038 tests pass. Physical-device checks deferred. |
| WP-adaptive-episodes | Adaptive episode presentation | Design | WP-artwork-baseline | M | DONE (2026-11-27): Inline and compatibility episode layouts adapt to available space; focused episodes remain visible through resize, remote navigation and 2x text checks pass. Analyzer clean; all 1032 tests pass. Hardware checks deferred. |
| WP-poster-catalog | Poster-oriented catalog tiles | Design | WP-artwork-baseline | M | DONE (2026-11-27): Movie and series poster grids preserve bounded portrait/landscape artwork proportions; responsive, 2x text, focus, activation and 1000-item paging checks pass. Four catalog snapshots reviewed; analyzer clean and all 1022 tests pass. Physical-device checks deferred. |
| WP-adaptive-details | Verify adaptive visual Details | Design | WP-artwork-baseline | S | DONE (2026-11-27): Short-height stacking and focused Play visibility verified with long content and 2x text; compact/wide portrait artwork snapshots reviewed. Analyzer clean; all 1001 tests pass. Physical-device checks deferred. |
| WP-series-shared-fetch-test | Stabilize series shared-fetch test | Testing | None | S | DONE (2026-11-27): Synchronize cancellation with actual attachment to the same shared fetch instead of a fixed delay. All 18 series tests pass; analyzer clean and full suite passes 995 tests. |
| WP-artwork-baseline | Complete bounded artwork checks | Design | WP-design-visual-baseline | S | DONE (2026-11-27): Artwork fixtures and goldens pass, analyzer clean, and final full suite passes 995 tests after the shared-fetch test synchronization fix. Physical-device checks remain deferred. |
| WP-analyzer-baseline | Restore analyzer baseline | Testing | None | S | DONE (2026-11-27): Dialog result awaited; generated webOS directory has a scoped `unawaited_futures` exception. Analyzer clean; 14 focus tests and all 989 suite tests pass. |
| WP-test-baseline-blockers | Resolve full-suite blockers | Testing | None | M | DONE (2026-11-27): Settings focus and telemetry scheduling regressions fixed; analyzer is clean with the generated webOS exception documented above, and all 989 suite tests pass. |
| WP-design-visual-baseline | Current responsive visual baseline | Design | None | S | DONE for software baseline (2026-11-27): Offline golden fixtures and 15 snapshots; analyzer clean with generated webOS exception, all 989 suite tests pass, and populated Windows desktop/portrait-like views partially reviewed. Follow-up (2026-12-25): This suite accepts at most five changed pixels per same-size screenshot after hosted Windows reported 3–5 pixel differences. Larger differences and dimension changes still fail with Flutter's diff output. User deferred physical-device checks; remaining route, phone/TV input and playback validation are not complete. |
| WP-live-channel-rows | Paged Live channel rows | Catalog | WP-first-playlist-group, WP-safe-automatic-catalog | M | DONE (2026-11-27): Live rows and bounded paging verified; resizing retains channel focus and scroll position. 50 focused tests and all 1006 suite tests pass; analyzer clean. Physical-device checks remain deferred. |
| WP-compact-group-strip | Responsive compact group row | Catalog | WP-first-playlist-group, WP-safe-automatic-catalog | S | IN PROGRESS (2026-11-26): Compact group row implemented; 50 focused tests passed. Broad run has 955 passes and two known Settings focus failures; full suite stalled in the known telemetry test. Analyzer retains two baseline infos. Awaiting a clean full-suite baseline. |
| WP-favourite-group | Favourite group in catalog browsing | Catalog | WP-safe-automatic-catalog | M | IN PROGRESS (2026-11-26): Implemented and 65 focused tests pass. Broad run has 952 passes and two known Settings focus failures; full suite stalls in the known telemetry test. Analyzer retains two baseline infos. Awaiting a clean full-suite baseline. |
| WP-safe-automatic-catalog | Adult labels in automatic catalog views | Catalog | WP-first-playlist-group | M | DONE (2026-11-26): Automatic views exclude best-effort adult labels; explicit group browsing and Search remain available. 46 focused tests pass; broad regression has 946 passes and two known Settings focus failures, excluding the known telemetry stall. Analyzer retains two baseline infos; 20k-item import benchmark passes (cold 5,107 ms, 5% churn refresh 3,243 ms). |
| WP-first-playlist-group | First playlist group on Home and browsing | Catalog | WP-live-activation, WP-3.1 | M | DONE (2026-11-26): First visible source-ordered group per kind on Home and catalog entry; compact keyboard/Back-accessible picker preserves All and other groups. 102 focused tests pass; broad regression has 938 passes and two known Settings focus failures, excluding the known telemetry stall. Analyzer retains two baseline infos; 20k-item import benchmark passes (cold 3,140 ms, 5% churn refresh 1,487 ms). |
| WP-live-activation | Direct Live channel activation | Navigation | WP-player-guardrails, WP-XM-series | S | DONE (2026-11-26): Catalog/Home/Search share type-aware activation; Live skips Details, movies/episodes unchanged. 173 focused tests pass; broad regression has 930 passes and the two existing Settings focus failures, excluding the known telemetry stall. Analyzer retains only two baseline infos. Native backends/import pipeline unchanged. |
| WP-player-guardrails | Architecture guardrails and documentation authority | Player | WP-player-updates | M | DONE (2026-11-26): Export-aware boundary checks, contract-only playback barrel and historical-doc labels; 120 focused tests and Windows build pass; baseline analyzer/test caveats above. |
| WP-player-updates | Narrow playback updates and metadata remapping | Player | WP-player-presentation | M | DONE (2026-11-25): Selected-value rebuilds and native metadata reuse; 130 focused tests and Windows build pass; baseline analyzer/test caveats above. |
| WP-player-presentation | Adaptive player layout/theme policy | Player | WP-player-contract | M | DONE (2026-11-25): Constraint-based geometry and inherited player theme; 114 focused tests and Windows build pass; baseline analyzer/test caveats above. |
| WP-player-contract | Capabilities, surface lifetime and typed errors | Player | WP-player-widgets | M | DONE (2026-11-25) - capability gates, resource-owned reactive surfaces and safe typed failures; 127 focused tests and Windows build pass; baseline analyzer/test caveats above |
| WP-player-widgets | Focused player presentation widgets | Player | WP-player-session | M | DONE (2026-11-25): Stateless controls/header, seek bar, track dialog and error panel; 69 focused tests and Windows debug build pass. |
| WP-player-session | Playback session and lifecycle guarantees | Player | WP-player-overlay | M | DONE (2026-11-25): Latest-wins ownership, cancellable loads/restarts, awaited cleanup; 103 focused tests and Windows debug build pass. Regression caveats documented above. |
| WP-player-overlay | Shared player controls, tracks and favourites | Player | WP-XM-medium | M | DONE (2026-11-25; desktop/unit/build-helper verified, LG package/hardware pending) |
| WP-DB-migration-tests | Persisted SQL migration regression matrix | Storage | WP-XM-medium | S | DONE (2026-11-25): 18 real persisted-upgrade/rollback tests cover v1-v17, seeded data, schema/ledger parity, SQLite/FTS/FK integrity and reopen/retry; 25 focused storage tests pass. Broad regression: 755 passes with two existing Settings/editor focus failures, excluding the known telemetry stall. Analyzer retains two baseline infos. |
| WP-XM-medium | Efficient membership, recoverable movie cache and bounded decoding | Metadata | WP-XM-hardening | M | DONE (2026-11-25): Atomic 100-row keyset membership with partial v17 index, scoped corrupt-cache recovery and typed/transferable response buffers with pre-allocation JSON budgets. 119 focused tests pass; final broad regression has 737 passes and the two existing Settings/editor focus failures, excluding only the reproduced telemetry stall. Analyzer retains two baseline infos. Isolated 20k-item cold/identical/churn/reorder benchmark passes (refreshes 1,147/1,416/1,266 ms). TV memory/provider validation remains pending. |
| WP-XM-hardening | Import-safe metadata invalidation and guarded activation | Metadata | WP-XM-series, WP-3.1 | S | DONE (2026-11-25): Indexed/scoped v16 invalidation and guarded/deduplicated activation; 88 focused tests pass, final broad regression has 714 passes with the two existing Settings/editor focus failures. Full run reproduced the existing telemetry-section stall; completed regression excludes only that file. Analyzer retains its two baseline infos. A 30k-episode/3k-cache SQLite probe improved 4,428 ms to 96 ms; the 20k-item cold/identical/churn/reorder import benchmark passes. |
| WP-0.1 | Add `AGENTS.md` with project rules | 0 Guardrails | – | S | DONE (2026-10-03): Added concise root rules; detailed references linked. |
| WP-0.2 | Tighten lints, clear analyzer baseline | 0 Guardrails | – | S | DONE (2026-10-03): Seven additional lints enabled; analyzer clean; webOS plugin pinned. |
| WP-0.3 | Architecture boundary test | 0 Guardrails | – | S | DONE (2026-10-03): Added platform/layer import checks with an exact exception allowlist; 122 tests pass. |
| WP-0.4 | Fix mojibake strings in settings | 0 Guardrails | – | XS | DONE (2026-10-03): Corrected five import-progress labels; no mojibake matches remain. |
| WP-1.1 | Android manifest: network + TV launcher | 1 Critical fixes | – | XS | DONE (2026-10-03): Added network/TV manifest declarations and banner; release APK builds. Android TV/HTTP device smoke test pending. |
| WP-1.2 | Stop playback when leaving the player | 1 Critical fixes | – | XS | DONE (2026-10-03): Stop playback on every player exit; guard late load completion; widget regression test passes. |
| WP-1.3 | Handle system Back / Escape at the shell | 1 Critical fixes | – | S | DONE (2026-10-03): PopScope and Escape/Back shortcuts return to Home; widget tests pass. Android TV/webOS hardware key validation pending. |
| WP-1.4 | Stop displaying/logging credential-bearing URLs | 1 Critical fixes | – | S | DONE (2026-10-03): Removed raw URL UI fields; centralized URL/error redaction and added unit/widget coverage. |
| WP-1.5 | Honest secret storage (rename + platform secure store) | 1 Critical fixes | D-3 | M | DONE (2026-10-03): Renamed the file store, added secure plugin storage and lazy migration; analyzer/tests pass. Android/Windows native builds and webOS hardware verification remain pending. |
| WP-1.5a | Windows-safe secret storage keys and absent-key cleanup | 1 Critical fixes | WP-1.5, WP-2.2 | S | DONE (2026-10-16): Windows profile maps physical keys to versioned SHA-256 names, retains old-key read fallback, and checks existence before deletion. Seven native-channel/migration regressions pass; actual Windows plugin retest remains pending. Other platforms and logical database keys are unchanged. |
| WP-1.6 | Real playback on Android | 1 Critical fixes | D-4 | S | BLOCKED (2026-10-03): Android now selects the video_player adapter and the factory regression test passes; Android debug build fails compiling generated package_info_plus/wakelock_plus registrant references, so stream playback is not yet verified. |
| WP-1.6a | Align playback HTTP headers | 1 Critical fixes | WP-2.3 | XS | DONE (2026-10-15): Android/webOS video_player now uses the existing desktop User-Agent and Accept headers through one shared constant. Native-boundary regression and all 276 tests pass; analyzer retains the existing webOS info. Android HTTP 407 resolution requires device retest; request-header differences are a hypothesis, not a confirmed provider diagnosis. |
| WP-2.1 | `lib/platform/`: platform identity + capabilities | 2 Platform boundary | WP-0.3 | S | DONE (2026-10-04): Added platform identity, injected capability environment, centralized build flags, and platform detection tests; analyzer and all 135 tests pass. |
| WP-2.2 | Composition root (`AppDependencies`) | 2 Platform boundary | WP-2.1 | M | DONE (2026-10-04): Added platform profiles and `AppDependencies`; removed storage singleton/default controller dependencies and moved startup/disposal to the composition root; all 135 tests pass. Analyzer has one unrelated `unawaited_futures` info in `webos/flutter/main.dart`. |
| WP-2.3 | Move playback backend selection into profiles | 2 Platform boundary | WP-2.2 | S | DONE (2026-10-04): Profiles now choose video_player, MediaKit, or fake playback and initialize MediaKit only for desktop; removed the platform-aware service factory and trivial desktop wrappers. All 140 tests pass; analyzer has one unrelated webOS info. Windows follow-up (2026-12-25): Prefer GPU rendering with MediaKit's native software fallback. Preserve the software-rendering build override and the Linux development defaults. |
| WP-2.4 | Move database factory selection into profiles | 2 Platform boundary | WP-2.2 | S | DONE (2026-10-04): `SqfliteDatabaseAdapter` now takes an injected `DatabaseFactory`; profiles initialize/provide FFI for Android/Windows/Linux/webOS and preserve Android's support-directory path. Removed platform checks/global assignment; all 141 tests pass. Analyzer has one unrelated webOS info. |
| WP-2.5 | Replace `isDesktop` layout check with width + input | 2 Platform boundary | WP-2.1 | S | DONE (2026-10-04): Sidebar uses available width >= 1050 on every platform; pointer, arrow-key/Enter filtering and narrow/wide resize coverage pass. Platform exception allowlist is empty; all 141 tests pass. Analyzer retains one unrelated webOS info. |
| WP-3.1 | Typed route stack + `Navigator.pages` | 3 Navigation & state | WP-1.3, D-1 | M | DONE (2026-10-05): Added sealed route types and a Home-rooted `NavigationController`; `Navigator.pages` retains prior screens, typed params replace navigation side fields, and Back/Escape plus scroll restoration tests pass. |
| WP-3.2 | Split `AppController` into feature controllers | 3 Navigation & state | WP-3.1, WP-2.2 | L | DONE (2026-10-05): Extracted playlist, preferences, initial player, and startup owners; explicit load intents replace flags, narrow subscriptions isolate rebuilds, and AppController is a thin catalog/navigation facade. All 163 tests pass; analyzer retains one unrelated webOS info. |
| WP-3.3 | Typed app preferences (no magic setting keys) | 3 Navigation & state | WP-3.2 | S | DONE (2026-10-07): Added typed preference storage and controller commands, including active playlist persistence; keys remain only in the wrapper and unchanged seed. All 182 tests pass; analyzer retains one unrelated webOS info. |
| WP-3.4 | Remove dead code + dedupe error handling in controllers | 3 Navigation & state | WP-3.2 | S | DONE (2026-10-07): Removed unused save/retry methods and unified playlist failures under one operation boundary; retained activeIssue after checking usages. All 193 tests pass; analyzer retains one unrelated webOS info. |
| WP-4.1 | Design tokens + 10-foot theme | 4 TV UX | – | S | DONE (2026-10-07): Extracted shared geometry and current dark theme; capability-based 16/18px body text, 48/56px command targets, input-aware focus and reduced motion. All 203 tests pass; analyzer retains one unrelated webOS info. Native TV readability checks pending. |
| WP-4.2 | Shared focusable `MediaTile` | 4 TV UX | WP-4.1 | M | DONE (2026-10-07): Replaced six Home/catalog tile variants with shared activation, input-aware focus, selected semantics, bounded artwork/fallback and reduced motion. All 211 tests pass; analyzer retains one unrelated webOS info. Native remote checks pending. |
| WP-4.3 | Root key map (Shortcuts/Actions, remote keys) | 4 TV UX | WP-2.1, WP-3.1 | M | DONE (2026-10-09): Added root common shortcuts, profile overrides, modal-first Back and player-scoped media actions; all 216 tests pass. LG hardware key capture remains pending. |
| WP-4.4 | Focus groups, initial focus, focus restoration | 4 TV UX | WP-4.2, WP-4.3, WP-4.7 | M | DONE (2026-10-09): Added traversal groups, initial focus, modal focus, route restoration, section-removal fallback, and resize restoration; full suite passes 223 tests. |
| WP-4.4a | Recover actionable focus on empty pages and foreground return | 4 TV UX | WP-4.4 | S | DONE (2026-10-16): Shared shell acquires a control when focus is absent or on a scope, without overriding active controls or modals; recovery waits for foreground. Empty Home, Settings, focus loss, D-pad, and resume regressions pass. LG hardware key delivery and overlay lifecycle validation remain pending. |
| WP-4.4b | Escape nested content traversal and adopt input contract | 4 TV UX | WP-4.4a | S | DONE (2026-10-16): Reproduced and removed the nested content Tab trap using parent-scope Tab/directional edges. Adopted updated cross-device accessibility guidelines; tests cover reverse Tab boundary, compact full-page reachability, rail/content D-pad round trip, and Windows/Linux keyboard-only Settings/editor text editing and modal restoration. Native hardware and assistive-technology validation remain pending; this does not certify every application journey. |
| WP-4.4c | Retain activated left-menu destination focus | 4 TV UX | WP-4.4b | S | DONE (2026-10-16): One-time rail focus handoff after route transition overrides destination autofocus only for menu activation. Movies Enter, empty Home pointer activation, and all six rail destinations have regressions; Right still enters content. Direct navigation and Back rules remain unchanged. LG hardware retest pending. |
| WP-4.5 | Adaptive fullscreen player screen | 4 TV UX | WP-3.2, WP-4.3, WP-7.1 | M | DONE (2026-10-09): Added fullscreen video and focusable auto-hiding controls, buffering/error/retry states, capability-gated commands, and local/system Back precedence; full suite passes 232 tests. TV hardware validation pending. |
| WP-4.6 | Cross-device accessibility and focus tests | 4 TV UX | WP-4.4, WP-4.5 | M | DONE (2026-10-09): Added feature-level viewport matrix and directional rail/bottom-nav traversal, activation, Back restoration, touch reachability, and existing semantics/target/artwork/motion/player coverage; 235 tests pass. Native checks pending. |
| WP-4.7 | Adaptive shell and browsing layouts | 4 TV UX | WP-4.1, WP-3.1, WP-2.1, D-10 | M | DONE (2026-10-09): Implemented approved compact bottom navigation, medium/expanded rails, short-height fallback, and responsive insets; resize tests preserve typed route and catalog page. |
| WP-5.1 | Feature folders + split large screen files | 5 UI structure | WP-3.2 | M | DONE (2026-10-09): Relocated screens/widgets, split Settings and catalog group sidebar, extracted pure playlist validation, and updated architecture paths; full suite passes 238 tests. |
| WP-5.1a | Responsive playlist refresh card | 5 UI structure | WP-5.1 | S | DONE (2026-10-15): Stack actions below full-width details/progress on narrow layouts, wrap name/status badges, and bound source text. Ten viewport/text-scale cases cover touch/keyboard controls; all 275 tests pass. Analyzer retains only the existing webOS info; Android device visual check pending. |
| WP-4.7a | Compact Home cards and selectable list browsing | 4 TV UX | WP-4.7, WP-5.2 | S | DONE (2026-10-15): Home strips fit at least two smaller cards; a saved card/list toggle precedes compact Search/Settings and appears in wide page headings. Home and all catalog levels support one item per row using existing activation and paging. Portrait/landscape/desktop, 2x text, persistence, and keyboard checks pass; all 286 tests pass. Analyzer retains the existing webOS info; native visual verification pending. |
| WP-4.7b | Catalog playlist-order and alphabetical sorting | 4 TV UX | WP-4.7a, WP-6.3 | S | DONE (2026-11-25): Icon-only original/alphabetical toggle on Live, Movies, and Series, with independent per-section/per-playlist preferences, stable paging, scroll reset, and keyboard/remote focus preservation. Live defaults to playlist order; Movies/Series retain alphabetical defaults. Series ordinals update on reorder-only refreshes; append-only v13 repairs existing caches and indexes source ordering without reimport. All 122 focused tests pass, including persisted v12 upgrade and migration telemetry. Broad regression run: 615 pass and two existing Settings/editor focus failures; the separately reproduced stalled telemetry-section suite was excluded from that completed run. Analyzer retains two existing infos. Native visual verification pending. See [sorting decision](decisions.md#catalog-sorting-2026-11-25). |
| WP-XM-movie | Selected-movie Xtream enrichment and adaptive Details | Metadata | WP-2.2, WP-3.1, XM-03 | M | DONE (2026-11-25): User-requested movie-only vertical slice combining movie-scoped XM-04 bindings, XM-05 repository/cache and XM-07 Details. Verified exact movie paths and echoed IDs; append-only v14 cache with TTL/LRU/revision cleanup; bounded async enrichment, immediate Play, adaptive artwork and remote retry/focus. All 172 focused tests pass; broad run 661 pass plus two existing Settings/editor focus failures, excluding the separately reproduced stalled telemetry-section suite. Analyzer retains two baseline infos. Native/provider validation and deterministic artwork snapshots pending. Series mappings, broader identity work, external providers and navigation changes remain separate. |
| WP-XM-series | Selected-show Xtream enrichment and inline overview | Metadata | WP-XM-movie, WP-3.1 | M | DONE (2026-11-25): Explicitly combined XM-06/XM-08a/b slice; typed overview, lazy paged card/list episodes, validated account/show membership, optional facts/backdrop and v15 cache with TTL/LRU/source cleanup. All 155 focused tests pass. Completed final regression: 698 pass plus the two existing Windows/Linux Settings/editor focus failures, excluding the separately reproduced stalled telemetry-section suite. Analyzer retains two baseline infos. Provider/hardware and deterministic artwork snapshots remain pending; external providers and direct Live activation unchanged. |
| WP-5.2 | Shared paged grid/list + state views | 5 UI structure | WP-5.1 | S | DONE (2026-10-09): Shared paging triggers, underfilled-viewport loading, retryable errors, and Search polling shutdown are covered; full suite passes 244 tests. Analyzer retains only the existing webOS info. |
| WP-5.3 | Shared formatters + `CatalogItemKind` presentation | 5 UI structure | – | XS | DONE (2026-10-09): Consolidated date/elapsed/byte/duration formatting and kind icon/label presentation; full suite passes 251 tests. Analyzer retains only the existing webOS info. |
| WP-6.1 | Port legacy-path tests to the v9 catalog | 6 Data layer | D-2 | L | DONE (2026-10-09): Ported cache policy, refresh failure/data retention, playlist isolation, query browsing, import sessions/recovery/cancellation, and concurrency coverage to v9. Legacy-internal tests are classified for WP-6.2; full suite passes 251 tests. |
| WP-6.2 | Delete the legacy (v1–v7) catalog code path | 6 Data layer | WP-6.1 | L | DONE (2026-10-09): Repository, coordinator, tests, and benchmark now use v9 only; append-only v11 drops legacy tables. Full suite passes 239 tests; 50k v9 cold benchmark completes in 6.47s. Analyzer retains only the existing webOS info. |
| WP-6.3 | Split `SqliteCatalogRepository` by responsibility | 6 Data layer | WP-6.2 | L | DONE (2026-10-10): Extracted sync, query, search-indexer and user-library services; `SqliteCatalogRepository` is a logic-free compatibility façade. Focused service tests added; full suite passes 251 tests. Analyzer retains only the existing webOS info. |
| WP-6.4 | Startup maintenance without downcasts | 6 Data layer | WP-6.3, WP-2.2 | S | DONE (2026-10-10): Injected `CatalogMaintenance` into `AppStartup`; SQLite façade implements the contract. Startup ordering is covered by tests. |
| WP-6.5 | One HTTP playlist client | 6 Data layer | WP-6.2 | S | DONE (2026-10-10): Removed the unused buffered/streaming client; centralized worker request settings and verified redacted failures. |
| WP-7.1 | `PlayerController` owns the playback session | 7 Playback | WP-3.2 | M | DONE (2026-10-09): Moved the controller to `lib/features/player/`, added adapter-state `ValueListenable` and guarded playback commands; unit and full-suite tests pass. |
| WP-7.2 | Typed playback errors, shared mapper | 7 Playback | WP-7.1 | S | DONE (2026-10-11): Added shared error classification to both adapters and typed playback state; player UI maps kinds to safe text. |
| WP-7.3 | Lifecycle: pause/release when hidden | 7 Playback | WP-7.1 | S | DONE (2026-10-11): VOD pauses in background and resumes only if previously playing; live playback stops. |
| WP-8.1 | Shared test support (`test/support/`) | 8 Testing | – | S | DONE (2026-10-11): Centralized catalog fixtures, app test harness, settings fake, controller lifecycle, and SQLite test setup. |
| WP-8.2 | High-value missing tests | 8 Testing | WP-8.1 | M | DONE (2026-10-11): Added page-retention/clear-race and stale browse-generation regressions; remaining priorities are covered by their owning packages. |
| WP-9.1 | Logging: injected logger, redaction, no `print` | 9 Observability | WP-2.2 | S | DONE (2026-10-11): Routed app/media output through injected AppLogger, redacted logged text, and warn on background index failures. |
| WP-9.2 | No raw exception text in the UI; no silent swallows | 9 Observability | WP-9.1 | S | DONE (2026-10-11): Catalog paging/group failures are typed, logged with redaction, and shown as friendly retryable UI messages. |
| WP-9.2a | Verbose playlist save/refresh diagnostics | 9 Observability | WP-9.2 | S | DONE (2026-10-16): User-approved verbose-only exception and stack display in the playlist editor and Settings refresh errors, with URL credential redaction, original worker stacks, focusable remote scrolling, retry cleanup, and source-lookup failure handling. Default friendly errors remain unchanged; LG hardware validation pending. |

Size guide: XS < 30 min of agent work, S = one focused change, M = several files, L = multi-step; split L packages into sub-commits that each keep tests green.

### Additional Catalog Fixes

| WP | Title | Depends on | Status |
|----|-------|------------|--------|
| WP-6.5a | Quote-aware EXTINF title parsing | WP-6.5, WP-6.1 | DONE (2026-11-25): Buffered/streaming imports share record parsing; title delimiter is the first comma outside double-quoted attributes, and attributes are parsed only from the header. All 35 focused parser/worker/SQLite/architecture tests pass, including both reported titles and cached-title repair on network refresh. Analyzer retains two baseline infos. Full suite reached 588 passes and the two known modal-focus failures, then stalled and was stopped. Install a fresh build and Refresh the affected playlist to repair cached titles; no database migration is needed. |

### Additional Observability Work

| WP | Title | Depends on | Status |
|----|-------|------------|--------|
| WP-9.3 | Configurable Aspire OTLP diagnostics for playlist/database troubleshooting | WP-9.1, WP-9.2a | IMPLEMENTED (2026-11-01), Windows export verified; LG hardware export observed, settings persistence and large-playlist overhead pending. Filesystem failures now report a safe summary and OS error code. Full suite has two independently reproducible baseline modal-focus failures. See [telemetry.md](telemetry.md) for scope, verification, configuration, and remaining gates. |
| WP-9.3a | Actionable playlist worker failure diagnostics | WP-9.1, WP-9.2a | DONE (2026-11-25): Preserved worker stacks across isolates; export underlying network exception types, safe summaries, request stage, HTTP status, OS/TLS details and filtered stacks without verbose mode. All 55 focused regressions pass; analyzer has only the two existing infos. Full suite reached 559 passes and the two documented modal-focus failures, then stalled and was stopped. LG Xtream root-cause diagnosis requires a reproduction with the new diagnostics. |
| WP-9.3b | Playlist-owned friendly errors | WP-9.2a, WP-9.3a | DONE (2026-11-25): Shared mapper uses structured HTTP status; 511 gets cautious network-sign-in guidance. Per-playlist errors and opt-in diagnostics render below card actions without modal/focus changes. Retry, saved source changes and deletion clear only the affected failure, including late-error invalidation. All 67 focused controller/widget/architecture regressions pass; analyzer retains two baseline infos. Full suite reached 576 passes and the two known modal-focus failures, then stalled and was stopped. LG panel/remote verification pending. |
| WP-setup-qr | One-time local QR playlist pairing | WP-2.2, WP-3.2 | IMPLEMENTED (2026-11-28): webOS Settings shows a QR for a five-minute local form; TV confirms before existing playlist save. One-use token, bounded input, no credential echo/logging, same-network warning, and focus tests added. Focused tests pass; phone-to-TV connectivity requires LG hardware validation. |
| WP-webos-remote-ux | LG remote-scale and non-modal navigation | WP-2.1, WP-3.1, WP-4.4 | IMPLEMENTED (2026-11-28): webOS applies a profile-owned 1.35 text/target scale; playlist setup, pairing and track selection use routes, group selection and delete confirmation expand inline, and root system Back cannot exit the app. Focused regressions pass; LG 4K readability, remote Back and pointer/remote focus switching remain pending on-device. |

---

## 2. Executive summary

> **Historical audit summary.** The defects below describe the original
> snapshot; completed work packages supersede them.

The app is a working IPTV client with a **genuinely strong data/import core** (isolate-based streaming import, durable import sessions, set-based SQL reconcile, external-content FTS, paged queries, generation-guarded pagination) and a **thin, under-structured UI/app layer** that was built as scaffolding and has not yet been shaped for a TV-first, multi-platform product.

The main problems, in order of impact:

1. **Platform correctness gaps.** Android has no real playback (falls back to `FakePlaybackAdapter`), the Android release manifest has no `INTERNET` permission, and system Back on Android/TV exits the app because nothing intercepts it.
2. **No TV interaction model.** There are zero `Focus`/`Shortcuts`/`Actions` usages in `lib/`. Focus visuals, remote keys, focus restoration and directional navigation are all left to Material defaults.
3. **Platform decisions are scattered.** Platform checks live in a screen (`catalog_screen.dart`), the storage adapter, the playback factory and `main.dart`, with webOS detected via a `dart-define`. There is no single place that answers "what platform am I and what can it do?".
4. **Two god objects.** `AppController` (navigation + playlists + settings + playback + error state) and `SqliteCatalogRepository` (~3,400 non-blank lines containing two complete catalog implementations: the legacy v1–v7 path and the production v9 path).
5. **Security/hygiene.** Playlist credentials are stored as plaintext JSON in a class named `FlutterSecurePlaylistSecretStore`; credential-bearing stream URLs are rendered in the Details and Player screens.

The fix is **not** a new framework. The current choices — `ChangeNotifier` + `InheritedNotifier`, constructor injection, interface-based repositories, a `PlaybackAdapter` contract — are appropriate and should stay. The plan adds:

- a `lib/platform/` boundary + a composition root, so platform differences are resolved **once** at startup and the rest of the code reads **capabilities**, never platform names;
- a typed route stack rendered through `Navigator.pages`, which fixes Back handling, focus restoration and scroll preservation together;
- feature controllers carved out of `AppController`;
- a small design system with a focusable tile, so TV focus behaviour is implemented once;
- removal of the dead legacy catalog path, then a responsibility split of the repository.

---

## 3. Current architecture

> **Historical audit dependency map, partially annotated.** "Current" refers to
> the audit snapshot, not today's source. The maintained map is in
> [architecture.md](architecture.md#2-layers-and-ownership).

### 3.1 Actual dependency flow

```mermaid
flowchart TD
  main[main.dart] --> profile[PlatformProfile<br/>identity + initialization]
  profile --> deps[AppDependencies<br/>storage + repositories + controller]
  deps --> app[IptvApp / AppShell<br/>Navigator.pages]
  app --> nav[NavigationController<br/>typed AppRoute stack]
  app --> scope[AppScope<br/>narrow controller accessors]
  scope --> screens[Screens<br/>home / catalog / search / details / player / settings]
  screens -->|catalog/navigation commands| ctrl[AppController<br/>thin command facade]
  screens --> player[PlayerController<br/>initial playback ownership]
  screens --> prefs[AppPreferencesController]
  screens --> lists[PlaylistsController]
  screens -->|ListenableBuilder| cvs[CatalogViewState<br/>PagedCollection&lt;T&gt;]
  screens -->|buildVideoView / states stream| pa[PlaybackAdapter]
  ctrl --> cvs
  lists --> repo
  lists --> settings[SettingsRepository]
  prefs --> settings
  lists --> cvs
  player --> pa
  deps --> startup[AppStartup<br/>storage then preferences then playlists]
  cvs --> qs[CatalogQueryService]
  deps --> repo[SqliteCatalogRepository<br/>implements CatalogRepository + CatalogQueryService]
  deps --> settings
  deps --> secrets[PlaylistSecretStore<br/>secure store + lazy file migration]
  repo -->|useCatalogImporterV9=true| importer[CatalogImporter v9<br/>+ CatalogImportWorker isolate]
  repo -->|legacy path, tests only| legacy[_loadInternal / staging reconcile / legacy FTS]
  repo --> db[(SQLite via sqflite_common_ffi)]
  importer --> db
  settings --> db
  settings --> secrets
  pa --> vp[VideoPlayerPlaybackAdapter<br/>Android + webOS]
  pa --> mk[DesktopMediaKitPlaybackAdapter<br/>Windows/Linux]
  pa --> fake[FakePlaybackAdapter<br/>web, unsupported/default]
```

### 3.2 Platform boundaries today

| Where | What decides | Mechanism |
|-------|--------------|-----------|
| [main.dart](../lib/main.dart) | Which profile is initialized and dependencies are built | `detectAppPlatform()` → `PlatformProfile` → `AppDependencies` |
| [platform_profile.dart](../lib/platform/platform_profile.dart) | Playback/database backends, initialization, and secret store | Exhaustive `AppPlatform` profile selection plus desktop build flags |
| [playback_adapter.dart](../lib/services/playback/playback_adapter.dart) | Playback contract and implementation exports | No platform-selection logic |
| [database_adapter.dart](../lib/services/storage/database_adapter.dart) | Open the database and run migrations | Uses the injected database factory and directory resolver |
| [catalog_screen.dart](../lib/screens/catalog_screen.dart) | Whether the group sidebar is shown | `LayoutBuilder` available width >= 1050 regardless of OS/input type |

Note: Flutter webOS reports a Linux-like `TargetPlatform`, so `defaultTargetPlatform` alone cannot identify webOS. That is why the `IPTV_WEBOS` define exists — this constraint is real and must be kept.

### 3.3 Healthy boundaries (keep them)

- **Screens never touch SQL, HTTP or M3U parsing.** All data access goes through `CatalogQueryService` / `SettingsRepository` / `CatalogRepository` interfaces.
- **The UI never holds the full catalog.** `CatalogViewState` + `PagedCollection<T>` hold one page window, with generation tokens that drop stale responses.
- **Import runs off the UI isolate** (`CatalogImportWorker`) with batching, back-pressure and cancellation, and records durable `import_sessions` for crash recovery.
- **Playback is behind a contract** (`PlaybackAdapter`, `PlaybackState`, `PlaybackCapabilities`) and screens already render controls from capabilities, not from platform names.
- **Errors have a user-safe taxonomy** (`AppIssue`, `AppIssueKind`, `AppIssueSource`).
- **Tests use hand-written fakes and in-memory implementations** (`InMemoryCatalogQueryService`, `FakePlaybackAdapter`, `InMemoryPlaylistSecretStore`) instead of mocks.

### 3.4 Leaking boundaries

| Leak | Evidence | Consequence |
|------|----------|-------------|
| ~~Platform checks in UI~~ | `_GroupSidebarLayout` uses `LayoutBuilder` constraints | Resolved by WP-2.5: wide layouts show the sidebar on every platform; group controls retain keyboard navigation. |
| ~~Global singleton behind default args~~ | `AppStorageBootstrap` and optional `AppController` repository/playback args | Resolved by WP-2.2: `AppDependencies` constructs and owns application services; tests inject dependencies. |
| Concrete-type downcast in app state | `if (repository is SqliteCatalogRepository) { recoverAbandonedImports(); resumeSearchIndexing(); }` | App state knows the storage implementation; startup maintenance is invisible to other repositories. |
| Settings keys as strings across layers | `'show_home_live_tv'` in `settings_screen.dart`, `app_controller.dart`, `database_adapter.dart` | A typo silently creates a new setting; no type safety. |
| ~~Screens pass raw exception text to users~~ | `PagedCollection` and browse groups now store typed failures; raw details go to the injected logger | Resolved by WP-9.2: page/search/group errors show friendly text with Retry and never render exception strings. |
| ~~Navigation is a mutable enum on the god controller~~ | Typed `AppRoute` stack in `NavigationController`, rendered by `Navigator.pages` | Resolved by WP-3.1: route parameters replace navigation side fields; Back pops actual page history and covered page state is retained. |

---

## 4. Findings

> **Historical findings.** Check section 1 for fixes and reverify against current
> source before treating an entry as an active issue. Hardware caveats remain
> verification gates, not evidence of an existing software defect.

Format: **ID — title** · Severity · Confidence · Category. Each finding is referenced by the work package that fixes it.

### Critical / High

**F-01 — Android plays nothing.** Critical · High · Platform/Media
- Location: `PlatformProfile.createPlaybackAdapter()` in [platform_profile.dart](../lib/platform/platform_profile.dart).
- Problem: Android now selects `VideoPlayerPlaybackAdapter`; Android build and device-stream validation remain blocked/pending.
- Why it matters: Android is a declared target; playback is the product.
- Recommendation: reuse the `video_player`-based adapter for Android. → **WP-1.6** (selection moved into profiles by WP-2.3)
- Effort: S · Risk: Low.

**F-02 — Android release build has no network permission and no TV launcher.** Critical · High · Platform
- Location: [android/app/src/main/AndroidManifest.xml](../android/app/src/main/AndroidManifest.xml).
- Problem: no `android.permission.INTERNET` (debug/profile manifests add it, release does not); no `LEANBACK_LAUNCHER` category; `android.hardware.touchscreen` not marked optional; no cleartext policy although IPTV streams are frequently `http://`.
- Why it matters: release APKs cannot fetch playlists; the app will not appear on Android TV home screens and may be filtered from TV stores.
- Recommendation: → **WP-1.1**. Effort: XS · Risk: Low.

**F-03 — System Back exits the app; leaving the player keeps playing.** High · High · TV UX/Media
- Location: [app.dart](../lib/app.dart) (`AppShell` and `Navigator.pages`), route-change handling in [app_controller.dart](../lib/state/app_controller.dart).
- Problem: the original single-route and continued-playback defects are addressed by WP-1.2, WP-1.3, and WP-3.1. System Back/Escape and player-stop behavior have widget coverage; Android TV/webOS hardware Back still needs device validation.
- Recommendation: retain hardware validation as a release check; player-session ownership remains **WP-7.1**.
- Effort: XS–S · Risk: Low.

**F-04 — No remote-control interaction model.** High · High · TV UX
- Location: all of `lib/screens/`, `lib/widgets/`.
- Evidence: `grep Focus|Shortcuts|Actions|LogicalKeyboardKey` in `lib/` → 0 hits (only one `autofocus: true` on the search field).
- Problem: tiles are `Card(InkWell)` with Material's default faint focus overlay; no initial focus on any screen; no focus restoration after Back; no mapping for remote Back/media keys; no `FocusTraversalGroup` separating top nav, group sidebar and grid; the Settings entry is an `IconButton` with only a tooltip.
- Why it matters: webOS and Android TV are remote-only. The architecture doc ([architecture.md §9](architecture.md)) already requires a single focus strategy built on `FocusTraversalGroup`/`Shortcuts`/`Actions`; it was never implemented.
- Recommendation: **WP-4.1 → WP-4.6**. Effort: M–L · Risk: Medium (touches every screen).

**F-05 — Playlist credentials stored in plaintext under a misleading name.** High · High · Security
- Location: `FlutterSecurePlaylistSecretStore` in [secure_storage_service.dart](../lib/services/storage/secure_storage_service.dart).
- Problem: writes `{"value": "<url with credentials>"}` as JSON files in the app-support directory. The name implies `flutter_secure_storage`; no such dependency exists in `pubspec.yaml`. [architecture.md §7](architecture.md) requires secure storage for credential-bearing URLs.
- Recommendation: rename honestly now; introduce real per-platform secure storage behind the existing `PlaylistSecretStore` interface. → **WP-1.5** (needs decision **D-3**).
- Effort: M · Risk: Medium (data migration of existing secrets).

**F-06 — Credential-bearing URLs rendered and logged.** High · Medium · Security
- Location: `SelectableText(item.streamUrl)` in [details_screen.dart](../lib/screens/details_screen.dart) and [player_screen.dart](../lib/screens/player_screen.dart); `AppIssue.details: error.toString()` and `_logger.error(error: ...)` in `AppController.loadPlaylist`; `HttpException(..., uri: Uri.parse(url))` in `HttpPlaylistSource`.
- Problem: Xtream stream URLs embed `username/password` in the path. They are shown on screen (TV screens get photographed/shared) and exception strings that include the URI flow into `AppIssue.details` and logs.
- Confidence is Medium only for the log path (depends on which exception surfaces from the v9 worker); the on-screen rendering is certain.
- Recommendation: → **WP-1.4**, **WP-9.1**.

**F-07 — `SqliteCatalogRepository` contains two catalog implementations.** High · High · Maintainability/Data
- Location: [sqlite_catalog_repository.dart](../lib/services/catalog/sqlite_catalog_repository.dart) (~3,400 non-blank lines).
- Problem: production uses `useCatalogImporterV9: true` ([storage_bootstrap.dart](../lib/services/storage/storage_bootstrap.dart)), but the class still carries the full legacy path: `_loadInternal`, three-tier reconcile (`_reconcileViaStagingSql` → `_reconcilePlaylistContent` → per-item savepoints), legacy staging, legacy FTS queue/worker, `_ImportSessionRecorder`, plus the coordinator's legacy `parse`/`parseStream` isolates. Every read query first runs `_hasV9Catalog(...)` and then branches into v9 or legacy SQL.
- Why it matters: an agent modifying "the catalog" has two plausible code paths and cannot tell which is live; every read pays an extra query; most of `storage_pipeline_test.dart`, `search_index_queue_test.dart`, `catalog_import_concurrency_test.dart` protect the dead path.
- Recommendation: port behaviour-protecting tests to v9, delete the legacy path, then split the remainder by responsibility. → **WP-6.1 → WP-6.3** (needs decision **D-2**).
- Effort: L · Risk: Medium (well covered by tests once ported).

**F-08 — Application state was concentrated in `AppController`.** High · High · Architecture/State
- Location: [app_controller.dart](../lib/state/app_controller.dart) (original audit: ~770 non-blank lines).
- Original responsibilities included navigation, playlist CRUD/import/refresh/progress, preferences, playback orchestration, startup sequencing, and catalog binding.
- Resolved in WP-3.1/WP-3.2: navigation is owned by `NavigationController`; playlist state and operations by `PlaylistsController`; preferences by `AppPreferencesController`; initial playback orchestration by `PlayerController`; startup sequencing by `AppStartup`. `AppController` is a thin catalog/navigation command facade, scheduled for later removal.
- Screens subscribe to the narrow controller state they render; playlist progress no longer notifies Home/Catalog through one application-wide notifier.
- The richer playback state bridge and session command API remain **WP-7.1**.
- Effort: L · Risk: Medium.

**F-09 — Platform knowledge is scattered.** High · High · Platform/Architecture
- See [§3.2](#32-platform-boundaries-today). There is no type that represents "this device", so every new platform difference adds another `if`.
- Recommendation: **WP-2.1 → WP-2.5** and the boundary test in **WP-0.3**.

### Medium

**F-10 — Duplicated tile UI with no focus treatment.** Medium · High · UI/TV UX
- Six near-identical `Card → InkWell → Padding → Column(icon/title/subtitle)` tiles: `_ContentGrid`, `_SeriesGrid`, `_SeasonGrid`, `_EpisodeGrid` ([catalog_screen.dart](../lib/screens/catalog_screen.dart)), `_ContentCard`, `_SeriesStrip` ([home_screen.dart](../lib/screens/home_screen.dart)). Grid delegates are re-declared with slightly different sizes (300×180, 300×150, 320×170). → **WP-4.2**, **WP-5.2**.

**F-11 — Large screen files mix unrelated responsibilities.** Medium · High · Maintainability
- `settings_screen.dart` (~620 lines): settings toggles, playlist list, playlist card, live import-progress widget with its own timer, add/edit form dialog with validation, delete confirmation, date/byte/elapsed formatting. These are separable and independently testable. → **WP-5.1**.
- `catalog_screen.dart` (~490 lines): five screen variants + paging + group sidebar. The paging/sidebar pieces are reusable; the variants are cohesive enough to stay together after tiles move out.

**F-12 — Player screen is a diagnostics page.** Medium · High · TV UX/Media
- Renders the stream URL, ISO timestamps, "Startup latency", "Volume 25%/100%" buttons, inside a `Scaffold(AppBar)` with a 720 px max width. No fullscreen video, no overlay controls, no remote media keys. `_statusLabel(state.status.name)` switches on strings instead of the enum. → **WP-4.5**, **WP-7.1**.

**F-13 — Settings keys and preferences are untyped.** Medium · High · Maintainability
- `'show_home_live_tv'`, `'show_home_movies'`, `'show_home_series'`, `'verbose_refresh_info'`, `'active_playlist_id'` are string literals spread across screen, controller and DB seed; booleans parsed by a hand-written `_parseBoolOrDefault`. → **WP-3.3**.

**F-14 — Dead and duplicated code in the controller.** Medium · High · Maintainability
- Resolved by **WP-3.4**: Find Usages confirmed the unused `savePlaylist()` / `retryActiveIssue()` chain, which was removed. `openCatalog()` / `goHome()` were already absent after the controller split; `activeIssue` is retained because regression tests consume its typed error state.
- `savePlaylistUrl`, `saveXtreamPlaylist`, and `loadPlaylist` now share one `_runPlaylistOperation` failure boundary for issue conversion, redacted logging, and error-state updates. Worker error classification and refresh cleanup remain covered by tests.

**F-15 — Raw exception text in UI; silent swallows.** Medium · High · Error handling
- `PagedCollection._fetch` stores `'$error'`; `_loadBrowseGroups` stores `'$error'`; both are rendered.
- `AppController._openPlayerFor` has `catch (_) { notifyListeners(); }` with no log.
- `.catchError((Object _, StackTrace __) {})` / `=> 0` in repository background workers (intentional per repo notes, but nothing is logged).
- `print()` in `SqfliteDatabaseAdapter.initialize` (analyzer `avoid_print`).
→ **WP-9.1**, **WP-9.2**.

**F-16 — Mojibake in user-visible strings.** Medium · High · UI
- `settings_screen.dart` import-progress labels contain `â€¦` (UTF-8 `…` decoded as Windows-1252). → **WP-0.4**.

**F-17 — Search screen polls the database every second.** Medium · Medium · Performance
- `SearchScreen` starts `Timer.periodic(1s)` calling `refreshSearchIndexStatus()` for as long as the screen is visible, even when indexing has finished. Cheap per call, but unnecessary work on TV hardware. Stop polling when `pendingItems == 0` or push status from the indexer. → **WP-5.2** (or WP-6.3 when the indexer is split).

### Low

**F-18 — `loadMore` scheduled from `itemBuilder`.** Low · High · Flutter
- `_PagedGrid` and the search list register a post-frame callback for every item built in the last 30 slots. `loadMore()` is idempotent, so this is wasteful rather than wrong. Replace with one scroll-position/notification-driven trigger in the shared paged view. → **WP-5.2**.

**~~F-19 — Trivial subclasses / aliases.~~** Low · High · Maintainability · Resolved by WP-1.6 and WP-2.3
- Removed `WebOsPlaybackAdapterStub` during WP-1.6 and the empty Windows/Linux wrappers during WP-2.3; platform profiles construct shared adapters directly.

### Explicitly *not* findings

- `ChangeNotifier` + `InheritedNotifier` is an appropriate state approach for this app. **Do not** migrate to Riverpod/Bloc/Provider.
- The architecture skill suggests `freezed` and `get_it`. **Do not** add them: hand-written immutable classes are already used consistently, and constructor injection + one composition root is sufficient.
- `PlaybackAdapter.buildVideoView()` returning a `Widget` from a service is a pragmatic boundary for platform video surfaces. Keep it.
- `CatalogImporter` and `CatalogImporterWarm` (split via a private extension) are large because the domain is large; they are cohesive. Do not split further without a concrete reason.
- `storage_migrations.dart` is large by nature; migrations are append-only and must not be refactored.

---

## 5. Architecture rules (the contract)

These rules are what WP-0.1 writes into `AGENTS.md` and what WP-0.3 enforces with a test. Every later WP must leave them satisfied.

### 5.1 Layers and allowed imports

```text
lib/
  main.dart                  thin: detect platform → build dependencies → runApp
  app/                       MaterialApp, root shortcuts, navigation, composition root
  platform/                  THE ONLY place that knows which OS/build it is
  features/<feature>/        screens + feature widgets + feature controllers
  ui/                        design tokens, theme, shared widgets, formatters
  state/                     cross-feature state (CatalogViewState, PagedCollection)
  services/                  data layer: repositories, query services, import, storage, playback contracts
  models/                    plain immutable domain models
```

| Layer | May import | Must not import |
|-------|-----------|-----------------|
| `features/`, `ui/` | `ui/`, `state/`, `models/`, service **interfaces**, `app/navigation` | `sqflite*`, `sqlite3`, `dart:io`, `media_kit*`, `video_player*`, `platform/` implementations, any `Sqlite*` class |
| `state/` | `models/`, service interfaces | `package:flutter/material.dart`, `features/`, `platform/` |
| `services/` | `models/`, other services | `features/`, `ui/`, `state/`, `package:flutter/material.dart` |
| `platform/` | anything it adapts | `features/`, `ui/` |
| `app/` | everything (composition root) | – |

The executable rules inspect direct imports/exports/parts and follow local
export/part chains, resolving relative and self-package URIs and checking every
conditional branch. Barrels must not hide native media, SQL, HTTP or storage
packages/implementations from shared UI. `lib/app.dart` is UI, not the service
composition root; `lib/app/app_dependencies.dart` and platform profiles compose
implementations. UI may use only the injected `AppEnvironment` and
`PlatformCapabilities` surfaces from `lib/platform/`.

`playback_adapter.dart` is a compatibility export of contracts/errors only.
Native/fake adapters are imported explicitly by profiles or tests. Player
layout/theme policy must not import playback behavior (even via an export
chain), and the controller/session must not import presentation policy.
These are source-level guards with tested comment/string/conditional/cycle
handling, not whole-program type resolution: private imports of otherwise
allowed interfaces are not traversed. Review interface signatures separately
for leaked implementation types. Keep the platform exception allowlist exact
and empty unless a separately reviewed exception is necessary.

### 5.2 Platform rule (the "no `if (platform == Windows)`" rule)

Only files under `lib/platform/` may reference `defaultTargetPlatform`, `TargetPlatform`, `Platform.` (from `dart:io`), `kIsWeb`, or `bool/String.fromEnvironment` for platform/backend selection.

Everything else receives what it needs through one of three channels, which must never be conflated:

| Question | Answer comes from | Example |
|----------|------------------|---------|
| *Which implementation do I construct?* | `PlatformProfile` factories, called once in the composition root | playback backend, database factory, secret store, key map |
| *What can this device/input do?* | `PlatformCapabilities` (injected, read via `AppEnvironment.of(context)`) and `FocusManager.instance.highlightMode` | show focus rings, has hardware Back, supports pointer hover |
| *How much room do I have?* | `LayoutBuilder` constraints / `MediaQuery.sizeOf(context)` | sidebar vs no sidebar, grid columns |

Never infer form factor from OS ("Android == phone", "Windows == desktop"). Android covers phones and TVs; Windows can be a small window.
Media operations (seek, pause, tracks, DRM and native-plane rendering) come
from `PlaybackCapabilities`, not input capabilities or layout size.

### 5.3 State and navigation

- One typed route stack (`sealed class AppRoute`) is the single source of truth for "where am I". Back = pop.
- Controllers are `ChangeNotifier`s, constructed with their dependencies, provided by `InheritedNotifier`s. Widgets depend on the **narrowest** notifier they need.
- Controllers expose state + command methods; they never import `material.dart` and never build widgets.
- Ephemeral UI state (text controllers, debounce timers, hover/focus) stays in `State` objects.

### 5.4 Errors, logging, secrets

- User-facing errors are `AppIssue`s (or typed error enums) mapped to text in the UI. Never render `'$error'`.
- Every `catch` either rethrows, converts to a typed error, or logs through `AppLogger`. No empty catches.
- Never render, log or put into `AppIssue.details` a URL that may contain credentials; use the shared redaction helper.

### 5.5 Testing

- Business logic must be testable without widgets: controllers and services take interfaces in their constructors.
- Use hand-written fakes from `test/support/`. Do not add `mockito` unless a fake would be unreasonable (see `.agents/skills/dart-generate-test-mocks`).
- Every bug fix gets a regression test; every TV-navigation change gets a key-event widget test.

---

## 6. Platform strategy in detail

This section is the design reference for Batch 2. It is intentionally small.

### 6.1 Platform identity (resolved once)

```dart
// lib/platform/app_platform.dart — the only file that inspects the runtime.
enum AppPlatform { android, windows, linux, webos, other }

const bool _isWebOsBuild = bool.fromEnvironment('IPTV_WEBOS');

AppPlatform detectAppPlatform() {
  if (_isWebOsBuild) return AppPlatform.webos; // webOS reports a Linux-like TargetPlatform.
  if (kIsWeb) return AppPlatform.other;
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => AppPlatform.android,
    TargetPlatform.windows => AppPlatform.windows,
    TargetPlatform.linux => AppPlatform.linux,
    _ => AppPlatform.other,
  };
}
```

### 6.2 Capabilities (what the rest of the app reads)

```dart
// lib/platform/platform_capabilities.dart
enum PrimaryInput { remote, pointer, touch }

@immutable
class PlatformCapabilities {
  const PlatformCapabilities({
    required this.primaryInput,
    required this.hasHardwareBack,
    required this.supportsHover,
  });

  final PrimaryInput primaryInput;
  final bool hasHardwareBack;
  final bool supportsHover;

  bool get isRemoteFirst => primaryInput == PrimaryInput.remote;
}
```

- Keep the class small. Add a field only when a feature needs it, and document which feature.
- Playback capabilities stay on `PlaybackAdapter.capabilities` (they belong to the backend, not the device).
- Focus *visuals* should follow `FocusManager.instance.highlightMode` (Flutter switches between `traditional` and `touch` from the last input event). That works for hybrid devices (Android TV with a touch remote, Windows with keyboard + mouse) without any platform logic.
- Android phone vs Android TV: start with `primaryInput: touch` for Android and rely on `highlightMode` to show focus when a D-pad is used. Only add TV detection (e.g. `android.software.leanback` system feature) if a concrete feature requires it — see **D-5**.

### 6.3 Platform profile (what the composition root calls)

```dart
// lib/platform/platform_profile.dart
abstract interface class PlatformProfile {
  AppPlatform get platform;
  PlatformCapabilities get capabilities;
  Future<void> initialize();                 // e.g. MediaKit.ensureInitialized()
  PlaybackAdapter createPlaybackAdapter();
  DatabaseFactory createDatabaseFactory();
  PlaylistSecretStore createSecretStore();
  Map<ShortcutActivator, Intent> get extraShortcuts; // e.g. webOS remote Back key
}

PlatformProfile platformProfileFor(AppPlatform platform) => switch (platform) {
  AppPlatform.webos => WebOsProfile(),
  AppPlatform.android => AndroidProfile(),
  AppPlatform.windows => DesktopProfile.windows(),
  AppPlatform.linux => DesktopProfile.linux(),
  AppPlatform.other => FakeProfile(),
};
```

- A single exhaustive `switch` on a sealed/enum type is the **one** sanctioned platform branch in the codebase. Adding a platform = add an enum value + a profile; the compiler lists every place to update.
- Dev-only knobs (`IPTV_DESKTOP_BACKEND`, `IPTV_DISABLE_VIDEO_OUTPUT`, `IPTV_DISABLE_HW_ACCEL`, `PLAYBACK_SPIKE_AUTORUN`) are read inside the profiles, not in screens or `app.dart`.

### 6.4 Composition root

```dart
// lib/main.dart
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final profile = platformProfileFor(detectAppPlatform());
  await profile.initialize();
  final deps = AppDependencies.create(profile, logger: const DebugAppLogger());
  GlobalErrorHandler(deps.logger)..install();
  runApp(IptvApp(dependencies: deps));
}
```

`AppDependencies` owns construction and disposal of the database adapter, repositories, playback adapter and controllers. It replaces `AppStorageBootstrap.instance` and the default-argument fallbacks in `AppController`. Tests build an `AppDependencies.forTesting(...)` with fakes.

### 6.5 Dependency/platform compatibility watch-list

| Dependency | Android | Windows | webOS | Note |
|-----------|---------|---------|-------|------|
| `media_kit`, `media_kit_video`, `media_kit_libs_video` | supported | supported | **not used** | Imported unconditionally by `main.dart` today; after WP-2.3 only the desktop profile imports it. |
| `video_player` + `video_player_webos` (git) | supported (ExoPlayer) | not supported | supported | webOS plugin pinned to commit `3a742bb86b04e261044f0864f9b1f71acf0bbad3`. |
| SQLite | FFI | FFI | `sqflite_webos` (**verify**) | FFI is retained on Android/Windows/Linux. webOS selects the standard sqflite method-channel factory and pins `sqflite_webos` to `3a742bb86b04e261044f0864f9b1f71acf0bbad3`. A startup preflight probes the SQLite version and FTS5 support; verify packaging, FTS5 and import throughput on hardware. |
| `path_provider` | supported | supported | via `path_provider_webos` | Verify the webOS implementation is registered. |
| Secure storage | `flutter_secure_storage` | `flutter_secure_storage` | `flutter_secure_storage` + pinned LG implementation | D-3 selected; webOS requires `securitykey.operation` and hardware verification. |

Do not assume a package works on webOS because it works on Linux desktop.

---

## 7. Work packages

Each WP lists: **Goal · Fixes · Depends on · Touches · Steps · Acceptance · Verify · Out of scope · Skills.**

### Batch 0 — Guardrails (do first; cheap; make later batches safer)

#### WP-0.1 — Add `AGENTS.md` with project rules
- **Goal:** give every future agent the project-specific knowledge a generic Flutter agent lacks.
- **Touches:** new `AGENTS.md` at repo root.
- **Steps:** create `AGENTS.md` using the outline in [§10](#10-agentsmd-outline). Link to this document and to `docs/decisions.md`. Keep it under ~150 lines; link rather than copy.
- **Acceptance:** file exists; every rule in [§5](#5-architecture-rules-the-contract) is summarised; known gotchas from [§0](#0-how-an-agent-must-use-this-document) are listed.
- **Verify:** none beyond review.

#### WP-0.2 — Tighten lints, clear analyzer baseline
- **Goal:** zero analyzer issues so new issues are visible.
- **Touches:** `analysis_options.yaml`, the 9 files currently reported, `pubspec.yaml` (pin `video_player_webos` git `ref`).
- **Steps:**
  1. Fix current issues: `use_build_context_synchronously` (settings_screen ~L593), `use_null_aware_elements`, `unnecessary_underscores`, `avoid_print` (database_adapter — replace with logger or delete; tool/ scripts may keep `print` via `// ignore_for_file: avoid_print`).
  2. Enable additionally: `unawaited_futures`, `prefer_final_locals`, `avoid_dynamic_calls`, `always_declare_return_types`, `cancel_subscriptions`, `close_sinks`, `directives_ordering`. Fix or explicitly `unawaited(...)` the findings. If one rule produces > 30 findings, enable it in a separate commit.
  3. Pin `video_player_webos` to a commit `ref`.
- **Acceptance:** `flutter analyze` → "No issues found!".
- **Skills:** `dart-run-static-analysis`.

#### WP-0.3 — Architecture boundary test
- **Goal:** make the rules in [§5.1](#51-layers-and-allowed-imports) and [§5.2](#52-platform-rule-the-no-if-platform--windows-rule) executable.
- **Touches:** new `test/architecture/architecture_rules_test.dart`.
- **Steps:**
  1. Plain `test()` that walks `lib/**.dart` with `dart:io`, reads each file, and checks regexes:
     - outside `lib/platform/`: no `defaultTargetPlatform`, `TargetPlatform.`, `Platform.is`, `kIsWeb`, `fromEnvironment(`.
     - in `lib/screens/`, `lib/features/`, `lib/ui/`, `lib/widgets/`: no imports of `sqflite`, `sqlite3`, `dart:io`, `media_kit`, `video_player`, `sqlite_catalog_repository.dart`, `storage_bootstrap.dart`.
     - in `lib/state/` and `lib/services/`: no `package:flutter/material.dart`.
  2. Seed a `const knownViolations = <String, String>{path: reason}` allowlist with today's violations (main.dart, app.dart, catalog_screen.dart, playback_adapter.dart, database_adapter.dart). The test fails on *new* violations and also fails if an allowlisted file no longer violates (forcing allowlist cleanup).
- **Acceptance:** test passes on current code; adding `defaultTargetPlatform` to any screen makes it fail.
- **Skills:** `dart-add-unit-test`, `dart-use-path-package`.

#### WP-0.4 — Fix mojibake strings
- **Touches:** `lib/screens/settings_screen.dart` (`_ImportProgressIndicatorState.build`).
- **Steps:** replace `â€¦` with `…` (U+2026). Search `lib/` and `test/` for `â€` to catch others. Ensure the file is saved as UTF-8.
- **Acceptance:** `grep "â€" lib test` → no hits.

### Batch 1 — Critical correctness & security fixes (small, independent)

#### WP-1.1 — Android manifest: network + TV launcher
- **Fixes:** F-02.
- **Touches:** `android/app/src/main/AndroidManifest.xml`, optionally `android/app/src/main/res/xml/network_security_config.xml`.
- **Steps:**
  1. Add `<uses-permission android:name="android.permission.INTERNET"/>`.
  2. Add `<uses-feature android:name="android.hardware.touchscreen" android:required="false"/>` and `<uses-feature android:name="android.software.leanback" android:required="false"/>`.
  3. Add `<category android:name="android.intent.category.LEANBACK_LAUNCHER"/>` to the main activity intent filter and an `android:banner` (320×180 drawable; placeholder acceptable, note it in the WP status).
  4. Allow cleartext traffic (`android:usesCleartextTraffic="true"` or a network security config). IPTV providers commonly serve `http://`.
- **Acceptance:** release APK can fetch an `http://` playlist; app appears in the Android TV launcher (manual check, record result).
- **Verify:** `flutter build apk --release` succeeds.

#### WP-1.2 — Stop playback when leaving the player
- **Fixes:** F-03 (playback half).
- **Touches:** `lib/state/app_controller.dart` (`goBack`, any navigation away from `AppScreen.player`).
- **Steps:** when leaving `AppScreen.player` by any path, `await playbackAdapter.stop()` (guard errors, log them). Add a widget/unit test with `FakePlaybackAdapter` asserting state is `stopped` after Back.
- **Acceptance:** test passes; manual: audio stops on Back.
- **Out of scope:** the full `PlayerController` (WP-7.1).

#### WP-1.3 — Handle system Back / Escape at the shell
- **Fixes:** F-03 (navigation half).
- **Touches:** `lib/app.dart` (`AppShell`).
- **Steps:**
  1. Wrap `AppShell`'s content in `PopScope(canPop: controller.screen == AppScreen.home, onPopInvokedWithResult: (didPop, _) { if (!didPop) controller.goBack(); })`.
  2. Add `Shortcuts`/`Actions` at the shell mapping `LogicalKeyboardKey.escape` and `LogicalKeyboardKey.goBack` to a `BackIntent` that calls `controller.goBack()` (desktop keyboard + remotes that send goBack).
  3. Widget test: on a catalog screen, `tester.binding.handlePopRoute()` returns to Home and the app is still mounted; Escape does the same.
- **Acceptance:** tests pass. Record on-device results for Android TV and webOS (webOS Back may arrive as a different key — that is handled by WP-4.3's platform key map).
- **Out of scope:** replacing the `AppScreen` enum (WP-3.1).

#### WP-1.4 — Stop displaying/logging credential-bearing URLs
- **Fixes:** F-06.
- **Touches:** `lib/screens/details_screen.dart`, `lib/screens/player_screen.dart`, new `lib/services/security/url_redaction.dart` (or reuse `SqliteCatalogRepository._redactUrl` logic — move it there), `lib/state/app_controller.dart` (issue details / logging), `HttpPlaylistSource`.
- **Steps:**
  1. Create `String redactUrl(String url)` that strips userinfo, query values and Xtream-style `/<user>/<pass>/` path segments (pattern: `/(live|movie|series)/<user>/<pass>/`). Unit-test it with Xtream, plain M3U and token-query examples.
  2. Remove `SelectableText(item.streamUrl)` from Details and Player (show group/kind instead). If a diagnostics view is wanted, show `redactUrl(...)` only when "verbose information" is enabled.
  3. In `AppController` catch blocks, pass `redactUrl`-sanitised text into `AppIssue.details`; ensure `HttpException` messages do not include the raw URI (pass a redacted `uri`).
  4. Replace the private `_redactUrl` in the repository with the shared helper.
- **Acceptance:** `grep -n "streamUrl" lib/screens` shows no `Text`/`SelectableText` rendering; redaction tests pass.

#### WP-1.5 — Honest secret storage
- **Fixes:** F-05. **Blocked by decision D-3.**
- **Touches:** `lib/services/storage/secure_storage_service.dart`, `pubspec.yaml`, profiles from WP-2.2 (or `storage_bootstrap.dart` if done before Batch 2).
- **Steps:**
  1. Rename `FlutterSecurePlaylistSecretStore` → `FilePlaylistSecretStore` (it is what it is). Pure rename, own commit.
  2. Add `SecurePlaylistSecretStore` backed by the plugin chosen in D-3, implementing `PlaylistSecretStore`.
  3. Add a one-time migration: on first read miss, look in the file store; if found, write to secure store and delete the file.
  4. Select the implementation per platform (profile `createSecretStore()`).
- **Acceptance:** existing playlists still load after upgrade (test with a temp directory seeded by `FilePlaylistSecretStore`); no `*.json` secret files remain after migration.

#### WP-1.6 — Real playback on Android
- **Fixes:** F-01. **Blocked by decision D-4** (recommended: `video_player`).
- **Touches:** `lib/services/playback/webos_playback.dart`, `playback_adapter.dart`, `test/playback_adapter_test.dart`.
- **Steps:**
  1. Rename `WebOsPlaybackAdapter` → `VideoPlayerPlaybackAdapter` (file `video_player_playback.dart`); keep a `typedef` only if tests need it, then remove `WebOsPlaybackAdapterStub`.
  2. Return it for `TargetPlatform.android` in `createPlatformPlaybackAdapter()` (this function moves into profiles in WP-2.3; a temporary branch here is acceptable and allowlisted).
  3. Update `playback_adapter_test.dart` expectations.
- **Acceptance:** Android debug build plays the public HLS test stream (`AppController.playbackSpikeItem` URL). Record device/emulator used.

### Batch 2 — Platform boundary (core of the "no platform ifs" goal)

Read [§6](#6-platform-strategy-in-detail) before starting this batch.

#### WP-2.1 — `lib/platform/`: identity + capabilities
- **Fixes:** F-09 (foundation).
- **Touches:** new `lib/platform/app_platform.dart`, `lib/platform/platform_capabilities.dart`, `lib/platform/app_environment.dart` (an `InheritedWidget` exposing `PlatformCapabilities`).
- **Steps:** implement exactly the shapes in §6.1/§6.2. Unit-test `detectAppPlatform()` using `debugDefaultTargetPlatformOverride`. Move the `IPTV_*` `fromEnvironment` constants from `playback_adapter.dart` into `lib/platform/build_flags.dart` and re-export temporarily if needed.
- **Acceptance:** architecture test allowlist shrinks (playback_adapter flags moved).
- **Skills:** `dart-use-pattern-matching`.

#### WP-2.2 — Composition root (`AppDependencies`)
- **Fixes:** F-08 (hidden deps), F-09.
- **Touches:** new `lib/app/app_dependencies.dart`, new `lib/platform/platform_profile.dart` + one profile per platform, `lib/main.dart`, `lib/app.dart`, `lib/state/app_controller.dart` (constructor), `lib/services/storage/storage_bootstrap.dart` (delete at the end), tests that construct `IptvApp`/`AppController`.
- **Steps:**
  1. Create `PlatformProfile` (§6.3) with `initialize()`, `createPlaybackAdapter()`, `createSecretStore()`; initially delegate to existing functions.
  2. Create `AppDependencies` that builds `SqfliteDatabaseAdapter`, `SqliteCatalogRepository(useCatalogImporterV9: true)`, `SqliteSettingsRepository`, the playback adapter and `AppController`; owns `dispose()`.
  3. Make `AppController`'s constructor parameters **required** (no `AppStorageBootstrap.instance` fallbacks, no `createPlatformPlaybackAdapter()` fallback).
  4. `IptvApp` takes `AppDependencies` (or the controller + capabilities) and no longer calls `AppStorageBootstrap`. Move `PLAYBACK_SPIKE_AUTORUN` handling into the profile/dev flags.
  5. Delete `AppStorageBootstrap`.
- **Acceptance:** no `AppStorageBootstrap` references; `main.dart` matches §6.4 in shape; all tests green.
- **Skills:** `flutter-apply-architecture-best-practices` (constructor injection part only — no `get_it`).

#### WP-2.3 | Move playback backend selection into profiles
- **Fixes:** F-09, F-19.
- **Touches:** `lib/services/playback/*`, `lib/platform/*_profile.dart`, `lib/main.dart`.
- **Steps:** move `createPlatformPlaybackAdapter`/`shouldInitializeMediaKit` logic into the profiles; `MediaKit.ensureInitialized()` lives in `DesktopProfile.initialize()`; delete `WindowsPlaybackAdapter`, `LinuxPlaybackAdapter`; `main.dart` no longer imports `media_kit`. Optionally move backend implementations to `lib/platform/playback/` (contract stays in `lib/services/playback/playback_contract.dart`).
- **Acceptance:** architecture test allowlist no longer contains `main.dart` or `playback_adapter.dart`.

#### WP-2.4 | Move database factory selection into profiles
- **Fixes:** F-09.
- **Touches:** `lib/services/storage/database_adapter.dart`, profiles.
- **Steps:** `SqfliteDatabaseAdapter` takes a `DatabaseFactory` in its constructor instead of reading `Platform.is*` and mutating the global `databaseFactory`. Profiles provide `databaseFactoryFfi` (after `sqfliteFfiInit()`) for Android/Windows/Linux/webOS as today. **Do not change the webOS backend in this WP**; just move the decision. Replace the two `print` calls with the injected logger (if WP-0.2 did not already).
- **Acceptance:** `database_adapter.dart` has no `dart:io` `Platform` usage; tests inject `databaseFactoryFfi` explicitly (also removes the repeated "databaseFactory reassigned" warnings noted in repo memory).

#### WP-2.5 | Replace `isDesktop` layout check with width + input
- **Fixes:** F-09, responsive guidance.
- **Touches:** `lib/screens/catalog_screen.dart` (`_DesktopGroupLayout`), `test/widget_test.dart`.
- **Steps:**
  1. Rename `_DesktopGroupLayout` → `_GroupSidebarLayout`. Show the sidebar when `constraints.maxWidth >= 1050` regardless of OS.
  2. The sidebar must be reachable by D-pad (it is a `ListView` of `ListTile`s, which are focusable; WP-4.4 adds the traversal group). Do not hide it on TV.
  3. Update the widget test: remove `variant: TargetPlatformVariant.only(TargetPlatform.windows)`; add a narrow-width case asserting no sidebar.
- **Acceptance:** no platform check in `catalog_screen.dart`; allowlist entry removed. **After this WP the allowlist should only contain `lib/platform/**`.**
- **Skills:** `flutter-build-responsive-layout`.

### Batch 3 — Navigation & state decomposition

#### WP-3.1 — Typed route stack rendered with `Navigator.pages`
- **Fixes:** F-03, F-08 (navigation half), enables focus restoration (WP-4.4). **Decision D-1 resolved: option A.**
- **Touches:** new `lib/app/navigation/app_route.dart`, `lib/app/navigation/navigation_controller.dart`, `lib/app.dart`, `lib/state/app_controller.dart`, all screens' `open*`/`goBack` call sites, tests asserting `controller.screen`.
- **Design:**
  ```dart
  sealed class AppRoute { const AppRoute(); }
  final class HomeRoute extends AppRoute { const HomeRoute(); }
  final class CatalogRoute extends AppRoute { const CatalogRoute(this.kind); final CatalogItemKind kind; }
  final class SeriesRoute extends AppRoute { const SeriesRoute(); }
  final class SeasonsRoute extends AppRoute { const SeasonsRoute(this.series); final SeriesSummary series; }
  final class EpisodesRoute extends AppRoute { const EpisodesRoute(this.series, this.season); ... }
  final class DetailsRoute extends AppRoute { const DetailsRoute(this.item); final ContentItem item; }
  final class PlayerRoute extends AppRoute { const PlayerRoute(this.item); final ContentItem item; }
  final class SearchRoute extends AppRoute { const SearchRoute(); }
  final class SettingsRoute extends AppRoute { const SettingsRoute(); }
  ```
  `NavigationController extends ChangeNotifier` holds `List<AppRoute> stack` with `push`, `pop`, `replaceTop`, and `resetTo`. Home remains the root; top-level section navigation resets to Home and pushes the selected section. `AppShell` renders `Navigator(pages: [for (r in stack) MaterialPage(key: ValueKey(r), child: screenFor(r))], onDidRemovePage: ...)`; system Back is allowed to leave only when Home is the sole page.
- **Steps:**
  1. Add the sealed route hierarchy and `NavigationController`; replace `AppScreen` and navigation side fields rather than keeping compatibility state.
  2. Make top-level section navigation preserve Home as root; push nested series, details, player, and settings routes so Back returns to the exact prior context.
  3. Pass route parameters into screen constructors; render the full route list with `Navigator.pages` and synchronize Navigator page removals back to the controller.
  4. Keep system Back and Escape routed through the stack; stop playback when the active PlayerRoute is removed.
  5. Test stack transitions, Home-rooted system Back/Escape, and catalog scroll restoration after Details → Back.
- **Acceptance:** Back from Episodes → Seasons → Series → Home follows route history; system Back and Escape return to Home from a top-level section; catalog scroll position is preserved after Details → Back. Unit and widget coverage added.
- **Skills:** `dart-use-pattern-matching`.

#### WP-3.2 — Split `AppController` into feature controllers
- **Fixes:** F-08.
- **Touches:** `lib/state/app_controller.dart` → new files; `lib/widgets/app_scope.dart`; all screens; tests.
- **Target split (keep `ChangeNotifier`):**
  | Controller | Owns | Moves from `AppController` |
  |-----------|------|---------------------------|
  | `NavigationController` | route stack | done in WP-3.1 |
  | `PlaylistsController` | playlists list, active playlist, add/edit/delete, refresh, import progress, last issue | `savePlaylistUrl`, `saveXtreamPlaylist`, `loadPlaylist`, `refreshPlaylist`, `selectPlaylist`, `deletePlaylist`, `importProgress`, `refreshingPlaylistId`, `playlistStatus`, `errorMessage` |
  | `AppPreferencesController` | home row visibility, verbose info | `showHome*`, `verboseRefreshInfo`, setters |
  | `PlayerController` | playback session | `_openPlayerFor`, spike (WP-7.1 completes it) |
  | `CatalogViewState` | unchanged | – |
  | `AppStartup` (plain class, not a notifier) | startup sequence: storage init, recovery, resume indexing, restore active playlist | `initialize()` |
- **Steps:**
  1. Extract one controller per commit, starting with `AppPreferencesController` (smallest), then `PlaylistsController`, then `AppStartup`.
  2. Provide each via its own `InheritedNotifier` (or a single `AppScope` exposing separate `Listenable`s with `static X xOf(context)` accessors). Screens depend only on what they use — this fixes the whole-app rebuild on import progress.
  3. Replace `loadPlaylist`'s five boolean flags with an explicit intent: `enum PlaylistLoadIntent { startup, activate, refreshActive, refreshInactive, setup }` mapped to policy/flags inside the controller.
  4. Each controller gets a unit test file in `test/state/` covering its transitions with fakes.
- **Implementation notes (2026-10-05):** `AppScope` provides separate controller accessors; widgets subscribe through `ListenableBuilder` to the state they render. Added `activateNext` (cache-first next-playlist fallback after deletion) and `refreshCompleted` (cache-only rebind without navigation when selection changed during refresh) load intents to preserve the existing behaviors without public boolean flags. `PlayerController` initially owns adapter loading, spike, exit stopping, and late-load protection; the WP-7.1 state bridge is deferred. `AppController` retains only catalog/navigation commands and is scheduled for later removal.
- **Acceptance:** `app_controller.dart` is deleted or reduced to a thin façade scheduled for removal; no screen calls `AppScope.of(context)` to get a do-everything object; controller unit tests exist.
- **Skills:** `flutter-apply-architecture-best-practices`, `dart-add-unit-test`.

#### WP-3.3 — Typed app preferences
- **Fixes:** F-13.
- **Touches:** new `lib/services/settings/app_preferences.dart`, `AppPreferencesController`, `settings_screen.dart`, `database_adapter.dart` (seed), `_TestSettingsRepository`.
- **Steps:** define `enum AppPreference<T>`-style keys or a small `AppPreferences` class with typed getters/setters (`Future<bool> showHomeLiveTv()`, ...) over `SettingsRepository.get/setAppSetting`. Move `_parseBoolOrDefault` there. Keys appear exactly once in `lib/` (plus the migration seed, which must keep its literals).
- **Implementation notes (2026-10-07):** Added `AppPreferences` with named boolean getters/setters and active-playlist ID accessors. The preferences controller and Settings screen no longer accept raw setting keys; `PlaylistsController` also uses the wrapper for startup restoration, activation, and clearing. Preserved existing boolean aliases/defaults, canonical writes, notifications, and empty-string playlist clearing. The seed in `database_adapter.dart` remains unchanged; the widget-test repository now leaves missing-setting defaults to the wrapper. Added unit coverage for parsing, fallback, persistence, notifications, and startup restoration. Full suite: 182 passing; `flutter analyze` reports only the existing `unawaited_futures` info in `webos/flutter/main.dart`.
- **Acceptance:** `grep "'show_home_" lib` → only `app_preferences.dart` and the migration seed.

#### WP-3.4 — Remove dead code, dedupe controller error handling
- **Fixes:** F-14.
- **Steps:** delete `savePlaylist`, `retryActiveIssue`, `openCatalog`, `goHome` and `activeIssue` if still unused after WP-3.2 (re-check with *Find usages*). Introduce one private `Future<bool> _runPlaylistOperation(String op, {required String host, required Future<void> Function() body})` that does the `AppIssueException`/generic catch + logging once.
- **Implementation notes (2026-10-07):** Removed the reference-confirmed dead save/retry chain from `PlaylistsController`. The navigation methods were already absent; `activeIssue` remains because controller/widget tests read its kind. URL/Xtream saves and catalog loads share one catch-and-log boundary, with source/context parameters preserving setup versus import messages, log event names, supplied issue metadata, and worker-specific classification. Caller-owned progress cleanup and load policies are unchanged. Worker stack traces are now redacted consistently. Added 11 regression cases covering both save paths, typed/generic/worker failures, redaction, recovery, and refresh cleanup. All 193 tests pass; analyzer reports only the existing `unawaited_futures` info in `webos/flutter/main.dart`.
- **Acceptance:** no duplicate catch blocks; tests green.

### Batch 4 — TV / 10-foot UX

**Design baseline (2026-10-07):** Read [Cross-Device Design Contract](design-guidelines.md) before every UI package. The [Kanal concept](Kanal_%20IPTV%20TV%20experience%20concept.html) supplies visual/interaction direction, not approval for new product behavior. Product intent remains in [Product & UX Requirements](IPTV_App_Product_UX_Requirements.md); the scoped WPs and [decisions](decisions.md) control delivery. Do not copy the concept's fixed canvas or sample data into production.

**Order:** WP-4.1 first; WP-4.2, WP-4.3, and WP-4.7 can then proceed as their dependencies permit; WP-4.4 follows the adaptive shell. Complete WP-7.1 before WP-4.5. WP-4.6 consolidates cross-device coverage, but every implementation WP must add its own scoped tests immediately. Existing stop-on-player-exit, All-group defaults, and activation destinations remain unchanged unless a separately approved behavioral package changes them.

**Scope boundary:** Mini player/system PiP, EPG/live preview, quality folding, metadata/rating sorting, history-backed Home/resume, autoplay, sports/recommendations, voice search, theme selection, and branding are follow-up product work. Track candidate follow-ups in the design contract; define independent packages and prerequisites before implementing them. D-7/D-8/D-9 remain pending choices, not implicit approvals.

#### WP-4.1 — Design tokens + 10-foot theme
- **Fixes:** F-10 (foundation), consistency.
- **Touches:** new `lib/ui/theme/app_tokens.dart`, `lib/ui/theme/app_theme.dart`, `lib/app.dart`, screens/widgets containing the extracted literals, focused theme tests.
- **Steps:**
  1. Tokens for the values repeated across screens today: page horizontal padding `40`, section gap `28`, card padding `14/16`, grid spacing `20`, tile extents (`300×180`, `320×170`), focus ring width/color, corner radius.
  2. `AppTheme.dark()` builds `ThemeData` with semantic color roles initially preserving the current background `0xff071412`, a `focusColor`, `CardThemeData`, and visibly focused button states. Add discrete compact and remote-first typography/target-size tokens; remote-first body starts at 18 logical px, compact at 16. Use constraints for space, injected capabilities for distant-viewing defaults, and highlight mode for focus visuals; width or keyboard activity alone must not classify a device as TV. Preserve text scaling and reduced motion.
  3. Replace literals in screens with tokens (mechanical; no layout changes).
- **Acceptance:** `app.dart` uses `AppTheme.dark()`; scoped tests verify semantic roles, focus/selection distinction, minimum targets, large text and compact/remote density without overflow. Measure token contrast. No shell/navigation redesign in this WP; new palette/light variant requires D-9 approval, but extracting the current dark theme is unblocked.
- **Implementation notes (2026-10-07):** Added `AppTokens` and `AppTheme.dark()` preserving the existing dark ColorScheme and scaffold background. Extracted repeated page/card/grid/tile/radius values across screens and the shell without changing their numeric values. Injected remote-first capabilities select discrete body typography and button/icon target sizes; highlight-mode updates control focus borders without changing routes or density, and reduced-motion settings disable button/navigation-indicator animation. Home section titles now flex to avoid overflow from accessible command sizing at compact widths. Ten new theme/app tests verify palette, geometry roles, color contrast thresholds (text >= 4.5:1, focus >= 3:1), command targets, 2x text-scaled controls, keyboard activation, compact/wide capability selection, and focus-mode updates. All 203 tests pass; analyzer retains only the existing webOS entrypoint info. This does not certify every screen at 2x text scale or native TV viewing distance; adaptive composition and broader screen coverage remain WP-4.7/WP-4.6, shared tile focus remains WP-4.2. D-9/D-10 are unchanged.
- **Skills:** `flutter-build-responsive-layout`, `dart-add-unit-test`.

#### WP-4.2 — Shared focusable `MediaTile`
- **Fixes:** F-10, F-04.
- **Touches:** new `lib/ui/widgets/media_tile.dart`; home and catalog screens.
- **Steps:**
  1. `MediaTile({required String title, String? subtitle, IconData? icon, String? imageUrl, required VoidCallback onActivate, bool autofocus = false, FocusNode? focusNode})`.
  2. Implementation: `FocusableActionDetector` (or `InkWell` with `onFocusChange`) + `ActivateIntent`; when focused **and** `FocusManager.instance.highlightMode == FocusHighlightMode.traditional`, show a thick focus border + slight scale (respect `MediaQuery.disableAnimationsOf`). `Semantics(button: true, label: title)`.
  3. Replace the six duplicated tiles. Keep per-variant content via `subtitle`/`icon`, not via boolean flags.
  4. Use stable token-backed dimensions/aspect ratios per layout, distinct selected/focused semantics, and missing/failed-artwork fallback. Focus/hover never activates content; keep existing onActivate destinations. Motion cannot resize tracks or obscure adjacent tiles.
- **Acceptance:** one tile implementation; widget tests cover Select/Enter and touch activation exactly once, focus distinct from selection, reduced motion, artwork fallback, target sizes, and large-text overflow at compact and expanded widths.
- **Implementation notes (2026-10-07):** Added `MediaTile` using one `FocusableActionDetector` with local activation shortcuts/actions and a single labeled semantic button. Traditional focus adds a 3px ring and 1.02 scale inside a reserved 6px inset, retaining outer tile geometry and hit area; reduced motion retains the ring without scaling/animation. Selection uses an independent surface/semantic state; focus and hover never activate. Optional network artwork uses bounded 640x360 decoding with loading/error icon fallback, without exposing errors or URLs. Replaced Home content/series and catalog content/series/season/episode tile rendering; preserved paging, extents and activation destinations, and retained episode/group information in the shared subtitle. Seven component tests plus a Home Select-to-Details regression cover activation, actual hover, autofocus, semantics, input changes, reduced motion, fallback, and 2x text at 160x150/300x180/320x170 tile constraints. All 211 tests pass; analyzer has only the existing webOS info. Initial screen focus/restoration remains WP-4.4; native device validation remains pending.
- **Skills:** `dart-add-unit-test`.

#### WP-4.3 — Root key map
- **Fixes:** F-04.
- **Touches:** new `lib/app/app_shortcuts.dart`, `lib/platform/*_profile.dart` (`extraShortcuts`), `lib/app.dart`.
- **Steps:**
  1. Intents: `BackIntent`, `PlayPauseIntent`, `SeekIntent(Duration)`, `ChannelStepIntent(int)`.
  2. Common shortcuts at the app root (`MaterialApp.shortcuts` merged with `WidgetsApp.defaultShortcuts`): `select`/`enter`/`gameButtonA` → `ActivateIntent`; `escape`/`goBack`/`browserBack` → `BackIntent`; `mediaPlayPause`/`mediaPlay`/`mediaPause` → `PlayPauseIntent`; `mediaFastForward`/`mediaRewind` → `SeekIntent`; `channelUp`/`channelDown` → `ChannelStepIntent`.
  3. Platform-specific keys come from `profile.extraShortcuts` (e.g. the webOS remote Back key if it does not arrive as `goBack`). **The actual webOS key values must be captured on hardware** — add a debug-only key logger (`HardwareKeyboard.instance.addHandler`) behind the verbose setting, and record results in `docs/decisions.md`.
  4. Route Back through the nearest active context: modal dismissal/local transient handler first, then `NavigationController.pop()`. System Back and keyboard Back must follow the same policy; preserve root exit behavior. Media intents are handled inside the player, not on covered routes. Keep distinct play and pause intents/commands when those keys request a specific state rather than toggling. Unsupported media commands are safe no-ops until their owning player package implements them.
- **Acceptance:** widget tests cover activation, modal versus route Back, root exit, and media-command scope; active player commands are tested with WP-4.5. Do not guess webOS key values; record hardware mapping as pending if no device is available.
- **Implementation notes (2026-10-09):** Added root mappings for Select/Enter/gamepad-A, Escape/Go Back/Browser Back, play/pause, ±10-second seek, and channel step. `PlatformProfile.extraShortcuts` flows through `AppDependencies`; all profiles currently supply no platform-specific keys until observed on hardware. Back dismisses root-navigator modals before popping the typed app route. Media actions are guarded by the active `PlayerRoute`; channel-step remains a safe no-op until channel navigation exists. The debug-only `HardwareKeyboard` logger is enabled by the existing verbose setting and logs numeric logical/physical IDs only. Added widget coverage for activation, profile override, modal and route Back, root exit policy, and active-player command scope. `flutter test`: 216 passing. `flutter analyze`: only the existing informational `unawaited_futures` in `webos/flutter/main.dart`. LG key capture and device validation remain pending.

#### WP-4.4 — Focus groups, initial focus, restoration
- **Fixes:** F-04.
- **Touches:** `AppShellScaffold`, home, catalog, search, settings, details screens.
- **Steps:**
  1. `FocusTraversalGroup` around the adaptive navigation rail/bottom destinations, back/title row, group sidebar/chips, and content grid/list. Use `OrderedTraversalPolicy` only where the default reading order is wrong.
  2. Initial focus: first available tile on Home/Catalog; primary action ("Play") on Details; search field on Search. Set it once after data arrives, never steal focus on rebuild. Latest-watched initial focus is deferred until real history-backed Home work exists; fall back to the primary action/empty-state control when there is no content.
  3. Restoration: with `Navigator.pages` (WP-3.1) each page keeps its own `FocusScope`; verify that returning from Details re-focuses the previously focused tile. If not, store the last focused item id per route and request focus after the grid builds it.
  4. Settings button: replace the bare `IconButton` with a labelled focusable nav item.
  5. Dialogs (playlist editor, delete confirm): first field/primary button autofocus; Back closes.
- **Acceptance:** scoped key-event tests verify initial focus, modal dismissal, prior-item restoration, fallback after item removal, and focus preservation across layout resizing. Do not wait for WP-4.6 to add these tests.
- **Implementation notes (2026-10-09):** Added traversal groups around adaptive navigation, page heading, route content, catalog sidebar/grid, Home, Search, and Settings. Home chooses the first loaded tile in the first visible populated section; catalog grids focus their first item; Details focuses Play; Search retains its field autofocus. Covered Navigator pages restore their prior tile after Details → Back. When the focused Home section is hidden, focus advances to the first tile in the next populated section. The playlist editor requests focus to Name once after mount; delete confirmation focuses Delete, and Escape dismisses the modal before route Back. Stable media-item keys plus an owned node allow a focused catalog tile to reacquire focus through responsive resize. Added scoped coverage for initial focus, restoration, fallback, resize, and dialog focus. `flutter test`: 223 passing. `flutter analyze`: only the pre-existing `unawaited_futures` info in `webos/flutter/main.dart`. Native remote validation remains pending.

#### WP-4.5 — Adaptive fullscreen player screen
- **Fixes:** F-12.
- **Depends on:** WP-3.2, WP-4.3, WP-7.1. The session state/commands must exist before UI work; do not duplicate them in the screen.
- **Touches:** `lib/screens/player_screen.dart`, `PlayerController` from WP-7.1, player widget tests. Folder relocation remains WP-5.1 unless already complete.
- **Steps:** fullscreen black `Stack` with the video view filling the screen (`FittedBox`/`AspectRatio`); overlay with title, status, play/pause and ±10 s focusable controls that auto-hide after ~4 s and re-appear on any key; Back hides the overlay first, then leaves; buffering spinner; error panel with "Back" and "Retry". Diagnostics (latency, timestamps, redacted URL) only when verbose info is enabled. Switch on `PlaybackStatus` enum, not `.name` strings.
- **Acceptance:** widget tests with `FakePlaybackAdapter`: overlay shows on key, hides after timeout (pump fake time), play/pause key toggles state.
  Compact layouts also provide touch controls, safe-area/keyboard handling, readable status, capability-gated seeking, and no clipped controls at large text sizes. Auto-hide must not hide controls while focused interaction or an accessibility user requires them. Modal Back precedes overlay Back; leaving the player stops playback as today. Mini player/system PiP is not implemented here: D-7 and separate session/lifecycle packages are required.
- **Implementation notes (2026-10-09):** Replaced the constrained diagnostic page with a black fullscreen stack, adapter video surface, buffering indicator, readable title/status overlay, and touch/remote play-pause and ±10-second controls. Controls auto-hide after four seconds and reappear on input; focus or accessible-navigation mode keeps them visible. First Back hides the overlay; the next keyboard or system Back closes the route and stops playback. Error state presents safe text with Back and Retry. Diagnostics appear only under the existing verbose preference. Commands and state come through WP-7.1's `PlayerController`; D-7 remains open and stop-on-exit is unchanged. Six focused player widget tests cover overlay timing, media keys, both Back paths, error recovery, focus retention, and compact 2x text. `flutter test`: 232 passing. `flutter analyze`: only the existing webOS entrypoint info. LG TV playback, scaling, and remote validation remain pending.

#### WP-4.6 — Cross-device accessibility and focus tests
- **Touches:** new `test/features/navigation_focus_test.dart`, responsive shell/player tests, representative goldens/screenshots if supported by the existing toolchain.
- **Steps:** cover the design contract's viewport/input matrix with fixtures: directional traversal from rail/bottom destinations into content; Enter/Select activation; Back returns to the same tile; sidebar/chip reachability; touch navigation; desktop resize preserving context; compact landscape and text scaling at 2.0 without overflow; semantics, minimum targets, focus versus selection, missing artwork, reduced motion, and loading/empty/error states. Use `tester.sendKeyEvent` and `FocusManager.instance.primaryFocus` for keyboard checks.
- **Acceptance:** full suite passes, representative visual review recorded, and Android phone/TV, Windows, and webOS hardware checks recorded independently as passed or pending. Tests of the HTML prototype do not certify Flutter rendering or native TV scaling.
- **Skills:** `dart-add-unit-test`.
- **Implementation notes (2026-10-09):** Added `test/features/navigation_focus_test.dart` with compact portrait (390×844), compact landscape/short (800×360), medium (800×1000), expanded desktop (1440×900), and remote-first (1920×1080) layout checks. Tests verify responsive shell variants, injected remote typography, D-pad movement from rail through the group sidebar into catalog content, bottom navigation up into content, Select activation, Details → Back focus restoration, and compact Search/Settings reachability. Existing focused suites cover 360×800/390×844 1x/2x component constraints, target sizes, semantics, focus versus selection, missing artwork, reduced motion, player 2x compact controls, loading/error/retry, and Back behavior. Full suite: 235 passing; analyzer retains only the existing webOS entrypoint info. Native Android phone/TV, Windows, and LG webOS validation remains pending. Screenshot/golden visual review was not performed in this environment.

#### WP-4.7 — Adaptive shell and browsing layouts
- **Goal:** device-appropriate navigation and content density without changing route or catalog behavior.
- **Depends on:** WP-4.1, WP-3.1, WP-2.1, D-10 (resolved 2026-10-09).
- **Touches:** `lib/widgets/app_shell_scaffold.dart`, home/catalog/search/settings/details layouts, shared layout-token policy and scoped widget tests.
- **Steps:** implement compact/medium/expanded compositions from the design contract using `LayoutBuilder` constraints and injected input capabilities, not OS checks. Compact navigation exposes Home/Live/Movies/Series with reachable Search/Settings; expanded navigation uses a labeled rail. Allow shorter-height fallback. Keep groups available through sidebar or scrolling controls; preserve the current 1050 sidebar threshold unless scoped tests justify a documented replacement. Adapt page insets, rows, grids, dialogs and action wraps rather than scaling the TV canvas.
- **Acceptance:** all commands remain reachable by touch and keyboard/remote; resizing preserves typed route, selection, scroll/page context and surviving focus; compact portrait/landscape, medium and expanded tests pass at normal and large text sizes. No new full-catalog loading, automatic first-group selection, or playback changes.
- **Implementation notes (2026-10-09):** D-10 approved the documented composition. `AppShellScaffold` now uses four compact bottom destinations with Search/Settings in the app bar, a medium rail with selected labels, an expanded labeled rail, and compact fallback below 520 logical pixels high. Shared width tokens provide 16/24/40 logical-pixel page insets; Home, catalog, Search, Details, and Settings consume them. Catalog sidebar remains at 1050. Tests cover compact/medium/expanded/short-height layouts, Search/Settings reachability, and preservation of the typed route and loaded catalog items through resizing. Scoped layout tests pass. Initial focus and focus restoration remain WP-4.4.
- **Skills:** `flutter-build-responsive-layout`, `dart-add-unit-test`.

### Batch 5 — UI component structure

#### WP-5.1 — Feature folders + split large screen files
- **Fixes:** F-11.
- **Touches:** `lib/screens/*` → `lib/features/<feature>/`; `lib/widgets/*` → `lib/ui/widgets/`.
- **Steps:**
  1. Move files with `git mv` first (one commit, imports only).
  2. Split `settings_screen.dart` into `settings_screen.dart`, `widgets/playlist_section.dart`, `widgets/playlist_card.dart`, `widgets/import_progress_indicator.dart`, `widgets/playlist_editor_dialog.dart`. Move form validation (URL, Xtream fields) into a pure function in `features/playlists/playlist_form_validation.dart` with unit tests.
  3. Split `catalog_screen.dart` into `catalog_screen.dart` (route → variant) + `widgets/group_sidebar.dart`; tiles already moved by WP-4.2.
  4. Update the architecture test paths.
- **Acceptance:** no file in `lib/features/` mixes a dialog, a list and a form; tests green.
- **Out of scope:** splitting files only because of line count.
- **Implementation notes (2026-10-09):** Moved screens to `lib/features/{home,catalog,search,details,player,settings}` and shared `AppScope`/`AppShellScaffold` to `lib/ui/widgets`. Extracted the catalog group sidebar to `features/catalog/widgets/group_sidebar.dart`. Split Settings into a screen composition plus `PlaylistSection`, `PlaylistCard`, `ImportProgressIndicator`, and `PlaylistEditorDialog` widgets. Moved playlist validation into pure functions in `features/playlists/playlist_form_validation.dart` with unit tests. Updated the architecture test UI roots to `lib/features` and `lib/ui`. `flutter test`: 238 passing; analyzer retains only the existing webOS entrypoint info.

#### WP-5.2 — Shared paged view + state views
- **Fixes:** F-15 (UI half), F-17, F-18.
- **Touches:** new `lib/ui/widgets/paged_grid_view.dart`, `lib/ui/widgets/state_views.dart` (`LoadingView`, `EmptyView`, `ErrorView(onRetry)`), catalog + search screens.
- **Steps:** one `PagedGridView<T>`/`PagedListView<T>` driven by `PagedCollection<T>` that triggers `loadMore()` from a `ScrollController`/`NotificationListener<ScrollUpdateNotification>` threshold (and once after first layout if the viewport is not filled). Search screen: stop the 1 s status timer when `pendingItems == 0`.
- **Acceptance:** no `addPostFrameCallback` inside `itemBuilder`; widget test that scrolling to the end requests exactly one next page.
- **Implementation notes (2026-10-09):** Added shared scroll-threshold paging and one-shot underfill checks for grid/list; grid prefetch estimates use the actual content viewport width. `PagedCollection.retry()` retries the initial page or failed append, and shared views render retryable errors without scheduling automatic retries. Search cancels its one-second index timer at zero pending items. Regression tests cover one next-page request per end-scroll, underfilled first pages, initial-page retry, and polling shutdown. Full suite: 244 passing; analyzer retains only the existing informational `unawaited_futures` notice in `webos/flutter/main.dart`.

#### WP-5.3 — Shared formatters + kind presentation
- **Touches:** new `lib/ui/formatting.dart`, `lib/ui/catalog_item_kind_presentation.dart`; settings, player, search, home, catalog screens.
- **Steps:** move `_formatDuration`, `_formatBytes`, `_formatElapsed`, `_formatDate` into `formatting.dart` with unit tests; add `extension CatalogItemKindPresentation on CatalogItemKind { IconData get icon; String get label; }` and replace the three duplicated switches/ternaries.
- **Acceptance:** no private formatter duplicates remain.
- **Implementation notes (2026-10-09):** Added shared `formatDuration`, `formatBytes`, `formatElapsed`, and `formatDate` functions, preserving existing output. Added `CatalogItemKindPresentation.icon` and `.label`, replacing Search's switches and Home/Catalog's kind icon ternaries. Added focused boundary/mapping unit tests. Full suite: 251 passing; analyzer retains only the existing informational `unawaited_futures` notice in `webos/flutter/main.dart`.

### Batch 6 — Data layer: retire the legacy path, then split

> Before starting, read `docs/catalog-import-and-browsing-redesign.md`, `docs/implementation-steps-2026-09-28.md`, and the repo memory notes on the v9 importer.

#### WP-6.1 — Port legacy-path tests to v9
- **Fixes:** F-07 (prerequisite). **Blocked by decision D-2.**
- **Touches:** `test/storage_pipeline_test.dart`, `test/search_index_queue_test.dart`, `test/catalog_import_concurrency_test.dart`, `test/catalog_identity_test.dart`, `test/catalog_query_service_test.dart`, `test/import_session_test.dart`.
- **Steps:**
  1. Inventory every test that constructs `SqliteCatalogRepository` without `useCatalogImporterV9: true`. Classify each: (a) protects user-visible behaviour (favorites/progress preserved on refresh, failed refresh keeps last good cache, cache-first policy, concurrent load dedupe, empty playlist error) → **port to v9**; (b) protects legacy internals (staging columns, legacy FTS queue, three-tier fallback) → **delete with the code in WP-6.2**.
  2. Write the inventory as a table in this WP's status note.
  3. Port category (a) tests to run against the v9 path. If a behaviour is missing in v9, stop and report — do not re-implement it silently.
- **Acceptance:** all category (a) behaviours have v9 tests that pass.
- **Skills:** `dart-add-unit-test`.
- **Inventory / implementation note (2026-10-09):** D-2 is resolved (remove the legacy path and drop legacy tables in v11). Classification of the repository-backed tests in the six touched files:

  | Test file | User-visible behavior (a) | Legacy internals (b) | Port status |
  |-----------|---------------------------|----------------------|-------------|
  | `storage_pipeline_test.dart` | Saved playlist owns its catalog; cache-only selection avoids fetching; refreshing/selecting another playlist; XUI metadata survives selection; series episodes are browsable; playlist/catalog identity isolation; failed refresh preserves the last good catalog; cache-first skips a fresh refresh; favorite/progress/history survive for retained items; zero-numbered episode labels remain importable. | Set-based SQL reconcile path; preserving legacy media IDs during strong-ID refresh; per-item database-rejection fallback. | All category (a) cases ported to v9. |
  | `search_index_queue_test.dart` | Indexing eventually completes and search results remain available (covered on v9 in `catalog_importer_test.dart`). | All seven cases exercise `search_index_queue`, `media_items_fts`, the legacy dirty flag, batch draining, and the legacy background worker. | Classify as (b); v9 index lifecycle already has separate coverage. |
  | `catalog_import_concurrency_test.dart` | Concurrent same-playlist loads share one import; a later load starts a fresh import. | None. | Ported to v9 through `SqliteCatalogRepository` and a gated loopback HTTP fixture; both tests pass. |
  | `catalog_identity_test.dart` | Stable identity and kind classification. | None. | No repository construction; these pure tests already exercise v9 identity/classification utilities. |
  | `catalog_query_service_test.dart` | Pagination, kind/group filtering, ordering, bounded Home previews, series/season/episode queries, text search, hostile-query handling, and item lookup. | None. | SQLite repository cases ported to v9; the in-memory query tests remain unchanged. The fixture uses movie extensions and Xtream series paths to match v9's documented classifier precedence. |
  | `import_session_test.dart` | Successful/failed import lifecycle, startup recovery, and cancellation. | The streamed legacy parser path. | All repository-backed cases ported to v9 worker/session behavior. |

  **Implementation update (2026-10-09):** The v9 repository path restores default weekly settings for a saved playlist if its settings row is missing, then updates `last_refresh_at`, `next_refresh_at`, and `last_refresh_status` after successful imports via the shared scheduler. Failed/cancelled imports do not update success metadata. Cache-first, forced `networkOnly`, failed-refresh retention, retained user data, hidden groups, playlist isolation, series browsing, XUI metadata, zero-numbered episodes, import sessions/recovery/cancellation, concurrent load dedupe, and v9 query behavior all have regression coverage. Full suite: 251 passing; analyzer retains only the existing informational `unawaited_futures` notice in `webos/flutter/main.dart`.

#### WP-6.2 — Delete the legacy catalog code path
- **Fixes:** F-07.
- **Touches:** `sqlite_catalog_repository.dart`, `catalog_import_coordinator.dart` (legacy `parse`/`parseStream`/`_parseInWorker` if unused by v9), `catalog_repository.dart` (`M3uCatalogRepository` if unused), `storage_bootstrap`/`AppDependencies`, tests from WP-6.1(b).
- **Steps:**
  1. Remove `useCatalogImporterV9` and `useStagingImport` flags (v9 always on).
  2. Delete `_loadInternal`, all `_reconcile*`, staging insert helpers, legacy FTS queue/worker (`processSearchIndexQueue`, `_drainSearchIndexBatch`, `_startSearchIndexWorker`), `_ImportSessionRecorder` if v9 does not use it, `onStagingReconcileFallback`.
  3. Remove the `_hasV9Catalog` branch from every query method; keep only v9 SQL.
  4. Add migration `v11` that drops legacy-only tables **only if D-2 says so**; never edit existing migrations.
  5. Update `tool/benchmark_import.dart` to the v9 API.
- **Acceptance:** `useCatalogImporterV9` no longer exists; repository shrinks substantially; full suite green; a 50k benchmark run still completes (record timing vs memory baseline).
- **Risk:** Medium — run the full suite after each deletion step; commit per step.
- **Implementation notes (2026-10-09):** Made `SqliteCatalogRepository` v9-only: removed both importer flags, legacy fetch/parse/reconcile/staging/FTS code and mixed-schema query fallbacks; retained the importer coordinator, v9 search indexer, refresh policy, user-library operations, and maintenance recovery. Removed the unused legacy `M3uCatalogRepository`, `CatalogImportCoordinator.parse`/`parseStream`, legacy stream-parser worker protocol, and legacy search queue/reconcile tests. Added append-only `DropLegacyCatalogV11Migration`, which drops `categories`, `series`, `seasons`, `episodes`, `media_items`, legacy `favorites`, `playback_progress`, `watch_history`, `hidden_categories`, `media_items_fts`, `import_staging_items`, and `search_index_queue`; the v9 catalog, FTS queue, session/staging-diff tables, and key-based user data remain. Rewrote `tool/benchmark_import.dart` as a v9-only loopback benchmark. Fresh and v10→v11 migration tests verify legacy tables are absent and v9 item/favorite data survives. Full `flutter test`: 239 passing. `flutter analyze`: only the existing informational `unawaited_futures` notice in `webos/flutter/main.dart`. 50k cold v9 benchmark: 50,000 items, 0 rejected, 6.47 s wall time, peak RSS delta 64,450,560 bytes (~61.5 MiB); Windows test VM measurement, not target hardware.

#### WP-6.3 — Split `SqliteCatalogRepository` by responsibility
- **Fixes:** F-07.
- **Touches:** `lib/services/catalog/`.
- **Target:**
  | New unit | Responsibility | Interface it implements |
  |---------|----------------|------------------------|
  | `CatalogSyncService` | `load()` policy (cacheOnly/cacheFirst/networkOnly), refresh-due check, in-flight dedupe, calling `CatalogImporter`, abandoned-import recovery | `CatalogRepository` (+ `CatalogMaintenance`) |
  | `SqliteCatalogQueryService` | all read queries | `CatalogQueryService` |
  | `CatalogSearchIndexer` | FTS queue draining, pause/resume per playlist, status | new small interface used by sync + query status |
  | `UserLibraryRepository` | favorites, playback progress, watch history | new interface (no UI yet — keep minimal) |
- **Steps:** extract one unit per commit; keep `SqliteCatalogRepository` as a temporary façade delegating to the new units until callers are updated, then delete it.
- **Acceptance:** no class in `lib/services/catalog/` exceeds one of the responsibilities above; tests import the specific service they test.
- **Implementation notes (2026-10-10):** Added `CatalogSyncService` (`catalog_sync_service.dart`: load policies, refresh-due/settings scheduling, playlist-id resolution, `CatalogImporter` invocation, cancel, abandoned-import recovery; in-flight dedupe remains in the importer's `CatalogImportCoordinator`), `SqliteCatalogQueryService` (all `CatalogQueryService` reads; `searchIndexStatus` delegates to the indexer), `CatalogSearchIndexer`/`SqliteCatalogSearchIndexer` (`whilePaused`, `scheduleIndexing`, `resumePendingIndexing`, bounded `processQueue`, `status`), and `UserLibraryRepository`/`SqliteUserLibraryRepository` (favorites, progress, history keyed by `playlist_id` + `item_key`). `CatalogImporter.cancel` exposes coordinator cancellation. `SqliteCatalogRepository` builds the service graph by constructor injection (or accepts it via `.fromServices`) and only delegates, keeping existing method names for `AppDependencies`, `PlaylistsController`, and integration tests; delete it after callers depend on the services directly (WP-6.4 covers startup maintenance). SQL, pause/resume ordering, and migration state are unchanged. Session, concurrency, query, recovery and indexer tests now construct the specific service; new tests in `test/services/catalog/` cover sync policy/pause ordering, indexer batching/pause/resume, and user-library behaviour. Full suite: 251 passing; analyzer retains only the existing informational `unawaited_futures` notice in `webos/flutter/main.dart`.

#### WP-6.4 — Startup maintenance without downcasts
- **Fixes:** §3.4 downcast leak.
- **Steps:** define `abstract interface class CatalogMaintenance { Future<void> recoverAbandonedImports(); Future<void> resumeSearchIndexing(); }`; `AppStartup` (WP-3.2) receives it via `AppDependencies`. Remove `is SqliteCatalogRepository`.
- **Acceptance:** `grep "is SqliteCatalogRepository" lib` → none.
- **Implementation notes (2026-10-10):** Added `CatalogMaintenance` and implemented it on the temporary SQLite catalog façade. `AppDependencies` now supplies it to `AppStartup`; storage initialization, abandoned-import recovery, fire-and-forget indexing resume, preferences, and playlist restoration retain their order. Startup-order and failure tests pass. Full suite: 250 passing; analyzer reports only the existing informational `unawaited_futures` in `webos/flutter/main.dart`; no `is SqliteCatalogRepository` match remains in `lib/`.

#### WP-6.5 — One HTTP playlist client
- **Steps:** after WP-6.2 identify remaining HTTP code (`HttpPlaylistSource.fetch/stream`, the worker's fetch). Keep one implementation (the worker's), with shared constants for timeout, `User-Agent`, `Accept`, and redacted error messages (WP-1.4 helper).
- **Acceptance:** one place sets the playlist `User-Agent`.
- **Implementation notes (2026-10-10):** Removed the unused `HttpPlaylistSource`, its fetch/stream interfaces, and `FakePlaylistSource`; production playlist downloads now have only the worker-owned `HttpClient`. Added shared connection/request timeouts, `Accept`, and `User-Agent` constants, and used the URL redaction helper in HTTP status errors. Worker tests verify actual headers and that credential-bearing Xtream path segments are not exposed. Full suite: 250 passing; analyzer retains only the existing informational `unawaited_futures` in `webos/flutter/main.dart`.

### Batch 7 — Playback

#### WP-7.1 — `PlayerController` owns the playback session
- **Fixes:** F-03, F-12, F-15.
- **Touches:** new `lib/features/player/player_controller.dart`; player screen; navigation.
- **Steps:** `PlayerController(PlaybackAdapter, AppLogger)` exposes `PlaybackState` as a `ValueListenable` (bridge from `adapter.states`), commands `open(item)`, `togglePlayPause()`, `seekBy(Duration)`, `close()` (stops), logs failures instead of `catch (_)`. Opening the `PlayerRoute` calls `open`; the route's removal calls `close`. Move the playback spike to a dev-only entry (profile flag) that pushes a `PlayerRoute`.
- **Acceptance:** unit tests with `FakePlaybackAdapter`: open → loading → playing; error → error state + log; close → stopped.
- **Implementation notes (2026-10-09):** Moved the controller to `lib/features/player/player_controller.dart`. It bridges `PlaybackAdapter.states` through a `ValueListenable<PlaybackState>`, owns play/pause/toggle/seek/volume/close commands with capability checks, clamps relative seeks, logs failures, preserves generation-guarded load completion, and stops when the PlayerRoute is removed. Added state-transition, command, seek-bound, error/log, and stop tests. Full suite passes 232 tests; analyzer retains only the pre-existing webOS entrypoint info.

#### WP-7.2 — Typed playback errors, shared mapper
- **Steps:** `enum PlaybackErrorKind { accessDenied, notFound, timeout, unsupportedFormat, network, unknown }`; one `PlaybackErrorKind classifyPlaybackError(String raw)` used by both adapters (removes duplicated `_mapPlaybackError`); `PlaybackState` carries the kind; UI maps kind → text. Unit-test the classifier.
- **Implementation notes (2026-10-11):** Added `PlaybackErrorKind` and `classifyPlaybackError` as the shared playback error contract, and removed both adapter-local mappers. `PlaybackState` carries the classified kind; `PlayerController` classifies command/load exceptions, and the player screen maps kinds to user-safe messages. Added classification coverage for each category and updated retry UI coverage. Full suite: 253 passing; analyzer retains only the existing informational `unawaited_futures` in `webos/flutter/main.dart`.

#### WP-7.3 — Lifecycle
- **Steps:** `PlayerController` registers an `AppLifecycleListener`: on `hidden`/`paused` pause (live: stop) and remember; on `resumed` resume VOD only. This covers webOS card switching and Android Home. Document decisions in `docs/decisions.md`.
- **Acceptance:** unit test driving lifecycle states through the binding.
- **Implementation notes (2026-10-11):** `PlayerController` handles `hidden`/`paused` once per background transition. VOD pauses and resumes only if it had been playing and the same player route/load is still active; live playback stops and is not resumed. Stop-on-route-exit remains unchanged. Lifecycle tests cover duplicate hidden/paused notifications, previously paused VOD, and live stop/no-resume. Full suite: 255 passing; analyzer retains only the existing informational `unawaited_futures` in `webos/flutter/main.dart`. Mini-player and system PiP remain out of scope.

### Batch 8 — Testing

#### WP-8.1 — Shared test support
- **Steps:** move `_TestSettingsRepository` (widget_test.dart), fixture builders, temp-DB setup (`sqfliteFfiInit` + `databaseFactoryFfi` once per process) into `test/support/`. Provide `pumpIptvApp(tester, {fakes...})`.
- **Acceptance:** no duplicated fake repositories across test files.
- **Implementation notes (2026-10-11):** Moved `FixtureCatalogRepository` and `fixtureCatalog` to `test/support/catalog_fixtures.dart`; the production catalog repository no longer contains test fixtures. Replaced the duplicate widget-test settings fake with the shared `InMemorySettingsRepository`. Added `test/support/app_harness.dart` with shared controller creation/disposal and `pumpIptvApp`, supporting injected settings/catalog/query/playback fakes, capabilities, shortcuts, viewport size, text scale, and optional fixture/player initialization. Reused the existing `test/support/database_adapter.dart` FFI setup. Updated all fixture consumers and the root widget suite. Full suite: 255 passing; analyzer retains only the existing informational `unawaited_futures` in `webos/flutter/main.dart`.

#### WP-8.2 — High-value missing tests
Prioritised by risk (complexity × missing coverage); these are behaviours, not coverage targets:
1. Route stack transitions incl. Back at root (WP-3.1).
2. `PlaylistsController`: refresh of inactive playlist does not rebind the catalog; delete active playlist activates the next; concurrent refresh is rejected.
3. `CatalogViewState`: switching kind resets group to All; a slow groups response for a previous kind is dropped (generation race).
4. `PagedCollection`: error on page 2 keeps page 1 items; `clear()` during an in-flight fetch drops the response.
5. Redaction helper (WP-1.4) and playlist form validation (WP-5.1).
6. Player controller + lifecycle (Batch 7).
7. Focus/remote navigation (WP-4.6).
- **Skills:** `dart-add-unit-test`, `dart-collect-coverage` (use coverage to *find* untested complex code, not as a target).
- **Implementation notes (2026-10-11):** Added `PagedCollection` tests proving a page-2 failure retains page 1 and can be retried, and `clear()` discards a pending response. Added `CatalogViewState` tests proving kind changes reset group selection and a late groups response cannot replace the newer browse kind or item page; the latter exposed and fixed a stale continuation by generation-guarding the entire browse operation. The remaining listed behaviors are covered by the route-stack, playlist-controller, URL-redaction/form-validation, player/lifecycle, and focus suites added with their owning packages. Full suite: 259 passing; analyzer retains only the existing informational `unawaited_futures` in `webos/flutter/main.dart`.

### Batch 9 — Observability & error handling

#### WP-9.1 — Logging
- **Steps:** inject `AppLogger` everywhere a `debugPrint`/`print` is used in `lib/` (media_kit adapter publishes every state change incl. position ticks — downgrade to state *transitions* only); add `redactUrl` to any logged URL; background-worker `catchError` handlers log at warning level instead of discarding.
- **Acceptance:** `grep -E "\bprint\(|debugPrint\(" lib` → only inside `DebugAppLogger`.
- **Implementation notes (2026-10-11):** `AppDependencies` now retains the injected logger and passes it through `PlatformProfile` to MediaKit and the SQLite catalog/search indexer. The debug hardware-key logger uses `AppLogger`; MediaKit logs only status/buffering transitions, not position/duration ticks. `DebugAppLogger` redacts sensitive URLs in messages, context, errors, and stack traces, and detached indexing failures emit a warning with sanitized details. Acceptance search finds direct console output only in `DebugAppLogger`; the only `catchError` in `lib/` logs a warning. Added logger redaction, playback log-transition, and background-warning tests. Full suite: 263 passing; analyzer retains only the existing informational `unawaited_futures` in `webos/flutter/main.dart`.

#### WP-9.2 — No raw exception text in UI
- **Steps:** `PagedCollection` and `CatalogViewState` store a typed failure (`AppIssue` or enum), not `'$error'`; UI shows a friendly `ErrorView` with Retry (WP-5.2) and logs the raw error.
- **Acceptance:** `grep "'\$error'" lib` → none.
- **Implementation notes (2026-10-11):** Replaced raw page and browse-group exception strings with `CatalogFailure` values. Paged list/grid, Search, and group sidebar map failures to fixed user-safe messages; paging keeps its retry action and the group sidebar retries the active browse query. `PagedCollection` and group loading log sanitized error/stack details through injected `AppLogger`. Tests verify exception details stay out of the UI, page retries remain available, and group failures can be retried; `grep "'\$error'" lib` returns no matches. Full suite: 264 passing; analyzer retains only the existing informational `unawaited_futures` in `webos/flutter/main.dart`.

---

## 8. Metrics (snapshot 2026-10-03)

Measured with PowerShell `Measure-Object -Line` (counts **non-blank** lines) and `flutter analyze`. Complexity values are manual estimates (decision points + 1) and labelled approximate.

| Metric | Value |
|--------|-------|
| `flutter analyze` | No issues found after WP-0.2 |
| Largest files (non-blank lines) | `sqlite_catalog_repository.dart` 3,413 · `storage_migrations.dart` 826 · `app_controller.dart` 766 · `settings_repository.dart` 641 · `settings_screen.dart` 624 · `catalog_importer_warm.dart` 564 · `catalog_importer.dart` 526 · `catalog_screen.dart` 494 |
| Platform/build checks outside a platform module | 5 files (`main.dart`, `app.dart`, `catalog_screen.dart`, `playback_adapter.dart`, `database_adapter.dart`) |
| `Focus`/`Shortcuts`/`Actions`/`LogicalKeyboardKey` usages in `lib/` | 0 |
| `Semantics` usages in `lib/` | 0 |
| Test files | 16 (+1 benchmark entry); widget tests: 1 file, 5 tests; last recorded full suite: 119 passing |
| Duplicated tile implementations | 6 |
| Approx. cyclomatic complexity | `AppController.goBack` ≈ 14 · `AppController.loadPlaylist` ≈ 12 · `_PlaylistEditorDialogState.build` ≈ 10 · `SqliteCatalogRepository.load` ≈ 8 |
| Import performance (measured, Windows debug/JIT, from repo notes) | 500k items: cold ≈ 180 s, warm identical ≈ 62 s, 5 % churn ≈ 73 s; device numbers pending |

CRAP-style hotspots (high complexity × low direct test coverage): `AppController.goBack`/`loadPlaylist`/`refreshPlaylist` (only exercised indirectly by widget tests), `CatalogViewState.showItems`/`_loadBrowseGroups` (one widget test), `_PlaylistEditorDialogState` validation (untested). The import pipeline is complex but well tested — not a hotspot.

---

## 9. Open decisions requiring a human

Agents must not resolve these on their own. Record the answer in `docs/decisions.md` and reference it here.

| ID | Question | Options | Recommendation |
|----|----------|---------|----------------|
| D-1 | Navigation mechanism | **A.** Hand-rolled `sealed AppRoute` stack + `Navigator.pages` (no new dependency). **B.** `go_router` (URL-based; adds dependency; deep links not needed on TV). | **Resolved 2026-10-05: A**, implemented in WP-3.1. |
| D-2 | May legacy (v1–v7) catalog tables and code be removed, and is losing legacy-only user data (favorites/history keyed to `media_items`) acceptable? There is no favorites/history UI today. | Remove + drop tables in v11 / remove code but keep tables / keep both | Remove code; drop tables in v11 |
| D-3 | Secret storage backend per platform | `flutter_secure_storage` (Android/Windows) + LG `flutter_secure_storage_webos`; lazy migration from the file store | **Resolved 2026-10-03**; webOS hardware verification pending |
| D-4 | Android playback backend | `video_player` (shared with webOS, ExoPlayer) / `media_kit` (shared with desktop, bigger APK) | **Resolved 2026-10-03: `video_player`**, selected during WP-1.6 implementation |
| D-5 | Do we need explicit Android TV detection? | `highlightMode` only / detect leanback feature via `device_info_plus` or a method channel | `highlightMode` only until a feature needs more |
| D-6 | webOS entry: keep `--dart-define=IPTV_WEBOS=true` or a separate `lib/main_webos.dart` target | define / separate target (requires verifying `flutter-webos build -t`) | Keep the define; read it only in `lib/platform/` |
| D-7 | Player Back and background viewing | Stop on exit / in-app mini player / mini player plus supported system PiP | OPEN: retain stop-on-exit during Batch 4; decide separately before session/lifecycle changes. |
| D-8 | Catalog initial group and activation destinations | First group, direct Live playback; other destinations preserved | PARTIALLY RESOLVED: first-group entry and direct Live approved; resume/history remains a separate decision. |
| D-9 | Visual palette and light-theme scope | Extract current dark theme / adopt Kanal palette / adopt palette plus light variant | OPEN: current-theme extraction is unblocked; visual redesign/light-theme delivery needs approval. |
| D-10 | Adaptive navigation composition | Compact four bottom destinations plus Search/Settings, medium adaptive rail, expanded labeled rail / alternative composition | RESOLVED (2026-10-09): approved documented recommendation; implemented in WP-4.7. |

---

## 10. AGENTS.md outline

WP-0.1 creates `AGENTS.md` with these sections (keep each short; link to docs instead of copying):

1. **Product in one paragraph** — TV-first IPTV client; targets Android (phone + TV), Windows, LG webOS; Linux is dev-only.
2. **Commands** — `flutter analyze`, `flutter test`, benchmark command, webOS build/deploy scripts in `tool/`, VS Code tasks; Windows host needs WSL2/devcontainer for webOS builds.
3. **Architecture rules** — the table and platform rule from [§5](#5-architecture-rules-the-contract); "the architecture test is the source of truth".
4. **Platform rules** — only `lib/platform/` knows the platform; webOS reports a Linux-like `TargetPlatform`, so it is detected via `IPTV_WEBOS`; never assume a plugin supports webOS — check the watch-list in [§6.5](#65-dependencyplatform-compatibility-watch-list).
5. **TV rules** — every interactive widget must be reachable and activatable with arrows + Select; Back must always work; focus must be visible in `traditional` highlight mode; add a key-event widget test for navigation changes.
6. **Data rules** — UI never holds the whole catalog (use `CatalogQueryService` pages); never edit an existing migration, add a new one; catalog IDs/hashes are stable identities (see `catalog_hash.dart`); WAL must stay disabled (measured regression).
7. **Security rules** — never render/log credential-bearing URLs; use `redactUrl`; secrets only through `PlaylistSecretStore`.
8. **State rules** — `ChangeNotifier` controllers with constructor injection; no new state-management or DI packages; no `freezed`/`get_it`.
9. **Testing rules** — fakes in `test/support/`; FakeAsync gotcha; background DB work vs `tearDown`; native-assets lock cleanup command.
10. **Workflow** — pick a WP from `docs/architecture-code-improvements.md`, update its status, one WP per change.
