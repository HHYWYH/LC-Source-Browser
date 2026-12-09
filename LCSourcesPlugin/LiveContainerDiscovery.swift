import Foundation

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
    static let appGroupIDs = ["group.com.kdt.livecontainer",
                              "group.com.SideStore.SideStore"]

    struct Result: Sendable {
        var homePath: String?
        var sourceURLs: [URL] = []
        /// True when `sourceURLs` came from the cross-instance cache rather
        /// than this instance's preferences (e.g. running in LC2, whose own
        /// preferences do not contain the primary's source list).
        var sourceURLsFromCache = false
        var installedApps: [InstalledApp] = []
        var usedManualFolder = false
    }

    static var homePath: String? {
        let value = ProcessInfo.processInfo.environment["LC_HOME_PATH"]
        return (value?.isEmpty == false) ? value : nil
    }

    static func discover() -> Result {
        var result = Result(homePath: homePath)

        if let homePath {
            let home = URL(fileURLWithPath: homePath, isDirectory: true)
            result.sourceURLs = sourceURLs(inPreferencesOf: home)
            result.installedApps = installedApps(
                in: home.appendingPathComponent("Documents/Applications", isDirectory: true))
        }
        // Shared apps live in the app group, visible to every LC instance.
        // As a guest we run with LiveContainer's entitlements, so its groups
        // resolve here; both known layouts are scanned and de-duplicated.
        var knownPaths = Set(result.installedApps.map(\.bundlePath))
        for groupID in appGroupIDs {
            guard let group = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: groupID) else { continue }
            for relative in ["LiveContainer/Applications", "LiveContainer/Shared/Applications"] {
                for app in installedApps(
                    in: group.appendingPathComponent(relative, isDirectory: true))
                where knownPaths.insert(app.bundlePath).inserted {
                    result.installedApps.append(app)
                }
            }
        }

        // Fallback / supplement: a folder the user picked manually.
        if let folder = resolveBookmarkedFolder() {
            let accessing = folder.startAccessingSecurityScopedResource()
            defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
            result.usedManualFolder = true
            if result.installedApps.isEmpty, let appsDir = applicationsDirectory(under: folder) {
                result.installedApps = installedApps(in: appsDir)
            }
            if result.sourceURLs.isEmpty {
                // The picked folder may be LC's Documents or its HOME.
                for candidate in [folder, folder.deletingLastPathComponent()] {
                    let urls = sourceURLs(inPreferencesOf: candidate)
                    if !urls.isEmpty { result.sourceURLs = urls; break }
                }
            }
        }

        // The source list lives in the PRIMARY instance's standard
        // UserDefaults, which a secondary instance (LC2/LC3) cannot see:
        // its own preferences are empty. So whenever we do read sources
        // from preferences, cache them where every instance can reach
        // them, and fall back to that cache when preferences yield none.
        if !result.sourceURLs.isEmpty {
            cacheSourceURLs(result.sourceURLs)
        } else {
            let cached = cachedSourceURLs()
            if !cached.isEmpty {
                result.sourceURLs = cached
                result.sourceURLsFromCache = true
            }
        }
        return result
    }

    // MARK: Sources

    /// Scans `Library/Preferences/*.plist` for one containing LCAltStoreSourceURLs.
    static func sourceURLs(inPreferencesOf home: URL) -> [URL] {
        let prefsDir = home.appendingPathComponent("Library/Preferences", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: prefsDir, includingPropertiesForKeys: nil) else { return [] }
        for file in files where file.pathExtension.lowercased() == "plist" {
            guard let data = try? Data(contentsOf: file),
                  let object = try? PropertyListSerialization.propertyList(
                    from: data, options: [], format: nil),
                  let dict = object as? [String: Any],
                  let strings = dict[sourceURLsKey] as? [String] else { continue }
            let urls = strings.compactMap(parseSourceURLString)
            if !urls.isEmpty { return urls }
        }
        return []
    }

    static var manualSourceURLs: [URL] {
        get {
            (UserDefaults.standard.stringArray(forKey: manualSourceURLsKey) ?? [])
                .compactMap(URL.init(string:))
        }
        set {
            UserDefaults.standard.set(newValue.map(\.absoluteString), forKey: manualSourceURLsKey)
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

    private static func sourceCacheFileURL(inGroup groupID: String) -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appendingPathComponent("LiveContainer/SourceBrowser/sources.json",
                                    isDirectory: false)
    }

    /// Persists the source list to UserDefaults and to a JSON file in each
    /// resolvable app group, so a launch from LC2/LC3 (which cannot read
    /// the primary's preferences) can still show the added sources.
    /// Failures are ignored: the cache is best-effort.
    static func cacheSourceURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        UserDefaults.standard.set(urls.map(\.absoluteString),
                                  forKey: cachedSourceURLsKey)
        guard let data = encodeCachedSourceURLs(urls) else { return }
        for groupID in appGroupIDs {
            guard let file = sourceCacheFileURL(inGroup: groupID) else { continue }
            try? FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try? data.write(to: file, options: [.atomic])
        }
    }

    /// App-group cache file first (shared across instances), then the
    /// UserDefaults copy.
    static func cachedSourceURLs() -> [URL] {
        for groupID in appGroupIDs {
            guard let file = sourceCacheFileURL(inGroup: groupID),
                  let data = try? Data(contentsOf: file) else { continue }
            let urls = decodeCachedSourceURLs(data)
            if !urls.isEmpty { return urls }
        }
        return (UserDefaults.standard.stringArray(forKey: cachedSourceURLsKey) ?? [])
            .compactMap(parseSourceURLString)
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
        guard let bundleID, !bundleID.isEmpty else { return nil }
        let name = stringValue(info["CFBundleDisplayName"])
            ?? stringValue(info["CFBundleName"])
            ?? bundleURL.deletingPathExtension().lastPathComponent
        return InstalledApp(
            bundleIdentifier: bundleID,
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
        UserDefaults.standard.set(data, forKey: folderBookmarkKey)
    }

    static func resolveBookmarkedFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: folderBookmarkKey) else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: data, options: [],
                        relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    static func clearFolderBookmark() {
        UserDefaults.standard.removeObject(forKey: folderBookmarkKey)
    }

    static var hasFolderBookmark: Bool {
        UserDefaults.standard.data(forKey: folderBookmarkKey) != nil
    }
}
