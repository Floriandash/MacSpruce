import Foundation

/// Catégories d'éléments que MacSpruce peut proposer au nettoyage.
public enum CleanupCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case userCaches, userLogs, temporaryFiles, developerJunk, projectJunk, oldDownloads, largeFiles, applications, appLeftovers

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .userCaches: return "Caches utilisateur"
        case .userLogs: return "Journaux"
        case .temporaryFiles: return "Fichiers temporaires"
        case .developerJunk: return "Fichiers de développement"
        case .projectJunk: return "Dossiers de projets"
        case .oldDownloads: return "Anciens téléchargements"
        case .largeFiles: return "Fichiers volumineux"
        case .applications: return "Applications"
        case .appLeftovers: return "Restes d'application"
        }
    }

    public var explanation: String {
        switch self {
        case .userCaches: return "Données que les applications reconstruisent automatiquement si nécessaire."
        case .userLogs: return "Journaux de diagnostic, inutiles au fonctionnement des applications."
        case .temporaryFiles: return "Fichiers temporaires inutilisés depuis plusieurs jours."
        case .developerJunk: return "Données de compilation Xcode et caches de simulateurs."
        case .projectJunk: return "node_modules, target, Pods, environnements Python… recréés à la prochaine compilation. Déplacés vers la Corbeille ; les projets récents ne sont pas présélectionnés."
        case .oldDownloads: return "Suggestions uniquement : fichiers personnels anciens à vérifier."
        case .largeFiles: return "Fichiers personnels volumineux à examiner."
        case .applications: return "Applications installées par l'utilisateur."
        case .appLeftovers: return "Préférences, caches et données laissés par une application."
        }
    }

    /// Déchets techniques (pouvant être proposés par l'Entretien intelligent). Les fichiers personnels n'en font jamais partie.
    public var isTechnicalJunk: Bool {
        switch self {
        case .projectJunk, .oldDownloads, .largeFiles, .applications, .appLeftovers: return false
        default: return true
        }
    }
}

/// Contexte de sécurité appliqué à une suppression.
public enum SafetyContext: String, Codable, Sendable {
    /// Déchets techniques : uniquement à l'intérieur des emplacements de cache/journaux/temporaires autorisés.
    case junk
    /// Fichiers personnels choisis explicitement par l'utilisateur (dossier personnel, hors Bibliothèque et zones protégées).
    case userFiles
    /// Désinstallation d'une application et de ses restes (dossiers précis de la Bibliothèque, applications non Apple).
    case uninstall
    /// Traces de navigation : uniquement des fichiers précis (historique, cookies…) de navigateurs connus.
    case privacy
    /// Pièces jointes que Mail a enregistrées localement (jamais les messages eux-mêmes).
    case mailAttachments
}

/// Élément identifié par une analyse. Une analyse ne modifie jamais rien : cet objet n'est qu'une proposition.
public struct CleanableItem: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let size: Int64
    public let category: CleanupCategory
    public let reason: String
    public let lastModified: Date?
    public let isRecommended: Bool
    public let context: SafetyContext

    public init(url: URL, size: Int64, category: CleanupCategory, reason: String,
                lastModified: Date?, isRecommended: Bool, context: SafetyContext) {
        self.url = url
        self.size = size
        self.category = category
        self.reason = reason
        self.lastModified = lastModified
        self.isRecommended = isRecommended
        self.context = context
    }

    public var name: String { url.lastPathComponent }
}

/// Trace d'un élément déplacé vers la Corbeille (permet la restauration).
public struct TrashRecord: Codable, Hashable, Sendable {
    public let originalPath: String
    public let trashedPath: String?
    public let size: Int64
    public let category: CleanupCategory?

    public init(originalPath: String, trashedPath: String?, size: Int64, category: CleanupCategory?) {
        self.originalPath = originalPath
        self.trashedPath = trashedPath
        self.size = size
        self.category = category
    }
}

public struct CleanFailure: Hashable, Sendable {
    public let path: String
    public let reason: String
}

public struct CleanResult: Sendable {
    public var succeeded: [TrashRecord] = []
    public var failures: [CleanFailure] = []
    public init() {}
    public var totalBytes: Int64 { succeeded.reduce(0) { $0 + $1.size } }
}

public enum ByteFormat {
    public static func string(_ bytes: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowsNonnumericFormatting = false
        return f.string(fromByteCount: bytes)
    }
}
