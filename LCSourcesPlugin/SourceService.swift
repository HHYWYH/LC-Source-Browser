import Foundation

enum SourceService {
    struct FetchedSource: Sendable {
        var url: URL
        var name: String
        var apps: [SourceApp]
    }

    enum FetchError: LocalizedError {
        case badStatus(Int)
        case decodeFailed(String)

        var errorDescription: String? {
            switch self {
            case .badStatus(let code): return "服务器返回 HTTP \(code)"
            case .decodeFailed(let detail): return "源 JSON 解析失败：\(detail)"
            }
        }
    }

    static func fetch(_ url: URL) async throws -> FetchedSource {
        if url.isFileURL {
            let data = try Data(contentsOf: url)
            return try decode(data, url: url)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw FetchError.badStatus(http.statusCode)
        }
        return try decode(data, url: url)
    }

    private static func decode(_ data: Data, url: URL) throws -> FetchedSource {
        do {
            let source = try JSONDecoder().decode(AltStoreSource.self, from: data)
            let fallback = url.host ?? url.lastPathComponent
            let name = source.name?.isEmpty == false ? source.name! : fallback
            return FetchedSource(url: url, name: name, apps: source.apps)
        } catch {
            throw FetchError.decodeFailed(error.localizedDescription)
        }
    }
}
