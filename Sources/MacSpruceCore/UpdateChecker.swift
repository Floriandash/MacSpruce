import Foundation

public struct ReleaseInfo: Sendable, Equatable {
    public let tag: String
    public let name: String
    public let notes: String
    public let pageURL: URL
    public let zipURL: URL?
    public var version: String { tag.hasPrefix("v") ? String(tag.dropFirst()) : tag }
}

/// Recherche de la dernière version publiée sur GitHub Releases. Uniquement sur demande de l'utilisateur ;
/// la requête ne contient aucune information personnelle.
public enum UpdateChecker {
    public static let repository = "Floriandash/MacSpruce"

    public static func isNewer(_ remote: String, than local: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.trimmingCharacters(in: CharacterSet(charactersIn: "vV")).split(separator: ".")
                .map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let r = parts(remote), l = parts(local)
        for i in 0..<max(r.count, l.count) {
            let a = i < r.count ? r[i] : 0, b = i < l.count ? l[i] : 0
            if a != b { return a > b }
        }
        return false
    }

    public static func parse(_ data: Data) throws -> ReleaseInfo {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        struct Release: Decodable { let tag_name: String; let name: String?; let body: String?; let html_url: URL; let assets: [Asset]? }
        let r = try JSONDecoder().decode(Release.self, from: data)
        let dmg = r.assets?.first { $0.name.lowercased().hasSuffix(".zip") }
        return ReleaseInfo(tag: r.tag_name, name: r.name ?? r.tag_name, notes: r.body ?? "", pageURL: r.html_url,
                           zipURL: dmg?.browser_download_url)
    }

    /// `nil` si aucune version n'est publiée (ou si le dépôt n'est pas public).
    public static func latest(session: URLSession = .shared) async throws -> ReleaseInfo? {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("MacSpruce", forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 15
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 404 { return nil }
        guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try parse(data)
    }
}
