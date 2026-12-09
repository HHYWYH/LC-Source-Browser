import Foundation

// MARK: - AltStore source models

struct AltStoreSource: Decodable, Sendable {
    var name: String?
    var identifier: String?
    var apps: [SourceApp]

    enum CodingKeys: String, CodingKey { case name, identifier, apps }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        identifier = try c.decodeIfPresent(String.self, forKey: .identifier)
        apps = try c.decodeIfPresent([SourceApp].self, forKey: .apps) ?? []
    }
}

struct AppVersion: Decodable, Sendable, Hashable {
    var version: String
    var buildVersion: String?
    var dateString: String?
    var localizedDescription: String?
    var downloadURLString: String?
    var size: Int64?
    var minOSVersion: String?

    enum CodingKeys: String, CodingKey {
        case version, buildVersion, date, versionDate, releaseDate, localizedDescription
        case versionDescription, downloadURL, size, minOSVersion
    }

    init(version: String, buildVersion: String? = nil, dateString: String? = nil,
         localizedDescription: String? = nil, downloadURLString: String? = nil,
         size: Int64? = nil, minOSVersion: String? = nil) {
        self.version = version
        self.buildVersion = buildVersion
        self.dateString = dateString
        self.localizedDescription = localizedDescription
        self.downloadURLString = downloadURLString
        self.size = size
        self.minOSVersion = minOSVersion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = Flexible.decodeString(c, .version) ?? "0"
        buildVersion = Flexible.decodeString(c, .buildVersion)
        dateString = Flexible.decodeString(c, .releaseDate)
            ?? Flexible.decodeString(c, .date) ?? Flexible.decodeString(c, .versionDate)
        localizedDescription = Flexible.decodeString(c, .localizedDescription)
            ?? Flexible.decodeString(c, .versionDescription)
        downloadURLString = Flexible.decodeString(c, .downloadURL)
        size = Flexible.decodeInt64(c, .size)
        minOSVersion = Flexible.decodeString(c, .minOSVersion)
    }

    var date: Date? { DateParsing.parse(dateString) }
}

struct SourceApp: Decodable, Sendable {
    var name: String
    var bundleIdentifier: String
    var developerName: String?
    var subtitle: String?
    var localizedDescription: String?
    var iconURLString: String?
    var category: String?
    var screenshotURLStrings: [String]
    var versions: [AppVersion]

    enum CodingKeys: String, CodingKey {
        case name, bundleIdentifier, developerName, subtitle, localizedDescription
        case iconURL, category, screenshots, versions
        // Legacy (pre-versions) fields
        case version, buildVersion, versionDate, date, releaseDate, versionDescription
        case downloadURL, size, minOSVersion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = Flexible.decodeString(c, .name) ?? "未知 App"
        bundleIdentifier = Flexible.decodeString(c, .bundleIdentifier) ?? ""
        developerName = Flexible.decodeString(c, .developerName)
        subtitle = Flexible.decodeString(c, .subtitle)
        localizedDescription = Flexible.decodeString(c, .localizedDescription)
        iconURLString = Flexible.decodeString(c, .iconURL)
        category = Flexible.decodeString(c, .category)
        screenshotURLStrings = Self.decodeScreenshots(c)
        let versionsOrNil = (try? c.decodeIfPresent([AppVersion].self, forKey: .versions)) ?? nil
        var decodedVersions = versionsOrNil ?? []
        if decodedVersions.isEmpty, let legacyVersion = Flexible.decodeString(c, .version) {
            decodedVersions = [AppVersion(
                version: legacyVersion,
                buildVersion: Flexible.decodeString(c, .buildVersion),
                dateString: Flexible.decodeString(c, .releaseDate)
                    ?? Flexible.decodeString(c, .versionDate) ?? Flexible.decodeString(c, .date),
                localizedDescription: Flexible.decodeString(c, .versionDescription),
                downloadURLString: Flexible.decodeString(c, .downloadURL),
                size: Flexible.decodeInt64(c, .size),
                minOSVersion: Flexible.decodeString(c, .minOSVersion)
            )]
        }
        versions = decodedVersions
    }

