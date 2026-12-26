import XCTest
@testable import LCSourcesPlugin

final class VersionComparatorTests: XCTestCase {
    func testNumericSegments() {
        XCTAssertEqual(VersionComparator.compare("1.9.0", "1.10.0"), .orderedAscending)
        XCTAssertEqual(VersionComparator.compare("2.0", "1.99.99"), .orderedDescending)
        XCTAssertEqual(VersionComparator.compare("1.0", "1.0.0"), .orderedSame)
        XCTAssertEqual(VersionComparator.compare("1.0", "1.0.1"), .orderedAscending)
    }

    func testLeadingVAndSeparators() {
        XCTAssertEqual(VersionComparator.compare("v1.2.3", "1.2.3"), .orderedSame)
        XCTAssertEqual(VersionComparator.compare("1.2-3", "1.2.4"), .orderedAscending)
        XCTAssertEqual(VersionComparator.compare("1_2", "1.10"), .orderedAscending)
    }

    func testNonNumericSegments() {
        XCTAssertEqual(VersionComparator.compare("1.0a", "1.0b"), .orderedAscending)
        XCTAssertEqual(VersionComparator.compare("1.0-beta", "1.0"), .orderedAscending)
        XCTAssertEqual(VersionComparator.compare("1.0-beta2", "1.0-beta10"), .orderedAscending)
        XCTAssertEqual(VersionComparator.compare("1.0-beta", "1.0-rc1"), .orderedAscending)
        XCTAssertEqual(VersionComparator.compare("1.1-beta", "1.0"), .orderedDescending)
    }

    func testBuildComparison() {
        XCTAssertEqual(VersionComparator.compareBuild("100", "200"), .orderedAscending)
        XCTAssertEqual(VersionComparator.compareBuild(nil, "1"), .orderedAscending)
        XCTAssertEqual(VersionComparator.compareBuild("5", "5"), .orderedSame)
    }
}

final class SourceDecodingTests: XCTestCase {
    private func decode(_ json: String) throws -> AltStoreSource {
        try JSONDecoder().decode(AltStoreSource.self, from: Data(json.utf8))
    }

    func testVersionsArrayAndScreenshotObjects() throws {
        let source = try decode("""
        {
          "name": "Demo Source",
          "identifier": "com.example.source",
          "apps": [{
            "name": "Demo",
            "bundleIdentifier": "com.example.demo",
            "developerName": "Example",
            "localizedDescription": "Intro",
            "iconURL": "icons/demo.png",
            "screenshots": [{"imageURL": "shots/1.png"}, "shots/2.png"],
            "versions": [
              {"version": "1.0", "buildVersion": "10", "date": "2026-01-01",
               "downloadURL": "https://example.com/demo-1.0.ipa", "size": 1024},
              {"version": "1.1", "buildVersion": 20, "versionDate": "2026-02-01T00:00:00Z",
               "localizedDescription": "What is new",
               "downloadURL": "apps/demo-1.1.ipa", "size": "2048"}
            ]
          }]
        }
        """)
        let app = try XCTUnwrap(source.apps.first)
        XCTAssertEqual(app.screenshotURLStrings, ["shots/1.png", "shots/2.png"])
        XCTAssertEqual(app.latestVersion?.version, "1.1")
        XCTAssertEqual(app.latestVersion?.buildVersion, "20")
        XCTAssertEqual(app.latestVersion?.size, 2048)
        XCTAssertNotNil(app.latestVersion?.date)

        let entry = AppEntry(
            app: app, sourceName: "Demo Source",
            sourceURL: URL(string: "https://example.com/source.json")!, installed: nil)
        XCTAssertEqual(entry.iconURL?.absoluteString, "https://example.com/icons/demo.png")
        XCTAssertEqual(entry.downloadURL?.absoluteString, "https://example.com/apps/demo-1.1.ipa")
        XCTAssertEqual(entry.introduction, "Intro")
    }

    func testLegacyFormat() throws {
        let source = try decode("""
        {
          "name": "Legacy",
          "apps": [{
            "name": "Old App",
            "bundleIdentifier": "com.example.old",
            "version": "3.2.1",
            "versionDate": "2025-12-01",
            "versionDescription": "Legacy notes",
            "downloadURL": "https://example.com/old.ipa",
            "size": 4096
          }]
        }
        """)
        let app = try XCTUnwrap(source.apps.first)
        XCTAssertEqual(app.latestVersion?.version, "3.2.1")
        XCTAssertEqual(app.latestVersion?.localizedDescription, "Legacy notes")
        XCTAssertEqual(app.latestVersion?.size, 4096)
    }

