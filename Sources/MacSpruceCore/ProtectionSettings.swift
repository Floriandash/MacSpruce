import Foundation

public enum ScanMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case quick, balanced, deep
    public var id: String { rawValue }
    public var title: String {
        switch self { case .quick: "Analyse rapide"; case .balanced: "Analyse équilibrée"; case .deep: "Analyse approfondie" }
    }
    public var speed: String { switch self { case .quick: "Rapide"; case .balanced: "Moyenne"; case .deep: "Lente" } }
    public var depth: String { switch self { case .quick: "Zones à risque"; case .balanced: "Étendue"; case .deep: "Complète" } }
    public var goal: String {
        switch self {
        case .quick: "Vérifie en quelques instants les endroits où arrivent le plus souvent les menaces : Téléchargements, Bureau et éléments de démarrage."
        case .balanced: "Ajoute les Applications, les Documents, les pièces jointes Mail et les disques externes. Bon compromis pour un usage régulier."
        case .deep: "Examine tout le dossier personnel, les Applications et les disques externes, avec des limites de taille plus larges. À utiliser en cas de doute."
        }
    }
}

/// Réglages de la protection, enregistrés localement (UserDefaults).
public struct ProtectionSettings: Codable, Equatable, Sendable {
    public var mode: ScanMode = .balanced
    public var scanArchives = true
    public var scanDiskImages = true
    public var scanMailAttachments = true
    public var scanRemovable = true
    public var excludeICloudDownloaded = false
    public var exclusions: [String] = []
    /// Surveillance FSEvents des Téléchargements et du Bureau (détection après coup, jamais de blocage).
    public var realTimeMonitoring = false
    /// Analyse rapide automatique en arrière-plan (au plus une fois par jour, application ouverte).
    public var backgroundDetection = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ProtectionSettings()
        mode = try c.decodeIfPresent(ScanMode.self, forKey: .mode) ?? d.mode
        scanArchives = try c.decodeIfPresent(Bool.self, forKey: .scanArchives) ?? d.scanArchives
        scanDiskImages = try c.decodeIfPresent(Bool.self, forKey: .scanDiskImages) ?? d.scanDiskImages
        scanMailAttachments = try c.decodeIfPresent(Bool.self, forKey: .scanMailAttachments) ?? d.scanMailAttachments
        scanRemovable = try c.decodeIfPresent(Bool.self, forKey: .scanRemovable) ?? d.scanRemovable
        excludeICloudDownloaded = try c.decodeIfPresent(Bool.self, forKey: .excludeICloudDownloaded) ?? d.excludeICloudDownloaded
        exclusions = try c.decodeIfPresent([String].self, forKey: .exclusions) ?? d.exclusions
        realTimeMonitoring = try c.decodeIfPresent(Bool.self, forKey: .realTimeMonitoring) ?? d.realTimeMonitoring
        backgroundDetection = try c.decodeIfPresent(Bool.self, forKey: .backgroundDetection) ?? d.backgroundDetection
    }
    static let key = "protectionSettings"

    public static func load(_ d: UserDefaults = .standard) -> ProtectionSettings {
        guard let data = d.data(forKey: key), let s = try? JSONDecoder().decode(ProtectionSettings.self, from: data) else { return .init() }
        return s
    }
    public func save(_ d: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { d.set(data, forKey: Self.key) }
    }
}

extension ProtectionSettings {
    /// Options pour l'analyse de fichiers isolés (surveillance) : mêmes limites que le mode choisi, sans exclusion de médias.
    public func scanOptionsForSingleFiles() -> ScanOptions {
        var o = ScanPlanner.plan(self).options
        o.excludeFileRegexes.removeAll { $0.contains("png") }
        return o
    }
}

public struct ScanPlan: Sendable {
    public let paths: [URL]
    public let options: ScanOptions
}

