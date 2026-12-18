import Foundation

/// Seul point du programme capable de modifier le disque : déplace vers la Corbeille (jamais de suppression définitive),
/// après une revalidation complète de chaque élément au moment même de l'opération.
public struct TrashService: Sendable {
    public let policy: SafetyPolicy
    let mover: @Sendable (URL) throws -> URL?
    let remover: @Sendable (URL) throws -> Void

    /// - Parameter mover: point d'injection pour les tests. Par défaut `FileManager.trashItem` (API native macOS).
    public init(policy: SafetyPolicy, mover: (@Sendable (URL) throws -> URL?)? = nil,
                remover: (@Sendable (URL) throws -> Void)? = nil) {
        self.policy = policy
        self.remover = remover ?? { try FileManager.default.removeItem(at: $0) }
        self.mover = mover ?? { url in
            var resulting: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
            return resulting as URL?
        }
    }

    public func moveToTrash(_ items: [CleanableItem]) -> CleanResult {
        var result = CleanResult()
        for item in items {
            do {
                try policy.validate(item.url, context: item.context)
                let size = (try? FileSizer.allocatedSize(of: item.url)) ?? item.size
                let trashed = try mover(item.url)
                result.succeeded.append(TrashRecord(originalPath: item.url.path, trashedPath: trashed?.path,
                                                    size: size, category: item.category))
            } catch {
                result.failures.append(CleanFailure(path: item.url.path, reason: error.localizedDescription))
            }
        }
        return result
    }


    /// Suppression définitive, réservée aux déchets techniques régénérables (caches, journaux, temporaires :
    /// contexte `.junk`). Chaque élément est revalidé ; jamais de fichier personnel, jamais de shell (`removeItem` natif).
    public func deleteJunkPermanently(_ items: [CleanableItem]) -> CleanResult {
        var result = CleanResult()
        for item in items {
            do {
                guard item.context == .junk else { throw SafetyViolation.outsideAllowedRoots(item.url.path) }
                try policy.validate(item.url, context: .junk)
                let size = (try? FileSizer.allocatedSize(of: item.url)) ?? item.size
                try remover(item.url)
                result.succeeded.append(TrashRecord(originalPath: item.url.path, trashedPath: nil, size: size, category: item.category))
            } catch {
                result.failures.append(CleanFailure(path: item.url.path, reason: error.localizedDescription))
            }
        }
        return result
    }

    /// Éléments dont la suppression définitive est sûre : données techniques régénérables ou sans valeur personnelle.
    /// Déchets techniques (.junk), traces de navigation (.privacy), restes d'application dans la Bibliothèque
    /// (caches, préférences, journaux, données d'application). Jamais : l'application elle-même, les conteneurs
    /// (qui peuvent renfermer des documents), ni aucun fichier personnel.
    public static func isDisposable(_ item: CleanableItem) -> Bool {
        switch item.context {
        case .junk, .privacy: return true
        case .uninstall:
            let parent = ((item.url.path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            return ["Caches", "Preferences", "Logs", "Saved Application State", "HTTPStorages", "WebKit",
                    "Cookies", "Application Support", "LaunchAgents", "Application Scripts"].contains(parent)
                && item.url.pathExtension != "app"
        default: return false
        }
    }

    /// Suppression intelligente : le non essentiel est supprimé définitivement (si `permanent`), le reste va dans la Corbeille.
    public func dispose(_ items: [CleanableItem], permanent: Bool = true) -> CleanResult {
        let direct = permanent ? items.filter(Self.isDisposable) : []
        let ids = Set(direct.map(\.id))
        let a = deleteDisposable(direct)
        let b = moveToTrash(items.filter { !ids.contains($0.id) })
        var r = CleanResult()
        r.succeeded = a.succeeded + b.succeeded
        r.failures = a.failures + b.failures
        return r
    }

    private func deleteDisposable(_ items: [CleanableItem]) -> CleanResult {
        var result = CleanResult()
        for item in items {
            do {
                guard Self.isDisposable(item) else { throw SafetyViolation.outsideAllowedRoots(item.url.path) }
                try policy.validate(item.url, context: item.context)
                let size = (try? FileSizer.allocatedSize(of: item.url)) ?? item.size
                try remover(item.url)
                result.succeeded.append(TrashRecord(originalPath: item.url.path, trashedPath: nil, size: size, category: item.category))
            } catch {
                result.failures.append(CleanFailure(path: item.url.path, reason: error.localizedDescription))
            }
        }
        return result
    }

    /// Restaure depuis la Corbeille, sans jamais écraser un élément existant.
    public static func restore(_ record: TrashRecord) throws {
        guard let trashed = record.trashedPath else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "Emplacement dans la Corbeille inconnu."])
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: trashed) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "L'élément n'est plus dans la Corbeille."])
        }
        guard !fm.fileExists(atPath: record.originalPath) else {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSLocalizedDescriptionKey: "Un élément existe déjà à l'emplacement d'origine."])
        }
        let parent = (record.originalPath as NSString).deletingLastPathComponent
        try fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
        try fm.moveItem(atPath: trashed, toPath: record.originalPath)
    }
}