    /// Screenshots may be ["https://…"], [{"imageURL": "https://…"}, …],
    /// or AltStore's device-keyed form {"iphone": […], "ipad": […]}.
    private static func decodeScreenshots(_ c: KeyedDecodingContainer<CodingKeys>) -> [String] {
        guard c.contains(.screenshots) else { return [] }
        struct Shot: Decodable {
            var imageURL: String?
            var url: String?
        }
        struct AnyShot: Decodable {
            var value: String?
            init(from decoder: Decoder) throws {
                if let s = try? decoder.singleValueContainer().decode(String.self) {
                    value = s
                } else if let shot = try? Shot(from: decoder) {
                    value = shot.imageURL ?? shot.url
                } else {
                    value = nil
                }
            }
        }
        if let byDevice = try? c.decode([String: [AnyShot]].self, forKey: .screenshots) {
            // iPhone shots first, then any other device class, de-duplicated.
            var seen = Set<String>()
            var result: [String] = []
            for key in ["iphone", "ipad"] + byDevice.keys.sorted() {
                for shot in byDevice[key] ?? [] {
                    if let value = shot.value, seen.insert(value).inserted {
                        result.append(value)
                    }
                }
            }
            return result
        }
        if let strings = try? c.decode([String].self, forKey: .screenshots) {
            return strings
        }
        if let objects = try? c.decode([Shot].self, forKey: .screenshots) {
            return objects.compactMap { $0.imageURL ?? $0.url }
        }
        // Mixed arrays: decode element-by-element, skipping anything unusable.
        if let mixed = try? c.decode([AnyShot].self, forKey: .screenshots) {
            return mixed.compactMap(\.value)
        }
        return []
    }

    /// Highest version in the source (version first, then buildVersion).
    var latestVersion: AppVersion? {
        versions.max { VersionComparator.compareVersions($0, $1) == .orderedAscending }
    }
}

// MARK: - Installed apps

struct InstalledApp: Sendable, Hashable, Codable {
    var bundleIdentifier: String
    /// Other identifiers this install may be known by: the original
    /// LCOrignalBundleIdentifier, CFBundleIdentifier, and the bundle
    /// folder-name stem. Sources do not always use the same one.
    var bundleIDAliases: [String] = []
    var name: String
    var version: String?
    var buildVersion: String?
    var bundlePath: String

    enum CodingKeys: String, CodingKey {
        case bundleIdentifier, bundleIDAliases, name, version, buildVersion, bundlePath
    }

    init(bundleIdentifier: String, bundleIDAliases: [String] = [], name: String,
         version: String?, buildVersion: String?, bundlePath: String) {
        self.bundleIdentifier = bundleIdentifier
        self.bundleIDAliases = bundleIDAliases
        self.name = name
        self.version = version
        self.buildVersion = buildVersion
        self.bundlePath = bundlePath
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleIdentifier = try c.decode(String.self, forKey: .bundleIdentifier)
        // Tolerate cache entries written before aliases existed.
        bundleIDAliases = try c.decodeIfPresent([String].self, forKey: .bundleIDAliases) ?? []
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? bundleIdentifier
        version = try c.decodeIfPresent(String.self, forKey: .version)
        buildVersion = try c.decodeIfPresent(String.self, forKey: .buildVersion)
        bundlePath = try c.decodeIfPresent(String.self, forKey: .bundlePath) ?? ""
    }

    /// Primary identifier plus aliases, trimmed and de-duplicated.
    var allBundleIdentifiers: [String] {
        var seen = Set<String>()
        return ([bundleIdentifier] + bundleIDAliases).compactMap { raw in
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, seen.insert(BundleID.normalized(value)).inserted else {
                return nil
            }
            return value
        }
    }
}

