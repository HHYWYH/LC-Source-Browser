#if !LCS_DYLIB
import BackgroundTasks
#endif
import Foundation
#if LCS_DYLIB
import UIKit
#endif

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()
    nonisolated static let refreshTaskIdentifier = "com.jhon.lcsourcesplugin.refresh"

    @Published private(set) var entries: [AppEntry] = []
    /// Maintained alongside `entries` so the filter bar does not
    /// re-filter the whole list on every render.
    @Published private(set) var updateCount = 0
    @Published private(set) var installedApps: [InstalledApp] = []
    @Published private(set) var sourceNames: [String] = []
    @Published private(set) var sourceURLs: [URL] = []
    /// True when the source list came from the cross-instance cache
    /// (running in LC2/LC3, which cannot read the primary's preferences).
    @Published private(set) var sourceURLsFromCache = false
    /// True when part of the installed list came from the cross-instance
    /// cache (running in LC2/LC3, which cannot see primary private apps).
    @Published private(set) var installedAppsFromCache = false
    @Published private(set) var scannedInstalledCount = 0
    @Published private(set) var cachedInstalledCount = 0
    @Published private(set) var appGroupPath: String?
    @Published private(set) var scanLocations: [LiveContainerDiscovery.ScanLocation] = []
    @Published private(set) var errors: [String] = []
    @Published private(set) var isLoading = false
    /// True while sources refresh from the network behind already
    /// published (cached) entries; drives the subtle updating indicator.
    @Published private(set) var isRefreshing = false
    @Published private(set) var homePath: String?
    @Published private(set) var hasManualFolder = LiveContainerDiscovery.hasFolderBookmark
    @Published private(set) var lastLoadedAt: Date?

    // MARK: Self-update check

    enum SelfUpdateAlert: Equatable {
        case updateAvailable(SelfReleaseInfo)
        case upToDate(current: String, latest: String)
        case failed(String)
    }

    @Published var selfUpdateAlert: SelfUpdateAlert?
    @Published private(set) var isCheckingSelfUpdate = false
    private var selfUpdateShownThisSession: Set<String> = []
    private static let selfUpdateLastCheckKey = "SelfUpdateLastCheckDate"
    private static let selfUpdateIgnoredVersionKey = "SelfUpdateIgnoredVersion"

    /// Install/update most recently launched from this app, if any.
    /// While set, the installed list is re-scanned periodically so the
    /// update list refreshes itself once LiveContainer finishes.
    private(set) var pendingInstall: PendingInstall?
    private var pendingPollTask: Task<Void, Never>?

    // MARK: User preferences (persisted)

    private static let sortOrderKey = "EntrySortOrder"
    private static let favoritesKey = "FavoriteBundleIDs"
    private static let ignoredVersionsKey = "IgnoredUpdateVersions"

    @Published private(set) var sortOrder: EntrySortOrder
    @Published private(set) var favoriteBundleIDs: Set<String>
    @Published private(set) var ignoredVersions: Set<String>

    private init() {
        sortOrder = EntrySortOrder(
            rawValue: AppDefaults.store.string(forKey: Self.sortOrderKey) ?? "")
            ?? .recentlyUpdated
        favoriteBundleIDs = Set(
            AppDefaults.store.stringArray(forKey: Self.favoritesKey) ?? [])
        ignoredVersions = Set(
            AppDefaults.store.stringArray(forKey: Self.ignoredVersionsKey) ?? [])
    }

    func setSortOrder(_ order: EntrySortOrder) {
        sortOrder = order
        AppDefaults.store.set(order.rawValue, forKey: Self.sortOrderKey)
    }

    func toggleFavorite(_ entry: AppEntry) {
        favoriteBundleIDs = FavoriteApps.toggled(
            favoriteBundleIDs, bundleIdentifier: entry.app.bundleIdentifier)
        AppDefaults.store.set(Array(favoriteBundleIDs).sorted(),
                                  forKey: Self.favoritesKey)
        applyEntryPreferences()
    }

    /// Ignore the update version currently offered for this entry.
    func ignoreUpdate(_ entry: AppEntry) {
        guard let latest = entry.latestVersion else { return }
        ignoredVersions.insert(IgnoredVersions.key(
            bundleIdentifier: entry.app.bundleIdentifier,
            version: latest.version, buildVersion: latest.buildVersion))
        AppDefaults.store.set(Array(ignoredVersions).sorted(),
                                  forKey: Self.ignoredVersionsKey)
        applyEntryPreferences()
    }

    /// Ignore the currently offered update version of every app
    /// with an update available. Only these versions are ignored;
    /// a newer release of any of them prompts again.
    func ignoreAllUpdates() {
        for entry in entries where entry.updateInfo != nil {
            guard let latest = entry.latestVersion else { continue }
            ignoredVersions.insert(IgnoredVersions.key(
                bundleIdentifier: entry.app.bundleIdentifier,
                version: latest.version, buildVersion: latest.buildVersion))
        }
        AppDefaults.store.set(Array(ignoredVersions).sorted(),
                                  forKey: Self.ignoredVersionsKey)
        applyEntryPreferences()
    }

    /// Drop every ignored-version record; updates that are still
    /// the latest offered version prompt again.
    func clearAllIgnoredUpdates() {
        guard !ignoredVersions.isEmpty else { return }
        ignoredVersions = []
        AppDefaults.store.set([String](),
                                  forKey: Self.ignoredVersionsKey)
        applyEntryPreferences()
    }

    func unignoreUpdate(_ entry: AppEntry) {
        guard let latest = entry.latestVersion else { return }
        ignoredVersions.remove(IgnoredVersions.key(
            bundleIdentifier: entry.app.bundleIdentifier,
            version: latest.version, buildVersion: latest.buildVersion))
        AppDefaults.store.set(Array(ignoredVersions).sorted(),
                                  forKey: Self.ignoredVersionsKey)
        applyEntryPreferences()
    }

    /// Stamp favorite/ignored flags onto entries from persisted prefs.
    /// Assigns only when a flag actually changes, so toggling one
    /// favorite does not invalidate the whole list.
    private func applyEntryPreferences() {
        let stamped = entries.map { entry -> AppEntry in
            var entry = entry
            entry.isFavorite = FavoriteApps.contains(
                favoriteBundleIDs, bundleIdentifier: entry.app.bundleIdentifier)
            if let latest = entry.latestVersion {
                entry.updateIgnored = IgnoredVersions.isIgnored(
                    ignoredVersions, bundleIdentifier: entry.app.bundleIdentifier,
                    version: latest.version, buildVersion: latest.buildVersion)
            } else {
                entry.updateIgnored = false
            }
            return entry
        }
        assignEntries(stamped) // no-ops when identical
    }

    var updates: [AppEntry] { entries.filter { $0.updateInfo != nil } }

    /// Single entry-assignment point: skips identical lists entirely
    /// (republishing equal entries re-rendered every card and froze
    /// scrolling) and keeps `updateCount` in sync.
    private func assignEntries(_ newEntries: [AppEntry]) {
        guard newEntries != entries else { return }
        entries = newEntries
        updateCount = newEntries.reduce(0) { $0 + ($1.updateInfo != nil ? 1 : 0) }
    }

    struct BuiltList: Sendable {
        var entries: [AppEntry]
        var sourceNames: [String]
        var errors: [String]
    }

    /// Build entries from per-source slots. Pure and nonisolated so it
    /// runs off the main actor; preferences are stamped during the
    /// build instead of a second full-list map afterwards.
    nonisolated static func buildEntries(
        slots: [SourceService.FetchedSource?], slotErrors: [String?],
        installedApps: [InstalledApp],
        favorites: Set<String>, ignored: Set<String>) -> BuiltList {
        let installedByID = InstalledAppMatching.index(installedApps)
        var newEntries: [AppEntry] = []
        var names: [String] = []
        for fetched in slots.compactMap({ $0 }) {
            if !names.contains(fetched.name) { names.append(fetched.name) }
            for (occurrence, app) in fetched.apps.enumerated()
            where !app.bundleIdentifier.isEmpty {
                var entry = AppEntry(
                    app: app, sourceName: fetched.name, sourceURL: fetched.url,
                    installed: InstalledAppMatching.match(
                        sourceBundleIdentifier: app.bundleIdentifier,
                        in: installedByID),
                    occurrence: occurrence)
                entry.isFavorite = FavoriteApps.contains(
                    favorites, bundleIdentifier: app.bundleIdentifier)
                if let latest = entry.latestVersion {
                    entry.updateIgnored = IgnoredVersions.isIgnored(
                        ignored, bundleIdentifier: app.bundleIdentifier,
                        version: latest.version,
                        buildVersion: latest.buildVersion)
                }
                newEntries.append(entry)
            }
        }
        return BuiltList(entries: newEntries, sourceNames: names,
                         errors: slotErrors.compactMap { $0 })
    }

    private func publishBuilt(_ built: BuiltList) {
        assignEntries(built.entries)
        if built.sourceNames != sourceNames { sourceNames = built.sourceNames }
        if built.errors != errors { errors = built.errors }
    }

    /// Build off-main, publish on main.
    private func publish(slots: [SourceService.FetchedSource?],
                         slotErrors: [String?]) async {
        let installed = installedApps
        let favorites = favoriteBundleIDs
        let ignored = ignoredVersions
        let built = await Task.detached(priority: .userInitiated) {
            Self.buildEntries(slots: slots, slotErrors: slotErrors,
                              installedApps: installed,
                              favorites: favorites, ignored: ignored)
        }.value
        publishBuilt(built)
    }

    nonisolated private static let lastSourceURLsKey = "LastSourceURLs"

    private struct InstantSnapshot: Sendable {
        var urls: [URL]
        var slots: [SourceService.FetchedSource?]
        var installed: [InstalledApp]
        var built: BuiltList
    }

    // MARK: Loading

    /// Load sources cache-first, then refresh from the network.
    ///
    /// v1.12 still froze: every source completion rebuilt and
    /// republished all entries on the main actor, even for 304 /
    /// identical bodies, and the cache pass waited for the installed
    /// scan. Now: cached entries publish before discovery (from the
    /// persisted source list + cached installed list), entry building
    /// runs off-main, and when a cache exists the network pass
    /// publishes once at the end only if some source actually changed.
    /// `forceNetwork` (pull-to-refresh) skips conditional revalidation.
    func load(forceNetwork: Bool = false) async {
        if isLoading {
            // Remember the request; the running load repeats once.
            reloadRequested = true
            forceRequested = forceRequested || forceNetwork
            return
        }
        isLoading = true
        defer { isLoading = false }
        var force = forceNetwork
        repeat {
            reloadRequested = false
            forceRequested = false
            await performLoad(forceNetwork: force)
            force = forceRequested
        } while reloadRequested
    }

    private var reloadRequested = false
    private var forceRequested = false

    private func performLoad(forceNetwork: Bool) async {
        defer { isRefreshing = false }

        // Instant cache pass, before discovery: reopening shows the
        // previous list immediately instead of 正在读取源.
        var instant: InstantSnapshot?
        if entries.isEmpty {
            let favorites = favoriteBundleIDs
            let ignored = ignoredVersions
            instant = await Task.detached(priority: .userInitiated) {
                () -> InstantSnapshot? in
                let rawURLs = AppDefaults.store
                    .stringArray(forKey: Self.lastSourceURLsKey) ?? []
                var urls = rawURLs.compactMap(
                    LiveContainerDiscovery.parseSourceURLString)
                if urls.isEmpty {
                    // First run after upgrading: fall back to the
                    // cross-instance source-list cache + manual sources.
                    var seen = Set<String>()
                    urls = (LiveContainerDiscovery.cachedSourceURLs()
                            + LiveContainerDiscovery.manualSourceURLs)
                        .filter { seen.insert($0.absoluteString).inserted }
                }
                guard !urls.isEmpty else { return nil }
                let slots = urls.map { SourceService.cachedSource(for: $0) }
                guard slots.contains(where: { $0 != nil }) else { return nil }
                let installed = LiveContainerDiscovery.cachedInstalledApps()
                let built = Self.buildEntries(
                    slots: slots,
                    slotErrors: Array(repeating: nil, count: urls.count),
                    installedApps: installed,
                    favorites: favorites, ignored: ignored)
                return InstantSnapshot(urls: urls, slots: slots,
                                       installed: installed, built: built)
            }.value
            if let instant {
                sourceURLs = instant.urls
                if installedApps.isEmpty, !instant.installed.isEmpty {
                    installedApps = instant.installed
                    cachedInstalledCount = instant.installed.count
                    installedAppsFromCache = true
                }
                publishBuilt(instant.built)
            }
        }

        let discovery = await Task.detached(priority: .userInitiated) {
            LiveContainerDiscovery.discover()
        }.value
        applyDiscovery(discovery, includeSourceCacheFlag: true)

        // LiveContainer's sources + manually added ones, de-duplicated.
        var seen = Set<String>()
        var urls: [URL] = []
        for url in discovery.sourceURLs + LiveContainerDiscovery.manualSourceURLs {
            if seen.insert(url.absoluteString).inserted { urls.append(url) }
        }
        sourceURLs = urls
        AppDefaults.store.set(urls.map(\.absoluteString),
                              forKey: Self.lastSourceURLsKey)

        guard !urls.isEmpty else {
            assignEntries([])
            sourceNames = []
            errors = []
            lastLoadedAt = Date()
            recordHistory()
            return
        }

        // Per-source slots keep the published list in source order.
        var slots: [SourceService.FetchedSource?] =
            Array(repeating: nil, count: urls.count)
        var slotErrors: [String?] = Array(repeating: nil, count: urls.count)

        // Cache pass (reusing the instant decode when the source list
        // is unchanged), re-matched against the fresh installed scan.
        let cachedSlots: [SourceService.FetchedSource?]
        if let instant, instant.urls == urls {
            cachedSlots = instant.slots
        } else {
            cachedSlots = await Task.detached(priority: .userInitiated) {
                urls.map { SourceService.cachedSource(for: $0) }
            }.value
        }
        for (index, fetched) in cachedSlots.enumerated() {
            slots[index] = fetched
        }
        let hasCache = slots.contains(where: { $0 != nil })
        if hasCache {
            await publish(slots: slots, slotErrors: slotErrors)
        }

        // Network pass. With a cache on screen, collect everything and
        // publish once at the end, only if a body actually changed
        // (hash compare; 304 and identical 200s are unchanged) or an
        // error state changed. Without a cache, publish progressively
        // so the first source to land shows immediately.
        isRefreshing = true
        var contentChanged = false
        typealias Outcome = (index: Int, result: Result<SourceService.FetchedSource, Error>)
        await withTaskGroup(of: Outcome.self) { group in
            for (index, url) in urls.enumerated() {
                group.addTask {
                    do {
                        return (index, .success(try await SourceService.fetch(
                            url, forceNetwork: forceNetwork)))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            for await outcome in group {
                switch outcome.result {
                case .success(let fetched):
                    if !SourceCacheLogic.isUnchanged(
                        cachedHash: cachedSlots[outcome.index]?.contentHash,
                        newHash: fetched.contentHash) {
                        contentChanged = true
                    }
                    slots[outcome.index] = fetched
                    if slotErrors[outcome.index] != nil {
                        slotErrors[outcome.index] = nil
                        contentChanged = true
                    }
                case .failure(let error):
                    // Failure keeps any cached copy, no error shown.
                    if slots[outcome.index] == nil {
                        let message = "\(urls[outcome.index].absoluteString)：\(error.localizedDescription)"
                        if slotErrors[outcome.index] != message {
                            slotErrors[outcome.index] = message
                            contentChanged = true
                        }
                    }
                }
                if !hasCache {
                    await publish(slots: slots, slotErrors: slotErrors)
                }
            }
        }
        if hasCache && contentChanged {
            await publish(slots: slots, slotErrors: slotErrors)
        }
        isRefreshing = false
        lastLoadedAt = Date()
        recordHistory()

        #if !LCS_DYLIB
        // dylib edition: no local notifications (they would be posted
        // as LiveContainer); update badges in the overlay are enough.
        if contentChanged || !hasCache {
            await NotificationManager.notifyNewUpdates(
                updates
                    .sorted { $0.isFavorite && !$1.isFavorite }
                    .compactMap { entry in
                    entry.updateInfo.map {
                        (name: entry.app.name, bundleID: entry.app.bundleIdentifier, info: $0)
                    }
                })
        }
        #endif
    }

    /// Foreground check: avoid refetching sources on every scene
    /// activation (network only; the installed scan is never throttled).
    func loadIfStale(minInterval: TimeInterval = 60) async {
        if let lastLoadedAt, Date().timeIntervalSince(lastLoadedAt) < minInterval, !entries.isEmpty {
            return
        }
        await load()
    }

    // MARK: Installed-only refresh / pending install

    private func applyDiscovery(_ discovery: LiveContainerDiscovery.Result,
                                includeSourceCacheFlag: Bool) {
        homePath = discovery.homePath
        if includeSourceCacheFlag {
            sourceURLsFromCache = discovery.sourceURLsFromCache
        }
        installedAppsFromCache = discovery.installedAppsFromCache
        scannedInstalledCount = discovery.scannedInstalledCount
        cachedInstalledCount = discovery.cachedInstalledCount
        appGroupPath = discovery.appGroupPath
        scanLocations = discovery.scanLocations
        installedApps = discovery.installedApps
        hasManualFolder = LiveContainerDiscovery.hasFolderBookmark
    }

    /// Re-match existing entries against the current installed list,
    /// preserving entry order and ids. Runs off-main; assigns only
    /// when something actually changed.
    private func rematchEntries() async {
        let current = entries
        let installed = installedApps
        let rematched = await Task.detached(priority: .userInitiated) {
            () -> [AppEntry] in
            let installedByID = InstalledAppMatching.index(installed)
            return current.map { entry in
                var entry = entry
                entry.installed = InstalledAppMatching.match(
                    sourceBundleIdentifier: entry.app.bundleIdentifier,
                    in: installedByID)
                return entry
            }
        }.value
        assignEntries(rematched)
    }

    /// Cheap local re-scan of installed apps only: no source refetch.
    /// Updates installed state/diagnostics and re-matches entries, so an
    /// app LiveContainer just installed/updated drops out of the update
    /// list (and into 已安装） without a manual refresh.
    func refreshInstalledOnly() async {
        // Filesystem scan off the main actor; publish back on main.
        let discovery = await Task.detached(priority: .userInitiated) {
            LiveContainerDiscovery.discover()
        }.value
        applyDiscovery(discovery, includeSourceCacheFlag: false)
        await rematchEntries()
        HistoryStore.shared.recordInstalled(
            installedApps: installedApps, entries: entries)
        clearPendingInstallIfSatisfied()
    }

    /// Record an install/update launched from this app and start polling
    /// the installed scan. Polling also covers multitask mode, where this
    /// scene stays active while LiveContainer installs beside it.
    func noteInstallLaunched(bundleIdentifier: String,
                             expectedVersion: String?,
                             expectedBuildVersion: String? = nil,
                             exactVersionMatch: Bool = false) {
        pendingInstall = PendingInstall(
            bundleIdentifier: bundleIdentifier,
            expectedVersion: expectedVersion,
            expectedBuildVersion: expectedBuildVersion,
            exactVersionMatch: exactVersionMatch)
        startPendingPolling(delays: [3, 3, 4, 5, 5, 10, 15, 15])
    }

    /// Scene became active: always re-scan installed apps (returning from
    /// LiveContainer after an install must not wait out the 60s source
    /// throttle), keep polling briefly if an install is pending, then do
    /// the throttled source refetch.
    func handleSceneBecameActive() async {
        // Cold launch: load() is already running discovery + refresh;
        // a second scan here only competes with it.
        guard !isLoading else { return }
        await refreshInstalledOnly()
        if pendingInstall != nil {
            startPendingPolling(delays: [2, 3, 5, 10])
        }
        await loadIfStale()
        await checkSelfUpdate(manual: false)
    }

    /// Check GitHub Releases for a newer 源浏览器. Automatic checks are
    /// throttled to once per 6 hours and fail silently; a manual check
    /// (menu "检查更新") bypasses throttle/ignore and always reports.
    func checkSelfUpdate(manual: Bool) async {
        #if LCS_DYLIB
        // dylib edition ships with the IPA release; no self-update check
        // (Bundle.main here is LiveContainer, not 源浏览器).
        return
        #else
        guard !isCheckingSelfUpdate else { return }
        let defaults = AppDefaults.store
        if !manual {
            let last = defaults.object(forKey: Self.selfUpdateLastCheckKey) as? Date
            guard !SelfUpdateLogic.isThrottled(lastCheck: last, now: Date())
            else { return }
        }
        isCheckingSelfUpdate = true
        defaults.set(Date(), forKey: Self.selfUpdateLastCheckKey)
        defer { isCheckingSelfUpdate = false }
        let current = SelfUpdateChecker.currentVersion
        do {
            let latest = try await SelfUpdateChecker.fetchLatest()
            if manual {
                if SelfUpdateLogic.isNewer(latest: latest.version, than: current) {
                    selfUpdateShownThisSession.insert(latest.version)
                    selfUpdateAlert = .updateAvailable(latest)
                } else {
                    selfUpdateAlert = .upToDate(current: current,
                                                 latest: latest.version)
                }
            } else if SelfUpdateLogic.shouldPrompt(
                latest: latest.version, current: current,
                ignoredVersion: defaults.string(
                    forKey: Self.selfUpdateIgnoredVersionKey),
                shownThisSession: selfUpdateShownThisSession) {
                selfUpdateShownThisSession.insert(latest.version)
                selfUpdateAlert = .updateAvailable(latest)
            }
        } catch {
            if manual {
                selfUpdateAlert = .failed((error as? LocalizedError)?.errorDescription
                    ?? L10n.t("无法获取最新版本信息：\(error.localizedDescription)", "Couldn't get the latest version info: \(error.localizedDescription)"))
            }
        }
        #endif
    }

    func ignoreSelfUpdate(version: String) {
        AppDefaults.store.set(version,
                                  forKey: Self.selfUpdateIgnoredVersionKey)
        selfUpdateAlert = nil
    }

    private func startPendingPolling(delays: [UInt64]) {
        pendingPollTask?.cancel()
        pendingPollTask = Task { @MainActor [weak self] in
            for delay in delays {
                try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
                guard !Task.isCancelled, let self,
                      self.pendingInstall != nil else { return }
                await self.refreshInstalledOnly()
                if self.pendingInstall == nil { return }
            }
            // ~60s without completion: stop polling. Returning to the
            // foreground still re-scans installed apps unconditionally.
            self?.pendingInstall = nil
            self?.pendingPollTask = nil
        }
    }

    private func clearPendingInstallIfSatisfied() {
        guard let pendingInstall else { return }
        let installed = InstalledAppMatching.match(
            sourceBundleIdentifier: pendingInstall.bundleIdentifier,
            in: InstalledAppMatching.index(installedApps))
        let entrySettled = entries.contains {
            BundleID.normalized($0.app.bundleIdentifier) == pendingInstall.bundleIdentifier
                && $0.isInstalled && $0.updateInfo == nil
        }
        if pendingInstall.isSatisfied(by: installed) || entrySettled {
            DownloadManager.shared.clearReady(
                pendingInstall.bundleIdentifier)
            self.pendingInstall = nil
            pendingPollTask?.cancel()
            pendingPollTask = nil
        }
    }

    // MARK: History recording

    /// Snapshot current sources + scan-confirmed installs into
    /// history. Called after loads and installed-only refreshes;
    /// tapping Install alone never records anything.
    private func recordHistory() {
        var nameByURL: [String: String] = [:]
        for entry in entries {
            let key = SourceURLNormalizer.normalized(entry.sourceURL)
            if nameByURL[key] == nil { nameByURL[key] = entry.sourceName }
        }
        HistoryStore.shared.recordSources(sourceURLs.map { url in
            (name: nameByURL[SourceURLNormalizer.normalized(url)] ?? "",
             url: url)
        })
        HistoryStore.shared.recordInstalled(
            installedApps: installedApps, entries: entries)
    }

    // MARK: Manual sources / folder

    /// Add a source. dylib edition: hand it to LiveContainer itself
    /// via the official `livecontainer://source?url=` deep link so
    /// the native Sources page and this overlay share one list; only
    /// if that cannot be confirmed does it fall back to the plugin's
    /// own manual list. IPA edition keeps the manual list (it runs
    /// in a guest and cannot write the host's list).
    func addManualSource(_ url: URL, reload: Bool = true) async {
        HistoryStore.shared.noteSourceExplicitlyAdded(url)
        #if LCS_DYLIB
        if await Self.addSourceToLiveContainer(url) {
            // Confirmed in the host list: drop any manual copy.
            LiveContainerDiscovery.manualSourceURLs =
                LiveContainerDiscovery.manualSourceURLs.filter {
                    SourceURLNormalizer.normalized($0)
                        != SourceURLNormalizer.normalized(url)
                }
            if reload { await load() }
            return
        }
        #endif
        var manual = LiveContainerDiscovery.manualSourceURLs
        if !SourceURLNormalizer.contains(manual, url) {
            manual.append(url)
            LiveContainerDiscovery.manualSourceURLs = manual
        }
        if reload { await load() }
    }

    /// Add many sources one at a time (history restore). Sequential
    /// with confirmation each time: firing deep links back-to-back
    /// risks LiveContainer coalescing them.
    func addSourcesBatch(_ urls: [URL]) async {
        for url in urls {
            await addManualSource(url, reload: false)
        }
        await load()
    }

    #if LCS_DYLIB
    /// Open the official add-source deep link and poll the host
    /// defaults until the URL shows up (LC saves before refreshing,
    /// so this confirms persistence, not just receipt).
    static func addSourceToLiveContainer(_ source: URL) async -> Bool {
        if let existing = LiveContainerDiscovery.hostSourceURLs(),
           SourceURLNormalizer.contains(existing, source) {
            return true
        }
        var components = URLComponents()
        components.scheme = "livecontainer"
        components.host = "source"
        components.queryItems = [URLQueryItem(
            name: "url", value: source.absoluteString)]
        guard let link = components.url else { return false }
        let opened = await withCheckedContinuation {
            (continuation: CheckedContinuation<Bool, Never>) in
            UIApplication.shared.open(link, options: [:]) { success in
                continuation.resume(returning: success)
            }
        }
        guard opened else { return false }
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if let current = LiveContainerDiscovery.hostSourceURLs(),
               SourceURLNormalizer.contains(current, source) {
                return true
            }
        }
        return false
    }

    /// One-time migration (dylib edition): push manually added
    /// sources into LiveContainer's own list via the deep link,
    /// removing each manual copy only after confirmation. Failures
    /// stay manual and are retried on the next launch.
    func migrateManualSourcesToLiveContainer() async {
        let manual = LiveContainerDiscovery.manualSourceURLs
        guard !manual.isEmpty else { return }
        var migratedAny = false
        for url in manual {
            HistoryStore.shared.noteSourceExplicitlyAdded(url)
            if await Self.addSourceToLiveContainer(url) {
                LiveContainerDiscovery.manualSourceURLs =
                    LiveContainerDiscovery.manualSourceURLs.filter {
                        SourceURLNormalizer.normalized($0)
                            != SourceURLNormalizer.normalized(url)
                    }
                migratedAny = true
            }
        }
        if migratedAny { await load() }
    }
    #endif

    func removeManualSource(_ url: URL) async {
        LiveContainerDiscovery.manualSourceURLs =
            LiveContainerDiscovery.manualSourceURLs.filter { $0 != url }
        await load()
    }

    var manualSourceURLs: [URL] { LiveContainerDiscovery.manualSourceURLs }

    func setManualFolder(_ url: URL) async throws {
        try LiveContainerDiscovery.saveFolderBookmark(url)
        hasManualFolder = true
        await load()
    }

    func clearManualFolder() async {
        LiveContainerDiscovery.clearFolderBookmark()
        hasManualFolder = false
        await load()
    }

    // MARK: Background refresh

    func backgroundRefresh() async {
        await load()
    }

    nonisolated static func scheduleBackgroundRefresh() {
        #if !LCS_DYLIB
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 4 * 60 * 60)
        try? BGTaskScheduler.shared.submit(request)
        #endif
    }
}