    func testReleaseDateAndDeviceKeyedScreenshots() throws {
        let source = try decode("""
        {"apps": [{"name": "A", "bundleIdentifier": "com.example.a",
          "screenshots": {"iphone": ["shots/phone.png"],
                           "ipad": [{"imageURL": "shots/pad.png"}, "shots/phone.png"]},
          "versions": [{"version": "1.0", "releaseDate": "2026-03-04T05:06:07Z",
                         "downloadURL": "https://example.com/a.ipa"}]}]}
        """)
        let app = try XCTUnwrap(source.apps.first)
        XCTAssertEqual(app.screenshotURLStrings, ["shots/phone.png", "shots/pad.png"])
        XCTAssertNotNil(app.latestVersion?.date)
    }

    func testLatestPicksHighestNotFirst() throws {
        let source = try decode("""
        {"apps": [{"name": "A", "bundleIdentifier": "com.example.a", "versions": [
          {"version": "2.0", "buildVersion": "1"},
          {"version": "1.9", "buildVersion": "999"},
          {"version": "2.0", "buildVersion": "2"}
        ]}]}
        """)
        XCTAssertEqual(source.apps.first?.latestVersion?.buildVersion, "2")
    }
}

final class ReleaseNotesTests: XCTestCase {
    private func entry(_ json: String) throws -> AppEntry {
        let source = try JSONDecoder().decode(
            AltStoreSource.self, from: Data(json.utf8))
        return AppEntry(app: source.apps[0], sourceName: "S",
                        sourceURL: URL(string: "https://example.com/s.json")!,
                        installed: nil)
    }

    func testNotesShownAlongsideIntroduction() throws {
        let entry = try entry("""
        {"apps": [{"name": "A", "bundleIdentifier": "com.example.a",
          "localizedDescription": "Intro",
          "versions": [{"version": "1.0",
                        "localizedDescription": "What is new",
                        "downloadURL": "https://example.com/a.ipa"}]}]}
        """)
        XCTAssertEqual(entry.introduction, "Intro")
        XCTAssertEqual(entry.latestReleaseNotes, "What is new")
    }

    func testNotesNotMislabeledAsIntroduction() throws {
        let entry = try entry("""
        {"apps": [{"name": "A", "bundleIdentifier": "com.example.a",
          "subtitle": "Short",
          "versions": [{"version": "1.0",
                        "localizedDescription": "What is new",
                        "downloadURL": "https://example.com/a.ipa"}]}]}
        """)
        XCTAssertEqual(entry.introduction, "Short")
        XCTAssertEqual(entry.latestReleaseNotes, "What is new")
        XCTAssertEqual(entry.shortDescription, "Short")
    }

    func testDuplicateNotesAreHidden() throws {
        let entry = try entry("""
        {"apps": [{"name": "A", "bundleIdentifier": "com.example.a",
          "localizedDescription": "Same text",
          "versions": [{"version": "1.0",
                        "localizedDescription": "  Same text\\r\\n",
                        "downloadURL": "https://example.com/a.ipa"}]}]}
        """)
        XCTAssertEqual(entry.introduction, "Same text")
        XCTAssertNil(entry.latestReleaseNotes)
    }

    func testBlankNotesAreHiddenAndCardFallbackKept() throws {
        let blank = try entry("""
        {"apps": [{"name": "A", "bundleIdentifier": "com.example.a",
          "versions": [{"version": "1.0", "localizedDescription": "  \\n ",
                        "downloadURL": "https://example.com/a.ipa"}]}]}
        """)
        XCTAssertNil(blank.latestReleaseNotes)

        let notesOnly = try entry("""
        {"apps": [{"name": "A", "bundleIdentifier": "com.example.a",
          "versions": [{"version": "1.0",
                        "localizedDescription": "Only notes",
                        "downloadURL": "https://example.com/a.ipa"}]}]}
        """)
        XCTAssertNil(notesOnly.introduction)
        XCTAssertEqual(notesOnly.latestReleaseNotes, "Only notes")
        XCTAssertEqual(notesOnly.shortDescription, "Only notes")
    }

    func testCleanedAndLengthHelpers() {
        XCTAssertEqual(ReleaseNotes.cleaned(" a\r\nb\r"), "a\nb")
        XCTAssertNil(ReleaseNotes.cleaned(" \n "))
        XCTAssertNil(ReleaseNotes.cleaned(nil))
        XCTAssertFalse(ReleaseNotes.isLong("short"))
        XCTAssertTrue(ReleaseNotes.isLong(String(repeating: "x", count: 601)))
        XCTAssertTrue(ReleaseNotes.isLong(
            (1...13).map { "line \($0)" }.joined(separator: "\n")))
    }
}