/// Bundle-id normalization and matching helpers (pure, unit-tested).
enum BundleID {
    static func normalized(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// LiveContainer names duplicate installs "<bundleId>_<timestamp>.app";
    /// strip a trailing "_<digits>" so the folder stem can match the source.
    static func folderStemAlias(_ stem: String) -> String {
        var value = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        while let underscore = value.lastIndex(of: "_") {
            let suffix = value[value.index(after: underscore)...]
            guard !suffix.isEmpty, suffix.allSatisfy(\.isNumber) else { break }
            value = String(value[..<underscore])
        }
        return value
    }
}

enum InstalledAppMatching {
    /// Normalized identifier (primary + aliases) -> newest installed copy.
    static func index(_ apps: [InstalledApp]) -> [String: InstalledApp] {
        var result: [String: InstalledApp] = [:]
        for app in apps {
            for identifier in app.allBundleIdentifiers {
                let key = BundleID.normalized(identifier)
                if let existing = result[key] {
                    if VersionComparator.compare(existing.version ?? "0",
                                                 app.version ?? "0") == .orderedAscending {
                        result[key] = app
                    }
                } else {
                    result[key] = app
                }
            }
        }
        return result
    }

    static func match(sourceBundleIdentifier: String,
                      in index: [String: InstalledApp]) -> InstalledApp? {
        index[BundleID.normalized(sourceBundleIdentifier)]
    }
}

// MARK: - Flattened list entry (one app from one source)

struct AppEntry: Identifiable, Sendable {
    var id: String
    var app: SourceApp
    var sourceName: String
    var sourceURL: URL
    var installed: InstalledApp?
    /// Set by AppState from persisted user preferences.
    var isFavorite = false
    /// True when the user ignored the currently offered update version.
    var updateIgnored = false

    init(app: SourceApp, sourceName: String, sourceURL: URL, installed: InstalledApp?,
         occurrence: Int = 0) {
        // occurrence keeps ids unique when one source lists the same app twice.
        self.id = "\(sourceURL.absoluteString)|\(app.bundleIdentifier)|\(app.name)|\(occurrence)"
        self.app = app
        self.sourceName = sourceName
        self.sourceURL = sourceURL
        self.installed = installed
    }

    var latestVersion: AppVersion? { app.latestVersion }

    var iconURL: URL? { URLResolving.resolve(app.iconURLString, relativeTo: sourceURL) }
    var screenshotURLs: [URL] {
        app.screenshotURLStrings.compactMap { URLResolving.resolve($0, relativeTo: sourceURL) }
    }
    var downloadURL: URL? {
        URLResolving.resolve(latestVersion?.downloadURLString, relativeTo: sourceURL)
    }

    /// Program introduction: app-level description first, then the version's.
    var introduction: String? {
        if let text = app.localizedDescription, !text.isEmpty { return text }
        if let text = latestVersion?.localizedDescription, !text.isEmpty { return text }
        return app.subtitle
    }

    /// One- or two-line summary for list cards: subtitle first.
    var shortDescription: String? {
        if let text = app.subtitle, !text.isEmpty { return text }
        return introduction
    }

    /// Display category: common AltStore category keys localized to Chinese,
    /// anything else shown as the source provided it.
    var categoryName: String? {
        guard let raw = app.category?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        let localized: [String: String] = [
            "utilities": "工具", "utility": "工具", "tools": "工具",
            "games": "游戏", "game": "游戏",
            "entertainment": "娱乐",
            "social": "社交", "social-networking": "社交",
            "photo-video": "照片与视频", "photo & video": "照片与视频",
            "photography": "照片与视频",
            "productivity": "效率",
            "developer": "开发者", "developer-tools": "开发者",
            "lifestyle": "生活", "education": "教育", "finance": "财务",
            "health-fitness": "健康健美", "health & fitness": "健康健美",
            "music": "音乐", "news": "新闻", "reference": "参考",
            "sports": "体育", "travel": "旅游", "weather": "天气",
            "business": "商务", "graphics-design": "图形与设计",
            "food-drink": "美食佳饮", "food & drink": "美食佳饮",
            "kids": "儿童", "shopping": "购物", "stickers": "贴纸",
            "navigation": "导航", "medical": "医疗", "books": "图书",
        ]
        return localized[raw.lowercased()] ?? raw
    }

