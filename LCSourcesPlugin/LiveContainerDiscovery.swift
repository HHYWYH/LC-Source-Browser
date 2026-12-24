import Foundation
import ObjectiveC

/// Reads what LiveContainer already knows, from inside a guest app:
/// - `LC_HOME_PATH` env var points at LiveContainer's original HOME.
/// - Added source URLs live in the host's UserDefaults under
///   `LCAltStoreSourceURLs`, i.e. in `$LC_HOME_PATH/Library/Preferences/*.plist`.
/// - Installed guest apps live in `$LC_HOME_PATH/Documents/Applications/*.app`.
enum LiveContainerDiscovery {
    static let sourceURLsKey = "LCAltStoreSourceURLs"
    static let manualSourceURLsKey = "ManualSourceURLs"
    static let folderBookmarkKey = "LiveContainerFolderBookmark"
    static let cachedSourceURLsKey = "CachedSourceURLs"
    static let cachedInstalledAppsKey = "CachedInstalledApps"
    static let appGroupIDs = ["group.com.kdt.livecontainer",
                              "group.com.SideStore.SideStore"]

    struct ScanLocation: Sendable, Hashable {
        var path: String
        var count: Int
        var exists: Bool
    }

    struct Result: Sendable {
        var homePath: String?
        var sourceURLs: [URL] = []
        /// True when `sourceURLs` came from the cross-instance cache rather
        /// than this instance's preferences (e.g. running in LC2, whose own
        /// preferences do not contain the primary's source list).
        var sourceURLsFromCache = false
        var installedApps: [InstalledApp] = []
        /// True when part of `installedApps` came from the cross-instance
        /// cache (e.g. LC2 cannot see the primary's private apps).
        var installedAppsFromCache = false
        /// How many installed apps were found by live scanning this run.
        var scannedInstalledCount = 0
        /// How many extra installed apps the cache contributed.
        var cachedInstalledCount = 0
        /// Real app-group container path resolved via LCSharedUtils, if any.
        var appGroupPath: String?
        /// Every directory scanned for installed apps, with hit counts,
        /// for the diagnostics sheet.
        var scanLocations: [ScanLocation] = []
        var usedManualFolder = false
    }

    static var homePath: String? {
        let value = ProcessInfo.processInfo.environment["LC_HOME_PATH"]
        return (value?.isEmpty == false) ? value : nil
    }

