import BackgroundTasks
import Foundation

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()
    static let refreshTaskIdentifier = "com.jhon.lcsourcesplugin.refresh"

    @Published private(set) var entries: [AppEntry] = []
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
    @Published private(set) var homePath: String?
    @Published private(set) var hasManualFolder = LiveContainerDiscovery.hasFolderBookmark
    @Published private(set) var lastLoadedAt: Date?

    private init() {}

    var updates: [AppEntry] { entries.filter { $0.updateInfo != nil } }

    // MARK: Loading

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        let discovery = LiveContainerDiscovery.discover()
        homePath = discovery.homePath
        sourceURLsFromCache = discovery.sourceURLsFromCache
        installedAppsFromCache = discovery.installedAppsFromCache
        scannedInstalledCount = discovery.scannedInstalledCount
        cachedInstalledCount = discovery.cachedInstalledCount
        appGroupPath = discovery.appGroupPath
        scanLocations = discovery.scanLocations
        installedApps = discovery.installedApps
        hasManualFolder = LiveContainerDiscovery.hasFolderBookmark

        // LiveContainer's sources + manually added ones, de-duplicated.
        var seen = Set<String>()
        var urls: [URL] = []
        for url in discovery.sourceURLs + LiveContainerDiscovery.manualSourceURLs {
            if seen.insert(url.absoluteString).inserted { urls.append(url) }
        }
        sourceURLs = urls

        guard !urls.isEmpty else {
            entries = []
            sourceNames = []
            errors = []
            lastLoadedAt = Date()
            return
        }

        // Fetch all sources concurrently, keep their original order.
        typealias Outcome = (index: Int, result: Result<SourceService.FetchedSource, Error>)
        let outcomes: [Outcome] = await withTaskGroup(of: Outcome.self) { group in
            for (index, url) in urls.enumerated() {
                group.addTask {
                    do { return (index, .success(try await SourceService.fetch(url))) }
                    catch { return (index, .failure(error)) }
                }
            }
            var collected: [Outcome] = []
            for await outcome in group { collected.append(outcome) }
            return collected.sorted { $0.index < $1.index }
        }

        // Same app may exist privately and shared; keep the newest copy so
        // update detection never fires against a stale duplicate. Matching
        // is by normalized (trimmed, lowercased) identifier over the
        // primary id and all aliases.
        let installedByID = InstalledAppMatching.index(installedApps)
        var newEntries: [AppEntry] = []
        var newErrors: [String] = []
        var names: [String] = []
        for outcome in outcomes {
            switch outcome.result {
            case .success(let fetched):
                if !names.contains(fetched.name) { names.append(fetched.name) }
                for (occurrence, app) in fetched.apps.enumerated()
                where !app.bundleIdentifier.isEmpty {
                    newEntries.append(AppEntry(
                        app: app, sourceName: fetched.name, sourceURL: fetched.url,
                        installed: InstalledAppMatching.match(
                            sourceBundleIdentifier: app.bundleIdentifier,
                            in: installedByID),
                        occurrence: occurrence))
                }
            case .failure(let error):
                newErrors.append("\(urls[outcome.index].absoluteString)：\(error.localizedDescription)")
            }
        }
        entries = newEntries
        sourceNames = names
        errors = newErrors
        lastLoadedAt = Date()

        await NotificationManager.notifyNewUpdates(
            updates.compactMap { entry in
                entry.updateInfo.map {
                    (name: entry.app.name, bundleID: entry.app.bundleIdentifier, info: $0)
                }
            })
    }

    /// Foreground check: avoid refetching on every scene activation.
    func loadIfStale() async {
        if let lastLoadedAt, Date().timeIntervalSince(lastLoadedAt) < 60, !entries.isEmpty {
            return
        }
        await load()
    }

    // MARK: Manual sources / folder

    func addManualSource(_ url: URL) async {
        var manual = LiveContainerDiscovery.manualSourceURLs
        if !manual.contains(url) {
            manual.append(url)
            LiveContainerDiscovery.manualSourceURLs = manual
        }
        await load()
    }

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
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 4 * 60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
