import CryptoKit
import Foundation

/// Pure helpers for the on-disk source cache (unit-tested).
enum SourceCacheLogic {
    struct Metadata: Codable, Sendable, Equatable {
        var urlString: String
        var fetchedAt: Date
        var etag: String?
        var lastModified: String?
    }

    /// Stable cache filename stem for a source URL (SHA-256 of the URL).
    static func cacheKey(for url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    static func encodeMetadata(_ metadata: Metadata) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(metadata)
    }

    static func decodeMetadata(_ data: Data) -> Metadata? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Metadata.self, from: data)
    }

    /// Conditional-request headers from stored validators.
    static func conditionalHeaders(for metadata: Metadata?) -> [String: String] {
        var headers: [String: String] = [:]
        if let etag = metadata?.etag, !etag.isEmpty {
            headers["If-None-Match"] = etag
        }
        if let lastModified = metadata?.lastModified, !lastModified.isEmpty {
            headers["If-Modified-Since"] = lastModified
        }
        return headers
    }

    /// A 304 only helps when we actually hold a cached body to reuse.
    static func shouldUseCachedBody(statusCode: Int, hasCachedBody: Bool) -> Bool {
        statusCode == 304 && hasCachedBody
    }

    /// Content hash of a raw source body, for change detection: a
    /// refresh whose hash matches the cached body must not republish
    /// (rebuilding every entry froze scrolling in v1.12).
    static func contentHash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func isUnchanged(cachedHash: String?, newHash: String) -> Bool {
        guard let cachedHash, !cachedHash.isEmpty else { return false }
        return cachedHash == newHash
    }
}

/// Raw source JSON cached on disk under Caches/SourceBrowser/sources/,
/// one body file + one metadata sidecar per source URL. Best-effort:
/// every failure is ignored and simply behaves as a cache miss.
enum SourceDiskCache {
    struct Entry: Sendable {
        var data: Data
        var metadata: SourceCacheLogic.Metadata?
    }

    static var directory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("SourceBrowser/sources", isDirectory: true)
    }

    private static func bodyURL(for url: URL) -> URL? {
        directory?.appendingPathComponent(
            SourceCacheLogic.cacheKey(for: url) + ".json", isDirectory: false)
    }

    private static func metadataURL(for url: URL) -> URL? {
        directory?.appendingPathComponent(
            SourceCacheLogic.cacheKey(for: url) + ".meta.json", isDirectory: false)
    }

    static func load(for url: URL) -> Entry? {
        guard !url.isFileURL, let bodyURL = bodyURL(for: url),
              let data = try? Data(contentsOf: bodyURL), !data.isEmpty else {
            return nil
        }
        var metadata: SourceCacheLogic.Metadata?
        if let metadataURL = metadataURL(for: url),
           let metaData = try? Data(contentsOf: metadataURL) {
            metadata = SourceCacheLogic.decodeMetadata(metaData)
            // Guard against a hash collision / moved cache serving the
            // wrong source's body.
            if let metadata, metadata.urlString != url.absoluteString {
                return nil
            }
        }
        return Entry(data: data, metadata: metadata)
    }

    static func store(_ data: Data, for url: URL,
                      etag: String?, lastModified: String?,
                      fetchedAt: Date = Date()) {
        guard !url.isFileURL, let bodyURL = bodyURL(for: url),
              let metadataURL = metadataURL(for: url) else { return }
        try? FileManager.default.createDirectory(
            at: bodyURL.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        guard (try? data.write(to: bodyURL, options: [.atomic])) != nil else { return }
        let metadata = SourceCacheLogic.Metadata(
            urlString: url.absoluteString, fetchedAt: fetchedAt,
            etag: etag, lastModified: lastModified)
        if let metaData = SourceCacheLogic.encodeMetadata(metadata) {
            try? metaData.write(to: metadataURL, options: [.atomic])
        }
    }

    /// Refresh the fetched-at stamp after a 304, keeping validators.
    static func touch(for url: URL, fetchedAt: Date = Date()) {
        guard let entry = load(for: url), var metadata = entry.metadata,
              let metadataURL = metadataURL(for: url) else { return }
        metadata.fetchedAt = fetchedAt
        if let metaData = SourceCacheLogic.encodeMetadata(metadata) {
            try? metaData.write(to: metadataURL, options: [.atomic])
        }
    }
}