final class UpdateDetectionTests: XCTestCase {
    private func entry(installedVersion: String?, installedBuild: String? = nil,
                       sourceVersion: String, sourceBuild: String? = nil) throws -> AppEntry {
        let buildField = sourceBuild.map { ", \"buildVersion\": \"\($0)\"" } ?? ""
        let json = """
        {"apps": [{"name": "A", "bundleIdentifier": "com.example.a", "versions": [
          {"version": "\(sourceVersion)"\(buildField),
           "downloadURL": "https://example.com/a.ipa"}
        ]}]}
        """
        let source = try JSONDecoder().decode(AltStoreSource.self, from: Data(json.utf8))
        let installed = installedVersion.map {
            InstalledApp(bundleIdentifier: "com.example.a", name: "A",
                         version: $0, buildVersion: installedBuild, bundlePath: "/tmp/A.app")
        }
        return AppEntry(app: source.apps[0], sourceName: "S",
                        sourceURL: URL(string: "https://example.com/s.json")!,
                        installed: installed)
    }

    func testNewerVersionIsUpdate() throws {
        let entry = try entry(installedVersion: "1.9", sourceVersion: "1.10")
        XCTAssertEqual(entry.updateInfo?.latestVersion, "1.10")
    }

    func testSameVersionHigherBuildIsUpdate() throws {
        let entry = try entry(installedVersion: "1.0", installedBuild: "10",
                              sourceVersion: "1.0", sourceBuild: "11")
        XCTAssertNotNil(entry.updateInfo)
    }

    func testSameOrOlderIsNotUpdate() throws {
        XCTAssertNil(try entry(installedVersion: "1.0", installedBuild: "10",
                               sourceVersion: "1.0", sourceBuild: "10").updateInfo)
        XCTAssertNil(try entry(installedVersion: "2.0", sourceVersion: "1.0").updateInfo)
    }

    func testNotInstalledIsNotUpdate() throws {
        XCTAssertNil(try entry(installedVersion: nil, sourceVersion: "9.9").updateInfo)
    }
}

final class SourceCacheTests: XCTestCase {
    func testCacheEncodeDecodeRoundTrip() throws {
        let urls = [
            URL(string: "https://example.com/source.json")!,
            URL(string: "http://example.com/other.json?x=1")!,
            URL(fileURLWithPath: "/var/mobile/Documents/local-source.json"),
        ]
        let data = try XCTUnwrap(LiveContainerDiscovery.encodeCachedSourceURLs(urls))
        XCTAssertEqual(LiveContainerDiscovery.decodeCachedSourceURLs(data), urls)
    }

    func testCacheDecodeFiltersInvalidAndGarbage() {
        let json = #"["https://example.com/a.json", "ftp://example.com/b.json", "", "/tmp/c.json"]"#
        let urls = LiveContainerDiscovery.decodeCachedSourceURLs(Data(json.utf8))
        XCTAssertEqual(urls.map(\.absoluteString),
                       ["https://example.com/a.json", "file:///tmp/c.json"])
        XCTAssertTrue(LiveContainerDiscovery.decodeCachedSourceURLs(Data("nope".utf8)).isEmpty)
        XCTAssertTrue(LiveContainerDiscovery.decodeCachedSourceURLs(Data()).isEmpty)
    }
}

final class InstalledMatchingTests: XCTestCase {
    func testNormalization() {
        XCTAssertEqual(BundleID.normalized("  Com.Example.App \n"), "com.example.app")
        XCTAssertEqual(BundleID.normalized(""), "")
    }

    func testFolderStemAliasStripsTimestampSuffix() {
        XCTAssertEqual(BundleID.folderStemAlias("com.example.app_1733700000"),
                       "com.example.app")
        XCTAssertEqual(BundleID.folderStemAlias("com.example.app"), "com.example.app")
        XCTAssertEqual(BundleID.folderStemAlias("com.example.app_beta"),
                       "com.example.app_beta")
    }

    func testAliasAndCaseInsensitiveMatching() {
        let installed = InstalledApp(
            bundleIdentifier: "com.example.rewritten",
            bundleIDAliases: ["Com.Example.Original", "com.example.rewritten_123"],
            name: "A", version: "1.0", buildVersion: "1", bundlePath: "/tmp/A.app")
        let index = InstalledAppMatching.index([installed])
        XCTAssertEqual(InstalledAppMatching.match(
            sourceBundleIdentifier: " com.example.original ", in: index)?.name, "A")
        XCTAssertEqual(InstalledAppMatching.match(
            sourceBundleIdentifier: "COM.EXAMPLE.REWRITTEN", in: index)?.name, "A")
        XCTAssertNil(InstalledAppMatching.match(
            sourceBundleIdentifier: "com.example.other", in: index))
    }

    func testNewestDuplicateWins() {
        let old = InstalledApp(bundleIdentifier: "com.example.a", name: "A",
                               version: "1.0", buildVersion: nil, bundlePath: "/tmp/old.app")
        let new = InstalledApp(bundleIdentifier: "COM.EXAMPLE.A", name: "A",
                               version: "2.0", buildVersion: nil, bundlePath: "/tmp/new.app")
        let index = InstalledAppMatching.index([old, new])
        XCTAssertEqual(InstalledAppMatching.match(
            sourceBundleIdentifier: "com.example.a", in: index)?.version, "2.0")
    }
}

