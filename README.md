# Bubo IPTV Player

TV-first Flutter IPTV for Android (phone and TV), Windows and LG webOS.
Linux desktop is a development/testing target. See the
[documentation index](docs/README.md) for current architecture, work packages
and historical reference documents.

Bubo's own code is licensed under the [MIT License](LICENSE). Bundled
third-party components retain their own licenses. In particular, check the
[mpv licensing terms](https://github.com/mpv-player/mpv/blob/master/Copyright)
and the exact binaries' build configuration and dependency licenses before
redistributing the Windows bundles.

Choose **Settings > Appearance** for Midnight (navy/cyan, default), Twilight
(plum/violet), or Graphite (charcoal/teal). The selected theme is saved
automatically. Desktop navigation is centered beside the supplied owl brand
when space permits and remains scrollable in narrow windows. Groups, channels
and programme data use separate subtly shaded surfaces. An almost-black
canvas carries a faint, static accent-to-complementary gradient; it does not
animate or overlay video.

On phones, the Home header places the owl to the left of **Bubo IPTV Player**.
Page-specific titles and Back controls remain unchanged.
Startup shows the owl and loading status until saved playlists and initial Home
previews are ready, instead of briefly showing an empty Home or Add playlist
prompt. When a refresh is due, startup also shows its progress, including the
current Live TV, Movies or Series section for Xtream imports.
Compact touch layouts fit three Home preview cards across; desktop and TV
layouts retain their existing sizing.
Home section titles and **See all** open their catalogs; **Favourites** opens
the corresponding saved favorites.
Home Movies and Series previews follow their last selected catalog groups,
including Favourites and other built-in collections.

The display name is Bubo IPTV Player. Native executables are named
`bubo_iptv.exe` on Windows and `bubo_iptv` on Linux and webOS. Windows uses
Smulsoft as the publisher, and the Linux GTK application ID is
`com.smulsoft.buboiptv`. Windows test builds with the old publisher metadata
stored playlist credentials and telemetry settings under a different publisher
directory; those aren't migrated. The installed database path and installer
AppId are unchanged. Android retains Flutter's standard APK/AAB filenames;
webOS retains its app-ID-based IPK filename.

Android application ID and namespace are `com.smulsoft.buboiptv`, with version
`1.0.0+1`. This replaces the development ID `com.example.iptv_flutter` and
installs as a separate Android app; old test installations' playlists/settings
do not automatically transfer. Release signing still uses the debug key and
must be configured before uploading an AAB to Google Play.

The bundled owl is cropped from the supplied
[original artwork](images/1000021379.jpg); that source image is unchanged.
Windows embeds the same owl in its executable and native window icons, with
multiple resolutions for Explorer and display scaling.
Android uses the owl for its launcher icon, including adaptive launcher masks.

## Google Play phone listing artwork

Prepared assets, visually approved:

| Asset | Export |
|---|---|
| [App icon](images/google-play/app-icon.png) | 512x512, 32-bit sRGB PNG, under 1024 KB |
| [Feature graphic](images/google-play/feature-graphic.png) | 1024x500, opaque 24-bit sRGB PNG |

Feature graphic alt text: "Bubo IPTV Player: your playlists, your player, with
Live TV, Movies and Series on a blue-purple background."

Four private drafts of Home, Live TV, Movies and Series were captured on an
actual Android phone from the current playlist, as requested, and accepted
for private layout review. They are retained in session storage, not this
repository, and are not approved for public use.
The app-only crops are 1080x2124 opaque 24-bit PNGs, without stretching,
credential-bearing URLs or system notification/navigation bars.

Before upload, replace or obtain permission for third-party titles, logos and
posters, and recapture using a release build without its debug banner.
Do not substitute desktop captures or widget-test goldens.
Google requires 2-8 phone screenshots. These drafts meet its basic dimension,
aspect and file-size limits; they do not meet the recommended 9:16 portrait
format. Aim for four 1080x1920 final captures for recommendation eligibility.

Suggested screenshot alt text:
- Home: "Home with recent items and Live TV previews."
- Live TV: "Live TV browser with group selection and channel logos."
- Movies: "Movies browser with group selection and poster cards."
- Series: "Series browser with show cards and season and episode counts."

See [Google Play preview asset requirements](https://support.google.com/googleplay/android-developer/answer/9866151).
These assets have not been uploaded to Play Console.

## Android screen behavior

Bubo keeps the screen awake while its Android activity is visible, including
Home, browsing and paused playback. Normal device screen timeout applies again
when the app is backgrounded. This does not bypass screen locking or keep the
CPU running in the background, and does not require a wake-lock permission.
Leaving the app open can increase battery use.

## Local mock playlist

[mockdata/](mockdata/) contains 12 fictional Live channels, 18 movies and
9 series. Each series has 2 seasons with 3 episodes per season: 84 playlist
entries in total. Each section has three groups for testing group navigation.

Movie and series posters combine six original AI-generated cinematic scenes
with fictional titles, taglines and demo credits. The scenes cover space,
mountains, a neon city, a coastal village, a mysterious forest and a sunny
street; no existing film posters, characters or commercial logos were used.
The source sheet is retained in [mockdata/artwork/](mockdata/artwork/) so the
portrait posters can be regenerated without another image-generation request.

All entries reuse three 15-second silent H.264/AAC test clips. Distinct query
parameters give the entries independent stream URLs while serving the same
files. Playback shows the original test cards, not a separate film for each
poster. The Live stream is finite HLS, not a continuous broadcast. These files
are for local testing/screenshots and are not bundled with the app.

From the repository root, start the HTTP server:

```powershell
python -m http.server 8766 --bind 127.0.0.1 --directory mockdata
```

Add a new playlist named **Bubo Demo (local)** using:
`http://127.0.0.1:8766/playlist.m3u`. Do not replace your real playlist.
If **Bubo Demo (local)** is already saved, refresh that playlist to load the
expanded catalog, then select it and choose the new groups.
Artwork URLs include a content revision so regenerated posters do not reuse
outdated cached images.

For a USB-connected Android phone, forward the local server first:

```powershell
& "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" reverse tcp:8766 tcp:8766
```

Keep the server running and the phone connected while browsing or playing
the fixture. The playlist and its image/media URLs use the fixed port 8766.
Stop the server with Ctrl+C; remove the USB forwarding with
`adb reverse --remove tcp:8766`.

To regenerate the playlist, channel logos, portrait posters and clips on
Windows, with FFmpeg in PATH:

```powershell
.\mockdata\generate.ps1
```

## Project layout

Platform detection and backend selection stay in `lib/platform/`.
Shared presentation depends on injected interfaces and available constraints:

```text
lib/
  app.dart
  main.dart
  models/
  app/                 composition, navigation and shortcuts
  features/            screens, widgets and feature controllers
  platform/            identity, profiles and platform-specific adapters
  ui/                  shared widgets, theme and layout tokens
  services/
    playback/          contracts, session boundary and backend implementations
  state/
linux/
windows/
webos/
web/
test/
```

## Development

Run Linux safely in the devcontainer:

```bash
bash tool/run-linux.sh
```

### Validation

After dependencies are available, run the PowerShell script on Windows or
with PowerShell 7 (`pwsh`) on Linux:

```powershell
# Analysis and architecture boundary tests.
./tool/validate.ps1

# Add selected tests; paths can be files or directories.
./tool/validate.ps1 -Tests test/services/playback/playback_session_test.dart

# Required full-suite verification for code changes.
./tool/validate.ps1 -Full

# Optionally check formatting of the files you changed.
./tool/validate.ps1 -Full -FormatPaths lib/features/player/player_controller.dart
```

The script uses `--no-pub`; if dependencies are missing, run `flutter pub get`
first. `-Full` and `-Tests` are mutually exclusive. The script holds an
exclusive workspace lock so its own invocations do not overlap; it cannot
prevent a separately launched Flutter command from running concurrently.
Run other Flutter test commands serially on Windows to avoid native-asset
copy collisions. Analysis and architecture tests alone do not replace the full
suite or target-device validation.

Build Linux release:

```bash
bash tool/build-linux.sh
```

The executable is `build/linux/<architecture>/release/bundle/bubo_iptv`.
Distribute the whole bundle, not just the executable.

On Windows 11, create the missing desktop folders once and build Windows:

```powershell
powershell -ExecutionPolicy Bypass -File tool/bootstrap-platforms.ps1
powershell -ExecutionPolicy Bypass -File tool/build-windows.ps1
```

### Android phone

Enable USB debugging, connect the phone and approve its computer authorization.
List devices, then run on the chosen phone:

```powershell
flutter devices
.\tool\run-android.ps1 -d <device-id>
```

For an ARM64 phone APK without an attached development session:

```powershell
flutter build apk --debug --target-platform android-arm64
flutter install --debug -d <device-id>
```

The APK is `build/app/outputs/flutter-apk/app-debug.apk`. Android uses the
Flutter 3.50.2 template toolchain: Gradle 9.5.0, Android Gradle Plugin 9.3.1
and Kotlin Gradle Plugin 2.4.20, retaining Flutter's legacy Kotlin/DSL
compatibility flags for the current plugin configuration. Do not bypass
Flutter's dependency validation. The pinned secure-storage plugin compiles
against API 36 to satisfy AndroidX metadata checks; its package version and
encryption implementation are unchanged. Keep the application ID unchanged and
update in place; do not uninstall or clear app data to resolve build issues.
If an installed build has a different signing key, resolve that explicitly
before replacing it.

On-device checks should cover touch navigation and Back, portrait/landscape
layouts, saved themes, playlist loading, Live playback, movie seek/resume and
subtitle preferences. VOD pauses in the background and resumes only the same
active session; Live stops. Build/unit-test success alone does not establish
these device behaviors. The app's player controller owns this policy; the
native video plugin's independent pause/resume observer is disabled.

### Home

Without a saved playlist, Home offers a large **Add playlist** button.
After setup, it previews the first safe groups from Live TV, Movies and Series.
Live cards show the logo on the left, channel name on the right and available Now/Next
programme information; duplicate channel IDs appear once per preview group.
Movie and series artwork fills each card, with information revealed on hover
or keyboard/remote focus (always visible on touch-only devices). Missing posters
are requested from supported provider metadata services and reuse their caches.
Some playlists or providers do not supply artwork.

**Recent** appears above these sections after viewing begins, combining up to
three Live channels, three movies and three series, newest watched first.
Each catalog section also has a paged Recent group. Live and episode playback
starts are remembered across restarts, alongside existing movie history.
Each recent series opens its overview; episode progress/resume is unchanged.
Hidden groups and automatically filtered adult labels are excluded.

### Movie continuity

After 30 seconds of playback, movies appear in Continue Watching below
Favourites. Open a movie and choose Play to resume or start from the beginning.
The saved time uses the same minutes-and-seconds or hours-minutes-seconds
format as the player.
Movies with unknown duration remain there until removed. Seeking and completion
still need validation with representative streams and non-Windows devices.
On desktop, Resume reports an error if the saved position cannot be confirmed
within 30 seconds rather than silently starting from the beginning.

### Subtitle preferences

Settings includes **Automatically use subtitle** (on by default) and a
**Preferred subtitle language**. Movies and series try the preferred language,
then the last manually selected language; if neither is available, subtitles
start off. Turn automatic selection off to always start without subtitles.
Manual selection is still available and is remembered for future playback.
Live TV is unchanged. Matching requires language metadata from the stream.

On an ARM64 Windows host, select either native ARM64 or emulated x64 output
with Flutter 3.50.2:

```powershell
.\tool\build-windows.ps1 -Architecture arm64
.\tool\build-windows.ps1 -Architecture x64
```

The executable is `bubo_iptv.exe` in `build\windows\arm64\runner\Release` or
`build\windows\x64\runner\Release`, respectively. Distribute the whole Release
folder, including its DLLs and data, not just the executable. Close running
instances before rebuilding. Without `-Architecture`,
Flutter chooses the host architecture or honors an existing `FLUTTER_HOST_ARCH`.
The wrapper uses Flutter from `PATH`;
use `-FlutterSdkPath <sdk-directory>` or `IPTV_WINDOWS_FLUTTER_SDK` to select
another SDK. The architecture option temporarily sets Flutter's
`FLUTTER_HOST_ARCH` override and restores its previous value. Cross-building
ARM64 from an x64 host has not been verified.

### Package the Windows installers

Build each release, then compile its per-user installer with Inno Setup 6.3
or newer (adjust the compiler path for a per-user Inno Setup installation):

```powershell
.\tool\build-windows.ps1 -Architecture x64 --build-name=0.0.1 --dart-define=IPTV_WINDOWS_INSTALLER=true
$iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
& $iscc installer\windows\bubo.iss

.\tool\build-windows.ps1 -Architecture arm64 --build-name=0.0.1 --dart-define=IPTV_WINDOWS_INSTALLER=true
& $iscc /DAppArchitecture=arm64 installer\windows\bubo.iss
```

The results are `artifacts\BuboIPTVPlayer-0.0.1-x64.exe` and
`artifacts\BuboIPTVPlayer-0.0.1-arm64.exe`. Both variants share the same
installation identity; use the ARM64 variant on Windows on Arm. Keep `AppId`
stable across releases and pass the same version to Flutter's `--build-name`
and Inno Setup's `/DAppVersion=...` when changing the Windows release version.
This leaves the shared version in `pubspec.yaml` unchanged. The installer build
flag keeps the database under `%LOCALAPPDATA%\Bubo IPTV Player` regardless of
the launch directory. Uninstalling doesn't remove it. Existing databases from
development or portable runs are not migrated by the installer.
If Bubo is already installed, rerun Setup and choose **Uninstall**. Setup
asks for confirmation before removing the app and keeps saved app data.
Silent installs still run without this prompt.

To release both variants on GitHub, open **Actions > Release Windows installers >
Run workflow** and enter an unused Windows version, such as `0.0.1`. The
workflow runs Flutter analysis and tests before building x64 and ARM64. If
both builds pass, it verifies the checksums and publishes a GitHub Release
tagged `v<version>` at the tested commit, with both installers and their SHA-256
files. It does not replace a published release or move an existing tag.

WinGet submission is separate. Once the release is publicly downloadable,
[submit a WinGet manifest](https://learn.microsoft.com/en-us/windows/package-manager/package/manifest)
with a separate asset URL and SHA-256 for each architecture (`x64` and `arm64`).
Test on a clean Windows machine without Visual Studio to confirm the required
Microsoft Visual C++ runtime is present or installed as a prerequisite.

The local Windows media-libraries plugin keeps the upstream x64 binaries and
uses pinned, SHA-256-verified ARM64 libmpv and ANGLE archives. Its ARM64 ANGLE
binaries come from [swift-gamedev/angle-prebuilt](https://github.com/swift-gamedev/angle-prebuilt).
No ARM64 JDK is required: the JNI plugin is an Android path-provider dependency
and is disabled for Windows ARM64. Native ARM64 playback still needs testing
with representative streams.

Windows playback tries GPU rendering first, with software rendering as a
fallback if the native renderer cannot initialize GPU rendering. MediaKit
selects video decoding automatically based on the stream and available
hardware. For driver troubleshooting, build or run with
`--dart-define=IPTV_DISABLE_HW_ACCEL=true` to use software rendering instead.

For Windows desktop development with hot reload, run:

```powershell
flutter run -d windows --debug --no-pub
```

Press `r` in the Flutter terminal to hot reload, `R` to hot restart, or `q` to
quit. VS Code also provides the **Run Windows (Debug / Hot Reload)** task and
the **iptv_flutter (Windows Debug)** launch configuration. Release/profile
builds do not support hot reload. The ARM64 video-plugin target restores the
legacy D3D9 enum expected by `media_kit_video` 2.0.1 but removed from the pinned
ANGLE headers; this does not add D3D9 support or change D3D11-first selection.

Leading/trailing whitespace in entered playlist URLs and Xtream server addresses
is trimmed before verification and saving; URL contents and passwords are preserved.
New enabled playlists are downloaded immediately after saving, including
through phone pairing. A failed first update keeps the saved playlist and
shows a safe error; retry from Settings rather than adding it again. Adding
another playlist does not switch away from the currently active one.
Import and refresh progress appears without enabling verbose diagnostics.
Item counts describe the current phase; search indexing continues in the
background after the catalog is published.

Verified Xtream Codes sources and standard Xtream playlist URLs with the API
enabled import Live TV, Movies and Series separately. URL sources must use
`get.php` with only username, password, optional `type=m3u` or `m3u_plus`, and
an explicit `output=ts` or `output=m3u8`. URLs with custom parameters or an
unspecified/unsupported output keep the M3U importer to preserve provider
options.
Episodes load when a series is opened and remain cached for offline use.
If a section's API fails, the app tries that section from the M3U playlist;
other successfully imported sections are retained. Other playlist types keep
the existing M3U importer.

Imports fail if the response is empty, contains detected invalid or incomplete
entries, or is an explicitly partial HTTP response. A failed refresh keeps the
previous affected section; an Xtream first import can retain other successful
sections if one section fails. This strict policy
can reject providers with malformed entries that were previously skipped.
A valid-looking response cut short exactly between entries cannot reliably be
distinguished from an intentional removal.
On refresh, a provider's strong ETag can avoid downloading and reimporting an
unchanged playlist. Providers without a usable validator, redirected sources,
and changed or failed imports use the normal full refresh instead. Existing
catalogs must complete one full refresh before this optimization can apply.

At startup, a short background HTTP check of the active playlist reports
connection problems without delaying Home or consuming the playlist body.
API-enabled Xtream sources use the small account-verification request; other
sources use HEAD, falling back to response headers from GET if HEAD is unsupported.
It checks the response, not whether every channel plays. Normal scheduled
refreshes still apply; if an automatic update fails, cached content remains
available with a visible warning and **Retry playlist / Playlist settings**
actions. Live EPG failures show user-friendly connection, account, timeout
or provider errors with Retry. Credential-bearing URLs are never displayed.
In each playlist's **Update interval**, **Every startup** refreshes the active
playlist when the app starts. Other playlists using this setting refresh when
first selected in that app session; a failed refresh can be retried.
For existing playlists, interval changes save immediately, even if the editor
is cancelled. Source edits and new playlists still require **Save**.
Verified Xtream playlists also have an **Update TV guide** action on their
Settings card. Guide updates run separately in the background after a successful
playlist import, and the desktop Live guide shows their progress without
blocking browsing. A failed guide update does not replace existing guide data;
the existing per-stream EPG remains a fallback. Provider and device
compatibility and performance still need real-world validation.

If x64 compilation reports an invalid Dart kernel format after switching
architectures, the Flutter SDK may have stale x64 artifacts. Repair those
artifacts once, then retry:

```powershell
$previousHostArch = $env:FLUTTER_HOST_ARCH
$env:FLUTTER_HOST_ARCH = 'x64'
flutter precache --windows --no-universal --force
$env:FLUTTER_HOST_ARCH = $previousHostArch
```

If the build reports `Building native assets failed`, run
`flutter build windows --release -v` to see the underlying error. Flutter may
select an incomplete MSVC toolset directory left by a Visual Studio update,
even when `flutter doctor` succeeds. If the verbose output reports missing
`cl.exe`, `link.exe`, or `lib.exe`, use Visual Studio Installer to repair the
C++ desktop build tools or remove the incomplete toolset component, then retry.

## webOS packaging and deployment

Run these commands inside the Linux devcontainer. The build wrapper automatically sets
`IPTV_WEBOS=true`, requires Node.js 20 or newer on `PATH`, and writes an IPK under
`build/webos/`:

```bash
bash tool/build-webos.sh
bash tool/deploy-webos.sh --device tv
```

The IPK contains the native executable `bubo_iptv`; the application ID stays
`com.flutter.app.iptv-flutter` for upgrades and existing user data.

The device name is registered with the webOS CLI. It can also be supplied through
`WEBOS_DEVICE`. To install without launching:

```bash
bash tool/deploy-webos.sh --device tv --no-launch
```

Use the VS Code tasks for Linux release builds, Windows release builds, webOS debug/release
packaging, and webOS deployment. The webOS target uses the dedicated LG `video_player_drm` adapter.
The supported wrapper verifies and patches pinned native logging before enabling
playback; do not bypass it or manually set the safe-build marker. Real TV
playback, track selection and native-plane compositing still require hardware
validation; a desktop build or mocked-plugin test does not establish them.