public enum ScanPlanner {
    public static func plan(_ s: ProtectionSettings, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                            cores: Int = ProcessInfo.processInfo.activeProcessorCount) -> ScanPlan {
        let fm = FileManager.default
        func exists(_ u: URL) -> Bool { fm.fileExists(atPath: u.path) }
        func children(_ dir: URL, skipping skip: Set<String> = []) -> [URL] {
            ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { !skip.contains($0.lastPathComponent) }
        }
        let lib = home.appendingPathComponent("Library")
        /// Applications tierces seulement : celles d'Apple (Xcode, Safari…) pèsent des centaines de milliers de fichiers et sont protégées par le système.
        func thirdPartyApps() -> [URL] {
            children(URL(fileURLWithPath: "/Applications")).filter { u in
                guard u.pathExtension == "app", let id = Bundle(url: u)?.bundleIdentifier else { return true }
                return !id.hasPrefix("com.apple.")
            }
        }
        var paths: [URL] = [home.appendingPathComponent("Downloads"), home.appendingPathComponent("Desktop"),
                            lib.appendingPathComponent("LaunchAgents"),
                            URL(fileURLWithPath: "/Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchDaemons")]
        var opts = ScanOptions()
        switch s.mode {
        case .quick:
            opts.riskyOnly = true
            opts.maxFileSizeMB = 50; opts.maxScanSizeMB = 100; opts.maxRecursion = 5
        case .balanced:
            paths.append(home.appendingPathComponent("Documents"))
            paths += thirdPartyApps()
            opts.maxFileSizeMB = 50; opts.maxScanSizeMB = 100; opts.maxRecursion = 6
        case .deep:
            paths += children(home, skipping: ["Library", "Downloads", "Desktop"])
            paths += children(lib, skipping: ["Caches", "Developer", "Logs", "LaunchAgents", "Metadata", "Mail", "Mobile Documents", "CloudStorage"])
            paths += children(URL(fileURLWithPath: "/Applications"))
            opts.maxFileSizeMB = 200; opts.maxScanSizeMB = 400; opts.maxRecursion = 8
        }
        if s.mode != .quick && s.scanMailAttachments { paths.append(lib.appendingPathComponent("Mail")) }
        if s.mode != .quick && s.scanRemovable {
            for v in children(URL(fileURLWithPath: "/Volumes")) {
                // Le disque de démarrage apparaît comme lien symbolique vers « / » : ignoré.
                if (try? v.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true { paths.append(v) }
            }
        }
        // Découpage des dossiers racines en sous-éléments : répartit mieux le travail entre les processus.
        let toSplit: Set<String> = ["Downloads", "Desktop", "Documents"]
        paths = paths.flatMap { u -> [URL] in
            toSplit.contains(u.lastPathComponent) && u.deletingLastPathComponent().path == home.path ? (children(u).isEmpty ? [u] : children(u)) : [u]
        }

        opts.scanArchives = s.scanArchives
        opts.excludeDirRegexes = ["/node_modules$", "/\\.git$", "/Library/Caches", "/Library/Developer", "/\\.Trash",
                                  "/Docker", "\\.sparsebundle$", "\\.photoslibrary",
                                  "/\\.build$", "/DerivedData$", "/Pods$", "/\\.venv$", "/venv$", "/site-packages$", "/\\.next$", "/\\.gradle$"]
        if s.mode != .deep { opts.excludeDirRegexes.append("\\.lproj$") }  // textes de traduction uniquement
        opts.excludeFileRegexes = ["\\.(vmdk|vdi|qcow2|hdd|raw|vhdx)$"]
        if s.mode != .deep {
            // Les médias (images, audio, vidéo, polices) sont rarement porteurs de menaces et dominent le temps d'analyse.
            opts.excludeFileRegexes.append("(?i)\\.(png|jpe?g|gif|heic|tiff?|webp|raw|mp4|m4v|mov|mkv|avi|webm|mp3|m4a|aac|wav|flac|ttf|otf|woff2?|ttc|icns|car|nib|xib|strings|svg|map|pak|ogg|caf|aiff?)$")
        }
        if !s.scanDiskImages { opts.excludeFileRegexes.append("\\.dmg$") }
        if s.excludeICloudDownloaded {
            opts.excludeDirRegexes += ["/Library/Mobile Documents", "/Library/CloudStorage"]
        }
        for e in s.exclusions {
            let re = "^" + NSRegularExpression.escapedPattern(for: e)
            opts.excludeDirRegexes.append(re)
            opts.excludeFileRegexes.append(re)
        }

        var seen = Set<String>()
        let existing = paths.filter { exists($0) && seen.insert($0.standardizedFileURL.path).inserted }
        opts.workers = max(1, min(5, cores - 2))
        opts.cacheFile = ClamAVPaths.supportDirectory.appendingPathComponent("scan-cache.json")
        return ScanPlan(paths: existing, options: opts)
    }
}