final class InstalledCacheTests: XCTestCase {
    func testCacheEncodeDecodeRoundTrip() throws {
        let apps = [
            InstalledApp(bundleIdentifier: "com.example.a",
                         bundleIDAliases: ["com.example.a", "com.example.original"],
                         name: "A", version: "1.2", buildVersion: "34",
                         bundlePath: "/tmp/A.app"),
            InstalledApp(bundleIdentifier: "com.example.b", name: "B",
                         version: nil, buildVersion: nil, bundlePath: "/tmp/B.app"),
        ]
        let data = try XCTUnwrap(LiveContainerDiscovery.encodeCachedInstalledApps(apps))
        XCTAssertEqual(LiveContainerDiscovery.decodeCachedInstalledApps(data), apps)
    }

    func testCacheDecodeLegacyWithoutAliasesAndGarbage() {
        let legacy = #"[{"bundleIdentifier":"com.example.a","name":"A","version":"1.0","bundlePath":"/tmp/A.app"}]"#
        let apps = LiveContainerDiscovery.decodeCachedInstalledApps(Data(legacy.utf8))
        XCTAssertEqual(apps.count, 1)
        XCTAssertEqual(apps.first?.bundleIDAliases, [])
        XCTAssertTrue(LiveContainerDiscovery.decodeCachedInstalledApps(Data("nope".utf8)).isEmpty)
        XCTAssertTrue(LiveContainerDiscovery.decodeCachedInstalledApps(Data()).isEmpty)
    }

    func testMergePrefersScannedAndCountsCache() {
        let scanned = [InstalledApp(bundleIdentifier: "com.example.a", name: "A",
                                    version: "1.0", buildVersion: "1",
                                    bundlePath: "/live/A.app")]
        let cached = [
            InstalledApp(bundleIdentifier: "COM.EXAMPLE.A", name: "A",
                         version: "1.0", buildVersion: "1", bundlePath: "/cache/A.app"),
            InstalledApp(bundleIdentifier: "com.example.b", name: "B",
                         version: "2.0", buildVersion: nil, bundlePath: "/cache/B.app"),
        ]
        let merged = LiveContainerDiscovery.mergeInstalledApps(scanned: scanned, cached: cached)
        XCTAssertEqual(merged.apps.count, 2)
        XCTAssertEqual(merged.cacheContribution, 1)
        XCTAssertEqual(merged.apps.first?.bundlePath, "/live/A.app")
    }
}

final class PendingInstallTests: XCTestCase {
    private func installed(version: String?, build: String? = nil) -> InstalledApp {
        InstalledApp(bundleIdentifier: "com.example.a", name: "A",
                     version: version, buildVersion: build, bundlePath: "/tmp/A.app")
    }

    func testNormalizesBundleIdentifier() {
        let pending = PendingInstall(bundleIdentifier: " Com.Example.A ",
                                     expectedVersion: "2.0")
        XCTAssertEqual(pending.bundleIdentifier, "com.example.a")
    }

    func testNotSatisfiedWhenNotInstalledOrOlder() {
        let pending = PendingInstall(bundleIdentifier: "com.example.a",
                                     expectedVersion: "2.0")
        XCTAssertFalse(pending.isSatisfied(by: nil))
        XCTAssertFalse(pending.isSatisfied(by: installed(version: "1.9")))
        XCTAssertFalse(pending.isSatisfied(by: installed(version: nil)))
    }

    func testSatisfiedAtOrBeyondExpectedVersion() {
        let pending = PendingInstall(bundleIdentifier: "com.example.a",
                                     expectedVersion: "2.0")
        XCTAssertTrue(pending.isSatisfied(by: installed(version: "2.0")))
        XCTAssertTrue(pending.isSatisfied(by: installed(version: "2.0.1")))
        XCTAssertTrue(pending.isSatisfied(by: installed(version: "3.0")))
    }

    func testBuildVersionGate() {
        let pending = PendingInstall(bundleIdentifier: "com.example.a",
                                     expectedVersion: "2.0",
                                     expectedBuildVersion: "10")
        XCTAssertFalse(pending.isSatisfied(by: installed(version: "2.0", build: "9")))
        XCTAssertTrue(pending.isSatisfied(by: installed(version: "2.0", build: "10")))
        XCTAssertTrue(pending.isSatisfied(by: installed(version: "2.1", build: "1")))
    }

    func testNoExpectedVersionAnyInstallCounts() {
        let pending = PendingInstall(bundleIdentifier: "com.example.a",
                                     expectedVersion: nil)
        XCTAssertFalse(pending.isSatisfied(by: nil))
        XCTAssertTrue(pending.isSatisfied(by: installed(version: nil)))
    }
}