    var formattedSize: String? {
        guard let size = latestVersion?.size else { return nil }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var formattedDate: String? {
        guard let date = latestVersion?.date else { return nil }
        return date.formatted(.dateTime.year().month().day())
    }

    /// livecontainer://install?url=<percent-encoded downloadURL>
    var installDeepLink: URL? {
        guard let downloadURL else { return nil }
        var components = URLComponents()
        components.scheme = "livecontainer"
        components.host = "install"
        components.queryItems = [URLQueryItem(name: "url", value: downloadURL.absoluteString)]
        return components.url
    }

    var isInstalled: Bool { installed != nil }

    /// Latest version released within the last 7 days.
    func isNewRelease(now: Date = Date()) -> Bool {
        guard let date = latestVersion?.date else { return false }
        let age = now.timeIntervalSince(date)
        return age >= -86_400 && age <= 7 * 86_400
    }

    /// Versions newest-first, for the detail-page history list.
    var versionsDescending: [AppVersion] {
        app.versions.sorted {
            VersionComparator.compareVersions($0, $1) == .orderedDescending
        }
    }

    func downloadURL(for version: AppVersion) -> URL? {
        URLResolving.resolve(version.downloadURLString, relativeTo: sourceURL)
    }

    /// Update offered by the source, ignoring the user's ignore choice.
    var rawUpdateInfo: UpdateInfo? {
        guard let installed, let installedVersion = installed.version,
              let latest = latestVersion else { return nil }
        let order = VersionComparator.compare(installedVersion, latest.version)
        if order == .orderedAscending {
            return UpdateInfo(installedVersion: installedVersion, latestVersion: latest.version,
                              latestBuildVersion: latest.buildVersion)
        }
        if order == .orderedSame,
           VersionComparator.compareBuild(installed.buildVersion, latest.buildVersion) == .orderedAscending {
            return UpdateInfo(installedVersion: installedVersion, latestVersion: latest.version,
                              latestBuildVersion: latest.buildVersion)
        }
        return nil
    }

    /// Non-nil when an update is available and not ignored by the user.
    var updateInfo: UpdateInfo? {
        updateIgnored ? nil : rawUpdateInfo
    }
}

/// An install/update launched from this app, tracked so the installed
/// list can auto-refresh once LiveContainer finishes (pure, unit-tested).
struct PendingInstall: Sendable, Equatable {
    /// Normalized (trimmed, lowercased) source bundle identifier.
    var bundleIdentifier: String
    var expectedVersion: String?
    var expectedBuildVersion: String?
    var launchedAt: Date
    /// True when installing a specific (e.g. older) version: only an
    /// exact version/build match counts as completion.
    var exactVersionMatch = false

    init(bundleIdentifier: String, expectedVersion: String?,
         expectedBuildVersion: String? = nil, exactVersionMatch: Bool = false,
         launchedAt: Date = Date()) {
        self.bundleIdentifier = BundleID.normalized(bundleIdentifier)
        self.expectedVersion = expectedVersion
        self.expectedBuildVersion = expectedBuildVersion
        self.exactVersionMatch = exactVersionMatch
        self.launchedAt = launchedAt
    }

    /// True once a matching install exists at (or beyond) the expected
    /// version/build. With no expected version, any matching install counts.
    func isSatisfied(by installed: InstalledApp?) -> Bool {
        guard let installed else { return false }
        guard let expectedVersion else { return true }
        guard let installedVersion = installed.version else { return false }
        let order = VersionComparator.compare(installedVersion, expectedVersion)
        if exactVersionMatch {
            guard order == .orderedSame else { return false }
            guard let expectedBuildVersion else { return true }
            return VersionComparator.compareBuild(installed.buildVersion,
                                                  expectedBuildVersion) == .orderedSame
        }
        if order == .orderedDescending { return true }
        guard order == .orderedSame else { return false }
        guard let expectedBuildVersion else { return true }
        return VersionComparator.compareBuild(installed.buildVersion,
                                              expectedBuildVersion) != .orderedAscending
    }
}

struct UpdateInfo: Sendable, Hashable {
    var installedVersion: String
    var latestVersion: String
    var latestBuildVersion: String?
}

// MARK: - Sorting / favorites / ignored versions (pure, unit-tested)

enum EntrySortOrder: String, CaseIterable, Sendable {
    case recentlyUpdated
    case name
    case size

