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
    /// Parsed once at decode/init; date parsing is far too expensive to
    /// repeat on every list render / sort comparison.
    var date: Date?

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
        self.date = DateParsing.parse(dateString)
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
        date = DateParsing.parse(dateString)
    }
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
    /// Precomputed at decode: `versions.max` with version comparisons
    /// must not run per render/sort comparison.
    var latestVersion: AppVersion?
    var versionsDescending: [AppVersion]

    enum CodingKeys: String, CodingKey {
        case name, bundleIdentifier, developerName, subtitle, localizedDescription
        case iconURL, category, screenshots, versions
        // Legacy (pre-versions) fields
        case version, buildVersion, versionDate, date, releaseDate, versionDescription
        case downloadURL, size, minOSVersion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = Flexible.decodeString(c, .name) ?? L10n.t("未知 App", "Unknown App")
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
        latestVersion = decodedVersions.max {
            VersionComparator.compareVersions($0, $1) == .orderedAscending
        }
        versionsDescending = decodedVersions.sorted {
            VersionComparator.compareVersions($0, $1) == .orderedDescending
        }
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
                    let order = VersionComparator.compare(existing.version ?? "0",
                                                          app.version ?? "0")
                    if order == .orderedAscending || (order == .orderedSame
                        && VersionComparator.compareBuild(existing.buildVersion,
                                                          app.buildVersion) == .orderedAscending) {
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

/// Release-notes text handling (pure, unit-tested).
enum ReleaseNotes {
    /// Trimmed text, or nil when nil/blank. Normalizes CRLF (common in
    /// GitHub-sourced notes) to LF so rendering and comparison agree.
    static func cleaned(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let text = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Notes to display alongside an introduction: nil when the notes
    /// are blank or duplicate the introduction (ignoring surrounding
    /// whitespace and line-ending differences).
    static func displayText(notes: String?, introduction: String?) -> String? {
        guard let notes = cleaned(notes) else { return nil }
        if let introduction = cleaned(introduction), introduction == notes {
            return nil
        }
        return notes
    }

    /// Long notes start collapsed in the detail page.
    static func isLong(_ text: String) -> Bool {
        text.count > 600
            || text.components(separatedBy: "\n").count > 12
    }
}

// MARK: - Flattened list entry (one app from one source)

struct AppEntry: Identifiable, Sendable, Equatable {
    var id: String
    var app: SourceApp
    var sourceName: String
    var sourceURL: URL
    var installed: InstalledApp? {
        didSet { rawUpdateInfo = Self.makeRawUpdateInfo(installed: installed,
                                                        latest: latestVersion) }
    }
    /// Set by AppState from persisted user preferences.
    var isFavorite = false
    /// True when the user ignored the currently offered update version.
    var updateIgnored = false

    // Derived fields, computed once in init (off the main actor when
    // built by AppState). Rendering, filtering and sorting must only
    // read stored values: recomputing these per access (version max,
    // date parsing, formatters, URL resolution) froze scrolling.
    var latestVersion: AppVersion?
    var iconURL: URL?
    var screenshotURLs: [URL]
    var downloadURL: URL?
    var introduction: String?
    /// Latest version's release notes, shown in their own detail
    /// section. Nil when absent/blank or identical to the introduction
    /// (some sources copy the same text into both fields).
    var latestReleaseNotes: String?
    var shortDescription: String?
    var categoryName: String?
    var formattedSize: String?
    var formattedDate: String?
    var installDeepLink: URL?
    var showsNewBadge: Bool
    var versionsDescending: [AppVersion]
    var rawUpdateInfo: UpdateInfo?
    var searchHaystack: String
    /// Card meta line without the category: min OS · size · date · source.
    var metaText: String
    var latestReleaseDate: Date?
    var latestSize: Int64?

    init(app: SourceApp, sourceName: String, sourceURL: URL, installed: InstalledApp?,
         occurrence: Int = 0) {
        // occurrence keeps ids unique when one source lists the same app twice.
        self.id = "\(sourceURL.absoluteString)|\(app.bundleIdentifier)|\(app.name)|\(occurrence)"
        self.app = app
        self.sourceName = sourceName
        self.sourceURL = sourceURL
        self.installed = installed
        let latest = app.latestVersion
        self.latestVersion = latest
        self.iconURL = URLResolving.resolve(app.iconURLString, relativeTo: sourceURL)
        self.screenshotURLs = app.screenshotURLStrings.compactMap {
            URLResolving.resolve($0, relativeTo: sourceURL)
        }
        let download = URLResolving.resolve(latest?.downloadURLString,
                                            relativeTo: sourceURL)
        self.downloadURL = download
        // Introduction is the app-level description only. Release notes
        // get their own section; previously they were hidden whenever an
        // introduction existed, and mislabeled as the introduction when
        // it did not.
        let intro = ReleaseNotes.cleaned(app.localizedDescription)
            ?? ReleaseNotes.cleaned(app.subtitle)
        self.introduction = intro
        self.latestReleaseNotes = ReleaseNotes.displayText(
            notes: latest?.localizedDescription, introduction: intro)
        if let text = ReleaseNotes.cleaned(app.subtitle) {
            self.shortDescription = text
        } else {
            // Cards keep the old fallback chain so list descriptions do
            // not regress for sources that only provide release notes.
            self.shortDescription = intro ?? self.latestReleaseNotes
        }
        self.categoryName = Self.localizedCategory(app.category)
        self.formattedSize = latest?.size.map(Self.formatSize)
        self.formattedDate = latest?.date.map(Self.formatDate)
        if let download {
            var components = URLComponents()
            components.scheme = "livecontainer"
            components.host = "install"
            components.queryItems = [URLQueryItem(name: "url",
                                                  value: download.absoluteString)]
            self.installDeepLink = components.url
        } else {
            self.installDeepLink = nil
        }
        self.showsNewBadge = Self.isNewRelease(date: latest?.date, now: Date())
        self.versionsDescending = app.versionsDescending
        self.rawUpdateInfo = Self.makeRawUpdateInfo(installed: installed,
                                                    latest: latest)
        self.searchHaystack = [app.name, app.developerName ?? "",
                               app.bundleIdentifier, sourceName,
                               self.categoryName ?? "", app.subtitle ?? ""]
            .joined(separator: " ").lowercased()
        var metaParts: [String] = []
        if let minOS = latest?.minOSVersion, !minOS.isEmpty {
            metaParts.append("iOS \(minOS)+")
        }
        if let formattedSize = self.formattedSize { metaParts.append(formattedSize) }
        if let formattedDate = self.formattedDate { metaParts.append(formattedDate) }
        metaParts.append(sourceName)
        self.metaText = metaParts.joined(separator: " · ")
        self.latestReleaseDate = latest?.date
        self.latestSize = latest?.size
    }

    var isInstalled: Bool { installed != nil }

    /// Non-nil when an update is available and not ignored by the user.
    var updateInfo: UpdateInfo? {
        updateIgnored ? nil : rawUpdateInfo
    }

    /// Latest version released within the last 7 days.
    func isNewRelease(now: Date = Date()) -> Bool {
        Self.isNewRelease(date: latestReleaseDate, now: now)
    }

    static func isNewRelease(date: Date?, now: Date) -> Bool {
        guard let date else { return false }
        let age = now.timeIntervalSince(date)
        return age >= -86_400 && age <= 7 * 86_400
    }

    func downloadURL(for version: AppVersion) -> URL? {
        URLResolving.resolve(version.downloadURLString, relativeTo: sourceURL)
    }

    static func makeRawUpdateInfo(installed: InstalledApp?,
                                  latest: AppVersion?) -> UpdateInfo? {
        guard let installed, let installedVersion = installed.version,
              let latest else { return nil }
        let order = VersionComparator.compare(installedVersion, latest.version)
        if order == .orderedAscending {
            return UpdateInfo(installedVersion: installedVersion,
                              latestVersion: latest.version,
                              latestBuildVersion: latest.buildVersion)
        }
        if order == .orderedSame,
           VersionComparator.compareBuild(installed.buildVersion,
                                          latest.buildVersion) == .orderedAscending {
            return UpdateInfo(installedVersion: installedVersion,
                              latestVersion: latest.version,
                              latestBuildVersion: latest.buildVersion)
        }
        return nil
    }

    /// Display category: common AltStore category keys localized to
    /// the UI language, anything else shown as the source provided it.
    static func localizedCategory(_ rawCategory: String?) -> String? {
        guard let raw = rawCategory?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        if let pair = categoryNames[raw.lowercased()] {
            return L10n.t(pair.0, pair.1)
        }
        return raw
    }

    private static let categoryNames: [String: (String, String)] = [
        "utilities": ("工具", "Utilities"), "utility": ("工具", "Utilities"), "tools": ("工具", "Utilities"),
        "games": ("游戏", "Games"), "game": ("游戏", "Games"),
        "entertainment": ("娱乐", "Entertainment"),
        "social": ("社交", "Social"), "social-networking": ("社交", "Social"),
        "photo-video": ("照片与视频", "Photo & Video"), "photo & video": ("照片与视频", "Photo & Video"),
        "photography": ("照片与视频", "Photo & Video"),
        "productivity": ("效率", "Productivity"),
        "developer": ("开发者", "Developer Tools"), "developer-tools": ("开发者", "Developer Tools"),
        "lifestyle": ("生活", "Lifestyle"), "education": ("教育", "Education"), "finance": ("财务", "Finance"),
        "health-fitness": ("健康健美", "Health & Fitness"), "health & fitness": ("健康健美", "Health & Fitness"),
        "music": ("音乐", "Music"), "news": ("新闻", "News"), "reference": ("参考", "Reference"),
        "sports": ("体育", "Sports"), "travel": ("旅游", "Travel"), "weather": ("天气", "Weather"),
        "business": ("商务", "Business"), "graphics-design": ("图形与设计", "Graphics & Design"),
        "food-drink": ("美食佳饮", "Food & Drink"), "food & drink": ("美食佳饮", "Food & Drink"),
        "kids": ("儿童", "Kids"), "shopping": ("购物", "Shopping"), "stickers": ("贴纸", "Stickers"),
        "navigation": ("导航", "Navigation"), "medical": ("医疗", "Medical"), "books": ("图书", "Books"),
    ]

    /// Cheap byte-count formatting (ByteCountFormatter per entry was
    /// measurable when building hundreds of entries).
    static func formatSize(_ bytes: Int64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(bytes)
        var unit = 0
        while value >= 1000, unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        if unit == 0 { return "\(bytes) B" }
        return String(format: value >= 100 ? "%.0f %@" : "%.1f %@",
                      value, units[unit])
    }

    static func formatDate(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day],
                                                    from: date)
        return String(format: "%d-%02d-%02d",
                      parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Card-relevant equality: lets SwiftUI skip re-rendering unchanged
    /// cards and lets AppState skip republishing identical lists.
    static func == (lhs: AppEntry, rhs: AppEntry) -> Bool {
        lhs.id == rhs.id
            && lhs.installed == rhs.installed
            && lhs.isFavorite == rhs.isFavorite
            && lhs.updateIgnored == rhs.updateIgnored
            && lhs.latestVersion == rhs.latestVersion
            && lhs.versionsDescending == rhs.versionsDescending
            && lhs.screenshotURLs == rhs.screenshotURLs
            && lhs.app.name == rhs.app.name
            && lhs.app.bundleIdentifier == rhs.app.bundleIdentifier
            && lhs.app.developerName == rhs.app.developerName
            && lhs.app.subtitle == rhs.app.subtitle
            && lhs.iconURL == rhs.iconURL
            && lhs.downloadURL == rhs.downloadURL
            && lhs.categoryName == rhs.categoryName
            && lhs.sourceName == rhs.sourceName
            && lhs.rawUpdateInfo == rhs.rawUpdateInfo
            && lhs.showsNewBadge == rhs.showsNewBadge
            && lhs.metaText == rhs.metaText
            && lhs.shortDescription == rhs.shortDescription
            && lhs.introduction == rhs.introduction
            && lhs.latestReleaseNotes == rhs.latestReleaseNotes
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
        case .recentlyUpdated: return L10n.t("最近更新", "Recently Updated")
        case .name: return L10n.t("名称", "Name")
        case .size: return L10n.t("大小", "Size")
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
                let dateA = a.latestReleaseDate, dateB = b.latestReleaseDate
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
                let sizeA = a.latestSize, sizeB = b.latestSize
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
            if let whole = Int(exactly: value) { return String(whole) }
            return String(value)
        }
        return nil
    }

    static func decodeInt64<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int64? {
        if let value = try? c.decodeIfPresent(Int64.self, forKey: key) { return value }
        if let value = try? c.decodeIfPresent(Double.self, forKey: key) {
            return Int64(exactly: value.rounded(.towardZero))
        }
        if let value = try? c.decodeIfPresent(String.self, forKey: key) { return Int64(value) }
        return nil
    }
}