final class SortingFavoritesIgnoreTests: XCTestCase {
    private func makeEntry(name: String, version: String, date: String?,
                           size: Int64?, installedVersion: String?,
                           favorite: Bool = false) throws -> AppEntry {
        let dateField = date.map { ", \"releaseDate\": \"\($0)\"" } ?? ""
        let sizeField = size.map { ", \"size\": \($0)" } ?? ""
        let json = """
        {"apps": [{"name": "\(name)", "bundleIdentifier": "com.example.\(name.lowercased())",
          "versions": [{"version": "\(version)"\(dateField)\(sizeField),
                        "downloadURL": "https://example.com/a.ipa"}]}]}
        """
        let source = try JSONDecoder().decode(AltStoreSource.self, from: Data(json.utf8))
        let installed = installedVersion.map {
            InstalledApp(bundleIdentifier: "com.example.\(name.lowercased())",
                         name: name, version: $0, buildVersion: nil,
                         bundlePath: "/tmp/A.app")
        }
        var entry = AppEntry(app: source.apps[0], sourceName: "S",
                             sourceURL: URL(string: "https://example.com/s.json")!,
                             installed: installed)
        entry.isFavorite = favorite
        return entry
    }

    func testRecentlyUpdatedPinsUpdatableAndFavoritesFirst() throws {
        let plain = try makeEntry(name: "Plain", version: "1.0",
                                  date: "2026-12-09", size: nil,
                                  installedVersion: nil)
        let update = try makeEntry(name: "Update", version: "2.0",
                                   date: "2026-01-01", size: nil,
                                   installedVersion: "1.0")
        let favUpdate = try makeEntry(name: "Fav", version: "2.0",
                                      date: "2025-01-01", size: nil,
                                      installedVersion: "1.0", favorite: true)
        let sorted = EntrySorting.sorted([plain, update, favUpdate],
                                         order: .recentlyUpdated)
        XCTAssertEqual(sorted.map(\.app.name), ["Fav", "Update", "Plain"])
    }

    func testNameAndSizeSorting() throws {
        let b = try makeEntry(name: "B", version: "1.0", date: nil,
                              size: 100, installedVersion: nil)
        let a = try makeEntry(name: "A", version: "1.0", date: nil,
                              size: 300, installedVersion: nil)
        let c = try makeEntry(name: "C", version: "1.0", date: nil,
                              size: nil, installedVersion: nil)
        XCTAssertEqual(EntrySorting.sorted([b, a, c], order: .name).map(\.app.name),
                       ["A", "B", "C"])
        XCTAssertEqual(EntrySorting.sorted([b, a, c], order: .size).map(\.app.name),
                       ["A", "B", "C"])
    }

    func testFavoriteToggleNormalized() {
        var favorites: Set<String> = []
        favorites = FavoriteApps.toggled(favorites, bundleIdentifier: " Com.Example.A ")
        XCTAssertTrue(FavoriteApps.contains(favorites, bundleIdentifier: "com.example.a"))
        favorites = FavoriteApps.toggled(favorites, bundleIdentifier: "COM.EXAMPLE.A")
        XCTAssertTrue(favorites.isEmpty)
    }

    func testIgnoredVersionExactOnly() throws {
        var entry = try makeEntry(name: "A", version: "2.0", date: nil,
                                  size: nil, installedVersion: "1.0")
        let ignored: Set<String> = [IgnoredVersions.key(
            bundleIdentifier: "COM.EXAMPLE.A", version: "2.0", buildVersion: nil)]
        XCTAssertTrue(IgnoredVersions.isIgnored(
            ignored, bundleIdentifier: "com.example.a",
            version: "2.0", buildVersion: nil))
        XCTAssertFalse(IgnoredVersions.isIgnored(
            ignored, bundleIdentifier: "com.example.a",
            version: "2.1", buildVersion: nil))
        entry.updateIgnored = true
        XCTAssertNil(entry.updateInfo)
        XCTAssertNotNil(entry.rawUpdateInfo)
    }

    func testNewReleaseWithinSevenDays() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let formatter = ISO8601DateFormatter()
        let recent = try makeEntry(
            name: "Recent", version: "1.0",
            date: formatter.string(from: now.addingTimeInterval(-3 * 86_400)),
            size: nil, installedVersion: nil)
        let old = try makeEntry(
            name: "Old", version: "1.0",
            date: formatter.string(from: now.addingTimeInterval(-8 * 86_400)),
            size: nil, installedVersion: nil)
        XCTAssertTrue(recent.isNewRelease(now: now))
        XCTAssertFalse(old.isNewRelease(now: now))
    }

    func testPendingInstallExactMatchForOlderVersion() {
        let pending = PendingInstall(bundleIdentifier: "com.example.a",
                                     expectedVersion: "1.0",
                                     exactVersionMatch: true)
        let newer = InstalledApp(bundleIdentifier: "com.example.a", name: "A",
                                 version: "2.0", buildVersion: nil,
                                 bundlePath: "/tmp/A.app")
        let exact = InstalledApp(bundleIdentifier: "com.example.a", name: "A",
                                 version: "1.0", buildVersion: nil,
                                 bundlePath: "/tmp/A.app")
        XCTAssertFalse(pending.isSatisfied(by: newer))
        XCTAssertTrue(pending.isSatisfied(by: exact))
    }
}

