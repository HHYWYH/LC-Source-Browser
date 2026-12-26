<p align="center">
  <img src="docs/assets/app-icon.svg" width="112" alt="Source Browser icon">
</p>

<h1 align="center">Source Browser</h1>

<p align="center">
  Browse every app in the sources added to LiveContainer<br>
  Card list · Category filters · Screenshot details · Installed-app update alerts
</p>

<p align="center">
  <a href="https://github.com/HHYWYH/LC-Source-Browser/releases"><img src="https://img.shields.io/github/v/release/HHYWYH/LC-Source-Browser?style=flat-square" alt="Release"></a>
  <a href="https://github.com/HHYWYH/LC-Source-Browser/releases"><img src="https://img.shields.io/github/downloads/HHYWYH/LC-Source-Browser/total?style=flat-square" alt="Downloads"></a>
  <a href="https://github.com/HHYWYH/LC-Source-Browser/stargazers"><img src="https://img.shields.io/github/stars/HHYWYH/LC-Source-Browser?style=flat-square" alt="Stars"></a>
  <img src="https://img.shields.io/badge/platform-iOS%2016%2B-lightgrey?style=flat-square" alt="Platform">
</p>

<p align="center">
  <a href="https://github.com/HHYWYH/LC-Source-Browser/releases"><strong>Download the latest release</strong></a>
  · UI language follows the system (中文 / English)
  · Tested on iOS 27.2.1–27.3.1
</p>

<p align="center">
  <a href="README.md">中文</a> | English
</p>

<p align="center">
  <img src="docs/assets/screenshot.svg" width="320" alt="Source Browser UI screenshot">
</p>

## Features

- Browse every app in the sources added to LiveContainer, with search, filtering by source and category, sorting, and an "updates only" view; swipe left/right on the list to cycle through categories (Installed / Favorites / All / each category).
- Tap an app to see screenshots, description, latest release notes, version history (per-version release notes expandable), and installed status, and install or update it directly via the primary LiveContainer.
- Automatically compares installed versions, showing a badge and sending a local notification when an update is available; supports favorites and ignoring specific versions, with menu entries to ignore all updates at once or clear all ignores.
- Automatically checks for new versions of Source Browser itself, or check manually from the menu.
- UI language follows the system (中文 / English), and so does the IPA display name (源浏览器 / Source Browser).
- dylib edition only: self-download install — tapping Install downloads on the current page with a ring progress indicator on the button (tap to cancel), then hands off to LiveContainer's official install options for confirmation, without jumping to the App tab first; sources added in the plugin sync to LiveContainer's native Sources page (deleting sources still happens on the native page); the "LC Sources" button can be dragged wherever it's handy.
- History (backup / restore): see the next section.

<p align="center">
  <img src="docs/screenshots/IMG_4425.png" width="200" alt="Top-right menu">
</p>
<p align="center"><sub>Top-right menu: add a source manually, history (backup / restore), clear all ignores, and more</sub></p>

## History (backup / restore)

The menu entry "History (backup / restore)" automatically keeps two kinds of records, so you can restore everything in one tap after switching devices, reinstalling, or losing apps:

- **History sources**: sources you add are recorded automatically (name + URL); "Add all history sources" adds them back one by one and syncs them to the native Sources page.
- **History installs**: an app is recorded automatically once a scan confirms it's installed (tapping install/download alone records nothing; it's recorded when the scan sees it after install), and the record stays after uninstall; "Reinstall missing one by one" downloads and installs them sequentially, waiting for each to finish before sending the next.
- **Backup file**: export/import a compact JSON backup containing only sources + install records (no blacklist); importing clears the blacklist entries for the imported apps so their records restore normally.
- **Blacklist**: deleting a history install record moves it to the history blacklist, and scans won't add it back; swipe left and choose "Remove from blacklist" to restore the record, or "Delete permanently" to return the app to an unrecorded state, as if it had never been installed — if it's currently installed it won't be recorded again until after it's uninstalled, and reinstalling after that records it as a first-time install.
- Both the history installs and history blacklist lists can be collapsed / expanded.

<p align="center">
  <img src="docs/screenshots/IMG_4426.png" width="200" alt="History and history sources">
  <img src="docs/screenshots/IMG_4427.png" width="200" alt="History installs">
  <img src="docs/screenshots/IMG_4428.png" width="200" alt="History blacklist">
</p>
<p align="center"><sub>History: export/import backup, add all history sources, reinstall missing one by one; history installs and history blacklist lists collapse / expand</sub></p>

## Download

