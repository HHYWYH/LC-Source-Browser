import Foundation

/// A newer (or latest) release of 源浏览器 itself, from GitHub Releases.
struct SelfReleaseInfo: Equatable, Sendable {
    var version: String
    var tagName: String
    var name: String?
    var notesExcerpt: String?
    var pageURL: URL
    var downloadURL: URL?

    /// Where "前往下载" goes: the IPA asset if present, else release page.
    var preferredDownloadURL: URL { downloadURL ?? pageURL }
}

/// Pure decision helpers for the self-update check (unit-tested).
enum SelfUpdateLogic {
    static let checkInterval: TimeInterval = 6 * 60 * 60

    /// "v1.11" / "V1.11 " -> "1.11"; returns nil for empty tags.
    static func version(fromTag tag: String) -> String? {
        var text = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if (text.hasPrefix("v") || text.hasPrefix("V")),
           text.dropFirst().first?.isNumber == true {
            text = String(text.dropFirst())
        }
        return text.isEmpty ? nil : text
    }

    static func isNewer(latest: String, than current: String) -> Bool {
        VersionComparator.isNewer(latest, than: current)
    }

    /// Auto-prompt only for a genuinely newer version the user has not
    /// ignored and has not already been shown this session.
    static func shouldPrompt(latest: String, current: String,
                             ignoredVersion: String?,
                             shownThisSession: Set<String>) -> Bool {
        guard isNewer(latest: latest, than: current) else { return false }
        if let ignoredVersion,
           VersionComparator.compare(ignoredVersion, latest) == .orderedSame {
            return false
        }
        return !shownThisSession.contains(latest)
    }

    static func isThrottled(lastCheck: Date?, now: Date,
                            interval: TimeInterval = checkInterval) -> Bool {
        guard let lastCheck else { return false }
        return now.timeIntervalSince(lastCheck) < interval
    }

    /// Short plain-text excerpt of release notes for the alert.
    static func notesExcerpt(from body: String?, limit: Int = 300) -> String? {
        guard let body else { return nil }
        let lines = body.split(separator: "\n").map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t#*-"))
        }.filter { !$0.isEmpty }
        let text = lines.joined(separator: "\n")
        guard !text.isEmpty else { return nil }
        if text.count <= limit { return text }
        return String(text.prefix(limit)) + "…"
    }
}

/// Fetches the latest GitHub Release of this app. No auth needed
/// (public repo); failures are thrown for the caller to silence/report.
enum SelfUpdateChecker {
    static let latestReleaseURL = URL(
        string: "https://api.github.com/repos/HHYWYH/LC-Source-Browser/releases/latest")!

    private struct ReleasePayload: Decodable {
        struct Asset: Decodable {
            var name: String
            var browserDownloadURL: URL
            enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadURL = "browser_download_url"
            }
        }
        var tagName: String
        var name: String?
        var body: String?
        var htmlURL: URL
        var assets: [Asset]?
        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name, body, assets
            case htmlURL = "html_url"
        }
    }

    static func fetchLatest(session: URLSession = .shared) async throws -> SelfReleaseInfo {
        var request = URLRequest(url: latestReleaseURL, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("LCSourcesPlugin", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw URLError(.badServerResponse)
        }
        let payload = try JSONDecoder().decode(ReleasePayload.self, from: data)
        guard let version = SelfUpdateLogic.version(fromTag: payload.tagName) else {
            throw URLError(.cannotParseResponse)
        }
        let ipa = payload.assets?.first { $0.name == "LCSourcesPlugin.ipa" }
        return SelfReleaseInfo(
            version: version,
            tagName: payload.tagName,
            name: payload.name,
            notesExcerpt: SelfUpdateLogic.notesExcerpt(from: payload.body),
            pageURL: payload.htmlURL,
            downloadURL: ipa?.browserDownloadURL)
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "0"
    }
}