    /// The REAL app-group container path. Shared apps live at
    /// `<appGroupPath>/LiveContainer/Applications`, but LC's guest hook
    /// intercepts `containerURL(forSecurityApplicationGroupIdentifier:)`:
    /// only LC's real team-based group id returns this path, other ids
    /// (including our hardcoded guesses) are redirected to an empty
    /// `LiveContainer/Data/AppGroup/<id>` folder. So ask LC itself via
    /// the ObjC runtime: `+[LCSharedUtils appGroupPath]`, falling back
    /// to the `+[NSUserDefaults lcAppGroupPath]` category.
    static func realAppGroupPath() -> URL? {
        for (className, selectorName) in [("LCSharedUtils", "appGroupPath"),
                                          ("NSUserDefaults", "lcAppGroupPath")] {
            guard let object = classMethodObject(className: className,
                                                 selectorName: selectorName)
            else { continue }
            if let url = object as? URL { return url }
            if let path = object as? String, !path.isEmpty {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        return nil
    }

    private static func classMethodObject(className: String,
                                          selectorName: String) -> AnyObject? {
        guard let cls = NSClassFromString(className) else { return nil }
        let selector = NSSelectorFromString(selectorName)
        guard let method = class_getClassMethod(cls, selector) else { return nil }
        typealias IMP = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
        let imp = unsafeBitCast(method_getImplementation(method), to: IMP.self)
        return imp(cls, selector)?.takeUnretainedValue()
    }

    static func discover() -> Result {
        var result = Result(homePath: homePath)
        var scanned: [InstalledApp] = []
        var knownPaths = Set<String>()
        var scannedDirs = Set<String>()
        func scan(_ dir: URL) {
            guard scannedDirs.insert(dir.path).inserted else { return }
            let apps = installedApps(in: dir)
            result.scanLocations.append(ScanLocation(
                path: dir.path, count: apps.count,
                exists: FileManager.default.fileExists(atPath: dir.path)))
            for app in apps where knownPaths.insert(app.bundlePath).inserted {
                scanned.append(app)
            }
        }

        // nil = key not found (unreadable); [] = user has no sources.
        var preferences: [URL]?
        var localApplicationsDirExists = false
        #if LCS_DYLIB
        // dylib edition runs in the LiveContainer host process, so the
        // source list is in OUR standard defaults: read it directly
        // instead of scanning preference plists on disk.
        preferences = hostSourceURLs()
        result.sourceURLs = preferences ?? []
        #endif
        if let homePath {
            let home = URL(fileURLWithPath: homePath, isDirectory: true)
            if preferences == nil {
                preferences = sourceURLs(inPreferencesOf: home)
            }
            result.sourceURLs = preferences ?? []
            let applicationsDir = home.appendingPathComponent(
                "Documents/Applications", isDirectory: true)
            localApplicationsDirExists = FileManager.default
                .fileExists(atPath: applicationsDir.path)
            scan(applicationsDir)
        }
        // Shared apps live in the REAL app group at
        // LiveContainer/Applications. Resolve that path from LC itself;
        // hardcoded group ids are redirected by LC's guest hook to an
        // empty folder, so they are only a fallback.
        let groupLayouts = ["LiveContainer/Applications",
                            "LiveContainer/Shared/Applications",
                            "Applications",
                            "Shared/Applications"]
        if let groupPath = realAppGroupPath() {
            result.appGroupPath = groupPath.path
            for relative in groupLayouts {
                scan(groupPath.appendingPathComponent(relative, isDirectory: true))
            }
        }
        for groupID in appGroupIDs {
            guard let group = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: groupID) else { continue }
            for relative in groupLayouts {
                scan(group.appendingPathComponent(relative, isDirectory: true))
            }
        }

        // Fallback / supplement: a folder the user picked manually.
        if let folder = resolveBookmarkedFolder() {
            let accessing = folder.startAccessingSecurityScopedResource()
            defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
            result.usedManualFolder = true
            if let appsDir = applicationsDirectory(under: folder) {
                scan(appsDir)
            }
            if preferences == nil {
                // The picked folder may be LC's Documents or its HOME.
                for candidate in [folder, folder.deletingLastPathComponent()] {
                    if let urls = sourceURLs(inPreferencesOf: candidate),
                       !urls.isEmpty { result.sourceURLs = urls; break }
                }
            }
        }

        // The source list lives in the PRIMARY instance's standard
        // UserDefaults, which a secondary instance (LC2/LC3) cannot see:
        // its own preferences are empty. So whenever we do read sources
        // from preferences, cache them where every instance can reach
        // them, and fall back to that cache when preferences yield none.
        if preferences != nil || !result.sourceURLs.isEmpty {
            cacheSourceURLs(result.sourceURLs)
        } else {
            let cached = cachedSourceURLs()
            if !cached.isEmpty {
                result.sourceURLs = cached
                result.sourceURLsFromCache = true
            }
        }

        // Installed apps have the same cross-instance problem: private
        // apps live in the primary's Documents/Applications, invisible
        // from LC2. Reading sources from this instance's preferences is
        // our signal that this IS the primary, so only then do we
        // overwrite the shared installed-app cache with the live scan
        // (which also stops uninstalled apps lingering in the cache).
        // Otherwise merge the cache in, preferring live-scanned copies.
        result.scannedInstalledCount = scanned.count
        let isPrimaryInstance = preferences?.isEmpty == false
        if isPrimaryInstance && localApplicationsDirExists {
            cacheInstalledApps(scanned)
            result.installedApps = scanned
        } else {
            let merged = mergeInstalledApps(scanned: scanned,
                                            cached: cachedInstalledApps())
            result.installedApps = merged.apps
            result.cachedInstalledCount = merged.cacheContribution
            result.installedAppsFromCache = merged.cacheContribution > 0
        }
        result.installedApps.sort {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        return result
    }

    // MARK: Sources

    #if LCS_DYLIB
    /// Source URLs straight from the host's standard defaults
    /// (dylib edition only; in a guest app these belong to the guest).
    static func hostSourceURLs() -> [URL]? {
        UserDefaults.standard.stringArray(forKey: sourceURLsKey)?
            .compactMap(parseSourceURLString)
    }
    #endif

    /// Scans `Library/Preferences/*.plist` for one containing LCAltStoreSourceURLs.
    static func sourceURLs(inPreferencesOf home: URL) -> [URL]? {
        let prefsDir = home.appendingPathComponent("Library/Preferences", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: prefsDir, includingPropertiesForKeys: nil) else { return nil }
        var foundKey = false
        for file in files where file.pathExtension.lowercased() == "plist" {
            guard let data = try? Data(contentsOf: file),
                  let object = try? PropertyListSerialization.propertyList(
                    from: data, options: [], format: nil),
                  let dict = object as? [String: Any],
                  let strings = dict[sourceURLsKey] as? [String] else { continue }
            let urls = strings.compactMap(parseSourceURLString)
            if !urls.isEmpty { return urls }
            foundKey = true
        }
        return foundKey ? [] : nil
    }

    static var manualSourceURLs: [URL] {
        get {
            (AppDefaults.store.stringArray(forKey: manualSourceURLsKey) ?? [])
                .compactMap(URL.init(string:))
        }
        set {
            AppDefaults.store.set(newValue.map(\.absoluteString), forKey: manualSourceURLsKey)
        }
    }

    // MARK: Source-list cache (shared across LC instances)

    /// Sources may be remote URLs or local files added by path.
    static func parseSourceURLString(_ raw: String) -> URL? {
        let value = raw.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("/") { return URL(fileURLWithPath: value) }
        guard let url = URL(string: value),
              ["http", "https", "file"].contains(url.scheme ?? "") else { return nil }
        return url
    }

    static func encodeCachedSourceURLs(_ urls: [URL]) -> Data? {
        try? JSONEncoder().encode(urls.map(\.absoluteString))
    }

    static func decodeCachedSourceURLs(_ data: Data) -> [URL] {
        guard let strings = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return strings.compactMap(parseSourceURLString)
    }

    /// Cache file locations, best first: the real app-group path (shared
    /// by every LC instance), then the hardcoded-group locations used by
    /// older versions (kept for reading and as a write fallback).
    private static func cacheFileURLs(_ filename: String) -> [URL] {
        var urls: [URL] = []
        var seen = Set<String>()
        func append(_ base: URL?) {
            guard let base else { return }
            let file = base.appendingPathComponent(
                "LiveContainer/SourceBrowser/\(filename)", isDirectory: false)
            if seen.insert(file.path).inserted { urls.append(file) }
        }
        append(realAppGroupPath())
        for groupID in appGroupIDs {
            append(FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: groupID))
        }
        return urls
    }

    /// Persists the source list to UserDefaults and to a JSON file in each
    /// resolvable app group, so a launch from LC2/LC3 (which cannot read
    /// the primary's preferences) can still show the added sources.
    /// Failures are ignored: the cache is best-effort.
    static func cacheSourceURLs(_ urls: [URL]) {
        AppDefaults.store.set(urls.map(\.absoluteString),
                                  forKey: cachedSourceURLsKey)
        guard let data = encodeCachedSourceURLs(urls) else { return }
        for file in cacheFileURLs("sources.json") {
            try? FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try? data.write(to: file, options: [.atomic])
        }
    }

    /// App-group cache file first (shared across instances), then the
    /// UserDefaults copy.
    static func cachedSourceURLs() -> [URL] {
        for file in cacheFileURLs("sources.json") {
            guard let data = try? Data(contentsOf: file) else { continue }
            if (try? JSONDecoder().decode([String].self, from: data)) != nil {
                return decodeCachedSourceURLs(data)
            }
        }
        return (AppDefaults.store.stringArray(forKey: cachedSourceURLsKey) ?? [])
            .compactMap(parseSourceURLString)
    }

    // MARK: Installed-app cache (shared across LC instances)

    static func encodeCachedInstalledApps(_ apps: [InstalledApp]) -> Data? {
        try? JSONEncoder().encode(apps)
    }

    static func decodeCachedInstalledApps(_ data: Data) -> [InstalledApp] {
        (try? JSONDecoder().decode([InstalledApp].self, from: data)) ?? []
    }

    /// Merge cached installs into the live scan. De-duplicated by
    /// normalized bundle id + version + build, live copies win.
    static func mergeInstalledApps(scanned: [InstalledApp], cached: [InstalledApp])
        -> (apps: [InstalledApp], cacheContribution: Int) {
        func key(_ app: InstalledApp) -> String {
            [BundleID.normalized(app.bundleIdentifier),
             app.version ?? "", app.buildVersion ?? ""].joined(separator: "|")
        }
        var seen = Set(scanned.map(key))
        var apps = scanned
        var contribution = 0
        for app in cached where seen.insert(key(app)).inserted {
            apps.append(app)
            contribution += 1
        }
        return (apps, contribution)
    }

    /// Persists the installed list to UserDefaults and to a JSON file in
    /// each resolvable app group. Best-effort; failures are ignored.
    /// Only called from the primary instance, so the cache is overwritten
    /// with the current truth whenever the primary scan runs.
    static func cacheInstalledApps(_ apps: [InstalledApp]) {
        guard let data = encodeCachedInstalledApps(apps) else { return }
        AppDefaults.store.set(data, forKey: cachedInstalledAppsKey)
        for file in cacheFileURLs("installed.json") {
            try? FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try? data.write(to: file, options: [.atomic])
        }
    }

    /// App-group cache file first (shared across instances), then the
    /// UserDefaults copy.
    static func cachedInstalledApps() -> [InstalledApp] {
        for file in cacheFileURLs("installed.json") {
            guard let data = try? Data(contentsOf: file) else { continue }
            let apps = decodeCachedInstalledApps(data)
            if !apps.isEmpty { return apps }
        }
        guard let data = AppDefaults.store.data(forKey: cachedInstalledAppsKey) else {
            return []
        }
        return decodeCachedInstalledApps(data)
    }

    // MARK: Installed apps

    /// Accepts a picked folder that is `Applications`, `Documents`
    /// (containing Applications), or a HOME (containing Documents/Applications).
    static func applicationsDirectory(under folder: URL) -> URL? {
        let fm = FileManager.default
        let candidates = [
            folder,
            folder.appendingPathComponent("Applications", isDirectory: true),
            folder.appendingPathComponent("Documents/Applications", isDirectory: true),
            folder.appendingPathComponent("LiveContainer/Applications", isDirectory: true),
            folder.appendingPathComponent("LiveContainer/Shared/Applications", isDirectory: true),
            folder.appendingPathComponent("Shared/Applications", isDirectory: true),
        ]
        for candidate in candidates {
            guard let items = try? fm.contentsOfDirectory(
                at: candidate, includingPropertiesForKeys: nil) else { continue }
            if items.contains(where: { $0.pathExtension.lowercased() == "app" }) {
                return candidate
            }
        }
        return nil
    }

    static func installedApps(in applicationsDir: URL) -> [InstalledApp] {
        guard let bundles = try? FileManager.default.contentsOfDirectory(
            at: applicationsDir, includingPropertiesForKeys: nil) else { return [] }
        return bundles
            .filter { $0.pathExtension.lowercased() == "app" }
            .compactMap(installedApp(at:))
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func installedApp(at bundleURL: URL) -> InstalledApp? {
        guard let info = plistDictionary(at: bundleURL.appendingPathComponent("Info.plist")) else {
            return nil
        }
        // LiveContainer may rewrite the bundle id; the original is kept in
        // LCAppInfo.plist under LCOrignalBundleIdentifier (sic).
        let lcInfo = plistDictionary(at: bundleURL.appendingPathComponent("LCAppInfo.plist"))
        let originalID = stringValue(lcInfo?["LCOrignalBundleIdentifier"])
        let bundleID = (originalID?.isEmpty == false)
            ? originalID!
            : stringValue(info["CFBundleIdentifier"])
        guard let bundleID, !bundleID.trimmingCharacters(in: .whitespaces).isEmpty else {
            return nil
        }
        let name = stringValue(info["CFBundleDisplayName"])
            ?? stringValue(info["CFBundleName"])
            ?? bundleURL.deletingPathExtension().lastPathComponent
        // Aliases: every identifier this install might be listed under in
        // a source, so matching does not depend on one exact spelling.
        let relativeStem = stringValue(lcInfo?["relativeBundlePath"]).map {
            BundleID.folderStemAlias(
                URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent)
        }
        let aliases = [originalID,
                       stringValue(info["CFBundleIdentifier"]),
                       BundleID.folderStemAlias(
                           bundleURL.deletingPathExtension().lastPathComponent),
                       relativeStem]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return InstalledApp(
            bundleIdentifier: bundleID.trimmingCharacters(in: .whitespacesAndNewlines),
            bundleIDAliases: aliases,
            name: name,
            version: stringValue(info["CFBundleShortVersionString"]),
            buildVersion: stringValue(info["CFBundleVersion"]),
            bundlePath: bundleURL.path
        )
    }

    static func plistDictionary(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url),
              let object = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) else { return nil }
        return object as? [String: Any]
    }

    private static func stringValue(_ value: Any?) -> String? {
        switch value {
        case let string as String: return string
        case let number as NSNumber: return number.stringValue
        default: return nil
        }
    }

    // MARK: Manual folder bookmark

    static func saveFolderBookmark(_ url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data = try url.bookmarkData(
            options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        AppDefaults.store.set(data, forKey: folderBookmarkKey)
    }

    static func resolveBookmarkedFolder() -> URL? {
        guard let data = AppDefaults.store.data(forKey: folderBookmarkKey) else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: data, options: [],
                        relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    static func clearFolderBookmark() {
        AppDefaults.store.removeObject(forKey: folderBookmarkKey)
    }

    static var hasFolderBookmark: Bool {
        AppDefaults.store.data(forKey: folderBookmarkKey) != nil
    }
}