Download from [Releases](https://github.com/HHYWYH/LC-Source-Browser/releases) (unsigned, iOS 16+). Two forms with the same core features; self-download install and syncing added sources to the native Sources page are dylib-edition only:

- `LCSourcesPlugin.ipa`: a standalone app, imported into LiveContainer to run. Recommended: launch it in multitask mode in the primary LiveContainer, so tapping "Install / Update" lets the primary instance perform the install.
- `LCSourcesPlugin.dylib`: the plugin edition, overlaying LiveContainer's "Sources" page directly — open the Sources page to browse all apps and check for updates, no separate app to open. Usage below.

See [CHANGELOG.md](CHANGELOG.md) for version notes.

## Using the dylib edition

1. In LiveContainer settings, enable developer mode and turn on "Load tweaks into LiveContainer itself" (`LCLoadTweaksToSelf`), then restart LiveContainer for it to take effect.
2. On the "Tweaks" page, import `LCSourcesPlugin.dylib` (into the global folder) and tap the Sign button in the top-right to sign it — **unsigned, it fails to load with `code signature invalid`**.
3. Switch to the "Sources" page to use it; tap the "LC Sources" button to temporarily hide the overlay and return to LiveContainer's native source management page (delete sources there), then switch to another tab and back to show the overlay again; the button is draggable and its position is remembered. Sources added in the plugin sync to the native Sources page automatically.

The dylib only activates inside the LiveContainer process itself: when globally injected into other guest apps it returns immediately — no UI, no polling, zero overhead. Preferences such as favorites/ignores are stored separately from the IPA edition. The dylib edition has no local notifications or self-update check; updates are indicated by a badge when you enter the Sources page.

## Why both an app and a tweak

LiveContainer tweaks (dylibs) are normally only injected into guest apps, but with developer mode's "Load tweaks into LiveContainer itself" enabled, global plugins also load into the host process — that's what the dylib edition uses to overlay the "Sources" page. The IPA edition doesn't depend on that switch and isn't affected by LiveContainer UI changes, so it's kept as the stable form; both share the same source parsing, installed-app scanning, and update detection code.

- Favorites and ignores: star on the detail page or long-press a card to favorite (filter via "Favorites" in the category row; favorite updates take priority in the list and notifications); on the detail page or via long-press, "Ignore this version" keeps that update out of the updates list and notifications, reminding again when a newer version ships, and the ignore can be cancelled. Favorites, ignores, and sort choice are stored in UserDefaults.
- Version history: the detail page lists every version in the source (version/build/date/size, marking latest and installed), and versions with a download link can be installed directly via the primary LiveContainer, including older versions.

Another plugin by the same author: [LC Advanced Background](https://github.com/HHYWYH/LC-Advanced-Background) — an iOS-style card switcher for LiveContainer multitasking, including long-press window mode.

## How it works

When a guest app runs, LiveContainer sets the `LC_HOME_PATH` environment variable pointing at LiveContainer's original HOME directory. On launch, this app:

1. Scans `$LC_HOME_PATH/Library/Preferences/*.plist` for a plist containing the `LCAltStoreSourceURLs` key and reads the added source URLs (AltStore-style JSON sources). The source list only exists in the primary LiveContainer's preferences; secondary instances (LiveContainer2/3) can't read it, so after each successful read the app caches it in UserDefaults and in the App Group at `LiveContainer/SourceBrowser/sources.json`, and opening it in a secondary instance shows the cached list (the list page notes "source list from last sync"). So open the app once in the primary LiveContainer to sync, and secondary instances will then see the added sources too.
2. Scans `$LC_HOME_PATH/Documents/Applications/*.app/`, reading each bundle's `Info.plist` (`CFBundleIdentifier` / `CFBundleShortVersionString` / `CFBundleVersion`) to build the installed list; if `LCAppInfo.plist` exists and its `LCOrignalBundleIdentifier` (note the original spelling) is non-empty, that's preferred as the Bundle ID, since LiveContainer may have rewritten it. The original ID, CFBundleIdentifier, and folder name (minus the `_<timestamp>` suffix) are all kept as aliases, matched case- and space-insensitively.
3. Source JSON has a disk cache (`Caches/SourceBrowser/sources/`, named by source URL hash, with ETag/Last-Modified metadata): on reopen, the list shows immediately from the last source list and installed cache, then an installed scan and concurrent background refresh run; if a source's content is unchanged (304 or same content hash) the list isn't republished, and with a cache present it's published once at the end of refresh only if something actually changed (without a cache it appears progressively); refresh uses conditional requests with a 10-second timeout, pull-to-refresh forces a fetch, and a source that fails to refresh keeps its cache instead of erroring the whole list. Derived entry fields are precomputed at build time, list filtering/counting is a single derivation pass, and entry building and installed scanning run on background threads. Each source's JSON is fetched concurrently (sources added in LiveContainer as local file paths are also supported) and `apps[]` is parsed (compatible with the `versions[]` array and legacy top-level `version`/`downloadURL` fields, `releaseDate`/`date`/`versionDate` date fields, screenshots as string arrays / object arrays / `{"iphone":[…],"ipad":[…]}` device-grouped formats, and relative URLs resolved against the source URL). Shared apps live in the real App Group's `LiveContainer/Applications`; the app resolves that path through LiveContainer's own interface (`LCSharedUtils appGroupPath`) and scans it — note you can't call `containerURL(forSecurityApplicationGroupIdentifier:)` with a hardcoded group id, since LC's guest hook redirects non-real group ids to an empty directory. Scan results are deduplicated and merged with the private directory, and when an app exists in multiple places the highest version decides update status. When running in the primary instance, the installed list is also cached to the App Group at `LiveContainer/SourceBrowser/installed.json` (overwritten each refresh), so secondary instances that can't read the primary's private directory can fill in from cache; the list page notes when the installed list includes cached data. The top-right menu's "Installed detection diagnostics" shows the resolved App Group path, per-directory scan counts, and the recognized list.
4. Matches source apps to installed apps by Bundle ID and takes the highest version in the source (version comparison: strip the `v` prefix, split on `.`/`-`/`_`, compare numeric segments numerically; equal versions fall back to buildVersion) to decide whether an update is available.
5. Install/update takes two paths: the dylib edition first downloads the IPA itself to a temporary directory (ring progress on the button, tap to cancel), then hands off to LiveContainer via a `file://` deep link — LC skips the download, switches to the App tab, and shows the official replace/install options, so the download never leaves the Sources page; the IPA edition invokes the **primary** LiveContainer via the deep link `livecontainer://install?url=<percent-encoded downloadURL>` — only the primary instance can install/manage apps, secondary instances (`livecontainer2://`/`livecontainer3://`) can only launch apps, and invoking install on them just prompts "manage apps in the primary LiveContainer". Recommended usage: in the primary LiveContainer, long-press this app → launch in Multitask mode; sources are read directly and tapping "Install/Update" lets the primary instance install. Alternatively, open the app once in the primary instance to sync the source list, convert it to a Shared App, and launch it from a secondary LiveContainer (grey icon); tapping install still invokes the primary instance, and private apps' installed status in the secondary instance comes from the cache synced in the primary. If you launch this app normally in the primary LiveContainer, tapping install only prompts to restart to install and doesn't queue anything — clearing it from the background and restarting won't perform the install either, so the deep link can't install; in that case use multitask launch instead, or tap "Download IPA and share to install" on the detail page and choose LiveContainer in the share sheet (or save to the Files app). If invocation fails, an alert explains and lets you copy the download link to install manually; the list page's top-right menu "Install instructions" has the same guidance.

## Building

The project is managed with [XcodeGen](https://github.com/yonaskolb/XcodeGen); the repo contains only `project.yml` and sources, no `.xcodeproj`.

### Option 1: GitHub Actions unsigned IPA (recommended, no Mac needed)

Push this directory to a GitHub repo and `.github/workflows/build-ipa.yml` will, on a macOS runner:

1. `brew install xcodegen` and `xcodegen generate` to generate the project;
2. `xcodebuild -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO` to build;
3. Package the `.app` into `Payload/` to produce the unsigned `LCSourcesPlugin.ipa` and upload it as an artifact.

On success the IPA is uploaded as an artifact (`LCSourcesPlugin-ipa`) and automatically published to GitHub Releases using the version in `project.yml` (tag `v<version>`, notes from `RELEASE_NOTES.md`). You can also trigger it manually via `workflow_dispatch` on the Actions page. Builds auto-trigger only when `project.yml` changes.

### Option 2: Local Mac

```bash
brew install xcodegen
xcodegen generate
open LCSourcesPlugin.xcodeproj   # or build with xcodebuild / run LCSourcesPluginTests
```

Bundle ID is `com.jhon.lcsourcesplugin`; the display name follows the system language (源浏览器 / Source Browser).

## Installing into LiveContainer

1. With the unsigned IPA in hand, open/import it with LiveContainer on your iPhone (long-press the IPA in the Files app → Share → LiveContainer, or tap "+" inside LiveContainer to import).
2. Tap "Source Browser" in LiveContainer to run it. On first launch it requests notification permission (for update alerts); allowing it is recommended.
3. The app automatically reads LiveContainer's added sources and installed apps; pull to refresh.

## First use and fallbacks

If sources or the installed list can't be read automatically (e.g. not running inside LiveContainer, or an LC version changed the directory layout):

- Tap "+" in the top-right → "Choose LiveContainer folder" and manually pick LiveContainer's Documents folder (or the `Applications` folder directly, or the HOME directory — the app locates `Applications` automatically). The choice persists via a security-scoped bookmark and is restored on next launch.
- Tap "+" in the top-right → "Add source URL manually" and paste any AltStore-style source JSON URL. Manual sources merge and deduplicate with LiveContainer's sources and can be removed from the same menu.

The repo includes a `sample-source.json` example source (one `versions[]`-format app + one legacy-format app); host it and add it manually to verify parsing.

## Update alert mechanism and limits

- Check timing: sources are re-fetched and compared on app launch, pull-to-refresh, and manual refresh; returning to the foreground immediately rescans the installed list and re-matches (source re-fetching still has a 60-second throttle). After tapping install/update in the app (including "Download IPA and share to install"), installed status is rescanned several times over about 60 seconds, and a completed install drops out of the updates list automatically without manual refresh.
- Local notifications: newly discovered updates notify via `UNUserNotificationCenter`; already-alerted `bundleId + new version + build number` combinations are recorded in UserDefaults and won't alert again.
- Background checks: a `BGAppRefreshTask` is registered (identifier `com.jhon.lcsourcesplugin.refresh`, with `BGTaskSchedulerPermittedIdentifiers` and `fetch`/`processing` background modes declared in Info.plist), attempting roughly every 4 hours. **But background refresh for guest apps in LiveContainer is limited by the system and the host, so timing is unreliable; checking in the foreground is the most reliable way to get alerts.**

## Known limitations

- The shared apps directory is scanned automatically after resolving the real App Group path through LiveContainer's own interface; if resolution fails (LC version differences), the menu's "Installed detection diagnostics" shows the path and per-directory counts for feedback, or use manual folder selection as a fallback.
- Apps in a source JSON without a `downloadURL` can't be installed, only viewed.
- Update detection depends on the Bundle ID matching between the source and the installed package; apps whose Bundle ID was changed and that lack `LCAppInfo.plist` may not match.
- Downloads happen in only three places: dylib-edition self-download install (downloaded to a temporary directory, then handed to LiveContainer via `file://`), the detail page's "Download IPA and share to install", and history one-by-one reinstall. This app doesn't sign or inject; install confirmation and signing still go through LiveContainer's official flow.
- In a secondary LiveContainer, the source list and private installed list come from the last sync cache (see "How it works" points 1 and 3); after adding/removing sources or installing/uninstalling apps in the primary instance, open this app once in the primary instance to update the cache.

## Project structure

```
project.yml                     XcodeGen project definition
LCSourcesPlugin/
  LCSourcesPluginApp.swift      @main entry, background task registration, notification delegate
  ContentView.swift             List / search / filters / add source / choose folder / install instructions
  InstallLauncher.swift         Invoke primary LiveContainer install (livecontainer://install)
  AppDetailView.swift           Detail sheet (info capsules, screenshot carousel/full-screen, description, install deep link, download IPA to share)
  AppState.swift               ViewModel: merge sources, fetch, update detection, notifications
  Models.swift                 AltStore source models and tolerant decoding
  VersionComparator.swift       Version comparison
  LiveContainerDiscovery.swift  LC_HOME_PATH / source URLs / installed scanning, bookmark
  SourceService.swift           Source JSON fetching
  NotificationManager.swift     Update local notifications (deduplicated)
  Info.plist                    Display name, background modes, BGTask identifier
  Assets.xcassets/              App icon (AppIcon, single 1024 size)
LCSourcesPluginTests/           Unit tests (version comparison, source decoding, update detection)
sample-source.json              Example source
CHANGELOG.md                    Version changelog
RELEASE_NOTES.md                Current release notes (used as the release body when publishing)
scripts/validate.py             Offline validation (example source, project.yml, version comparison mirror cases)
Scripts/generate-app-icon.sh    Generates the app icon PNG from embedded base64 before building (no binaries in repo)
.github/workflows/build-ipa.yml GitHub Actions unsigned IPA build
```

Offline validation (no Xcode needed):

```bash
python3 scripts/validate.py
```