final class SelfUpdateLogicTests: XCTestCase {
    func testVersionFromTag() {
        XCTAssertEqual(SelfUpdateLogic.version(fromTag: "v1.11"), "1.11")
        XCTAssertEqual(SelfUpdateLogic.version(fromTag: "V1.11.1 "), "1.11.1")
        XCTAssertEqual(SelfUpdateLogic.version(fromTag: "1.11"), "1.11")
        XCTAssertNil(SelfUpdateLogic.version(fromTag: "  "))
    }

    func testShouldPromptNewerOlderEqual() {
        XCTAssertTrue(SelfUpdateLogic.shouldPrompt(
            latest: "1.11", current: "1.10",
            ignoredVersion: nil, shownThisSession: []))
        XCTAssertFalse(SelfUpdateLogic.shouldPrompt(
            latest: "1.10", current: "1.10",
            ignoredVersion: nil, shownThisSession: []))
        XCTAssertFalse(SelfUpdateLogic.shouldPrompt(
            latest: "1.9", current: "1.10",
            ignoredVersion: nil, shownThisSession: []))
    }

    func testShouldPromptIgnoredAndShown() {
        XCTAssertFalse(SelfUpdateLogic.shouldPrompt(
            latest: "1.11", current: "1.10",
            ignoredVersion: "1.11", shownThisSession: []))
        // Ignoring an older version does not suppress a newer one.
        XCTAssertTrue(SelfUpdateLogic.shouldPrompt(
            latest: "1.12", current: "1.10",
            ignoredVersion: "1.11", shownThisSession: []))
        XCTAssertFalse(SelfUpdateLogic.shouldPrompt(
            latest: "1.11", current: "1.10",
            ignoredVersion: nil, shownThisSession: ["1.11"]))
    }

    func testThrottle() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertFalse(SelfUpdateLogic.isThrottled(lastCheck: nil, now: now))
        XCTAssertTrue(SelfUpdateLogic.isThrottled(
            lastCheck: now.addingTimeInterval(-3600), now: now))
        XCTAssertFalse(SelfUpdateLogic.isThrottled(
            lastCheck: now.addingTimeInterval(-7 * 3600), now: now))
    }

    func testNotesExcerpt() {
        XCTAssertEqual(
            SelfUpdateLogic.notesExcerpt(from: "## 更新\n- 修复问题\n\n- 新功能"),
            "更新\n修复问题\n新功能")
        XCTAssertNil(SelfUpdateLogic.notesExcerpt(from: nil))
        XCTAssertNil(SelfUpdateLogic.notesExcerpt(from: "  \n"))
    }

    func testTagFromReleasePageURL() throws {
        let url = try XCTUnwrap(URL(string:
            "https://github.com/HHYWYH/LC-Source-Browser/releases/tag/v1.13"))
        XCTAssertEqual(SelfUpdateLogic.tag(fromReleasePageURL: url), "v1.13")
        let latest = try XCTUnwrap(URL(string:
            "https://github.com/HHYWYH/LC-Source-Browser/releases/latest"))
        XCTAssertNil(SelfUpdateLogic.tag(fromReleasePageURL: latest))
        let repo = try XCTUnwrap(URL(string:
            "https://github.com/HHYWYH/LC-Source-Browser"))
        XCTAssertNil(SelfUpdateLogic.tag(fromReleasePageURL: repo))
    }

    func testReleaseAndDownloadURLConstruction() {
        XCTAssertEqual(SelfUpdateLogic.releasePageURL(tag: "v1.14").absoluteString,
            "https://github.com/HHYWYH/LC-Source-Browser/releases/tag/v1.14")
        XCTAssertEqual(SelfUpdateLogic.downloadURL(tag: "v1.14").absoluteString,
            "https://github.com/HHYWYH/LC-Source-Browser/releases/download/v1.14/LCSourcesPlugin.ipa")
    }

    func testNotesExcerptFromAtom() {
        let atom = "<feed><entry><title>x</title><content type=\"html\">&lt;p&gt;修复 &amp;amp; 优化&lt;/p&gt;</content></entry></feed>"
        // Atom content is entity-escaped HTML; excerpt strips tags.
        XCTAssertEqual(SelfUpdateLogic.notesExcerpt(fromAtom: atom), "修复 & 优化")
        XCTAssertNil(SelfUpdateLogic.notesExcerpt(fromAtom: "<feed></feed>"))
    }
}