    var title: String {
        switch self {
        case .recentlyUpdated: return "最近更新"
        case .name: return "名称"
        case .size: return "大小"
        }
    }
}

enum EntrySorting {
    static func sorted(_ entries: [AppEntry], order: EntrySortOrder) -> [AppEntry] {
        switch order {
        case .recentlyUpdated:
            // Updatable pinned first (favorites among them first of all),
            // then release date descending; undated entries last.
            return entries.sorted { a, b in
                let tierA = tier(a), tierB = tier(b)
                if tierA != tierB { return tierA < tierB }
                let dateA = a.latestVersion?.date, dateB = b.latestVersion?.date
                if dateA != dateB {
                    guard let dateA else { return false }
                    guard let dateB else { return true }
                    return dateA > dateB
                }
                return nameOrder(a, b)
            }
        case .name:
            return entries.sorted(by: nameOrder)
        case .size:
            return entries.sorted { a, b in
                let sizeA = a.latestVersion?.size, sizeB = b.latestVersion?.size
                if sizeA != sizeB {
                    guard let sizeA else { return false }
                    guard let sizeB else { return true }
                    return sizeA > sizeB
                }
                return nameOrder(a, b)
            }
        }
    }

    private static func tier(_ entry: AppEntry) -> Int {
        if entry.updateInfo != nil { return entry.isFavorite ? 0 : 1 }
        return 2
    }

    private static func nameOrder(_ a: AppEntry, _ b: AppEntry) -> Bool {
        a.app.name.localizedCaseInsensitiveCompare(b.app.name) == .orderedAscending
    }
}

/// Favorite bundle identifiers (normalized), persisted as a string array.
enum FavoriteApps {
    static func toggled(_ favorites: Set<String>, bundleIdentifier: String) -> Set<String> {
        var result = favorites
        let key = BundleID.normalized(bundleIdentifier)
        if result.contains(key) { result.remove(key) } else { result.insert(key) }
        return result
    }

    static func contains(_ favorites: Set<String>, bundleIdentifier: String) -> Bool {
        favorites.contains(BundleID.normalized(bundleIdentifier))
    }
}

/// Ignored update versions, keyed "bundle|version|build" (bundle normalized).
/// A newer version than the ignored one does not match and reappears.
enum IgnoredVersions {
    static func key(bundleIdentifier: String, version: String,
                    buildVersion: String?) -> String {
        "\(BundleID.normalized(bundleIdentifier))|\(version)|\(buildVersion ?? "")"
    }

    static func isIgnored(_ ignored: Set<String>, bundleIdentifier: String,
                          version: String, buildVersion: String?) -> Bool {
        ignored.contains(key(bundleIdentifier: bundleIdentifier,
                             version: version, buildVersion: buildVersion))
    }
}

// MARK: - Helpers

enum URLResolving {
    static func resolve(_ string: String?, relativeTo base: URL) -> URL? {
        guard let string, !string.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        if let absolute = URL(string: string), absolute.scheme != nil { return absolute }
        return URL(string: string, relativeTo: base)?.absoluteURL
    }
}

enum DateParsing {
    static func parse(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: string) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: string) { return date }
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            if let date = formatter.date(from: string) { return date }
        }
        return nil
    }
}

/// Tolerant scalar decoding: sources in the wild use both numbers and strings.
enum Flexible {
    static func decodeString<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> String? {
        if let value = try? c.decodeIfPresent(String.self, forKey: key) { return value }
        if let value = try? c.decodeIfPresent(Int.self, forKey: key) { return String(value) }
        if let value = try? c.decodeIfPresent(Double.self, forKey: key) {
            return value == value.rounded() ? String(Int(value)) : String(value)
        }
        return nil
    }

    static func decodeInt64<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int64? {
        if let value = try? c.decodeIfPresent(Int64.self, forKey: key) { return value }
        if let value = try? c.decodeIfPresent(Double.self, forKey: key) { return Int64(value) }
        if let value = try? c.decodeIfPresent(String.self, forKey: key) { return Int64(value) }
        return nil
    }
}