enum SourceService {
    struct FetchedSource: Sendable {
        var url: URL
        var name: String
        var apps: [SourceApp]
        /// SHA-256 of the raw body this was decoded from.
        var contentHash: String = ""
    }

    enum FetchError: LocalizedError {
        case badStatus(Int)
        case decodeFailed(String)

        var errorDescription: String? {
            switch self {
            case .badStatus(let code): return L10n.t("服务器返回 HTTP \(code)", "Server returned HTTP \(code)")
            case .decodeFailed(let detail): return L10n.t("源 JSON 解析失败：\(detail)", "Failed to parse source JSON: \(detail)")
            }
        }
    }

    /// Shared, generously sized URL cache. Installing it as
    /// `URLCache.shared` also lets AsyncImage (icons/screenshots, which
    /// load through URLSession.shared) reuse downloaded images across
    /// launches instead of refetching every time.
    static let urlCache = URLCache(
        memoryCapacity: 20 * 1024 * 1024,
        diskCapacity: 100 * 1024 * 1024,
        directory: FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("SourceBrowser/urlcache", isDirectory: true))

    static func configureSharedURLCache() {
        URLCache.shared = urlCache
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = urlCache
        configuration.requestCachePolicy = .useProtocolCachePolicy
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 30
        return URLSession(configuration: configuration)
    }()

    /// Decoded source from the disk cache, if any. Synchronous file IO +
    /// JSON decode: call off the main actor.
    static func cachedSource(for url: URL) -> FetchedSource? {
        guard let entry = SourceDiskCache.load(for: url) else { return nil }
        return try? decode(entry.data, url: url)
    }

    /// Hash of the cached body without decoding it, if any.
    static func cachedContentHash(for url: URL) -> String? {
        SourceDiskCache.load(for: url).map {
            SourceCacheLogic.contentHash($0.data)
        }
    }

    /// Network fetch with conditional revalidation against the disk
    /// cache. `forceNetwork` (pull-to-refresh) skips validators so the
    /// server must return a fresh body. A successful body replaces the
    /// cache; a 304 reuses it.
    static func fetch(_ url: URL, forceNetwork: Bool = false) async throws -> FetchedSource {
        if url.isFileURL {
            let data = try Data(contentsOf: url)
            return try decode(data, url: url)
        }
        let cached = SourceDiskCache.load(for: url)
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        // We manage source caching ourselves; don't let URLCache serve a
        // stale body behind our back.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !forceNetwork {
            for (field, value) in SourceCacheLogic.conditionalHeaders(
                for: cached?.metadata) {
                request.setValue(value, forHTTPHeaderField: field)
            }
        }
        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        if let http, SourceCacheLogic.shouldUseCachedBody(
            statusCode: http.statusCode, hasCachedBody: cached != nil),
           let cached {
            SourceDiskCache.touch(for: url)
            return try decode(cached.data, url: url)
        }
        if let http, !(200..<300).contains(http.statusCode) {
            throw FetchError.badStatus(http.statusCode)
        }
        // Decode before caching so a broken body never poisons the cache.
        let fetched = try decode(data, url: url)
        if let cached,
           SourceCacheLogic.isUnchanged(
               cachedHash: SourceCacheLogic.contentHash(cached.data),
               newHash: fetched.contentHash) {
            // Same body: only refresh validators/timestamp, keep file.
            SourceDiskCache.store(
                cached.data, for: url,
                etag: http?.value(forHTTPHeaderField: "ETag")
                    ?? cached.metadata?.etag,
                lastModified: http?.value(forHTTPHeaderField: "Last-Modified")
                    ?? cached.metadata?.lastModified)
            return fetched
        }
        SourceDiskCache.store(
            data, for: url,
            etag: http?.value(forHTTPHeaderField: "ETag"),
            lastModified: http?.value(forHTTPHeaderField: "Last-Modified"))
        return fetched
    }

    private static func decode(_ data: Data, url: URL) throws -> FetchedSource {
        do {
            let source = try JSONDecoder().decode(AltStoreSource.self, from: data)
            let fallback = url.host ?? url.lastPathComponent
            let name = source.name?.isEmpty == false ? source.name! : fallback
            return FetchedSource(url: url, name: name, apps: source.apps,
                                 contentHash: SourceCacheLogic.contentHash(data))
        } catch {
            throw FetchError.decodeFailed(error.localizedDescription)
        }
    }
}
