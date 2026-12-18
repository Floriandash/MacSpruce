import Foundation

public enum AppUpdateSource: Sendable, Hashable {
    case appStore(trackViewURL: URL?)
    case sparkle(downloadURL: URL?)

    public var label: String {
        switch self { case .appStore: "App Store"; case .sparkle: "Mise à jour de l'éditeur" }
    }
}

public struct AppUpdate: Identifiable, Sendable, Hashable {
    public var id: String { app.id }
    public let app: InstalledApp
    public let latestVersion: String
    public let source: AppUpdateSource
    public let notes: String?
}

public struct AppUpdateReport: Sendable {
    public var updates: [AppUpdate] = []
    public var upToDate: [InstalledApp] = []
    /// Applications dont la version la plus récente ne peut pas être connue (aucun flux déclaré ni reçu App Store).
    public var unknown: [InstalledApp] = []
    public var failed: [InstalledApp] = []
}

/// Recherche des mises à jour : Mac App Store (API publique de recherche iTunes) et flux Sparkle déclarés par les applications.
/// Aucune information personnelle n'est envoyée : seulement l'identifiant de l'application (App Store) ou une requête sur le flux de l'éditeur.
public enum AppUpdateChecker {
    public typealias Fetch = @Sendable (URL) async throws -> Data

    public static let liveFetch: Fetch = { url in
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("MacSpruce", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else { throw URLError(.badServerResponse) }
        return data
    }

    public static func check(_ apps: [InstalledApp], country: String = Locale.current.region?.identifier.lowercased() ?? "fr",
                             fetch: @escaping Fetch = liveFetch) async -> AppUpdateReport {
        var report = AppUpdateReport()
        await withTaskGroup(of: (InstalledApp, Result<AppUpdate?, Error>?).self) { group in
            var it = apps.makeIterator()
            func add() -> Bool {
                guard let a = it.next() else { return false }
                group.addTask {
                    if a.isAppStore { return (a, await capture { try await appStore(a, country: country, fetch: fetch) }) }
                    if let feed = a.feedURL { return (a, await capture { try await sparkle(a, feed: feed, fetch: fetch) }) }
                    return (a, nil)
                }
                return true
            }
            for _ in 0..<6 { _ = add() }
            while let (a, r) = await group.next() {
                switch r {
                case .none: report.unknown.append(a)
                case .success(let u?): report.updates.append(u)
                case .success(nil): report.upToDate.append(a)
                case .failure(let e): if e is NoMacListing { report.unknown.append(a) } else { report.failed.append(a) }
                }
                _ = add()
            }
        }
        report.updates.sort { $0.app.name.localizedCaseInsensitiveCompare($1.app.name) == .orderedAscending }
        return report
    }

    static func capture<T>(_ f: () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await f()) } catch { return .failure(error) }
    }

    // MARK: App Store

    static func appStore(_ a: InstalledApp, country: String, fetch: Fetch) async throws -> AppUpdate? {
        var c = URLComponents(string: "https://itunes.apple.com/lookup")!
        c.queryItems = [.init(name: "bundleId", value: a.bundleID), .init(name: "country", value: country), .init(name: "entity", value: "macSoftware")]
        let data = try await fetch(c.url!)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw URLError(.cannotParseResponse) }
        let results = json["results"] as? [[String: Any]] ?? []
        // Seule la fiche « Mac » est fiable. Une fiche « software » (iPhone/iPad, même identifiant) a sa propre numérotation :
        // elle peut annoncer une version que l'App Store Mac ne propose pas (ex. AdBlock Pro 13.2.3 iOS contre 13.2.2 Mac).
        // Dans ce cas l'application est jugée non vérifiable plutôt que de proposer une fausse mise à jour.
        guard let first = results.first(where: { ($0["kind"] as? String) == "mac-software" }),
              let latest = first["version"] as? String else { throw NoMacListing() }
        guard let installed = a.version, VersionCompare.isNewer(latest, than: installed) else { return nil }
        return AppUpdate(app: a, latestVersion: latest,
                         source: .appStore(trackViewURL: (first["trackViewUrl"] as? String).flatMap(URL.init(string:))),
                         notes: first["releaseNotes"] as? String)
    }

    // MARK: Sparkle

    static func sparkle(_ a: InstalledApp, feed: URL, fetch: Fetch) async throws -> AppUpdate? {
        let data = try await fetch(feed)
        guard let best = AppcastParser.parse(data).max(by: { VersionCompare.isNewer($1.shortVersion ?? $1.version ?? "0", than: $0.shortVersion ?? $0.version ?? "0") })
        else { return nil }
        let newer: Bool
        if let s = best.shortVersion, let installed = a.version { newer = VersionCompare.isNewer(s, than: installed) }
        else if let v = best.version, let build = a.build { newer = VersionCompare.isNewer(v, than: build) }
        else { newer = false }
        guard newer else { return nil }
        return AppUpdate(app: a, latestVersion: best.shortVersion ?? best.version ?? "?",
                         source: .sparkle(downloadURL: best.downloadURL.flatMap { $0.scheme == "https" ? $0 : nil }), notes: nil)
    }
}

struct NoMacListing: Error {}

public enum VersionCompare {
    static func major(_ s: String) -> Int? { s.split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) } }

    /// Compare des versions numériques (1.2.10 > 1.2.9). Les suffixes non numériques (beta…) sont ignorés après le dernier nombre.
    public static func isNewer(_ remote: String, than local: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) } }
        let r = parts(remote), l = parts(local)
        for i in 0..<max(r.count, l.count) {
            let a = i < r.count ? r[i] : 0, b = i < l.count ? l[i] : 0
            if a != b { return a > b }
        }
        return false
    }
}

public struct AppcastItem: Sendable, Equatable {
    public var version: String?
    public var shortVersion: String?
    public var downloadURL: URL?
    public var channel: String?
}

/// Lecture d'un flux Sparkle (RSS). Les éléments d'un canal particulier (bêta…) sont ignorés.
public enum AppcastParser {
    public static func parse(_ data: Data) -> [AppcastItem] {
        let d = Delegate()
        let p = XMLParser(data: data)
        p.delegate = d
        p.parse()
        return d.items.filter { $0.channel == nil }
    }

    final class Delegate: NSObject, XMLParserDelegate {
        var items: [AppcastItem] = []
        private var current: AppcastItem?
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName q: String?, attributes a: [String: String] = [:]) {
            text = ""
            if name == "item" { current = AppcastItem() }
            if name == "enclosure", current != nil {
                current?.downloadURL = a["url"].flatMap(URL.init(string:))
                if let v = a["sparkle:version"] { current?.version = v }
                if let s = a["sparkle:shortVersionString"] { current?.shortVersion = s }
            }
        }
        func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName q: String?) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch name {
            case "sparkle:version": if !t.isEmpty { current?.version = t }
            case "sparkle:shortVersionString": if !t.isEmpty { current?.shortVersion = t }
            case "sparkle:channel": if !t.isEmpty { current?.channel = t }
            case "item": if let c = current { items.append(c) }; current = nil
            default: break
            }
        }
    }
}
