import Foundation

public struct ScanProgress: Sendable {
    public let category: CleanupCategory
    public let itemsFound: Int
    public let bytesFound: Int64
}

/// Analyse en lecture seule des déchets techniques. Ne modifie jamais rien.
public struct JunkScanner: Sendable {
    public struct Locations: Sendable {
        public var caches: URL
        public var logs: URL
        public var temporary: URL
        public var developer: [URL]

        public static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Locations {
            let lib = home.appendingPathComponent("Library")
            return Locations(
                caches: lib.appendingPathComponent("Caches"),
                logs: lib.appendingPathComponent("Logs"),
                temporary: URL(fileURLWithPath: NSTemporaryDirectory()),
                developer: [
                    lib.appendingPathComponent("Developer/Xcode/DerivedData"),
                    lib.appendingPathComponent("Developer/Xcode/iOS DeviceSupport"),
                    lib.appendingPathComponent("Developer/CoreSimulator/Caches")
                ])
        }
    }

    public let locations: Locations
    public let policy: SafetyPolicy
    public var minimumSize: Int64 = 64 * 1024
    public var temporaryMinimumAge: TimeInterval = 3 * 24 * 3600

    /// Caches à ne jamais proposer : services système ou caches dont la suppression a des effets visibles.
    static let excludedCacheNames: Set<String> = [
        "com.apple.bird", "CloudKit", "com.apple.akd", "com.apple.nsurlsessiond", "com.apple.homed",
        "com.apple.ap.adprivacyd", "FamilyCircle", "com.apple.Safari.SafeBrowsing", "GeoServices",
        "com.apple.containermanagerd", "com.apple.iCloudHelper"
    ]

    public init(locations: Locations = .standard(), policy: SafetyPolicy = .standard()) {
        self.locations = locations
        self.policy = policy
    }

    public func scan(categories: Set<CleanupCategory> = [.userCaches, .userLogs, .temporaryFiles, .developerJunk],
                     progress: (@Sendable (ScanProgress) -> Void)? = nil) async throws -> [CleanableItem] {
        var all: [CleanableItem] = []
        let order: [CleanupCategory] = [.userCaches, .userLogs, .temporaryFiles, .developerJunk]
        for category in order where categories.contains(category) {
            try Task.checkCancellation()
            let found: [CleanableItem]
            switch category {
            case .userCaches:
                found = try children(of: locations.caches, category: category, recommended: true) {
                    !Self.excludedCacheNames.contains($0.lastPathComponent)
                } reason: { "Cache de « \($0.lastPathComponent) » — reconstruit automatiquement par l'application." }
            case .userLogs:
                found = try children(of: locations.logs, category: category, recommended: true) { _ in true }
                    reason: { _ in "Journal de diagnostic, sans effet sur vos données." }
            case .temporaryFiles:
                let cutoff = Date().addingTimeInterval(-temporaryMinimumAge)
                found = try children(of: locations.temporary, category: category, recommended: true) { url in
                    let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                    return (d ?? .distantFuture) < cutoff && Self.isFullyOwnedByCurrentUser(url)
                } reason: { _ in "Fichier temporaire non modifié depuis plus de 3 jours." }
            case .developerJunk:
                var items: [CleanableItem] = []
                for root in locations.developer {
                    items += try children(of: root, category: category, recommended: false) { _ in true }
                        reason: { _ in "Donnée de développement régénérable (Xcode / simulateurs)." }
                }
                found = items
            default:
                found = []
            }
            all += found
            progress?(ScanProgress(category: category, itemsFound: found.count,
                                   bytesFound: found.reduce(0) { $0 + $1.size }))
        }
        return all.sorted { $0.size > $1.size }
    }

    /// Faux si l'élément contient un fichier qui n'appartient pas à l'utilisateur (ex. .pkg root de
    /// Microsoft AutoUpdate) : sa suppression serait refusée par macOS sans droits administrateur.
    static func isFullyOwnedByCurrentUser(_ url: URL) -> Bool {
        let fm = FileManager.default
        let uid = getuid()
        func owned(_ u: URL) -> Bool {
            guard let a = try? fm.attributesOfItem(atPath: u.path),
                  let owner = a[.ownerAccountID] as? NSNumber else { return false }
            return owner.uint32Value == uid
        }
        guard owned(url) else { return false }
        guard let e = fm.enumerator(at: url, includingPropertiesForKeys: nil, options: []) else { return true }
        var n = 0
        for case let f as URL in e {
            if !owned(f) { return false }
            n += 1; if n > 2000 { break }
        }
        return true
    }

    private func children(of root: URL, category: CleanupCategory, recommended: Bool,
                          include: (URL) -> Bool, reason: (URL) -> String) throws -> [CleanableItem] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isSymbolicLinkKey, .contentModificationDateKey], options: []
        ) else { return [] }

        var items: [CleanableItem] = []
        for url in entries {
            try Task.checkCancellation()
            let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .contentModificationDateKey])
            if values?.isSymbolicLink == true { continue }
            guard include(url) else { continue }
            guard (try? policy.validate(url, context: .junk)) != nil else { continue }
            let size = (try? FileSizer.allocatedSize(of: url)) ?? 0
            guard size >= minimumSize else { continue }
            items.append(CleanableItem(url: url, size: size, category: category, reason: reason(url),
                                       lastModified: values?.contentModificationDate,
                                       isRecommended: recommended, context: .junk))
        }
        return items
    }
}
