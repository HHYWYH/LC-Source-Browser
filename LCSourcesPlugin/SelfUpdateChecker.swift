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


    /// Tag from a release page URL, e.g. the final URL after
    /// github.com/.../releases/latest redirects to
    /// .../releases/tag/v1.13. Returns nil for other paths.
    static func tag(fromReleasePageURL url: URL) -> String? {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2 else { return nil }
        for i in 0..<(parts.count - 1) where parts[i] == "tag" {
            if i >= 1, parts[i - 1] == "releases" {
                let tag = parts[i + 1].removingPercentEncoding ?? parts[i + 1]
                return tag.isEmpty ? nil : tag
            }
        }
        return nil
    }

    static func releasePageURL(tag: String) -> URL {
        URL(string: "https://github.com/HHYWYH/LC-Source-Browser/releases/tag/\(tag)")!
    }

    static func downloadURL(tag: String) -> URL {
        URL(string: "https://github.com/HHYWYH/LC-Source-Browser/releases/download/\(tag)/LCSourcesPlugin.ipa")!
    }

    /// Plain-text notes from the first entry of releases.atom.
    /// Best-effort: returns nil when the feed shape is unexpected.
    static func notesExcerpt(fromAtom atom: String) -> String? {
        guard let entryStart = atom.range(of: "<entry>"),
              let contentStart = atom.range(of: "<content", range: entryStart.upperBound..<atom.endIndex),
              let openEnd = atom.range(of: ">", range: contentStart.upperBound..<atom.endIndex),
              let contentEnd = atom.range(of: "</content>", range: openEnd.upperBound..<atom.endIndex)
        else { return nil }
        var html = String(atom[openEnd.upperBound..<contentEnd.lowerBound])
        html = html.replacingOccurrences(of: "<![CDATA[", with: "")
            .replacingOccurrences(of: "]]>", with: "")
        // Atom escapes the HTML; unescape angle brackets first so the
        // tag stripping below sees real tags. &amp; is decoded last.
        for (entity, value) in ["&lt;": "<", "&gt;": ">", "&quot;": "\"",
                                "&#39;": "'", "&nbsp;": " "] {
            html = html.replacingOccurrences(of: entity, with: value)
        }
        // Block tags become line breaks, then strip remaining tags.
        for tag in ["</p>", "</li>", "</h1>", "</h2>", "</h3>", "<br>", "<br/>"] {
            html = html.replacingOccurrences(of: tag, with: "\n")
        }
        var text = ""
        var inTag = false
        for ch in html {
            if ch == "<" { inTag = true }
            else if ch == ">" { inTag = false }
            else if !inTag { text.append(ch) }
        }
        // Atom double-escapes: &amp;amp; -> &amp; -> &. Decode until stable.
        while text.contains("&amp;") {
            text = text.replacingOccurrences(of: "&amp;", with: "&")
        }
        return notesExcerpt(from: text)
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

/// Concrete failure reasons so a manual check can say what happened
/// instead of a generic network message.
enum SelfUpdateError: LocalizedError {
    case httpStatus(Int, String)
    case cannotParse(String)
    case transport(URLError)
    case combined(String, String)

    var errorDescription: String? {
        switch self {
        case .httpStatus(let code, let what):
            return L10n.t("无法获取最新版本信息：\(what)返回 HTTP \(code)，请稍后重试。", "Couldn't get the latest version info: \(what) returned HTTP \(code). Please try again later.")
        case .cannotParse(let what):
            return L10n.t("无法获取最新版本信息：\(what)返回内容无法解析，请稍后重试。", "Couldn't get the latest version info: \(what) returned unparsable content. Please try again later.")
        case .transport(let error):
            return L10n.t("无法获取最新版本信息：网络错误（\(error.code.rawValue)），请检查网络后重试。", "Couldn't get the latest version info: network error (\(error.code.rawValue)). Check your connection and try again.")
        case .combined(let first, let second):
            return L10n.t("无法获取最新版本信息：\(first)；备用方式也失败（\(second)）。", "Couldn't get the latest version info: \(first); the fallback also failed (\(second)).")
        }
    }

    var shortReason: String {
        switch self {
        case .httpStatus(let code, let what): return "\(what) HTTP \(code)"
        case .cannotParse(let what): return L10n.t("\(what)无法解析", "\(what) couldn't be parsed")
        case .transport(let error): return L10n.t("网络错误 \(error.code.rawValue)", "Network error \(error.code.rawValue)")
        case .combined(let first, _): return first
        }
    }
}

/// Fetches the latest GitHub Release of this app.
///
/// Primary path avoids api.github.com: unauthenticated API calls are
/// limited to 60/hour per IP and shared mobile IPs exhaust that quota
/// (403 rate limit), which made the check fail on-device. Instead
/// github.com/.../releases/latest redirects to .../releases/tag/<tag>;
/// the final URL gives the version, and releases.atom supplies notes.
/// The API remains only as a fallback.
enum SelfUpdateChecker {
    static let latestPageURL = URL(
        string: "https://github.com/HHYWYH/LC-Source-Browser/releases/latest")!
    static let atomURL = URL(
        string: "https://github.com/HHYWYH/LC-Source-Browser/releases.atom")!
    static let apiLatestURL = URL(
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
        do {
            return try await fetchViaRedirect(session: session)
        } catch let primary as SelfUpdateError {
            do {
                return try await fetchViaAPI(session: session)
            } catch let fallback as SelfUpdateError {
                throw SelfUpdateError.combined(primary.shortReason,
                                               fallback.shortReason)
            }
        }
    }

    private static func fetchViaRedirect(session: URLSession) async throws -> SelfReleaseInfo {
        var request = URLRequest(url: latestPageURL, timeoutInterval: 10)
        request.setValue("LCSourcesPlugin", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw SelfUpdateError.transport(error)
        }
        _ = data // page body unused; only the redirect target matters
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw SelfUpdateError.httpStatus(http.statusCode, L10n.t("GitHub 发布页", "GitHub release page"))
        }
        guard let finalURL = response.url,
              let tag = SelfUpdateLogic.tag(fromReleasePageURL: finalURL),
              let version = SelfUpdateLogic.version(fromTag: tag) else {
            throw SelfUpdateError.cannotParse(L10n.t("GitHub 发布页", "GitHub release page"))
        }
        // Notes are best-effort; their failure must not fail the check.
        let notes = await fetchNotesExcerpt(session: session)
        return SelfReleaseInfo(
            version: version,
            tagName: tag,
            name: nil,
            notesExcerpt: notes,
            pageURL: SelfUpdateLogic.releasePageURL(tag: tag),
            downloadURL: SelfUpdateLogic.downloadURL(tag: tag))
    }

    private static func fetchNotesExcerpt(session: URLSession) async -> String? {
        var request = URLRequest(url: atomURL, timeoutInterval: 5)
        request.setValue("LCSourcesPlugin", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let atom = String(data: data, encoding: .utf8) else { return nil }
        return SelfUpdateLogic.notesExcerpt(fromAtom: atom)
    }

    private static func fetchViaAPI(session: URLSession) async throws -> SelfReleaseInfo {
        var request = URLRequest(url: apiLatestURL, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("LCSourcesPlugin", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw SelfUpdateError.transport(error)
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw SelfUpdateError.httpStatus(http.statusCode, "GitHub API")
        }
        let payload: ReleasePayload
        do {
            payload = try JSONDecoder().decode(ReleasePayload.self, from: data)
        } catch {
            throw SelfUpdateError.cannotParse("GitHub API")
        }
        guard let version = SelfUpdateLogic.version(fromTag: payload.tagName) else {
            throw SelfUpdateError.cannotParse("GitHub API")
        }
        let ipa = payload.assets?.first { $0.name == "LCSourcesPlugin.ipa" }
        return SelfReleaseInfo(
            version: version,
            tagName: payload.tagName,
            name: payload.name,
            notesExcerpt: SelfUpdateLogic.notesExcerpt(from: payload.body),
            pageURL: payload.htmlURL,
            downloadURL: ipa?.browserDownloadURL
                ?? SelfUpdateLogic.downloadURL(tag: payload.tagName))
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "0"
    }
}
