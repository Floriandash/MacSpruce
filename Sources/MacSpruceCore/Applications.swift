import Foundation
import CoreServices

public struct InstalledApp: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let bundleID: String
    public let version: String?
    public let build: String?
    public let size: Int64
    public let lastUsed: Date?
    /// Application du Mac App Store (reçu présent) : mises à jour via l'App Store.
    public let isAppStore: Bool
    /// Flux Sparkle déclaré par l'application (https uniquement).
    public let feedURL: URL?

    public init(url: URL, name: String, bundleID: String, version: String? = nil, build: String? = nil, size: Int64 = 0,
                lastUsed: Date? = nil, isAppStore: Bool = false, feedURL: URL? = nil) {
        self.url = url; self.name = name; self.bundleID = bundleID; self.version = version; self.build = build
        self.size = size; self.lastUsed = lastUsed; self.isAppStore = isAppStore; self.feedURL = feedURL
    }
}

public enum AppScanner {
    public static func defaultDirectories(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
    }

    /// Applications non Apple, directement dans les dossiers Applications. Lecture seule.
    public static func scan(directories: [URL] = defaultDirectories(), excluding ownBundleID: String? = Bundle.main.bundleIdentifier) async throws -> [InstalledApp] {
        var bundles: [URL] = []
        for d in directories {
            let list = (try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: [.isSymbolicLinkKey])) ?? []
            bundles += list.filter { $0.pathExtension == "app" && (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true }
        }
        return try await withThrowingTaskGroup(of: InstalledApp?.self) { group in
            var apps: [InstalledApp] = []
            var iterator = bundles.makeIterator()
            func add() -> Bool {
                guard let url = iterator.next() else { return false }
                group.addTask { try await info(url, ownBundleID: ownBundleID) }
                return true
            }
            for _ in 0..<4 { _ = add() }
            while let r = try await group.next() {
                if let r { apps.append(r) }
                _ = add()
            }
            return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    static func info(_ url: URL, ownBundleID: String?) async throws -> InstalledApp? {
        guard let b = Bundle(url: url), let id = b.bundleIdentifier else { return nil }
        if id.lowercased().hasPrefix("com.apple.") || id == ownBundleID { return nil }
        let name = (b.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (b.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let version = b.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = b.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        let isMAS = FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path)
        let feed = (b.object(forInfoDictionaryKey: "SUFeedURL") as? String).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
        let size = (try? FileSizer.allocatedSize(of: url)) ?? 0
        var last: Date?
        if let item = MDItemCreateWithURL(nil, url as CFURL), let d = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date { last = d }
        return InstalledApp(url: url, name: name, bundleID: id, version: version, build: build, size: size, lastUsed: last, isAppStore: isMAS, feedURL: feed)
    }
}

public enum LeftoverFinder {
    /// Correspondance stricte sur l'identifiant (ex. com.vendor.app, com.vendor.app.helper, TEAMID.com.vendor.app, group.com.vendor.app).
    static func matches(_ entry: String, id: String) -> Bool {
        let e = entry.lowercased(), i = id.lowercased()
        return e == i || e.hasPrefix(i + ".") || e.hasSuffix("." + i) || e.hasPrefix("group." + i)
    }

    /// Restes d'une application dans la Bibliothèque. Aucune modification. Les correspondances par nom (moins sûres) ne sont pas présélectionnées.
    public static func find(for app: InstalledApp, home: URL = FileManager.default.homeDirectoryForCurrentUser) async -> [CleanableItem] {
        let lib = home.appendingPathComponent("Library")
        let nameRoots: Set<String> = ["Application Support", "Caches", "Logs"]
        var out: [CleanableItem] = []
        for root in SafetyPolicy.uninstallLibraryRoots {
            let dir = lib.appendingPathComponent(root)
            guard let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for e in entries {
                let n = e.lastPathComponent
                let byID = matches(n, id: app.bundleID)
                let byName = !byID && nameRoots.contains(root) && app.name.count >= 4 && n.lowercased() == app.name.lowercased()
                guard byID || byName else { continue }
                let size = (try? FileSizer.allocatedSize(of: e)) ?? 0
                let date = try? e.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                out.append(CleanableItem(url: e, size: size, category: .appLeftovers,
                                         reason: byID ? "Identifiant \(app.bundleID)" : "Même nom que l'application",
                                         lastModified: date, isRecommended: byID, context: .uninstall))
            }
        }
        return out.sorted { $0.size > $1.size }
    }
}
