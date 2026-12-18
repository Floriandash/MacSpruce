import Foundation

/// Applications non ouvertes depuis longtemps (date de dernière ouverture connue de Spotlight uniquement).
public enum UnusedApps {
    public static func find(_ apps: [InstalledApp], months: Int = 6, now: Date = Date()) -> [InstalledApp] {
        guard let limit = Calendar.current.date(byAdding: .month, value: -months, to: now) else { return [] }
        return apps.filter { ($0.lastUsed ?? .distantFuture) < limit }.sorted { $0.size > $1.size }
    }
}

/// Mises à jour ignorées : par application, jusqu'à la version ignorée incluse (une version plus récente réapparaît).
public struct IgnoredUpdates: @unchecked Sendable {
    public static let key = "ignoredAppUpdates"
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public var all: [String: String] { defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:] }

    public func isIgnored(bundleID: String, latest: String) -> Bool {
        guard let v = all[bundleID] else { return false }
        return !VersionCompare.isNewer(latest, than: v)
    }
    public func ignore(bundleID: String, version: String) {
        var d = all; d[bundleID] = version; defaults.set(d, forKey: Self.key)
    }
    public func restore(bundleID: String) {
        var d = all; d[bundleID] = nil; defaults.set(d, forKey: Self.key)
    }
}

/// Données restées dans la Bibliothèque d'applications qui ne sont plus installées.
/// Très prudent : seuls les éléments nommés par un identifiant d'application (com.éditeur.app) sont proposés,
/// jamais ceux d'Apple, ni ceux d'un éditeur dont une application est encore installée.
public enum OrphanFinder {
    static let roots: [(dir: String, personal: Bool)] = [
        ("Caches", false), ("HTTPStorages", false), ("Saved Application State", false), ("Logs", false), ("WebKit", false),
        ("Preferences", false), ("Cookies", false),
        // Données réelles d'applications à bac à sable : proposées mais jamais présélectionnées.
        ("Containers", true), ("Group Containers", true)
    ]
    static let tlds: Set<String> = ["com", "org", "net", "io", "fr", "de", "app", "dev", "co", "me", "eu", "uk", "us", "ch", "nl", "ai", "tv", "xyz"]

    /// Identifiant extrait du nom d'un élément (retire l'extension connue, le préfixe TEAMID. ou group.), nil si ce n'est pas un identifiant.
    static func identifier(from name: String) -> String? {
        var n = name
        for ext in [".plist", ".savedState", ".binarycookies", ".lockfile"] where n.hasSuffix(ext) { n = String(n.dropLast(ext.count)) }
        if n.hasPrefix("group.") { n = String(n.dropFirst(6)) }
        let parts = n.split(separator: ".").map(String.init)
        // Préfixe d'équipe (ex. 9AB12CDE34.com.vendor.app)
        var p = parts
        if let f = p.first, f.count == 10, f.uppercased() == f, f.allSatisfy({ $0.isLetter || $0.isNumber }) { p.removeFirst() }
        guard p.count >= 3, let tld = p.first?.lowercased(), tlds.contains(tld), p.allSatisfy({ !$0.isEmpty }) else { return nil }
        return p.joined(separator: ".")
    }

    public static func find(installed: [InstalledApp], home: URL = FileManager.default.homeDirectoryForCurrentUser,
                            systemIDs: Set<String> = []) async -> [CleanableItem] {
        let ids = Set(installed.map { $0.bundleID.lowercased() }).union(systemIDs.map { $0.lowercased() })
        let vendors = Set(ids.compactMap { vendor($0) })
        let lib = home.appendingPathComponent("Library")
        var out: [CleanableItem] = []
        for (root, sensitive) in roots {
            let dir = lib.appendingPathComponent(root)
            guard let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for e in entries {
                guard let id = identifier(from: e.lastPathComponent)?.lowercased() else { continue }
                if id.hasPrefix("com.apple.") || id.contains(".apple.") { continue }
                if ids.contains(where: { LeftoverFinder.matches(id, id: $0) || LeftoverFinder.matches($0, id: id) }) { continue }
                if let v = vendor(id), vendors.contains(v) { continue }
                let size = (try? FileSizer.allocatedSize(of: e)) ?? 0
                if size == 0 { continue }
                let date = try? e.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                out.append(CleanableItem(url: e, size: size, category: .appLeftovers,
                                         reason: sensitive ? "Données d'une application désinstallée (\(id)) · à vérifier" : "Reste d'une application désinstallée (\(id))",
                                         lastModified: date, isRecommended: !sensitive, context: .uninstall))
            }
        }
        return out.sorted { $0.size > $1.size }
    }

    static func vendor(_ id: String) -> String? {
        let p = id.split(separator: ".")
        return p.count >= 2 ? p.prefix(2).joined(separator: ".") : nil
    }
}

/// Programmes d'installation (.dmg, .pkg, .iso) restés dans Téléchargements et sur le Bureau. Fichiers personnels : jamais présélectionnés, Corbeille.
public enum InstallerFinder {
    static let extensions: Set<String> = ["dmg", "pkg", "iso"]

    public static func find(home: URL = FileManager.default.homeDirectoryForCurrentUser) async -> [CleanableItem] {
        var out: [CleanableItem] = []
        for folder in ["Downloads", "Desktop"] {
            let root = home.appendingPathComponent(folder)
            guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            while let u = en.nextObject() as? URL {
                if en.level > 3 { en.skipDescendants(); continue }
                guard extensions.contains(u.pathExtension.lowercased()) else { continue }
                guard (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                let size = (try? FileSizer.allocatedSize(of: u)) ?? 0
                let date = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                out.append(CleanableItem(url: u, size: size, category: .applications, reason: "Programme d'installation (\(u.pathExtension.lowercased()))",
                                         lastModified: date, isRecommended: false, context: .userFiles))
            }
        }
        return out.sorted { $0.size > $1.size }
    }
}

public extension AppScanner {
    /// Identifiants de TOUTES les applications présentes (y compris Apple, sous-dossiers d'Applications, MacSpruce lui-même) :
    /// sert à ne jamais prendre pour « restes » les données d'une application encore installée.
    static func installedIdentifiers(roots: [URL]? = nil, extra: [String] = [Bundle.main.bundleIdentifier ?? ""]) -> Set<String> {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let dirs = roots ?? [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications"),
                             URL(fileURLWithPath: "/System/Library/CoreServices/Applications"), home.appendingPathComponent("Applications")]
        var ids = Set(extra.filter { !$0.isEmpty })
        for d in dirs {
            guard let en = FileManager.default.enumerator(at: d, includingPropertiesForKeys: nil, options: [.skipsPackageDescendants, .skipsHiddenFiles]) else { continue }
            while let u = en.nextObject() as? URL {
                if en.level > 3 { en.skipDescendants(); continue }
                if u.pathExtension == "app", let id = Bundle(url: u)?.bundleIdentifier { ids.insert(id) }
            }
        }
        return ids
    }
}
