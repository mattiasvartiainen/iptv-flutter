# Platform Facts & Decisions Log

This file captures what has been verified about the `flutter-webos` platform and the engineering
decisions that must be made before or during the first build. Update an entry's status when it is
resolved, and reflect the resolution in the affected document.

Legend: ✅ resolved · 🔶 open · 🔬 needs a hardware/tooling spike

**Authority:** This log mixes original design questions with later verified
decisions. Current implementation and boundaries are documented in
[architecture.md](architecture.md); [work-package status](architecture-code-improvements.md)
records delivery. The [docs index](README.md) identifies superseded scaffold
plans. A resolved design choice is not proof of hardware validation.

## Verified facts

- **Target baseline:** webOS 26 "Re:New" or newer. ✅
- **Build host:** Ubuntu 22.04 / 24.04 / 26.04 only; Windows host must use WSL2 or a Docker DevContainer. ✅
- **Toolchain:** `flutter-webos` SDK (Flutter 3.38.10 / Dart 3.10.9), webOS NDK, `ares` CLI ≥ 3.2.4. ✅
- **Playback plugins:** `video_player_webos` (standard `video_player` API), `video_player_drm` (separate API with embedded track selection and optional DRM). The approved player slice selects the latter on LG, without a custom HLS engine. ✅
- **Persistence plugins:** `shared_preferences_webos`, `flutter_secure_storage_webos`, `sqflite_webos`, `path_provider_webos`. ✅
- **Network/system plugins:** `connectivity_plus_webos`, `webos_service_bridge` (Luna Service, ACG-gated). ✅
- **Remote input:** no dedicated remote-key plugin; handled via Flutter focus + hardware key events. ✅

## Decisions to address

### D1 — HLS playback validation 🔬 (highest risk)
Keep the app-level playback interface stable and run Phase 0 validation in two steps:
1) Linux/desktop spike with the current `media_kit` adapter to validate UI states and telemetry.
2) webOS hardware spike with the dedicated `video_player_drm` adapter for real compatibility.
Run 3–4 representative streams (different codecs, live vs VOD), record startup latency/buffering
behavior/outcome. The user approved `video_player_drm` for embedded audio/subtitle
selection in WP-player-overlay (2026-11-25), including ordinary non-DRM streams.
It is a separate adapter, not a replacement import for standard `video_player`.
Per-stream volume and custom HTTP headers are unsupported on LG and must not be
advertised. Native-plane rendering requires a transparent manifest/player
surface. Codec/FPS values unavailable from LG remain absent. DRM licence flows
are not added by this slice; representative playback, track switching and
native-plane compositing still require the supported Linux/webOS toolchain and TV.
The pinned LG sources emit stream URLs through their native logger. The
supported build wrapper therefore verifies and patches that sink in a private
build cache, and only then enables the adapter's safe-build marker. Bypassing
the wrapper intentionally disables playback rather than exposing credentials.
Do not manually set `IPTV_WEBOS_SAFE_NATIVE_LOGS`; use `tool/build-webos.sh`.
The old `video_player_webos` dependency is removed to avoid competing native
registrations. Safe Dart-side status/error reporting is retained.
- Affects: [architecture.md](architecture.md) §8, [implementation-plan.md](implementation-plan.md) Phase 0/6.

### D2 — Desktop playback adapter ✅
`video_player_webos` does not run on the Linux desktop target. Keep a desktop adapter behind the same
interface for Linux/Windows development. Current implementation uses `media_kit`; only revisit this
choice if concrete stream compatibility failures appear. Reserve `vlc` as a future backend option
without adding it to the current implementation.
- Affects: [architecture.md](architecture.md) §8.

