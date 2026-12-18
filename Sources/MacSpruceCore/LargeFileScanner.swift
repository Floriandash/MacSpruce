import Foundation

/// Recherche en lecture seule des fichiers volumineux ou anciens dans un dossier choisi par l'utilisateur.
/// Les résultats ne sont jamais pré-sélectionnés : ce sont des fichiers personnels.
public struct LargeFileScanner: Sendable {
    public var minimumSize: Int64
    public var maxResults: Int
    public let policy: SafetyPolicy

    public init(minimumSize: Int64 = 100 * 1024 * 1024, maxResults: Int = 300, policy: SafetyPolicy = .standard()) {
        self.minimumSize = minimumSize
        self.maxResults = maxResults
        self.policy = policy
    }

    public func scan(root inputRoot: URL, olderThan: Date? = nil, category: CleanupCategory = .largeFiles) async throws -> [CleanableItem] {
        let root = URL(fileURLWithPath: SafetyPolicy.canonical(inputRoot.path))
        // Le dossier personnel peut être exploré (seule sa suppression est interdite) ; les zones protégées non.
        if root.path != policy.home && policy.isProtected(root.path) { return [] }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isPackageKey,
                                      .totalFileAllocatedSizeKey, .contentAccessDateKey, .contentModificationDateKey]
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles], errorHandler: { _, _ in true })
        else { return [] }

        var found: [CleanableItem] = []
        var n = 0
        while let url = e.nextObject() as? URL {
            n += 1
            if n % 256 == 0 { try Task.checkCancellation() }
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if v.isDirectory == true {
                if url.lastPathComponent == "Library" || policy.isProtected(url.path) || v.isPackage == true {
                    e.skipDescendants()
                }
                continue
            }
            guard v.isRegularFile == true else { continue }
            let size = Int64(v.totalFileAllocatedSize ?? 0)
            guard size >= minimumSize else { continue }
            let modified = v.contentModificationDate
            if let limit = olderThan, let m = modified, m > limit { continue }
            let reason = olderThan == nil
                ? "Fichier de \(ByteFormat.string(size)) — à examiner."
                : "Non modifié depuis \(Self.relative(modified)) — à examiner."
            found.append(CleanableItem(url: url, size: size, category: category, reason: reason,
                                       lastModified: modified, isRecommended: false, context: .userFiles))
        }
        return Array(found.sorted { $0.size > $1.size }.prefix(maxResults))
    }

    static func relative(_ date: Date?) -> String {
        guard let date else { return "longtemps" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "fr_FR")
        return f.localizedString(for: date, relativeTo: Date()).replacingOccurrences(of: "il y a ", with: "")
    }
}