final class SourceCacheLogicTests: XCTestCase {
    func testCacheKeyStableAndDistinct() throws {
        let a = try XCTUnwrap(URL(string: "https://example.com/source.json"))
        let b = try XCTUnwrap(URL(string: "https://example.com/other.json"))
        XCTAssertEqual(SourceCacheLogic.cacheKey(for: a),
                       SourceCacheLogic.cacheKey(for: a))
        XCTAssertNotEqual(SourceCacheLogic.cacheKey(for: a),
                          SourceCacheLogic.cacheKey(for: b))
        XCTAssertEqual(SourceCacheLogic.cacheKey(for: a).count, 64)
    }

    func testMetadataRoundTrip() throws {
        let metadata = SourceCacheLogic.Metadata(
            urlString: "https://example.com/source.json",
            fetchedAt: Date(timeIntervalSince1970: 1_700_000_000),
            etag: "\"abc123\"",
            lastModified: "Wed, 09 Dec 2026 00:00:00 GMT")
        let data = try XCTUnwrap(SourceCacheLogic.encodeMetadata(metadata))
        XCTAssertEqual(SourceCacheLogic.decodeMetadata(data), metadata)
        XCTAssertNil(SourceCacheLogic.decodeMetadata(Data("nope".utf8)))
    }

    func testConditionalHeaders() {
        XCTAssertEqual(SourceCacheLogic.conditionalHeaders(for: nil), [:])
        let both = SourceCacheLogic.Metadata(
            urlString: "https://example.com/s.json", fetchedAt: Date(),
            etag: "\"v1\"", lastModified: "Wed, 09 Dec 2026 00:00:00 GMT")
        XCTAssertEqual(SourceCacheLogic.conditionalHeaders(for: both), [
            "If-None-Match": "\"v1\"",
            "If-Modified-Since": "Wed, 09 Dec 2026 00:00:00 GMT",
        ])
        let etagOnly = SourceCacheLogic.Metadata(
            urlString: "https://example.com/s.json", fetchedAt: Date(),
            etag: "\"v1\"", lastModified: nil)
        XCTAssertEqual(SourceCacheLogic.conditionalHeaders(for: etagOnly),
                       ["If-None-Match": "\"v1\""])
        let empty = SourceCacheLogic.Metadata(
            urlString: "https://example.com/s.json", fetchedAt: Date(),
            etag: "", lastModified: "")
        XCTAssertEqual(SourceCacheLogic.conditionalHeaders(for: empty), [:])
    }

    func testShouldUseCachedBody() {
        XCTAssertTrue(SourceCacheLogic.shouldUseCachedBody(
            statusCode: 304, hasCachedBody: true))
        XCTAssertFalse(SourceCacheLogic.shouldUseCachedBody(
            statusCode: 304, hasCachedBody: false))
        XCTAssertFalse(SourceCacheLogic.shouldUseCachedBody(
            statusCode: 200, hasCachedBody: true))
        XCTAssertFalse(SourceCacheLogic.shouldUseCachedBody(
            statusCode: 500, hasCachedBody: true))
    }
}

final class PrecomputedEntryTests: XCTestCase {
    private func makeEntry(installedVersion: String?) throws -> AppEntry {
        let json = """
        {"apps": [{"name": "Demo", "bundleIdentifier": "com.example.demo",
          "developerName": "Example", "subtitle": "A demo",
          "category": "utilities", "iconURL": "icons/demo.png",
          "versions": [
            {"version": "1.0", "releaseDate": "2026-01-01",
             "downloadURL": "https://example.com/demo-1.0.ipa", "size": 1024},
            {"version": "2.0", "buildVersion": "5",
             "releaseDate": "2026-02-01T00:00:00Z", "minOSVersion": "16.0",
             "downloadURL": "apps/demo-2.0.ipa", "size": 2500000}
          ]}]}
        """
        let source = try JSONDecoder().decode(AltStoreSource.self,
                                              from: Data(json.utf8))
        let installed = installedVersion.map {
            InstalledApp(bundleIdentifier: "com.example.demo", name: "Demo",
                         version: $0, buildVersion: nil,
                         bundlePath: "/tmp/Demo.app")
        }
        return AppEntry(app: source.apps[0], sourceName: "S",
                        sourceURL: URL(string: "https://example.com/s.json")!,
                        installed: installed)
    }