### D3 — Credential storage split ✅
Use `flutter_secure_storage` on Android/Windows and the LG
`flutter_secure_storage_webos` implementation on webOS. The webOS plugin requires the
`securitykey.operation` ACG and targets webOS 26+. Its documented implementation encrypts data
with AES-256-CBC and persists it in a local SQLite database; this still requires verification on
target hardware. Migrate existing JSON-file playlist secrets lazily on first read, deleting each
legacy file only after the secure write succeeds. Settings and last navigation context remain
separate preferences. Never log or render the credential-bearing URL.
- Affects: [architecture.md](architecture.md) §7, PRD non-functional requirements.

### D4 — Catalog cache strategy (historical question; implementation superseded)
Historical initial-MVP question, superseded for engineering implementation by
the production v9 cached catalog and paged browsing. See the
[catalog pipeline](architecture.md#5-playlist-pipeline) and work-package status.
The old question is not a gate to reintroduce full-playlist parsing/UI state.
Any new startup/refresh product policy still needs separately approved work.
- Affects: [architecture.md](architecture.md) §4/§7, [implementation-plan.md](implementation-plan.md) Phase 7.

Playlist settings follow-up (2026-12-17): New playlists default to a three-day
refresh interval; existing playlist intervals are preserved. When normally
loading a playlist, refresh it first if its interval is due. Hidden groups and
their contents are excluded from browsing, Search and Favourites. Group visibility
changes are saved immediately and are not reverted when the editor is cancelled.
For existing playlists, update-interval changes also save immediately; source
edits still use Save. New playlists and their chosen intervals require Save.

Connection-feedback follow-up (2026-12-20): the user approved a bounded
background HTTP check of the active playlist at startup, without delaying
Home. It does not replace scheduled refreshes or prove stream playback.
Show safe, actionable connection/EPG errors and keep cached content usable
after failed automatic refresh. Newly added enabled playlists are imported
immediately; adding another playlist does not replace the active selection.

Startup refresh follow-up (2026-12-23): provide an **Every startup** interval
per playlist. At startup refresh the active playlist only; other playlists with
this option refresh when selected in that session. Preserve cached content on
failure and allow retry.

Import priority follow-up (2026-12-23): Prioritize separate Xtream sections and
lazy episode loading before revisiting bounded-memory optimization. Discard the
unfinished staging prototype; its Windows synthetic timing and memory results
do not establish LG behavior.

Xtream URL follow-up (2026-12-23): Use section imports for verified standard
Xtream playlist URLs; keep customized URLs on M3U so provider-specific options
are not silently ignored.

### D5 — Off-main-thread parsing (historical proposal; implemented)
Historical initial-MVP proposal, implemented as worker download/incremental
parsing with bounded backpressure and application-owned staging/reconciliation.
Database access from a worker isolate is not assumed. Cancellation/recovery
and last-good-catalog behavior are covered by the production pipeline tests;
real TV memory/frame responsiveness still need measurement.
- Affects: [architecture.md](architecture.md) §5.

### D6 — Remote key & focus validation 🔬
Confirm webOS remote keys (arrows, OK, Back, color keys, media keys) map into Flutter
`HardwareKeyboard`/focus on hardware. Build focus on `FocusTraversalGroup` + `Shortcuts`/`Actions`.
- Affects: [architecture.md](architecture.md) §9, [implementation-plan.md](implementation-plan.md) Phase 0/2.
- WP-4.3 common key mapping and opt-in debug key logging are implemented. LG-specific key values
  remain pending capture on the target TV; do not add a platform override until observed.
- 2026-10-16: Reproduced empty Home leaving primary focus on a route scope rather than a
  control. WP-4.4a adds shared page focus recovery at mount, after focus loss, and on foreground
  return, while preserving active controls and modal focus. Widget regressions pass; this does
  not establish whether the reported LG remote keys reach Flutter. Retest a new webOS build
  using D-pad/OK from cold launch, pointer-to-key switching, Back, and return from system UI.
  If keys still do nothing, enable Display verbose information in a debug build and inspect
  `hardware_key` numeric logical/physical IDs. No records means the native input path needs
  investigation; unexpected IDs require captured values before a profile override is added.
  LG's System UI Visibility guide describes web-app DOM events, not APIs to add directly to
  this native Flutter entry point: https://webostv.developer.lge.com/develop/guides/system-ui-visibility

### D7 — State management approach ✅
Use a single injectable `ChangeNotifier` application controller for the MVP.
Reconsider a state-management package only if the app grows beyond this simple state model.

### D8 — Relaunch policy vs manifest 🔶
`webos/meta/appinfo.json` currently sets `handlesRelaunch: true`, but the architecture recommends the
simplest relaunch config unless there is a concrete background-before-foreground need. Decide the
policy and align the manifest.
- Affects: [architecture.md](architecture.md) §10, `webos/meta/appinfo.json`.

### D9 — App manifest identity 🔶
The Bubo scope below updates the display title in `webos/meta/appinfo.json` to
"Bubo IPTV Player". The existing `com.flutter.app.iptv-flutter` ID is preserved
to retain user data. Vendor "LG Electronics" and launcher artwork still need a
separate packaging decision; no new vendor or package identity is inferred.
- Affects: `webos/meta/appinfo.json`.

### D10 — Rendering backend 🔶
Default is Skia. Evaluate enabling Impeller via `webos/meta/flutter-conf.json` as a performance lever
during on-device testing; not a day-one change.
- Affects: `webos/meta/flutter-conf.json`.

### LG webOS remote UX (2026-11-28)

The user approved larger LG remote-first text and controls, full-page playlist
entry/pairing/track selection, inline group and delete choices, and consuming
system Back instead of allowing the TV to offer app exit from the root. The
webOS profile uses a 1.35 scale while preserving the operating-system text
scale. Remote workflows must not use modal dialogs; Back collapses inline
choices before navigating a route. The scale, focus model, root Back behavior,
and native key delivery still require LG TV validation.

## Architecture Work Package Decisions

### Bubo branding and appearance (2026-12-18)

The user approved the Bubo IPTV Player display name, supplied owl artwork in
`images/1000021379.jpg`, top-left desktop branding with centered navigation
when space permits, and three restrained dark themes: Midnight (navy/cyan,
default), Twilight (plum/violet) and Graphite (charcoal/teal). Theme selection
is inline in Settings and saved automatically. Distinguish groups, channels
and programme data using semantic surfaces, borders and subtle gradients.
Preserve focus/Back, live playback and the black/transparent video surfaces.
Display-name metadata may change; package IDs, binary names and storage paths
must remain unchanged to preserve installed user data. Native launcher icons
are not replaced by this header-branding slice. This resolves the title part
of D9 only; vendor, package identity and launcher artwork remain separate.

Visual refinement (2026-12-18): keep the canvas almost black rather than
uniformly navy/plum/teal. Use faint accent-to-complementary color shading in
the browsing background and desktop header. This is a static gradient, not
an animated background, and never an overlay on the video surface.

Build-output follow-up (2026-12-18): the user requested `bubo_iptv.exe` on
Windows and matching names on other operating systems. This supersedes the
binary-name restriction above: use `bubo_iptv` for Linux and the webOS native
executable as well. Keep package/application IDs, Windows company/product
metadata used for data paths, Linux GTK application ID and storage locations
unchanged. Android APK/AAB and webOS IPK filenames retain platform conventions;
this is not an application-ID or Dart-package rename.

Pre-release branding follow-up (2026-12-25): use Smulsoft in Windows
executable and installer metadata, and `com.smulsoft.buboiptv` for Linux GTK.
No migration is needed for unpublished test builds. Windows credentials and
telemetry settings under the old publisher are not migrated; the installer
AppId and installed SQLite path are unchanged. Bubo's own code uses MIT;
bundled third-party components retain their respective terms.

Windows icon follow-up (2026-12-18): the user approved using the supplied
Bubo owl for the Windows executable icon. Replace the existing ICO resource
with multiple resolutions derived from `images/bubo-owl.png`; the native
window uses the same resource. Other platform launcher icons remain unchanged.

Android icon follow-up (2026-12-18): the user approved the same owl as the
phone's launcher icon. Replace the legacy density PNGs and add an adaptive
icon with the owl inside its safe circle on a matching dark background.
Keep the application ID, existing installation data and Android TV banner.

### Content activation and details planning (2026-11-25)

Requested product scope: activating a Live TV channel should open playback
directly; movies should retain a richer Details page with Xtream API metadata
preferred when available; series should show backdrop/information and seasons,
with selected-season episodes below on the same screen. Standard M3U/M3U8
playlists must continue to work without API or external enrichment.

The initial request was for a plan; the follow-up explicitly requests implementing
Xtream movie enrichment and richer movie Details first. The
[updated implementation plan](xtream-and-metadata-implementation-plan.md#9-details-and-interaction)
defines staged delivery, local fallbacks and recommended focus/Back behavior.
It replaces the older proposed Series -> Overview -> Seasons -> Episodes flow
with inline season selection. Episode activation remains Details -> Player
unless separately changed. External-provider choice (TMDB is a candidate),
token ownership/distribution, privacy/opt-in and usage terms remain undecided.
API-native catalog import, Resume/history and EPG are outside this scope.

The movie-only WP-XM-movie vertical slice combines the required movie-scoped
identity, cache/provider and UI prerequisites. It leaves Live/Series navigation
unchanged and uses only the verified playlist's provider, not TMDB or other
external services. Preserve original streams and local identity, fetch metadata
only for selected movies, and keep Play usable independently of enrichment.

### Direct Live activation (2026-11-26)

The follow-up explicitly approves immediate playback on channel activation
without channel Details, only for Live TV. WP-live-activation applies this
across catalog, Home and Search using the resolved item's classification and
the existing PlayerController entry point. Movies and series episodes keep
Details -> Player. Opening the Live section does not autoplay. Existing player
controls/Back, lookup cancellation and paged browsing remain unchanged; no
metadata/API request is needed to start a channel.

The Live catalog now defaults to channel rows and has a separate saved
card/row preference. The existing shared view preference remains in use for
Home, Movies and Series. This does not start playback on focus or entry.

### Desktop Live viewing workspace (2026-12-11)

The 2026-12-16 desktop navigation request supersedes the dropdown and app
navigation placement below: pointer-first windows use top navigation and a
visible group sidebar for Live, Movies and Series. Inline playback and
fullscreen ownership are unchanged.

The user approved immediate Live playback inside the existing pointer-first
Live catalog screen, without navigating to a separate player screen. Keep the
groups dropdown above narrow paged channel rows on the left, and video on the
right. The latest user clarification replaces the initially requested permanent
group sidebar with an always-compact selector. Replace the former large
channel-focus preview rather than displaying both. Preserve the existing app
navigation. Channel information
and an honest programme-guide-unavailable message sit below the video.
The later desktop Xtream EPG request supersedes the deferred Now / Next scope.
The proposed portrait-phone inline player is also explicitly deferred.

Clicking the video or its hover-revealed fullscreen/minimize control toggles
in-app fullscreen without reloading playback. Escape leaves fullscreen first;
existing overlay dismissal and route-exit behavior otherwise remain unchanged.
Channel activation changes the inline session without adding player routes;
leaving its owning catalog route stops playback, including an in-flight load.
Resizing preserves the mounted video and page state; windows below
720 logical pixels wide or 480 high temporarily use the full player surface.
Touch/remote-first Live presentation, Home/Search activation, and movie/episode
playback are unchanged.

### Desktop Xtream Live EPG

The user approved a time-based programme grid for the desktop Live workspace,
with a smaller video above it and channel information beside the video.
For a verified Xtream account, request the per-stream guide for loaded, grouped
channels using account-bound stream identities, falling back to short EPG when
the full per-stream response is unsupported, malformed, too large or empty.
The timeline covers approximately 12 hours before and 36 hours after opening;
the bounded in-memory cache retains at most 512 nearby programmes per stream.
Refresh the guide while the workspace is open and show unavailable or error
states when appropriate. Keep catalog paging, touch/remote layouts, storage
schema and existing secret handling unchanged. Full XMLTV ingestion and
real-provider verification are separate work.

On desktop, programme descriptions appear after a two-second hover and only
an on-air programme activates its preferred channel stream. Enlarge the inline
video to three times its former maximum area when space permits, with playback
controls at its bottom. Fullscreen Back returns to the guide without restarting
playback. Live seek buttons remain disabled until a backend can report that the
particular stream is seekable; backend-wide seek support alone is insufficient.

### Automatic adult-label exclusion (2026-11-26)

The user chose automatic-only filtering: skip adult-labeled groups and
explicitly marked items on Home and initial catalog views; keep explicit group
selection, All and Search available. Future automatic Recently Viewed lists
must use the same policy. This is a conservative label heuristic, not a
complete content classifier or PIN-based parental lock. It does not modify
imported data, hide groups globally, or process playlist URLs.

On catalog re-entry, the last explicit group, All, or Favourites is restored
per playlist and section, including across restarts. Restored results remain
automatically filtered; a saved adult-labeled or missing group falls back to
the first safe group. Selecting a group explicitly remains unfiltered. Home
previews continue to use the first safe group.

### Series overview and enrichment (2026-11-25)
The follow-up "now enrich series" approves WP-XM-series's selected-show Xtream
metadata and local inline overview. Exact category/title candidates are only
suggestions: every imported episode must match a verified account-bound
`/series/` identity and belong to the selected provider show. Ambiguous or
unmatched shows retain local browsing; do not guess or crawl unrelated details.
Provider episodes never create local playable items. The typed overview owns
selection/paging; legacy Seasons/Episodes routes remain compatibility cases,
not the normal entry flow. Native provider/remote checks remain pending.

### Catalog sorting (2026-11-25)
User-approved scope: Live TV defaults to provider playlist order, with an explicit
Playlist order / Alphabetical (A-Z) toggle beside the list/card-view control.
Each activation switches directly to the other order. The icon shows the current
order (numbered list for playlist order, A-Z for alphabetical); the tooltip names
the current order and the next action. This replaces the initially implemented
menu at the user's request.
The toggle is icon-only on compact and wide layouts. Movies and Series also
support the toggle, retaining alphabetical order as their default. Remember an
independent choice for each section and playlist across groups and restarts.
Series playlist order is the earliest episode appearance; update affected series
ordinals on reorder-only refreshes without rebuilding unchanged series.
Apply it to both All
and selected-group pages through `CatalogQueryService`; changing sort resets
paging and scroll position. Preserve welcome entries and channel variants.
Group ordering, Home previews, Search relevance, and numeric
season/episode ordering remain unchanged. Use existing `items.ord` and catalog
indexes and `series_v8.ord`. Append-only migration v13 repairs previously stale
series ordinals from cached episode positions and adds indexed group/playlist
source-order reads; no reimport is required.

### Aspire Diagnostics (2026-11-01)
User-approved direct OTLP/HTTP export of structured logs, traces and operation
metrics to a configurable standalone Aspire dashboard, focused on playlist
download/import and database access. Disabled by default; build defaults and
independent runtime settings support TV troubleshooting without rebuilding for
address changes. Use the existing injected logger and an injected telemetry
contract. Preserve local logging, platform boundaries, database migrations and
import semantics. Export only allowlisted metadata; no raw URLs, SQL data,
exception messages or credentials. API keys use the platform secret store.
Windows export is verified; webOS hardware and large-playlist overhead remain
acceptance gates. Details and limits: [telemetry.md](telemetry.md).

### Verbose playlist diagnostics (2026-10-16)
For TV development, the existing Display verbose information setting permits exception details
and stack traces for playlist add/edit/save and manual refresh failures. Show save details inside
the editor and refresh details in Settings, with bounded, keyboard-scrollable output. Preserve
original worker or wrapped exception stacks when available. Verbose mode does not permit exposing
credential-bearing URLs: apply the shared redaction helper before retaining diagnostic strings.
Normal mode keeps friendly errors only. This is a temporary, explicitly requested exception to
WP-9.2's default UI policy, available in release builds for on-TV investigation; revisit before
production launch. LG hardware display and remote validation remain pending.

### Playlist-owned failures (2026-11-25)
Show playlist import/refresh failures inline within the affected playlist card,
below its details/actions. Keep other playlists' errors when one is retried.
Clear the affected error on retry, successful source save, or deletion. Keep
editor save failures inside the editor and use section-level messages when no
card owns the failure; do not open an automatic global error modal or move focus.
Use the shared playlist issue mapper for friendly text and structured HTTP
status classification. HTTP 511 suggests network sign-in but does not prove a
captive portal or invalid playlist credentials. Existing Refresh is the retry
action; technical details remain behind the verbose preference. These errors
are session state, not a new database persistence feature.

### D-1 — Navigation mechanism ✅
Use a hand-rolled sealed `AppRoute` hierarchy and `NavigationController` rendered through
`Navigator.pages`. Keep Home as the root; top-level section navigation resets to Home and pushes the
selected section, while nested details/player/settings routes preserve their exact parent context.
- Affects: WP-3.1 in [architecture-code-improvements.md](architecture-code-improvements.md).

### D-7 - Player Back and background viewing (RESOLVED 2026-10-11)
Keep stop-on-route-exit. When the app is hidden or paused, pause VOD and resume it only if it was
playing before backgrounding and the same player route/session is still active; stop live streams and
do not resume them. Mini-player and system PiP are deferred to separately scoped work that defines
backend capabilities, explicit close behavior, and platform integration. Only one stream may play at
a time.

### D-8 - Catalog entry and activation behavior (partially resolved)
The user approved direct Live activation. Home previews use the first safe
visible group in playlist order. Catalog entry restores the last selected group
per section and playlist, falling back to the first safe group when necessary;
users can still choose All or any other group. Restored results are subject to
automatic adult filtering. Item sort preferences remain independent. The
approved continuity policy below retains the current Home initial focus and
routes Continue Watching through Details.

Home personalization (2026-12-18): With no saved playlists, show a prominent
Add playlist action opening the existing editor. Keep the existing first-safe-
group previews once a playlist is present. Live cards show the name on the
left, logo on the right, and available programme information underneath.
Collapse equal non-empty Live grouping keys, retaining the first preview.
Movie/series artwork fills the card; reveal metadata on hover or keyboard/
remote focus, keeping metadata visible without hover support or artwork.
Show Recent above the other rows only when visible history exists. A
successful Live playback start records history once per session, including
inline playback; this does not add Live to VOD progress or Continue Watching.
Recent also reuses existing movie history and respects hidden/adult filtering.

Home Recent follow-up: Add Recent groups to Live, Movies and Series. Combine
up to three of each type on Home, ordered newest first by viewing date. Keep
one card per series, opening its overview rather than an individual episode.
Episode starts enter Recent without enabling episode progress/resume. Home
Live cards now place the logo left and text right. Resolve missing Home
movie/series posters using the existing provider metadata caches; sources
without supported metadata or posters retain the fallback.

### D-11 - Viewing continuity policy (APPROVED 2026-11-27; not yet implemented)

The user approved the following policy for DE-11 through DE-18:

- Record a VOD item as watched after 30 seconds of actual playback, not merely
  seeking. Checkpoint progress every 15 seconds and on pause, background, or
  exit. Exclude Live from this continuity history and progress.
- Offer Resume from 30 seconds onward when seeking is supported and the saved
  position is valid. Mark an item complete when playback ends or reaches 90%
  of a known duration during playback. Seeking near the end alone does not
  mark completion; reaching the threshold during subsequent playback does.
  When duration is unknown, allow Resume when seeking is supported and mark
  complete only on an end event. Unsupported or invalid saved positions offer
  Start Over only.
- Keep completed items in recent history, but remove them from Continue
  Watching. Details offers Resume and Start Over where resumable; Home's
  Continue Watching opens Details. A failed Resume remains retryable; Start
  Over explicitly resets the saved position.
- Retain current Home initial-focus behavior and first-visible-group defaults.
  Only in-progress episodes appear in Continue Watching, with at most the most
  recently watched episode per series. Do not start the next episode
  automatically.
- Scope records to the active playlist and current profile (the default
  profile until profile switching exists). Retain history until explicitly
  cleared, exclude hidden groups from automatic views, and provide both
  per-item removal and a clear-history action. Clearing history also clears
  associated progress in that scope.

Approved scenarios: a 20-second viewing is not added; watching past 30 seconds
offers Resume; an ended movie remains in history but not Continue Watching;
seeking near the end without playing does not mark it complete. Preserve D-7:
route exit stops playback and background behavior remains unchanged. This
decision approves the policy, not completion of its implementation.

Movie continuity follow-up (2026-12-18): The user requested a movie-details
progress bar, an In progress label in movie lists, a Resume/Start from
beginning choice, and a Continue Watching group that opens movie Details.
Movies become eligible after 30 seconds of actual playback and are considered
complete after playback reaches 98%. If duration is unknown and the player
cannot reliably confirm the end, retain the movie in Continue Watching until
the user removes it. The user subsequently confirmed the 30-second threshold
and approved enabling movie continuity on all platforms. It uses observed
playback and the 98% threshold without inferring natural end. This does not
establish native event attribution or validation on Android or webOS.

Subtitle preferences (2026-12-18): The user approved automatic subtitle
selection enabled by default for movies and series, excluding Live. Try the
preferred language first, then the last manually selected language; if neither
is present, use Off. Disabling "Automatically use subtitle" starts subsequent
playback with subtitles off without preventing manual selection. Settings save
immediately. Remember languages, not per-resource track IDs. A manual selection
overrides automatic selection for the current playback session. Choosing Off
clears the last-used language; an explicit preferred language still takes
precedence next time.

### D-9 - Palette and theme scope (RESOLVED 2026-12-18)
The Bubo branding scope above approves three saved dark presets: Midnight,
Twilight and Graphite. Use semantic Material surfaces and the existing fonts;
neither the Kanal palette nor a light theme is adopted. The earlier WP-4.1
scope only extracted the then-current dark tokens.

### D-10 - Adaptive navigation composition (RESOLVED 2026-10-09)
Approved composition: compact four bottom destinations (Home, Live, Movies, Series) with Search and
Settings reachable from the app bar; medium adaptive rail with compact fallback; expanded labeled
rail. Layout uses constraints, interaction uses capabilities/current input, and distant-viewing
density is not inferred from window width or keyboard input alone. Implemented in WP-4.7.
See [Cross-Device Design Contract](design-guidelines.md) for accessibility rules and test matrix.

### Keyboard And Remote Traversal (2026-10-16)
- Adopted the updated [design contract](design-guidelines.md): desktop Tab/Shift+Tab and TV
  D-pad navigation are required alongside efficient mouse and touch operation. Android phones
  remain touch-first without disabling external keyboard or assistive input; Android TV remains
  remote-first. Layout selection stays constraint-based.
- Reproduced a Tab trap in the nested shell content scope. Its Tab and directional edges now
  defer to the parent page scope; only whole pages and active modals form closed Tab cycles.
- Regression tests establish compact toolbar/bottom-nav reachability, content/rail return,
  reversible Tab boundary, and Windows/Linux simulated keyboard-only Settings/editor journeys.
  Other journey coverage and hardware/screen-reader checks must be tracked independently.

### WP-4.3 — Root key map
- Common Select/Enter/game-button activation, Back, media, seek, and channel-step mappings are
  registered at the app root. Platform overrides are supplied by `PlatformProfile`.
- webOS hardware values and validation are pending. Use Settings > Display verbose information in a
  debug build to log numeric logical/physical key IDs without logging typed characters.