    func testDerivedFieldsPrecomputed() throws {
        let entry = try makeEntry(installedVersion: "1.0")
        XCTAssertEqual(entry.latestVersion?.version, "2.0")
        XCTAssertEqual(entry.versionsDescending.map(\.version), ["2.0", "1.0"])
        XCTAssertEqual(entry.categoryName, L10n.t("工具", "Utilities"))
        XCTAssertEqual(entry.downloadURL?.absoluteString,
                       "https://example.com/apps/demo-2.0.ipa")
        XCTAssertEqual(entry.iconURL?.absoluteString,
                       "https://example.com/icons/demo.png")
        XCTAssertEqual(entry.rawUpdateInfo?.latestVersion, "2.0")
        XCTAssertEqual(entry.updateInfo?.installedVersion, "1.0")
        XCTAssertTrue(entry.searchHaystack.contains("demo"))
        XCTAssertTrue(entry.searchHaystack.contains("com.example.demo"))
        XCTAssertTrue(entry.metaText.contains("iOS 16.0+"))
        XCTAssertTrue(entry.metaText.contains("S"))
        XCTAssertNotNil(entry.latestReleaseDate)
        XCTAssertEqual(entry.latestSize, 2_500_000)
        XCTAssertNotNil(entry.formattedSize)
        XCTAssertNotNil(entry.formattedDate)
    }

    func testInstalledMutationRecomputesRawUpdateInfo() throws {
        var entry = try makeEntry(installedVersion: "1.0")
        XCTAssertNotNil(entry.rawUpdateInfo)
        entry.installed = InstalledApp(
            bundleIdentifier: "com.example.demo", name: "Demo",
            version: "2.0", buildVersion: "5", bundlePath: "/tmp/Demo.app")
        XCTAssertNil(entry.rawUpdateInfo)
        XCTAssertNil(entry.updateInfo)
        entry.installed = nil
        XCTAssertNil(entry.rawUpdateInfo)
        XCTAssertFalse(entry.isInstalled)
    }

    func testEntryEqualityForSkipRepublish() throws {
        let a = try makeEntry(installedVersion: "1.0")
        let b = try makeEntry(installedVersion: "1.0")
        XCTAssertEqual(a, b)
        var c = b
        c.isFavorite = true
        XCTAssertNotEqual(a, c)
    }

    func testFormatHelpers() {
        XCTAssertEqual(AppEntry.formatSize(512), "512 B")
        XCTAssertTrue(AppEntry.formatSize(2_500_000).hasSuffix("MB"))
        XCTAssertEqual(AppEntry.localizedCategory("games"), L10n.t("游戏", "Games"))
        XCTAssertEqual(AppEntry.localizedCategory("Custom"), "Custom")
        XCTAssertNil(AppEntry.localizedCategory("  "))
        XCTAssertNil(AppEntry.localizedCategory(nil))
    }

    func testContentHashUnchangedDetection() {
        let hash = SourceCacheLogic.contentHash(Data("{\"apps\":[]}".utf8))
        XCTAssertEqual(hash.count, 64)
        XCTAssertTrue(SourceCacheLogic.isUnchanged(cachedHash: hash,
                                                   newHash: hash))
        XCTAssertFalse(SourceCacheLogic.isUnchanged(
            cachedHash: hash,
            newHash: SourceCacheLogic.contentHash(Data("{\"apps\":[1]}".utf8))))
        XCTAssertFalse(SourceCacheLogic.isUnchanged(cachedHash: nil,
                                                    newHash: hash))
        XCTAssertFalse(SourceCacheLogic.isUnchanged(cachedHash: "",
                                                    newHash: hash))
    }
}

final class SourcePreferencesTests: XCTestCase {
    func testEmptyListDiffersFromMissingKey() throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        let prefs = home.appendingPathComponent("Library/Preferences")
        try FileManager.default.createDirectory(at: prefs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        XCTAssertNil(LiveContainerDiscovery.sourceURLs(inPreferencesOf: home))
        let data = try PropertyListSerialization.data(
            fromPropertyList: [LiveContainerDiscovery.sourceURLsKey: [String]()],
            format: .xml, options: 0)
        try data.write(to: prefs.appendingPathComponent("lc.plist"))
        XCTAssertEqual(LiveContainerDiscovery.sourceURLs(inPreferencesOf: home), [])
    }
}

final class HistoryTests: XCTestCase {
    func testSourceURLNormalization() {
        XCTAssertEqual(
            SourceURLNormalizer.normalized("HTTPS://Example.COM:443/a.json/"),
            SourceURLNormalizer.normalized("https://example.com/a.json"))
        XCTAssertTrue(SourceURLNormalizer.contains(
            [URL(string: "https://example.com/a.json/")!],
            URL(string: "https://EXAMPLE.com/a.json")!))
    }

    func testBackupRoundTrip() throws {
        let backup = HistoryBackup(
            v: 1,
            s: [["AltStore", "https://apps.altstore.io"]],
            a: [["com.example.app", "Example", "1.2.3",
                 "https://apps.altstore.io", "https://example.com/app.ipa"]])
        let data = try JSONEncoder().encode(backup)
        let decoded = try JSONDecoder().decode(HistoryBackup.self, from: data)
        XCTAssertEqual(decoded.v, 1)
        XCTAssertEqual(decoded.s.first?.last, "https://apps.altstore.io")
        XCTAssertEqual(decoded.a.first?.first, "com.example.app")
        XCTAssertEqual(decoded.a.first?.count, 5)
    }
}
